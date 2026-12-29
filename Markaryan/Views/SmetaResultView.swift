import SwiftUI

// MARK: - Готовая смета: сумма → разделы → «Что дальше» → остальное
// Один экран на все сметы: по документам, дом, навес, ремонт. Показывает смету, как её видит человек (`chosen`): со своими
// ценами и строками, без убранного. Ту же смету получают файлы, закупка и график.

struct DocEstimateResultLoader: View {
    let id: String
    @Environment(\.openPlace) private var open
    var body: some View {
        if let result = DocEstimateCenter.shared.result(id) {
            DocEstimateResultView(result: result, saveID: id)
        } else {
            MaketEmptyState(symbol: "doc.questionmark", title: "Смета не найдена", text: "Её удалили или она на другом iPhone.", button: "Мои сметы", page: true) { open(.estimate) }
        }
    }
}

struct DocEstimateResultView: View {
    enum Tab: Hashable { case smeta, goods, sources }

    /// Смета, как её посчитали.
    let source: DocEstimateResult
    /// Номер в «Моих сметах»; nil — пример или смета, которая не записалась.
    let saveID: String?
    /// Предупреждение под суммой: «Смета не сохранилась…» (ключ).
    let note: String?

    @EnvironmentObject var store: AppStore
    @ObservedObject var center = DocEstimateCenter.shared
    @ObservedObject var links = ObjectLinks.shared
    @Environment(\.openPlace) var open
    /// Кто что покупает, свои цены и строки, договор и поставки этой сметы. Одна модель на смету: та же смета, открытая
    /// в другой вкладке, видит те же правки.
    @StateObject var workspace: SmetaWorkspaceModel
    @State var scoped: ScopedEstimate
    @State var tab = Tab.smeta
    @State var expanded: Set<String> = []
    @State var sheet: ResultSheet?
    @State var page: ResultPage?
    /// Листы документов, по которым считали: пока они есть на этом iPhone.
    @State var pages: [(doc: String, files: [URL])] = []
    @State private var exportFailed = false
    @State private var formatsOpen = false
    @State private var moreOpen = false
    /// Прежние свои цены дома предлагаем один раз.
    @AppStorage("house.oldPrices.asked") private var oldPricesAsked = false

    enum ResultSheet: Identifiable {
        case file(SharedFile)
        case proposal
        case object
        case ownWork
        /// Своя строка: поправить или добавить по замечанию.
        case line(SmetaOwnLine)
        case cutting(CADCanopy)
        /// «Откуда эта цифра»: лист, где написана строка.
        case source(DocSheetSource)

        var id: String {
            switch self {
            case .file(let file): return "file-\(file.id)"
            case .proposal: return "proposal"
            case .object: return "object"
            case .ownWork: return "work"
            case .line(let line): return line.id.uuidString
            case .cutting: return "cutting"
            case .source(let source): return "source-" + source.id
            }
        }
    }

    enum ResultPage: Hashable { case risks, house, metal, look, crew, shopping }

    init(result: DocEstimateResult, saveID: String? = nil, note: String? = nil) {
        source = result
        self.saveID = saveID
        self.note = note
        let model = SmetaWorkspaceModel.shared(id: saveID)
        _workspace = StateObject(wrappedValue: model)
        _scoped = State(initialValue: result.chosen(model.workspace))
    }

