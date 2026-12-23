import SwiftUI

// MARK: - «Дом из комнат»: 4 шага — комнаты → сборка → фасад → 3D. Комнаты встают по общим стенам и дверям
// (HouseAssembly), этажи — друг над другом, снаружи — скан с улицы или фасад по комнатам. Ход сохраняется с объектом.

/// Ход мастера и готовый фасад: в UserDefaults по объекту (комнаты с позами — в самих планах объекта).
enum HouseFromRoomsStore {
    private static func progressKey(_ object: UUID) -> String { "houseFromRooms.v1." + object.uuidString }
    private static func houseKey(_ apartment: UUID) -> String { "houseFromRooms.v1.house." + apartment.uuidString }

    static func progress(_ object: UUID) -> HouseAssemblyProgress {
        guard let data = UserDefaults.standard.data(forKey: progressKey(object)),
              let saved = try? JSONDecoder().decode(HouseAssemblyProgress.self, from: data) else { return HouseAssemblyProgress() }
        return saved
    }

    static func save(_ progress: HouseAssemblyProgress, object: UUID) {
        var stamped = progress
        stamped.updatedAt = Date()
        if let data = try? JSONEncoder().encode(stamped) { UserDefaults.standard.set(data, forKey: progressKey(object)) }
    }

    /// Дом снаружи для студии: собранная квартира‑дом → его макет (скан с улицы или по комнатам).
    static func house(for apartmentID: UUID) -> HouseResult? {
        guard let data = UserDefaults.standard.data(forKey: houseKey(apartmentID)) else { return nil }
        return try? JSONDecoder().decode(HouseResult.self, from: data)
    }

    static func saveHouse(_ house: HouseResult?, apartmentID: UUID) {
        if let house, let data = try? JSONEncoder().encode(house) {
            UserDefaults.standard.set(data, forKey: houseKey(apartmentID))
        } else {
            UserDefaults.standard.removeObject(forKey: houseKey(apartmentID))
        }
    }
}

// MARK: - Модель мастера

@MainActor final class HouseFromRoomsModel: ObservableObject {
    @Published var rooms: [HouseAssembly.Room] = []
    @Published var level = 0
    @Published var selected: UUID?
    @Published var progress = HouseAssemblyProgress()
    @Published var working = false
    @Published var loose: Set<UUID> = []
    @Published var assembled = false
    @Published private(set) var report = HouseAssembly.Report()
    @Published private(set) var exterior: HouseAssembly.Exterior?
    @Published var scans: [HouseScanUploader.Remote] = []
    @Published var scansLoading = false
    @Published var scanResult: HouseResult?
    @Published var scanFit: HouseAssembly.ScanFit?
    @Published var notice: String?
    /// Комнаты стоят так, как их поставил человек: сборка заново сначала спросит.
    @Published private(set) var arranged = false
    /// Места до «Собрать заново» — «Вернуть как было»; пусто — возвращать нечего.
    @Published private(set) var before: (poses: [UUID: PlanPlacement], loose: Set<UUID>)?
    @Published private(set) var demo: Bool
    private(set) var objectID = AppStore.looseWorkID
    private var loaded = false
    /// Что‑то поменяли и ещё не сохранили: уходя с экрана, сохраним сами — расставленное пальцем не теряется.
    private var touched = false
    /// Скан с улицы до «Собрать заново»: «Вернуть как было» возвращает и его.
    private var scanBefore: (id: String, result: HouseResult, fit: HouseAssembly.ScanFit?)?
    /// Номер последнего расчёта фасада: устаревший (толщину стен меняли подряд) не перетирает новый.
    private var exteriorRun = 0
    /// Фасад не построился (меньше трёх точек контура) — сообщение вместо вечного «Строим фасад…».
    @Published private(set) var exteriorFailed = false

    init(demo: Bool) { self.demo = demo }

    var included: [HouseAssembly.Room] { rooms.filter { !progress.excluded.contains($0.id) } }
    var levels: [Int] { Array(Set(included.map(\.level))).sorted() }

    func load(_ store: AppStore, startStep: Int) {
        guard !loaded else { return }
        loaded = true
        if demo { loadDemo(assembled: startStep >= 2, startStep: startStep); return }
        objectID = store.activeProjectID ?? AppStore.looseWorkID
        progress = HouseFromRoomsStore.progress(objectID)
        reload(store)
        if let id = progress.apartmentID, let house = HouseFromRoomsStore.house(for: id), progress.scanID != nil { scanResult = house }
        adoptFinish()
    }

    /// Фасад и кровлю могли сменить на странице дома или в 3D‑студии: отметки здесь — те же.
    func adoptFinish() {
        guard !demo, let key = finishKey, let saved = HouseFinishStore.load([key]) else { return }
        if progress.facade.finish != saved.facade, let same = HouseAssembly.FacadeMaterial.allCases.first(where: { $0.finish == saved.facade }) { progress.facade = same }
        if progress.covering.finish != saved.covering, let same = HouseAssembly.RoofCovering.allCases.first(where: { $0.finish == saved.covering }) { progress.covering = same }
    }

