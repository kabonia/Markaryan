import SwiftUI

// MARK: - «Калькуляторы»: выбор картинками, размеры из обмера, итог всегда внизу

/// Группы калькуляторов; у квартиры первой — «Отделка». Сверху — «Мои расчёты».
struct CalculatorsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var search = ""

    private var filtered: [CalculationKind] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return CalculationKind.allCases.filter { kind in
            query.isEmpty || [kind.title.tr, kind.summary.tr, kind.category.title.tr].contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    /// Отделку в квартире считают чаще фундамента.
    private var categories: [CalculationCategory] {
        guard store.objectKind.inBuilding else { return CalculationCategory.allCases }
        return [.finishing] + CalculationCategory.allCases.filter { $0 != .finishing }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if search.isEmpty {
                    MaketActionGroup {
                        PlaceRow(.myCalculations, "clock.arrow.circlepath", "Мои расчёты",
                                 store.calculations.isEmpty ? "сохранённые появятся здесь" : String(format: "Сохранено: %lld".tr, store.calculations.count), last: true)
                    }
                }
                ForEach(categories) { category in group(category) }
                if filtered.isEmpty { MaketEmptyState.nothingFound(search) }
                Text("Объёмы и цены предварительные. Конструкции и нагрузки проверяются по проекту.").captionStyle()
            }
            .padding(20)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.immediately)
        .screenBackground()
        .searchable(text: $search, prompt: Text("Бетон, плитка, забор…"))
        .navigationTitle("Калькуляторы").navigationBarTitleDisplayMode(.inline)
        .helperScreen("Калькуляторы").featureIntro(.calculators)
    }

    @ViewBuilder private func group(_ category: CalculationCategory) -> some View {
        let kinds = filtered.filter { $0.category == category }
        if !kinds.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(category.title)
                LazyVGrid(columns: AdaptiveGrid.tiles, spacing: 12) {
                    ForEach(kinds) { kind in
                        PlaceLink(place: .calculator(kind.rawValue)) { CalculatorTile(kind: kind, used: store.lastInputs[kind.rawValue] != nil) }
                            .buttonStyle(PressScaleStyle(scale: 0.97))
                    }
                }
            }
        }
    }
}

extension CalculationCategory {
    /// Цвет плитки группы калькуляторов.
    var palette: IconPalette {
        switch self {
        case .foundation: return .slate
        case .walls: return .orange
        case .roof: return .blue
        case .finishing: return .violet
        case .outdoor: return .green
        }
    }
}

extension CalculationKind {
    /// Живая картинка плитки (`DemoRenders/shelf-<имя>.mp4`).
    var clip: String {
        switch self {
        case .slab: return "slab"
        case .strip, .concreteMix: return "concrete"
        case .piles: return "piles"
        case .masonry: return "masonry"
        case .drywall: return "drywall"
        case .rebar: return "rebar"
        case .roof: return "house"
        case .archRoof: return "metal"
        case .insulation, .waterproofing: return "insulation"
        case .screed, .selfLeveling: return "screed"
        case .plaster, .primer: return "plaster"
        case .paint, .wallpaper: return "roller"
        case .tiles: return "tiles"
        case .laminate, .skirting: return "finish"
        case .slopes: return "template"
        case .electricPoints: return "hammer"
        case .fence: return "fence"
        }
    }
}

/// Плитка калькулятора: живая картинка, название и что посчитает.
struct CalculatorTile: View {
    let kind: CalculationKind
    let used: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                GradientIconTile(kind.icon, size: 56, clip: kind.clip)
                Spacer(minLength: 0)
                if used {
                    Image(systemName: "clock.arrow.circlepath").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                        .accessibilityLabel(Text("Есть сохранённые размеры"))
                }
            }
            Text(kind.title.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                .lineLimit(kind.title.tr.wordLines == 1 ? 1 : nil).minimumScaleFactor(0.8)
            Text(kind.summary.tr).font(.subheadline).foregroundStyle(Theme.muted)
        }
        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, minHeight: 148, alignment: .topLeading)
        .padding(14)
        .softCard()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Калькулятор

