import SwiftUI

// MARK: - Вкладка «Дом»: мой объект
// Сверху дом с окнами (у квартиры — её макет), под ним одно дело. Пусто — «Три дела на вечер»; есть хоть что‑то — новости мастеров,
// «Часто берёте», этап, комнаты и две полки. Сам снимок и «окно крупно» — HomeHouseScene.swift, карточки — HomeCards.swift.
// Что показать, считают Core/RepairPath (этап и срок), Core/NextStep («Дальше»), Core/RoomWorkState и Core/AppCatalog (полки).

struct HomeRootView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var network = AppNetwork.shared
    @Environment(\.openPlace) private var open
    @Environment(\.colorScheme) private var scheme
    @Environment(\.horizontalSizeClass) private var width
    @State private var unsentScans = 0
    /// «Ваши объекты теперь здесь» — один раз и только тем, у кого объекты уже были: вкладки «Объекты» больше нет.
    @AppStorage("hint.objectsInHeader") private var hintSeen = false
    @State private var showsHint = false
    /// «Простой вид»: одно дело, четыре большие кнопки и ничего больше.
    @AppStorage(HomeSimple.key) private var simple = false
    /// Объект, с которого новичок начал: в нём идут «Три дела на вечер».
    @AppStorage(FirstEvening.objectKey) private var beganIn = ""
    @AppStorage(HomeWindow.seenKey) private var seenWindows = ""
    @State private var peek: HomePeek?
    /// Окно, к которому подъезжает снимок, пока открывается «крупно».
    @State private var zoom: Int?
    /// Снимок ушёл вверх из‑под шапки — у неё снова свой фон.
    @State private var passed = false

    /// Снимок уходит под часы: чёрная тема на iPhone. На светлой и на iPad — карточкой.
    private var bleeds: Bool { scheme == .dark && width != .regular && !simple }

    var body: some View {
        let path = MaketPath.active(store)
        let states = RoomWorkState.all(plans: store.floorPlans, tasks: store.projectTasks, works: store.objectWorks)
        ScrollView {
            VStack(spacing: 0) {
                if bleeds { hero(states).background(ScreenFrameReader { look($0) }) }
                VStack(alignment: .leading, spacing: 14) {
                    if !bleeds, !simple { hero(states) }
                    if showsHint { MovedObjectsHint { withAnimation(.snappy) { showsHint = false } } }
                    if simple {
                        HomeSimple(choice: NextStep.active(store)) { withAnimation(.snappy) { simple = false } }
                    } else {
                        content(path, states)
                        links
                    }
                }
                .tabRootColumn()
            }
        }
        .scrollIndicators(.hidden)
        .ignoresSafeArea(.container, edges: bleeds ? .top : [])
        .onChange(of: bleeds && !passed, initial: true) { _, over in
            withAnimation(.easeInOut(duration: 0.18)) { HeaderPhoto.shared.isOver = over }
        }
        .screenBackground()
        .helperScreen("Дом")
        // Потянули вниз — цены, возможности ИИ и остаток кредитов сразу; что обновилось, говорит плашка.
        .refreshable { if let text = await store.pullPrices() { UndoCenter.shared.saved(text) } }
        .task { await countScans() }
        // Этап «Закупка», «Дальше» и «пуст ли объект» знают о покупках только отсюда: список лежит файлом.
        .task(id: store.activeProjectID) { await PurchaseFacts.shared.refresh(store) }
        .fullScreenCover(item: $peek) { item in
            HomePeekView(start: item, rooms: windowRooms.map(\.id), states: states) { place in leavePeek(to: place) }
                .presentationBackground(.clear)
        }
        .onAppear {
            if store.isActiveObjectBlank, beganIn.isEmpty { beganIn = began }
            #if DEBUG
            if let page = HomeDemo.open { HomeDemo.open = nil; present(HomePeek(page: page)) }
            #endif
            guard !hintSeen else { return }
            hintSeen = true
            showsHint = !store.isFreshStart
        }
        .onReceive(NotificationCenter.default.publisher(for: DataDeletion.changed)) { _ in
            unsentScans = HouseScanStore.pending().count
        }
    }

    private var began: String { (store.activeProjectID ?? AppStore.looseWorkID).uuidString }

    // MARK: Верх: дом с окнами или макет квартиры

    /// Комнаты, у которых есть своё окно.
    private var windowRooms: [FloorPlan] { Array(store.floorPlans.prefix(HomePanes.panes.count)) }

    /// Квартиру или помещение назвали сами — вместо дома стоит их макет.
    private var isFlat: Bool { store.objectKind != .house && !store.isKindGuess }

    @ViewBuilder private func hero(_ states: [UUID: RoomWorkState]) -> some View {
        let objects = store.listedObjects
        let page = objects.firstIndex { $0.id == store.activeProjectID } ?? 0
        let groups = HomePanes.groups(windowRooms.count)
        let lights = lit(states, groups)
        let waits = windowRooms.indices.first { states[windowRooms[$0].id] == .done }
        let ready = !states.isEmpty && states.values.allSatisfy { $0 == .accepted }
        HomeHero(bleeds: bleeds, chip: chip(rooms: !groups.isEmpty),
                 tag: isFlat || ready ? nil : waits.map { HomeHeroTag(text: String(format: "%@ — примите".tr, windowRooms[$0].name.tr), pane: groups[$0][groups[$0].count / 2]) },
                 pages: objects.count <= 6 ? objects.count : 0, page: page, turn: { turn(objects, from: page, by: $0) }) {
            if isFlat { flat } else {
                HouseScene(time: HouseTime(hour: Calendar.current.component(.hour, from: .now)), lights: lights, allLit: ready,
                           dots: groups.isEmpty ? HomeWindow.all.indices.filter { !HomeWindow.seen(seenWindows).contains($0) } : [],
                           zoom: zoom, lift: bleeds ? 0 : HomeHeroTag.lift) { pane in look(into: pane, groups) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: heroLabel(states)))
        .accessibilityHint(Text(verbatim: isFlat ? "" : "Открыть окно крупно".tr))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { isFlat ? openFlat() : look(into: groups.first?.first ?? 0, groups) }
    }

    /// Макет квартиры; комнат ещё нет — комната, какой она может стать.
    @ViewBuilder private var flat: some View {
        let layout = MaketLayout.cached(store.floorPlans)
        Button { Haptics.tap(); openFlat() } label: {
            if layout.isEmpty {
                MaketClipPicture(clip: "home-living")
            } else {
                MaketModelView(layout: layout, threeD: true, selected: .constant(nil), showChips: false, interactive: false,
                               insets: EdgeInsets(top: bleeds ? 126 : 12, leading: 14, bottom: bleeds ? 14 : 12, trailing: 14))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(bleeds ? Theme.background : Theme.heroPanel)
                    .environment(\.colorScheme, .dark)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
    }

    private func openFlat() {
        if store.floorPlans.isEmpty { show(.feature(0)) } else { open(.objectMap) }
    }

    private func heroLabel(_ states: [UUID: RoomWorkState]) -> String {
        HomeSummary.line(Array(states.values), area: area) ?? "Дом с окнами: что умеет приложение".tr
    }

    private var area: String { Units.area(store.floorPlans.reduce(0) { $0 + $1.area }, digits: 1) }

    private func lit(_ states: [UUID: RoomWorkState], _ groups: [[Int]]) -> [Int: HouseLight] {
        var out: [Int: HouseLight] = [:]
        if groups.isEmpty {
            for pane in HomeWindow.seen(seenWindows) { out[pane] = .on }
        }
        for (index, panes) in groups.enumerated() {
            // Одна‑единственная комната и работ ещё нет: свет зажёгся по‑настоящему, а не вполсилы.
            let light = HouseLight(states[windowRooms[index].id] ?? .notStarted)
            for pane in panes { out[pane] = light == .dim && groups.count == 1 ? .on : light }
        }
        return out
    }

    private func chip(rooms: Bool) -> HomeHeroChip? {
        if !network.online { return HomeHeroChip(symbol: "wifi.slash", text: "Нет сети, всё сохранится".tr) }
        guard !rooms else { return nil }
        let left = HomeWindow.all.count - HomeWindow.seen(seenWindows).count
        if isFlat { return left == 0 ? nil : HomeHeroChip(symbol: "eye", text: "Что умеет приложение".tr) }
        if left == HomeWindow.all.count { return HomeHeroChip(symbol: "eye", text: "Нажмите на окно".tr) }
        return left == 0 ? nil : HomeHeroChip(symbol: "eye", text: String(format: "Впереди ещё %lld".tr, left))
    }

    /// Под шапкой уже не снимок, а строки — шапке нужен свой фон.
    private func look(_ frame: CGRect) {
        // Пока страница не разложена, высоты ещё нет — это не «прокрутили».
        guard frame.height > 40 else { return }
        let now = frame.maxY < 190
        if now != passed { passed = now }
    }

    private func turn(_ objects: [ProjectWorkspace], from page: Int, by step: Int) {
        guard objects.indices.contains(page + step) else { return }
        Haptics.selection()
        withAnimation(.easeInOut(duration: 0.3)) { store.selectProject(objects[page + step].id) }
    }

    /// Подъехали к окну и открыли крупно: своя комната, а пока их нет — возможность приложения.
    private func look(into pane: Int, _ groups: [[Int]]) {
        Haptics.tap()
        if let room = groups.firstIndex(where: { $0.contains(pane) }) {
            show(.room(windowRooms[room].id), pane)
        } else if groups.isEmpty {
            show(.feature(min(pane, HomeWindow.all.count - 1)), pane)
        } else {
            open(.addRoom)
        }
    }

    private func show(_ page: HomePeek.Page, _ pane: Int? = nil) {
        guard peek == nil, zoom == nil else { return }
        guard let pane, !UIAccessibility.isReduceMotionEnabled else { return present(HomePeek(page: page)) }
        withAnimation(.easeInOut(duration: 0.5)) { zoom = pane }
        Task {
            try? await Task.sleep(for: .milliseconds(380))
            present(HomePeek(page: page))
        }
    }

    /// Окно проявляется само, без выезда снизу.
    private func present(_ next: HomePeek?) {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { peek = next }
    }

    private func leavePeek(to place: AppPlace?) {
        present(nil)
        withAnimation(.easeInOut(duration: 0.45)) { zoom = nil }
        guard let place else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(60))
            open(place)
        }
    }

    // MARK: Под снимком

    @ViewBuilder private func content(_ path: MaketPath, _ states: [UUID: RoomWorkState]) -> some View {
        alerts
        let evening = FirstEvening(rooms: store.floorPlans.count, styled: path.designs > 0, priced: path.isDone(.smeta),
                                   working: path.underway || path.worksStarted, mine: beganIn == began)
        if store.isActiveObjectBlank {
            HomeStart(evening: evening ?? FirstEvening(rooms: 0, styled: false, priced: false, working: false, mine: true)!, flat: isFlat)
        } else {
            HomeObject(path: path, states: states, area: area, evening: evening) { beganIn = "done" }
        }
    }

    // MARK: Что случилось: скан не ушёл, цены выросли (про сеть говорит плашка на снимке)

    @ViewBuilder private var alerts: some View {
        if unsentScans > 0 {
            MaketActionGroup {
                MaketActionRow(symbol: "icloud.and.arrow.up", title: "Скан дома не отправлен", detail: "Продолжить загрузку", clip: "housescan") {
                    open(.houseOutside)
                }
            }
        }
        if let alert = store.priceAlert { PriceAlertBanner(text: alert) { store.priceAlert = nil } }
        // «Это квартира или дом?» — один раз, когда по адресу и скану не понять; у пустого объекта — под первыми делами.
        if !store.isActiveObjectBlank { ObjectKindAskChip() }
    }

    private func countScans() async {
        unsentScans = HouseScanStore.pending().count
        await Task.detached(priority: .background) { HouseScanStore.cleanupUploaded() }.value
    }

    // MARK: Внизу

    private var links: some View {
        MaketActionGroup {
            MaketActionRow(symbol: "house.and.flag", title: "Пример: Дом в соснах", detail: "готовый объект, можно всё нажимать",
                           separator: true, clip: "facadesite") { open(.example) }
            MaketActionRow(symbol: "square.grid.2x2", title: "Все функции", detail: "с ценами и роликами", separator: true, clip: "magic") { open(.allFunctions) }
            MaketActionRow(symbol: "textformat.size", title: "Простой вид", detail: "крупно: одно дело и четыре кнопки") { withAnimation(.snappy) { simple = true } }
        }
        .padding(.top, 8)
    }
}