    /// Комнаты объекта заново (после скана новой комнаты): собранные остаются на местах, новые — рядом.
    func reload(_ store: AppStore) {
        guard !demo else { return }
        let plans = store.floorPlans
        // Выбранное в мастере, но ещё не сохранённое (этажи, места), скан новой комнаты не сбрасывает.
        let known = Dictionary(rooms.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let keepsPlaces = assembled && !known.isEmpty
        // Дом открыт заново: какие комнаты ещё ждут места, помнит сохранённый ход.
        let looseBefore = keepsPlaces ? loose : progress.loose
        let house = progress.apartmentID
        var list = HouseAssembly.rooms(from: plans).map { room -> HouseAssembly.Room in
            guard let old = known[room.id] else { return room }
            var kept = room
            kept.level = old.level
            if keepsPlaces { kept.pose = old.pose }
            return kept
        }
        assembled = keepsPlaces || (house != nil && plans.contains { $0.apartmentID == house })
        // Дом уже собран и сохранён — его расстановка принята человеком.
        if !keepsPlaces, assembled { arranged = true }
        if assembled {
            // Новые комнаты (не из дома) — рядом с домом, справа.
            let isPlaced: (HouseAssembly.Room) -> Bool = { keepsPlaces ? known[$0.id] != nil : $0.group == house }
            let placed = list.filter(isPlaced)
            let outside = HouseAssembly.spread(list.filter { !isPlaced($0) })
            let bounds = HouseAssembly.box(placed.flatMap(\.outline))
            list = placed + outside.map { var r = $0; r.pose.x += bounds.maxX + 1.5; r.pose.y += bounds.minY; return r }
            loose = Set(outside.map(\.id)).union(looseBefore.intersection(Set(placed.map(\.id))))
        } else {
            list = HouseAssembly.spread(list)
        }
        // Комнат стало больше или меньше — прежняя расстановка уже не о них.
        if Set(list.map(\.id)) != Set(rooms.map(\.id)) { before = nil }
        rooms = list
        if !levels.contains(level) { level = levels.first ?? 0 }
        refresh()
    }

    /// После студии: место и этаж комнат дома — из студии, планы — свежие.
    func reloadAfterStudio(_ store: AppStore) {
        guard !demo else { return }
        rooms = []
        loose = []
        reload(store)
        buildExterior()
    }

    func loadDemo(assembled done: Bool, startStep: Int = 1) {
        demo = true
        rooms = done ? HouseAssemblyDemo.rooms(assembled: true) : HouseAssembly.spread(HouseAssemblyDemo.rooms(assembled: false))
        progress = HouseAssemblyProgress()
        progress.done = Set((1..<max(1, startStep)).map { $0 })
        assembled = done
        loose = []
        level = 0
        refresh()
        if startStep >= 3 { buildExterior() }
    }

    // MARK: Сборка

    /// Собрать комнаты по стенам и дверям. `keeping` — новые комнаты встают к дому, а уже стоящие не двигаются
    /// друг относительно друга; без него — всё заново.
    func autoAssemble(keeping: Bool = false) {
        guard !working, !included.isEmpty else { return }
        working = true
        let house = progress.apartmentID ?? UUID()
        let wasAssembled = assembled
        let old = (poses: Dictionary(rooms.map { ($0.id, $0.pose) }, uniquingKeysWith: { first, _ in first }), loose: loose)
        // Собирается заново — комнаты по одной; комнаты одного скана — вместе.
        let input = included.map { room -> HouseAssembly.Room in
            var r = room
            if keeping { r.group = loose.contains(room.id) ? nil : house } else if r.group == house { r.group = nil }
            return r
        }
        let box = HouseBuildBox(value: (input, progress.options))
        // Дом снят и с улицы: собранное заново надо снова поставить в его контур, иначе комнаты окажутся мимо стен.
        let scan = progress.scanID.flatMap { id in scanResult.map { (id: id, result: $0, fit: scanFit) } }
        let street = HouseBuildBox(value: scan?.result)
        Task {
            let built = await Task.detached(priority: .userInitiated) {
                let done = HouseAssembly.assemble(box.value.0, options: box.value.1)
                return HouseBuildBox(value: Self.onStreet(done, scan: street.value, options: box.value.1))
            }.value.value
            let result = built.assembly
            let poses = Dictionary(result.rooms.map { ($0.id, $0.pose) }, uniquingKeysWith: { first, _ in first })
            withAnimation(.spring(response: 0.55, dampingFraction: 0.82)) {
                for i in rooms.indices { if let pose = poses[rooms[i].id] { rooms[i].pose = pose } }
                loose = result.loose
                assembled = true
                before = wasAssembled ? old : nil
                scanBefore = scan
                scanFit = scan == nil ? nil : built.fit
                if !keeping { arranged = false }
            }
            working = false
            touched = true
            // Контуры больше не сходятся — фасад по комнатам; скан остаётся в списке, совместить можно ещё раз.
            if scan != nil, built.fit == nil {
                useRooms()
                notice = "Комнаты встали иначе, чем в скане с улицы. Совместите их ещё раз на шаге «Фасад».".tr
            }
            refresh()
            if result.loose.isEmpty { Haptics.success() } else { Haptics.warning() }
            if !result.loose.isEmpty { notice = String(format: "Не нашли стыка для комнат: %lld — поставьте их пальцем.".tr, result.loose.count) }
        }
    }

    /// «Вернуть как было»: места комнат до последней сборки.
    func putBack() {
        guard let before else { return }
        withAnimation(.spring(response: 0.45, dampingFraction: 0.84)) {
            for i in rooms.indices { if let pose = before.poses[rooms[i].id] { rooms[i].pose = pose } }
            loose = before.loose
            self.before = nil
            arranged = true
        }
        if let scanBefore {
            progress.scanID = scanBefore.id
            scanResult = scanBefore.result
            scanFit = scanBefore.fit
        }
        touched = true
        Haptics.tap()
        refresh()
    }

    /// Собранные комнаты — в координаты скана с улицы. nil в `fit` — скана нет или контуры не сошлись.
    nonisolated private static func onStreet(_ done: HouseAssembly.Assembly, scan: HouseResult?, options: HouseAssembly.Options)
        -> (assembly: HouseAssembly.Assembly, fit: HouseAssembly.ScanFit?) {
        let placed = done.rooms.filter { !done.loose.contains($0.id) }
        guard let scan, let ext = HouseAssembly.exterior(placed, options: options),
              let fit = HouseAssembly.fitScan(HouseAssembly.scanOutline(scan), toInner: ext.inner, scanOpenings: HouseAssembly.scanOpenings(scan),
                                              openings: ext.openings.map(\.center)), fit.match > 0.6 else { return (done, nil) }
        var moved = done
        moved.rooms = HouseAssembly.rooms(done.rooms, into: fit)
        return (moved, fit)
    }

    func move(_ id: UUID, to pose: PlanPlacement) {
        guard let i = rooms.firstIndex(where: { $0.id == id }) else { return }
        rooms[i].pose = pose
    }

    /// Палец отпустил комнату: прилипает к соседу (щелчок), дверь к двери — успех.
    func drop(_ id: UUID) {
        guard let i = rooms.firstIndex(where: { $0.id == id }) else { return }
        let snap = HouseAssembly.snap(rooms[i], pose: rooms[i].pose, among: included, options: progress.options)
        if snap.snapped {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { rooms[i].pose = snap.pose }
            loose.remove(id)
            if snap.door { Haptics.success() } else { Haptics.selection() }
        }
        assembled = true
        arranged = true
        touched = true
        before = nil
        refresh()
    }

    func rotate(_ id: UUID) {
        guard let i = rooms.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
            rooms[i].pose = HouseAssembly.turned(rooms[i].pose, by: .pi / 2, around: rooms[i].center)
        }
        Haptics.tap()
        drop(id)
    }

    func setLevel(_ id: UUID, _ value: Int) {
        guard let i = rooms.firstIndex(where: { $0.id == id }) else { return }
        rooms[i].level = max(0, min(3, value))
        touched = true
        Haptics.selection()
        refresh()
    }

    func toggle(_ id: UUID) {
        touched = true
        if progress.excluded.contains(id) { progress.excluded.remove(id) } else { progress.excluded.insert(id) }
        Haptics.selection()
        refresh()
    }

    func refresh() {
        // Все комнаты унесли с этого этажа — показываем тот, где они есть, а не пустое поле.
        if !levels.isEmpty, !levels.contains(level) { level = levels[0] }
        report = HouseAssembly.report(included, level: level, options: progress.options)
    }

    // MARK: Фасад

    func buildExterior() {
        exteriorRun += 1
        let run = exteriorRun
        exteriorFailed = false
        let box = HouseBuildBox(value: (included, progress.options))
        Task {
            let ext = await Task.detached(priority: .userInitiated) {
                HouseBuildBox(value: HouseAssembly.exterior(box.value.0, options: box.value.1))
            }.value.value
            guard run == exteriorRun else { return }
            withAnimation(.easeInOut(duration: 0.35)) { exterior = ext; exteriorFailed = ext == nil }
        }
    }

    /// Макет дома: скан с улицы (если совмещён) или по комнатам с выбранной крышей и отделкой.
    var house: HouseResult? {
        if progress.scanID != nil, let scanResult { return scanResult }
        guard let exterior else { return nil }
        var house = HouseAssembly.houseResult(exterior, roof: progress.roof, pitch: progress.pitch, facade: progress.facade, covering: progress.covering)
        house.key = finishKey
        return house
    }

    /// Крыша, её уклон или толщина стен — выбор человека: сохранить, даже если «Дальше» он не нажмёт.
    func changed(_ edit: () -> Void) {
        edit()
        touched = true
    }

    /// Отделка этого дома хранится у дома: по ней же он выглядит на странице «Дом снаружи» и в 3D‑студии.
    private var finishKey: String? { progress.apartmentID.map { "rooms-" + $0.uuidString } }

    /// Фасад или кровлю выбрали здесь — это и есть отделка дома; цвета остаются прежними.
    func saveFinish() {
        guard !demo, progress.scanID == nil, let key = finishKey, let house else { return }
        var finish = HouseTwinEntry.look(house).finish
        if let old = HouseFinishStore.load([key]) { finish.wallColor = old.wallColor; finish.roofColor = old.roofColor; finish.frameColor = old.frameColor }
        HouseFinishStore.save(finish, key: key)
    }

    /// Снятые дома: сначала те, что уже на iPhone, потом свежие с сервера.
    func loadScans() async {
        guard !demo else { return }
        let center = HouseScanCenter.shared
        let usable = { center.pages(in: self.objectID).map(\.scan).filter { $0.isReady && HouseAssembly.scanOutline($0.result ?? HouseResult()).count >= 3 } }
        scans = usable()
        scansLoading = scans.isEmpty
        await center.refresh()
        scans = usable()
        scansLoading = false
    }

    /// Совместить скан с улицы с комнатами: комнаты переходят в его координаты (макет, рельеф и окна — как сняты).
    func align(_ scan: HouseScanUploader.Remote) {
        // Уже совмещён — повторное нажатие не двигает комнаты ещё раз (фасад мог ещё не пересчитаться).
        guard progress.scanID != scan.id || scanResult == nil, let result = HouseScanCenter.result(scan), let exterior else { return }
        let outline = HouseAssembly.scanOutline(result)
        guard let fit = HouseAssembly.fitScan(outline, toInner: exterior.inner, scanOpenings: HouseAssembly.scanOpenings(result),
                                              openings: exterior.openings.map(\.center)) else { return }
        guard fit.match > 0.6 else {
            Haptics.warning()
            notice = String(format: "Контуры совпали только на %lld %% — это точно тот же дом?".tr, Int((fit.match * 100).rounded()))
            return
        }
        rooms = HouseAssembly.rooms(rooms, into: fit)
        scanFit = fit
        scanResult = result
        progress.scanID = scan.id
        progress.options.exterior = (fit.wallThickness * 20).rounded() / 20
        touched = true
        Haptics.success()
        notice = String(format: "Скан с улицы совпал с комнатами на %lld %%. Наружные стены ≈ %@.".tr,
                        Int((fit.match * 100).rounded()), Units.length(progress.options.exterior))
        buildExterior()
        refresh()
    }

    func useRooms() {
        touched = true
        progress.scanID = nil
        scanResult = nil
        scanFit = nil
        buildExterior()
    }

    // MARK: Сохранение