/// Размеры — из обмера одной кнопкой или вписать; на виду только они и цена, остальное — под «Уточнить». Итог закреплён внизу.
struct CalculatorView: View {
    @EnvironmentObject private var store: AppStore
    let kind: CalculationKind
    let measurementNote: String?
    private let initialValues: [String: String]
    @State private var values: [String: String]
    @State private var object = ""
    @State private var result: CalculationResult?
    @State private var error: String?
    @State private var saved = false
    /// Номер расчёта: один для «Моих расчётов», объекта и закупки. Сохранили и поменяли размеры — это уже другой расчёт.
    @State private var draftID = UUID()
    @State private var exportFile: SharedFile?
    @State private var didLoad = false
    @State private var refineOpen = false
    @State private var shopping = false
    /// «Сбросить к примеру»: на экране снова пример, хотя прошлые размеры записаны.
    @State private var isReset = false
    @ObservedObject private var prices = MaterialPrices.shared
    @FocusState private var focusedField: String?
    init(kind: CalculationKind, initialValues: [String: String] = [:], measurementNote: String? = nil) {
        self.measurementNote = measurementNote
        self.kind = kind
        self.initialValues = initialValues
        var values = Dictionary(kind.fields.map { ($0.id, $0.initial) }, uniquingKeysWith: { first, _ in first })
        values.merge(initialValues) { _, new in new }
        _values = State(initialValue: values)
        _result = State(initialValue: try? CalculationEngine.calculate(kind, values: values))
    }
    private var objectName: String { object.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? store.projectDisplayName : object }
    var snapshot: SavedCalculation? {
        result.map { SavedCalculation(id: draftID, date: Date(), object: objectName, kind: kind, values: values, result: $0, measurementNote: measurementNote) }
    }
    /// Текст подрядчику: что считали и объёмы — без цен материала и работы.
    private func partnerSummary(_ result: CalculationResult) -> String {
        let volumes: String = result.lines.map { $0.label.tr + ": " + $0.formatted }.joined(separator: "\n")
        let greeting: String = String(format: "Здравствуйте! Посчитал в приложении %@: «%@».".tr, Brand.name, kind.title.tr)
        return greeting + "\n" + volumes + "\n" + "Подскажите вашу цену за эти работы?".tr
    }
    /// «Вызвать мастера»: что считали и сколько — объёмы из расчёта, без цен.
    private func masterScope(_ result: CalculationResult) -> WorkScope {
        WorkScope(trade: Trade.classify(kind.title), title: kind.title.tr,
                  lines: result.lines.map { ScopeLine(name: $0.label, quantity: ($0.value * 100).rounded() / 100, unit: $0.unit) },
                  place: store.projectCityOrNil)
    }
    private func printableDocument(for result: CalculationResult) -> PrintableEstimate {
        let inputs = kind.fields.compactMap { field -> String? in
            guard let value = values[field.id], !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return "\(field.title): \(value) \(field.unit)"
        }
        var lines = result.lines.map { line in
            PrintableEstimateLine(section: "Результат", title: line.label, quantity: line.value, unit: line.unit, material: nil, labor: nil, total: nil)
        }
        // Работа по введённой цене — отдельной строкой, чтобы в PDF было видно объём и сумму.
        if let labor = result.labor {
            lines.append(PrintableEstimateLine(section: "Работа", title: kind.title, quantity: result.workQuantity ?? 0, unit: result.workUnit ?? "", material: nil, labor: labor, total: labor))
        }
        let priced = result.labor == nil
            ? "Стоимость указана только при заполненной цене материала; работы и доставка рассчитываются отдельной сметой."
            : "Стоимость — по введённым ценам материала и работы; доставка и сопутствующие материалы считаются отдельно."
        return PrintableEstimate(title: "Строительный расчёт: \(kind.title)", objectName: objectName, inputs: inputs, lines: lines,
                                 materialTotal: result.cost, laborTotal: result.labor, total: result.total, note: "Расчёт подготовлен по введённым данным. Формула: \(result.formula). \(priced)")
    }
    /// Цена работы из «Прайса работ» для поля «Цена работы»: ваша цена → рынок города → ориентир 2026 × регион.
    private var laborGuide: WorksPriceBook.Resolved? {
        guard let code = kind.laborCode else { return nil }
        let resolved = store.workPrice(code)
        return resolved.value > 0 ? resolved : nil
    }
    /// Подсказка под полем «Цена работы»: откуда цена и кнопка «Подставить».
    @ViewBuilder private func laborGuideRow(_ guide: WorksPriceBook.Resolved) -> some View {
        let price = CalculationEngine.format(guide.value)
        let unit = kind.laborUnit.replacingOccurrences(of: "₽/", with: "")
        let text: String = {
            switch guide.source {
            case .user: return String(format: "Ваша цена из «Прайса работ»: %@ ₽ за %@".tr, price, unit.tr)
            case .market: return String(format: "Цена вашего города: %@ ₽ за %@".tr, price, unit.tr)
            case .guide: return String(format: "Обычная цена в вашем городе: %@ ₽ за %@".tr, price, unit.tr)
            }
        }()
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(text).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if CalculationEngine.parse(values["labor"] ?? "") != guide.value {
                Button("Подставить") { Haptics.tap(); update("labor", CalculationEngine.inputText(guide.value)) }
                    .font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
                    .accessibilityLabel(Text(String(format: "Подставить цену работы %@ ₽".tr, price)))
            }
        }
    }
    /// Ошибка расчёта на языке приложения.
    private static func message(_ error: Error) -> String {
        (error as? CalculationFailure)?.text { $0.tr } ?? error.localizedDescription
    }
    /// Работают в объекте — расчёт сразу виден в нём и в его закупке, а не после открытия в «Моих расчётах».
    private func linkToObject(_ item: SavedCalculation) {
        ObjectLinks.shared.autoLink(.calculation, id: item.id.uuidString, title: item.kind.title,
                                    subtitle: item.result.lines.first.map { "\($0.label): \($0.formatted)" }, store: store)
    }
    private func update(_ id: String, _ text: String) {
        values[id] = text
        saved = false
        error = nil
        // Сразу пересчитываем: числа видны без кнопки.
        withAnimation(.snappy) { result = try? CalculationEngine.calculate(kind, values: values) }
    }
    // MARK: Что на экране

    /// Своих размеров ещё нет: ответ — пример.
    private var isExample: Bool { initialValues.isEmpty && (isReset || store.lastInputs[kind.rawValue] == nil) && kind.isExample(values) }
    private var refined: [FieldSpec] { kind.fields.filter { kind.refineFields.contains($0.id) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    GradientIconTile(kind.icon, size: 64, clip: kind.clip)
                    VStack(alignment: .leading, spacing: 2) {
                        // Название — в шапке: второй раз под ней не пишем.
                        Text(isExample ? "Впишите свои размеры" : "считает сразу, бесплатно").font(.headline)
                            .foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let measurementNote { InfoNote(text: measurementNote) }
                measuredRow
                sizesCard
                if kind == .tiles { tileCard }
                refineCard
                if let error { Label(error.tr, systemImage: "exclamationmark.circle").font(.subheadline).foregroundStyle(Theme.danger) }
                if let result {
                    CalculationResultPanel(result: result, example: exampleText)
                    if kind == .tiles { groutRow }
                    pricesCard(result)
                    nextCard(result)
                }
                Text(kind.note.tr).captionStyle()
            }
            .padding(20)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .maketPinned { bar }
        .screenBackground()
        .navigationTitle(kind.title.tr).pageTitleMode()
        .helperScreen("Калькулятор: \(kind.title)", details: kind.note).featureIntro(.calculator)
        .assistantScreen("calculator", title: kind.title.tr, tools: assistantTools, details: { assistantDetails }, handle: { action in voiceHandle(action) })
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Готово") { focusedField = nil } }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { Haptics.tap(); AssistantBus.shared.listen() } label: { Label("Вписать голосом", systemImage: "waveform") }
                    Button { resetToDefaults() } label: { Label("Сбросить к примеру", systemImage: "arrow.counterclockwise") }
                } label: { MaketMoreLabel() }
                .accessibilityLabel(Text("Ещё"))
            }
        }
        .sheet(item: $exportFile) { file in ActivityShareSheet(items: [file.url]) }
        .navigationDestination(isPresented: $shopping) { if let result { ShoppingListView(importing: shoppingLines(result)) } }
        .onChange(of: saved) { _, now in if !now { draftID = UUID() } }
        .onAppear(perform: load)
    }

    private var exampleText: String? {
        guard isExample, let size = kind.exampleSize else { return nil }
        return String(format: "Пример для %@ — впишите свои размеры".tr, size.value + " " + size.unit.tr)
    }

    private func load() {
        guard !didLoad else { return }
        didLoad = true
        // Последние сохранённые размеры этого калькулятора — если их не передали из обмера или истории.
        if initialValues.isEmpty, let remembered = store.lastInputs[kind.rawValue] {
            for field in kind.fields { if let value = remembered[field.id] { values[field.id] = value } }
            if let size = remembered[TileCalc.key] { values[TileCalc.key] = size }
        }
        // «Цена работы» — из прайса работ, если её ещё не вводили.
        if initialValues["labor"] == nil, store.lastInputs[kind.rawValue]?["labor"] == nil,
           (values["labor"] ?? "").trimmingCharacters(in: .whitespaces).isEmpty, let guide = laborGuide {
            values["labor"] = CalculationEngine.inputText(guide.value)
        }
        result = try? CalculationEngine.calculate(kind, values: values)
        store.track("calculator_\(kind.rawValue)")
    }

    // MARK: Взять из обмера

    private struct Measured: Identifiable {
        let id: String
        let title: String
        let values: [String: String]
    }

    /// Комнаты объекта, из которых этому калькулятору есть что взять; у плитки — отдельно пол и стены.
    private var measured: [Measured] {
        store.floorPlans.flatMap { plan -> [Measured] in
            let surfaces: [CalculatorSurface?] = kind.surfaces.isEmpty ? [nil] : kind.surfaces.map { $0 }
            return surfaces.compactMap { surface in
                guard let found = kind.values(from: plan, surface: surface ?? .floor) else { return nil }
                var parts = [plan.name.tr]
                if let surface { parts.append(surface.title.tr.lowercased()) }
                if let first = kind.sizeFields.first(where: { found[$0.id] != nil }), let value = found[first.id] { parts.append(value + " " + first.unit.tr) }
                return Measured(id: plan.id.uuidString + (surface?.rawValue ?? ""), title: parts.joined(separator: " · "), values: found)
            }
        }
    }

    @ViewBuilder private var measuredRow: some View {
        let rooms = measured
        if let only = rooms.first, rooms.count == 1 {
            Button { take(only) } label: { measuredFace(String(format: "Взять из обмера: %@".tr, only.title), menu: false) }
                .buttonStyle(PressScaleStyle(scale: 0.98))
        } else if !rooms.isEmpty {
            Menu { ForEach(rooms) { room in Button(room.title) { take(room) } } } label: { measuredFace("Взять из обмера".tr, menu: true) }
        }
    }

    private func measuredFace(_ title: String, menu: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "viewfinder").font(.body.weight(.semibold))
            Text(title).font(.body.weight(.semibold)).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            if menu { Image(systemName: "chevron.up.chevron.down").font(.subheadline.weight(.semibold)) }
        }
        .foregroundStyle(Theme.accentDeep)
        .padding(.horizontal, 14).frame(minHeight: 52)
        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
        .contentShape(Rectangle())
    }

    private func take(_ room: Measured) {
        focusedField = nil
        Haptics.success()
        for (id, value) in room.values { update(id, value) }
    }

    // MARK: Поля

    private var sizesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(kind.sizeFields) { fieldRow($0) }
            ForEach(kind.fields.filter { $0.id == "price" || $0.id == "labor" }) { fieldRow($0) }
        }
        .padding(16).softCard()
    }

    private func fieldRow(_ field: FieldSpec) -> some View {
        let optional = field.id == "price" || field.id == "labor"
        // Размеры примера — серым: видно, что это не ваши числа.
        let faded = isExample && !optional && values[field.id] == field.initial
        return VStack(alignment: .leading, spacing: 6) {
            Text(field.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
            HStack {
                TextField(optional ? "Не учитывать".tr : "0", text: Binding(get: { values[field.id] ?? "" }, set: { update(field.id, $0) }))
                    .keyboardType(.decimalPad).focused($focusedField, equals: field.id)
                    .font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(faded ? Theme.faint : Theme.ink)
                    .accessibilityLabel(Text(field.title.tr + ", " + field.unit.tr))
                Text(field.unit.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 14).frame(minHeight: 52).fieldSurface(14, focused: focusedField == field.id)
            if field.id == "labor", let guide = laborGuide { laborGuideRow(guide) }
            SurfaceShapeEntry(kind: kind, fieldID: field.id) { update($0, $1) }
        }
    }

    private var refineCard: some View {
        DisclosureGroup(isExpanded: $refineOpen) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(refined) { fieldRow($0) }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Название объекта").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    TextField(store.projectDisplayName, text: $object).textInputAutocapitalization(.sentences)
                        .padding(.horizontal, 14).frame(minHeight: 52).fieldSurface(14).onChange(of: object) { _, _ in saved = false }
                }
            }
            .padding(.top, 12)
        } label: { SmetaFoldLabel(symbol: "slider.horizontal.3", title: "Уточнить", detail: refinedText) }
            .disclosureCard()
    }

    /// «запас, упаковка…» — что внутри.
    private var refinedText: String {
        refined.prefix(3).map { $0.title.tr.lowercased() }.joined(separator: ", ")
    }

    // MARK: Плитка

    /// Размер лежит рядом с полями расчёта — вернулись к нему, и он тот же; «Другой» — nil.
    private var tileSize: TileCalc.Size? { TileCalc.size(values) }
    private var reserve: Double { CalculationEngine.parse(values["reserve"] ?? "") ?? TileCalc.straight }

    private var tileCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Размер плитки, см").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
            MaketSegments(selection: Binding(get: { tileSize?.title ?? "" }, set: { pick($0) }), items: TileCalc.sizes.map { ($0.title, $0.title, nil) } + [("", "Другой", nil)], fill: true)
            if tileSize == nil { Text("Сколько метров в упаковке — впишите в «Уточнить».").font(.subheadline).foregroundStyle(Theme.muted) }
            Toggle(isOn: Binding(get: { reserve >= TileCalc.diagonal }, set: { on in update("reserve", CalculationEngine.inputText(on ? TileCalc.diagonal : TileCalc.straight)) })) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Диагональ").font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text("запас 25 % вместо 10 %").font(.subheadline).foregroundStyle(Theme.muted)
                }
            }
            .frame(minHeight: 44)
        }
        .padding(16).softCard()
    }

    private func pick(_ title: String) {
        values[TileCalc.key] = title
        if let size = tileSize { update("package", CalculationEngine.inputText(size.pack)) } else { refineOpen = true }
    }

    private var grout: Double { tileSize.map { TileCalc.groutKg(area: CalculationEngine.parse(values["area"] ?? "") ?? 0, size: $0, reserve: reserve) } ?? 0 }
    private var hasGrout: Bool { WallMaterialApply.already("Затирка", store: store, except: "calc-" + draftID.uuidString) }

    @ViewBuilder private var groutRow: some View {
        if grout > 0 {
            PriceRow("Затирка", detail: hasGrout ? "уже есть в закупке" : "", text: hasGrout ? "хватит".tr : String(format: "%@ кг".tr, CalculationEngine.format(grout)), separator: false)
                .padding(.horizontal, 16).softCard()
        }
    }

    // MARK: Цены города

    @ViewBuilder private func pricesCard(_ result: CalculationResult) -> some View {
        if store.usesAIServer, !result.purchasableLines(for: kind).isEmpty {
            let fit = prices.fit(kind, result)
            let owner = MaterialPriceRecord.owner(calculator: kind)
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader("Цены города", note: fit?.rows.isEmpty == false ? fit?.city : nil, inCard: true)
                if let fit, !fit.rows.isEmpty { foundPrices(fit) }
                if prices.searching[owner] != nil {
                    AIWaitCard(.materialPrices, stage: "Ищем цены…", place: .kept)
                } else if fit == nil || fit?.missing.isEmpty == false { searchRow(result, owner: owner, count: fit?.missing.count ?? result.purchasableLines(for: kind).count) }
                if let failure = prices.failures[owner] {
                    Label(failure.text, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(Theme.danger)
                    if failure.needsTopUp { PlaceLink(place: .credits) { Text("Пополнить").font(.subheadline.weight(.semibold)).maketWordLink() } }
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
        }
    }

    @ViewBuilder private func foundPrices(_ fit: MaterialPriceFit) -> some View {
        Text(MoneyText.short(fit.total)).maketFont(30, .semibold, relativeTo: .title, digits: true).tracking(-0.8).foregroundStyle(Theme.ink)
        ForEach(fit.rows) { row in
            VStack(alignment: .leading, spacing: 4) {
                PriceRow(row.name, text: row.hasPrice ? MoneyText.full(row.total) : "не нашли".tr, separator: false)
                PriceSourceLinks(sources: row.sources ?? [], hasPrice: row.hasPrice)
            }
        }
        if let since = fit.since { Text(String(format: "Цены от %@".tr, since.formatted(.dateTime.day().month(.wide)))).font(.subheadline).foregroundStyle(Theme.muted) }
        ShareLink(item: pricedReport(fit)) { MaketButtonFace(title: "Отправить с ценами", icon: "paperplane", kind: .second) }.buttonStyle(PressScaleStyle(scale: 0.98))
    }

    @ViewBuilder private func searchRow(_ result: CalculationResult, owner: UUID, count: Int) -> some View {
        let block = store.priceCity.searchBlock
        PriceCityRow(plain: true)
        MaketButton(title: "Найти цены в магазинах", icon: "magnifyingglass", primary: false, fill: true) {
            prices.search(kind, result, city: store.projectCityOrNil)
        }
        .maketDisabled(block)
        if block == nil { PaidNote(kind: "priceEstimate25", items: min(FoundPrices.batch, count)) }
    }

    /// Расчёт с ценами — текстом для отправки.
    private func pricedReport(_ fit: MaterialPriceFit) -> String {
        var lines: [String] = [snapshot?.reportText { $0.tr } ?? "", "", String(format: "Цены · %@".tr, fit.city)]
        for item in fit.rows {
            var line = "• " + item.name.tr + ": " + (item.hasPrice ? CalculationEngine.money(item.total) : "нет цены".tr)
            if let url = item.sources?.first?.url { line += " — " + url }
            lines.append(line)
        }
        lines.append("Итого".tr + ": " + CalculationEngine.money(fit.total))
        return lines.joined(separator: "\n")
    }

    // MARK: Дальше

    /// Что купить — строками закупки; у плитки ещё и затирка, если её там нет.
    private func shoppingLines(_ result: CalculationResult) -> ShoppingImportPayload {
        var payload = ShoppingImportPayload.calculation(kind, result: result, values: values, key: "calc-" + draftID.uuidString)
        if kind == .tiles, grout > 0, !hasGrout { payload.lines.append(ShoppingSourceLine(name: "Затирка".tr, quantity: grout, unit: "кг", reserveIncluded: true)) }
        return payload
    }

    @ViewBuilder private func nextCard(_ result: CalculationResult) -> some View {
        MaketActionGroup {
            if !ShoppingImport.calculation(kind: kind, result: result, values: values).isEmpty {
                MaketActionRow(symbol: "cart.badge.plus", title: "Добавить в закупку", detail: "сколько упаковок купить", separator: true, clip: "cart") { shopping = true }
            }
            MaketActionRow(symbol: "doc.richtext", title: "Файл PDF", detail: "размеры, объёмы и суммы", separator: true) { exportPDF(result) }
            if let snapshot {
                ShareLink(item: snapshot.reportText { $0.tr }) { MaketActionRowLabel(symbol: "paperplane", title: "Отправить текстом", detail: "одним сообщением") }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
            }
        }
        CallMasterButton(scope: masterScope(result))
        // Подрядчику — объёмы без цен; своя сумма — только с «Указать мою оценку».
        PartnerOfferWithEstimate(category: kind.category.rawValue, summary: partnerSummary(result), reference: result.labor)
    }

    /// «20 упаковок · 24 500 ₽» и «Сохранить» — всегда на виду.
    private var bar: some View {
        VStack(spacing: 8) {
            if let result {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(Self.headline(result, kind: kind)).font(.body.weight(.semibold)).foregroundStyle(isExample ? Theme.muted : Theme.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let total = result.total { Text(MoneyText.short(total)).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(isExample ? Theme.muted : Theme.ink) }
                }
                .lineLimit(2).minimumScaleFactor(0.8)
                PrimaryButton(title: saved ? "Сохранено в «Мои расчёты»" : "Сохранить расчёт", icon: saved ? "checkmark" : "bookmark") { save() }.disabled(saved)
            } else {
                PrimaryButton(title: "Посчитать", icon: "equal") {
                    focusedField = nil
                    do { result = try CalculationEngine.calculate(kind, values: values); error = nil; saved = false }
                    catch { result = nil; self.error = Self.message(error); Haptics.warning() }
                }
            }
        }
    }

    /// Что купить — главным числом: «Упаковки к покупке: 20 шт.»; покупать нечего — первая величина расчёта.
    static func headline(_ result: CalculationResult, kind: CalculationKind) -> String {
        guard let line = result.purchasableLines(for: kind).first ?? result.lines.first else { return "" }
        return line.label.tr + ": " + CalculationEngine.format(line.value) + " " + line.unit.trUnit(line.value)
    }

    private func save() {
        guard !saved, let snapshot else { return }
        store.addCalculation(snapshot)
        linkToObject(snapshot)
        store.rememberInputs(values, for: kind)
        saved = true
        Haptics.success()
    }

    private func resetToDefaults() {
        values = Dictionary(kind.fields.map { ($0.id, $0.initial) }, uniquingKeysWith: { first, _ in first })
        result = try? CalculationEngine.calculate(kind, values: values)
        error = nil; saved = false; isReset = true
    }

    private func exportPDF(_ result: CalculationResult) {
        do { exportFile = SharedFile(url: try EstimatePDFRenderer.render(printableDocument(for: result))); store.registerMeaningfulAction(); store.track("pdf_calculation") }
        catch let renderError { error = "Не удалось подготовить PDF: \(renderError.localizedDescription)" }
    }
}

/// Итог калькулятора: главная величина крупно, остальные — строками, стоимость и «как рассчитано».
struct CalculationResultPanel: View {
    let result: CalculationResult
    /// «Пример для 25 м² — впишите свои размеры»; nil — размеры человека.
    var example: String? = nil
    @State private var formulaOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let first = result.lines.first { hero(first) }
            if result.lines.count > 1 {
                VStack(spacing: 0) {
                    let rest = Array(result.lines.dropFirst())
                    ForEach(Array(rest.enumerated()), id: \.element.id) { index, line in
                        PriceRow(line.label, text: CalculationEngine.format(line.value) + " " + line.unit.trUnit(line.value), separator: index < rest.count - 1)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 4).softCard()
            }
            DisclosureGroup(isExpanded: $formulaOpen) {
                Text(result.formula.tr).font(.subheadline).foregroundStyle(Theme.muted).padding(.top, 10).frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                Text("Как рассчитано").font(.body.weight(.semibold)).foregroundStyle(Theme.ink).frame(minHeight: 32)
            }
            .disclosureCard()
        }
    }

    private func hero(_ first: ResultLine) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let example { Text(example).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent) }
            Text(first.label.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(CalculationEngine.format(first.value)).maketFont(42, .semibold, relativeTo: .largeTitle, digits: true).tracking(-1.4)
                    .contentTransition(.numericText(value: first.value)).minimumScaleFactor(0.5).lineLimit(1)
                Text(first.unit.tr).font(.title3.weight(.semibold))
            }
            .foregroundStyle(example == nil ? Theme.ink : Theme.muted)
            if let cost = result.cost { sum("Материалы", cost) }
            if let labor = result.labor { sum("Работа", labor) }
            if result.cost != nil, result.labor != nil, let total = result.total { sum("Итого с работой", total) }
            if result.cost != nil || result.labor != nil { Text("Без доставки и сопутствующих материалов.").font(.subheadline).foregroundStyle(Theme.muted) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .maketHero()
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: first.value)
    }

    private func sum(_ title: String, _ value: Double) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title.tr).font(.body).foregroundStyle(Theme.muted)
            Spacer(minLength: 8)
            Text(MoneyText.full(value)).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink).contentTransition(.numericText(value: value))
        }
    }
}

