import SwiftUI

// MARK: - «Калькуляторы»: выбор картинками, размеры из обмера, итог всегда внизу

/// Группы калькуляторов; у квартиры первой — «Отделка». Сверху — «Мои расчёты».
struct CalculatorsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var width
    @State private var search = ""

    /// На телефоне три в ряд, с крупным шрифтом — две, на iPad — до пяти: названия целиком.
    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: typeSize >= .xxLarge ? 150 : width == .regular ? 148 : 104), spacing: 8)]
    }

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

    /// Комната → что в неё войдёт: «плитка, стены, пол».
    @State private var buying: [UUID: String] = [:]

    /// Комната измерена — считать по одному материалу незачем: одно касание, и посчитано всё.
    private var rooms: some View {
        let list = store.floorPlans
        return VStack(alignment: .leading, spacing: 10) {
            SectionHeader("По комнате — сразу всё")
            MaketActionGroup {
                ForEach(list) { plan in
                    PlaceRow(.materialsRoom(plan.id), "square.split.bottomrightquarter", plan.name.tr,
                             [Units.area(plan.area), buying[plan.id] ?? ""].filter { !$0.isEmpty }.joined(separator: " · "), clip: "bag", last: plan.id == list.last?.id)
                }
            }
        }
        .task(id: list.map(\.editedAt)) {
            for plan in list {
                let kind = RoomKind.fromScan(plan) ?? RoomKind.keyword(plan.name) ?? .living
                let works = store.roomWorks(for: plan.id) ?? RoomWorks.suggested(for: kind, design: plan.chosenProposal)
                let titles = RoomMaterials.calculate(plan, works: works).map { $0.title.tr.lowercased() }
                buying[plan.id] = titles.prefix(4).joined(separator: ", ")
                await Task.yield()
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if search.isEmpty {
                    if !store.floorPlans.isEmpty { rooms }
                    MaketActionGroup {
                        PlaceRow(.myCalculations, "clock.arrow.circlepath", "Мои расчёты",
                                 store.calculations.isEmpty ? "сохранённые появятся здесь" : String(format: "Сохранено: %lld".tr, store.calculations.count))
                        PlaceRow(.pile, "mountain.2", "Сколько кубов в куче", "песок, щебень, грунт: кубы, тонны, машины", clip: "pile", last: true)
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
        .modifier(CalculatorSearch(text: $search))
        .pageTitle("Калькуляторы")
        .helperScreen("Калькуляторы").featureIntro(.calculators)
    }

    @ViewBuilder private func group(_ category: CalculationCategory) -> some View {
        let kinds = filtered.filter { $0.category == category }
        if !kinds.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(category.title)
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(kinds) { kind in
                        PlaceLink(place: .calculator(kind.rawValue)) { CalculatorTile(kind: kind, used: store.lastInputs[kind.rawValue] != nil) }
                            .buttonStyle(PressScaleStyle(scale: 0.97))
                    }
                }
            }
        }
    }
}

/// Поиск калькулятора: на телефоне — под заголовком, на широком экране — в колонке плиток, а не шире её.
private struct CalculatorSearch: ViewModifier {
    @Binding var text: String
    @Environment(\.horizontalSizeClass) private var width