    /// Комнаты — в квартиру‑дом объекта (позы, этажи), фасад — к нему. Возвращает id дома.
    @discardableResult
    func save(_ store: AppStore) -> UUID? {
        guard !demo else { return nil }
        let id = progress.apartmentID ?? UUID()
        let name = store.inObject ? store.passport.name : "Мой дом".tr
        // Берём планы как они есть сейчас: в студии их могли поправить (стены, мебель, дизайн) — мастер меняет
        // только место, этаж и дом комнаты.
        let fresh = Dictionary(store.floorPlans.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for i in rooms.indices { if let plan = fresh[rooms[i].id] { rooms[i].plan = plan } }
        // Дом уже назвали по‑своему — имя не трогаем.
        let named = store.floorPlans.first { $0.apartmentID == id }?.apartmentName
        let plans = HouseAssembly.plans(included, apartmentID: id, name: named ?? name)
        let byID = Dictionary(plans.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        store.floorPlans = store.floorPlans.map { plan in
            if let updated = byID[plan.id] { return updated }
            // Выключенная из дома комната — снова сама по себе.
            if plan.apartmentID == id, progress.excluded.contains(plan.id) {
                var single = plan
                single.apartmentID = nil
                single.apartmentName = nil
                return single
            }
            return plan
        }
        progress.apartmentID = id
        progress.loose = loose.intersection(Set(included.map(\.id)))
        touched = false
        HouseFromRoomsStore.save(progress, object: objectID)
        HouseFromRoomsStore.saveHouse(studioHouse(plans), apartmentID: id)
        return id
    }

    /// Макет для студии — в её координатах: студия раскладывает комнаты дома по‑своему (ApartmentLayout), фасад по
    /// комнатам строим заново уже там. Скан с улицы — как снят (свои координаты сервера).
    private func studioHouse(_ plans: [FloorPlan]) -> HouseResult? {
        if progress.scanID != nil, let scanResult { return scanResult }
        guard exterior != nil else { return nil }
        let toStudio = HouseAssembly.layoutTransform(plans)
        let moved = included.map { room -> HouseAssembly.Room in
            var copy = room
            copy.pose = HouseAssembly.compose(toStudio, room.pose)
            return copy
        }
        guard let ext = HouseAssembly.exterior(moved, options: progress.options) else { return nil }
        var house = HouseAssembly.houseResult(ext, roof: progress.roof, pitch: progress.pitch, facade: progress.facade, covering: progress.covering)
        house.key = finishKey
        return house
    }

    /// Ушли с экрана, не нажав «Дальше»: собранное и выбранное — в объект. Открыли другой объект — чужое не трогаем.
    func keepOnLeave(_ store: AppStore) {
        guard touched, assembled, !demo, !working, !included.isEmpty, objectID == store.activeProjectID ?? AppStore.looseWorkID else { return }
        save(store)
    }

    func complete(_ step: Int) {
        progress.done.insert(step)
        if !demo { HouseFromRoomsStore.save(progress, object: objectID) }
    }
}

/// Отделка мастера → отделка дома (HouseFinish): одни и те же материалы под разными именами.
private extension HouseAssembly.FacadeMaterial {
    var finish: TwinFacade {
        switch self {
        case .plaster: return .plaster
        case .brick: return .brick
        case .siding: return .siding
        case .wood: return .blockhouse
        }
    }
}

private extension HouseAssembly.RoofCovering {
    var finish: TwinCovering {
        switch self {
        case .metalTile: return .metaltile
        case .softTile: return .softroof
        case .seam: return .seam
        case .profiled: return .profroof
        }
    }
}

// MARK: - Экран

/// Что открыть в студии: собранный дом объекта или пример.
struct HouseStudioLaunch: Identifiable {
    let id = UUID()
    let apartmentID: UUID?
    let house: HouseResult?
}

struct HouseFromRoomsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @StateObject private var model: HouseFromRoomsModel
    @State private var step: Int
    /// Ушли добавлять комнату: готовая вернёт сюда, к сборке, а не на свою страницу.
    @State private var adding = false
    @State private var scanningHouse = false
    @State private var studio: HouseStudioLaunch?
    @State private var showHow = false
    private let startStep: Int

    /// `startStep` 1…4 — открыть сразу на шаге (снимки, ссылки); 0 — с того шага, где человек остановился.
    init(demo: Bool = false, startStep: Int = 0) {
        _model = StateObject(wrappedValue: HouseFromRoomsModel(demo: demo))
        _step = State(initialValue: max(0, min(4, startStep)))
        self.startStep = startStep
    }

    var body: some View {
        VStack(spacing: 0) {
            HouseRoomsStepper(step: step, done: model.progress.done) { target in
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { go(to: target) }
            }
            .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 10)
            content
                .frame(maxHeight: .infinity)
                .id(step)
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
        }
        .safeAreaInset(edge: .bottom) { bottomBar }
        .screenBackground(mesh: false)
        .navigationTitle("Дом из комнат")
        .navigationBarTitleDisplayMode(.inline)
        .hidesFloatingTabBar()
        .helperScreen("Дом из комнат", details: "Комнаты → дом: сборка по стенам и дверям, этажи, фасад, крыша и 3D.")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if model.demo { DemoBadge() }
            }
        }
        .onAppear {
            model.load(store, startStep: startStep)
            if step == 0 {
                step = model.progress.current
                // Дом разобрали или появились новые комнаты — сначала сборка, а не готовая «Студия».
                if step > 2, !model.assembled || !model.loose.isDisjoint(with: Set(model.included.map(\.id))) { step = 2 }
            }
            if step >= 3, model.exterior == nil { model.buildExterior() }
            // Вернулись со страницы дома или из студии: отделку могли сменить там.
            model.adoptFinish()
        }
        .onDisappear { model.keepOnLeave(store) }
        // Комнату добавили любым способом — она уже в списке сборки.
        .onChange(of: store.floorPlans.map(\.id)) { _, _ in model.reload(store) }
        .onChange(of: store.planToOpen) { _, id in if id != nil { comeBack { store.planToOpen = nil } } }
        .onChange(of: store.apartmentToOpen) { _, id in if id != nil { comeBack { store.apartmentToOpen = nil } } }
        .fullScreenCover(isPresented: $scanningHouse, onDismiss: { Task { await model.loadScans() } }) { HouseScanView() }
        // В студии план могли изменить, добавить или убрать комнату — мастер перечитывает объект.
        .fullScreenCover(item: $studio, onDismiss: { model.reloadAfterStudio(store) }) { launch in
            if let id = launch.apartmentID {
                ProStudioScreen(apartmentID: id, house: launch.house)
            } else {
                ProStudioScreen(demo: true)
            }
        }
        .alert("Дом из комнат", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
            Button("Понятно", role: .cancel) { model.notice = nil }
        } message: {
            Text(model.notice ?? "")
        }
    }

    /// Новая комната просит открыть её страницу. Пока собираем дом, вместо этого возвращаемся к сборке.
    private func comeBack(_ swallow: () -> Void) {
        guard adding else { return }
        adding = false
        swallow()
        model.reload(store)
        AppNavigator.shared.open(.houseFromRooms)
    }

    @ViewBuilder private var content: some View {
        switch step {
        case 2:
            HouseRoomsAssembleStep(model: model, showHow: $showHow)
        case 3:
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HouseRoomsStepIntro(step: 3, showHow: $showHow)
                    HouseRoomsFacadeStep(model: model) { scanningHouse = true }
                }
                .padding(.horizontal, 16).padding(.bottom, 24)
                .readableWidth()
            }
        case 4:
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HouseRoomsStepIntro(step: 4, showHow: $showHow)
                    HouseRoomsStudioStep(model: model)
                }
                .padding(.horizontal, 16).padding(.bottom, 24)
                .readableWidth()
            }
        default:
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HouseRoomsStepIntro(step: 1, showHow: $showHow)
                    HouseRoomsListStep(model: model, onAdd: { adding = true; open(.addRoom) }, onDemo: { model.loadDemo(assembled: false) })
                }
                .padding(.horizontal, 16).padding(.bottom, 24)
                .readableWidth()
            }
        }
    }

    private var nextTitle: String {
        switch step {
        case 2: return "К фасаду"
        case 3: return "Дальше"
        case 4: return "Открыть в 3D"
        default: return model.assembled ? "К сборке" : "Собрать дом"
        }
    }

    private var nextIcon: String {
        switch step {
        case 2: return "house"
        case 3: return "arrow.right"
        case 4: return "cube.transparent"
        default: return "square.on.square.dashed"
        }
    }

    private var canGoNext: Bool {
        switch step {
        case 2: return !model.working && model.assembled
        case 3: return model.house != nil
        case 4: return model.assembled && !model.included.isEmpty
        default: return !model.included.isEmpty
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            if step > 1 {
                CircleGlassButton("chevron.left", label: "Назад", size: 54) {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { go(to: step - 1) }
                }
            }
            PrimaryButton(title: nextTitle, icon: nextIcon) { next() }
                .disabled(!canGoNext)
        }
        // Шар Ники встаёт над кнопками, а не на них.
        .nikaOrbAvoids()
        .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 10)
        .background { Theme.background.ignoresSafeArea(edges: .bottom) }
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }

    private func go(to target: Int) {
        // Комнаты ещё не собраны — фасад и студия возможны только после сборки.
        let clamped = max(1, min(model.assembled ? 4 : 2, target))
        // На фасад — с плана: комнаты могли сдвинуть, фасад пересчитываем.
        if clamped >= 3, step < 3 || model.exterior == nil { model.buildExterior() }
        step = clamped
    }

    private func next() {
        switch step {
        case 1:
            model.complete(1)
            if !model.assembled { model.autoAssemble() }
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { go(to: 2) }
        case 2:
            model.complete(2)
            model.save(store)
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { go(to: 3) }
        case 3:
            model.complete(3)
            model.save(store)
            Haptics.success()
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { go(to: 4) }
        default:
            model.complete(4)
            let id = model.save(store)
            store.track("house_rooms_studio")
            studio = HouseStudioLaunch(apartmentID: id, house: model.house)
        }
    }
}

