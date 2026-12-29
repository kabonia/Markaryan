import SwiftUI

// MARK: - Смета по документам: чтение документов, давальческое, проверка сметы, график и риски по договору.
// Всё без сети (ИИ: нет). Логика — Core/DocReading, SupplySplit, EstimateChecks, ContractSchedule, SmetaWorkspace.

extension SmetaText {
    /// Перевод формата и подстановка значений.
    var tr: String { render { $0.tr } }
}

// MARK: Рабочие настройки сметы

@MainActor
final class SmetaWorkspaceModel: ObservableObject {
    let id: String?
    @Published var workspace: SmetaWorkspace { didSet { if workspace != oldValue { scheduleSave() } } }
    private static var pruned = false
    /// Открытые модели по номеру сметы (слабые ссылки): смета, открытая в двух вкладках, — одна модель, правки не затирают друг друга.
    private static var live: [String: WeakModel] = [:]
    private final class WeakModel {
        weak var model: SmetaWorkspaceModel?
        init(_ model: SmetaWorkspaceModel) { self.model = model }
    }
    /// Ещё не записанное: правки копятся полсекунды и пишутся разом (не на каждую букву названия поставки);
    /// экран закрыли или приложение ушло с экрана — пишем сразу.
    nonisolated(unsafe) private var unsaved: SmetaWorkspace?
    private var saveTask: Task<Void, Never>?
    nonisolated(unsafe) private var resignObserver: NSObjectProtocol?

    nonisolated static var folder: URL {
        SmetaWorkspaceStore.folder(documents: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0])
    }

    /// Модель сметы: уже открытая (в другой вкладке) или новая. Без номера (дом, металл, архив) — всегда новая.
    static func shared(id: String?) -> SmetaWorkspaceModel {
        guard let id else { return SmetaWorkspaceModel(id: nil) }
        if let model = live[id]?.model { return model }
        let model = SmetaWorkspaceModel(id: id)
        live = live.filter { $0.value.model != nil }
        live[id] = WeakModel(model)
        return model
    }

    /// Правки сметы сейчас: из открытой модели (ещё не записаны), иначе — с диска. Новую модель не создаёт.
    static func current(id: String) -> SmetaWorkspace {
        live[id]?.model?.workspace ?? SmetaWorkspaceStore.load(id: id, folder: folder)
    }

    init(id: String?) {
        self.id = id
        if !Self.pruned {
            Self.pruned = true
            let center = DocEstimateCenter.shared
            SmetaWorkspaceStore.prune(folder: Self.folder) { id in center.hasResult(id) || center.running.contains { $0.id == id } }
        }
        workspace = id.map { SmetaWorkspaceStore.load(id: $0, folder: Self.folder) } ?? SmetaWorkspace()
        guard id != nil else { return }
        resignObserver = NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.flush() }
        }
    }

    deinit {
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        if let id, let unsaved { SmetaWorkspaceStore.save(unsaved, id: id, folder: SmetaWorkspaceModel.folder) }
    }

    private func scheduleSave() {
        guard id != nil else { return }
        unsaved = workspace
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { self?.flush() }
        }
    }

    /// Записать отложенные правки сейчас.
    func flush() {
        saveTask?.cancel()
        saveTask = nil
        guard let id, let unsaved else { return }
        self.unsaved = nil
        SmetaWorkspaceStore.save(unsaved, id: id, folder: Self.folder)
    }

    /// Смета без номера: настройки живут, пока открыт экран.
    static let unsavedNote = "Для этой сметы настройки не сохраняются: кто что покупает, договор и поставки сбросятся, когда вы закроете смету."

    // Данные сметы для расчётов.
    static func inputs(_ r: DocEstimateResult) -> [SupplyInput] {
        r.materials.map { SupplyInput(key: $0.key, name: $0.name, unit: $0.unit, quantity: $0.quantity, unitPrice: $0.price?.typical ?? 0) }
    }
    static func tax(_ r: DocEstimateResult) -> SupplyTaxParams {
        let mode = r.tax
        let percent = r.options?.deliveryAsPercent ?? true
        return SupplyTaxParams(taxOnTop: mode.addsOnTop, taxRatePct: mode.rate,
                               materialsNetOfVAT: mode == .vatOnTop && r.options?.taxMode != nil,
                               deliveryPct: percent ? (r.options?.deliveryPct ?? 4) : 0,
                               contingencyPct: r.options?.contingencyPct ?? 5)
    }
    func lines(_ r: DocEstimateResult) -> [SupplyLine] {
        SupplySplit.lines(Self.inputs(r), rules: workspace.rules, overrides: workspace.overrides)
    }
    func checks(_ r: DocEstimateResult) -> [EstimateCheck] {
        let works = r.sections.flatMap(\.items).map {
            EstimateCheckWork(section: $0.section, name: $0.name, unit: $0.unit, quantity: $0.quantity, hasPrice: $0.price?.hasPrice ?? false)
        }
        return EstimateChecks.run(works: works, materials: lines(r))
    }
    /// «Техника и доставка» — деньги за аренду и рейсы, а не дни бригады (как DocCrewCard.grouped и график КП).
    static func scheduleWorks(_ r: DocEstimateResult) -> [ScheduleWork] {
        r.sections.filter { $0.title != "Техника и доставка" }.flatMap(\.items).map {
            ScheduleWork(name: $0.name, section: $0.section, sum: $0.laborSum ?? ($0.price?.typical ?? 0) * $0.quantity)
        }
    }
}

