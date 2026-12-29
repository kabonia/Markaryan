import SwiftUI
import UIKit

// MARK: - Стек вкладки (или окна)

/// Стек одной вкладки: корень и цепочка страниц поверх него. У каждой вкладки свой объект: переход в «Деньгах»
/// перерисовывает только «Деньги», а не RootView со всеми вкладками.
@MainActor final class PlaceRail: ObservableObject {
    /// Новый номер — NavigationStack строится заново, с начала (без анимации): так сбрасываем спрятанную вкладку и
    /// выходим из любой глубины по ссылке. Убирает и экраны, открытые по‑старому (NavigationLink, флаги).
    @Published private(set) var generation = 0
    private(set) var root: PlacePage
    /// Невидимый вид в корне (FloatingTabBarStackInset): через него видно UINavigationController стека. Только смотрим.
    weak var probe: UIViewController?

    init(_ place: AppPlace? = nil) { root = PlacePage(place) }

    private var nav: UINavigationController? { probe?.navigationController }
    /// Окно, в котором стек сейчас на экране; nil — вкладка спрятана или ещё не построена.
    var hostWindow: UIWindow? { nav?.viewIfLoaded?.window }
    /// Экранов в стеке — вместе с открытыми по‑старому.
    var depth: Int { nav?.viewControllers.count ?? 1 }
    /// Анимация перехода ещё идёт.
    var moving: Bool { nav?.transitionCoordinator != nil }

    func reset() {
        probe = nil
        root = PlacePage(root.place)
        generation += 1
    }

    /// Второе касание вкладки: в начало. false — уже там.
    func popToRoot() -> Bool {
        if root.next != nil { root.next = nil; return true }
        guard depth > 1 else { return false }
        reset()
        return true
    }

    /// Ещё одно касание: наверх.
    func scrollToTop() {
        func tall(_ view: UIView) -> UIScrollView? {
            if let scroll = view as? UIScrollView, scroll.contentSize.height > scroll.bounds.height { return scroll }
            for child in view.subviews { if let found = tall(child) { return found } }
            return nil
        }
        guard let view = nav?.topViewController?.viewIfLoaded, let scroll = tall(view) else { return }
        scroll.setContentOffset(CGPoint(x: 0, y: -scroll.adjustedContentInset.top), animated: true)
    }
}

// MARK: - Навигатор: единственный способ открыть экран

@MainActor final class AppNavigator: ObservableObject {
    static let shared = AppNavigator()

    /// Окно поверх вкладок — одно на приложение: «Мои объекты», «Добавить комнату», профиль, кредиты, отправка.
    @Published var window: AppPlace?
    private(set) var windowRail = PlaceRail()
    /// Прогулка по своей комнате, квартире или примеру — во весь экран (RootView).
    @Published var walk: HomeLiveWalk?
    /// Пояснение перед примером: «Это пример» — вместо молчаливого показа чужого дома (RootView).
    @Published var note: LauncherNote?
    /// Последняя страница панели: она видна под окном профиля.
    private(set) var last = AppTab.home
    /// Узкий экран (iPhone, Slide Over): профиль — окно, а не страница.
    private(set) var compact = true

    private let rails = Dictionary(uniqueKeysWithValues: AppTab.allCases.map { ($0, PlaceRail()) })
    private var job: Task<Void, Never>?
    /// Сколько просьб ещё не исполнено.
    private var opening = 0
    private var holds: Set<UUID> = []
    /// Просьба, пришедшая, пока экран был занят: исполним, как только он освободится. Ждёт одна — последняя.
    private var waiting: (() -> Void)?
    private var store: AppStore? { HelperCenter.shared.store }

    /// Страница на экране.
    var page: AppTab { AppTab.page(store?.tab ?? 0, last: last, compact: compact) }
    func rail(_ tab: AppTab) -> PlaceRail { rails[tab, default: PlaceRail()] }
    /// Открыт занятый экран: идёт скан, подпись, знакомство, форма с введённым.
    var busy: Bool { !holds.isEmpty }