// MARK: - «Мои расчёты»

struct CalculationHistoryView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var links = ObjectLinks.shared
    @Environment(\.openPlace) private var open
    /// Чипы над списком: один калькулятор (nil — все) и «Только этот объект».
    @State private var kindFilter: CalculationKind?
    @State private var onlyObject = false

    /// Калькуляторы, что есть в истории, — в порядке появления (сначала новые).
    private var kinds: [CalculationKind] {
        var seen = Set<CalculationKind>()
        return store.calculations.map(\.kind).filter { seen.insert($0).inserted }
    }

    /// Открытый объект (не «без объекта»): для «Только этот объект».
    private var objectID: UUID? {
        guard store.inObject, let id = store.activeProjectID else { return nil }
        return id
    }

    private var filtered: [SavedCalculation] {
        let object = onlyObject ? objectID : nil
        return store.calculations.filter { item in
            if let kindFilter, item.kind != kindFilter { return false }
            if let object, links.object(of: .calculation, id: item.id.uuidString) != object { return false }
            return true
        }
    }

    var body: some View {
        let items = filtered
        MaketList {
            if store.calculations.isEmpty {
                MaketEmptyState(clip: "calc", title: "Пока нет расчётов",
                                text: "Посчитайте материалы и сохраните — расчёт появится здесь.",
                                button: "Выбрать калькулятор", plain: true) { open(.calculators) }
            } else if kinds.count > 1 || objectID != nil {
                filterSection
            }
            ForEach(items) { item in
                NavigationLink { SavedCalculationView(item: item) } label: { CalculationHistoryRow(item: item) }
            }.onDelete { offsets in delete(offsets.map { items[$0].id }) }
            if !store.calculations.isEmpty && items.isEmpty {
                MaketEmptyState(symbol: "line.3.horizontal.decrease.circle", title: "Ничего не найдено",
                                text: "Нет расчётов с таким фильтром.", button: "Показать все", plain: true) {
                    withAnimation(.snappy) { kindFilter = nil; onlyObject = false }
                }
                .listRowBackground(Color.clear)
            }
        }.navigationTitle("Мои расчёты").helperScreen("Мои расчёты").toolbar { if !store.calculations.isEmpty { EditButton() } }
    }

    /// «Только этот объект», «Все» и калькуляторы, что есть в истории.
    private var filterSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if objectID != nil {
                        GlassChip("Только этот объект", icon: "building.2", selected: onlyObject) { withAnimation(.snappy) { onlyObject.toggle() } }
                    }
                    if kinds.count > 1 {
                        GlassChip("Все", selected: kindFilter == nil) { withAnimation(.snappy) { kindFilter = nil } }
                        ForEach(kinds) { kind in
                            GlassChip(kind.title, icon: kind.icon, selected: kindFilter == kind) {
                                withAnimation(.snappy) { kindFilter = kindFilter == kind ? nil : kind }
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
        }
    }

    /// Удалить и 5 секунд дать «Отменить»: расчёт вернётся на своё место и в свой объект.
    private func delete(_ ids: [UUID]) {
        let store = self.store
        let removed = store.calculations.enumerated()
            .filter { ids.contains($0.element.id) }
            .map { (index: $0.offset, item: $0.element) }
        guard !removed.isEmpty else { return }
        let keys = Set(ids.map(\.uuidString))
        let removedLinks = ObjectLinks.shared.links.filter { $0.kind == ObjectLinks.Kind.calculation.rawValue && keys.contains($0.itemID) }
        for key in keys { ObjectLinks.shared.unlink(.calculation, id: key) }
        withAnimation(.snappy) { store.calculations.removeAll { ids.contains($0.id) } }
        UndoCenter.shared.deleted((removed.count == 1 ? "Расчёт удалён" : "Расчёты удалены").tr) {
            var list = store.calculations
            for entry in removed where !list.contains(where: { $0.id == entry.item.id }) {
                list.insert(entry.item, at: min(entry.index, list.count))
            }
            withAnimation(.snappy) { store.calculations = list }
            for link in removedLinks {
                ObjectLinks.shared.link(.calculation, id: link.itemID, to: link.object, title: link.title, subtitle: link.subtitle)
            }
        }
    }
}