// MARK: Значки уровня

enum SmetaSeverityStyle {
    static func icon(_ severity: String) -> String {
        severity == "critical" ? "exclamationmark.octagon.fill" : severity == "warning" ? "exclamationmark.triangle.fill" : "info.circle"
    }
    static func color(_ severity: String) -> Color {
        severity == "critical" ? Theme.danger : severity == "warning" ? Theme.ink : Theme.inkSecondary
    }
}

/// Замечание в стиле карточки проверки: значок уровня, текст, подсказка серым.
struct SmetaIssueRow: View {
    let severity: String
    let text: String
    var hint: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(text, systemImage: SmetaSeverityStyle.icon(severity))
                .font(.footnote).foregroundStyle(severity == "critical" ? Theme.danger : Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            if let hint, !hint.isEmpty {
                Text(hint).font(.footnote).foregroundStyle(Theme.muted).padding(.leading, 24).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Как читать документ (экран загрузки)

/// Под каждым документом: что это за документ, что в нём читать, что пропустить, где ловушки; найденные пометки и термины.
struct DocReadingCard: View {
    @Binding var doc: DocAttachment
    @State private var open = false
    /// Тип считаем один раз на документ (регулярные выражения по тексту) и вне главного потока, а не на каждую перерисовку.
    @State private var detected: (type: DocReadingType, confidence: DocReading.Confidence) = (.other, .none)
    /// Тип по одному имени — словами классификатора («Договор…», «АР…»), а не буквами внутри слова, как DocKind.guess
    /// («вор» в «договоре», «ар» в «квартире»). nil — имя о типе ничего не говорит.
    @State private var named: DocKind?

    private var text: String { doc.text.isEmpty ? doc.pages.map(\.text).joined(separator: "\n") : doc.text }
    /// Памятка: по имени и тексту, а если они ничего не говорят — по типу, выбранному у документа.
    private var shownType: DocReadingType {
        guard detected.confidence == .none else { return detected.type }
        switch doc.kind {
        case .ar: return .ar
        case .kr: return .kr
        case .smeta: return .estimate
        case .tz: return .contract
        case .other: return .other
        }
    }
    private var suggestedKind: DocKind? {
        let d = detected
        // Имя файла указывает на выбранный тип («Смета ремонт» — смета) — слова в тексте его не перебивают.
        guard named != doc.kind, d.confidence == .high || d.confidence == .medium,
              let kind = DocKind(rawValue: d.type.serverKind), kind != doc.kind else { return nil }
        return kind
    }
    private var header: String {
        let d = detected
        if d.confidence != .none { return String(format: "Похоже на: %@ · %@".tr, d.type.title.tr, d.confidence.title.tr) }
        return doc.kind == .other ? "Тип не определён — выберите вручную".tr : String(format: "Тип документа: %@".tr, doc.kind.title.tr)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "text.viewfinder").foregroundStyle(Theme.accent)
                Text(header)
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                Spacer(minLength: 4)
                if let kind = suggestedKind {
                    Button { Haptics.selection(); doc.kind = kind } label: {
                        Text(String(format: "Тип «%@»".tr, kind.short.tr)).font(.footnote.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 5).background(Theme.accentTint, in: MaketPlate()).foregroundStyle(Theme.orange)
                    }
                    .buttonStyle(.plain)
                }
            }
            DisclosureGroup(isExpanded: $open) {
                DocReadingDetails(type: shownType, text: text, excel: doc.xlsx != nil).padding(.top, 8)
            } label: {
                Text("Как читать этот документ").font(.footnote.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
            }
            .tint(Theme.accent)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .softCard(radius: 16)
        .task(id: doc.id) {
            let name = doc.name, text = self.text
            let found = await Task.detached(priority: .userInitiated) {
                (all: DocReading.classify(name: name, text: text), byName: DocReading.classify(name: name, text: ""))
            }.value
            detected = found.all
            named = found.byName.confidence == .none ? nil : DocKind(rawValue: found.byName.type.serverKind)
        }
    }
}

/// Памятка по типу + найденное в тексте: пометки (давальческое, «или аналог», «по факту»…) и термины с расшифровкой.
struct DocReadingDetails: View {
    let type: DocReadingType
    let text: String
    /// Таблица Excel: текста на телефоне нет — её читает сервер.
    var excel = false
    /// Уже найденное в тексте (расшифровка ищет с паузой после ввода); nil — ищем здесь, вне главного потока.
    var marks: [DocMark]? = nil
    var terms: [DocGlossaryTerm]? = nil
    @State private var found: (marks: [DocMark], terms: [DocGlossaryTerm]) = ([], [])

    var body: some View {
        let guide = DocReading.guide(type)
        let marks = self.marks ?? found.marks
        let terms = self.terms ?? found.terms
        VStack(alignment: .leading, spacing: 10) {
            Text(guide.what.tr).font(.footnote).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            block("Читать внимательно", icon: "eye.fill", color: Theme.success, guide.read)
            block("Можно пропустить", icon: "forward.fill", color: Theme.muted, guide.skip)
            block("Ловушки", icon: "exclamationmark.triangle.fill", color: Theme.danger, guide.traps)
            block("Что перенести в смету", icon: "arrow.down.doc.fill", color: Theme.accent, guide.toEstimate)
            if !marks.isEmpty {
                Text("Найдено в тексте").font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink).padding(.top, 2)
                ForEach(marks) { mark in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(mark.label.tr).font(.footnote.weight(.semibold)).foregroundStyle(color(mark.level))
                        (Text("…" + mark.before) + Text(mark.hit).bold().foregroundColor(color(mark.level)) + Text(mark.after + "…"))
                            .font(.footnote).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else if excel {
                Text("Таблица Excel — её прочитает сервер при расчёте, пометки найдёт сметчик.").font(.footnote).foregroundStyle(Theme.muted)
            } else if text.isEmpty {
                Text("Текста в файле нет (скан или фото) — пометки найдёт сметчик при расчёте.").font(.footnote).foregroundStyle(Theme.muted)
            }
            if !terms.isEmpty {
                Text("Термины").font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink).padding(.top, 2)
                ForEach(terms.prefix(12)) { term in
                    (Text(term.term).bold() + Text(" — " + term.meaning.tr)).font(.footnote).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .task(id: text) {
            let text = self.text
            guard self.marks == nil || self.terms == nil, !text.isEmpty else { return }
            found = await Task.detached(priority: .userInitiated) { (marks: DocReading.marks(in: text), terms: DocReading.terms(in: text)) }.value
        }
    }

    private func color(_ level: DocMark.Level) -> Color {
        switch level {
        case .client: return Theme.sky
        case .contractor: return Theme.accent
        case .high: return Theme.danger
        case .medium: return Theme.warning
        case .low: return Theme.inkSecondary
        }
    }

    @ViewBuilder private func block(_ title: String, icon: String, color: Color, _ lines: [String]) -> some View {
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Label(title.tr, systemImage: icon).font(.footnote.weight(.semibold)).foregroundStyle(color)
                ForEach(lines, id: \.self) { Text("• " + $0.tr).font(.footnote).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }
}

/// Что нашлось в тексте: тип, пометки и термины — одним разом, вне главного потока.
struct DocReadingScan {
    var type: DocReadingType
    var confidence: DocReading.Confidence
    var marks: [DocMark]
    var terms: [DocGlossaryTerm]

    init(text: String) {
        let d = DocReading.classify(name: "", text: text)
        type = d.type
        confidence = d.confidence
        marks = DocReading.marks(in: text)
        terms = DocReading.terms(in: text)
    }
}

/// «Сокращения»: текст листом, непонятное слово — подсвечено и нажимается. Пока своего текста нет — пример. Без сети.
struct DocDecoderView: View {
    @State private var text = ""
    @State private var query = ""
    @State private var editing = false
    @FocusState private var typing: Bool
    /// Разбор текста — с паузой после ввода и вне главного потока: длинный текст не тормозит набор.
    @State private var scan: DocReadingScan?
    @State private var pieces: [DocReading.Piece] = []
    @State private var picked: DocGlossaryTerm?

    private static let sample = "Устройство ц/п стяжки по ППС с укладкой демпф. ленты, 50 мм. Разводка ГВС и ХВС до точек, 34 п.м. Перегородки из ГКЛ, облицовка с/у керамогранитом."
    private var own: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).count > 3 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                sheet
                if let picked { meaning(picked).transition(.opacity) }
                actions
                if own, let scan, scan.confidence != .none || !scan.marks.isEmpty { about(scan) }
                dictionary
            }
            .padding(20)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .pageTitle("Сокращения")
        .helperScreen("Сокращения")
        .task(id: text) { await read() }
    }

    // MARK: Лист

    @ViewBuilder private var sheet: some View {
        if editing {
            TextEditor(text: $text)
                .focused($typing)
                .frame(minHeight: 170).scrollContentBackground(.hidden).foregroundStyle(PaperTone.ink)
                .padding(12).background(PaperTone.ground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .environment(\.colorScheme, .light)
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("Вставьте строку из сметы, чертежа или договора").font(.body).foregroundStyle(PaperTone.muted).padding(20).allowsHitTesting(false)
                    }
                }
                .accessibilityLabel(Text("Текст документа"))
        } else {
            Text(hint.tr).font(.subheadline).foregroundStyle(Theme.muted).frame(maxWidth: .infinity).multilineTextAlignment(.center)
            PaperCard {
                if !own { Text("Например").font(.footnote.weight(.semibold)).foregroundStyle(PaperTone.muted).padding(.bottom, 8) }
                if pieces.isEmpty {
                    Text(verbatim: String(text.prefix(1_200))).font(.body).foregroundStyle(PaperTone.ink).fixedSize(horizontal: false, vertical: true)
                } else {
                    FlowLayout(spacing: 5) { ForEach(pieces) { word($0) } }
                }
            }
        }
    }

    private var hint: String {
        if own, !pieces.isEmpty, !pieces.contains(where: { $0.term != nil }) { return "Знакомых сокращений здесь не нашли. Поищите в словаре ниже." }
        return "Нажмите слово, которое не поняли"
    }

    @ViewBuilder private func word(_ piece: DocReading.Piece) -> some View {
        if let term = piece.term {
            let on = picked == term
            Button { Haptics.selection(); withAnimation(.snappy) { picked = on ? nil : term } } label: {
                HStack(spacing: 1) {
                    Text(verbatim: piece.text).font(.body.weight(.semibold)).foregroundStyle(PaperTone.ink)
                        .padding(.horizontal, 7).frame(minHeight: 30)
                        .background(on ? Theme.fill : PaperTone.amberTint, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    if !piece.tail.isEmpty { Text(verbatim: piece.tail).font(.body).foregroundStyle(PaperTone.ink) }
                }
                .tapArea(7, .vertical)
            }
            .buttonStyle(PressScaleStyle(scale: 0.95))
            .accessibilityHint(Text("Показать, что это"))
            .accessibilityAddTraits(on ? .isSelected : [])
        } else {
            Text(verbatim: piece.text).font(.body).foregroundStyle(PaperTone.ink).frame(minHeight: 30)
        }
    }

    private func meaning(_ term: DocGlossaryTerm) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: term.term).font(.cardTitle).foregroundStyle(Theme.ink)
            Text(term.meaning.tr).font(.callout).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var actions: some View {
        HStack(spacing: 10) {
            if editing {
                MaketButton(title: "Готово", icon: "checkmark", primary: true, fill: true) { typing = false; withAnimation(.snappy) { editing = false } }
            } else {
                PasteButton(payloadType: String.self) { strings in
                    guard let pasted = strings.first else { return }
                    Task { @MainActor in withAnimation(.snappy) { text = String(pasted.prefix(200_000)); editing = false } }
                }
                .buttonBorderShape(.capsule).tint(Theme.rgb(0x3E4045))
                MaketButton(title: own ? "Изменить текст" : "Написать", icon: "pencil", primary: false, fill: true) {
                    withAnimation(.snappy) { editing = true }
                    typing = true
                }
            }
        }
    }

    // MARK: Что за документ

    private func about(_ found: DocReadingScan) -> some View {
        DisclosureGroup {
            DocReadingDetails(type: found.type, text: text, marks: found.marks, terms: []).padding(.top, 10)
        } label: {
            SmetaFoldLabel(symbol: "text.viewfinder", title: found.confidence == .none ? "Что важно в тексте".tr : String(format: "Похоже на: %@".tr, found.type.title.tr),
                           detail: "что читать внимательно и где ловушки")
        }
        .disclosureCard()
    }

    // MARK: Словарь

    private var dictionary: some View {
        let found = DocReading.search(query)
        return VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Словарь")
            TextField("Найти: стяжка, КС-2, ППС", text: $query)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .padding(14).fieldSurface(14)
            if found.isEmpty {
                Text("Такого сокращения нет в словаре. Спросите Нику.").font(.subheadline).foregroundStyle(Theme.muted)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(found.enumerated()), id: \.element.id) { index, term in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(verbatim: term.term).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).frame(width: 104, alignment: .leading)
                            Text(term.meaning.tr).font(.subheadline).foregroundStyle(Theme.inkSecondary).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 10)
                        .overlay(alignment: .top) { if index > 0 { Rectangle().fill(Theme.hairline).frame(height: 1) } }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 4).softCard()
            }
        }
    }

    private func read() async {
        let own = self.own, source = own ? text : Self.sample
        if own { try? await Task.sleep(for: .milliseconds(300)) }
        guard !Task.isCancelled else { return }
        let found = await Task.detached(priority: .userInitiated) { (scan: own ? DocReadingScan(text: source) : nil, pieces: DocReading.pieces(of: source)) }.value
        guard !Task.isCancelled else { return }
        scan = found.scan
        pieces = found.pieces
        // Пример сразу показывает, что будет по касанию.
        picked = own ? found.pieces.lazy.compactMap(\.term).first { $0 == picked } : found.pieces.lazy.compactMap(\.term).first
    }
}

