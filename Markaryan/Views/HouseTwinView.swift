import SwiftUI
import SceneKit

// MARK: - «Дом снаружи»: одна страница снятого дома
//
// Макет закреплён сверху и виден всегда: выбираешь цвет крыши — крыша меняется перед глазами. Под ним — восемь разделов
// плитками и содержимое выбранного, снизу одна главная кнопка раздела. Содержимое разделов — HouseSections.swift;
// здесь — сам дом, разделы и рендер (картинка с ракурса, три ракурса, 360°).

/// Правки обмера руками: окна и двери, убранные человеком (ошибка обмера или проём заложен). Хранится на iPhone.
enum TwinEdits {
    static func removedOpenings(_ key: String) -> Set<Int> {
        Set((UserDefaults.standard.array(forKey: "twin.removedOpenings." + key) as? [Int]) ?? [])
    }
    static func setRemoved(_ ids: Set<Int>, key: String) {
        UserDefaults.standard.set(Array(ids).sorted(), forKey: "twin.removedOpenings." + key)
    }
    /// Дом без убранных окон и дверей: стена там сплошная, площади и материалы — без них.
    static func applied(_ twin: HouseTwin) -> HouseTwin {
        var edited = twin
        let removed = removedOpenings(twin.shapeKey)
        edited.openings.removeAll { removed.contains($0.id) }
        return edited
    }
}

/// Разделы страницы дома — плитками, все сразу на виду.
enum HouseSection: String, CaseIterable, Identifiable {
    case sizes, finish, sun, around, energy, materials, drawings, count

    var id: String { rawValue }
    /// Русские ключи.
    var title: String {
        switch self {
        case .sizes: return "Размеры"
        case .finish: return "Отделка и рендер"
        case .sun: return "Солнце"
        case .around: return "Вокруг дома"
        case .energy: return "Энергия"
        case .materials: return "Материалы"
        case .drawings: return "Чертежи"
        case .count: return "Посчитать"
        }
    }
    var symbol: String {
        switch self {
        case .sizes: return "ruler"
        case .finish: return "paintbrush.pointed"
        case .sun: return "sun.max"
        case .around: return "tree"
        case .energy: return "bolt"
        case .materials: return "shippingbox"
        case .drawings: return "pencil.and.ruler"
        case .count: return "rublesign.circle"
        }
    }

    /// Раздел, где человек был в этом доме последним: «Открыть» с плашки рендера возвращает туда, а не в начало.
    @MainActor static func last(_ house: String) -> HouseSection? { UserDefaults.standard.string(forKey: "houseSection." + house).flatMap(HouseSection.init) }
    @MainActor static func keep(_ section: HouseSection, house: String) { UserDefaults.standard.set(section.rawValue, forKey: "houseSection." + house) }
}

/// Дом по его размерам: макет собирается из обмера (или из комнат), окна можно убрать — тогда он пересобирается.
struct HouseTwinEntry: View {
    let result: HouseResult
    /// Скан, из которого дом: дата, 3D‑модель как снята, удаление. nil — дом собран из комнат.
    var page: HouseScanBook.Page? = nil
    var section: HouseSection? = nil
    @State private var revision = 0

    var body: some View {
        if let twin = HouseTwin.from(result).map(TwinEdits.applied) {
            HouseOutsideView(twin: twin, look: Self.look(result), result: result, page: page, section: section) { revision += 1 }
                .id(revision)
        } else {
            HouseBareView(result: result, page: page)
        }
    }

    /// Начальная отделка — как на фото дома (ИИ определил кровлю и стены).
    static func look(_ r: HouseResult) -> TwinLook {
        var look = TwinLook()
        let cover = (r.roof?.byPhoto?.covering ?? "").lowercased()
        if cover.contains("гибк") || cover.contains("мягк") || cover.contains("shingle") { look.covering = .softroof }
        else if cover.contains("профн") { look.covering = .profroof }
        else if cover.contains("фальц") { look.covering = .seam }
        let facade = (r.roof?.byPhoto?.facade ?? "").lowercased()
        if facade.contains("кирпич") { look.facade = .brick; look.wallColor = 4 }
        else if facade.contains("сайдинг") { look.facade = .siding }
        else if facade.contains("брус") || facade.contains("дерев") || facade.contains("бревн") { look.facade = .blockhouse; look.wallColor = 1 }
        let color = (r.roof?.byPhoto?.color ?? "").lowercased()
        if color.contains("корич") || color.contains("шокол") { look.roofColor = 1 }
        else if color.contains("вишн") || color.contains("бордо") { look.roofColor = 2 }
        else if color.contains("зел") { look.roofColor = 3 }
        else if color.contains("сер") && !color.contains("тёмно") { look.roofColor = 4 }
        else if color.contains("красн") { look.roofColor = 5 }
        return look
    }
}