    var result: DocEstimateResult { scoped.result }
    var saved: SavedEstimate? { saveID.flatMap { id in center.saved.first { $0.id == id } } }
    var own: OwnEstimate? { saveID.flatMap(OwnEstimate.init(id:)) }
    private var t: DocTotals { result.totals.typical }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                sumCard
                if let note { Label(note.tr, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(Theme.danger) }
                oldPricesRow
                if own == .house, saved?.answers != nil { lookRow }
                if let timeline { MoneyTimelineCard(timeline: timeline, onStart: setStart) }
                MaketSegments(selection: $tab, items: [(.smeta, "Смета", nil), (.goods, "Закупка", nil), (.sources, "Источники", nil)], fill: true)
                switch tab {
                case .smeta: smetaTab
                case .goods: goodsTab
                case .sources: SmetaSourcesView(source: source, result: result)
                }
                nextCard
                formatsCard
                moreCard
            }
            .padding(20)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .maketPinned {
            VStack(spacing: 8) {
                if exportFailed {
                    Label("Не удалось сохранить файл. Попробуйте ещё раз.", systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(Theme.danger)
                }
                PrimaryButton(title: "Отправить смету", icon: "paperplane.fill") { share(DocEstimateExport.pdf(result)) }
            }
        }
        .screenBackground()
        .pageTitle("Смета")
        .helperScreen("Смета: \(result.title)", details: helperDetails)
        .showsResult(saveID.map { ResultAddress(.estimate, id: $0) })
        .navigationDestination(item: $page) { pageView($0) }
        .sheet(item: $sheet) { sheetView($0) }
        .onChange(of: workspace.workspace) { _, _ in rescope() }
        .onChange(of: source) { _, _ in rescope() }
        .task {
            guard let saveID, own == nil else { return }
            pages = await Task.detached(priority: .userInitiated) { DocEstimateCenter.sheets(saveID) }.value
        }
        .onAppear {
            rescope()
            syncTotal(scoped.result.totals.typical.total)
            if let saveID { links.autoLink(.docEstimate, id: saveID, title: result.title, subtitle: CalculationEngine.money(t.total), store: store) }
        }
    }

    /// Лист, где написана эта строка; своя строка, техника и смета по размерам — nil.
    func sheet(of work: DocWork) -> DocSheetSource? {
        guard !pages.isEmpty, work.added != true, work.section != DocEstimateResult.logisticsTitle, work.section != DocEstimateResult.ownTitle else { return nil }
        return DocSheetSource(id: work.id, name: work.name, unit: work.unit, quantity: work.quantity, refs: (work.sheets ?? []).map { ($0.doc, $0.sheet) }, docs: pages)
    }

    private var helperDetails: String {
        let sections = result.sections.map { "\($0.title) \(CalculationEngine.money($0.total))" }.joined(separator: "; ")
        return "Итого \(CalculationEngine.money(t.total)); разделы: " + sections
    }

    // MARK: Пересчёт

    /// Пересчёт после правки: один раз на изменение, а не на каждую перерисовку.
    private func rescope() {
        let next = source.chosen(workspace.workspace)
        guard next != scoped else { return }
        withAnimation(.spring(response: 0.45, dampingFraction: 0.9)) { scoped = next }
        syncTotal(next.result.totals.typical.total)
    }

    /// Список смет и строка сметы в объекте показывают ту же сумму, что и этот экран.
    private func syncTotal(_ total: Double) {
        guard let saveID else { return }
        center.setTotal(saveID, total)
        links.setSubtitle(.docEstimate, id: saveID, CalculationEngine.money(total))
    }

    func setScope(_ state: ScopeState, _ works: [DocWork]) {
        workspace.workspace.scope.set(state, works.map { DocEstimateResult.scopeKey($0) })
    }