// MARK: - Закупка: кто покупает

struct SupplyPanel: View {
    let result: DocEstimateResult
    @ObservedObject var model: SmetaWorkspaceModel
    @State private var rulesOpen = false

    var body: some View {
        let lines = model.lines(result)
        let tax = SmetaWorkspaceModel.tax(result)
        let totals = SupplySplit.totals(estimateTotal: result.totals.typical.total, lines: lines, tax: tax)
        VStack(alignment: .leading, spacing: 10) {
            totalsCard(totals, deliveryInPercent: tax.deliveryPct > 0)
            rulesCard
            ForEach(lines) { line in row(line) }
            ForEach(result.machines) { item in machineRow(item) }
            clientListCard(lines)
        }
    }

    /// Доставка процентом уходит вместе с давальческим; рейсы считаются по всей закупке и остаются у подрядчика.
    private func totalsCard(_ totals: SupplyTotals, deliveryInPercent: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                GradientIconTile("person.2.fill", size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Кто что покупает").font(.cardTitle).foregroundStyle(Theme.ink)
                    Text(deliveryInPercent
                         ? "Материалы, которые покупаете вы, в оплату подрядчику не входят: она меньше вместе с доставкой, запасом и налогом на них.".tr
                         : "Материалы, которые покупаете вы, в оплату подрядчику не входят. Доставка рейсами остаётся в его оплате.".tr)
                        .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            figure("К оплате подрядчику", totals.contractorPay, Theme.ink)
            figure("Покупаете вы", totals.clientMaterials, Theme.sky)
            figure("Всего вы заплатите", totals.full, Theme.accent)
            if totals.undecided > 0 {
                Text(String(format: "Не решено на %@ — пока в оплате подрядчику".tr, CalculationEngine.money(totals.undecided)))
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.danger)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private func figure(_ title: String, _ value: Double, _ color: Color) -> some View {
        HStack {
            Text(title.tr).font(.subheadline).foregroundStyle(Theme.ink)
            Spacer(minLength: 8)
            Text(CalculationEngine.money(value)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(color)
        }
        .accessibilityElement(children: .combine)
    }

    private var rulesCard: some View {
        DisclosureGroup(isExpanded: $rulesOpen) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(SupplyCategory.allCases) { category in
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(category.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                            Text(category.examples.tr).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        partyMenu(model.workspace.rules[category]) { model.workspace.rules[category] = $0 }
                    }
                }
                if !model.workspace.overrides.isEmpty {
                    Button { model.workspace.overrides = [:] } label: {
                        Label(String(format: "Сбросить ручной выбор (%lld)".tr, model.workspace.overrides.count), systemImage: "arrow.uturn.backward")
                            .font(.footnote.weight(.semibold))
                    }
                    .buttonStyle(.quiet)
                }
            }
            .padding(.top, 10)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Правила по видам").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(String(format: "черновые — %@, чистовые — %@, оборудование — %@".tr,
                            model.workspace.rules.rough.short.tr, model.workspace.rules.finish.short.tr, model.workspace.rules.equipment.short.tr))
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .tint(Theme.accent)
        .padding(14).softCard(radius: 18)
    }

