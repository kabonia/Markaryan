import SwiftUI

// MARK: - «Сколько купить»: материалы одной комнаты
// Что на полу и на стенах → упаковки, клей, грунт с нормами → по желанию цены города. Расчёт — Core/RoomMaterials.swift, купленные
// цены живут в `MaterialPrices`: сменили работы — сумма пересчиталась, заново искать не нужно.

struct RoomMaterialsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @ObservedObject private var prices = MaterialPrices.shared
    let plan: FloorPlan
    /// Внутри страницы комнаты: без своей прокрутки, шапки и закреплённых кнопок.
    var embedded = false
    @State private var works: RoomWorks
    @State private var room: RoomKind
    /// Раскрыты черновые работы, цены материалов, калькуляторы.
    @State private var roughOpen = false
    @State private var goodsOpen = false
    @State private var calculatorsOpen = false

    private static let floorFormats = ["200×200", "300×300", "300×600", "600×600", "600×1200", "800×800"]
    private static let wallFormats = ["200×200", "200×400", "250×400", "300×600", "600×600", "600×1200"]
    private static let kinds: [RoomKind] = [.bathroom, .kitchen, .living, .bedroom, .hall, .garage]

    // Рендер с этой отделкой.
    @State private var look = RoomLook()
    @ObservedObject private var jobs = RoomMaterialsRender.shared
    @State private var rendering = false
    @State private var render: UIImage?
    /// «Готово за 49 с» под только что нарисованной картинкой.
    @State private var renderTime: String?
    @State private var renderError: String?
    @State private var before: UIImage?
    @State private var viewing: Picture?

    private struct Picture: Identifiable {
        let id = UUID()
        let image: UIImage
    }

    init(plan: FloorPlan, embedded: Bool = false) {
        self.plan = plan
        self.embedded = embedded
        let kind = RoomKind.fromScan(plan) ?? RoomKind.keyword(plan.name) ?? .living
        _room = State(initialValue: kind)
        // Сохранённые работы читаются и из объекта (`store.roomWorks(for:)` в onAppear); здесь — копия этого iPhone.
        if let saved = AppStore.legacyRoomWorks(plan.id) {
            _works = State(initialValue: saved)
        } else {
            _works = State(initialValue: RoomWorks.suggested(for: kind, design: plan.chosenProposal))
        }
    }

    private var groups: [MaterialGroup] { RoomMaterials.calculate(plan, works: works) }
    private var surfaces: RoomSurfaces { RoomMaterials.surfaces(plan) }
    private var city: String? { store.projectCityOrNil }

    @ViewBuilder var body: some View {
        let groups = self.groups, fit = prices.fit(plan.id, groups)
        if embedded {
            panel(groups, fit)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    panel(groups, fit)
                }
                .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 24)
                .readableWidth()
            }
            .maketHeader {
                header
            }
            .screenBackground()
            .toolbar(.hidden, for: .navigationBar)
            .hidesFloatingTabBar()
            .helperScreen("Сколько купить")
            .modifier(PinnedBar(shown: !groups.isEmpty) { bar(groups, fit) })
        }
    }

    private func panel(_ groups: [MaterialGroup], _ fit: MaterialPriceFit?) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            finishes
            if groups.isEmpty {
                MaketEmptyState(clip: "bag", title: "Выберите, что на полу и на стенах", text: "Посчитаем плитку, краску, клей и всё к ним — упаковками.")
            } else {
                money(groups, fit)
                goods(groups)
            }
            rough
            if !groups.isEmpty { visualSection }
            calculators
            Text("Количество — по нормам производителей (Ceresit, Knauf, Litokol) и строительным нормам, плитка — раскладкой по комнате с запасом 5 %. Перед закупкой проверьте стены и пол правилом: от кривизны зависит толщина слоя.")
                .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
            if embedded, !groups.isEmpty { bar(groups, fit) }
        }
        .onChange(of: works) { _, value in
            // Работы комнаты — в объекте (синхронизация, резервная копия, удаление вместе с комнатой).
            store.setRoomWorks(value, for: plan.id)
        }
        .onAppear {
            // Объект — главный источник (соавтор мог поменять работы); UserDefaults в init — запасной на один выпуск.
            if let saved = store.roomWorks(for: plan.id), saved != works { works = saved }
            if render == nil { showSaved() }
        }
        // Рендер начали, вышли и вернулись: дорисовался — картинка встаёт сама.
        .onChange(of: jobs.running.contains(plan.id)) { _, on in if !on, !rendering { showSaved() } }
        .fullScreenCover(item: $viewing) { picture in RenderResultView(image: picture.image, title: plan.name) }
    }

    // MARK: Шапка и низ

    @ViewBuilder private var header: some View {
        MaketTopBar(title: "Сколько купить".tr, subtitle: plan.name.tr + " · " + Units.area(plan.area, digits: 1), back: { dismiss() }) {
            if let text = shareLines { ShareLink(item: text) { Label("Отправить список", systemImage: "paperplane") } }
            Button { open(.room(plan.id)) } label: { Label("Открыть комнату", systemImage: "square.split.bottomrightquarter") }
            if store.floorPlans.count > 1 {
                Section("Другая комната") {
                    ForEach(store.floorPlans.filter { $0.id != plan.id }) { other in Button(other.name.tr) { open(.materialsRoom(other.id)) } }
                }
            }
        }
    }

    private var shareLines: String? {
        let groups = self.groups
        return groups.isEmpty ? nil : shareText(groups, prices.fit(plan.id, groups))
    }

    @ViewBuilder private func bar(_ groups: [MaterialGroup], _ fit: MaterialPriceFit?) -> some View {
        MaketButtonRow {
            NavigationLink { ShoppingListView(importing: .room(plan, groups: groups, prices: fit?.estimate)) } label: { MaketButtonFace(title: "В закупку", icon: "cart") }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            ShareLink(item: shareText(groups, fit)) { MaketButtonFace(title: "Отправить", icon: "paperplane", kind: .second) }
                .buttonStyle(PressScaleStyle(scale: 0.98))
        }
    }

    // MARK: Что на полу, что на стенах

    private enum Floor: CaseIterable { case none, tiles, laminate }
    private enum Walls: CaseIterable { case none, paint, wallpaper, tiles }

    private var floor: Floor { works.floorTiles ? .tiles : works.laminate ? .laminate : .none }
    private var walls: Walls { works.wallTiles ? .tiles : works.wallpaper == true ? .wallpaper : works.paintWalls ? .paint : .none }

    private func set(_ value: Floor) {
        works.floorTiles = value == .tiles
        works.laminate = value == .laminate
    }

    private func set(_ value: Walls) {
        works.wallTiles = value == .tiles
        works.wallpaper = value == .wallpaper ? true : nil
        works.paintWalls = value == .paint
    }

    private var finishes: some View {
        VStack(alignment: .leading, spacing: 14) {
            kindRow
            question("Что на полу?", Units.area(surfaces.floor)) {
                option("Плитка", clip: "tiles", on: floor == .tiles) { set(Floor.tiles) }
                option("Ламинат", clip: "finish", on: floor == .laminate) { set(Floor.laminate) }
                option("Не трогаем", clip: nil, on: floor == .none) { set(Floor.none) }
            }
            if works.floorTiles { formatPicker("Размер плитки", formats: Self.floorFormats, width: $works.floorTileWidthMM, length: $works.floorTileLengthMM) }
            Divider()
            question("Что на стенах?", Units.area(surfaces.wallsNet)) {
                option("Краска", clip: "roller", on: walls == .paint) { set(Walls.paint) }
                option("Обои", clip: "template", on: walls == .wallpaper) { set(Walls.wallpaper) }
                option("Плитка", clip: "tiles", on: walls == .tiles) { set(Walls.tiles) }
                option("Не трогаем", clip: nil, on: walls == .none) { set(Walls.none) }
            }
            wallDetails
        }
        .font(.body).foregroundStyle(Theme.ink)
        .padding(16).softCard()
    }

    @ViewBuilder private var wallDetails: some View {
        if works.wallTiles {
            formatPicker("Размер плитки", formats: Self.wallFormats, width: $works.wallTileWidthMM, length: $works.wallTileLengthMM)
            stepper("Высота облицовки", value: $works.wallTileHeight, range: 0...max(0.5, plan.ceilingHeight), step: 0.1,
                    text: works.wallTileHeight < 0.3 ? "до потолка".tr : Units.length(works.wallTileHeight))
            if works.wallTileHeight >= 0.3 { Toggle("Выше плитки — краска", isOn: $works.paintWalls) }
        }
        if works.wallpaper == true {
            stepper("Раппорт рисунка", value: Binding(get: { works.wallpaperRapportCm ?? 0 }, set: { works.wallpaperRapportCm = $0 > 0 ? $0 : nil }),
                    range: 0...100, step: 1, text: rapportText)
        }
        if works.floorTiles || works.wallTiles {
            stepper("Шов", value: $works.jointMM, range: 1...10, step: 0.5, text: "\(ParcelRules.format(works.jointMM, digits: 1)) " + "мм".tr)
        }
    }

    /// Вид помещения подставляет весь набор работ — и это можно вернуть.
    private var kindRow: some View {
        Menu {
            ForEach(Self.kinds, id: \.self) { kind in
                Button { choose(kind) } label: { if kind == room { Label(kind.purposeTitle.tr, systemImage: "checkmark") } else { Text(kind.purposeTitle.tr) } }
            }
        } label: {
            HStack(spacing: 6) {
                Text(room.purposeTitle.tr).font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                Image(systemName: "chevron.down").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(Text("Тип помещения"))
        .accessibilityValue(Text(room.purposeTitle.tr))
    }

    private func choose(_ kind: RoomKind) {
        guard kind != room else { return }
        let old = (room, works)
        withAnimation(.snappy) {
            room = kind
            works = RoomWorks.suggested(for: kind, design: plan.chosenProposal)
        }
        UndoCenter.shared.offer("Набор работ заменён") { withAnimation(.snappy) { (room, works) = old } }
    }

    private func question<Options: View>(_ title: String, _ area: String, @ViewBuilder _ options: () -> Options) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title.tr).font(.cardTitle).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 6)
                Text(verbatim: area).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            HStack(alignment: .top, spacing: 8) { options() }
        }
    }

    private func option(_ title: String, clip: String?, on: Bool, _ choose: @escaping () -> Void) -> some View {
        Button { Haptics.selection(); withAnimation(.snappy) { choose() } } label: {
            VStack(spacing: 6) {
                if let clip { MaketShelfClipIcon(name: clip, size: 52, playing: on) } else { GradientIconTile("minus", size: 52) }
                Text(title.tr).font(.footnote.weight(.semibold)).lineLimit(title.tr.wordLines).minimumScaleFactor(0.8).multilineTextAlignment(.center)
            }
            .padding(.vertical, 10).padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: 100)
            .maketChoice(on)
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Цены

    @ViewBuilder private func money(_ groups: [MaterialGroup], _ fit: MaterialPriceFit?) -> some View {
        let asks = PriceAsk.room(groups)
        if let count = prices.searching[plan.id] {
            AIWaitCard(.materialPrices, stage: String(format: "Ищем цены, позиций: %lld".tr, count), startedAt: prices.began[plan.id])
        }
        if let failure = prices.failures[plan.id] { FailureNote(failure) }
        if let fit, !fit.rows.isEmpty { sum(fit, groups) }
        if prices.searching[plan.id] == nil {
            let missing = fit?.missing.count ?? asks.count
            if missing > 0 { find(groups, asks: asks, missing: missing, first: fit == nil) }
            else if let fit, let since = fit.since {
                let batch = city.map { MaterialPrices.batch(asks, known: prices.records[plan.id]?.prices, city: $0, refresh: true).count } ?? 0
                PriceAgeCard(since: since, city: fit.city, items: batch) { prices.search(plan, groups, city: city, refresh: true, store: store) }
            }
        }
    }

    private func find(_ groups: [MaterialGroup], asks: [PriceAsk], missing: Int, first: Bool) -> some View {
        let count = city.map { MaterialPrices.batch(asks, known: prices.records[plan.id]?.prices, city: $0, refresh: false).count } ?? min(missing, FoundPrices.batch)
        return VStack(alignment: .leading, spacing: 12) {
            Text(first ? "Сколько это стоит в вашем городе".tr : String(format: "Новых материалов без цены: %lld".tr, missing)).font(.cardTitle).foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            if first || city == nil { PriceCityRow(plain: true, note: city == nil ? "цены ищем в нём".tr : nil) }
            AIGateBox(.materialPrices, items: count, verb: "Найти цены", place: AIPlace(title: plan.name, planID: plan.id), blocked: city == nil ? "Выберите город: цены ищем в нём" : nil, secondary: true) { _ in
                prices.search(plan, groups, city: city, store: store)
            }
        }
        .padding(16).softCard()
    }

    private func sum(_ fit: MaterialPriceFit, _ groups: [MaterialGroup]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Материалы").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
            Text(verbatim: CalculationEngine.money(fit.total)).maketFont(34, .semibold, relativeTo: .largeTitle, digits: true).tracking(-1).foregroundStyle(Theme.ink)
                .contentTransition(.numericText(value: fit.total)).lineLimit(1).minimumScaleFactor(0.6)
            Text(verbatim: String(format: "от %@ до %@".tr, CalculationEngine.money(fit.low), CalculationEngine.money(fit.high))).font(.body).foregroundStyle(Theme.inkSecondary)
            if fit.notFound > 0 {
                Text(verbatim: String(format: "Без цены — не нашли: %lld".tr, fit.notFound)).font(.subheadline).foregroundStyle(Theme.warning)
            }
            Button { Haptics.selection(); withAnimation(.snappy) { goodsOpen.toggle() } } label: {
                HStack {
                    Text("Цены и ссылки на магазины").font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.down").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).rotationEffect(.degrees(goodsOpen ? 180 : 0))
                }
                .frame(minHeight: 48).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if goodsOpen { ForEach(fit.rows) { MaterialPriceLine(row: $0) } }
            BudgetPutRow(transfer: { store.materialsTransfer(room: plan.id, rows: fit.rows.map { (name: $0.name, sum: $0.total) }) }, separator: false)
        }
        .padding(16).softCard()
    }

    // MARK: Что купить

    private func goods(_ groups: [MaterialGroup]) -> some View {
        ForEach(groups) { group in
            VStack(alignment: .leading, spacing: 0) {
                Text(group.title.tr).font(.title3.weight(.semibold)).tracking(-0.4).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader).padding(.bottom, 4)
                ForEach(group.lines) { line in goodsRow(line) }
            }
            .padding(16).softCard()
        }
    }

    /// Крупно — сколько нести к кассе; количество в метрах и норма — пояснением.
    private func goodsRow(_ line: MaterialLine) -> some View {
        let amount = ParcelRules.format(line.quantity, digits: line.quantity < 10 ? 1 : 0) + " " + line.unit.trUnit(line.quantity)
        let packs = line.packs.flatMap { count in line.pack.map { "\(count) × " + $0.trNumbers } }
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(line.name.trNumbers).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                Text(verbatim: packs ?? amount).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink).multilineTextAlignment(.trailing)
                    .contentTransition(.numericText(value: line.quantity))
            }
            Text(verbatim: packs == nil ? line.norm.trNumbers : amount + " · " + line.norm.trNumbers).font(.subheadline).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 11)
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    // MARK: Черновые работы

    /// Включённые черновые работы словами — видно и в свёрнутом виде.
    private var roughLine: String {
        var parts: [String] = []
        if works.waterproofing { parts.append("гидроизоляция".tr) }
        if works.plaster { parts.append("штукатурка".tr) }
        if works.screed { parts.append("стяжка".tr) }
        if works.selfLeveling { parts.append("наливной пол".tr) }
        if works.resolvedPutty != .off { parts.append("шпаклёвка".tr) }
        if works.skirting { parts.append("плинтус".tr) }
        return parts.isEmpty ? "ничего не выбрано".tr : parts.joined(separator: ", ")
    }

    private var rough: some View {
        VStack(alignment: .leading, spacing: 14) {
            fold("Черновые работы — для мастера", roughLine, open: $roughOpen)
            if roughOpen { roughWorks }
        }
        .padding(16).softCard()
    }

    private func fold(_ title: String, _ note: String, open: Binding<Bool>) -> some View {
        Button { Haptics.selection(); withAnimation(.snappy) { open.wrappedValue.toggle() } } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.tr).font(.cardTitle).foregroundStyle(Theme.ink)
                    Text(verbatim: note.tr).font(.subheadline).foregroundStyle(Theme.muted)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).rotationEffect(.degrees(open.wrappedValue ? 180 : 0))
            }
            .frame(minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text(open.wrappedValue ? "Свернуть" : "Показать"))
    }

    @ViewBuilder private var roughWorks: some View {
        Group {
            wetWorks
            Divider()
            wallWorks
            Divider()
            floorWorks
            Divider()
            demolition
            points
        }
        .font(.body).foregroundStyle(Theme.ink).tint(Theme.fill)
    }

    @ViewBuilder private var wetWorks: some View {
        Toggle("Гидроизоляция (санузел)", isOn: $works.waterproofing)
        if works.waterproofing { Toggle("Душевая зона без поддона", isOn: $works.showerZone) }
    }

    @ViewBuilder private var wallWorks: some View {
        Toggle("Штукатурка стен по маякам", isOn: $works.plaster)
        if works.plaster {
            PillSegmented(selection: $works.plasterCement, segments: [PillSegment("Гипсовая", value: false), PillSegment("Цементная", value: true)], style: .neutral)
                .accessibilityLabel("Штукатурка")
            stepper("Средний слой", value: $works.plasterThicknessMM, range: 5...50, step: 5, text: "\(Int(works.plasterThicknessMM)) " + "мм".tr)
            if !works.plasterCement {
                Toggle("Машинная штукатурка", isOn: Binding(get: { works.plasterMachine == true }, set: { works.plasterMachine = $0 }))
            }
        }
        choice("Шпаклёвка стен", Binding(get: { works.resolvedPutty }, set: { works.putty = $0 }), PuttyFinish.allCases) { $0.title }
        countStepper("Грунт стен, слоёв", \.primerCoats, auto: autoPrimerCoats, autoText: "\(autoPrimerCoats) · " + "авто".tr, range: 0...4)
        choice("Потолок", Binding(get: { works.resolvedCeiling }, set: { works.ceiling = $0 }), CeilingKind.allCases) { $0.title }
        if works.resolvedCeiling == .paint { Toggle("Покраска потолка", isOn: $works.paintCeiling) }
        if plan.windows.contains(where: { $0.window == nil }) {
            choice("Откосы окон", Binding(get: { works.slopes ?? .off }, set: { works.slopes = $0 }), SlopeKind.allCases) { $0.title }
        }
    }

    @ViewBuilder private var floorWorks: some View {
        Toggle("Стяжка пола", isOn: $works.screed)
        if works.screed {
            stepper("Толщина", value: $works.screedThicknessMM, range: 30...100, step: 5, text: "\(Int(works.screedThicknessMM)) " + "мм".tr)
            Toggle("Мокрая стяжка (ЦПС)", isOn: Binding(get: { works.screedWet == true }, set: { works.screedWet = $0 }))
        }
        Toggle("Наливной пол", isOn: $works.selfLeveling)
        if works.selfLeveling { stepper("Толщина", value: $works.selfLevelingMM, range: 2...30, step: 1, text: "\(Int(works.selfLevelingMM)) " + "мм".tr) }
        Toggle("Плинтус", isOn: $works.skirting)
        surveyHint
    }

    @ViewBuilder private var demolition: some View {
        choice("Демонтаж пола", Binding(get: { works.demolishFloor ?? .keep }, set: { works.demolishFloor = $0 }), DemolitionFloor.allCases) { $0.title }
        choice("Демонтаж стен", Binding(get: { works.demolishWalls ?? .keep }, set: { works.demolishWalls = $0 }), DemolitionWalls.allCases) { $0.title }
    }

    @ViewBuilder private var points: some View {
        if room == .bathroom || room == .kitchen || works.plumbingPoints != nil {
            countStepper("Сантехточек", \.plumbingPoints, auto: nil, autoText: "по дизайну".tr, range: 0...40)
        }
        countStepper("Электроточек", \.electricPointsOverride, auto: nil, autoText: "по плану электрики".tr, range: 0...80)
        Text("Демонтаж, грунт, шпаклёвка, откосы и точки идут в смету «С черновыми работами».")
            .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
    }

    /// «32 см» или «без раппорта».
    private var rapportText: String {
        let rapport = works.wallpaperRapportCm ?? 0
        return rapport > 0 ? "\(Int(rapport)) " + "см".tr : "без раппорта".tr
    }

    /// Слоёв грунта на стенах, если не задать своё: перед штукатуркой, шпаклёвкой и финишем — по слою.
    private var autoPrimerCoats: Int {
        (works.plaster ? 1 : 0) + (works.resolvedPutty != .off ? 1 : 0) + (works.paintWalls || works.wallpaper == true ? 1 : 0)
    }

    /// Выбор из меню справа: подпись слева, значение справа (как «Формат»).
    private func choice<Option: Hashable & Identifiable>(_ title: String, _ selection: Binding<Option>, _ options: [Option],
                                                          label: @escaping (Option) -> String) -> some View {
        HStack(spacing: 8) {
            Text(title.tr).foregroundStyle(Theme.muted)
            Spacer(minLength: 8)
            Picker(title.tr, selection: selection) {
                ForEach(options) { option in Text(label(option).tr).tag(option) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
        }
    }

    /// Своя цифра (слоёв, точек) или автоматически (nil): «↺» возвращает автоматический счёт.
    private func countStepper(_ title: String, _ path: WritableKeyPath<RoomWorks, Int?>, auto: Int?, autoText: String,
                              range: ClosedRange<Int>) -> some View {
        let value = works[keyPath: path]
        return Stepper(value: Binding(get: { value ?? auto ?? 0 }, set: { works[keyPath: path] = $0 }), in: range) {
            HStack(spacing: 8) {
                Text(title.tr).foregroundStyle(Theme.muted)
                Spacer(minLength: 8)
                Text(value.map { String($0) } ?? autoText).fontWeight(.semibold).monospacedDigit()
                if value != nil {
                    // Подписанная кнопка: вернуть автоматический счёт.
                    Button { works[keyPath: path] = nil } label: {
                        Label("Авто", systemImage: "arrow.uturn.backward.circle").labelStyle(.titleAndIcon)
                            .font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                    }
                    .buttonStyle(.quiet)
                    .accessibilityLabel(Text("Считать автоматически"))
                }
            }
        }
    }

    private func formatPicker(_ title: String, formats: [String], width: Binding<Double>, length: Binding<Double>) -> some View {
        let sides = [width.wrappedValue, length.wrappedValue], current = "\(Int(sides.min() ?? 0))×\(Int(sides.max() ?? 0))"
        return HStack {
            Text(title.tr).foregroundStyle(Theme.muted)
            Spacer()
            Menu {
                ForEach(formats, id: \.self) { format in
                    Button(format + " " + "мм".tr) {
                        let parts = format.split(separator: "×").compactMap { Double($0) }
                        if parts.count == 2 { width.wrappedValue = parts[1] >= parts[0] ? parts[1] : parts[0]; length.wrappedValue = min(parts[0], parts[1]) }
                    }
                }
            } label: {
                Label(current + " " + "мм".tr, systemImage: "chevron.up.chevron.down").font(.subheadline.weight(.semibold))
            }
        }
    }

    /// Толщины по лидару: стены и пол измерены сканом — средний слой до ровной плоскости. Кнопка подставляет их.
    @ViewBuilder private var surveyHint: some View {
        if let survey = plan.survey, works.plaster || works.screed || works.selfLeveling {
            let layers = SurveyLayers(survey)
            let parts = surveyParts(layers)
            if !parts.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Label("По скану: ".tr + parts.joined(separator: ", "), systemImage: "ruler")
                        .font(.subheadline)
                        .foregroundStyle(Theme.muted)
                    if works.selfLeveling && !works.screed && layers.needsScreed {
                        Label("Перепад пола больше 30 мм — под наливной пол нужна стяжка.", systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(Theme.danger)
                    }
                    // Только включённые работы: кнопка меняет то, что видно в подсказке выше.
                    let fitted: RoomWorks = { var w = works; w.fit(to: layers, onlyEnabled: true); return w }()
                    if fitted != works {
                        Button("Взять толщины со скана") {
                            withAnimation(.snappy) { works.fit(to: layers, onlyEnabled: true) }
                        }
                        .font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
                    }
                }
            }
        }
    }

    /// «штукатурка 20 мм, стяжка 45 мм» — по включённым работам.
    private func surveyParts(_ layers: SurveyLayers) -> [String] {
        var parts: [String] = []
        if works.plaster, let mm = layers.plasterMM { parts.append(String(format: "штукатурка %lld мм".tr, Int(mm))) }
        if works.screed, let mm = layers.screedMM { parts.append(String(format: "стяжка %lld мм".tr, Int(mm))) }
        if works.selfLeveling, let mm = layers.selfLevelingMM { parts.append(String(format: "наливной пол %lld мм".tr, Int(mm))) }
        return parts
    }

    private func stepper(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, text: String) -> some View {
        Stepper(value: value, in: range, step: step) {
            HStack { Text(title.tr).foregroundStyle(Theme.muted); Spacer(); Text(text).fontWeight(.semibold).monospacedDigit() }
        }
    }

    // MARK: Калькуляторы с размерами комнаты

    private var calculators: some View {
        VStack(alignment: .leading, spacing: 10) {
            fold("Посчитать в калькуляторе", "размеры комнаты уже подставлены", open: $calculatorsOpen)
            if calculatorsOpen {
                let items = PlanMaterials.calculations(plan)
                ForEach(items) { item in
                    NavigationLink {
                        CalculatorView(kind: item.kind, initialValues: item.values, measurementNote: "Размеры взяты из плана комнаты. Перед закупкой проверьте их рулеткой.")
                    } label: {
                        MaketActionRowLabel(symbol: item.kind.icon, title: item.title, separator: item.id != items.last?.id)
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                }
            }
        }
        .padding(16).softCard()
    }

    // MARK: Отправить

    private func shareText(_ groups: [MaterialGroup], _ fit: MaterialPriceFit?) -> String {
        var lines = [RoomMaterials.text(plan, groups: groups) { $0.trNumbers }]
        if let fit, !fit.rows.isEmpty {
            lines += ["", String(format: "Цены · %@".tr, fit.city)]
            for row in fit.rows {
                let price = row.hasPrice ? CalculationEngine.money(row.total) : "нет цены".tr
                var line = "• " + row.name.trNumbers + ": " + price
                if let url = row.sources?.first?.url, !url.isEmpty { line += " — " + url } else if row.hasPrice { line += " (" + "ориентир".tr + ")" }
                lines.append(line)
            }
            lines.append("Итого материалы".tr + ": " + CalculationEngine.money(fit.total))
        }
        lines += ["", Brand.shareFooter]
        return lines.joined(separator: "\n")
    }

    // MARK: Рендер с этой отделкой

    private var visualSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Рендер с этой отделкой").font(.title3.weight(.semibold)).tracking(-0.4).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            Text("Ваша комната с полом и стенами из расчёта. Цвета можно поменять.").font(.subheadline).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let render { picture(render) }
            OptionChips(RoomLook.floorTones, selection: $look.floorTone, title: works.floorTiles ? "Плитка на полу" : "Пол")
            if works.floorTiles || works.wallTiles { OptionChips(RoomLook.tileLooks, selection: $look.tileLook, title: "Вид плитки") }
            OptionChips(RoomLook.wallColors, selection: $look.wallColor, title: "Цвет стен")
            if rendering || jobs.running.contains(plan.id) {
                // Рендер, начатый до того, как экран закрыли и открыли снова, ещё идёт: второй платный запуск не начинаем.
                AIWaitCard(.roomLook, stage: "Рисуем комнату…")
            } else {
                PaidButton(title: render == nil ? "Показать с этой отделкой" : "Сделать ещё раз", icon: "wand.and.stars", work: .render) { draw() }
                    .maketDisabled(store.photorealAvailable || store.usesAIServer
                                   ? nil : "Картинки ИИ сейчас не подключены — расчёт и список материалов работают и без них.", dims: false)
            }
            if let renderError { FailureNote(SavedFailure(renderError)) }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    @ViewBuilder private func picture(_ render: UIImage) -> some View {
        let whole: () -> Void = { viewing = Picture(image: render) }
        if let before {
            BeforeAfterSlider(before: before, after: render, onOpen: whole).clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        } else {
            Button(action: whole) {
                Image(uiImage: render).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                    .overlay(alignment: .bottomTrailing) { MadeByAIBadge().padding(10) }
            }
            .buttonStyle(PressScaleStyle(scale: 0.99))
        }
        if let renderTime { PerfDoneLabel(text: renderTime) }
        MaketButton(title: "Открыть картинку", icon: "arrow.up.left.and.arrow.down.right", primary: false, fill: true, action: whole)
    }

    private func showSaved() {
        render = RoomLookStore.load(plan.id, finish: true)
        before = RoomLookStore.loadBase(plan.id, finish: true)
    }

    /// От имени запуска: дороже цены под кнопкой сервер не спишет, а спросит; комната — в «На что ушли кредиты».
    private func draw() {
        guard !ExampleHouse.shared.stops(.render) else { return }
        let launch = AILaunch(.render, price: BillingCenter.shared.price(.render), place: AIPlace(title: plan.name, planID: plan.id, objectID: store.activeProjectID))
        Task { await launch.run { await visualize() } }
    }

    /// Комната с выбранной отделкой — через общий геометрически точный конвейер: точный эскиз из 3D, ИИ меняет только
    /// материалы и свет, iPhone сверяет линии; искажённый кадр перерисовывается, не вышло — точный 3D‑кадр с пометкой.
    /// Выбранная отделка строится в 3D до съёмки эскиза (цвет и рисунок пола, цвет стен, плитка на стенах): ИИ видит её
    /// на кадре 1 и не перекрашивает комнату сам, а швы плитки есть на эскизе и не считаются выдуманными линиями.
    private func visualize() async {
        let dressed = look.proposal(plan: plan, works: works, room: room)
        // Кнопка гаснет сразу: съёмка эскиза тоже идёт под индикатором, второе нажатие не начнёт второй запуск.
        guard !jobs.running.contains(plan.id) else { return }
        rendering = true; renderError = nil; renderTime = nil
        let planID = plan.id
        jobs.running.insert(planID)
        defer { rendering = false; jobs.running.remove(planID) }
        guard let sketch = await LockedShots.roomAsync(plan: plan, proposal: dressed) else { renderError = "Не получилось построить вид комнаты."; return }
        var recipe = RenderRecipe(feature: .materials, view: .interior, fov: sketch.fov, aspect: "4:3")
        recipe.light = .day
        recipe.outside = .plain
        recipe.style = look.finishes(works: works)
        let facts = Room3DBuilder.facts(plan: plan, proposal: dressed) + " The room right after renovation, ready to move in."
        let job = RenderJobState.shared("materials-\(plan.id)")
        job.begin(frames: 1)
        // Плашка задачи: ход и «Остановить» (ключ «render:materials-…» — та же задача, что «render-materials-…»).
        let liveID = "render-materials-\(plan.id)"
        LiveProgress.shared.start(liveID, kind: "render", title: "Комната с отделкой".tr, symbol: "wand.and.stars", stage: "Рисуем фото комнаты…".tr,
                                  place: plan.name, expected: 60)
        do {
            // Свой ключ на каждое нажатие: повтор после обрыва связи или возврата из фона присоединяется к рисующемуся
            // кадру (или берёт готовый из кэша) и не оплачивается второй раз; «Нарисовать заново» — новый вариант.
            let requestKey = "render:materials-\(plan.id):\(UUID().uuidString.prefix(8))"
            let result = try await LockedShots.render(sketch, recipe: recipe, facts: facts, requestKey: requestKey,
                                                      library: .renders, useAnchor: false, job: job, store: store)
            render = result.image
            renderTime = result.seconds.map { PerfText.done($0) }
            if result.fallback {
                // Точный 3D‑кадр — только на этот раз и с пометкой: облик комнаты (картинка объекта, его галерея) не
                // заменяется им, прежний одобренный облик остаётся; «Нарисовать заново» доступно. Шторка «до/после»
                // не нужна — обе стороны были бы одним и тем же кадром.
                before = nil
                renderError = result.fallbackMessage(" ")
                Haptics.warning()
            } else {
                before = sketch.beauty
                let pictures = HouseBuildBox(value: (after: result.image, before: sketch.beauty)), room = plan.id
                await Task.detached(priority: .userInitiated) {
                    RoomLookStore.save(pictures.value.after, for: room, finish: true)
                    RoomLookStore.saveBase(pictures.value.before, for: room, finish: true)
                }.value
                NotificationCenter.default.post(name: MyFiles.changed, object: nil)
                Haptics.success()
            }
            LiveProgress.shared.finish(liveID, stage: result.doneMessage(), action: "Смотреть".tr)
        } catch {
            LiveProgress.shared.finish(liveID, stage: error.localizedDescription, failed: true)
            // Остановили с плашки — без извинений.
            if error is CancellationError || (error as? RenderStop) == .cancelled { return }
            renderError = error.localizedDescription
            HelperCenter.shared.noted(error, action: "Рендер")
        }
    }
}

/// Одна строка найденных цен: сколько, по чём и где это продают.
private struct MaterialPriceLine: View {
    let row: MarketEstimateRow

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(row.name.trNumbers).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                Text(verbatim: row.hasPrice ? CalculationEngine.money(row.total) : "нет цены".tr).font(.body.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(row.hasPrice ? Theme.ink : Theme.muted)
            }
            if let example = row.example, !example.isEmpty { Text(verbatim: example).font(.subheadline).foregroundStyle(Theme.muted) }
            PriceSourceLinks(sources: row.sources ?? [], hasPrice: row.hasPrice)
        }
        .padding(.vertical, 10)
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }
}