/// Строка «Моих расчётов»: калькулятор, объект, дата и сумма.
private struct CalculationHistoryRow: View {
    let item: SavedCalculation

    var body: some View {
        HStack(spacing: 12) {
            GradientIconTile(item.kind.icon, size: 48, clip: item.kind.clip)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.kind.title.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(CalculatorView.headline(item.result, kind: item.kind)).font(.subheadline).foregroundStyle(Theme.ink)
                Text([item.object, item.date.formatted(date: .abbreviated, time: .omitted)].joined(separator: " · ")).font(.subheadline).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let total = item.result.total { Text(MoneyText.short(total)).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink) }
        }
        .padding(.vertical, 4)
    }
}

/// Сохранённый расчёт: числа, найденные цены города, «Поменять размеры» и «Отправить».
struct SavedCalculationView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var prices = MaterialPrices.shared
    let item: SavedCalculation

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    GradientIconTile(item.kind.icon, size: 64, clip: item.kind.clip)
                    VStack(alignment: .leading, spacing: 2) {
                        // Название — в шапке: под ней — чей это расчёт и когда.
                        if !item.object.isEmpty { Text(item.object).font(.cardTitle).foregroundStyle(Theme.ink) }
                        Text(item.date.formatted(date: .abbreviated, time: .shortened)).captionStyle()
                    }
                }
                CalculationResultPanel(result: item.result)
                cityPrices
                NavigationLink { CalculatorView(kind: item.kind, initialValues: item.values, measurementNote: item.measurementNote) } label: {
                    MaketButtonFace(title: "Поменять размеры", icon: "slider.horizontal.3", kind: .second)
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                SaveToObjectButton(kind: .calculation, id: item.id.uuidString, title: item.kind.title, subtitle: item.result.lines.first.map { "\($0.label): \($0.formatted)" })
                DisclosureGroup {
                    Text(item.reportText { $0.tr }).font(.subheadline).textSelection(.enabled).padding(.top, 8).frame(maxWidth: .infinity, alignment: .leading)
                } label: { Text("Весь расчёт текстом").font(.body.weight(.semibold)).foregroundStyle(Theme.ink).frame(minHeight: 32) }
                    .disclosureCard()
            }
            .padding(20)
            .readableWidth()
        }
        .maketPinned {
            ShareLink(item: item.reportText { $0.tr }) { MaketButtonFace(title: "Отправить", icon: "paperplane.fill") }.buttonStyle(PressScaleStyle(scale: 0.98))
        }
        .screenBackground()
        .navigationTitle(item.kind.title.tr).helperScreen(item.object).navigationBarTitleDisplayMode(.inline)
    }

    /// Цены, которые уже искали для этого калькулятора, — по размерам этого расчёта.
    @ViewBuilder private var cityPrices: some View {
        if let fit = prices.fit(item.kind, item.result), !fit.rows.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                SectionHeader("Цены города", note: fit.city, inCard: true)
                ForEach(fit.rows) { row in PriceRow(row.name, text: row.hasPrice ? MoneyText.full(row.total) : "не нашли".tr, mark: row.hasPrice ? .city : nil) }
                PriceRow("Итого", text: MoneyText.full(fit.total), separator: false)
            }
            .padding(16).softCard()
        }
    }
}