    // MARK: Вкладки

    /// Касание панели: другая вкладка — переключить; та же — в её начало; ещё раз — наверх.
    func tap(_ tab: AppTab) {
        endEditing()
        Haptics.tap()
        guard page == tab else { select(tab); return }
        if !rail(tab).popToRoot() { rail(tab).scrollToTop() }
    }

    private func select(_ tab: AppTab) { if store?.tab != tab.rawValue { store?.tab = tab.rawValue } }

    /// `store.tab` поставили по‑старому (RootView, onChange): «Дизайна» больше нет, профиль на iPhone — окно.
    func tabChanged(to raw: Int) {
        if raw == AppTab.designLegacy {
            select(.objects)
        } else if raw == AppTab.profile.rawValue, compact {
            select(last); open(.profile)
        } else if page != .profile {
            last = page
        }
    }

    /// iPad: из Slide Over во весь экран и обратно — профиль из окна становится страницей и наоборот.
    func widthChanged(compact now: Bool) {
        guard now != compact else { return }
        compact = now
        if now, store?.tab == AppTab.profile.rawValue { tabChanged(to: AppTab.profile.rawValue) }
        if !now, window == .profile { window = nil; select(.profile) }
    }

    // MARK: Открыть

    /// Касание на экране: место ложится поверх страницы, где человек, — «Назад» вернёт сюда же. Из окна — окно закрывается,
    /// место ложится на страницу под ним; шаги самого окна (`stays`) и листа со своей цепочкой (`PlaceView`) идут внутри.
    func open(_ wanted: AppPlace, from page: PlacePage? = nil) {
        if ExampleHouse.shared.step(wanted, from: page) { return }
        let place = resolve(wanted)
        endEditing()
        if place == .nika { AssistantBus.shared.listen(); return }
        if step(place, from: page) || shown(place) || creditsOver(place) { return }
        let rail = rail(self.page)
        if place.shape == .page, !covered {
            // Сверху экран, открытый по‑старому, а просят страницу под ним: цепочка не изменится, касание вышло бы пустым.
            if rail.depth > rail.root.count, rail.root.has(place) {
                run { [self] in await land(place, on: self.page) }
            } else {
                rail.root.top.open(place)
            }
            return
        }
        run { [self] in
            if await clear(for: place, jump: false) { await put(place) }
        }
    }

    /// Прыжок снаружи — ссылка, Siri, голос, уведомление, готовая комната: родная вкладка, её начало, поверх — место.
    /// Можно дождаться: `await nav.go(.estimate).value` — экран уже открыт (следующий шаг голосовой команды).
    @discardableResult func go(_ wanted: AppPlace) -> Task<Void, Never> {
        if ExampleHouse.shared.jump(wanted) { return Task {} }
        let place = resolve(wanted)
        endEditing()
        return run { [self] in
            if place == .nika { AssistantBus.shared.listen(); return }
            if shown(place) || creditsOver(place) { return }
            guard await clear(for: place, jump: true) else { return }
            switch place.shape {
            case .page, .tab: await land(place, on: place.home)
            case .window, .cover:
                // У «Снять замечание» есть своя вкладка: закрыли окно — видно, куда замечание легло.
                if place.shape == .window, place.home != .home { select(place.home) }
                await put(place)
            }
        }
    }

    /// Следующий шаг внутри окна, страницы профиля (iPad) или листа со своей цепочкой. false — это не шаг.
    private func step(_ place: AppPlace, from page: PlacePage?) -> Bool {
        let rail = rail(self.page)
        if let page, page.start !== rail.root, page.start !== windowRail.root {
            guard place.shape == .page || page.start.place.map(place.stays(in:)) == true else { return false }
            page.open(place)
            return true
        }
        if let window, place.stays(in: window) { windowRail.root.top.open(place); return true }
        if window == nil, self.page == .profile, place.stays(in: .profile), !covered { rail.root.top.open(place); return true }
        return false
    }