/// Ссылки на предложения, по которым взята цена; без ссылки — пометка «ориентир».
struct PriceSourceLinks: View {
    let sources: [MarketEstimateSource]
    var hasPrice = true
    var body: some View {
        if !sources.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(sources.prefix(3), id: \.url) { source in
                        if let url = URL(string: source.url) {
                            Link(destination: url) {
                                Label(source.title.isEmpty ? (url.host ?? "источник") : source.title, systemImage: "link").font(.footnote.weight(.semibold)).lineLimit(1)
                                    .padding(.horizontal, 9).padding(.vertical, 5).background(Theme.accentTint, in: MaketPlate()).foregroundStyle(Theme.accent)
                            }
                        }
                    }
                }
            }
        } else if hasPrice {
            Text("ориентир — без ссылки").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
        }
    }
}

/// Цвета и вид отделки для картинки — простые варианты, без каталога.
struct RoomLook: Equatable {
    var floorTone = "light"
    var tileLook = "stone"
    var wallColor = "white"

    static let floorTones = [("light", "Светлый"), ("medium", "Средний"), ("dark", "Тёмный")]
    static let tileLooks = [("stone", "Под камень"), ("concrete", "Под бетон"), ("wood", "Под дерево"), ("plain", "Однотонная")]
    static let wallColors = [("white", "Белые"), ("beige", "Бежевые"), ("grey", "Серые"), ("warm", "Тёплые"), ("green", "Шалфей")]