// MARK: - Пусто: с чего начать

private struct HomeStart: View {
    let evening: FirstEvening
    /// Квартира: снимок не «тёмный дом», а комната.
    let flat: Bool
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @ObservedObject private var billing = BillingCenter.shared

    /// Стоит на жёлтой кнопке.
    private var advised: FirstRun.Way { FirstRun.advised(.this) }

    /// Дом назвали домом — съёмка снаружи и фасад; тип пока только угадан — обычные способы для комнаты. Ремонт уже идёт — чеки и сроки.
    private var ways: [FirstRun.Way] {
        FirstRun.ways(store.objectKind == .house && !store.isKindGuess ? .house : .apartment, FirstRun.Stage.saved, phone: .this)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HomeWords(title: flat ? "Начнём с одной комнаты" : evening.title, note: evening.note)
            HomeSteps(evening: evening) { _ in open(AppPlace(advised)) }
            if let gift = CreditGift.line(billing.me) {
                Label { Text(verbatim: gift) } icon: { Image(systemName: "gift.fill").foregroundStyle(Theme.accent) }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
                    .frame(maxWidth: .infinity)
            }
            ObjectKindAskChip()
            MaketGlassShelf(title: "Или начните иначе", items: others).padding(.top, 8)
            MaketActionGroup {
                MaketActionRow(symbol: "square.dashed", title: "Другие способы", detail: "размеры, готовая комната, из файла",
                               separator: true, clip: "template") { open(.addRoom) }
                MaketActionRow(symbol: "checkmark.shield", title: "Проверить смету мастера", detail: "где завышено и что забыли",
                               value: checkPrice, valueKind: .assistant, separator: true, clip: "quotecheck") { open(.quoteCheck) }
                MaketActionRow(symbol: "person.badge.plus", title: "Меня пригласили или есть копия", detail: "по коду или из файла",
                               clip: "team") { open(.joinByCode) }
            }
            HowItWorksCard()
        }
    }

    /// Способы, кроме того, что на жёлтой кнопке, и четвёртым — готовый дом.
    private var others: [MaketGlassFunction] {
        .shelf(ways.filter { $0 != advised }.map { AppPlace($0) }, open: open)
            + [MaketGlassFunction(id: "spot-example", icon: "facadesite", title: "Готовый дом", note: "") { open(.example) }]
    }

    private var checkPrice: String? {
        let price = billing.price(.quoteCheck)
        switch price {
        case .credits, .pack: return price.text
        case .free, .loading, .failed, .atLaunch: return nil
        }
    }
}