struct HouseOutsideView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @Environment(\.dynamicTypeSize) private var typeSize
    let twin: HouseTwin
    /// Размеры обмера; nil — дом открыт с плашки задач, у него есть только сам макет.
    let result: HouseResult?
    let page: HouseScanBook.Page?
    /// Окно или дверь убраны или возвращены — дом пересобирается.
    let onEdited: () -> Void
    @StateObject private var scene: TwinSceneController
    @ObservedObject private var network = AppNetwork.shared
    /// Платные задачи дома живут дольше экрана (спрятали — рисуют дальше): по плашке задач видно, что рендер этого дома
    /// уже идёт, и второй такой же не запускается.
    @ObservedObject private var taskCenter = TaskCenter.shared
    @State private var section: HouseSection
    @State private var imperial = Units.imperial
    // Солнце.
    @State private var day = Calendar.current.startOfDay(for: Date())
    @State private var hour = Double(Calendar.current.component(.hour, from: Date())) + 0.5
    // Материалы: цены живут здесь — кнопка «Узнать цены» закреплена внизу страницы.
    @StateObject private var prices = HousePrices()
    @State private var withFence = false
    @State private var part = TakeoffPart.roof
    /// Материалы легли в список покупок.
    @State private var bought: Set<TakeoffPart> = []
    /// Окно макета → комната внутри; пусто — комнат нет или они с домом не сошлись.
    @State private var windows: [Int: UUID] = [:]
    /// Окно, про которое приложение не знает, что за ним: спрашиваем.
    @State private var asked: AskedWindow?
    struct AskedWindow: Identifiable { let id: Int }
    /// Комната, в окно которой входим: имя поверх макета.
    @State private var entering: Entering?
    struct Entering: Equatable { let window: Int; let room: UUID; let name: String }
    @State private var onSite = false
    @State private var heroSize = CGSize.zero
    // Файлы и окна.
    @State private var shareFile: SharedFile?
    @State private var arURL: URL?
    @State private var sending = false
    @State private var asScanned = false
    @State private var picking = false
    @State private var confirmDelete = false
    @State private var problem: String?
    /// Что сейчас готовим: файл дома или чертежи.
    @State private var making: String?
    @State private var estimating = false
    @State private var helping = false
    /// Дом в 3D‑студии: фасады по этажам, забор, участок. Закрыли — отделка и предметы здесь те же, что там.
    @State private var studio = false
    /// Какие окна и двери убраны: рендер дома с лишним окном к этому дому уже не подходит.
    private let cuts: String
    // Рендер.
    @State private var renderKind = HouseRender.view
    @State private var picture: HousePicture?
    @State private var housePhotos: HousePhotoCover?
    @State private var houseProgress: (done: Int, total: Int)?
    @State private var houseNote: String?
    @State private var live360Progress: (done: Int, total: Int)?
    struct HousePhotoCover: Identifiable { let id = UUID(); let frames: [PhotoTourFrame] }
    /// Точки 360° с этой отделкой, которые надо (до)рисовать: куба нет или в нём грань точного 3D (по ключу рендера).
    @State private var live360Todo: (key: String, ids: [String])?
    /// Кадры дома последнего запуска, где ИИ исказил геометрию (вместо них точный 3D): показаны, но не сохранены
    /// как готовый результат — «Перерисовать» рисует заново только их.
    @State private var houseDraft: HouseDraft?
    struct HouseDraft {
        let key: String
        var images: [UIImage?]
        var exact: [Bool]
        /// Какие кадры рисовать заново: нет кадра или вместо него точный 3D.
        var redraw: [Int] { images.indices.filter { images[$0] == nil || (exact.indices.contains($0) && exact[$0]) } }
    }

    @MainActor init(twin: HouseTwin, look: TwinLook, result: HouseResult? = nil, page: HouseScanBook.Page? = nil,
                    section: HouseSection? = nil, onEdited: @escaping () -> Void = {}) {
        self.twin = twin
        self.result = result
        self.page = page
        self.onEdited = onEdited
        let removed = TwinEdits.removedOpenings(twin.shapeKey).sorted()
        cuts = removed.isEmpty ? "" : "-no" + removed.map(String.init).joined(separator: "_")
        _scene = StateObject(wrappedValue: TwinSceneController(twin: twin, look: look, stateKey: twin.shapeKey, keepsLook: true, houseKey: result?.key))
        _section = State(initialValue: section ?? HouseSection.last(twin.shapeKey) ?? .sizes)
    }

    private var latitude: Double { twin.latitude ?? store.userRegion?.latitude ?? 55.75 }
    private var longitude: Double { twin.longitude ?? store.userRegion?.longitude ?? 37.62 }

    // MARK: Страница

    var body: some View {
        GeometryReader { box in
            VStack(spacing: 0) {
                topBar.padding(.horizontal, 16).padding(.bottom, 8)
                hero.frame(height: heroHeight(box.size.height))
                    .overlay(alignment: .top) { if let making { StudioStatusChip(icon: "arrow.down.doc", text: making.tr, busy: true) {}.padding(.top, 12) } }
                content
            }
        }
        .screenBackground()
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Дом снаружи", details: helperDetails)
        .modifier(HouseWindows(shareFile: $shareFile, arURL: $arURL, sending: $sending, asScanned: $asScanned, picking: $picking,
                               confirmDelete: $confirmDelete, helping: $helping, problem: $problem, page: page, scene: scene, result: result,
                               lines: { takeoffLines }, onDelete: { Task { await delete() } }))
        .fullScreenCover(item: $housePhotos) { cover in PhotoTourScreen(frames: cover.frames, map: nil, title: "Дом".tr) }
        .fullScreenCover(isPresented: $studio, onDismiss: onEdited) { ProStudioScreen(house: result, startOutside: true) }
        .modifier(HouseInside(asked: $asked, onSite: $onSite, result: result) { window, room in remember(window, room) })
        .navigationDestination(isPresented: $estimating) { HouseEstimateDoor(result: result, finish: scene.look.finish, page: page) }
        .overlay {
            if let p = live360Progress { waiting(String(format: "Рисуем дом в 360°: %lld из %lld".tr, p.done, p.total), done: p.done, total: p.total, wait: .house360) }
        }
        .overlay {
            if let p = houseProgress { waiting(String(format: "Рисуем дом: %lld из %lld".tr, p.done, p.total), done: p.done, total: p.total, wait: .housePhotos) }
        }
        .onAppear { appeared() }
        .task(id: store.floorPlans.count) { await linkRooms() }
        // Смотрят 360° этого дома: напоминать о нём плашкой не нужно.
        .showsResult(scene.live360Current == nil ? nil : ResultAddress(.house, id: live360Key, part: "360"))
        .onChange(of: section) { _, now in
            HouseSection.keep(now, house: twin.shapeKey)
            if now != .finish, scene.live360Current != nil { scene.exitLive360() }
            if now != .around { scene.movingObject = nil }
            scene.showNorth(now == .sun)
            updateSun()
        }
        // Другие материалы или их цены — в списке покупок их ещё нет.
        .onChange(of: listKey, initial: true) { _, key in prices.load(pricesKey, old: key); bought = [] }
        .onChange(of: prices.found?.touched) { _, _ in bought = [] }
        // Рендер, запущенный с прошлого открытия экрана, закончился — готовое сразу у макета, «Перерисовать» только неточное.
        .onChange(of: taskRunning(housePhotosTaskID)) { _, running in if !running { restoreHouseDraft(force: true) } }
        .onChange(of: taskRunning(pictureTaskID)) { _, running in if !running { restorePicture() } }
        .onChange(of: houseKey) { _, _ in houseNote = nil; restorePicture(); restoreHouseDraft() }
        .onChange(of: live360RunningElsewhere) { _, running in if !running { Task { await reloadLive360() } } }
    }

    private func appeared() {
        loadLive360()
        restoreHouseDraft()
        restorePicture()
        // Ночью дом не разглядеть — открываем на 13:00 того же дня.
        if TwinSun.position(date: Date(), latitude: latitude, longitude: longitude).elevation < 5 { hour = 13 }
        updateSun()
        // Где север, важно только у солнца: на остальных разделах красный треугольник у дома ничего не объяснял.
        scene.showNorth(section == .sun)
        if let page { ObjectLinks.shared.autoLink(.houseScan, id: page.scan.id, title: "Дом снаружи".tr, subtitle: linkNote, store: store) }
    }

    private var linkNote: String { String(format: "Пятно застройки %@".tr, Units.area(twin.footprintArea)) }

    /// Макету — около трети экрана: и дом видно, и карточки под ним.
    private func heroHeight(_ full: CGFloat) -> CGFloat {
        let share: CGFloat = typeSize.isBig ? 0.26 : (section == .sizes ? 0.38 : 0.34)
        return min(420, max(170, full * share))
    }

    private var title: String { "Дом снаружи".tr + " · " + Units.area(result?.footprintArea ?? twin.footprintArea, digits: 0) }

    /// Объект и когда снято; нет связи — от какого числа данные.
    private var subtitle: String {
        guard let page else { return store.projectDisplayName }
        if !network.online || HouseScanCenter.shared.problem != nil { return String(format: "данные от %@".tr, page.savedAt.formatted(.dateTime.day().month(.wide))) }
        guard let date = page.scan.date else { return store.projectDisplayName }
        return store.projectDisplayName + " · " + date.formatted(.dateTime.day().month(.wide))
    }

    private var topBar: some View {
        MaketTopBar(title: title, subtitle: subtitle, back: { dismiss() }) {
            Button { sending = true } label: { Label("Отправить", systemImage: "paperplane") }
            if result != nil { Button { studio = true } label: { Label("Открыть в 3D", systemImage: "cube.transparent") } }
            if result != nil { Button { onSite = true } label: { Label("Дом на участке, в полный рост", systemImage: "camera.viewfinder") } }
            Button { make("Готовим 3D‑модель…") { arURL = await scene.usdz(scale: 0.02); return arURL != nil } } label: { Label("Поставить на стол", systemImage: "arkit") }
            Button { asScanned = true } label: { Label("Как снято, в 3D", systemImage: "cube") }
                .disabled(page?.scan.hasModel != true)
            Button { imperial.toggle(); Units.imperial = imperial } label: {
                Label(imperial ? "Показать в метрах" : "Показать в футах", systemImage: "arrow.left.arrow.right")
            }
            Button { helping = true } label: { Label("Как пользоваться", systemImage: "questionmark.circle") }
            if page != nil {
                Button { picking = true } label: { Label("В другой объект", systemImage: "folder") }
                Button { open(.houseOutside) } label: { Label("Снять заново", systemImage: "arrow.clockwise") }
                Button(role: .destructive) { confirmDelete = true } label: { Label("Удалить", systemImage: "trash") }
            }
        }
    }

    private var content: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HouseSectionGrid(selection: $section).id("top")
                    sectionContent.id(imperial)
                }
                .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 90)
                .readableWidth()
            }
            .scrollIndicators(.hidden)
            .modifier(HousePinned(bar: hasBar ? AnyView(bar) : nil))
            .onChange(of: section) { _, _ in withAnimation(.snappy) { proxy.scrollTo("top", anchor: .top) } }
        }
    }

    @ViewBuilder private var sectionContent: some View {
        switch section {
        case .sizes:
            shopRows
            HouseSizesSection(twin: twin, result: result, page: page, onSend: { sending = true })
        case .finish:
            HouseFinishSection(scene: scene, onEdited: onEdited)
            renderCard
            if result != nil { studioRow }
        case .sun: HouseSunSection(scene: scene, day: $day, hour: $hour, latitude: latitude, longitude: longitude, update: updateSun)
        case .around: HouseAroundSection(scene: scene, result: result)
        case .energy: HouseEnergySection(scene: scene, key: result?.key ?? twin.shapeKey, latitude: latitude, longitude: longitude)
        case .materials: HouseMaterialsSection(scene: scene, prices: prices, lines: takeoffLines, part: $part, withFence: $withFence, parcelPerimeter: parcelPerimeter) { section = .finish }
        case .drawings: HouseDrawingsSection(twin: twin)
        case .count: HouseCountSection(result: result, page: page, look: scene.look) { section = .finish }
        }
    }

    // MARK: Главная кнопка раздела

    private var hasBar: Bool {
        switch section {
        case .sun, .energy: return false
        default: return true
        }
    }

    @ViewBuilder private var bar: some View {
        switch section {
        case .sizes: PrimaryButton(title: "Выбрать отделку", icon: "paintbrush.pointed") { section = .finish }
        case .finish: renderButton
        case .around: HouseAddObjectMenu(scene: scene)
        case .materials:
            let fit = prices.fit(takeoffLines)
            PrimaryButton(title: bought.contains(part) ? "Открыть закупку" : "В закупку", icon: bought.contains(part) ? "cart" : "cart.badge.plus") {
                if bought.contains(part) { open(.shopping) } else { addToShopping() }
            }
            if let fit, fit.missing.isEmpty {
                ShareLink(item: HouseTexts.materials(takeoffLines, prices: fit.estimate, object: store.projectDisplayName)) {
                    SecondaryActionLabel(title: "Отправить список", icon: "paperplane")
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            } else if store.projectCityOrNil == nil {
                MaketLink("Точные цены: выберите город") { open(.city) }
            } else {
                exactPrices(rest: fit != nil)
            }
        case .drawings:
            PrimaryButton(title: "Чертежи в PDF", icon: "doc.richtext") {
                make("Готовим чертежи…") {
                    guard let url = await drawings() else { return false }
                    shareFile = SharedFile(url: url)
                    return true
                }
            }
        case .count: PrimaryButton(title: page.flatMap { store.houseEstimate($0.scan.id) } == nil ? "Посчитать дом" : "Посчитать заново", icon: "rublesign.circle") { estimating = true }
        case .sun, .energy: EmptyView()
        }
    }

    /// Файл собирается в фоне, на экране — что готовим; второе касание второй раз не собирает.
    private func make(_ title: String, _ work: @escaping @MainActor () async -> Bool) {
        guard making == nil else { return }
        withAnimation(.snappy) { making = title }
        Task {
            let done = await work()
            withAnimation(.snappy) { making = nil }
            if done { Haptics.success() } else { problem = "Файл не собрался. Проверьте свободное место и попробуйте ещё раз.".tr }
        }
    }

    private func drawings() async -> URL? {
        await HouseDrawings.pdf(twin, title: store.inObject ? store.projectDisplayName : "Дом", address: store.passport.address)
    }

    private func delete() async {
        guard let page else { return }
        // Удалён — страницу закроет HousePage.
        problem = await HouseScanCenter.shared.delete(page.scan)
    }

    private var helperDetails: String {
        "Макет дома: " + section.title + ". Пятно застройки \(Int(twin.footprintArea)) м², кровля \(Int(twin.roofArea)) м²."
    }

    // MARK: Материалы

    /// Длина границы участка: забор считаем, только когда граница есть — с карты, по сторонам или из выписки.
    private var parcelPerimeter: Double? { ParcelStore.load(store.activeProjectID)?.layout?.perimeter }

    private var takeoffLines: [TakeoffLine] {
        let all = HouseTakeoff.lines(twin, covering: scene.look.covering, facade: scene.look.facade, parcelPerimeter: withFence && part == .all ? parcelPerimeter : nil)
        // Список с выбором — только в «Материалах»: «Отправить дом» отдаёт всё.
        return section == .materials ? all.filter(part.includes) : all
    }

    /// Точные цены из магазинов — вторая кнопка: ориентир уже на экране, платить за него не нужно.
    private func exactPrices(rest: Bool) -> some View {
        let work = AIWork.materialPrices, count = prices.batch(takeoffLines, city: store.projectCity).count
        let gate = BillingCenter.shared.gate(work, items: count, frames: nil, online: network.online)
        return Button {
            guard !ExampleHouse.shared.stops(work) else { return }
            Haptics.tap()
            switch gate.action {
            case .run: findPrices(AILaunch(work, price: gate.price, place: AIPlace(title: "Дом снаружи", objectID: store.activeProjectID)))
            case .topUp: open(.credits)
            case .retry: Task { await BillingCenter.shared.refresh() }
            case .wait: break
            }
        } label: { SecondaryActionLabel(title: prices.busy ? "Ищем цены…" : gate.button(rest ? "Найти остальные цены" : "Точные цены"), icon: "magnifyingglass") }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .disabled(prices.busy || !gate.enabled)
    }

    /// Крыша и фасад уже посчитаны: с первого экрана — сразу к списку.
    private var shopRows: some View {
        MaketActionGroup {
            shopRow(.roof, "Крыша", twin.roofArea, clip: "house", separator: true)
            shopRow(.walls, "Фасад", twin.wallNet, clip: "facade", separator: false)
        }
    }

    private func shopRow(_ part: TakeoffPart, _ title: String, _ area: Double, clip: String, separator: Bool) -> some View {
        let lines = HouseTakeoff.lines(twin, covering: scene.look.covering, facade: scene.look.facade).filter(part.includes)
        let sum = TakeoffPrice.total(lines, materials: HouseMoney.place(store).materials).sum
        return MaketActionRow(symbol: "shippingbox", title: title.tr + " " + Units.area(area, digits: 0), detail: "что купить и сколько",
                              value: HouseMoney.known ? "≈ " + CalculationEngine.money(sum) : nil, separator: separator, clip: clip) {
            self.part = part
            section = .materials
        }
    }

    private func addToShopping() {
        guard HouseMoney.toShopping(takeoffLines, prices: prices.found, store: store) else {
            problem = "Закупка не сохранилась. Попробуйте ещё раз.".tr
            return
        }
        withAnimation(.snappy) { bought.formUnion(part == .all ? TakeoffPart.allCases : [part]) }
        store.track("house_to_shopping")
        Haptics.success()
    }

    // MARK: Что за окном

    /// Окна дома и комнаты объекта: сошлись контуры — у каждого окна своя комната; ответы человека важнее.
    private func linkRooms() async {
        guard let result else { return }
        let plans = store.floorPlans, twin = twin
        var found: [Int: UUID] = [:]
        // Дом собран из этих комнат или снят вокруг них: сверяем с каждой квартирой‑домом объекта.
        let homes = Apartment.group(plans).filter { $0.rooms.count > 1 }.map(\.rooms)
        if !homes.isEmpty {
            let box = HouseBuildBox(value: (result, twin, homes))
            found = await Task.detached(priority: .utility) {
                box.value.2.map { HouseRooms.links(result: box.value.0, twin: box.value.1, plans: $0) }.max { $0.count < $1.count } ?? [:]
            }.value
        }
        let known = Set(plans.map(\.id))
        for (window, room) in HouseWindowBook.load(twin.shapeKey) where known.contains(room) { found[window] = room }
        guard !Task.isCancelled else { return }
        windows = found
    }

    /// Палец на окне снаружи — и мы в этой комнате.
    private func tap(_ point: CGPoint, _ size: CGSize) {
        guard scene.movingObject == nil, scene.live360Current == nil, entering == nil, !store.floorPlans.isEmpty, size.width > 1, size.height > 1,
              let camera = scene.cameraNode.camera else { return }
        let m = scene.cameraNode.presentation.simdWorldTransform
        func axis(_ v: SIMD4<Float>) -> P3 { P3(x: Double(v.x), y: Double(v.y), z: Double(v.z)) }
        let aspect = Double(size.width / size.height)
        let fov = camera.projectionDirection == .horizontal ? 2 * atan(tan(Double(camera.fieldOfView) * .pi / 360) / aspect) * 180 / .pi : Double(camera.fieldOfView)
        let ray = HouseRooms.ray(right: axis(m.columns.0), up: axis(m.columns.1), back: axis(m.columns.2), fov: fov, aspect: aspect,
                                 x: Double(point.x / size.width), y: Double(point.y / size.height))
        guard let window = HouseRooms.opening(from: axis(m.columns.3), along: ray, in: twin) else { return }
        Haptics.selection()
        if let room = windows[window.id] { enter(room, window.id) } else { asked = AskedWindow(id: window.id) }
    }

    /// Имя видно чуть больше секунды: не та комната — касание остановит и спросит снова.
    private func enter(_ room: UUID, _ window: Int) {
        guard let plan = store.floorPlans.first(where: { $0.id == room }) else { return }
        let way = Entering(window: window, room: room, name: plan.name.tr)
        withAnimation(.snappy) { entering = way }
        Task {
            try? await Task.sleep(for: .milliseconds(1_300))
            guard entering == way else { return }
            withAnimation { entering = nil }
            open(.walkRoom(room))
        }
    }

    private func remember(_ window: Int, _ room: UUID) {
        windows[window] = room
        HouseWindowBook.set(window, room: room, key: twin.shapeKey)
        enter(room, window)
    }

    /// Найденные цены — на этот дом и город; сменили отделку — ищем только новые материалы.
    private var pricesKey: String { ["twinPrices", twin.shapeKey, store.projectCity].joined(separator: ".") }

    /// Из чего список: покрытие, фасад, забор, проёмы, город.
    private var listKey: String {
        let look = scene.look
        return ["twinPrices", twin.shapeKey + "_\(twin.openings.count)", look.covering.rawValue, look.facade.rawValue,
                withFence ? "fence" : "house", store.projectCity].joined(separator: ".")
    }

    private func findPrices(_ launch: AILaunch) {
        let lines = takeoffLines, key = pricesKey, city = store.projectCity
        Task { await launch.run { await prices.find(lines, key: key, city: city) } }
    }

    /// Настоящий день и час — в разделе «Солнце»; в остальных дом стоит при ясном летнем свете.
    private func updateSun() {
        scene.setSun(section == .sun ? day.addingTimeInterval(hour * 3600) : TwinSun.clear(longitude: longitude), latitude: latitude, longitude: longitude)
    }

    // MARK: Макет

    private var hero: some View {
        TwinSceneView(controller: scene)
            .overlay {
                GeometryReader { box in
                    Color.clear.contentShape(Rectangle()).allowsHitTesting(false)
                        .onAppear { heroSize = box.size }.onChange(of: box.size) { _, now in heroSize = now }
                }
            }
            .simultaneousGesture(SpatialTapGesture().onEnded { tap($0.location, heroSize) })
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Макет дома"))
            .accessibilityHint(Text("Крутите и приближайте пальцами"))
            .overlay(alignment: .top) { movingHint }
            .overlay(alignment: .bottomLeading) { gestureHint }
            .overlay(alignment: .topTrailing) { if section == .sizes, result != nil, scene.live360Current == nil { siteButton } }
            .overlay { if let entering { enteringTag(entering) } }
            .overlay(alignment: .bottom) { if section == .finish, scene.live360Ready { live360Chips.padding(.horizontal, 12).padding(.bottom, 12) } }
            .clipped()
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
            .animation(.spring(response: 0.4, dampingFraction: 0.85), value: scene.movingObject != nil)
            .animation(.snappy, value: section)
    }

    @ViewBuilder private var movingHint: some View {
        if scene.movingObject != nil {
            HStack(spacing: 10) {
                Label("Ведите пальцем по земле — предмет переедет", systemImage: "hand.point.up.left.fill").font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.onScene).frame(maxWidth: .infinity, alignment: .leading)
                Button { scene.movingObject = nil } label: { MaketButtonFace(title: "Готово", wide: false) }
                    .buttonStyle(PressScaleStyle(scale: 0.96))
            }
            .padding(8).padding(.leading, 6)
            .glassSurface(in: RoundedRectangle(cornerRadius: 16, style: .continuous), tone: .dark)
            .padding(10)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    /// Как смотреть макет — только в начале страницы; в точке 360° подсказка своя.
    @ViewBuilder private var gestureHint: some View {
        if scene.live360Current != nil || (section == .sizes && scene.movingObject == nil) {
            Label(scene.live360Current != nil ? "Ведите пальцем — осмотритесь вокруг" : store.floorPlans.isEmpty ? "Крутите и приближайте пальцами" : "Нажмите на окно — войдёте в комнату", systemImage: scene.live360Current == nil && !store.floorPlans.isEmpty ? "hand.tap" : "hand.draw")
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                .padding(.horizontal, 12).padding(.vertical, 7).glassSurface(in: MaketPlate())
                .padding(12).padding(.bottom, scene.live360Current != nil ? 52 : 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// Дом на своём участке через камеру — в настоящую величину.
    private var siteButton: some View {
        Button { Haptics.tap(); onSite = true } label: {
            Label("В полный рост", systemImage: "camera.viewfinder").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                .padding(.horizontal, 14).frame(minHeight: 44).glassSurface(in: MaketPlate())
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .padding(12)
        .accessibilityHint(Text("Дом на вашем участке через камеру"))
    }

    private func enteringTag(_ way: Entering) -> some View {
        VStack(spacing: 8) {
            Label(way.name, systemImage: "arrow.right.to.line").font(.title3.weight(.semibold)).foregroundStyle(Theme.onAccent)
                .padding(.horizontal, 20).frame(minHeight: 52).background(Theme.fill, in: MaketPlate())
            if store.floorPlans.count > 1 {
                Button { Haptics.tap(); entering = nil; asked = AskedWindow(id: way.window) } label: {
                    Text("Не та комната").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 16).frame(minHeight: 44).glassSurface(in: MaketPlate())
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
            }
        }
        .transition(.scale(scale: 0.8).combined(with: .opacity))
    }

    /// Готовые точки 360° («Ракурс 1…5»): касание показывает точку, «Выйти из 360°» — обратно к макету.
    private var live360Chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if scene.live360Current != nil {
                    Button { Haptics.tap(); withAnimation(.snappy) { scene.exitLive360() } } label: { chip("Выйти из 360°".tr, "cube", on: true) }
                        .buttonStyle(PressScaleStyle(scale: 0.96))
                }
                ForEach(scene.live360Points().filter { scene.live360Cubes[$0.id] != nil }, id: \.id) { point in
                    let on = scene.live360Current == point.id
                    Button { Haptics.tap(); Task { await scene.showLive360(point.id) } } label: { chip(point.title, "camera.viewfinder", on: on) }
                        .buttonStyle(PressScaleStyle(scale: 0.96))
                        .disabled(scene.live360Hopping)
                        .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(2)
        }
        .disabled(live360Progress != nil)
    }

    private func chip(_ title: String, _ symbol: String, on: Bool) -> some View {
        Label(title, systemImage: symbol).font(.subheadline.weight(.semibold)).padding(.horizontal, 14).frame(minHeight: 44).maketChoice(on)
    }

    /// Рисуем: сколько готово, сколько ждать, можно ли уйти.
    private func waiting(_ title: String, done: Int, total: Int, wait: AIWait) -> some View {
        // Кадры идут пачками: пока первого нет, линейка живёт по времени, а не стоит на нуле.
        AIWaitCard(wait, stage: title, progress: done > 0 ? Double(done) / Double(max(1, total)) : nil, onHide: { dismiss() }).overScene()
    }

    // MARK: Рендер: один выбор с ценой

    private var renderCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Рендер", inCard: true)
            Text("Картинка вашего дома с этой отделкой, похожая на фото.").font(.subheadline).foregroundStyle(Theme.muted)
            MaketChoiceList(renderChoices, selection: $renderKind)
            if let note = houseNote ?? picture?.note {
                Label(note.tr, systemImage: "exclamationmark.triangle.fill").font(.subheadline.weight(.medium)).foregroundStyle(Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if renderKind == .view, let picture, picture.image != nil { HousePictureCard(picture: picture) }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private var renderChoices: [MaketChoice<HouseRender>] {
        HouseRender.allCases.map { kind in
            MaketChoice(id: kind, symbol: kind.symbol, title: kind.title, detail: renderDetail(kind), badge: renderReady(kind) ? "Готово" : nil, badgeKind: .success)
        }
    }

    private func renderReady(_ kind: HouseRender) -> Bool {
        switch kind {
        case .view: return false
        case .angles: return currentDraft == nil && PhotoTourStore.exists(houseKey)
        case .around: return scene.live360Ready && !scene.live360Legacy && !live360Partial
        }
    }

    private func renderDetail(_ kind: HouseRender) -> String {
        switch kind {
        case .view: return "Один рендер — как дом повёрнут на макете сейчас."
        case .angles:
            guard let draft = currentDraft else { return "Дом с трёх сторон на закате." }
            return String(format: "Готово кадров: %lld из %lld. Дорисуем только неточные.".tr, draft.images.count - draft.redraw.count, draft.images.count)
        case .around:
            if scene.live360Legacy { return "Старый рендер 360° — обновите до точного" }
            guard live360Partial else { return "Пять точек вокруг дома: встаньте в любую и осмотритесь." }
            let total = scene.live360Points().count
            return String(format: "Готово ракурсов: %lld из %lld. Готовые заново не оплачиваются.".tr, total - live360TodoCount, total)
        }
    }

    /// Сколько картинок нарисует запуск: цена на кнопке — за них.
    private var renderFrames: Int {
        switch renderKind {
        case .view: return 1
        case .angles: return housePhotosCount
        case .around: return AIWork.photo360Frames * (live360Partial ? live360TodoCount : scene.live360Points().count)
        }
    }

    /// Фасады по этажам, забор и участок — в 3D‑студии, на том же доме.
    private var studioRow: some View {
        MaketActionGroup {
            MaketActionRow(symbol: "cube.transparent", title: "Открыть в 3D", detail: "фасад по этажам, забор и участок", clip: "studio") { studio = true }
        }
    }

    @ViewBuilder private var renderButton: some View {
        let running = renderKind == .view ? pictureTaskID : (renderKind == .angles ? housePhotosTaskID : house360TaskID)
        if taskRunning(running) {
            // Уже рисуется (экран прятали и открыли снова): вместо кнопки — ход, вторая оплата не нужна.
            TaskProgressBar(id: running)
        } else if renderReady(renderKind) {
            PrimaryButton(title: "Смотреть", icon: "eye") { showReady() }
        } else {
            HouseAIButton(work: renderKind == .around ? .house360 : .render, frames: renderFrames, verb: renderVerb) { startRender($0) }
                // Кадры и 360° снимают одну сцену и ставят ей солнце: одновременно — свет одного съехал бы в другом.
                .disabled(houseProgress != nil || live360Progress != nil)
            if let draft = currentDraft, renderKind == .angles, draft.images.contains(where: { $0 != nil }) {
                MaketLink("Смотреть, что готово") { housePhotos = HousePhotoCover(frames: draft.images.compactMap { $0.map { PhotoTourFrame(image: $0) } }) }
            }
        }
    }

    private var renderVerb: String {
        switch renderKind {
        case .view: return picture?.image == nil ? "Сделать рендер" : "Сделать ещё раз"
        case .angles: return currentDraft == nil ? "Сделать рендер" : "Дорисовать"
        case .around: return live360Partial ? "Дорисовать" : "Сделать рендер"
        }
    }

    private func showReady() {
        if renderKind == .angles, let cached = PhotoTourStore.load(houseKey) {
            housePhotos = HousePhotoCover(frames: cached)
        } else if renderKind == .around, let first = scene.live360Points().first(where: { scene.live360Cubes[$0.id] != nil }) {
            Task { await scene.showLive360(first.id) }
        }
    }

    /// `launch` — цена с кнопки и дом: дороже неё сервер не спишет, а спросит.
    private func startRender(_ launch: AILaunch) {
        let kind = renderKind
        Task {
            await launch.run {
                switch kind {
                case .view: await makePicture()
                case .angles: await makeHousePhotos()
                case .around: await makeLive360()
                }
            }
            // Остаток — и новая цена, если сервер ответил, что она выросла.
            await BillingCenter.shared.refresh()
        }
    }

    /// Готовый рендер лежит на странице дома: «Открыть» ведёт сюда и после перезапуска приложения.
    private func leadHere(_ task: String) {
        guard let id = page?.scan.id else { return }
        TaskCenter.shared.lead(task, to: ResultAddress(.houseScans, id: id))
    }

    private var pictureTaskID: String { "housepicture-" + houseKey }

    /// Один рендер с того же ракурса, что на макете: точный эскиз из 3D → рецепт на сервере → сверка линий на iPhone.
    private func makePicture() async {
        guard let device = MTLCreateSystemDefaultDevice(), !taskRunning(pictureTaskID) else { return }
        let key = houseKey, liveID = pictureTaskID
        houseNote = nil
        scene.exitLive360()
        scene.shootsPhoto = true
        let shooter = SCNNode()
        shooter.camera = (scene.cameraNode.camera?.copy() as? SCNCamera) ?? SCNCamera()
        shooter.simdWorldTransform = scene.cameraNode.simdWorldTransform
        LiveProgress.shared.start(liveID, kind: "render", title: "Рендер дома".tr, symbol: "photo.fill", stage: "Снимаем макет".tr, expected: 90, open: reopen)
        leadHere(liveID)
        let passes = await LockedShots.captureAsync(rig: SketchRig(scene: scene.scene, device: device), scene: scene.scene, from: shooter,
                                                    size: CGSize(width: 2048, height: 1536), interior: false, hidden: [scene.compass],
                                                    taken: { scene.shootsPhoto = false })
        scene.shootsPhoto = false
        guard let sketch = passes else {
            houseNote = "Не удалось снять 3D для рендера."
            LiveProgress.shared.finish(liveID, stage: "Не удалось снять 3D для рендера.".tr, failed: true)
            return
        }
        var recipe = RenderRecipe(feature: .housePhotos, view: .exterior, fov: sketch.fov, aspect: "4:3")
        recipe.outside = .sketch
        let job = houseJob(key: scene.live360Legacy ? nil : live360Key)
        let run = job.begin(frames: 1)
        do {
            // Свой ключ на каждое нажатие: повтор после обрыва присоединяется к рисующемуся кадру и не оплачивается второй раз.
            let done = try await LockedShots.render(sketch, recipe: recipe, facts: scene.houseFacts, requestKey: "house:\(key):view-\(UUID().uuidString.prefix(8))",
                                                    library: .renders, useAnchor: true, job: job, store: store, run: run)
            let before = done.fallback ? nil : sketch.beauty
            await Self.keepPicture(done.image, before: before, exact: done.fallback, key: key)
            // Пока рисовали, отделку могли сменить: картинка ложится к своей, на экране — та, что выбрана.
            if key == houseKey { picture = HousePicture(image: done.image, before: before, note: done.fallback ? done.fallbackMessage(" ") : nil) }
            LiveProgress.shared.finish(liveID, stage: "Рендер дома готов".tr, action: "Открыть".tr)
        } catch {
            houseNote = error.localizedDescription
            HelperCenter.shared.offerTopUp(error)
            LiveProgress.shared.finish(liveID, stage: error.localizedDescription, failed: true)
        }
    }

    /// Последний рендер дома с этой отделкой — на диске: экран закрыли, а «Открыть» из уведомления всё равно покажет картинку.
    private static func keepPicture(_ image: UIImage, before: UIImage?, exact: Bool, key: String) async {
        await Task.detached(priority: .userInitiated) {
            let place = "view-" + key
            HouseDraftStore.remove(place)
            if let before { HouseDraftStore.save(place, frame: 1, image: before, has: [false, true], exact: [exact, false]) }
            HouseDraftStore.save(place, frame: 0, image: image, has: [true, before != nil], exact: [exact, false])
        }.value
    }

    private func restorePicture() {
        let key = houseKey
        Task {
            let saved = await Task.detached(priority: .userInitiated) { HouseDraftStore.load("view-" + key) }.value
            guard key == houseKey else { return }
            guard let saved, let image = saved.images.first ?? nil else { picture = nil; return }
            let exact = saved.exact.first ?? false
            picture = HousePicture(image: image, before: exact || saved.images.count < 2 ? nil : saved.images[1],
                                   note: exact ? GeometryLockedRender.fallbackNote : nil)
        }
    }

    /// Вернуться к этому дому с плашки задач (экран свернули, рендер дорисовался): готовое подхватывается из сохранённого.
    private var reopen: @MainActor () -> Void {
        if let id = page?.scan.id { return { AppNavigator.shared.go(.house(id)) } }
        let twin = twin, look = scene.look
        return { TaskCenter.shared.presented = .house(twin: twin, look: look) }
    }

    private var houseKey: String {
        let l = scene.look
        return HouseDraftStore.start(twin) + "\(l.facade.rawValue)-\(l.wallColor)-\(l.covering.rawValue)-\(l.roofColor)-\(l.frameColor)" + cuts
    }

    /// Задачи на плашке: кадры дома и рендер 360° с этой отделкой (те же id, что у `LiveProgress.start` ниже).
    private var housePhotosTaskID: String { "housephotos-" + houseKey }
    private var house360TaskID: String { "house360-" + live360Key }

    private func taskRunning(_ id: String) -> Bool { taskCenter.running.contains { $0.id == id } }

    /// Рендер 360° этого дома идёт не здесь, а с прошлого открытия экрана.
    private var live360RunningElsewhere: Bool { live360Progress == nil && taskRunning(house360TaskID) }

    /// Неточные кадры дома с этой отделкой (последний запуск), если они есть.
    private var currentDraft: HouseDraft? {
        guard let houseDraft, houseDraft.key == houseKey, !houseDraft.redraw.isEmpty else { return nil }
        return houseDraft
    }

    /// Сколько кадров нарисует следующий запуск: все ракурсы или только неточные.
    private var housePhotosCount: Int { currentDraft?.redraw.count ?? DemoContent.houseAngles.count }

    // MARK: Живой рендер 360° дома

    /// Отделка дома и где стоят предметы участка: передвинули дерево — рендер рисуется заново.
    private var live360Key: String {
        let objects = scene.objectStates.sorted { $0.key < $1.key }
            .map { "\($0.key):\($0.value.hidden):\(Int($0.value.dx * 100)):\(Int($0.value.dz * 100)):\($0.value.kind ?? "")" }.joined(separator: ";")
        let added = scene.userObjects.map { "\($0.id):\($0.kind):\($0.asset ?? ""):\(Int($0.center.x * 100)):\(Int($0.center.z * 100)):\(Int($0.length * 100)):\(Int($0.width * 100)):\(Int($0.height * 100))" }
            .joined(separator: ";")
        return houseKey + "-360-" + Live360Store.digest(Data((objects + "|" + added).utf8))
    }

    /// Точки 360°, которые надо (до)рисовать с этой отделкой: куба нет на диске или в нём грань точного 3D
    /// (ИИ исказил геометрию — такой ракурс не считается готовым платным результатом и перерисовывается).
    private func live360Redraw(key: String) -> [String] {
        scene.live360Points().map(\.id).filter { id in
            guard Live360Store.hasV2(id, key: key), let meta = Live360Store.metaV2(id, key: key) else { return true }
            return meta.fallback.contains(true)
        }
    }

    private func refreshLive360Todo() {
        let key = live360Key
        live360Todo = (key, live360Redraw(key: key))
    }

    /// Сколько точек осталось (до)рисовать; ещё не проверяли с этой отделкой — все.
    private var live360TodoCount: Int {
        if let live360Todo, live360Todo.key == live360Key { return live360Todo.ids.count }
        return scene.live360Points().count
    }

    /// Новый рендер 360° уже есть, но не весь: часть точек не нарисована или с гранями точного 3D.
    private var live360Partial: Bool {
        scene.live360Ready && !scene.live360Legacy && live360TodoCount > 0
    }

    /// Уже оплаченный рендер 360° этого дома с этой отделкой — сразу у модели (точки «Ракурс 1…5»).
    /// Старый рендер (панорамы 21:9) — фоном в своих точках, без натягивания на модель, с предложением обновить.
    private func loadLive360() {
        guard !scene.live360Ready else { return }
        let key = live360Key
        let points = scene.live360Points()
        Task {
            // Кубы читаются с диска вне главного потока — экран не замирает на открытии.
            var cubes: [String: Live360Cube] = [:]
            for point in points {
                if let cube = await Live360V2.loadAsync(point.id, key: key) { cubes[point.id] = cube }
            }
            guard key == live360Key, !scene.live360Ready else { return }
            if !cubes.isEmpty {
                scene.setLive360(cubes, legacy: false)
                refreshLive360Todo()
                return
            }
            let legacy = scene.live360Spots().compactMap { spot in
                Live360Store.load(key: key, spot: spot.id).map { (id: "h\(spot.id)", eye: spot.eye, pano: $0.pano) }
            }
            guard !legacy.isEmpty else { return }
            let built = await Task.detached(priority: .userInitiated) {
                legacy.compactMap { TwinLegacy360.cube($0.pano, id: $0.id, eye: $0.eye) }
            }.value
            guard key == live360Key, !scene.live360Ready, !built.isEmpty else { return }
            scene.setLive360(Dictionary(built.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }), legacy: true)
        }
    }

    /// Готовые точки рендера 360° с диска (их дорисовал запуск с прошлого открытия экрана) и что осталось дорисовать.
    private func reloadLive360() async {
        guard live360Progress == nil else { return }
        let key = live360Key
        var cubes: [String: Live360Cube] = [:]
        for point in scene.live360Points() {
            if let cube = await Live360V2.loadAsync(point.id, key: key) { cubes[point.id] = cube }
        }
        guard key == live360Key, live360Progress == nil else { return }
        if !cubes.isEmpty { scene.setLive360(cubes, legacy: false) }
        refreshLive360Todo()
    }

    /// Один движок, зерно и опорный кадр на дом: рендер 360°, кадры дома — в одних материалах и свете.
    /// После перезапуска опора берётся из готового: строго проверенная грань рендера 360° (`key`), смотрящая на дом
    /// (по описанию точки на диске — без чтения всех кубов в память), или сохранённый кадр дома.
    private func houseJob(key: String?) -> RenderJobState {
        let job = RenderJobState.shared("house-" + houseKey)
        var anchor: UIImage?
        // Движок дома — тот, что нарисовал опорную грань (иначе любой сохранённой точки); движок, которого на сервере
        // больше нет, не закрепляется — тогда движки сервера по порядку.
        let offered = Set(store.aiCapabilities.imageEngines.map(\.id))
        let usable = { (engine: String?) -> String? in engine.flatMap { offered.contains($0) ? $0 : nil } }
        var engine: String?
        if let key {
            for point in scene.live360Points() {
                guard let meta = Live360Store.metaV2(point.id, key: key) else { continue }
                if engine == nil { engine = usable(meta.engine) }
                guard meta.verified.count == 6, meta.fallback.count == 6 else { continue }
                // Грань, которая смотрит на дом (дом — в начале координат): из четырёх боковых ближайшая к направлению на центр.
                let toHouse = simd_normalize(SIMD3<Double>(-Double(point.eye.x), 0, -Double(point.eye.z)) + SIMD3<Double>(0, 0, 1e-9))
                let side = [0, 1, 4, 5].max { simd_dot(CubeStitch.basis($0).forward, toHouse) < simd_dot(CubeStitch.basis($1).forward, toHouse) } ?? 5
                guard meta.verified[side], !meta.fallback[side], let face = Live360Store.faceV2(point.id, face: side, key: key) else { continue }
                anchor = face
                if let own = usable(meta.engine) { engine = own }
                break
            }
        }
        if anchor == nil { anchor = PhotoTourStore.load(houseKey)?.first?.image }
        let anchors: [RenderView: UIImage] = anchor.map { [RenderView.exterior: $0] } ?? [:]
        job.restore(engine: engine, anchors: anchors)
        return job
    }

    /// Рендер 360° дома: из каждой точки шесть точных граней куба (100°, 1:1) → ИИ по рецепту → проверка геометрии
    /// на iPhone → склейка в куб без растяжений. Точки — по одной (шесть граней точки и так рисуются параллельно,
    /// а проходы эскиза 2K шести граней двух точек сразу — сотни мегабайт); готовая точка видна сразу, сбой одной не мешает
    /// другим. Рисуются только недостающие точки и точки с гранью точного 3D; готовый куб держится в памяти с диска (JPEG),
    /// а не полными гранями склейки.
    private func makeLive360() async {
        guard let device = MTLCreateSystemDefaultDevice(), live360Progress == nil else { return }
        let key = live360Key
        let liveID = "house360-\(key)"
        // Тот же рендер уже идёт (экран свернули и открыли снова): второй запуск рисовал бы и списывал те же точки дважды.
        guard !taskRunning(liveID) else {
            houseNote = "Рендер 360° дома уже идёт — ход на плашке задач."
            return
        }
        houseNote = nil
        let points = scene.live360Points()
        // Занято сразу, до первого ожидания (чтения готовых кубов): повторное нажатие в это время второй запуск не начнёт.
        live360Progress = (0, points.count)
        defer { live360Progress = nil; scene.shootsPhoto = false; updateSun() }
        var cubes: [String: Live360Cube] = [:]
        for point in points {
            if let cube = await Live360V2.loadAsync(point.id, key: key) { cubes[point.id] = cube }
        }
        let redraw = Set(live360Redraw(key: key))
        let missing = points.filter { redraw.contains($0.id) }
        // Пока снимаем грани, 3D должно быть на месте: выходим из точки 360° и прячем точки до конца.
        scene.exitLive360()
        if !cubes.isEmpty { scene.setLive360(cubes, legacy: false) }
        var done = points.count - missing.count
        live360Progress = (done, points.count)
        var failure: String?
        if !missing.isEmpty {
            scene.setGoldenSun()
            let job = houseJob(key: key)
            // Свой запуск: перерисовки — из запаса ровно этой задачи (кадры дома, начатые рядом, его не подменят).
            let run = job.begin(frames: 6 * missing.count)
            // Метка запуска в ключах запросов: «Дорисовать ракурсы» не получит из кэша сервера прежние (отвергнутые)
            // грани; повтор после обрыва внутри запуска — тот же ключ, без второй оплаты.
            let nonce = String(UUID().uuidString.prefix(6))
            let recipe: RenderRecipe = {
                var own = RenderRecipe(feature: .house360, view: .exterior, fov: Live360V2.faceFOV, aspect: "1:1")
                own.light = .golden
                own.outside = .sketch
                return own
            }()
            let rig = SketchRig(scene: scene.scene, device: device)
            let compass = scene.compass
            // Ход — на плашке задач и в Dynamic Island: экран можно свернуть, «Открыть» вернёт к дому.
            LiveProgress.shared.start(liveID, kind: "walk", title: "Дом в 360°".tr, symbol: "house.fill",
                                      stage: String(format: "Готово ракурсов: %lld из %lld".tr, done, points.count),
                                      steps: points.map(\.title), expected: RenderSpeed.seconds360(points: missing.count, fast: store.renderFast,
                                          lanes: RenderSpeed.pointsInFlight(availableMemory: Live360V2.availableMemory()), pace: store.renderPace),
                                      open: reopen)
            leadHere(liveID)
            let started = Date()
            var finished = 0
            // Ракурсы — по `RenderSpeed.pointsInFlight` одновременно (сейчас по одному; свободная память меряется перед каждым
            // ракурсом): снимок граней — по одному на главном потоке, ИИ следующего ракурса рисует, пока снимается
            // и рисуется предыдущий. Пока у дома нет «образца манеры», первый ракурс идёт один (`RenderSpeed.lanes`).
            let lanes = RenderSpeed.pointsInFlight(availableMemory: Live360V2.availableMemory())
            let anchored = job.anchor(.exterior) != nil
            var completed = 0
            let ready = Live360CubeBox()
            var queue = missing.indices[...]
            var halted = false
            await withTaskGroup(of: (Int, Error?).self) { group in
                var running = 0
                while true {
                    while !halted, let index = queue.first,
                          RenderSpeed.canStart(running: running, lanes: RenderSpeed.lanes(lanes, anchored: anchored, finished: completed),
                                               availableMemory: Live360V2.availableMemory(), perItem: RenderSpeed.pointMemory) {
                        queue.removeFirst()
                        let point = missing[index]
                        if RenderJobs.isStopped(key) { halted = true; break }
                        // Простой вид — только на сам снимок грани: рендер идёт минутами, а дом на экране остаётся живым.
                        let shot = await Live360V2.captureSketches(point, scene: scene.scene, rig: rig, hidden: [compass], size: Live360V2.captureSize) { shoot in
                            scene.shootsPhoto = true
                            shoot()
                            scene.shootsPhoto = false
                        }
                        guard let sketches = shot else {
                            if failure == nil { failure = "Не удалось снять 3D для рендера.".tr }
                            finished += 1
                            continue
                        }
                        group.addTask { @MainActor in
                            do {
                                ready.items[index] = try await Live360V2.render(point, sketches: sketches, key: key, job: job, app: store, recipe: recipe,
                                                                                composeOutside: false, run: run, nonce: nonce, report: { _ in })
                                return (index, nil)
                            } catch {
                                return (index, error)
                            }
                        }
                        running += 1
                    }
                    guard let next = await group.next() else { break }
                    running -= 1
                    completed += 1
                    let (index, error) = next
                    let point = missing[index]
                    if error == nil, let cube = ready.items.removeValue(forKey: index) {
                        // Куб уже сохранён (очередь хранилища последовательная): в памяти — копия с диска, а не полные грани склейки.
                        // Чтение ждёт записи на очереди хранилища, но не на главном потоке.
                        let stored = await Live360V2.loadAsync(point.id, key: key) ?? cube
                        cubes[point.id] = stored
                        scene.addLive360(stored)
                        if !(Live360Store.metaV2(point.id, key: key)?.fallback.contains(true) ?? false) { done += 1 }
                    } else if let error {
                        if failure == nil { failure = error.localizedDescription }
                        // «Остановить» на плашке или уход с экрана — остальные точки не начинаем.
                        if error is CancellationError || (error as? RenderStop) == .cancelled { halted = true }
                        // Ни одной грани не нарисовано (сервер не отвечает, кредиты кончились): остальные точки ждали бы впустую.
                        if error is Live360Unanswered { halted = true }
                    }
                    finished += 1
                    live360Progress = (done, points.count)
                    let fresh = Double(finished) / Double(max(1, missing.count))
                    LiveProgress.shared.update(liveID, stage: String(format: "Готово ракурсов: %lld из %lld".tr, done, points.count),
                                               progress: Double(done) / Double(max(1, points.count)), step: done,
                                               remaining: LiveProgress.remaining(startedAt: started, progress: fresh,
                                                   fallback: RenderSpeed.seconds360(points: missing.count - finished, fast: store.renderFast,
                                                                                    lanes: lanes, pace: store.renderPace)))
                }
            }
            refreshLive360Todo()
            let left = live360TodoCount
            // Точный 3D вместо грани — только там, где ИИ исказил геометрию (по описанию точки), а не где грань прошла
            // проверку с допуском: те показываются как фото, но без пометки «строго проверено».
            let metas = points.compactMap { Live360Store.metaV2($0.id, key: key) }
            let exactPoints = metas.filter { $0.fallback.contains(true) }.count
            let softPoints = metas.filter { !$0.fallback.contains(true) && $0.verified.contains(false) }.count
            let saved = points.filter { Live360Store.hasV2($0.id, key: key) }.count
            if saved == points.count {
                if exactPoints > 0 {
                    houseNote = GeometryLockedRender.fallbackNote.tr + " " +
                        String(format: "Таких ракурсов: %lld — нажмите «Дорисовать», перерисуем только их.".tr, exactPoints)
                } else if softPoints > 0 {
                    houseNote = String(format: "На %lld ракурсах ИИ совпал с моделью в пределах допуска, без строгой проверки.".tr, softPoints)
                }
                LiveProgress.shared.finish(liveID, stage: exactPoints > 0 ? GeometryLockedRender.fallbackNote.tr : "Дом в 360° готов — осмотритесь из каждой точки".tr,
                                           action: "Открыть".tr)
            } else {
                houseNote = failure ?? String(format: "Готово %lld из %lld ракурсов — нажмите ещё раз, дорисуем недостающие.".tr, points.count - left, points.count)
                LiveProgress.shared.finish(liveID, stage: houseNote ?? "", failed: true, action: "Открыть".tr)
            }
        } else {
            refreshLive360Todo()
        }
        guard !cubes.isEmpty else { return }
        live360Progress = nil
        scene.shootsPhoto = false
        updateSun()
        if let first = points.first(where: { cubes[$0.id] != nil }) { await scene.showLive360(first.id) }
        if live360TodoCount == 0 {
            store.registerMeaningfulAction()
            Haptics.success()
        }
    }

    /// Черновик кадров дома с диска (`HouseDraftStore`): экран закрыли во время рендера или приложение перезапустили —
    /// готовые оплаченные кадры не теряются, «Три ракурса» дорисуют только недостающие.
    private func restoreHouseDraft(force: Bool = false) {
        let key = houseKey
        guard force || houseDraft?.key != key else { return }
        Task {
            let saved = await Task.detached(priority: .userInitiated) { HouseDraftStore.load(key) }.value
            guard key == houseKey else { return }
            if let saved { houseDraft = HouseDraft(key: key, images: saved.images, exact: saved.exact) } else if force { houseDraft = nil }
        }
    }

    /// Три ракурса в золотой час из макета → точные проходы (кадр, линии, глубина, классы) → общий геометрически
    /// точный конвейер: ИИ меняет только материалы и свет, iPhone сверяет линии, искажённый кадр перерисовывается,
    /// не вышло — точный 3D‑кадр с пометкой. Опора и движок — общие с рендером 360° этого дома. Повторный просмотр бесплатный.
    /// Готовым (бесплатный повторный просмотр) сохраняется только набор без точных 3D‑кадров; иначе кадры показываются,
    /// а «Перерисовать» рисует заново только неточные — со свежим ключом запроса (не прошлый ответ из кэша сервера).
    private func makeHousePhotos() async {
        guard let device = MTLCreateSystemDefaultDevice(), houseProgress == nil else { return }
        let angles = DemoContent.houseAngles
        let key = houseKey
        let liveID = "housephotos-\(key)"
        // Те же кадры уже рисуются (экран свернули и открыли снова) — второй запуск списал бы их дважды.
        guard !taskRunning(liveID) else {
            houseNote = "Кадры дома уже рисуются — ход на плашке задач."
            return
        }
        houseNote = nil
        var images: [UIImage?] = Array(repeating: nil, count: angles.count)
        var exactFrames = Array(repeating: false, count: angles.count)
        var todo = Array(angles.indices)
        if let draft = currentDraft, draft.images.count == angles.count {
            images = draft.images
            exactFrames = draft.exact.count == angles.count ? draft.exact : exactFrames
            todo = draft.redraw
        }
        houseProgress = (0, todo.count)
        scene.shootsPhoto = true
        defer { houseProgress = nil; scene.shootsPhoto = false; updateSun() }
        scene.exitLive360()
        let shooter = SCNNode()
        shooter.camera = (scene.cameraNode.camera?.copy() as? SCNCamera) ?? SCNCamera()
        scene.scene.rootNode.addChildNode(shooter)
        defer { shooter.removeFromParentNode() }
        let rig = SketchRig(scene: scene.scene, device: device)
        // Ракурсы снимаются по очереди (одна сцена), рисуются — все сразу: по одному было втрое дольше.
        var sketches: [(index: Int, sketch: SketchPasses)] = []
        for index in todo {
            scene.setGoldenSun()
            scene.frameHouse(shooter, angle: angles[index])
            // Кадры SceneKit снимаются до первого ожидания (солнце и камера — этого ракурса), разбор — вне главного потока.
            if let passes = await LockedShots.captureAsync(rig: rig, scene: scene.scene, from: shooter, size: CGSize(width: 2048, height: 1536),
                                                           interior: false, hidden: [scene.compass]) {
                sketches.append((index, passes))
            }
        }
        scene.shootsPhoto = false
        guard let firstSketch = sketches.first?.sketch else { houseNote = "Не удалось снять 3D для рендера."; return }
        let facts = scene.houseFacts
        let job = houseJob(key: scene.live360Legacy ? nil : live360Key)
        // Свой запуск: рендер 360° дома, начатый рядом, не тратит и не подменяет запас перерисовок этих кадров.
        let photosRun = job.begin(frames: sketches.count)
        var recipe = RenderRecipe(feature: .housePhotos, view: .exterior, fov: firstSketch.fov, aspect: "4:3")
        recipe.light = .golden
        recipe.outside = .sketch
        // Метка запуска: «Перерисовать» — новые кадры, а не прошлые (искажённые) из трёхчасового кэша сервера.
        let run = String(UUID().uuidString.prefix(6))
        // Часть ракурсов не снялась в 3D — итог не «Кадры дома готовы»: человек видит, почему кадров меньше.
        var failure: String? = sketches.count < todo.count ? "Не удалось снять 3D для части кадров — нажмите ещё раз.".tr : nil
        LiveProgress.shared.start(liveID, kind: "walk", title: "Три ракурса дома".tr, symbol: "photo.fill",
                                  stage: String(format: "Готово кадров: %lld из %lld".tr, 0, sketches.count), expected: 60, open: reopen)
        leadHere(liveID)
        let started = Date()
        var finished = 0
        await withTaskGroup(of: (Int, UIImage?, Bool, String?).self) { group in
            for (index, sketch) in sketches {
                let asked: RenderRecipe = { var own = recipe; own.fov = sketch.fov; return own }()
                group.addTask { @MainActor in
                    do {
                        let result = try await LockedShots.render(sketch, recipe: asked, facts: facts, requestKey: "house:\(key):\(index)-\(run)",
                                                                  library: .walks, useAnchor: true, job: job, store: store, run: photosRun)
                        return (index, result.image, result.fallback, nil)
                    } catch {
                        HelperCenter.shared.offerTopUp(error)
                        return (index, nil, false, error.localizedDescription)
                    }
                }
            }
            for await (index, image, fallback, error) in group {
                if let image {
                    images[index] = image
                    exactFrames[index] = fallback
                    // Каждый готовый кадр — сразу на диск: закрыли экран или приложение — оплаченное не пропадёт.
                    let flags = exactFrames, has = images.map { $0 != nil }
                    Task.detached(priority: .utility) { HouseDraftStore.save(key, frame: index, image: image, has: has, exact: flags) }
                } else if failure == nil {
                    failure = error
                }
                finished += 1
                houseProgress = (finished, sketches.count)
                let progress = Double(finished) / Double(max(1, sketches.count))
                LiveProgress.shared.update(liveID, stage: String(format: "Готово кадров: %lld из %lld".tr, finished, sketches.count),
                                           progress: progress, step: finished,
                                           remaining: LiveProgress.remaining(startedAt: started, progress: progress, fallback: 60))
            }
        }
        let frames = images.compactMap { $0.map { PhotoTourFrame(image: $0) } }
        let exact = exactFrames.indices.filter { exactFrames[$0] && images[$0] != nil }.count
        let complete = frames.count == angles.count && exact == 0
        if complete {
            // Все кадры — фото с проверенной геометрией: готовый результат, повторный просмотр бесплатный.
            await Task.detached(priority: .userInitiated) {
                PhotoTourStore.save(frames, key: key)
                HouseDraftStore.remove(key)
            }.value
            houseDraft = nil
        } else {
            houseDraft = frames.isEmpty ? nil : HouseDraft(key: key, images: images, exact: exactFrames)
        }
        if let failure {
            houseNote = failure
        } else if exact > 0 {
            houseNote = GeometryLockedRender.fallbackNote.tr + " " + "Нажмите «Дорисовать» — перерисуем только эти кадры.".tr
        }
        LiveProgress.shared.finish(liveID, stage: frames.isEmpty ? (failure ?? "Не получилось нарисовать кадры.".tr)
                                       : (exact > 0 ? GeometryLockedRender.fallbackNote.tr : "Кадры дома готовы".tr),
                                   failed: !complete, action: "Открыть".tr)
        if frames.isEmpty { return }
        if complete { Haptics.success() } else { Haptics.warning() }
        housePhotos = HousePhotoCover(frames: frames)
    }
}

/// Черновик кадров трёх ракурсов дома на диске (Application Support/HouseDrafts/<ключ дома>): кадры JPEG
/// и пометки «точный 3D». Пишется после каждого готового кадра, удаляется, когда набор готов целиком.
/// Без него кадры жили только в @State экрана и пропадали при его закрытии или перезапуске приложения.
enum HouseDraftStore {
    private struct Meta: Codable { var count: Int; var has: [Bool]; var exact: [Bool] }
    private static let lock = NSLock()

    private static var root: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?.appendingPathComponent("HouseDrafts", isDirectory: true)
    }

    private static func folder(_ key: String) -> URL? {
        let safe = key.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" }
        return root?.appendingPathComponent(String(safe), isDirectory: true)
    }

    /// Начало ключа дома: у всех его отделок оно одно.
    static func start(_ twin: HouseTwin) -> String { "house-\(Int(twin.size * 100))-\(Int(twin.eave * 100))-" }

    /// Дом удалили — картинки его страницы больше не нужны (сами рендеры остаются в «Файлах»).
    static func forget(_ house: HouseResult?) {
        guard let house, let twin = HouseTwin.from(house), let root else { return }
        let own = start(twin)
        lock.lock(); defer { lock.unlock() }
        for name in (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] where name.hasPrefix(own) || name.hasPrefix("view-" + own) {
            try? FileManager.default.removeItem(at: root.appendingPathComponent(name))
        }
    }

    /// Готовый кадр `frame` (новый или перерисованный — файл заменяется) и пометки всего набора.
    static func save(_ key: String, frame: Int, image: UIImage, has: [Bool], exact: [Bool]) {
        guard let dir = folder(key) else { return }
        let jpeg = image.jpegData(compressionQuality: 0.92)
        lock.lock(); defer { lock.unlock() }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? jpeg?.write(to: dir.appendingPathComponent("\(frame).jpg"), options: .atomic)
        // Кадры, которых ещё нет на диске (черновик прошлого запуска был только в памяти), в пометки не попадают.
        let onDisk = has.indices.map { has[$0] && FileManager.default.fileExists(atPath: dir.appendingPathComponent("\($0).jpg").path) }
        let meta = Meta(count: has.count, has: onDisk, exact: exact)
        try? JSONEncoder().encode(meta).write(to: dir.appendingPathComponent("meta.json"), options: .atomic)
    }

    static func load(_ key: String) -> (images: [UIImage?], exact: [Bool])? {
        guard let dir = folder(key) else { return nil }
        lock.lock(); defer { lock.unlock() }
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("meta.json")),
              let meta = try? JSONDecoder().decode(Meta.self, from: data), meta.count > 0 else { return nil }
        let images: [UIImage?] = (0..<meta.count).map { index in
            guard meta.has.indices.contains(index), meta.has[index] else { return nil }
            return UIImage(contentsOfFile: dir.appendingPathComponent("\(index).jpg").path)
        }
        guard images.contains(where: { $0 != nil }) else { return nil }
        let exact = meta.exact.count == meta.count ? meta.exact : Array(repeating: false, count: meta.count)
        return (images, exact)
    }

    static func remove(_ key: String) {
        guard let dir = folder(key) else { return }
        lock.lock(); defer { lock.unlock() }
        try? FileManager.default.removeItem(at: dir)
    }
}