    /// Пол и стены по‑английски (для фактов сцены и рецепта).
    private func surfaces(works: RoomWorks) -> (floor: String, walls: String) {
        let tone = ["light": "light", "medium": "medium-tone", "dark": "dark"][floorTone] ?? "light"
        let tile = ["stone": "marble-look", "concrete": "concrete-look", "wood": "wood-look", "plain": "plain matte"][tileLook] ?? "matte"
        let wall = ["white": "warm white", "beige": "soft beige", "grey": "light grey", "warm": "warm sand", "green": "muted sage green"][wallColor] ?? "white"
        var floor: String
        if works.floorTiles {
            floor = "\(tone) \(tile) porcelain floor tiles \(Int(works.floorTileLengthMM))x\(Int(works.floorTileWidthMM)) mm with thin \(Int(works.jointMM)) mm grout lines"
        } else if works.laminate {
            floor = "\(tone) oak laminate flooring"
        } else {
            floor = "\(tone) smooth floor finish"
        }
        var walls: String
        if works.wallTiles {
            let height = works.wallTileHeight < 0.3 ? "floor to ceiling" : "up to \(String(format: "%.1f", works.wallTileHeight)) m, \(wall) matte paint above"
            walls = "\(tile) wall tiles \(Int(works.wallTileWidthMM))x\(Int(works.wallTileLengthMM)) mm \(height)"
        } else {
            walls = "smooth walls painted matte \(wall)"
        }
        return (floor, walls)
    }