    /// Камера уже открыта, а её просят ещё раз (Siri, виджет): второй раз после закрытия не нужна.
    private func shown(_ place: AppPlace) -> Bool {
        switch place {
        case .scanRoom: return store?.showRoomScan == true
        case .houseOutside: return store?.showHouseScan == true
        case .ruler, .area, .outlineFloor: return store?.showAR == true
        default: return false
        }
    }

    /// «Пополнить» посреди дела — снят чек, выбран стиль, открыт лист: «Кредиты» встают поверх, а не вместо. Закрыли — дело на
    /// месте, жмём ту же кнопку. Раньше занятый экран просьбу откладывал (кнопка молчала), а лист закрывался с введённым.
    private func creditsOver(_ place: AppPlace) -> Bool {
        guard place == .credits, busy || covered, let store else { return false }
        lay(CreditsWindow(missing: 0).environmentObject(store), detents: [.large()])
        return true
    }

    /// Окно поверх всего, что уже открыто, какой бы лист ни лежал сверху. Одно: второе касание второго не откроет.
    func lay(_ view: some View, detents: [UISheetPresentationController.Detent]) {
        guard var top = host else { return }
        while let shown = top.presentedViewController, !shown.isBeingDismissed { top = shown }
        guard !(top is LaidSheet) else { return }
        let sheet = LaidSheet(rootView: AnyView(view.tint(Theme.accent)))
        sheet.sheetPresentationController?.detents = detents
        sheet.sheetPresentationController?.prefersGrabberVisible = true
        top.present(sheet, animated: true)
    }

    /// Вкладка с самого начала и поверх — место. Уже перед глазами — не мигаем.
    private func land(_ place: AppPlace, on tab: AppTab) async {
        let rail = rail(tab), top = rail.root.top
        if page == tab, rail.depth == rail.root.count, top.place?.key == place.key { top.open(place); return }
        if rail.root.next != nil || rail.depth > 1 { rail.reset() }
        select(tab)
        await settle { rail.hostWindow != nil && rail.depth == 1 }
        guard place.shape == .page else { return }
        // По одному шагу: сначала комната, о которой речь, потом сам экран — «Назад» приведёт в неё.
        for step in [place.under, place].compactMap({ $0 }) {
            rail.root.top.open(step)
            let count = rail.root.count
            await settle { rail.depth >= count && !rail.moving }
        }
        // VoiceOver: экран сменился не касанием — читать с его начала.
        UIAccessibility.post(notification: .screenChanged, argument: nil)
    }

    private func put(_ place: AppPlace) async {
        switch place.shape {
        case .tab: select(place.home)
        case .page: rail(page).root.top.open(place)
        case .window:
            if place == .profile, !compact { select(.profile); return }
            windowRail = PlaceRail(place)
            window = place
            await settle { covered }
        case .cover: if cover(place) { await settle { covered } }
        }
    }

    // MARK: Во весь экран: камера, 3D, ход задачи

    /// Прежними флагами: их обложки уже висят на RootView. Доступ к камере проверяем здесь — один раз на всё приложение.
    /// false — вместо камеры открылась страница «Нужен доступ к камере».
    private func cover(_ place: AppPlace) -> Bool {
        switch place {
        case .scanRoom, .outlineFloor, .ruler, .area:
            guard !MaketCamera.gate else { MaketCamera.wish = place; rail(page).root.top.open(.cameraAccess); return false }
            // Обычный iPhone (без датчика глубины) сканирует обводкой: углы пола по одному.
            if place == .scanRoom, Self.scansHere { store?.showRoomScan = true; return true }
            RulerStart.next = place == .ruler ? .length : (place == .area ? .area : .room)
            store?.showAR = true
        case .houseOutside: store?.showHouseScan = true
        case .studioRoom(let id): studio(id)
        // Без комнаты студия открывается домом на участке: он сам — вход во все комнаты.
        case .studio: if let id = latestRoom { studioWhole(id) } else { note = .demoStudio }
        case .liveHouse: live("", or: .demoHouse)
        case .buildWords: live("build", or: .demoBuild)
        case .xray: live("xray", or: .demoXray)
        case .yardScan: live("scan", or: .demoYard)
        case .walkRoom(let id): stroll(id)
        case .walk: if let id = latestRoom { stroll(id) } else { note = .demoWalk }
        case .process(let id): return TaskCenter.shared.showDetail(id)
        default: return false
        }
        return true
    }