    func body(content: Content) -> some View {
        if width == .regular {
            content.safeAreaInset(edge: .top, spacing: 0) {
                FunctionSearchField(text: $text, prompt: "Бетон, плитка, забор…").padding(.horizontal, 20).padding(.vertical, 8).readableWidth()
                    .background { Theme.background.ignoresSafeArea(edges: .top) }
            }
        } else {
            content.searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Бетон, плитка, забор…"))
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
    /// Имя для узкой плитки и шапки — русский ключ.
    var shortTitle: String { self == .slab ? "Плита под дом" : title }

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

/// Плитка калькулятора: живая картинка и название; что посчитает — скажет VoiceOver и сам экран.
struct CalculatorTile: View {
    let kind: CalculationKind
    let used: Bool

    /// «Фундаментная плита» в узкой плитке рвётся по слогам — раздел и так называется «Фундамент и бетон».
    private var name: String { kind.shortTitle.tr }

    var body: some View {
        VStack(spacing: 9) {
            MaketShelfClipIcon(name: kind.clip, size: 58, radius: 16)
            Text(verbatim: name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                .lineLimit(name.wordLines).minimumScaleFactor(0.75).wholeWords(name)
                .frame(maxHeight: .infinity, alignment: .top)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 6).padding(.top, 14).padding(.bottom, 10)
        .frame(maxWidth: .infinity, minHeight: 128, alignment: .top)
        .overlay(alignment: .topTrailing) {
            if used {
                Image(systemName: "clock.arrow.circlepath").font(.caption.weight(.semibold)).foregroundStyle(Theme.accent).padding(10)
                    .accessibilityLabel(Text("Есть сохранённые размеры"))
            }
        }
        .softCard()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(verbatim: kind.summary.tr))
    }
}

// MARK: - Калькулятор

/// Размеры — из обмера одной кнопкой или вписать; на виду только они и цена, остальное — под «Уточнить». Итог закреплён внизу.
struct CalculatorView: View {
    /// Какой калькулятор сейчас открыт: «а если толщина пятнадцать?» — про него.
    @MainActor static var open: CalculationKind?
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
    /// Стена под плитку: её рисуем и двигаем раскладку. nil — известна только площадь.
    @State private var wall: TileWall?
    @State private var tileShift: Double?
    /// Размеры стены уже меняли: дальше это не пример.
    @State private var touched = false
    @State private var measured: [Measured] = []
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
            return "\(field.title.tr): \(value) \(field.unit.tr)"
        }
        var lines = result.lines.map { line in
            PrintableEstimateLine(section: "Результат".tr, title: line.label.tr, quantity: line.value, unit: line.unit.tr, material: nil, labor: nil, total: nil)
        }
        // Работа по введённой цене — отдельной строкой, чтобы в PDF было видно объём и сумму.
        if let labor = result.labor {
            lines.append(PrintableEstimateLine(section: "Работа".tr, title: kind.title.tr, quantity: result.workQuantity ?? 0, unit: (result.workUnit ?? "").tr, material: nil, labor: labor, total: labor))
        }
        let priced = result.labor == nil
            ? "Стоимость указана только при заполненной цене материала; работы и доставка рассчитываются отдельной сметой."
            : "Стоимость — по введённым ценам материала и работы; доставка и сопутствующие материалы считаются отдельно."
        return PrintableEstimate(title: String(format: "Строительный расчёт: %@".tr, kind.title.tr), objectName: objectName, inputs: inputs, lines: lines,
                                 materialTotal: result.cost, laborTotal: result.labor, total: result.total,
                                 note: String(format: "Расчёт подготовлен по введённым данным. Формула: %@.".tr, result.formula.tr) + " " + priced.tr)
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
        // Площадь вписали сами — это уже не нарисованная стена.
        if id == "area", wall != nil { wall = nil; values[TileWall.wideKey] = nil; values[TileWall.highKey] = nil }
        values[id] = text
        recount()
    }

    /// Сразу пересчитываем: числа видны без кнопки.
    private func recount() {
        saved = false
        do {
            let next = try CalculationEngine.calculate(kind, values: values)
            error = nil
            withAnimation(.snappy(duration: 0.2)) { result = next }
        } catch {
            result = nil
            self.error = Self.message(error)
        }
    }
    // MARK: Что на экране

    /// Своих размеров ещё нет: ответ — пример.
    private var isExample: Bool {
        guard initialValues.isEmpty, isReset || store.lastInputs[kind.rawValue] == nil else { return false }
        return kind == .tiles ? !touched : kind.isExample(values)
    }
    private var refined: [FieldSpec] { kind.fields.filter { kind.refineFields.contains($0.id) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                answer
                picture
                if let measurementNote { InfoNote(text: measurementNote) }
                if kind == .tiles { tileCard } else { rulers }
                if let error { Label(error.tr, systemImage: "exclamationmark.circle").font(.subheadline).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true) }
                if let result { restCard(result) }
                sizeSources
                ownPriceCard
                refineCard
                if let result {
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
        .pageTitle(kind.shortTitle.tr)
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
        .onAppear { load(); measured = rooms(); Self.open = kind }
        .onChange(of: store.activeProjectID) { _, _ in measured = rooms() }
        .onDisappear { if Self.open == kind { Self.open = nil } }
    }

    private var exampleText: String? {
        guard isExample else { return nil }
        if kind == .tiles { return "Пример — впишите свои размеры".tr }
        guard let size = kind.exampleSize else { return nil }
        return String(format: "Пример для %@ — впишите свои размеры".tr, size.value + " " + size.unit.tr)
    }

    private func load() {
        guard !didLoad else { return }
        didLoad = true
        // Последние сохранённые размеры этого калькулятора — если их не передали из обмера или истории.
        if initialValues.isEmpty, let remembered = store.lastInputs[kind.rawValue] {
            for field in kind.fields { if let value = remembered[field.id] { values[field.id] = value } }
            for key in [TileCalc.key, TileWall.wideKey, TileWall.highKey] { if let value = remembered[key] { values[key] = value } }
        }
        if kind == .tiles {
            if let known = TileWall.saved(values) { wall = known } else if initialValues.isEmpty, store.lastInputs[kind.rawValue] == nil { put(TileWall(width: 2.4, height: 2.7)) }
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
        let room: String
        let title: String
        let values: [String: String]
        var wall: TileWall? = nil
    }

    /// Комнаты объекта, из которых этому калькулятору есть что взять; у плитки — пол, каждая стена и все стены сразу. Считаем один
    /// раз: «Электроточки» ради этого расставляют розетки по всем комнатам.
    private func rooms() -> [Measured] {
        store.floorPlans.flatMap { plan -> [Measured] in
            if kind == .tiles { return tiled(plan) }
            guard let found = kind.values(from: plan) else { return [] }
            var parts = [plan.name.tr]
            if let first = kind.sizeFields.first(where: { found[$0.id] != nil }), let value = found[first.id] { parts.append(value + " " + first.unit.tr) }
            return [Measured(id: plan.id.uuidString, room: plan.name.tr, title: parts.joined(separator: ", "), values: found)]
        }
    }

    private func tiled(_ plan: FloorPlan) -> [Measured] {
        let room = plan.name.tr, key = plan.id.uuidString
        var list: [Measured] = []
        func area(_ values: [String: String]) -> String { (values["area"] ?? "") + " " + "м²".tr }
        if let floor = kind.values(from: plan, surface: .floor) {
            list.append(Measured(id: key + "floor", room: room, title: "Пол".tr + ", " + area(floor), values: floor, wall: TileWall.floor(plan)))
        }
        for side in TileWall.walls(plan) {
            let name = String(format: "Стена %@".tr, RoomWalls.letter(side.index, russian: AppLanguage.isRussian))
            let size = CalculationEngine.format(side.wall.width) + " × " + CalculationEngine.format(side.wall.height)
            list.append(Measured(id: key + "wall\(side.index)", room: room, title: name + ", " + size, values: [:], wall: side.wall))
        }
        if let walls = kind.values(from: plan, surface: .walls) { list.append(Measured(id: key + "walls", room: room, title: "Все стены".tr + ", " + area(walls), values: walls)) }
        return list
    }

    /// «Взять размеры комнаты» и «Не прямоугольник?» — одним списком под линейками.
    @ViewBuilder private var sizeSources: some View {
        let list = measured, shaped = kind.sizeFields.contains { $0.id == "area" }
        if !list.isEmpty || shaped || kind == .archRoof {
            VStack(alignment: .leading, spacing: 12) {
                if !list.isEmpty { MaketActionGroup { measuredRow(list) } }
                if shaped { SurfaceShapeEntry(kind: kind, fieldID: "area") { update($0, $1) } }
                if kind == .archRoof { SurfaceShapeEntry(kind: kind, fieldID: "span") { update($0, $1) } }
            }
        }
    }

    @ViewBuilder private func measuredRow(_ list: [Measured]) -> some View {
        if let only = list.first, list.count == 1 {
            Button { take(only) } label: { MaketActionRowLabel(symbol: "viewfinder", title: "Взять размеры комнаты", detail: only.title, clip: "scan") }
                .buttonStyle(PressScaleStyle(scale: 0.98))
        } else {
            Menu {
                let rooms = Dictionary(grouping: list, by: \.room)
                if rooms.count == 1 || rooms.count == list.count {
                    ForEach(list) { item in Button(item.title) { take(item) } }
                } else {
                    ForEach(rooms.keys.sorted(), id: \.self) { room in
                        Menu(room) { ForEach(rooms[room] ?? []) { item in Button(item.title) { take(item) } } }
                    }
                }
            } label: { MaketActionRowLabel(symbol: "viewfinder", title: "Взять размеры комнаты", detail: "из вашего обмера", clip: "scan") }
        }
    }

    private func take(_ item: Measured) {
        focusedField = nil
        Haptics.success()
        if let wall = item.wall { put(wall); touched = true; return }
        for (id, value) in item.values { update(id, value) }
        touched = true
    }

    /// Стена под плитку: размеры — в поля, площадь — без окон и дверей, раскладка — лучшая.
    private func put(_ next: TileWall) {
        wall = next
        tileShift = nil
        values[TileWall.wideKey] = CalculationEngine.inputText(next.width)
        values[TileWall.highKey] = CalculationEngine.inputText(next.height)
        values["area"] = CalculationEngine.inputText((next.area * 100).rounded() / 100)
        recount()
    }

    // MARK: Ответ и картинка

    private var answer: some View {
        VStack(spacing: 3) {
            Text(verbatim: result.map(Self.words(kind)) ?? "—").maketFont(46, .light, relativeTo: .largeTitle, digits: true).tracking(-1.9)
                .foregroundStyle(isExample || result == nil ? Theme.muted : Theme.ink)
                .lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText())
            Text(verbatim: exampleText ?? answerNote).font(.subheadline).foregroundStyle(exampleText == nil ? Theme.muted : Theme.accent)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// «14 мешков», «20 м³»: на русском — словом, на других языках — единицей.
    static func words(_ kind: CalculationKind) -> (CalculationResult) -> String {
        { result in
            guard let line = MaterialPile.main(kind, result) else { return "—" }
            let number = CalculationEngine.format(line.value)
            if AppLanguage.isRussian, let noun = MaterialPile.noun(kind, Int(line.value.rounded())) { return number + " " + noun }
            return number + " " + line.unit.trUnit(line.value)
        }
    }

    /// Сколько стоит посчитанное. Цену материала не вписали — есть только работа: так и пишем, иначе её примут за цену всего.
    static func price(_ result: CalculationResult, about: String = "") -> String? {
        if result.cost != nil { return result.total.map { about + MoneyText.short($0) } }
        return result.labor.map { String(format: "работа %@".tr, about + MoneyText.short($0)) }
    }

    /// «≈ 24 500 ₽ · с запасом 10 %».
    private var answerNote: String {
        guard let result else { return "Проверьте размеры".tr }
        var parts: [String] = []
        if let price = Self.price(result, about: "≈ ") { parts.append(price) }
        if reserve > 0 { parts.append(String(format: "с запасом %@ %%".tr, CalculationEngine.format(reserve))) }
        if let kilograms = CalculatorVoice.weight(kind, values, result) { parts.append(Units.weight(kilograms / 1000)) }
        if let pile = MaterialPile.make(kind, result), pile.shape == .mixer { parts.append(String(format: "машин по 7 м³: %lld".tr, pile.count)) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private var picture: some View {
        if let wall, let tile = tileSize, wall.fits(tile) {
            let shift = tileShift ?? wall.best(tile), sum = wall.count(tile, shift: shift)
            VStack(spacing: 12) {
                TileWallView(wall: wall, tile: tile, shift: Binding(get: { shift }, set: { tileShift = $0 }))
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(verbatim: String(format: "плиток: %lld".tr, sum.tiles))
                    Text(verbatim: String(format: "на подрезку %lld %%".tr, sum.waste))
                }
                .font(.subheadline.weight(.medium)).foregroundStyle(Theme.muted)
                trouble(wall, tile, shift)
            }
        } else if let result, let pile = MaterialPile.make(kind, result) {
            MaterialPileView(pile: pile)
        } else {
            MaketShelfClipIcon(name: kind.clip, size: 168, playing: true, radius: 32).frame(maxWidth: .infinity)
        }
    }

    /// Узкая полоска — красным и с выходом; раскладка хорошая — коротко, как её двигать.
    @ViewBuilder private func trouble(_ wall: TileWall, _ tile: TileCalc.Size, _ shift: Double) -> some View {
        let best = wall.best(tile)
        switch wall.trouble(tile, shift: shift) {
        case .side(let strip)?:
            troubleCard(strip, "Её трудно отрезать, и видно сразу.", fixes: wall.trouble(tile, shift: best) == nil) { withAnimation(.snappy) { tileShift = best } }
        case .top(let strip)?:
            troubleCard(strip, "Она выйдет под потолком. Начните ряды выше или возьмите другой размер.", fixes: false) {}
        case nil:
            Text(abs(shift - best) < 0.003 ? "Так подрезки у краёв самые широкие. Тяните плитку вбок" : "Тяните плитку вбок").font(.subheadline).foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
        }
    }

    private func troubleCard(_ strip: Double, _ text: String, fixes: Bool, fix: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: String(format: "Узкая полоска %@ см".tr, CalculationEngine.format((strip * 1_000).rounded() / 10))).font(.headline.weight(.semibold)).foregroundStyle(Theme.danger)
                Text(text.tr).font(.subheadline).foregroundStyle(Theme.inkSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if fixes { Button { Haptics.success(); fix() } label: { MaketButtonFace(title: "Поправить", kind: .second, wide: false) }.buttonStyle(PressScaleStyle(scale: 0.97)) }
        }
        .padding(16)
        .background(Theme.danger.opacity(0.14), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    // MARK: Поля

    private var rulers: some View {
        VStack(spacing: 8) {
            ForEach(kind.sizeFields) { field in
                ruler(field)
                if field.id == "thickness" { thicknesses }
            }
        }
    }

    /// Обычные толщины одним касанием: мешки на картинке сразу прибавляются или убывают.
    @ViewBuilder private var thicknesses: some View {
        let list = CalculatorVoice.thicknesses(kind), now = CalculationEngine.parse(values["thickness"] ?? "") ?? 0
        if !list.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(list, id: \.self) { size in
                        GlassChip(CalculationEngine.format(size) + " " + "мм".tr, selected: abs(now - size) < 0.01) { update("thickness", CalculationEngine.inputText(size)) }
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.horizontal, -20)
        }
    }

    private func ruler(_ field: FieldSpec) -> some View {
        CalculatorRuler(title: field.title, unit: field.unit, id: field.id, scale: RulerScale.field(kind, field),
                        text: Binding(get: { values[field.id] ?? "" }, set: { update(field.id, $0) }),
                        faded: isExample && values[field.id] == field.initial, focused: $focusedField)
    }

    /// Всё, что посчитали, кроме главного числа, и сколько это стоит.
    @ViewBuilder private func restCard(_ result: CalculationResult) -> some View {
        let main = MaterialPile.main(kind, result)?.label, rest = result.lines.filter { $0.label != main && $0.value > 0 }
        VStack(spacing: 0) {
            ForEach(rest) { line in
                PriceRow(line.label, text: CalculationEngine.format(line.value) + " " + line.unit.trUnit(line.value), separator: line.id != rest.last?.id || result.total != nil || grout > 0)
            }
            if kind == .tiles, grout > 0 {
                PriceRow("Затирка", detail: hasGrout ? "уже есть в закупке" : "шов 2 мм, плитка 9 мм", text: hasGrout ? "хватит".tr : String(format: "%@ кг".tr, CalculationEngine.format(grout)), separator: result.total != nil)
            }
            if let cost = result.cost { PriceRow("Материалы", text: MoneyText.full(cost), separator: result.labor != nil) }
            if let labor = result.labor { PriceRow("Работа", text: MoneyText.full(labor), separator: false) }
        }
        .padding(.horizontal, 16).padding(.vertical, 4).softCard()
    }

    /// Своя цена материала и работы: вписали — рядом с ответом появится сумма.
    private var ownPriceCard: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(kind.fields.filter { $0.id == "price" || $0.id == "labor" }) { fieldRow($0) }
            }
            .padding(.top, 12)
        } label: { SmetaFoldLabel(symbol: "rublesign.circle", title: "Своя цена", detail: "материала и работы") }
            .disclosureCard()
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
        VStack(alignment: .leading, spacing: 8) {
            ScrollViewReader { line in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(TileCalc.sizes) { size in GlassChip(size.title, selected: tileSize == size) { pick(size.title) }.id(size.title) }
                        GlassChip("Другой", selected: tileSize == nil) { pick("") }.id("")
                    }
                }
                .scrollClipDisabled()
                // Выбранный размер виден сразу, а не уехал за край.
                .onAppear { line.scrollTo(tileSize?.title ?? "", anchor: .center) }
            }
            .accessibilityLabel(Text("Размер плитки, см"))
            if tileSize == nil { Text("Сколько метров в упаковке — впишите в «Уточнить».").font(.subheadline).foregroundStyle(Theme.muted) }
            if let wall {
                side("Ширина", TileWall.wideKey) { TileWall(width: $0, height: wall.height) }
                side("Высота", TileWall.highKey) { TileWall(width: wall.width, height: $0) }
            } else if let field = kind.sizeFields.first(where: { $0.id == "area" }) {
                ruler(field)
            }
            MaketActionGroup {
                Toggle(isOn: Binding(get: { reserve >= TileCalc.diagonal }, set: { on in update("reserve", CalculationEngine.inputText(on ? TileCalc.diagonal : TileCalc.straight)) })) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Диагональ").font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text("запас 25 % вместо 10 %").font(.subheadline).foregroundStyle(Theme.muted)
                    }
                }
                .frame(minHeight: 60)
            }
            Button { Haptics.tap(); if wall == nil { put(TileWall(width: 2.4, height: 2.7)); touched = true } else { update("area", values["area"] ?? ""); touched = true } } label: {
                Text(wall == nil ? "Вписать стену: ширина и высота" : "Знаю только площадь").font(.subheadline.weight(.semibold)).maketWordLink()
            }
            .buttonStyle(.plain).frame(maxWidth: .infinity)
        }
    }

    /// Сторона стены: своя стена — без окон и дверей комнаты, из которой брали размеры.
    private func side(_ title: String, _ key: String, make: @escaping (Double) -> TileWall) -> some View {
        CalculatorRuler(title: title, unit: "м", id: key, scale: RulerScale(low: 0.3, high: 12, step: 0.05, major: 10),
                        text: Binding(get: { values[key] ?? "" }, set: { text in
                            touched = true
                            guard let value = CalculationEngine.parse(text), value > 0.05, value <= 40 else { values[key] = text; return }
                            put(make(value))
                            values[key] = text
                        }), faded: isExample, focused: $focusedField)
    }

    private func pick(_ title: String) {
        values[TileCalc.key] = title
        if let size = tileSize { update("package", CalculationEngine.inputText(size.pack)) } else { refineOpen = true }
    }

    private var grout: Double { tileSize.map { TileCalc.groutKg(area: CalculationEngine.parse(values["area"] ?? "") ?? 0, size: $0) } ?? 0 }
    private var hasGrout: Bool { WallMaterialApply.already("Затирка", store: store, except: "calc-" + draftID.uuidString) }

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
        PaidButton(title: "Найти цены в магазинах", icon: "magnifyingglass", work: .materialPrices, items: min(FoundPrices.batch, count)) {
            prices.search(kind, result, city: store.projectCityOrNil)
        }
        .maketDisabled(block)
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
            MaketActionRow(symbol: "doc.richtext", title: "Файл PDF", detail: "размеры, объёмы и суммы", separator: true) { exportPDF(result) }
            if let snapshot {
                ShareLink(item: snapshot.reportText { $0.tr }) { MaketActionRowLabel(symbol: "paperplane", title: "Отправить текстом", detail: "одним сообщением") }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
            }
        }
        CallMasterButton(scope: masterScope(result))
        // Подрядчику — объёмы без цен; своя сумма — только с «Указать мою оценку».
        PartnerOfferWithEstimate(category: kind.category.rawValue, summary: partnerSummary(result), reference: result.labor)
        DisclosureGroup {
            Text(result.formula.tr).font(.subheadline).foregroundStyle(Theme.muted).padding(.top, 10).frame(maxWidth: .infinity, alignment: .leading)
        } label: { Text("Как рассчитано").font(.body.weight(.semibold)).foregroundStyle(Theme.ink).frame(minHeight: 32) }
            .disclosureCard()
    }

    /// «Сохранить» и «В закупку» — всегда на виду; покупать нечего (электроточки) — одна кнопка.
    @ViewBuilder private var bar: some View {
        let buys = result.map { !ShoppingImport.calculation(kind: kind, result: $0, values: values).isEmpty } ?? false
        MaketButtonRow {
            MaketButton(title: saved ? "Сохранено" : "Сохранить", icon: saved ? "checkmark" : "bookmark", primary: !buys, fill: true) { save() }.disabled(saved || result == nil)
            if buys { MaketButton(title: "В закупку", icon: "cart.badge.plus", fill: true) { shopping = true } }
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
        wall = nil; touched = false
        if kind == .tiles { put(TileWall(width: 2.4, height: 2.7)) } else { recount() }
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
        }.pageTitle("Мои расчёты").helperScreen("Мои расчёты").toolbar { if !store.calculations.isEmpty { EditButton() } }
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
            if let price = CalculatorView.price(item.result) { Text(verbatim: price).font(.body.weight(.semibold)).multilineTextAlignment(.trailing).monospacedDigit().foregroundStyle(Theme.ink) }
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
        .pageTitle(item.kind.title.tr).helperScreen(item.object)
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
            // Спросили голосом — ответ, а не «поле заполнено».
            if let answer = CalculatorVoice.answer(kind, values: values) { return AssistantScreenText.done(answer, detail: field.title.tr + ": " + text + " " + field.unit.tr) }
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