    /// Отделка по‑английски для рецепта (стиль кадра): пол, стены, потолок — только материалы и цвета.
    func finishes(works: RoomWorks) -> String {
        let parts = surfaces(works: works)
        let skirting = works.skirting ? " Neat skirting boards." : ""
        return "Floor: \(parts.floor). Walls: \(parts.walls). Ceiling: flat, painted matte white.\(skirting)"
    }

    /// Цвет пола по тону и виду плитки (или ламината), #RRGGBB.
    private func floorHex(works: RoomWorks) -> String {
        let index = ["light": 0, "medium": 1, "dark": 2][floorTone] ?? 0
        let tones: [String]
        if works.floorTiles {
            switch tileLook {
            case "concrete": tones = ["#C9C6C0", "#9C9993", "#5F5D5A"]
            case "wood": tones = ["#CDB08C", "#A27B55", "#5E4330"]
            case "plain": tones = ["#E8E6E1", "#BDB8B0", "#55524E"]
            default: tones = ["#E4E0D8", "#B9B2A6", "#5E5A55"]
            }
        } else {
            tones = ["#D2B48C", "#A47C52", "#5B4030"]
        }
        return tones[index]
    }

    /// Комната с этой отделкой для 3D‑эскиза: пустая (как на экране), пол — плитка или доска выбранного тона, стены —
    /// выбранного цвета, плитка на стенах — рисунком с швами. Высота раскладки на стене в 3D не повторяется:
    /// швы выше неё ИИ просто не рисует, а отсутствие линии проверка не наказывает.
    func proposal(plan: FloorPlan, works: RoomWorks, room: RoomKind) -> DesignProposal? {
        guard var proposal = OfflineDesigner.propose(plan: plan, style: "", purpose: room.purposeTitle, wishes: "") else { return nil }
        proposal.furniture = []
        proposal.zones = []
        let wall = ["white": "#F3F0EA", "beige": "#E6D9C4", "grey": "#D5D5D2", "warm": "#E8D8BE", "green": "#B7C2AE"][wallColor] ?? "#F3F0EA"
        proposal.palette = [wall, floorHex(works: works)]
        proposal.floor.color = floorHex(works: works)
        proposal.floor.pattern = ""
        if works.floorTiles {
            proposal.floor.material = "Керамогранит"
            proposal.floor.details = ""
        } else if works.laminate {
            proposal.floor.material = "Ламинат"
            proposal.floor.details = ""
        }
        proposal.walls.color = wall
        proposal.walls.material = works.wallTiles ? "Керамическая плитка" : "Краска"
        proposal.walls.pattern = works.wallTiles ? (["stone": "tile-marble", "concrete": "tile-square", "wood": "tile-square", "plain": "tile-square"][tileLook] ?? "tile-square") : ""
        proposal.ceiling.color = "#FFFFFF"
        proposal.ceiling.english = "flat matte painted ceiling"
        // Факты сцены описывают ту же отделку, что и 3D, а не встроенный «современный» стиль (плитку на стенах факты
        // называют по каталогу рисунка; размер и высоту раскладки рецепт берёт из `finishes`).
        let parts = surfaces(works: works)
        proposal.floor.english = parts.floor
        proposal.walls.english = parts.walls
        proposal.renderPromptEnglish = finishes(works: works)
        return proposal
    }
}