// MARK: - Шаги вверху

private struct HouseRoomsStepper: View {
    let step: Int
    let done: Set<Int>
    var onTap: (Int) -> Void

    private static let items: [(String, String)] = [("Комнаты", "viewfinder"), ("Сборка", "square.on.square.dashed"),
                                                    ("Фасад", "house"), ("В 3D", "cube.transparent")]

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                ForEach(0..<4, id: \.self) { index in
                    let number = index + 1
                    Button { onTap(number) } label: {
                        dot(number: number, icon: Self.items[index].1)
                    }
                    .buttonStyle(.plain)
                    .disabled(!(done.contains(number) || done.contains(number - 1) || number <= step))
                    .accessibilityLabel(Text(Self.items[index].0.tr))
                    .accessibilityValue(Text((done.contains(number) ? "Готово" : number == step ? "Сейчас" : "").tr))
                    if index < 3 {
                        MaketPlate().fill(done.contains(number) ? Theme.fill : Theme.stroke)
                            .frame(height: 3).frame(maxWidth: .infinity)
                    }
                }
            }
            HStack(spacing: 0) {
                ForEach(0..<4, id: \.self) { index in
                    Text(Self.items[index].0.tr)
                        .font(.captionSmall)
                        .foregroundStyle(index + 1 == step ? Theme.ink : Theme.muted)
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
        }
    }

    private func dot(number: Int, icon: String) -> some View {
        let current = number == step
        let finished = done.contains(number) && !current
        return ZStack {
            Circle().fill(current ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(finished ? Theme.accentTint : Theme.panel))
            Circle().stroke(current ? Color.clear : (finished ? Theme.pick : Theme.stroke), lineWidth: 1)
            Image(systemName: finished ? "checkmark" : icon)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(current ? Theme.onAccent : (finished ? Theme.accent : Theme.muted))
        }
        .frame(width: 44, height: 44)
        .shadow(color: current ? Theme.cardShadow : .clear, radius: 8, y: 4)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: step)
    }
}

// MARK: - Пояснение шага: польза, что сделать, совет, «как это работает»

private struct HouseRoomsStepText {
    let title: String
    let benefit: String
    let todo: [String]
    let tip: String
    let icon: String
    let palette: IconPalette

    static func of(_ step: Int) -> HouseRoomsStepText {
        switch step {
        case 2:
            return HouseRoomsStepText(title: "Соберите дом", benefit: "Комнаты встают к соседям по общим стенам и дверям — как пазл.",
                                      todo: ["Комнаты встали сами — проверьте", "Поправьте пальцем: перетащите или поверните комнату",
                                             "Переключайте этажи — второй встанет над первым"],
                                      tip: "Комната прилипает к стене соседа сама — вы почувствуете щелчок.", icon: "square.on.square.dashed", palette: .violet)
        case 3:
            return HouseRoomsStepText(title: "Фасад и крыша", benefit: "Снаружи — по скану с улицы или по комнатам: стены, окна на своих местах и крыша.",
                                      todo: ["Есть скан с улицы — совместим его с комнатами", "Нет скана — построим фасад по комнатам",
                                             "Выберите крышу и отделку фасада"],
                                      tip: "Скан с улицы точнее: толщина стен и крыша — как на самом деле.", icon: "house", palette: .orange)
        case 4:
            return HouseRoomsStepText(title: "Дом готов", benefit: "Весь дом в 3D: этажи, комнаты внутри и фасад снаружи.",
                                      todo: ["Дом сохранён в объекте", "Внутри и снаружи — в 3D‑студии", "Меняйте отделку, мебель и фасад"],
                                      tip: "Дом сохраняется с объектом — к любому шагу можно вернуться.", icon: "cube.transparent", palette: .teal)
        default:
            return HouseRoomsStepText(title: "Измерьте комнаты", benefit: "Из планов комнат соберём весь дом: этажи, фасад и крышу.",
                                      todo: ["Измерьте каждую комнату — сканом, камерой или рулеткой", "Укажите этаж каждой комнаты",
                                             "Лишнее (сарай, соседняя квартира) — выключите"],
                                      tip: "Отметьте двери: по проёму с двух сторон комнаты встанут на место сами.", icon: "viewfinder", palette: .blue)
        }
    }
}

private struct HouseRoomsStepIntro: View {
    let step: Int
    @Binding var showHow: Bool
    var compact = false

    var body: some View {
        let text = HouseRoomsStepText.of(step)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 14) {
                GradientIconTile(text.icon, palette: text.palette, size: compact ? 44 : 52)
                VStack(alignment: .leading, spacing: 4) {
                    KickerLabel(String(format: "Шаг %lld из 4".tr, step))
                    Text(text.title.tr).font(.sectionTitle).tracking(-0.6).foregroundStyle(Theme.ink)
                    Text(text.benefit.tr).font(.subheadline).foregroundStyle(Theme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !compact {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(text.todo.enumerated()), id: \.offset) { index, line in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text("\(index + 1)").font(.footnote.weight(.heavy)).foregroundStyle(Theme.onAccent)
                                .frame(width: 22, height: 22).background(Theme.accentGradient, in: MaketPlate())
                            Text(line.tr).font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                Label {
                    Text(text.tip.tr).font(.subheadline).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "lightbulb.fill").foregroundStyle(Theme.accentDeep)
                }
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            Button { withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { showHow.toggle() }; Haptics.tap() } label: {
                Label((showHow ? "Скрыть" : "Как это работает").tr, systemImage: showHow ? "chevron.up" : "play.circle.fill")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.quiet)
            if showHow {
                HouseRoomsHowItWorks(step: step)
                    .frame(height: compact ? 120 : 150)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .padding(compact ? 14 : 18)
        .softCard()
    }
}

/// Мини‑анимация «как это работает» (без анимации при «Уменьшении движения» — готовый кадр).
private struct HouseRoomsHowItWorks: View {
    let step: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
            let t = reduceMotion ? 0.999 : (timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 4)) / 4
            Canvas { context, size in
                switch step {
                case 2: Self.assemble(&context, size, t)
                case 3: Self.facade(&context, size, t)
                case 4: Self.studio(&context, size, t)
                default: Self.scan(&context, size, t)
                }
            }
        }
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityHidden(true)
    }

    private static func ease(_ x: Double) -> Double { let c = min(1, max(0, x)); return c * c * (3 - 2 * c) }

    private static func room(_ context: inout GraphicsContext, _ rect: CGRect, _ palette: IconPalette, alpha: Double = 1) {
        let path = Path(roundedRect: rect, cornerRadius: 3)
        context.fill(path, with: .color(palette.light.opacity(0.45 * alpha)))
        context.stroke(path, with: .color(palette.deep.opacity(alpha)), lineWidth: 2)
    }

    /// Комнаты появляются по одной, по каждой проходит луч скана.
    static func scan(_ context: inout GraphicsContext, _ size: CGSize, _ t: Double) {
        let w = size.width, h = size.height
        let rects = [CGRect(x: w * 0.12, y: h * 0.22, width: w * 0.22, height: h * 0.56),
                     CGRect(x: w * 0.40, y: h * 0.22, width: w * 0.2, height: h * 0.36),
                     CGRect(x: w * 0.66, y: h * 0.3, width: w * 0.22, height: h * 0.48)]
        let palettes: [IconPalette] = [.blue, .violet, .green]
        for (i, r) in rects.enumerated() {
            let local = (t * 3 - Double(i))
            guard local > 0 else { continue }
            room(&context, r, palettes[i], alpha: ease(local * 2))
            if local < 1 {
                let x = r.minX + r.width * CGFloat(local)
                var beam = Path()
                beam.move(to: CGPoint(x: x, y: r.minY - 6))
                beam.addLine(to: CGPoint(x: x, y: r.maxY + 6))
                context.stroke(beam, with: .color(Theme.pick), lineWidth: 2.5)
            } else {
                let check = context.resolve(Image(systemName: "checkmark.circle.fill"))
                context.draw(check, at: CGPoint(x: r.midX, y: r.midY))
            }
        }
    }