    /// Скан датчиком глубины здесь возможен: iPhone Pro и камера не запрещена.
    static var scansHere: Bool { RoomScanView.lidarAvailable && !MaketCamera.gate }

    /// 3D‑студия на этой комнате; комната собрана в квартиру — вся квартира.
    func studio(_ roomID: UUID, mode: AssistantStudioMode = .inside, panel: StudioPanel? = nil) {
        if let home = apartment(of: roomID) {
            AssistantBus.shared.openStudio(apartmentID: home.id, mode: mode, panel: panel)
        } else {
            AssistantBus.shared.openStudio(planID: roomID, mode: mode, panel: panel)
        }
    }

    /// Живая студия: свой дом — тот, у которого снят двор. Комнат ещё нет или это квартира без участка — сначала пояснение, чужой дом не
    /// подставляем. «Рентген» есть и у квартиры.
    private func live(_ command: String, or kind: LauncherNote) {
        if let store, let id = LiveHouseStore.room(store.activeProjectID ?? AppStore.looseWorkID, store.floorPlans) ?? latestRoom,
           command == "xray" || store.objectKind.hasExterior { studioWhole(id, live: command) } else { note = kind }
    }

    /// Весь дом или квартира, где эта комната. `live` — что показать живой сцене; квартира открывается комнатой, как раньше.
    private func studioWhole(_ roomID: UUID, live: String? = nil) {
        guard live != nil || store?.objectKind.hasExterior == true else { studio(roomID); return }
        if let home = apartment(of: roomID) {
            AssistantBus.shared.openStudio(apartmentID: home.id, live: live ?? "")
        } else {
            AssistantBus.shared.openStudio(planID: roomID, live: live ?? "")
        }
    }

    /// Прогулка по этой комнате; комната собрана в квартиру — по всей квартире.
    private func stroll(_ roomID: UUID) {
        guard let plan = store?.floorPlans.first(where: { $0.id == roomID }) else { return }
        if let home = apartment(of: roomID) {
            walk = HomeLiveWalk(apartment: home, plan: nil)
        } else {
            walk = HomeLiveWalk(apartment: DemoContent.apartment(), plan: plan)
        }
    }

    /// «Смотреть пример» после пояснения (LauncherNoteSheet) и «Дом в соснах» по ссылке, из Siri или с виджета.
    func watchDemo(_ kind: LauncherNote, mode: AssistantStudioMode? = .inside) {
        note = nil
        if let place = kind.live { show(example: place); return }
        run { [self] in
            guard await closeWindows() else {
                if busy { waiting = { [self] in watchDemo(kind, mode: mode) } }
                return
            }
            if kind == .demoWalk {
                walk = HomeLiveWalk(apartment: DemoContent.villa(), plan: nil, isDemo: true)
            } else {
                AssistantBus.shared.openStudio(demo: true, mode: mode)
            }
            await settle { covered }
        }
    }

    /// Показ на «Доме в соснах» — вместо того, что открыто: студия, прогулка, живой дом.
    func show(example place: AppPlace) {
        run { [self] in
            guard await closeWindows() else { return }
            switch place {
            case .walk, .walkRoom: walk = HomeLiveWalk(apartment: DemoContent.villa(), plan: nil, isDemo: true)
            case .liveHouse: AssistantBus.shared.openStudio(demo: true, live: "")
            case .buildWords: AssistantBus.shared.openStudio(demo: true, live: "build")
            case .xray: AssistantBus.shared.openStudio(demo: true, live: "xray")
            case .yardScan: AssistantBus.shared.openStudio(demo: true, live: "scan")
            default: AssistantBus.shared.openStudio(demo: true, mode: .inside)
            }
            await settle { covered }
        }
    }