/// Картинки комнаты — в телефоне, чтобы не рисовать заново: её вид из «Дизайна по фото» и рендер отделки (`finish`), каждая своим файлом.
enum RoomLookStore {
    private static func url(_ id: UUID, _ finish: Bool, _ ext: String) -> URL {
        let folder = UserDataPaths.base.appendingPathComponent("RoomLooks", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(id.uuidString + (finish ? "-finish." : ".") + ext)
    }
    private static func read(_ url: URL) -> UIImage? { (try? Data(contentsOf: url)).flatMap(UIImage.init(data:)) }

    /// Как комната станет: её вид, а нет его — рендер отделки.
    static func look(_ id: UUID) -> UIImage? { UserDataPaths.roomPicture(id).flatMap(read) }
    static func load(_ id: UUID, finish: Bool = false) -> UIImage? { read(url(id, finish, "jpg")) }
    static func save(_ image: UIImage, for id: UUID, finish: Bool = false) { try? image.jpegData(compressionQuality: 0.85)?.write(to: url(id, finish, "jpg"), options: StoreFiles.writing) }
    /// «До»: фото или 3D‑вид комнаты, по которому рисовали.
    static func loadBase(_ id: UUID, finish: Bool = false) -> UIImage? { read(url(id, finish, "base.jpg")) }
    static func saveBase(_ image: UIImage, for id: UUID, finish: Bool = false) { try? image.jpegData(compressionQuality: 0.8)?.write(to: url(id, finish, "base.jpg"), options: StoreFiles.writing) }
}

/// Рендеры отделки комнат в работе (по плану): экран закрыли и открыли снова — кнопка не начнёт второй платный, а готовая картинка встанет сама.
@MainActor final class RoomMaterialsRender: ObservableObject {
    static let shared = RoomMaterialsRender()
    @Published var running: Set<UUID> = []
}