// MARK: - Объект, в котором что‑то есть

private struct HomeObject: View {
    let path: MaketPath
    let states: [UUID: RoomWorkState]
    let area: String
    let evening: FirstEvening?
    let closeEvening: () -> Void
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var links = ObjectLinks.shared
    @ObservedObject private var smeta = DocEstimateCenter.shared
    /// Цена «Плана по фото» на полке приходит с сервера.
    @ObservedObject private var billing = BillingCenter.shared
    @Environment(\.openPlace) private var open

    var body: some View {
        let choice = NextStep.active(store)
        VStack(alignment: .leading, spacing: 14) {
            top(choice)
            HomeStories(object: store.activeProjectID)
            HomePicksRow().padding(.top, 8)
            HomeStage(readiness: path.readiness).padding(.top, 8)
            HomeRooms(states: states).padding(.top, 8)
            MaketGlassShelf(title: "Всё об объекте", items: .shelf(AppCatalog.objectShelf, open: open)).padding(.top, 8)
            MaketGlassShelf(title: "Измерить", items: .shelf(measure, open: open)).padding(.top, 8)
        }
    }

    /// Новичку — его три дела, остальным — строка про комнаты и одно «Дальше»; всё сделано — «Дом готов».
    @ViewBuilder private func top(_ choice: NextStep.Choice) -> some View {
        if let evening, !choice.step.isLate {
            HomeWords(title: evening.title, note: evening.note)
            HomeSteps(evening: evening, finish: closeEvening) { step in open(place(step)) }
        } else if choice.step.kind == .finished {
            HomeWords(title: "Готово, можно жить", note: HomeSummary.line(Array(states.values), area: area) ?? "Все этапы пройдены".tr)
            HomeFinished()
        } else {
            if let line = HomeSummary.line(Array(states.values), area: area) {
                Text(verbatim: line).font(.subheadline.weight(.medium)).foregroundStyle(Theme.inkSecondary)
                    .multilineTextAlignment(.center).frame(maxWidth: .infinity)
            }
            HomeNextCard(choice: choice, pipes: HiddenWorksHint.shows(path: path, plans: store.floorPlans, photos: store.projectPhotos, states: states))
        }
    }