    // MARK: Сумма

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(result.title.tr).sectionTitleStyle().fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            if !subtitle.isEmpty { Text(subtitle).captionStyle() }
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if let area = result.object?.area, area > 0 { parts.append(CalculationEngine.format(area) + " " + "м²".tr) }
        if let type = result.object?.type, !type.isEmpty { parts.append(type.tr.lowercased()) }
        if let saved { parts.append(saved.date.formatted(date: .abbreviated, time: .omitted)) }
        return parts.joined(separator: " · ")
    }

    private var slices: [SmetaSlice] {
        [SmetaSlice(title: "Работы", value: t.works, color: StudioSplitBar.worksColor),
         SmetaSlice(title: "Материалы", value: t.materials, color: StudioSplitBar.materialsColor),
         SmetaSlice(title: "Техника и доставка", value: t.machines + t.delivery, color: StudioSplitBar.furnitureColor),
         SmetaSlice(title: "Резерв и НДС", value: t.contingency + result.vatOnTop, color: Theme.faint)].filter { $0.value > 0 }
    }

    private var sumCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(MoneyText.short(t.total)).maketFont(38, .semibold, relativeTo: .largeTitle, digits: true).tracking(-1.4)
                    .foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.6)
                    .contentTransition(.numericText(value: t.total))
                Text(MoneyText.usual(result.totals.low.total, result.totals.high.total)).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                if let area = result.object?.area, area > 0 {
                    Text(String(format: "≈ %@ за м²".tr, MoneyText.short(t.total / area))).font(.subheadline).foregroundStyle(Theme.muted)
                }
            }
            SmetaSplit(slices: slices)
            if let withVAT = scoped.withVAT {
                PriceRow("Цена без НДС", sum: scoped.withoutVAT)
                PriceRow("Цена с НДС", sum: withVAT, separator: false)
            }
            if !scoped.options.isEmpty {
                Text(String(format: "Со всем, что по желанию: %@".tr, MoneyText.short(scoped.outcome.totalWithOptions))).font(.subheadline).foregroundStyle(Theme.muted)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(result.pricesText())
                if let saved, let missing = result.missingText(saved) { Text(missing) }
            }
            .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            if let edit = editPage {
                Button("Изменить размеры и отделку") { Haptics.tap(); page = edit }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .maketHero()
    }

    /// Дом и навес пересчитывают из их анкеты: свои цены, строки и «не считаем» переходят в новую смету.
    private var editPage: ResultPage? {
        guard saved?.answers != nil else { return nil }
        return own == .house ? .house : (own == .metal ? .metal : nil)
    }

    private var lookRow: some View {
        MaketActionGroup {
            MaketActionRow(symbol: "wand.and.stars", title: "Как будет выглядеть дом", detail: "картинка с фасадом и кровлей из сметы", priceKind: "imageEdit",
                           clip: "facade") { page = .look }
        }
    }

    // MARK: Сколько нужно сейчас

    /// По месяцам делим то, что строится дольше месяца. День начала — тот же, что в «Графике и рисках».
    private var timeline: MoneyTimeline? {
        let start = workspace.workspace.terms?.start ?? store.objectPriceSettings.startDate ?? Date()
        guard let made = MoneyTimeline(result.buildStages(dayRate: ProposalExportSheet.dayRate(for: result)), start: start), !made.isShort else { return nil }
        return made
    }

    private func setStart(_ date: Date) {
        var terms = workspace.workspace.terms ?? ContractTerms(start: date)
        terms.start = date
        workspace.workspace.terms = terms
    }

    // MARK: Прежние свои цены дома

    private var oldPrices: [String: Double] {
        guard own == .house, !oldPricesAsked else { return [:] }
        return HouseOldPrices.matching(store.workPriceOverrides, in: source)
    }

    @ViewBuilder private var oldPricesRow: some View {
        let old = oldPrices
        if !old.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text(String(format: "Ваши прежние цены: %lld".tr, old.count)).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text("Вы вписывали их в прежней смете дома. Поставить в эту?").font(.subheadline).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                MaketButtonRow {
                    MaketButton(title: "Применить", primary: false) {
                        workspace.workspace.ownPrices.merge(old) { mine, _ in mine }
                        oldPricesAsked = true
                    }
                    MaketButton(title: "Не нужно", primary: false) { oldPricesAsked = true }
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
        }
    }

    // MARK: Что дальше

    private var nextCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Что дальше")
            MaketActionGroup {
                if let saveID {
                    let object = links.object(of: .docEstimate, id: saveID)
                    MaketActionRow(symbol: object == nil ? "folder.badge.plus" : "folder.fill",
                                   title: store.objectName(object).map { String(format: "В объекте «%@»".tr, $0) } ?? "Сохранить в объект",
                                   detail: object == nil ? "будет на плитке «Смета»" : "переложить в другой", separator: true) { sheet = .object }
                }
                TenderStartButton(title: result.title, about: result.object?.summary ?? "", row: true) {
                    result.forMasters.sections.flatMap(\.items).map { TenderLineDraft(name: $0.name, unit: $0.unit, quantity: $0.quantity, market: $0.price?.typical) }
                }
            }
        }
    }

    // MARK: Файлы

    private var formatsCard: some View {
        DisclosureGroup(isExpanded: $formatsOpen) {
            VStack(spacing: 0) {
                MaketActionRow(symbol: "tablecells", title: "Книга Excel", detail: "с формулами: сводка, смета, всё по желанию — отдельно", value: "XLSX", separator: true) {
                    share(DocEstimateExport.xlsx(scoped))
                }
                MaketActionRow(symbol: "doc.plaintext", title: "Таблица CSV", detail: "для Numbers и Google Таблиц", value: "CSV", separator: true) { share(DocEstimateExport.csv(result)) }
                MaketActionRow(symbol: "list.bullet.rectangle", title: "Объём работ без цен", detail: "чтобы мастер назвал свою цену", value: "PDF", separator: true) {
                    share(DocEstimateExport.pdf(result, showPrices: false))
                }
                ShareLink(item: DocEstimateExport.scopeText(result)) {
                    MaketActionRowLabel(symbol: "text.alignleft", title: "Объём работ текстом", detail: "одним сообщением в мессенджер", separator: true)
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                MaketActionRow(symbol: "signature", title: "Предложение заказчику", detail: "если вы мастер: наценка, сроки, подпись") { sheet = .proposal }
            }
        } label: { SmetaFoldLabel(symbol: "square.and.arrow.up.on.square", title: "Другие форматы", detail: "Excel, таблица, объём работ без цен") }
            .disclosureCard()
    }

    func share(_ url: URL?) {
        guard let url else { exportFailed = true; return }
        exportFailed = false
        sheet = .file(SharedFile(url: url))
    }

    // MARK: Ещё

    private var moreCard: some View {
        DisclosureGroup(isExpanded: $moreOpen) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(spacing: 0) {
                    MaketActionRow(symbol: "person.2.fill", title: "Кого позвать", detail: "работы по специальностям", separator: true, clip: "crew") { page = .crew }
                    MaketActionRow(symbol: "calendar.badge.exclamationmark", title: "График и риски", detail: "сроки по разделам и что проверить в договоре", separator: true) { page = .risks }
                    EstimateToObjectRows(result: result, id: saveID)
                    if own == .metal, let canopy = CADCanopy(answers: saved?.answers) { CuttingRow { sheet = .cutting(canopy) } }
                }
                // Подрядчику — объём работ без цен: рыночная цена видна только вам, чтобы не подстраивать под неё предложение.
                ContractorLinkButton(title: result.title, text: { DocEstimateExport.scopeText(result) })
                PartnerOfferWithEstimate(category: partners, summary: partnerRequest, reference: t.works)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Ещё — для мастера").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    SmetaTaxRow(tax: scoped.tax) { workspace.workspace.scope.taxMode = $0.rawValue }
                }
            }
        } label: { SmetaFoldLabel(symbol: "ellipsis", title: "Ещё", detail: "кого позвать, график, бюджет, ссылка подрядчику, налоги") }
            .disclosureCard()
    }

    /// Кто делает такую работу — категория партнёров на сервере.
    private var partners: String {
        switch own {
        case .metal: "metal"
        case .house: "house"
        case .repair: "finishing"
        case nil: store.objectKind.inBuilding ? "finishing" : "house"
        }
    }

    /// Запрос подрядчику: объект, город и разделы работ — без рыночной суммы.
    private var partnerRequest: String {
        let sections = result.forMasters.sections.filter { $0.title != DocEstimateResult.logisticsTitle }.prefix(6).map(\.title).joined(separator: ", ")
        let city = result.city.trimmingCharacters(in: .whitespaces)
        var text: String = city.isEmpty
            ? String(format: "Здравствуйте! Посчитайте, пожалуйста, стоимость работ по объекту «%@»".tr, result.title)
            : String(format: "Здравствуйте! Посчитайте, пожалуйста, стоимость работ по объекту «%@», г. %@".tr, result.title, city)
        text += sections.isEmpty ? "." : ": " + sections + "."
        return text + " " + "Пришлю объёмы по каждой работе.".tr
    }

    // MARK: Страницы и листы

    @ViewBuilder private func pageView(_ page: ResultPage) -> some View {
        switch page {
        case .risks: ContractRiskView(result: result, model: workspace)
        case .house: HouseEstimateParamsView(from: saveID)
        case .metal: MetalEstimateParamsView(from: saveID)
        case .look: HouseLookPage(params: OwnEstimate.form(HouseParams.self, from: saved?.answers) ?? HouseParams())
        case .crew: SmetaCrewPage(result: result, key: saveID)
        case .shopping: ShoppingListView(importing: .estimate(key: "estimate-" + (saveID ?? result.title), title: result.title.tr, lines: goodsLines))
        }
    }

    @ViewBuilder private func sheetView(_ sheet: ResultSheet) -> some View {
        switch sheet {
        case .file(let file): ActivityShareSheet(items: [file.url])
        case .proposal: ProposalExportSheet(result: result, key: saveID ?? result.title)
        case .object: objectPicker
        case .ownWork:
            OwnWorkSheet { rate, count, _ in workspace.workspace.addOwn(rate.title, sum: rate.typical * count) }
        case .line(let line): lineSheet(line)
        case .cutting(let canopy): CADCanopySheet(canopy: canopy, title: result.title)
        case .source(let source): SheetSourceView(source: source)
        }
    }

    private var objectPicker: some View {
        NavigationStack {
            ObjectPickerSheet(title: "В какой объект", current: saveID.flatMap { links.object(of: .docEstimate, id: $0) }, linkKind: .docEstimate) { object in
                guard let saveID else { return }
                links.link(.docEstimate, id: saveID, to: object, title: result.title, subtitle: CalculationEngine.money(t.total))
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func lineSheet(_ line: SmetaOwnLine) -> some View {
        let isNew = !workspace.workspace.ownLines.contains { $0.id == line.id }
        return OwnLineSheet(line: line, isNew: isNew) { name, sum in
            if isNew { workspace.workspace.addOwn(name, sum: sum, hint: line.hint) } else { workspace.workspace.setOwn(line.id, name: name, sum: sum) }
        } remove: {
            guard let row = withAnimation(.snappy, { workspace.workspace.removeOwn(line.id) }) else { return }
            UndoCenter.shared.deleted("Строка убрана из сметы".tr) { [workspace] in workspace.workspace.putBackOwn(row) }
        }
    }

    // MARK: Закупка

    /// Материалы сметы строками закупки: количество и цена — уже со своими ценами и без убранного.
    private var goodsLines: [ShoppingSourceLine] {
        // Нормы сметы уже с запасом на отходы («Как считали»): общий запас списка к ним не прибавляется.
        result.materials.compactMap { item in
            var line = ShoppingImport.estimateLine(title: item.name, section: "", quantity: item.quantity, unit: item.unit, materialPrice: item.price?.typical ?? 0)
            line?.reserveIncluded = true
            return line
        }
    }

    @ViewBuilder private var goodsTab: some View {
        if own == .repair {
            // В быстром расчёте материалы — суммами по работам: что и сколько купить, считает «Закупка» по комнатам.
            MaketEmptyState(clip: "cart", title: "Что купить — по комнатам", text: "Плитка, краска, клей и сколько упаковок — в «Закупке».",
                            button: "Открыть закупку") { open(.shopping) }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if !goodsLines.isEmpty {
                    MaketButton(title: "Добавить в закупку", icon: "cart.badge.plus", primary: false, fill: true) { page = .shopping }
                }
                SupplyPanel(result: result, model: workspace)
            }
        }
    }
}

// MARK: - Детали суммы

struct SmetaSlice: Identifiable, Equatable {
    /// Русский ключ.
    let title: String
    let value: Double
    let color: Color
    var id: String { title }
}

/// Из чего сложилась сумма: одна полоса долями и подписи под ней. Цвета — как в смете студии.
struct SmetaSplit: View {
    let slices: [SmetaSlice]

    var body: some View {
        let sum = max(slices.reduce(0) { $0 + $1.value }, 1)
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(slices) { slice in
                        Rectangle().fill(slice.color).frame(width: max(3, (geo.size.width - CGFloat(slices.count - 1) * 2) * slice.value / sum))
                    }
                }
                .clipShape(MaketPlate(limit: 6))
            }
            .frame(height: 12)
            .accessibilityHidden(true)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 12, alignment: .topLeading)], alignment: .leading, spacing: 8) {
                ForEach(slices) { slice in legend(slice) }
            }
        }
    }

    private func legend(_ slice: SmetaSlice) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Circle().fill(slice.color).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 0) {
                Text(slice.title.tr).font(.subheadline).foregroundStyle(Theme.muted)
                Text(MoneyText.short(slice.value)).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Подпись свёрнутого блока: значок, название и что внутри.
struct SmetaFoldLabel: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(spacing: 12) {
            GradientIconTile(symbol, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(title.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(detail.tr).font(.subheadline).foregroundStyle(Theme.muted)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

extension View {
    /// Свёрнутый блок карточкой.
    func disclosureCard() -> some View { tint(Theme.accent).padding(16).softCard() }
}

/// Налоги сметы: можно сменить после расчёта — итог пересчитается.
struct SmetaTaxRow: View {
    let tax: TaxMode
    let onPick: (TaxMode) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Menu {
                ForEach(TaxMode.allCases) { mode in
                    Button { Haptics.selection(); onPick(mode) } label: {
                        if mode == tax { Label(mode.title.tr, systemImage: "checkmark") } else { Text(mode.title.tr) }
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Text("Налоги").font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                    Spacer(minLength: 8)
                    Text(tax.title.tr).font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.trailing)
                    Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
                }
                .frame(minHeight: 48).contentShape(Rectangle())
            }
            .accessibilityLabel(Text(String(format: "Налоги: %@".tr, tax.title.tr)))
            Text(tax.estimateHint.tr).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// «Как будет выглядеть дом»: картинка по размерам и отделке из сметы.
struct HouseLookPage: View {
    let params: HouseParams

    var body: some View {
        ScrollView { HouseVisualCard(params: params).padding(20).readableWidth() }
            .screenBackground()
            .pageTitle("Как будет выглядеть дом")
            .helperScreen("Как будет выглядеть дом")
    }
}

struct SmetaCrewPage: View {
    let result: DocEstimateResult
    var key: String? = nil

    var body: some View {
        ScrollView { DocCrewCard(result: result, key: key).padding(20).readableWidth() }
            .screenBackground()
            .pageTitle("Кого позвать")
            .helperScreen("Кого позвать по смете")
    }
}

// MARK: - «Раскрой для цеха» — у навеса

extension CADCanopy {
    /// Навес из ответов анкеты; ангар и забор — не навес.
    init?(_ p: MetalParams) {
        guard p.type == "canopy" else { return nil }
        let shapes: [String: Shape] = ["single": .shed, "gable": .gable, "arch": .vault]
        self.init(shape: shapes[p.roof] ?? .shed)
        span = p.width
        length = p.length
        height = p.height
    }

    init?(answers: String?) {
        guard let form = OwnEstimate.form(MetalParams.self, from: answers) else { return nil }
        self.init(form)
    }
}

struct CuttingRow: View {
    let action: () -> Void
    var body: some View {
        MaketActionRow(symbol: "scissors", title: "Раскрой для цеха", detail: "стойки, фермы, прогоны и сколько хлыстов", priceKind: "cadTruss", action: action)
    }
}
