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
    @Published var workspace: SmetaWorkspace { didSet { if workspace != oldValue { save() } } }
    private static var pruned = false

    static var folder: URL {
        SmetaWorkspaceStore.folder(documents: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0])
    }

    init(id: String?) {
        self.id = id
        if !Self.pruned {
            Self.pruned = true
            let center = DocEstimateCenter.shared
            SmetaWorkspaceStore.prune(folder: Self.folder) { id in center.hasResult(id) || center.running.contains { $0.id == id } }
        }
        workspace = id.map { SmetaWorkspaceStore.load(id: $0, folder: Self.folder) } ?? SmetaWorkspace()
    }

    private func save() {
        guard let id else { return }
        SmetaWorkspaceStore.save(workspace, id: id, folder: Self.folder)
    }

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
    static func scheduleWorks(_ r: DocEstimateResult) -> [ScheduleWork] {
        r.sections.flatMap(\.items).map {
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
                .font(.caption).foregroundStyle(severity == "critical" ? Theme.danger : Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            if let hint, !hint.isEmpty {
                Text(hint).font(.caption2).foregroundStyle(Theme.muted).padding(.leading, 24).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Как читать документ (экран загрузки)

/// Под каждым документом: что это за документ, что в нём читать, что пропустить, где ловушки; найденные пометки и термины.
struct DocReadingCard: View {
    @Binding var doc: DocAttachment
    @State private var open = false
    /// Тип считаем один раз на документ (регулярные выражения по тексту), а не на каждую перерисовку экрана.
    @State private var detected: (type: DocReadingType, confidence: DocReading.Confidence) = (.other, .none)

    private var text: String { doc.text.isEmpty ? doc.pages.map(\.text).joined(separator: "\n") : doc.text }
    private var suggestedKind: DocKind? {
        let d = detected
        guard d.confidence == .high || d.confidence == .medium, let kind = DocKind(rawValue: d.type.serverKind), kind != doc.kind else { return nil }
        return kind
    }

    var body: some View {
        let d = detected
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "text.viewfinder").foregroundStyle(Theme.accent)
                Text(d.confidence == .none ? "Тип не определён — выберите вручную".tr
                     : String(format: "Похоже на: %@ · %@".tr, d.type.title.tr, d.confidence.title.tr))
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                Spacer(minLength: 4)
                if let kind = suggestedKind {
                    Button { Haptics.selection(); doc.kind = kind } label: {
                        Text(String(format: "Тип «%@»".tr, kind.short.tr)).font(.caption.weight(.bold))
                            .padding(.horizontal, 10).padding(.vertical, 5).background(Theme.accentTint, in: Capsule()).foregroundStyle(Theme.orange)
                    }
                    .buttonStyle(.plain)
                }
            }
            DisclosureGroup(isExpanded: $open) {
                DocReadingDetails(type: d.type, text: text).padding(.top, 8)
            } label: {
                Text("Как читать этот документ").font(.caption.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
            }
            .tint(Theme.accent)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .softCard(radius: 16)
        .task(id: doc.id) { detected = DocReading.classify(name: doc.name, text: text) }
    }
}

/// Памятка по типу + найденное в тексте: пометки (давальческое, «или аналог», «по факту»…) и термины с расшифровкой.
struct DocReadingDetails: View {
    let type: DocReadingType
    let text: String

    var body: some View {
        let guide = DocReading.guide(type)
        let marks = DocReading.marks(in: text)
        let terms = DocReading.terms(in: text)
        VStack(alignment: .leading, spacing: 10) {
            Text(guide.what.tr).font(.caption).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            block("Читать внимательно", icon: "eye.fill", color: Theme.success, guide.read)
            block("Можно пропустить", icon: "forward.fill", color: Theme.muted, guide.skip)
            block("Ловушки", icon: "exclamationmark.triangle.fill", color: Theme.danger, guide.traps)
            block("Что перенести в смету", icon: "arrow.down.doc.fill", color: Theme.accent, guide.toEstimate)
            if !marks.isEmpty {
                Text("Найдено в тексте").font(.caption.weight(.bold)).foregroundStyle(Theme.ink).padding(.top, 2)
                ForEach(marks) { mark in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(mark.label.tr).font(.caption2.weight(.bold)).foregroundStyle(color(mark.level))
                        (Text("…" + mark.before) + Text(mark.hit).bold().foregroundColor(color(mark.level)) + Text(mark.after + "…"))
                            .font(.caption).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else if text.isEmpty {
                Text("Текста в файле нет (скан или фото) — пометки найдёт сметчик при расчёте.").font(.caption2).foregroundStyle(Theme.muted)
            }
            if !terms.isEmpty {
                Text("Термины").font(.caption.weight(.bold)).foregroundStyle(Theme.ink).padding(.top, 2)
                ForEach(terms.prefix(12)) { term in
                    (Text(term.term).bold() + Text(" — " + term.meaning.tr)).font(.caption).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func color(_ level: DocMark.Level) -> Color {
        switch level {
        case .client: return Theme.sky
        case .contractor: return Theme.accent
        case .high: return Theme.danger
        case .medium: return Theme.assistant
        case .low: return Theme.inkSecondary
        }
    }

    @ViewBuilder private func block(_ title: String, icon: String, color: Color, _ lines: [String]) -> some View {
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Label(title.tr, systemImage: icon).font(.caption.weight(.bold)).foregroundStyle(color)
                ForEach(lines, id: \.self) { Text("• " + $0.tr).font(.caption).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }
}

/// Расшифровка любого текста: вставьте кусок документа или найдите термин — тип, пометки, сокращения. Без сети.
struct DocDecoderView: View {
    @State private var text = ""
    @State private var query = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Вставьте текст из сметы, чертежа, договора или ТЗ — покажем, что это за документ, что в нём важно и что значат сокращения. Работает без интернета.")
                    .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                TextEditor(text: $text)
                    .frame(minHeight: 140).scrollContentBackground(.hidden).foregroundStyle(Theme.ink)
                    .padding(10).softCard(radius: 18)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text("Например: «Устройство стяжки ЦПС М150 t=50 мм по ПГС… материал заказчика… или аналог»")
                                .font(.subheadline).foregroundStyle(Theme.muted.opacity(0.7)).padding(16).allowsHitTesting(false)
                        }
                    }
                if text.trimmingCharacters(in: .whitespacesAndNewlines).count > 3 {
                    let d = DocReading.classify(name: "", text: text)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 12) {
                            GradientIconTile("text.viewfinder", palette: .blue, size: 38)
                            Text(d.confidence == .none ? "Тип не определён".tr : String(format: "Похоже на: %@ · %@".tr, d.type.title.tr, d.confidence.title.tr))
                                .font(.cardTitleSmall).foregroundStyle(Theme.ink)
                        }
                        DocReadingDetails(type: d.type, text: text)
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
                }
                SectionHeader("Словарь сметчика")
                TextField("Найти: ВОР, КС-2, ПГС, ГЭСН…", text: $query)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(12).softCard(radius: 14)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(DocReading.search(query).prefix(40)) { term in
                        (Text(term.term).bold() + Text(" — " + term.meaning.tr)).font(.subheadline).foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Расшифровка документа".tr)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Проверка сметы (замечания без сети в той же карточке)

struct SmetaChecksList: View {
    let checks: [EstimateCheck]
    var body: some View {
        ForEach(checks) { check in
            SmetaIssueRow(severity: check.severity.rawValue, text: check.text.tr, hint: check.hint?.tr)
        }
    }
}

// MARK: - Закупка: кто покупает

struct SupplyPanel: View {
    let result: DocEstimateResult
    @ObservedObject var model: SmetaWorkspaceModel
    @State private var rulesOpen = false

    var body: some View {
        let lines = model.lines(result)
        let totals = SupplySplit.totals(estimateTotal: result.totals.typical.total, lines: lines, tax: SmetaWorkspaceModel.tax(result))
        VStack(alignment: .leading, spacing: 10) {
            totalsCard(totals, lines: lines)
            rulesCard
            ForEach(lines) { line in row(line) }
            ForEach(result.machines) { item in machineRow(item) }
            clientListCard(lines)
        }
    }

    private func totalsCard(_ totals: SupplyTotals, lines: [SupplyLine]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                GradientIconTile("person.2.fill", palette: .teal, size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Кто что покупает").font(.cardTitle).foregroundStyle(Theme.ink)
                    Text("Давальческое платит заказчик напрямую — оно уходит из оплаты подрядчику вместе с доставкой, запасом и налогом на него.")
                        .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            figure("К оплате подрядчику", totals.contractorPay, Theme.ink)
            figure("Давальческое (платит заказчик)", totals.clientMaterials, Theme.sky)
            figure("Полная стоимость для заказчика", totals.full, Theme.accent)
            if totals.undecided > 0 {
                Text(String(format: "Не решено на %@ — пока в оплате подрядчику".tr, CalculationEngine.money(totals.undecided)))
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.danger)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private func figure(_ title: String, _ value: Double, _ color: Color) -> some View {
        HStack {
            Text(title.tr).font(.subheadline).foregroundStyle(Theme.ink)
            Spacer(minLength: 8)
            Text(CalculationEngine.money(value)).font(.subheadline.weight(.heavy)).monospacedDigit().foregroundStyle(color)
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
                            Text(category.examples.tr).font(.caption2).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        partyMenu(model.workspace.rules[category]) { model.workspace.rules[category] = $0 }
                    }
                }
                if !model.workspace.overrides.isEmpty {
                    Button { model.workspace.overrides = [:] } label: {
                        Label(String(format: "Сбросить ручной выбор (%lld)".tr, model.workspace.overrides.count), systemImage: "arrow.uturn.backward")
                            .font(.caption.weight(.semibold))
                    }
                    .tint(Theme.accent)
                }
            }
            .padding(.top, 10)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Правила по видам").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(String(format: "черновые — %@, чистовые — %@, оборудование — %@".tr,
                            model.workspace.rules.rough.short.tr, model.workspace.rules.finish.short.tr, model.workspace.rules.equipment.short.tr))
                    .font(.caption).foregroundStyle(Theme.muted)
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
            Text(party.short.tr).font(.caption.weight(.bold)).padding(.horizontal, 10).padding(.vertical, 6).tapArea(8, .vertical)
                .background(partyColor(party).opacity(0.14), in: Capsule()).foregroundStyle(partyColor(party))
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
                    Text("\(CalculationEngine.format(line.input.quantity)) \(line.input.unit) × \(item?.price?.hasPrice == true ? CalculationEngine.money(line.input.unitPrice) : "нет цены".tr)")
                        .font(.caption).foregroundStyle(Theme.muted)
                    Text(line.why.tr).font(.caption2).foregroundStyle(Theme.inkSecondary)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 6) {
                    Text(CalculationEngine.money(line.sum)).font(.subheadline.weight(.heavy)).monospacedDigit().foregroundStyle(Theme.ink)
                    partyMenu(line.party) { model.workspace.overrides[line.input.key] = $0 }
                }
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
                    Text("\(CalculationEngine.format(item.quantity)) \(item.unit) × \(item.price?.hasPrice == true ? CalculationEngine.money(item.price?.typical ?? 0) : "нет цены".tr) · \("подрядчик".tr)")
                        .font(.caption).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 8)
                Text(CalculationEngine.money(item.quantity * (item.price?.typical ?? 0))).font(.subheadline.weight(.heavy)).monospacedDigit().foregroundStyle(Theme.ink)
            }
            DocSourcesRow(price: item.price)
        }
        .padding(14).softCard(radius: 18)
    }

    @ViewBuilder private func clientListCard(_ lines: [SupplyLine]) -> some View {
        let text = SupplySplit.clientList(title: result.title.tr, lines: lines, format: { CalculationEngine.format($0) },
                                          money: { CalculationEngine.money($0) }, translate: { $0.tr })
        if !text.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    GradientIconTile("list.bullet.clipboard.fill", palette: .blue, size: 36)
                    Text("Список покупок заказчику").font(.cardTitleSmall).foregroundStyle(Theme.ink)
                }
                Text(text).font(.caption).foregroundStyle(Theme.ink).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button { UIPasteboard.general.string = text; Haptics.selection() } label: { SecondaryActionLabel(title: "Скопировать", icon: "doc.on.doc") }
                    ShareLink(item: text) { SecondaryActionLabel(title: "Отправить", icon: "square.and.arrow.up") }
                }
                .buttonStyle(PremiumPressStyle())
                Text("Сроки поставок давальческого внесите в «График и риски»: так видно, не сдвигают ли они срок договора.")
                    .font(.caption2).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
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

    private var terms: ContractTerms {
        model.workspace.terms ?? ContractTerms(start: Calendar.current.date(byAdding: .day, value: 7, to: today) ?? today)
    }
    private func setTerms(_ change: (inout ContractTerms) -> Void) {
        var t = terms
        change(&t)
        model.workspace.terms = t
    }
    private var risk: ContractRisk {
        ContractSchedule.analyze(works: SmetaWorkspaceModel.scheduleWorks(result), terms: terms, deliveries: model.workspace.deliveries,
                                 estimateTotal: result.totals.typical.total, dayOverrides: model.workspace.dayOverrides, today: today,
                                 date: { $0.formatted(.dateTime.day().month(.abbreviated)) }, money: { CalculationEngine.money($0) })
    }

    var body: some View {
        let risk = self.risk
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if risk.expected.stages.isEmpty {
                    InfoNote(text: "В смете нет работ с ценой — график не из чего построить.")
                } else {
                    WorkScheduleSummaryCard(schedule: Self.workSchedule(risk.expected), works: result.totals.typical.works)
                }
                outcomeCard(risk)
                if !risk.issues.isEmpty { risksCard(risk) }
                contractCard
                deliveriesCard
                if !risk.expected.stages.isEmpty { WorkScheduleStagesCard(schedule: Self.workSchedule(risk.expected)) }
                stageDaysCard(risk)
                Text("Справочно, не юридическая консультация. Сроки, неустойку и порядок уведомлений проверяйте по тексту вашего договора.")
                    .font(.caption2).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("График и риски".tr)
        .navigationBarTitleDisplayMode(.inline)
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
                        Text(String(format: "Срок по договору: %@".tr, day(deadline))).font(.caption).foregroundStyle(Theme.muted)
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
                        .font(.caption).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true)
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
            Text(value).font(.subheadline.weight(.bold)).monospacedDigit().foregroundStyle(color)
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

    private var contractCard: some View {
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
            Stepper(value: Binding(get: { t.penaltyPctPerDay }, set: { v in setTerms { $0.penaltyPctPerDay = v } }), in: 0...1, step: 0.01) {
                Text(String(format: "Неустойка: %@ %% в день".tr, ContractSchedule.format(t.penaltyPctPerDay)))
            }
            Stepper(value: Binding(get: { t.penaltyCapPct }, set: { v in setTerms { $0.penaltyCapPct = v } }), in: 0...100, step: 1) {
                Text(t.penaltyCapPct > 0 ? String(format: "Предел: %@ %% от цены".tr, ContractSchedule.format(t.penaltyCapPct)) : "Предел: нет".tr)
            }
            Text(String(format: "База неустойки — итог сметы: %@".tr, CalculationEngine.money(t.penaltyBase ?? result.totals.typical.total)))
                .font(.caption).foregroundStyle(Theme.muted)
            Stepper(value: Binding(get: { t.crewSize }, set: { v in setTerms { $0.crewSize = v } }), in: 1...12) {
                Text(String(format: "Бригада: %lld чел.".tr, t.crewSize))
            }
            Toggle("Работаем по субботам".tr, isOn: Binding(get: { t.workSaturdays }, set: { v in setTerms { $0.workSaturdays = v } }))
        }
        .font(.subheadline).foregroundStyle(Theme.ink).tint(Theme.accent)
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private var deliveriesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                GradientIconTile("shippingbox.and.arrow.backward.fill", palette: .teal, size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Поставки").font(.cardTitle).foregroundStyle(Theme.ink)
                    Text("Оборудование и чистовые — с реальными сроками. Этап не начнётся раньше, чем их привезут.")
                        .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            ForEach($model.workspace.deliveries) { $delivery in
                DeliveryEditor(delivery: $delivery, today: today) {
                    model.workspace.deliveries.removeAll { $0.id == delivery.id }
                }
                Divider()
            }
            HStack(spacing: 10) {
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
                Text("Срок этапа считается по стоимости работ: работы ÷ день мастера ÷ бригада. Знаете точнее — задайте сами.")
                    .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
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
                    Button("Вернуть расчётные сроки".tr) { model.workspace.stageDays = [:] }.font(.caption.weight(.semibold)).tint(Theme.accent)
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
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Что везут".tr, text: $delivery.name).font(.subheadline.weight(.semibold))
                Button(role: .destructive, action: onDelete) { Image(systemName: "trash").accessibilityLabel("Удалить") }
                    .buttonStyle(.plain).foregroundStyle(Theme.muted)
            }
            HStack(spacing: 8) {
                chip(delivery.party.short) {
                    ForEach([SupplyParty.client, .contractor]) { p in Button(p.title.tr) { delivery.party = p } }
                }
                chip(delivery.stage.title) {
                    ForEach(SmetaStage.allCases) { s in Button(s.title.tr) { delivery.stage = s } }
                }
                chip(delivery.status.title) {
                    ForEach(Delivery.Status.allCases, id: \.self) { s in
                        Button(s.title.tr) {
                            delivery.status = s
                            if s == .ordered && delivery.orderedOn == nil { delivery.orderedOn = today }
                            if s == .delivered && delivery.eta == nil { delivery.eta = today }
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
                    .font(.caption).foregroundStyle(Theme.muted)
            }
        }
        .font(.subheadline).foregroundStyle(Theme.ink).tint(Theme.accent)
    }

    private func chip<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        Menu { content() } label: {
            Text(title.tr).font(.caption.weight(.bold)).lineLimit(1).padding(.horizontal, 10).padding(.vertical, 6)
                .background(Theme.accentTint, in: Capsule()).foregroundStyle(Theme.orange)
        }
    }
}