    private func partyColor(_ party: SupplyParty) -> Color {
        switch party {
        case .contractor: return Theme.accent
        case .client: return Theme.sky
        case .undecided: return Theme.danger
        }
    }

    private func partyMenu(_ party: SupplyParty, set: @escaping (SupplyParty) -> Void) -> some View {
        Menu {
            ForEach(SupplyParty.allCases) { option in
                Button { Haptics.selection(); set(option) } label: {
                    if option == party { Label(option.title.tr, systemImage: "checkmark") } else { Text(option.title.tr) }
                }
            }
        } label: {
            Text(party.short.tr).font(.footnote.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 6).tapArea(8, .vertical)
                .background(partyColor(party).opacity(0.14), in: MaketPlate()).foregroundStyle(partyColor(party))
        }
        .accessibilityLabel(String(format: "Кто покупает: %@".tr, party.title.tr))
    }

    private func row(_ line: SupplyLine) -> some View {
        let item = result.materials.first { $0.key == line.input.key }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 12) {
                GradientIconTile(line.category == .equipment ? "shower.fill" : line.category == .finish ? "paintpalette.fill" : "shippingbox.fill",
                                 palette: line.party == .client ? .blue : .amber, size: 36)
                VStack(alignment: .leading, spacing: 4) {
                    Text(line.input.name.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text("\(CalculationEngine.format(line.input.quantity)) \(line.input.unit) × \(item?.price?.hasPrice == true ? CalculationEngine.unitMoney(line.input.unitPrice) : "нет цены".tr)\(Self.expert(item?.price))")
                        .font(.footnote).foregroundStyle(Theme.muted)
                    Text(line.why.tr).font(.footnote).foregroundStyle(Theme.inkSecondary)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 6) {
                    Text(CalculationEngine.money(line.sum)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                    partyMenu(line.party) { model.workspace.overrides[line.input.key] = $0 }
                }
            }
            if let item {
                OwnPriceEditor(unit: item.unit, price: item.price, own: $model.workspace.ownPrices, key: SmetaPriceKey.material(name: item.name, unit: item.unit))
            }
            DocSourcesRow(price: item?.price)
        }
        .padding(14).softCard(radius: 18)
    }