    /// Вторая комната едет к первой и встаёт дверь к двери — щелчок.
    static func assemble(_ context: inout GraphicsContext, _ size: CGSize, _ t: Double) {
        let w = size.width, h = size.height
        let left = CGRect(x: w * 0.18, y: h * 0.2, width: w * 0.3, height: h * 0.6)
        let p = ease(t * 1.6)
        let offset = CGFloat(1 - p) * w * 0.2
        let tilt = Angle(degrees: (1 - p) * 18)
        room(&context, left, .blue)
        var moving = context
        let right = CGRect(x: left.maxX + 4 + offset, y: h * 0.2, width: w * 0.26, height: h * 0.6)
        moving.translateBy(x: right.midX, y: right.midY)
        moving.rotate(by: tilt)
        moving.translateBy(x: -right.midX, y: -right.midY)
        room(&moving, right, .violet)
        if p > 0.98 {
            let door = CGPoint(x: left.maxX + 2, y: h * 0.5)
            context.fill(Path(ellipseIn: CGRect(x: door.x - 6, y: door.y - 6, width: 12, height: 12)), with: .color(Theme.success))
            var wall = Path()
            wall.move(to: CGPoint(x: left.maxX + 2, y: left.minY))
            wall.addLine(to: CGPoint(x: left.maxX + 2, y: left.maxY))
            context.stroke(wall, with: .color(Theme.fill), lineWidth: 5)
        }
    }

    /// Контур дома поднимается в стены, сверху — крыша, на стенах — окна.
    static func facade(_ context: inout GraphicsContext, _ size: CGSize, _ t: Double) {
        let w = size.width, h = size.height
        let ground = h * 0.86
        let width = w * 0.56, x0 = (w - width) / 2
        let wallHeight = h * 0.36 * CGFloat(ease(t * 2))
        var base = Path()
        base.move(to: CGPoint(x: w * 0.1, y: ground))
        base.addLine(to: CGPoint(x: w * 0.9, y: ground))
        context.stroke(base, with: .color(Theme.muted.opacity(0.5)), lineWidth: 1.5)
        let wall = CGRect(x: x0, y: ground - wallHeight, width: width, height: wallHeight)
        context.fill(Path(wall), with: .color(Theme.rgb(0xE9E8E4)))
        context.stroke(Path(wall), with: .color(Theme.ink.opacity(0.6)), lineWidth: 1.5)
        let roofShare = CGFloat(ease(t * 2 - 1))
        if roofShare > 0 {
            var roof = Path()
            roof.move(to: CGPoint(x: x0 - 10, y: wall.minY))
            roof.addLine(to: CGPoint(x: w / 2, y: wall.minY - h * 0.3 * roofShare))
            roof.addLine(to: CGPoint(x: x0 + width + 10, y: wall.minY))
            roof.closeSubpath()
            context.fill(roof, with: .color(Theme.rgb(0x3F454C)))
            for i in 0..<3 where wallHeight > h * 0.3 {
                let wx = x0 + width * (0.15 + 0.3 * CGFloat(i))
                let window = CGRect(x: wx, y: ground - wallHeight * 0.75, width: width * 0.12, height: wallHeight * 0.42)
                context.fill(Path(roundedRect: window, cornerRadius: 2), with: .color(Theme.sky.opacity(0.55)))
            }
        }
    }

    /// Этажи ложатся друг на друга — дом в 3D.
    static func studio(_ context: inout GraphicsContext, _ size: CGSize, _ t: Double) {
        let w = size.width, h = size.height
        func plate(_ y: CGFloat, _ palette: IconPalette, _ alpha: Double) {
            var path = Path()
            path.move(to: CGPoint(x: w * 0.5, y: y - h * 0.14))
            path.addLine(to: CGPoint(x: w * 0.78, y: y))
            path.addLine(to: CGPoint(x: w * 0.5, y: y + h * 0.14))
            path.addLine(to: CGPoint(x: w * 0.22, y: y))
            path.closeSubpath()
            context.fill(path, with: .color(palette.light.opacity(0.6 * alpha)))
            context.stroke(path, with: .color(palette.deep.opacity(alpha)), lineWidth: 2)
        }
        plate(h * 0.68, .blue, 1)
        let p = ease(t * 1.5)
        plate(h * 0.68 - h * 0.26 * CGFloat(p), .violet, p)
        if p > 0.95 {
            var roof = Path()
            roof.move(to: CGPoint(x: w * 0.5, y: h * 0.04))
            roof.addLine(to: CGPoint(x: w * 0.78, y: h * 0.42 - h * 0.26))
            roof.addLine(to: CGPoint(x: w * 0.22, y: h * 0.42 - h * 0.26))
            roof.closeSubpath()
            context.fill(roof, with: .color(Theme.rgb(0x3F454C).opacity(0.85)))
        }
    }
}

// MARK: - Шаг 1: комнаты объекта

private struct HouseRoomsListStep: View {
    @ObservedObject var model: HouseFromRoomsModel
    var onAdd: () -> Void
    var onDemo: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.rooms.isEmpty {
                emptyCard
            } else {
                SectionHeader(String(format: "Комнаты: %lld".tr, model.included.count))
                ForEach(model.rooms) { room in
                    HouseRoomRow(room: room, included: !model.progress.excluded.contains(room.id),
                                 onToggle: { model.toggle(room.id) }, onLevel: { model.setLevel(room.id, $0) })
                }
                Button(action: onAdd) { SecondaryActionLabel(title: "Добавить комнату", icon: "plus") }
                    .buttonStyle(PremiumPressStyle())
                    .disabled(model.demo)
            }
        }
    }

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            MaketEmptyState(clip: "apartment", title: "Пока нет комнат", text: "Добавьте первую: сканом, по фото, по размерам или нарисуйте. Каждая займёт пару минут.",
                            button: "Добавить комнату", icon: "plus", action: onAdd)
            Button(action: onDemo) { SecondaryActionLabel(title: "Показать на примере", icon: "play.fill") }
                .buttonStyle(PremiumPressStyle())
        }
    }
}

private struct HouseRoomRow: View {
    let room: HouseAssembly.Room
    let included: Bool
    var onToggle: () -> Void
    var onLevel: (Int) -> Void

    var body: some View {
        HStack(spacing: 12) {
            HouseRoomThumb(outline: room.plan.outline)
                .frame(width: 52, height: 52)
                .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(room.name).font(.headline.weight(.heavy)).foregroundStyle(included ? Theme.ink : Theme.faint).lineLimit(2)
                Text(Units.area(room.area)).font(.subheadline.monospacedDigit()).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 6)
            Menu {
                ForEach(0..<4, id: \.self) { value in
                    Button { onLevel(value) } label: {
                        Label(String(format: "Этаж %lld".tr, value + 1), systemImage: value == room.level ? "checkmark" : "square.3.layers.3d")
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(String(format: "Этаж %lld".tr, room.level + 1)).font(.footnote.weight(.semibold))
                    Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.bold))
                }
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 12).frame(minHeight: 44)
                .quietPlate()
            }
            .disabled(!included)
            Toggle("", isOn: Binding(get: { included }, set: { _ in onToggle() }))
                .labelsHidden()
                .accessibilityLabel(Text(String(format: "В доме: %@".tr, room.name)))
        }
        .padding(12)
        .softCard(radius: 18)
        .opacity(included ? 1 : 0.7)
    }
}

/// Контур комнаты в квадрате.
private struct HouseRoomThumb: View {
    let outline: [PlanPoint]
    var body: some View {
        Canvas { context, size in
            let b = HouseAssembly.box(outline)
            let w = max(0.1, b.maxX - b.minX), h = max(0.1, b.maxY - b.minY)
            let scale = min((size.width - 10) / w, (size.height - 10) / h)
            let dx = (size.width - w * scale) / 2, dy = (size.height - h * scale) / 2
            var path = Path()
            for (i, p) in outline.enumerated() {
                let q = CGPoint(x: dx + (p.x - b.minX) * scale, y: dy + (p.y - b.minY) * scale)
                if i == 0 { path.move(to: q) } else { path.addLine(to: q) }
            }
            path.closeSubpath()
            context.fill(path, with: .color(Theme.fill.opacity(0.22)))
            context.stroke(path, with: .color(Theme.pick), lineWidth: 1.8)
        }
    }
}

// MARK: - Шаг 2: сборка на плане