    private func place(_ step: FirstEvening.Step) -> AppPlace {
        switch step {
        case .room: return .addRoom
        case .style: return store.floorPlans.first.map { .room($0.id, .design) } ?? .addRoom
        case .price: return store.floorPlans.first.map { .room($0.id, .estimate) } ?? .estimate
        }
    }

    private var measure: [AppPlace] { AppCatalog.measureShelf(store.objectKind, pro: RoomScanView.lidarAvailable) }
}

// MARK: - Комнаты

private struct HomeRooms: View {
    let states: [UUID: RoomWorkState]
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var links = ObjectLinks.shared
    @Environment(\.openPlace) private var open
    /// Ширина плитки растёт вместе со шрифтом.
    @ScaledMetric(relativeTo: .headline) private var side: CGFloat = 150

    /// Комната, снятый снаружи дом или «Добавить комнату» — всё одним рядом.
    private enum Tile: Identifiable {
        case room(FloorPlan), house(ObjectLinks.Link), add
        var id: String {
            switch self {
            case .room(let plan): return plan.id.uuidString
            case .house(let link): return link.id
            case .add: return "add"
            }
        }
    }

    private var houses: [ObjectLinks.Link] {
        store.activeProjectID.map { links.items(in: $0, kind: .houseScan) } ?? []
    }