    private func machineRow(_ item: DocPurchase) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 12) {
                GradientIconTile("truck.box.fill", palette: .orange, size: 36)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.name.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text("\(CalculationEngine.format(item.quantity)) \(item.unit) × \(item.price?.hasPrice == true ? CalculationEngine.unitMoney(item.price?.typical ?? 0) : "нет цены".tr) · \("подрядчик".tr)\(Self.expert(item.price))")
                        .font(.footnote).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 8)
                Text(CalculationEngine.money(item.quantity * (item.price?.typical ?? 0))).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
            }
            DocSourcesRow(price: item.price)
        }
        .padding(14).softCard(radius: 18)
    }

    /// Чья цена: своя или обычная, без предложений города.
    private static func expert(_ price: DocPrice?) -> String {
        if price?.own == true { return " · " + "ваша цена".tr }
        return price?.estimated == true ? " · " + "ориентир".tr : ""
    }

    @ViewBuilder private func clientListCard(_ lines: [SupplyLine]) -> some View {
        let text = SupplySplit.clientList(title: result.title.tr, lines: lines, format: { CalculationEngine.format($0) },
                                          money: { CalculationEngine.money($0) }, translate: { $0.tr })
        if !text.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    GradientIconTile("list.bullet.clipboard.fill", palette: .blue, size: 36)
                    Text("Материалы, которые покупаете вы").font(.cardTitleSmall).foregroundStyle(Theme.ink)
                }
                Text(text).font(.footnote).foregroundStyle(Theme.ink).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                MaketButtonRow {
                    Button { UIPasteboard.general.string = text; Haptics.selection() } label: { SecondaryActionLabel(title: "Скопировать", icon: "doc.on.doc") }
                    ShareLink(item: text) { SecondaryActionLabel(title: "Отправить", icon: "square.and.arrow.up") }
                }
                .buttonStyle(PremiumPressStyle())
                Text("Когда привезут — впишите в «График и риски»: будет видно, не сдвинет ли это срок.")
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
        }
    }
}