// MARK: - Голос в калькуляторе: поля, расчёт, сброс, сохранение

extension CalculatorView {
    /// Инструменты открытого калькулятора: поля с id, названием и единицей — в описании calc.set.
    var assistantTools: [AssistantTool] {
        let fields = kind.fields.map { "\($0.id) — \($0.title.tr), \($0.unit.tr)" }.joined(separator: "; ")
        return [
            AssistantTool("calc.set", "Вписать значение в поле калькулятора «\(kind.title.tr)». Поля: \(fields)",
                          args: ["field": "string — id поля из списка", "value": "number — значение в единицах поля"]),
            AssistantTool("calc.calculate", "Рассчитать по введённым значениям"),
            AssistantTool("calc.reset", "Сбросить поля к значениям примера"),
            AssistantTool("calc.save", "Сохранить расчёт в «Мои расчёты»"),
        ]
    }

    /// Что видит помощник: поля с текущими значениями, результат, стоимость и пояснение калькулятора.
    @MainActor var assistantDetails: String {
        var lines = ["Калькулятор «\(kind.title.tr)» (\(kind.category.title.tr)). Объект: \(objectName)."]
        lines.append("Поля: " + kind.fields.map { field in
            let value = (values[field.id] ?? "").trimmingCharacters(in: .whitespaces)
            return "\(field.title.tr) [\(field.id)] = " + (value.isEmpty ? "не задано" : value + " " + field.unit.tr)
        }.joined(separator: "; ") + ".")
        if let result {
            lines.append("Результат: " + result.lines.map { $0.label.tr + ": " + $0.formatted }.joined(separator: "; ") + ".")
            if let cost = result.cost { lines.append("Материалы по введённой цене: \(CalculationEngine.money(cost)).") }
            if let labor = result.labor { lines.append("Работа по введённой цене: \(CalculationEngine.money(labor)).") }
            lines.append("Формула: \(result.formula)")
        } else if let error {
            lines.append("Не рассчитано: \(error.tr)")
        } else {
            lines.append("Ещё не рассчитано.")
        }
        if saved { lines.append("Расчёт сохранён в «Мои расчёты».") }
        lines.append("Пояснение: \(kind.note.tr)")
        return AssistantScreenText.clip(lines.joined(separator: "\n"))
    }