private struct HouseRoomsAssembleStep: View {
    @ObservedObject var model: HouseFromRoomsModel
    @Binding var showHow: Bool
    @State private var askAgain = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // На самом крупном шрифте пояснение занимает пол‑экрана: страница прокручивается, а план не сжимается в полоску.
        if typeSize.isAccessibilitySize {
            ScrollView { stack.frame(minHeight: 720) }
        } else {
            stack
        }
    }

    private var stack: some View {
        VStack(spacing: 12) {
            HouseRoomsStepIntro(step: 2, showHow: $showHow, compact: true)
            if model.levels.count > 1 {
                PillSegmented(selection: Binding(get: { model.level }, set: { model.level = $0; model.selected = nil; model.refresh() }),
                              segments: model.levels.map { PillSegment(String(format: "Этаж %lld".tr, $0 + 1), value: $0) }, style: .neutral)
            }
            HouseAssemblyCanvas(model: model)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .frame(minHeight: 260)
                .softCard()
                .overlay(alignment: .topLeading) { status.padding(10) }
                .overlay(alignment: .bottomTrailing) { tools.padding(10) }
        }
        .padding(.horizontal, 16).padding(.bottom, 8)
    }

    private var status: some View {
        HStack(spacing: 6) {
            StatusTag(String(format: "Дверей совпало: %lld".tr, model.report.doors), kind: .success, icon: "door.left.hand.open")
            if !model.report.overlapping.isEmpty {
                StatusTag("Комнаты наложились", kind: .danger, icon: "exclamationmark.triangle.fill")
            } else if !model.loose.isEmpty {
                StatusTag(String(format: "Поставьте пальцем: %lld".tr, model.loose.count), kind: .warning, icon: "hand.draw")
            }
        }
    }

    /// Сборка — обычной кнопкой: жёлтая внизу ведёт дальше, и одним касанием расстановку человека не меняем.
    private var tools: some View {
        VStack(alignment: .trailing, spacing: 8) {
            if let id = model.selected {
                CircleGlassButton("rotate.right", label: "Повернуть на 90°", size: 48) { model.rotate(id) }
            }
            if model.before != nil {
                plate("Вернуть как было", "arrow.uturn.backward") { model.putBack() }
            }
            if model.working {
                HStack(spacing: 8) { ProgressView(); Text("Собираем…").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink) }
                    .padding(.horizontal, 14).frame(minHeight: 48).glassPanel(in: MaketPlate(), chip: true)
            } else if model.assembled, !model.loose.isEmpty {
                plate("Поставить новые", "wand.and.stars") { model.autoAssemble(keeping: true) }
            } else {
                plate(model.assembled ? "Собрать заново" : "Собрать дом", "wand.and.stars") {
                    if model.arranged { askAgain = true } else { model.autoAssemble() }
                }
            }
        }
        .confirmationDialog("Собрать заново? Ваша расстановка изменится.", isPresented: $askAgain, titleVisibility: .visible) {
            Button("Собрать заново") { model.autoAssemble() }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Её можно будет вернуть кнопкой «Вернуть как было».") }
    }

    private func plate(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Label(title.tr, systemImage: symbol).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                .padding(.horizontal, 14).frame(minHeight: 48).glassPanel(in: MaketPlate(), chip: true)
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
    }
}

/// План дома: комнаты этажа (перетаскиваются пальцем), этаж ниже — тенью, общие стены и совпавшие двери подсвечены.
private struct HouseAssemblyCanvas: View {
    @ObservedObject var model: HouseFromRoomsModel
    @State private var dragging: (id: UUID, start: PlanPlacement)?
    @State private var frozen: HouseRoomsFit?

    var body: some View {
        GeometryReader { geo in
            let fit = frozen ?? HouseRoomsFit(rooms: model.included, size: geo.size)
            Canvas { context, _ in draw(&context, fit) }
                .contentShape(Rectangle())
                .gesture(drag(fit))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("План дома"))
                .accessibilityValue(Text(String(format: "Комнат на этаже: %lld, дверей совпало: %lld".tr, floorRooms.count, model.report.doors)))
        }
        .padding(6)
    }

    private var floorRooms: [HouseAssembly.Room] { model.included.filter { $0.level == model.level } }

    private func drag(_ fit: HouseRoomsFit) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if dragging == nil {
                    let p = fit.plan(value.startLocation)
                    let hit = floorRooms.last { PlanMath.contains($0.outline, p) }
                    guard let hit else { return }
                    dragging = (hit.id, hit.pose)
                    frozen = fit
                    if model.selected != hit.id { Haptics.selection() }
                    model.selected = hit.id
                }
                guard let drag = dragging else { return }
                var pose = drag.start
                pose.x += Double(value.translation.width / fit.scale)
                pose.y += Double(value.translation.height / fit.scale)
                model.move(drag.id, to: pose)
            }
            .onEnded { value in
                let moved = hypot(value.translation.width, value.translation.height) > 4
                if let drag = dragging, moved { model.drop(drag.id) }
                if dragging == nil, !moved { model.selected = nil }
                dragging = nil
                frozen = nil
            }
    }

    private func path(_ points: [PlanPoint], _ fit: HouseRoomsFit) -> Path {
        var path = Path()
        for (i, p) in points.enumerated() {
            if i == 0 { path.move(to: fit.view(p)) } else { path.addLine(to: fit.view(p)) }
        }
        path.closeSubpath()
        return path
    }

    private func draw(_ context: inout GraphicsContext, _ fit: HouseRoomsFit) {
        // Этаж ниже — тенью.
        if let below = model.levels.last(where: { $0 < model.level }) {
            for room in model.included where room.level == below {
                context.stroke(path(room.outline, fit), with: .color(Theme.muted.opacity(0.45)), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
            }
        }
        let rooms = floorRooms
        for (index, room) in rooms.enumerated() {
            let palette = IconPalette.cycle(index)
            let shape = path(room.outline, fit)
            let overlapping = model.report.overlapping.contains(room.id)
            let selected = model.selected == room.id
            context.fill(shape, with: .color(overlapping ? Theme.danger.opacity(0.22) : palette.light.opacity(selected ? 0.5 : 0.32)))
            let loose = model.loose.contains(room.id)
            context.stroke(shape, with: .color(selected ? Theme.pick : (loose ? Theme.warning : palette.deep.opacity(0.85))),
                           style: StrokeStyle(lineWidth: selected ? 3 : 2, lineJoin: .round, dash: loose ? [6, 4] : []))
            for segment in room.plan.segments where segment.kind != .wall {
                var line = Path()
                line.move(to: fit.view(room.pose.apply(segment.start)))
                line.addLine(to: fit.view(room.pose.apply(segment.end)))
                let color: Color = segment.kind == .window ? Theme.sky : Theme.panel
                context.stroke(line, with: .color(color), lineWidth: segment.kind == .window ? 3 : 4)
            }
        }
        // Общие стены и совпавшие двери.
        for span in model.report.spans {
            var line = Path()
            line.move(to: fit.view(span.0))
            line.addLine(to: fit.view(span.1))
            context.stroke(line, with: .color(Theme.pick), style: StrokeStyle(lineWidth: 4, lineCap: .round))
        }
        for point in model.report.doorPoints {
            let c = fit.view(point)
            context.fill(Path(ellipseIn: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10)), with: .color(Theme.success))
        }
        // Подписи.
        // Подпись только если влезает в саму комнату: мелкие (санузел, кладовая) не налезают на соседей.
        for room in rooms {
            let center = fit.view(room.center)
            let points = room.outline.map { fit.view($0) }
            let xs = points.map(\.x), ys = points.map(\.y)
            let roomWidth = (xs.max() ?? center.x) - (xs.min() ?? center.x) - 6
            let roomHeight = (ys.max() ?? center.y) - (ys.min() ?? center.y) - 4
            let name = context.resolve(Text(room.name).font(.footnote.weight(.semibold)).foregroundColor(Theme.ink))
            let area = context.resolve(Text(Units.area(room.area)).font(.footnote.monospacedDigit()).foregroundColor(Theme.muted))
            let nameSize = name.measure(in: CGSize(width: 1000, height: 100))
            let areaSize = area.measure(in: CGSize(width: 1000, height: 100))
            let nameFits = nameSize.width <= roomWidth && nameSize.height <= roomHeight
            if nameFits && areaSize.width <= roomWidth && nameSize.height + areaSize.height + 2 <= roomHeight {
                context.draw(name, at: CGPoint(x: center.x, y: center.y - nameSize.height / 2 - 1))
                context.draw(area, at: CGPoint(x: center.x, y: center.y + areaSize.height / 2 + 1))
            } else if nameFits {
                context.draw(name, at: center)
            } else if areaSize.width <= roomWidth && areaSize.height <= roomHeight {
                context.draw(area, at: center)
            }
        }
    }
}

/// Метры плана ↔ точки экрана: все комнаты (всех этажей) вписаны с полями.
private struct HouseRoomsFit {
    let minX: Double
    let minY: Double
    let scale: CGFloat
    let dx: CGFloat
    let dy: CGFloat

    init(rooms: [HouseAssembly.Room], size: CGSize) {
        let b = HouseAssembly.box(rooms.flatMap(\.outline))
        let w = max(1, b.maxX - b.minX), h = max(1, b.maxY - b.minY)
        let pad: CGFloat = 28
        let s = max(4, min((size.width - 2 * pad) / w, (size.height - 2 * pad - 30) / h))
        minX = b.minX
        minY = b.minY
        scale = s
        dx = (size.width - CGFloat(w) * s) / 2
        dy = (size.height - CGFloat(h) * s) / 2 + 10
    }