// MARK: - График и риски по договору

struct ContractRiskView: View {
    let result: DocEstimateResult
    @ObservedObject var model: SmetaWorkspaceModel
    @State private var today = Calendar.current.startOfDay(for: Date())

    /// День мастера — по городу сметы, как в графике КП (ProposalExportSheet.dayRate): цены работ в смете местные,
    /// и московский ориентир укоротил бы этапы. Его же показывает карточка графика.
    private var terms: ContractTerms {
        var t = model.workspace.terms ?? ContractTerms(start: Calendar.current.date(byAdding: .day, value: 7, to: today) ?? today)
        t.dayRate = ProposalExportSheet.dayRate(for: result)
        return t
    }
    private func setTerms(_ change: (inout ContractTerms) -> Void) {
        var t = terms
        change(&t)
        model.workspace.terms = t
    }
    /// Кто покупает по текущей «Закупке» — для поставок из неё (id поставки — ключ материала): один источник правды.
    private static func parties(_ lines: [SupplyLine]) -> [String: SupplyParty] {
        Dictionary(lines.map { ($0.input.key, $0.party == .client ? SupplyParty.client : .contractor) }, uniquingKeysWith: { first, _ in first })
    }
    /// `price` — цена договора: итог сметы без давальческого (как «К оплате подрядчику» в «Закупке») — база неустойки.
    private func analyze(parties: [String: SupplyParty], price: Double) -> ContractRisk {
        let deliveries = model.workspace.deliveries.map { delivery -> Delivery in
            var linked = delivery
            if let party = parties[delivery.id] { linked.party = party }
            return linked
        }
        return ContractSchedule.analyze(works: SmetaWorkspaceModel.scheduleWorks(result), terms: terms, deliveries: deliveries,
                                        estimateTotal: price, dayOverrides: model.workspace.dayOverrides, today: today,
                                        date: { $0.formatted(.dateTime.day().month(.abbreviated)) }, money: { CalculationEngine.money($0) },
                                        number: { Self.number($0) })
    }
    /// Проценты и дни в текстах: «0,1» по-русски, «0.1» по-английски; без разделителя тысяч.
    static func number(_ value: Double) -> String {
        let f = NumberFormatter()
        f.locale = AppLanguage.isRussian ? Locale(identifier: "ru_RU") : .current
        f.numberStyle = .decimal
        f.usesGroupingSeparator = false
        f.minimumFractionDigits = 0
        f.maximumFractionDigits = 2
        return f.string(from: NSNumber(value: value)) ?? ContractSchedule.format(value)
    }
    /// Неустойка в день, %: до 0,1 — по 0,01; дальше крупнее — до 3 % в день.
    static let penaltyRates: [Double] = [0, 0.01, 0.02, 0.03, 0.04, 0.05, 0.06, 0.07, 0.08, 0.09, 0.1, 0.15, 0.2, 0.25, 0.3,
                                         0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 1, 1.5, 2, 2.5, 3]
    /// Ближайшая ступень к сохранённому значению.
    static func penaltyIndex(_ rate: Double) -> Int {
        penaltyRates.indices.min { abs(penaltyRates[$0] - rate) < abs(penaltyRates[$1] - rate) } ?? 0
    }
    static func penaltyRate(at index: Int) -> Double { penaltyRates[max(0, min(index, penaltyRates.count - 1))] }

    var body: some View {
        let lines = model.lines(result)
        let parties = Self.parties(lines)
        let price = SupplySplit.totals(estimateTotal: result.totals.typical.total, lines: lines, tax: SmetaWorkspaceModel.tax(result)).contractorPay
        let risk = analyze(parties: parties, price: price)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if model.id == nil { InfoNote(text: SmetaWorkspaceModel.unsavedNote) }
                if risk.expected.stages.isEmpty {
                    InfoNote(text: "В смете нет работ с ценой — график не из чего построить.")
                } else {
                    WorkScheduleSummaryCard(schedule: Self.workSchedule(risk.expected), works: result.totals.typical.works)
                }
                outcomeCard(risk)
                if !risk.issues.isEmpty { risksCard(risk) }
                contractCard(price: price)
                deliveriesCard(parties)
                if !risk.expected.stages.isEmpty { WorkScheduleStagesCard(schedule: Self.workSchedule(risk.expected)) }
                stageDaysCard(risk)
                Text("Справочно, не юридическая консультация. Сроки, неустойку и порядок уведомлений проверяйте по тексту вашего договора.")
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .pageTitle("График и риски".tr)
        .onAppear {
            today = Calendar.current.startOfDay(for: Date())
            if !model.workspace.deliveriesSeeded {
                model.workspace.deliveries = Delivery.suggest(from: model.lines(result))
                model.workspace.deliveriesSeeded = true
            }
        }
    }