    /// Пришли по ссылке «Гуляем вместе»: закрыть окна и войти в чужой дом.
    func joinWalk(_ id: String) {
        note = nil
        run { [self] in
            guard await closeWindows() else {
                if busy { waiting = { [self] in joinWalk(id) } }
                return
            }
            walk = HomeLiveWalk(apartment: Apartment(id: UUID(), name: "", rooms: []), plan: nil, together: id)
            await settle { covered }
        }
    }

    private func apartment(of roomID: UUID) -> Apartment? {
        guard let store, let id = store.floorPlans.first(where: { $0.id == roomID })?.apartmentID else { return nil }
        return store.apartments.first { $0.id == id }
    }

    /// Комната, с которой работали последней.
    var latestRoom: UUID? {
        store?.floorPlans.max { ($0.editedAt ?? $0.createdAt) < ($1.editedAt ?? $1.createdAt) }?.id
    }

    // MARK: Прежние id и «последняя комната»

    /// Объект — выбрать и в «Объекты».
    private func resolve(_ place: AppPlace) -> AppPlace {
        if case .object(let id) = place {
            if id != store?.activeProjectID, store?.projectWorkspaces.contains(where: { $0.id == id }) == true { store?.selectProject(id) }
            return .tab(.objects)
        }
        return named(place)
    }

    /// Прежний id или место «последней комнаты» — настоящим местом.
    func named(_ place: AppPlace) -> AppPlace { place.resolved(room: latestRoom).ready }

    // MARK: Закрыть то, что сверху

    /// Корень главного окна: на нём висят все листы и обложки. Обычно окно видно через стек вкладки; системная камера и
    /// выбор фото снимают вкладки с экрана — тогда берём обычное окно сцены (окна Ники и согласия стоят уровнем выше).
    private var host: UIViewController? {
        if let seen = rail(page).hostWindow { return seen.rootViewController }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first { $0.windowLevel == .normal }?.rootViewController
    }
    private var covered: Bool { host?.presentedViewController != nil }

    /// Закрыть всё, что лежит поверх вкладок. false — открыт занятый экран (`holdsScreen`): не трогаем.
    func closeWindows() async -> Bool {
        guard holds.isEmpty else { return false }
        ExampleHouse.shared.leave()
        guard covered, let host else { return true }
        window = nil; walk = nil; note = nil
        store?.showRoomScan = false; store?.showHouseScan = false; store?.showAR = false
        store?.showRegionPicker = false; store?.arTransfer = nil
        HelperCenter.shared.isOpen = false
        AssistantBus.shared.studioRequest = nil
        TaskCenter.shared.presented = nil; TaskCenter.shared.detailID = nil
        var closer = SheetCloser()
        for step in 0..<SheetCloser.steps {
            guard let shown = host.presentedViewController else { return true }
            // Лист самого экрана (их больше двухсот): его флаг знает только экран — закрываем через UIKit.
            if closer.asks(step: step, arriving: shown.isBeingPresented, leaving: shown.isBeingDismissed) { dismissSheets(over: host) }
            try? await Task.sleep(for: .milliseconds(40))
        }
        return false
    }

    /// О листе, который смахнули, UIKit сообщает его экрану, а о закрытом из кода — нет. Сообщаем сами: иначе флаг экрана
    /// остался бы поднятым, и лист открылся бы снова.
    private func dismissSheets(over host: UIViewController) {
        var closed: [UIPresentationController] = []
        var top = host.presentedViewController
        while let shown = top {
            if let sheet = shown.presentationController { closed.append(sheet) }
            top = shown.presentedViewController
        }
        host.dismiss(animated: true) {
            for sheet in closed.reversed() { sheet.delegate?.presentationControllerDidDismiss?(sheet) }
        }
    }