    func view(_ p: PlanPoint) -> CGPoint { CGPoint(x: dx + CGFloat(p.x - minX) * scale, y: dy + CGFloat(p.y - minY) * scale) }
    func plan(_ q: CGPoint) -> PlanPoint { PlanPoint(x: Double((q.x - dx) / scale) + minX, y: Double((q.y - dy) / scale) + minY) }
}

// MARK: - Шаг 3: фасад

private struct HouseRoomsFacadeStep: View {
    @ObservedObject var model: HouseFromRoomsModel
    var onScan: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            scanCard
            roomsCard
            if let house = model.house {
                NavigationLink { HouseTwinEntry(result: house) } label: {
                    SecondaryActionLabel(title: "Посмотреть дом в 3D", icon: "cube.transparent")
                }
                .buttonStyle(PremiumPressStyle())
            }
        }
        .task { await model.loadScans() }
    }

    private var usingScan: Bool { model.progress.scanID != nil && model.scanResult != nil }

    private var scanCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                GradientIconTile("camera.viewfinder", palette: .amber, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Снять дом снаружи").font(.cardTitle).foregroundStyle(Theme.ink)
                    Text("Обойдите дом — стены, крыша и окна как на самом деле").font(.subheadline).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if usingScan { StatusTag("Выбран", kind: .success, icon: "checkmark") }
            }
            if model.scansLoading {
                ProgressView().frame(maxWidth: .infinity)
            }
            ForEach(model.scans) { scan in
                Button { model.align(scan) } label: { scanRow(scan) }
                    .buttonStyle(PremiumPressStyle())
            }
            if let fit = model.scanFit, usingScan {
                Text(String(format: "Совпадение с комнатами: %lld %% · стены ≈ %@".tr, Int((fit.match * 100).rounded()), Units.length(fit.wallThickness)))
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.success)
            }
            if HouseScanRecorder.canScanHouse {
                Button(action: onScan) { SecondaryActionLabel(title: model.scans.isEmpty ? "Начать скан дома" : "Снять ещё раз", icon: "viewfinder") }
                    .buttonStyle(PremiumPressStyle())
                    .disabled(model.demo)
                    // Обработки сканов на сервере нет — новый скан не предлагаем (готовые сканы выше остаются).
                    .aiFeature("houseScan")
            } else {
                MaketDisabledReason("Дом снаружи снимает iPhone Pro. Здесь фасад построим по комнатам — ниже.")
            }
        }
        .padding(16)
        .softCard()
    }

    private func scanRow(_ scan: HouseScanUploader.Remote) -> some View {
        HStack(spacing: 10) {
            Image(systemName: model.progress.scanID == scan.id ? "checkmark.circle.fill" : "house.lodge.fill")
                .foregroundStyle(model.progress.scanID == scan.id ? Theme.success : Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "Дом снаружи".tr + (scan.date.map { " · " + $0.formatted(.dateTime.day().month(.wide)) } ?? "")).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                if let area = scan.result?.footprintArea {
                    Text(String(format: "Пятно застройки %@".tr, Units.area(area))).font(.subheadline).foregroundStyle(Theme.muted)
                }
            }
            Spacer()
            Text((model.progress.scanID == scan.id ? "Совмещён" : "Совместить").tr).font(.footnote.weight(.bold)).foregroundStyle(Theme.accent)
        }
        .padding(12)
        .quietPlate(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var roomsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                GradientIconTile("square.3.layers.3d", palette: .green, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Построить по комнатам").font(.cardTitle).foregroundStyle(Theme.ink)
                    Text("Без скана: стены по контуру комнат, окна на своих местах").font(.subheadline).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if !usingScan, model.exterior != nil { StatusTag("Выбран", kind: .success, icon: "checkmark") }
            }
            if usingScan {
                Button { model.useRooms() } label: { SecondaryActionLabel(title: "Построить по комнатам", icon: "square.3.layers.3d") }
                    .buttonStyle(PremiumPressStyle())
            } else if let exterior = model.exterior {
                HouseFacadePreview(exterior: exterior, roof: exterior.roof(model.progress.roof, pitch: model.progress.pitch),
                                   facade: model.progress.facade)
                    .frame(height: 170)
                roofPicker
                materialPicker
                figures(exterior)
            } else if model.exteriorFailed {
                VStack(alignment: .leading, spacing: 8) {
                    InfoNote(text: "Не удалось построить фасад: отметьте хотя бы одну комнату с контуром.")
                    Button { model.buildExterior() } label: {
                        Label("Повторить", systemImage: "arrow.clockwise").font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                    }
                    .buttonStyle(.quiet)
                }
            } else {
                HStack(spacing: 10) { ProgressView(); Text("Строим фасад…").font(.subheadline).foregroundStyle(Theme.muted) }
            }
        }
        .padding(16)
        .softCard()
    }

    private var roofPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Крыша").font(.subheadline.weight(.heavy)).foregroundStyle(Theme.ink)
            PillSegmented(selection: Binding(get: { model.progress.roof }, set: { kind in
                model.changed { model.progress.roof = kind; model.progress.pitch = kind.defaultPitch }
            }), segments: HouseAssembly.RoofKind.allCases.map { PillSegment($0.title, value: $0) }, style: .neutral)
            HStack {
                Text("Уклон").font(.subheadline).foregroundStyle(Theme.muted)
                Slider(value: Binding(get: { model.progress.pitch }, set: { value in model.changed { model.progress.pitch = value } }), in: model.progress.roof.pitchRange, step: 1)
                    .tint(Theme.fill)
                Text("\(Int(model.progress.pitch))°").font(.footnote.monospacedDigit().weight(.semibold)).foregroundStyle(Theme.ink)
                    .frame(width: 36, alignment: .trailing)
            }
        }
    }

    private var materialPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Фасад").font(.subheadline.weight(.heavy)).foregroundStyle(Theme.ink)
            HouseChips(options: HouseAssembly.FacadeMaterial.allCases.map { ($0.rawValue, $0.title) }, selected: model.progress.facade.rawValue) { id in
                if let picked = HouseAssembly.FacadeMaterial(rawValue: id) { model.changed { model.progress.facade = picked }; model.saveFinish() }
            }
            Text("Кровля").font(.subheadline.weight(.heavy)).foregroundStyle(Theme.ink)
            HouseChips(options: HouseAssembly.RoofCovering.allCases.map { ($0.rawValue, $0.title) }, selected: model.progress.covering.rawValue) { id in
                if let picked = HouseAssembly.RoofCovering(rawValue: id) { model.changed { model.progress.covering = picked }; model.saveFinish() }
            }
            HStack {
                Text("Наружные стены").font(.subheadline).foregroundStyle(Theme.muted)
                Spacer()
                Stepper(value: Binding(get: { model.progress.options.exterior }, set: { value in
                    model.changed { model.progress.options.exterior = value }
                    model.buildExterior()
                }), in: 0.2...0.7, step: 0.05) {
                    Text(Units.length(model.progress.options.exterior)).font(.footnote.monospacedDigit().weight(.semibold)).foregroundStyle(Theme.ink)
                }
                .fixedSize()
            }
        }
    }

    private func figures(_ exterior: HouseAssembly.Exterior) -> some View {
        let roof = exterior.roof(model.progress.roof, pitch: model.progress.pitch)
        return LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
            figure("Пятно застройки", Units.area(exterior.footprintArea))
            figure("Фасад без проёмов", Units.area(exterior.facadeArea(roof)))
            figure("Кровля", Units.area(roof.area))
            figure("Окна и двери", "\(exterior.windows) + \(exterior.doors)")
        }
    }

    private func figure(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.tr).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
            Text(value).font(.headline.monospacedDigit()).foregroundStyle(Theme.ink)
                .contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// Фасад спереди (длинная сторона) и торец: стены, окна и двери с длинной стороны, крыша выбранного вида.
private struct HouseFacadePreview: View {
    let exterior: HouseAssembly.Exterior
    let roof: HouseAssembly.Roof
    let facade: HouseAssembly.FacadeMaterial

    var body: some View {
        Canvas { context, size in draw(&context, size) }
            .background(Theme.panelRaised,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .animation(.easeInOut(duration: 0.3), value: roof.ridge)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(String(format: "Фасад: %@, крыша %@".tr, facade.title.tr, roof.kind.title.tr.lowercased())))
    }