    /// Готовые компоненты графика студии — из нашего расчёта.
    static func workSchedule(_ s: SmetaSchedule) -> WorkSchedule {
        let stages = s.stages.compactMap { item -> WorkSchedule.Stage? in
            guard let stage = WorkStage(rawValue: item.stage.rawValue) else { return nil }
            return WorkSchedule.Stage(stage: stage, crewDays: item.crewDays, days: item.days, waitDays: item.waitDays, start: item.start, end: item.end)
        }
        return WorkSchedule(stages: stages, crewDays: s.crewDays, start: s.start, end: s.end, crewSize: s.crewSize,
                            dayRateCost: (s.crewDays * s.dayRate).rounded(), dayRate: s.dayRate)
    }

    private func day(_ date: Date) -> String { date.formatted(.dateTime.day().month(.abbreviated).year()) }

    private func outcomeCard(_ risk: ContractRisk) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                GradientIconTile(risk.overdueDays ?? 0 > 0 ? "exclamationmark.triangle.fill" : "checkmark.seal.fill",
                                 palette: risk.overdueDays ?? 0 > 0 ? .pink : .green, size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text(outcomeTitle(risk)).font(.cardTitle).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    if let deadline = terms.deadline {
                        Text(String(format: "Срок по договору: %@".tr, day(deadline))).font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
            }
            line("Без задержек поставок", day(risk.ideal.end))
            line("С поставками подрядчика", day(risk.contractorOnly.end))
            line("Со всеми поставками", day(risk.expected.end))
            if risk.penaltyWorst > 0 {
                Divider()
                line("Неустойка, если сдвиг не оформлен", CalculationEngine.money(risk.penaltyWorst), color: Theme.danger)
                line("Неустойка за дни подрядчика", CalculationEngine.money(risk.penaltyContractor))
                if risk.clientDays > 0 {
                    Text(String(format: "%lld дн. из-за поставок заказчика: по договору риск сдвига на заказчика, если вы письменно предупредили его заранее.".tr, risk.clientDays))
                        .font(.footnote).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private func outcomeTitle(_ risk: ContractRisk) -> String {
        guard let overdue = risk.overdueDays else { return "Укажите срок по договору".tr }
        return overdue > 0 ? String(format: "Просрочка ≈ %lld дн.".tr, overdue) : "Укладываемся в срок".tr
    }

    private func line(_ title: String, _ value: String, color: Color = Theme.ink) -> some View {
        HStack {
            Text(title.tr).font(.subheadline).foregroundStyle(Theme.ink)
            Spacer(minLength: 8)
            Text(value).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(color)
        }
        .accessibilityElement(children: .combine)
    }

    private func risksCard(_ risk: ContractRisk) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                GradientIconTile("calendar.badge.exclamationmark", palette: .orange, size: 38)
                Text("Конфликты и риски").font(.cardTitle).foregroundStyle(Theme.ink)
            }
            ForEach(risk.issues) { issue in
                SmetaIssueRow(severity: issue.severity.rawValue, text: issue.text.tr, hint: issue.hint?.tr)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private func contractCard(price: Double) -> some View {
        let t = terms
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                GradientIconTile("doc.text.fill", palette: .violet, size: 38)
                Text("Договор").font(.cardTitle).foregroundStyle(Theme.ink)
            }
            DatePicker("Начало работ".tr, selection: Binding(get: { t.start }, set: { v in setTerms { $0.start = v } }), displayedComponents: .date)
            Toggle("Срок окончания по договору".tr, isOn: Binding(get: { t.deadline != nil }, set: { on in
                setTerms { $0.deadline = on ? (Calendar.current.date(byAdding: .day, value: 60, to: $0.start) ?? $0.start) : nil }
            }))
            if let deadline = t.deadline {
                DatePicker("Окончание".tr, selection: Binding(get: { deadline }, set: { v in setTerms { $0.deadline = v } }), displayedComponents: .date)
            }
            Stepper(value: Binding(get: { Self.penaltyIndex(t.penaltyPctPerDay) }, set: { i in setTerms { $0.penaltyPctPerDay = Self.penaltyRate(at: i) } }),
                    in: 0...(Self.penaltyRates.count - 1)) {
                Text(String(format: "Неустойка: %@ %% в день".tr, Self.number(t.penaltyPctPerDay)))
            }
            Stepper(value: Binding(get: { t.penaltyCapPct }, set: { v in setTerms { $0.penaltyCapPct = v } }), in: 0...100, step: 1) {
                Text(t.penaltyCapPct > 0 ? String(format: "Предел: %@ %% от цены".tr, Self.number(t.penaltyCapPct)) : "Предел: нет".tr)
            }
            Text(String(format: "База неустойки — цена договора без давальческого: %@".tr, CalculationEngine.money(t.penaltyBase ?? price)))
                .font(.footnote).foregroundStyle(Theme.muted)
            Stepper(value: Binding(get: { t.crewSize }, set: { v in setTerms { $0.crewSize = v } }), in: 1...12) {
                Text(String(format: "Бригада: %lld чел.".tr, t.crewSize))
            }
            Toggle("Работаем по субботам".tr, isOn: Binding(get: { t.workSaturdays }, set: { v in setTerms { $0.workSaturdays = v } }))
        }
        .font(.subheadline).foregroundStyle(Theme.ink).tint(Theme.accent)
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private func deliveriesCard(_ parties: [String: SupplyParty]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                GradientIconTile("shippingbox.and.arrow.backward.fill", palette: .teal, size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Поставки").font(.cardTitle).foregroundStyle(Theme.ink)
                    Text("Оборудование и чистовые — с реальными сроками. Этап не начнётся раньше, чем их привезут.")
                        .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            ForEach(rows: $model.workspace.deliveries) { $delivery in
                DeliveryEditor(delivery: $delivery, today: today, linkedParty: parties[delivery.id],
                               setLinkedParty: { model.workspace.overrides[delivery.id] = $0 }) {
                    UndoCenter.shared.remove(delivery.id, from: \.workspace.deliveries, of: model, .delivery)
                }
                Divider()
            }
            MaketButtonRow {
                Button {
                    Haptics.selection()
                    model.workspace.deliveries.append(Delivery(id: UUID().uuidString, name: "Поставка".tr, party: .client, stage: .finish, leadDays: 10))
                } label: { SecondaryActionLabel(title: "Добавить", icon: "plus") }
                Button {
                    Haptics.selection()
                    let known = Set(model.workspace.deliveries.map(\.id))
                    model.workspace.deliveries += Delivery.suggest(from: model.lines(result)).filter { !known.contains($0.id) }
                } label: { SecondaryActionLabel(title: "Из закупки", icon: "cart") }
            }
            .buttonStyle(PremiumPressStyle())
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private func stageDaysCard(_ risk: ContractRisk) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 10) {
                Text("Срок этапа считается по стоимости работ: работы ÷ день мастера ÷ людей в команде. Знаете точнее — задайте сами.")
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                ForEach(risk.ideal.stages) { stage in
                    let key = stage.stage.rawValue
                    let fixed = model.workspace.stageDays[key]
                    Stepper(value: Binding(get: { fixed ?? stage.days }, set: { model.workspace.stageDays[key] = $0 }), in: 1...365) {
                        HStack {
                            Text(stage.stage.title.tr)
                            Spacer(minLength: 6)
                            Text(String(format: "%lld раб. дн.".tr, fixed ?? stage.days)).monospacedDigit()
                                .foregroundStyle(fixed == nil ? Theme.muted : Theme.accent)
                        }
                    }
                }
                if !model.workspace.stageDays.isEmpty {
                    Button("Вернуть расчётные сроки".tr) { model.workspace.stageDays = [:] }.font(.footnote.weight(.semibold)).buttonStyle(.quiet)
                }
            }
            .padding(.top, 10)
        } label: {
            Text("Сроки этапов").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
        }
        .font(.subheadline).tint(Theme.accent)
        .padding(14).softCard(radius: 18)
    }
}

/// Одна поставка: название, кто везёт, к какому этапу, статус, срок или дата.
struct DeliveryEditor: View {
    @Binding var delivery: Delivery
    let today: Date
    /// Поставка из «Закупки» (id — ключ материала): кто покупает — оттуда, а смена здесь — ручной выбор там.
    var linkedParty: SupplyParty? = nil
    var setLinkedParty: (SupplyParty) -> Void = { _ in }
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Что везут".tr, text: $delivery.name).font(.subheadline.weight(.semibold))
                Button(role: .destructive, action: onDelete) { Image(systemName: "trash").accessibilityLabel("Удалить") }
                    .buttonStyle(.plain).foregroundStyle(Theme.muted)
            }
            HStack(spacing: 8) {
                chip((linkedParty ?? delivery.party).short) {
                    ForEach([SupplyParty.client, .contractor]) { p in
                        Button(p.title.tr) {
                            delivery.party = p
                            if linkedParty != nil { setLinkedParty(p) }
                        }
                    }
                }
                chip(delivery.stage.title) {
                    ForEach(SmetaStage.allCases) { s in Button(s.title.tr) { delivery.stage = s } }
                }
                chip(delivery.status.title) {
                    ForEach(Delivery.Status.allCases, id: \.self) { s in
                        Button(s.title.tr) {
                            delivery.status = s
                            if s == .ordered && delivery.orderedOn == nil { delivery.orderedOn = today }
                            // Привезли — дата не позже сегодняшней: обещанная дата в будущем больше не держит этап.
                            if s == .delivered, delivery.eta.map({ Calendar.current.startOfDay(for: $0) > today }) ?? true { delivery.eta = today }
                        }
                    }
                }
            }
            Toggle("Дата известна".tr, isOn: Binding(get: { delivery.eta != nil }, set: { on in
                delivery.eta = on ? delivery.expected(today: today) : nil
            }))
            if let eta = delivery.eta {
                DatePicker(delivery.status == .delivered ? "Привезли".tr : "Привезут".tr,
                           selection: Binding(get: { eta }, set: { delivery.eta = $0 }), displayedComponents: .date)
            } else {
                Stepper(value: $delivery.leadDays, in: 0...180) {
                    Text(String(format: "Срок поставки: %lld дн. после заказа".tr, delivery.leadDays))
                }
                Text(String(format: "Ожидаем: %@".tr, delivery.expected(today: today).formatted(.dateTime.day().month(.abbreviated))))
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .font(.subheadline).foregroundStyle(Theme.ink).tint(Theme.accent)
    }

    private func chip<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        Menu { content() } label: {
            Text(title.tr).font(.footnote.weight(.semibold)).lineLimit(1).padding(.horizontal, 10).padding(.vertical, 6)
                .background(Theme.accentTint, in: MaketPlate()).foregroundStyle(Theme.orange)
        }
    }
}