    /// Не больше восьми: первыми — где идёт работа; снятый дом виден всегда. Последняя — «Добавить комнату».
    private var tiles: [Tile] {
        let house = houses.prefix(1).map { Tile.house($0) }
        let rooms = RoomWorkState.ordered(store.floorPlans, states: states).prefix(8 - house.count).map { Tile.room($0) }
        return rooms + house + [.add]
    }

    var body: some View {
        if store.floorPlans.isEmpty, houses.isEmpty {
            MaketActionGroup {
                MaketActionRow(symbol: "plus", title: "Добавить комнату", detail: "камерой, по фото плана или размерами", clip: "blank") { open(.addRoom) }
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader("Комнаты", actionTitle: String(format: "Все · %lld".tr, store.floorPlans.count + houses.count)) { open(.allRooms) }
                rooms
            }
        }
    }

    private var rooms: some View {
        let steps = store.roomSteps()
        return ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(tiles) { tile in face(tile, steps: steps).frame(width: side) }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    @ViewBuilder private func face(_ tile: Tile, steps: [UUID: RoomStep]) -> some View {
        switch tile {
        case .room(let plan):
            HomeRoomTile(title: plan.name.tr, line: line(plan, step: steps[plan.id]), state: states[plan.id] ?? .notStarted) {
                MaketRoomPicture(planID: plan.id)
            } action: { open(.room(plan.id)) }
        case .house(let link):
            HomeRoomTile(title: "Дом снаружи".tr, line: link.subtitle ?? link.title.tr, state: .notStarted) {
                MaketClipPicture(clip: "shelf-housescan")
            } action: { open(.house(link.itemID)) }
        case .add:
            HomeAddRoomTile { open(.addRoom) }
        }
    }

    /// «18,4 м² · дальше: смета» — тот же следующий шаг, что на странице комнаты.
    private func line(_ plan: FloorPlan, step: RoomStep?) -> String {
        let area = Units.area(plan.area, digits: 1)
        return step.map { area + " · " + $0.short.tr } ?? area
    }
}

/// Плитка комнаты: картинка, имя и строка «18,4 м² · дальше: смета»; точка — работа идёт (жёлтая), сделана или принята (зелёная).
private struct HomeRoomTile<Picture: View>: View {
    let title: String
    let line: String
    let state: RoomWorkState
    let picture: Picture
    let action: () -> Void

    init(title: String, line: String, state: RoomWorkState, @ViewBuilder picture: () -> Picture, action: @escaping () -> Void) {
        self.title = title
        self.line = line
        self.state = state
        self.picture = picture()
        self.action = action
    }

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            VStack(alignment: .leading, spacing: 0) {
                picture.frame(height: 164).frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                words
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PressScaleStyle())
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: title).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(title.wordLines).minimumScaleFactor(0.85)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let dot { Circle().fill(dot).frame(width: 8, height: 8).accessibilityLabel(Text(state.title.tr)) }
                Text(verbatim: line).font(.subheadline.weight(.medium)).foregroundStyle(Theme.muted).lineLimit(2)
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 2).padding(.top, 9)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var dot: Color? {
        switch state {
        case .notStarted: return nil
        case .inProgress: return Theme.fill
        case .done, .accepted: return Theme.success
        }
    }
}

// MARK: - Кто обновился: «Ваши объекты теперь здесь»

private struct MovedObjectsHint: View {
    let close: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "arrow.up").font(.headline.weight(.semibold)).foregroundStyle(Theme.onAccent)
                .frame(width: 40, height: 40).background(Theme.fill, in: MaketPlate())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Ваши объекты теперь здесь").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text("Нажмите на название объекта вверху — оно есть на каждой вкладке.").font(.subheadline).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: close) {
                Image(systemName: "xmark").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Закрыть"))
        }
        .padding(14)
        .softCard()
        .transition(.opacity)
    }
}