    /// Сторона контура с больше всего окнами (при равенстве — самая длинная).
    private var front: Int {
        let n = exterior.outer.count
        func length(_ i: Int) -> Double { exterior.outer[i].distance(to: exterior.outer[(i + 1) % n]) }
        return (0..<n).max { a, b in
            let ca = exterior.openings.filter { $0.wall == a }.count, cb = exterior.openings.filter { $0.wall == b }.count
            return (ca, length(a)) < (cb, length(b))
        } ?? 0
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize) {
        let n = exterior.outer.count
        guard n >= 3 else { return }
        let wall = front
        let frontLength = exterior.outer[wall].distance(to: exterior.outer[(wall + 1) % n])
        let total = frontLength + exterior.width + 4 * roof.overhang + 3
        let top = roof.ridge + 0.5
        let scale = min((size.width - 24) / total, (size.height - 24) / top)
        let ground = size.height - 14
        let wallColor = HouseRoomsColor.hex(facade.hex)
        let roofColor = Color(red: 0.24, green: 0.26, blue: 0.29)
        func y(_ meters: Double) -> CGFloat { ground - CGFloat(meters) * scale }
        // Земля.
        var groundLine = Path()
        groundLine.move(to: CGPoint(x: 8, y: ground))
        groundLine.addLine(to: CGPoint(x: size.width - 8, y: ground))
        context.stroke(groundLine, with: .color(Theme.muted.opacity(0.5)), lineWidth: 1.5)
        // Спереди.
        let x0 = 12 + CGFloat(roof.overhang) * scale
        let width = CGFloat(frontLength) * scale
        let face = CGRect(x: x0, y: y(exterior.eave), width: width, height: ground - y(exterior.eave))
        context.fill(Path(face), with: .color(wallColor))
        context.stroke(Path(face), with: .color(Theme.ink.opacity(0.45)), lineWidth: 1)
        // Длинная сторона вдоль конька? Тогда видим скат, иначе — фронтон.
        let edge = exterior.outer[(wall + 1) % n] - exterior.outer[wall]
        let ridgeAlong = abs(cos(atan2(edge.y, edge.x) - exterior.axis)) > 0.7
        context.fill(roofPath(x0: x0, width: width, along: ridgeAlong, y: y), with: .color(roofColor))
        // Проёмы уже отмерены от угла наружного контура (HouseAssembly.exterior) — как и сама стена на рисунке.
        for opening in exterior.openings where opening.wall == wall {
            let rect = CGRect(x: x0 + CGFloat(opening.along - opening.width / 2) * scale, y: y(opening.bottom + opening.height),
                              width: CGFloat(opening.width) * scale, height: CGFloat(opening.height) * scale)
            context.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(opening.isDoor ? Color(red: 0.42, green: 0.3, blue: 0.2) : Theme.sky.opacity(0.6)))
            context.stroke(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(Color.white.opacity(0.9)), lineWidth: 1)
        }
        // Торец.
        let sideWidth = CGFloat(exterior.width) * scale
        let sx = x0 + width + CGFloat(2 * roof.overhang + 1.5) * scale
        let side = CGRect(x: sx, y: y(exterior.eave), width: sideWidth, height: ground - y(exterior.eave))
        context.fill(Path(side), with: .color(wallColor.opacity(0.85)))
        context.stroke(Path(side), with: .color(Theme.ink.opacity(0.45)), lineWidth: 1)
        context.fill(roofPath(x0: sx, width: sideWidth, along: !ridgeAlong, y: y), with: .color(roofColor.opacity(0.92)))
    }

    /// Крыша над стеной: вдоль конька — скат (у вальмовой — трапеция), поперёк — фронтон (треугольник).
    private func roofPath(x0: CGFloat, width: CGFloat, along: Bool, y: (Double) -> CGFloat) -> Path {
        let eave = y(exterior.eave), ridge = y(roof.ridge)
        let hang: CGFloat = 6
        var path = Path()
        switch roof.kind {
        case .flat:
            path.addRect(CGRect(x: x0 - 2, y: ridge, width: width + 4, height: eave - ridge))
        case .gable:
            if along {
                path.move(to: CGPoint(x: x0 - hang, y: eave))
                path.addLine(to: CGPoint(x: x0 + width + hang, y: eave))
                path.addLine(to: CGPoint(x: x0 + width + hang, y: ridge))
                path.addLine(to: CGPoint(x: x0 - hang, y: ridge))
            } else {
                path.move(to: CGPoint(x: x0 - hang, y: eave))
                path.addLine(to: CGPoint(x: x0 + width + hang, y: eave))
                path.addLine(to: CGPoint(x: x0 + width / 2, y: ridge))
            }
        case .hip:
            let inset = along ? min(width / 2, (eave - ridge) / CGFloat(max(0.2, tan(roof.pitch * .pi / 180)))) : width / 2
            path.move(to: CGPoint(x: x0 - hang, y: eave))
            path.addLine(to: CGPoint(x: x0 + width + hang, y: eave))
            path.addLine(to: CGPoint(x: x0 + width - inset, y: ridge))
            path.addLine(to: CGPoint(x: x0 + inset, y: ridge))
        }
        path.closeSubpath()
        return path
    }
}

enum HouseRoomsColor {
    /// «#RRGGBB» → цвет.
    static func hex(_ value: String) -> Color {
        let clean = value.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard clean.count == 6, let number = UInt32(clean, radix: 16) else { return Theme.panelRaised }
        return Color(red: Double((number >> 16) & 0xFF) / 255, green: Double((number >> 8) & 0xFF) / 255, blue: Double(number & 0xFF) / 255)
    }
}

// MARK: - Шаг 4: в студию

private struct HouseRoomsStudioStep: View {
    @ObservedObject var model: HouseFromRoomsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    KickerLabel("Ваш дом", icon: "house.fill")
                    if model.demo { DemoBadge() }
                }
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    stat("Комнат", "\(model.included.count)", icon: "square.split.2x2")
                    stat("Этажей", "\(max(1, model.levels.count))", icon: "square.3.layers.3d")
                    stat("Площадь комнат", Units.area(model.included.reduce(0) { $0 + $1.area }), icon: "ruler")
                    stat("Пятно застройки", model.exterior.map { Units.area($0.footprintArea) } ?? "—", icon: "house")
                }
                Text(model.progress.scanID != nil ? "Снаружи — скан с улицы, совмещённый с комнатами.".tr : String(format: "Снаружи — по комнатам: крыша %@, фасад — %@.".tr, model.progress.roof.title.tr.lowercased(), model.progress.facade.title.tr.lowercased()))
                    .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .softCard()
            VStack(alignment: .leading, spacing: 10) {
                Text("Что дальше").font(.cardTitle).foregroundStyle(Theme.ink)
                row("square.3.layers.3d", "План всего дома по этажам — правка стен, дверей и окон")
                row("cube.transparent", "Внутри: мебель, отделка и свет — комната за комнатой")
                row("house", "Снаружи: фасад, кровля, окна, участок и солнце по часам")
                row("rublesign", "Смета и закупка по всему дому")
            }
            .padding(16)
            .softCard()
        }
    }

    private func stat(_ title: String, _ value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: icon).font(.footnote.weight(.bold)).foregroundStyle(Theme.accent)
            Text(value).font(.metric).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.7)
            Text(title.tr).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func row(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).frame(width: 22)
            Text(text.tr).font(.subheadline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Подсказка «соберите дом» для Главной и объекта

/// Небольшая карточка: «Отсканировано комнат: 3 → соберите дом» (или следующий шаг мастера). Сама открывает мастер,
/// крестик прячет её для этого объекта. Нет двух комнат — ничего не показывает.
struct HouseFromRoomsNudge: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage("houseRoomsNudgeHidden") private var hidden = ""
    @Environment(\.openPlace) private var open

    private var objectID: UUID { store.activeProjectID ?? AppStore.looseWorkID }

    private var message: (title: String, subtitle: String)? {
        let count = store.floorPlans.count
        guard count >= 2, !hidden.contains(objectID.uuidString) else { return nil }
        let progress = HouseFromRoomsStore.progress(objectID)
        if progress.done.contains(4) { return nil }
        if progress.done.contains(2) { return ("Дом собран — постройте фасад", "Крыша, окна и отделка — по комнатам или по скану с улицы") }
        return (String(format: "Комнат: %lld — соберите дом".tr, count), "Комнаты встанут по стенам и дверям, потом — фасад и крыша")
    }

    var body: some View {
        if let message {
            Button { Haptics.tap(); open(.houseFromRooms) } label: {
                HStack(spacing: 12) {
                    GradientIconTile("square.on.square.dashed", palette: .violet, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(message.title.tr).font(.cardTitleSmall).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                        Text(message.subtitle.tr).font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Theme.faint)
                }
                .padding(14)
                .padding(.trailing, 18)
                .softCard(radius: 20)
            }
            .buttonStyle(PremiumCardPressStyle())
            .overlay(alignment: .topTrailing) {
                Button {
                    withAnimation(.snappy) { hidden += objectID.uuidString + ";" }
                } label: {
                    Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(Theme.faint)
                        .frame(width: 36, height: 36).contentShape(Rectangle())
                        .tapArea(4)
                }
                .accessibilityLabel(Text("Скрыть"))
            }
        }
    }
}