    /// Освободить место для просьбы. Экран занят — она подождёт. Не закрылось чужое окно (выбор файла, «Поделиться») —
    /// страницу и вкладку всё равно открываем под ним: ждать нечего, `hold` о таком окне не скажет.
    private func clear(for place: AppPlace, jump: Bool) async -> Bool {
        if await closeWindows() { return true }
        if busy { waiting = { [self] in if jump { go(place) } else { open(place) } }; return false }
        return place.shape == .page || place.shape == .tab
    }

    /// Экран занят или освободился (`holdsScreen`). Освободился — открываем то, о чём просили тем временем.
    func hold(_ id: UUID, _ on: Bool) {
        if on { holds.insert(id) } else { holds.remove(id) }
        guard holds.isEmpty, let asked = waiting else { return }
        waiting = nil
        asked()
    }

    /// Сменили объект: спрятанные вкладки — с начала; на видимой закрываем только страницы вещей, которых в нём нет.
    func objectChanged() {
        for tab in AppTab.bar where tab != page { rail(tab).reset() }
        rail(page).root.close { !exists($0) }
    }

    private func exists(_ place: AppPlace) -> Bool { store.map { Self.exists(place, in: $0) } ?? true }

    /// Есть ли в этом хранилище вещь, о которой место; без вещи — всегда есть.
    static func exists(_ place: AppPlace, in store: AppStore) -> Bool {
        switch place {
        case .room(let id, _), .wall(let id, _), .acceptRoom(let id), .materialsRoom(let id), .priceRoom(let id),
             .drawingsRoom(let id), .networksRoom(let id): return store.floorPlans.contains { $0.id == id }
        case .apartment(let id): return store.apartments.contains { $0.id == id }
        case .payment(let id): return store.paymentStages.contains { $0.id == id }
        case .remark(let id): return store.objectWorks.remarks.contains { $0.id == id }
        case .act(let id): return store.objectWorks.acts.contains { $0.id == id }
        case .report(let id): return store.objectWorks.reports.contains { $0.id == id }
        case .work(let id): return store.objectWorks.schedule.contains { $0.id == id }
        case .task(let id): return store.projectTasks.contains { $0.id == id }
        case .crewLink(let id): return store.projectTeam.contains { $0.id == id }
        case .contract(let id): return store.objectWorks.contract(id) != nil
        default: return true
        }
    }

    /// Дождаться, пока навигатор откроет всё, о чём просили: следом можно показать свой лист, он его не закроет.
    func idle() async {
        while true {
            let now = job
            await now?.value
            if waiting == nil, job == now { return }
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    /// То же, но не дольше `seconds` и без ожидания занятого экрана: заставка запуска уходит, когда место из ссылки или
    /// уведомления под ней уже открыто, а знакомство её не держит.
    func settled(within seconds: Double) async {
        let limit = ContinuousClock.now + .seconds(seconds)
        while opening > 0, ContinuousClock.now < limit {
            guard (try? await Task.sleep(for: .milliseconds(30))) != nil else { return }
        }
    }

    // MARK: Мелочи

    /// Клавиатура не переезжает на новый экран.
    private func endEditing() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    /// По одному: «открой смету, потом профиль» не обгоняют друг друга.
    @discardableResult private func run(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let before = job
        opening += 1
        let task = Task { [self] in
            await before?.value
            await work()
            opening -= 1
        }
        job = task
        return task
    }

    private func settle(_ ready: () -> Bool) async {
        for _ in 0..<40 where !ready() { try? await Task.sleep(for: .milliseconds(25)) }
    }
}

/// Окно, положенное поверх остальных (`lay`): по типу видно, что оно уже открыто.
private final class LaidSheet: UIHostingController<AnyView> {}

private extension AppPlace {
    /// Экраны новых функций приезжают отдельно: пока экрана нет, место открывает ближайший готовый. Приехал — строку убрать.
    var ready: AppPlace { self }
}