    private func resultSummary(_ result: CalculationResult?) -> String? {
        guard let result, !result.lines.isEmpty else { return nil }
        return result.lines.prefix(3).map { $0.label.tr + ": " + $0.formatted }.joined(separator: " · ")
    }

    @MainActor func voiceHandle(_ action: AssistantAction) -> AssistantOutcome? {
        switch action.name {
        case "calc.set":
            let key = (action.string("field") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let index = kind.fields.firstIndex { $0.id.lowercased() == key.lowercased() }
                ?? AssistantScreenText.match(key, in: kind.fields.map { $0.title.tr })
                ?? AssistantScreenText.match(key, in: kind.fields.map(\.title))
            guard let index, kind.fields.indices.contains(index) else {
                return AssistantScreenText.failed(String(format: "В этом калькуляторе нет поля «%@»".tr, key),
                                                  detail: kind.fields.map { $0.title.tr }.joined(separator: ", "))
            }
            let field = kind.fields[index]
            guard let value = action.number("value"), value.isFinite, value >= 0 else {
                return AssistantScreenText.failed(String(format: "Какое значение для «%@»?".tr, field.title.tr))
            }
            let text = CalculationEngine.inputText(value)
            update(field.id, text)
            let calculated = try? CalculationEngine.calculate(kind, values: values)
            return AssistantScreenText.done(field.title.tr + ": " + text + " " + field.unit.tr, detail: resultSummary(calculated))
        case "calc.calculate":
            do {
                let calculated = try CalculationEngine.calculate(kind, values: values)
                result = calculated
                error = nil
                saved = false
                Haptics.success()
                return AssistantScreenText.done("Рассчитано".tr, detail: resultSummary(calculated))
            } catch {
                result = nil
                self.error = Self.message(error)
                Haptics.warning()
                return AssistantScreenText.failed(Self.message(error))
            }
        case "calc.reset":
            resetToDefaults()
            return AssistantScreenText.done("Поля сброшены к примеру".tr)
        case "calc.save":
            guard let snapshot else { return AssistantScreenText.failed("Сначала рассчитайте".tr) }
            if !saved {
                store.addCalculation(snapshot)
                linkToObject(snapshot)
                store.rememberInputs(values, for: kind)
                saved = true
                Haptics.success()
            }
            return AssistantScreenText.done("Сохранено в «Мои расчёты»".tr)
        default:
            return nil
        }
    }
}
