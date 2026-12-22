import SwiftUI
import QuickLook
import SceneKit
import UniformTypeIdentifiers

// MARK: - «Цифровой двойник дома»: 3D‑конструктор, солнце и тени, панели, энергоаудит, ведомость, чертежи

/// Правки обмера руками: окна и двери, убранные человеком (ошибка обмера или проём заложен). Хранится на iPhone.
enum TwinEdits {
    static func key(_ twin: HouseTwin) -> String {
        "\(Int((twin.worldOrigin.x * 100).rounded()))_\(Int((twin.worldOrigin.z * 100).rounded()))_\(twin.polygon.count)"
    }
    static func removedOpenings(_ key: String) -> Set<Int> {
        Set((UserDefaults.standard.array(forKey: "twin.removedOpenings." + key) as? [Int]) ?? [])
    }
    static func setRemoved(_ ids: Set<Int>, key: String) {
        UserDefaults.standard.set(Array(ids).sorted(), forKey: "twin.removedOpenings." + key)
    }
    /// Двойник без убранных окон и дверей: стена там сплошная, площади и ведомость — без них.
    static func applied(_ twin: HouseTwin) -> HouseTwin {
        var edited = twin
        let removed = removedOpenings(key(twin))
        edited.openings.removeAll { removed.contains($0.id) }
        return edited
    }
}

struct HouseTwinEntry: View {
    let result: HouseResult
    var initialTab: HouseTwinView.Tab = .model
    @State private var revision = 0
    var body: some View {
        if let twin = HouseTwin.from(result).map(TwinEdits.applied) {
            HouseTwinView(twin: twin, look: Self.look(result), initialTab: initialTab) { revision += 1 }
                .id(revision)
        } else {
            ContentUnavailableView("Мало данных для модели", systemImage: "house.lodge", description: Text("Макет без контура стен — доснимите дом со всех сторон."))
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

struct HouseTwinView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case model, takeoff, energy, drawings
        var id: String { rawValue }
        var title: String { switch self { case .model: "3D"; case .takeoff: "Ведомость"; case .energy: "Энергия"; case .drawings: "Чертежи" } }
        var icon: String {
            switch self {
            case .model: return "cube"
            case .takeoff: return "list.bullet.clipboard"
            case .energy: return "bolt.fill"
            case .drawings: return "pencil.and.ruler"
            }
        }
        /// Что делает вкладка — одной строкой под переключателем.
        var what: String {
            switch self {
            case .model: return "Конструктор: меняйте фасад, кровлю и окна, ставьте предметы на участок, смотрите тени по часам."
            case .takeoff: return "Список материалов по размерам вашего дома — с количеством и ценами."
            case .energy: return "Теплопотери дома и выработка солнечных панелей на вашей крыше."
            case .drawings: return "План, фасады и план кровли в PDF со штампом."
            }
        }
        /// Зачем это в жизни.
        var why: String {
            switch self {
            case .model: return "Зачем: выбрать отделку до покупки и показать дом семье или подрядчику."
            case .takeoff: return "Зачем: знать, сколько купить, и сравнить цены подрядчиков."
            case .energy: return "Зачем: понять, что утеплить в первую очередь и окупятся ли панели."
            case .drawings: return "Зачем: отдать строителям, приложить к согласованию или к объявлению о продаже."
            }
        }
    }

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let twin: HouseTwin
    @StateObject private var scene: TwinSceneController
    /// Платные задачи дома живут дольше экрана (свернули — рисуют дальше): по плашке задач видно, что рендер этого дома
    /// уже идёт, и второй такой же не запускается.
    @ObservedObject private var taskCenter = TaskCenter.shared
    @State private var tab: Tab = .model
    // Солнце.
    @State private var day = Calendar.current.startOfDay(for: Date())
    @State private var hour = Double(Calendar.current.component(.hour, from: Date())) + 0.5
    // Ведомость.
    @State private var withFence = false
    @State private var prices: MarketEstimate?
    @State private var pricing = false
    @State private var priceError: String?
    // Энергия и солнце.
    @State private var energy = EnergyInputs()
    @State private var pvgis: [Int: (yield: Double, monthly: [Double])] = [:]
    @State private var pvgisLoading = false
    @State private var pvgisError: String?
    @State private var systemPricePerKW = 75_000.0
    // Файлы.
    @State private var shareFile: SharedFile?
    @State private var arURL: URL?
    @State private var housePhotos: HousePhotoCover?
    @State private var houseProgress: (done: Int, total: Int)?
    @State private var confirmHousePhotos = false
    @State private var houseNote: String?
    @State private var live360Progress: (done: Int, total: Int)?
    // Своя 3D‑модель на участок (беседка, бассейн, машина…) из файла
    @State private var showModelFiles = false
    @State private var importingModel: ModelImportDraft?
    @State private var confirmLive360 = false
    /// Ошибка добавления своей 3D‑модели — показываем рядом с кнопкой «Добавить на участок».
    @State private var plotNote: String?
    /// Формулы теплотехники — под «Подробнее», чтобы не пугать цифрами.
    @State private var heatDetails = false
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

    /// Окно или дверь убраны/возвращены — двойник пересобирается.
    var onEdited: () -> Void = {}

    @MainActor init(twin: HouseTwin, look: TwinLook, initialTab: Tab = .model, onEdited: @escaping () -> Void = {}) {
        self.twin = twin
        self.onEdited = onEdited
        let key = "\(Int((twin.worldOrigin.x * 100).rounded()))_\(Int((twin.worldOrigin.z * 100).rounded()))_\(twin.polygon.count)"
        _scene = StateObject(wrappedValue: TwinSceneController(twin: twin, look: look, stateKey: key, keepsLook: true))
        _tab = State(initialValue: initialTab)
    }

    private var latitude: Double { twin.latitude ?? store.userRegion?.latitude ?? 55.75 }
    private var longitude: Double { twin.longitude ?? store.userRegion?.longitude ?? 37.62 }
    private var russia: Bool { AppLanguage.isRussian }
    private var parcelPerimeter: Double? {
        guard let parcel = ParcelStore.load(store.activeProjectID), !parcel.isEmpty else { return nil }
        let pts = GeoMath.local(parcel.outline, origin: parcel.centroid)
        var sum = 0.0
        for i in pts.indices {
            let a = pts[i], b = pts[(i + 1) % pts.count]
            let dx = b.x - a.x, dy = b.y - a.y
            sum += (dx * dx + dy * dy).squareRoot()
        }
        return sum
    }

    /// Вкладки для переключателя с пояснением: подпись целиком (значок над словом), под ним — что делает вкладка.
    private var tabModes: [MaketChoice<Tab>] {
        Tab.allCases.map { MaketChoice(id: $0, symbol: $0.icon, title: $0.title, detail: $0.what) }
    }

    @ViewBuilder private var tabContent: some View {
        switch tab {
        case .model: modelTab
        case .takeoff: takeoffTab
        case .energy: energyTab
        case .drawings: drawingsTab
        }
    }

    /// Зачем открытая вкладка в жизни (что она делает — уже под переключателем).
    private var tabNote: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: tab.icon).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(tab.why.tr).font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 18)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var twinNotes: some View {
        if !twin.notes.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(twin.notes, id: \.self) { Label($0.tr, systemImage: "info.circle").font(.caption2).foregroundStyle(Theme.muted) }
            }
        }
    }

    /// Страница: модель, вкладки и содержимое вкладки. Сменили вкладку — её начало подъезжает к верху экрана.
    private var page: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    hero.id("hero").appearStagger(index: 0)
                    // Четыре вкладки целиком: значок над словом, без обрезанных «Вед…», и строка «что делает» под ними.
                    MaketModeSwitch(tabModes, selection: $tab)
                        .id("tabs").appearStagger(index: 1)
                    tabNote
                    tabContent
                        .id(tab)
                        .transition(.opacity.combined(with: .offset(y: 12)))
                        .appearStagger(index: 2)
                    twinNotes
                }
                .padding(16)
                .readableWidth()
            }
            .animation(.spring(response: 0.42, dampingFraction: 0.88), value: tab)
            .onChange(of: tab) { _, newTab in
                let target = newTab == .model ? "hero" : "tabs"
                withAnimation(.snappy) { proxy.scrollTo(target, anchor: .top) }
            }
        }
    }

    var body: some View {
        page
        .screenBackground(mesh: false)
        .hidesFloatingTabBar()
        .navigationTitle("Цифровой двойник").navigationBarTitleDisplayMode(.inline)
        .featureIntro(.houseTwin)
        .onChange(of: pricesKey, initial: true) { _, _ in loadPrices() }
        .sheet(item: $shareFile) { file in ActivityShareSheet(items: [file.url]) }
        .quickLookPreview($arURL)
        .fullScreenCover(item: $housePhotos) { cover in PhotoTourScreen(frames: cover.frames, map: nil, title: "Дом".tr) }
        .confirmationDialog(housePhotosQuestion, isPresented: $confirmHousePhotos, titleVisibility: .visible) {
            if let draft = currentDraft {
                Button("Перерисовать неточные кадры") { Task { await makeHousePhotos() } }
                let frames = draft.images.compactMap { $0.map { PhotoTourFrame(image: $0) } }
                if !frames.isEmpty { Button("Смотреть как есть") { housePhotos = HousePhotoCover(frames: frames) } }
            } else {
                Button("Сделать фотореализм") { Task { await makeHousePhotos() } }
            }
            Button("Отмена", role: .cancel) {}
        } message: { Text("ИИ превратит три ракурса вашего дома с выбранной отделкой в фотореалистичные кадры на закате.") }
        .confirmationDialog(live360Question, isPresented: $confirmLive360, titleVisibility: .visible) {
            if live360Partial {
                Button(String(format: "Дорисовать ракурсы: %lld".tr, live360TodoCount)) { Task { await makeLive360() } }
                if let first = scene.live360Points().first(where: { scene.live360Cubes[$0.id] != nil }) {
                    Button("Смотреть готовые ракурсы") { Task { await scene.showLive360(first.id) } }
                }
            } else {
                Button("Сделать фото 360°") { Task { await makeLive360() } }
            }
            Button("Отмена", role: .cancel) {}
        } message: { Text("ИИ нарисует ваш дом с этой отделкой фотореалистично из пяти точек — со всех сторон и сверху, на все 360° — строго по 3D‑модели дома; iPhone проверяет каждый кадр по линиям модели. В каждой точке можно осмотреться вокруг: ничего не гнётся и не растягивается. Оплата один раз.") }
        .overlay {
            if let p = live360Progress {
                VStack(spacing: 14) {
                    ProgressView(value: Double(p.done), total: Double(max(1, p.total))).tint(Theme.mint).frame(width: 220)
                    Text(String(format: "Рисуем дом в 360°: %lld из %lld".tr, p.done, p.total)).font(.headline).foregroundStyle(.white).monospacedDigit()
                    Text("iPhone снимает точные кадры дома из пяти точек по 3D‑модели, ИИ рисует каждый, iPhone сверяет геометрию — несколько минут. Можно свернуть: готовые точки сохранятся.")
                        .font(.footnote).foregroundStyle(.white.opacity(0.85)).multilineTextAlignment(.center).padding(.horizontal, 30)
                    MinimizeTaskButton { dismiss() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(red: 0.03, green: 0.07, blue: 0.1).opacity(0.82)).ignoresSafeArea()
            }
        }
        .overlay {
            if let p = houseProgress {
                VStack(spacing: 14) {
                    ProgressView(value: Double(p.done), total: Double(max(1, p.total))).tint(Theme.mint).frame(width: 220)
                    Text(String(format: "Рисуем дом: %lld из %lld".tr, p.done, p.total)).font(.headline).foregroundStyle(.white).monospacedDigit()
                    Text("ИИ рисует три ракурса дома на закате — обычно 1–2 минуты. Можно свернуть: кадры сохранятся.")
                        .font(.footnote).foregroundStyle(.white.opacity(0.85)).multilineTextAlignment(.center).padding(.horizontal, 30)
                    MinimizeTaskButton { dismiss() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(red: 0.03, green: 0.07, blue: 0.1).opacity(0.82)).ignoresSafeArea()
            }
        }
        .onAppear {
            loadLive360()
            restoreHouseDraft()
            energy.city = store.projectCity
            energy.latitude = latitude
            systemPricePerKW = russia ? 75_000 : 2_800
            if !russia { energy.gasPrice = 0.45; energy.electricityPrice = 0.17 }
            // Ночью дом не разглядеть — открываем на 13:00 того же дня.
            if TwinSun.position(date: Date(), latitude: latitude, longitude: longitude).elevation < 5 { hour = 13 }
            updateSun()
        }
        // Рендер 360° этого дома, запущенный с прошлого открытия экрана, закончился — готовые точки сразу у модели.
        // Кадры дома, начатые с прошлого открытия экрана, дорисовались — черновик с диска, «Перерисовать» только неточные.
        .onChange(of: taskRunning(housePhotosTaskID)) { _, running in
            if !running { restoreHouseDraft(force: true) }
        }
        .onChange(of: live360RunningElsewhere) { _, running in
            if !running { Task { await reloadLive360() } }
        }
    }

    // MARK: Шапка — модель всегда наверху

    /// Над моделью: точки съёмки 360° («Ракурс 1…5») — касание показывает точку или переходит в неё;
    /// «Выйти из 360°» — обратно к 3D вокруг дома. Старый рендер — с предложением обновить до точного.
    private var live360Chips: some View {
        VStack(alignment: .leading, spacing: 8) {
            if scene.live360Legacy, !live360Busy {
                Button { confirmLive360 = true } label: {
                    Label("Старый рендер 360° — обновите до точного", systemImage: "arrow.triangle.2.circlepath")
                        .font(.caption.weight(.semibold)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 12).padding(.vertical, 7).glassSurface(in: Capsule(), interactive: true)
                }
                .buttonStyle(.plain)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if scene.live360Current != nil {
                        Button { Haptics.tap(); withAnimation(.snappy) { scene.exitLive360() } } label: {
                            Label("Выйти из 360°", systemImage: "cube").font(.caption.weight(.bold)).foregroundStyle(Theme.onAccent)
                                .padding(.horizontal, 12).padding(.vertical, 8).background(Theme.accentGradient, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    if live360Partial, !live360Busy {
                        Button { Haptics.tap(); confirmLive360 = true } label: {
                            Label(String(format: "Дорисовать ракурсы: %lld".tr, live360TodoCount), systemImage: "wand.and.stars")
                                .font(.caption.weight(.semibold)).foregroundStyle(Theme.ink)
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .glassSurface(in: Capsule(), interactive: true)
                        }
                        .buttonStyle(.plain)
                    }
                    ForEach(scene.live360Points().filter { scene.live360Cubes[$0.id] != nil }, id: \.id) { point in
                        let on = scene.live360Current == point.id
                        Button { Haptics.tap(); Task { await scene.showLive360(point.id) } } label: {
                            Label(point.title, systemImage: on ? "dot.circle.viewfinder" : "camera.viewfinder")
                                .font(.caption.weight(.semibold)).foregroundStyle(Theme.ink)
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .glassSurface(in: Capsule(), interactive: true)
                                .overlay(Capsule().strokeBorder(on ? Theme.gold : .clear, lineWidth: 1.5))
                        }
                        .buttonStyle(.plain)
                        .disabled(scene.live360Hopping)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(2)
            }
            .disabled(live360Progress != nil)
        }
    }

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            TwinSceneView(controller: scene)
                .frame(height: 360)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
                .shadow(color: Theme.raisedShadowTight, radius: 4, y: 2)
                .shadow(color: Theme.raisedShadow, radius: 20, y: 18)
            HStack(spacing: 6) {
                Image(systemName: "hand.draw")
                // Когда справа стоит переключатель «3D / Рендер 360°», подпись убираем — иначе они наезжают друг на друга.
                if scene.live360Current != nil { Text("Ведите пальцем — осмотритесь вокруг") } else if !scene.live360Ready { Text("Крутите и приближайте пальцами") }
            }
            .font(.caption2.weight(.semibold)).foregroundStyle(Theme.ink)
            .padding(.horizontal, 12).padding(.vertical, 7).glassSurface(in: Capsule()).padding(12)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Крутите и приближайте пальцами"))
        }
        .overlay(alignment: .top) {
            if scene.movingObject != nil {
                HStack {
                    Label("Ведите пальцем по земле — предмет переедет", systemImage: "hand.point.up.left.fill").font(.caption.weight(.semibold))
                    Spacer()
                    Button("Готово") { scene.movingObject = nil }.font(.caption.weight(.bold))
                }
                .foregroundStyle(Theme.onAccent).padding(12).background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: Theme.accent.opacity(0.3), radius: 12, y: 6).padding(10)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .overlay(alignment: .bottom) {
            if scene.live360Ready { live360Chips.padding(.horizontal, 12).padding(.bottom, 52) }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: scene.movingObject != nil)
        .overlay(alignment: .topLeading) {
            if scene.movingObject == nil { HeroTag(title: "Цифровой двойник").padding(12).allowsHitTesting(false) }
        }
        .overlay(alignment: .topTrailing) {
            Menu {
                Button { if let url = scene.usdz(scale: 0.02) { arURL = url } } label: { Label("Дом на столе (1:50)", systemImage: "cube") }
                Button { if let url = scene.usdz(scale: 1) { arURL = url } } label: { Label("В натуральную величину", systemImage: "arkit") }
                Divider()
                Button { if let url = scene.usdz(scale: 1) { shareFile = SharedFile(url: url) } } label: { Label("Выгрузить USDZ — Blender, AR", systemImage: "square.and.arrow.up") }
                Button { if let url = scene.glb() { shareFile = SharedFile(url: url); store.track("twin_export_glb") } } label: { Label("Выгрузить GLB — Blender, Unity, Sketchfab", systemImage: "cube") }
            } label: {
                Label("AR", systemImage: "arkit").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                    .padding(.horizontal, 14).padding(.vertical, 10).glassSurface(in: Capsule(), interactive: true)
            }
            .padding(12)
        }
    }

    // MARK: 3D и солнце

    /// Вкладка «3D» по шагам: отделка → солнце и участок → фотореализм. В конце — переход к ведомости.
    private var modelTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            FeatureGuideCard(.houseTwin)
            groupHeader(1, "Отделка дома", "Фасад, кровля и рамы — дом наверху меняется сразу.")
            finishCards
            groupHeader(2, "Солнце и участок", "Тени по часам, рельеф, предметы вокруг дома и панели на крыше.")
            sunCard
            surroundingsCard
            panelsCard
            groupHeader(3, "Фотореализм от ИИ", "Отделка выбрана — получите дом как на снимке архитектора.")
            photorealCards
            dimensionsCard
            nextTab("Дальше: ведомость материалов", .takeoff)
        }
    }

    /// Заголовок шага внутри вкладки: номер, что это и одна строка «зачем».
    private func groupHeader(_ step: Int, _ title: String, _ hint: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(step)").font(.subheadline.weight(.heavy)).foregroundStyle(Theme.onAccent)
                .frame(width: 26, height: 26).background(Theme.accentGradient, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title.tr).font(.headline).foregroundStyle(Theme.ink)
                Text(hint.tr).font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 6)
        .accessibilityElement(children: .combine)
    }

    /// «Дальше» в конце вкладки: человек идёт по вкладкам по порядку и ничего не пропускает.
    private func nextTab(_ title: String, _ target: Tab) -> some View {
        Button {
            Haptics.tap()
            withAnimation(.snappy) { tab = target }
        } label: {
            SecondaryActionLabel(title: title, icon: "arrow.right")
        }
        .buttonStyle(PremiumPressStyle())
    }

    @ViewBuilder private var finishCards: some View {
        card("ФАСАД") {
            chips(TwinFacade.allCases.map { ($0.rawValue, $0.title) }, selected: scene.look.facade.rawValue) { scene.look.facade = TwinFacade(rawValue: $0) ?? .plaster }
            swatches(TwinLook.wallColors.map(\.1), selected: scene.look.wallColor) { scene.look.wallColor = $0 }
        }
        card("КРОВЛЯ") {
            chips(TwinCovering.allCases.map { ($0.rawValue, $0.title) }, selected: scene.look.covering.rawValue) { scene.look.covering = TwinCovering(rawValue: $0) ?? .metaltile }
            swatches(TwinLook.roofColors.map(\.1), selected: scene.look.roofColor) { scene.look.roofColor = $0 }
            Text(TwinLook.roofColors[scene.look.roofColor].0).font(.caption2).foregroundStyle(Theme.muted)
        }
        card("ОКНА") {
            swatches(TwinLook.frameColors.map(\.1), selected: scene.look.frameColor) { scene.look.frameColor = $0 }
            Text("Окна и двери — на своих местах из скана: \(twin.openings.filter { !$0.isDoor }.count) окон, \(twin.openings.filter(\.isDoor).count) дверей.")
                .font(.caption).foregroundStyle(Theme.muted)
            openingsEditor
        }
    }

    private var panelsCard: some View {
        card("СОЛНЕЧНЫЕ ПАНЕЛИ") {
            let plan = SolarPlanner.plan(twin)
            let panels = plan.facets.reduce(0) { $0 + $1.panels }
            Toggle(isOn: $scene.showPanels) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Показать панели на крыше").font(.subheadline.weight(.semibold))
                    Text("\(panels) панелей по 430 Вт · \(HouseTakeoff.fmt(plan.facets.reduce(0) { $0 + $1.kWp }, 1)) кВт").font(.caption).foregroundStyle(Theme.muted)
                }
            }
            .tint(Theme.orange)
            Button { withAnimation(.snappy) { tab = .energy } } label: { Text("Сколько они дадут и когда окупятся →").font(.caption.weight(.semibold)) }
        }
    }

    // MARK: Платный фотореализм: кадры и живой рендер 360°

    @ViewBuilder private var photorealCards: some View {
        let photosReady = PhotoTourStore.exists(houseKey)
        let photosPrice: String = currentDraft != nil || !photosReady ? housePhotosPrice : "Готово — смотреть бесплатно".tr
        // Цена видна, пока есть что (до)рисовать: только за недостающие и неточные ракурсы.
        let livePrice: String? = scene.live360Ready && !scene.live360Legacy && !live360Partial ? nil : live360Price
        // Кадры или 360° этого дома уже рисуются (экран сворачивали и открыли снова) — вместо кнопки ход задачи.
        if houseProgress == nil, taskRunning(housePhotosTaskID) {
            TaskProgressBar(id: housePhotosTaskID)
        } else {
            Button { openHousePhotos() } label: {
                promoCard(icon: "sparkles", title: "Фотореалистичный дом",
                          text: "Ваш дом с этой отделкой — как рендер архитектора, на закате. Кадры и видео 4K.", price: photosPrice)
            }
            .buttonStyle(PremiumCardPressStyle())
            // Фото дома и 360° снимают одну сцену и ставят ей солнце: одновременно — свет одного съехал бы в другом.
            .disabled(houseProgress != nil || live360Progress != nil)
        }
        if live360Progress == nil, taskRunning(house360TaskID) {
            TaskProgressBar(id: house360TaskID)
        } else {
            Button { openLive360() } label: {
                promoCard(icon: "cube.transparent", title: "Фото 360° дома", text: live360Text, price: livePrice)
            }
            .buttonStyle(PremiumCardPressStyle())
            .disabled(live360Progress != nil || houseProgress != nil)
        }
        if let houseNote { Text(houseNote.tr).font(.caption).foregroundStyle(Theme.danger) }
    }

    private var live360Text: String {
        if live360Partial {
            let total = scene.live360Points().count
            return String(format: "Готово ракурсов: %lld из %lld. Нажмите — дорисуем недостающие и перерисуем неточные, готовые заново не оплачиваются.".tr,
                          total - live360TodoCount, total)
        }
        return scene.live360Ready && !scene.live360Legacy
            ? "Готово — выберите ракурс над моделью и осмотритесь вокруг: фотореализм из каждой точки, строго по 3D."
            : "Дом со всех сторон и сверху: пять точек, из каждой — фотореализм на все 360° строго по 3D‑модели. Ничего не гнётся."
    }

    private func openLive360() {
        Haptics.tap()
        if scene.live360Ready, !scene.live360Legacy, !live360Partial, let first = scene.live360Points().first(where: { scene.live360Cubes[$0.id] != nil }) {
            Task { await scene.showLive360(first.id) }
        } else {
            confirmLive360 = true
        }
    }

    /// Карточка платного действия: что получится и сколько стоит — цена видна до нажатия.
    private func promoCard(icon: String, title: String, text: String, price: String?) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return HStack(spacing: 14) {
            GradientIconTile(icon, palette: icon == "sparkles" ? .violet : .teal, size: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text(title.tr).font(.cardTitle).foregroundStyle(.white)
                Text(text.tr).font(.caption).foregroundStyle(.white.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
                if let price {
                    Text(price).font(.caption2.weight(.bold)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 9).padding(.vertical, 4).background(Color.white.opacity(0.92), in: Capsule()).padding(.top, 3)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.white.opacity(0.8))
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.heroGradient, in: shape)
        .overlay(shape.strokeBorder(Theme.goldHairline, lineWidth: 1))
        .shadow(color: Theme.raisedShadow, radius: 18, y: 12)
    }

    private var sunCard: some View {
        card("СОЛНЦЕ И ТЕНИ") {
            let days: [(String, Int, Int)] = [("21 мар", 3, 21), ("21 июн", 6, 21), ("21 сен", 9, 21), ("21 дек", 12, 21)]
            HStack(spacing: 6) {
                ForEach(days, id: \.0) { item in
                    Button { day = date(month: item.1, day: item.2); updateSun() } label: {
                        Text(item.0.tr).font(.caption.weight(.semibold)).padding(.horizontal, 9).padding(.vertical, 6).tapArea(8, .vertical)
                            .background(sameDay(item.1, item.2) ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.panelRaised), in: Capsule())
                            .foregroundStyle(sameDay(item.1, item.2) ? Theme.onAccent : Theme.ink)
                    }
                }
                Button { day = Calendar.current.startOfDay(for: Date()); hour = Double(Calendar.current.component(.hour, from: Date())) + Double(Calendar.current.component(.minute, from: Date())) / 60; updateSun() } label: {
                    Text("Сейчас").font(.caption.weight(.semibold)).padding(.horizontal, 9).padding(.vertical, 6).tapArea(8, .vertical).background(Theme.accentTint, in: Capsule())
                }
            }
            HStack {
                Image(systemName: "sunrise.fill").symbolRenderingMode(.multicolor).foregroundStyle(.orange)
                Slider(value: $hour, in: 4...22, step: 0.25).tint(Theme.accent).onChange(of: hour) { _, _ in updateSun() }
                Image(systemName: "sunset.fill").symbolRenderingMode(.multicolor).foregroundStyle(.orange)
            }
            let s = scene.sun
            Text(s.elevation > 0
                 ? "\(timeText) · солнце \(TwinMath.compass(s.azimuth).tr), \(Int(s.elevation.rounded()))° над горизонтом"
                 : "\(timeText) · солнце за горизонтом")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                .contentTransition(.numericText())
            let light = TwinSun.daylight(on: day, latitude: latitude, longitude: longitude)
            if let rise = light.sunrise, let set = light.sunset {
                Text("Восход \(rise.formatted(date: .omitted, time: .shortened)) · закат \(set.formatted(date: .omitted, time: .shortened)) · световой день \(dayLength(rise, set))")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
            Text("Тени — по настоящему положению дома (компас при обходе) и солнца над вашим участком. Смотрите, где будет тень на террасе, грядках или машине в нужный час.")
                .font(.caption2).foregroundStyle(Theme.muted)
        }
    }

    // MARK: Вокруг дома: рельеф и предметы

    @ViewBuilder private var surroundingsCard: some View {
        card("ВОКРУГ ДОМА") {
            if let st = twin.terrainStats, (st.cells ?? 0) > 12 {
                grid([("Перепад высот", Units.length(st.range ?? 0)), ("Уклон участка", "\(HouseTakeoff.fmt(st.slopePct ?? 0, 1)) %"),
                      ("Вода стекает на", TwinMath.compass(st.fallAzimuthDeg ?? 0).tr), ("Выровнять 3 м вокруг", "−\(HouseTakeoff.fmt(st.cutM3 ?? 0, 1)) / +\(HouseTakeoff.fmt(st.fillM3 ?? 0, 1)) " + "м³".tr)])
                if st.towardHouse == true {
                    Label("Земля понижается к дому — вода пойдёт к стенам. Нужен дренаж или отмостка с уклоном от дома.", systemImage: "drop.triangle.fill")
                        .font(.caption).foregroundStyle(Theme.danger)
                }
                Text("Рельеф — по скану дома: зелёная поверхность на 3D повторяет вашу землю. Объём грунта и дренаж — на вкладке «Ведомость».")
                    .font(.caption2).foregroundStyle(Theme.muted)
            }
            if twin.surroundingObjects.isEmpty {
                Text(twin.terrainStats == nil
                     ? "Новые макеты показывают рельеф и всё вокруг: машины, деревья, людей. В конце обхода пройдите ещё раз, наклонив телефон к земле в 2–3 м от стен."
                     : "Рядом с домом предметов не найдено.")
                    .font(.caption).foregroundStyle(Theme.muted)
            } else {
                ForEach(twin.surroundingObjects) { o in objectRow(o) }
                HStack {
                    Text("Люди в кадре спрятаны сами. Деревья дают тени — их видно на крыше и панелях.").font(.caption2).foregroundStyle(Theme.muted)
                    Spacer()
                    Button("Как было") { scene.resetObjects() }.font(.caption.weight(.semibold))
                }
            }
            // Участок своими руками: деревья, дорожки, бассейн, беседка — двигаются пальцем по земле.
            if !scene.userObjects.isEmpty {
                Text("НА УЧАСТКЕ — ВЫ ДОБАВИЛИ").font(.caption2.weight(.bold)).tracking(1).foregroundStyle(Theme.muted).padding(.top, 4)
                ForEach(scene.userObjects) { o in userObjectRow(o) }
            }
            Menu {
                ForEach(TwinSceneController.plotKinds, id: \.kind) { item in
                    Button { scene.addUserObject(item.kind); Haptics.tap() } label: { Label(item.title.tr, systemImage: item.icon) }
                }
                Section("Мои 3D‑модели") {
                    Button { showModelFiles = true } label: { Label("Своя 3D‑модель из файла", systemImage: "cube.transparent") }
                    ForEach(ImportedModels.all().prefix(8)) { meta in
                        Button { scene.addUserModel(meta); Haptics.tap() } label: { Label(meta.name, systemImage: "cube") }
                    }
                }
            } label: {
                SecondaryActionLabel(title: "Добавить на участок", icon: "plus")
            }
            .buttonStyle(PremiumPressStyle())
            .fileImporter(isPresented: $showModelFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result else { return }
                do {
                    switch try ImportedModels.read(urls) {
                    case .model(let url):
                        plotNote = nil
                        importingModel = ModelImportDraft(url: url)
                    case .image: plotNote = "Для участка нужна 3D‑модель: USDZ, GLB, glTF, OBJ, STL или PLY."
                    }
                } catch {
                    plotNote = error.localizedDescription
                }
            }
            .sheet(item: $importingModel) { draft in
                NavigationStack { ModelImportSheet(url: draft.url) { meta in importingModel = nil; scene.addUserModel(meta) } }
            }
            if let plotNote { Text(plotNote.tr).font(.caption).foregroundStyle(Theme.danger) }
        }
    }

    private func userObjectRow(_ o: TwinObject) -> some View {
        let info = TwinSceneController.plotKinds.first { $0.kind == o.kind }
        let modelName = o.asset.flatMap { ImportedModels.meta($0)?.name }
        return HStack(spacing: 10) {
            Image(systemName: modelName != nil ? "cube" : info?.icon ?? "shippingbox.fill").font(.body).foregroundStyle(Theme.orange).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(modelName ?? (info?.title ?? "Предмет").tr).font(.subheadline.weight(.semibold))
                Text("\(HouseTakeoff.fmt(o.length, 1)) × \(HouseTakeoff.fmt(o.width, 1)) м").font(.caption2).foregroundStyle(Theme.muted)
            }
            Spacer()
            Button { scene.movingObject = scene.movingObject == o.id ? nil : o.id } label: {
                Image(systemName: "arrow.up.and.down.and.arrow.left.and.right").font(.subheadline.weight(.semibold))
                    .foregroundStyle(scene.movingObject == o.id ? Theme.onAccent : Theme.orange)
                    .frame(width: 36, height: 36).background(scene.movingObject == o.id ? Theme.orange : Theme.accentTint, in: Circle()).tapArea(4)
            }
            .accessibilityLabel("Передвинуть")
            Button { scene.removeUserObject(o.id); Haptics.tap() } label: {
                Image(systemName: "trash").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger)
                    .frame(width: 36, height: 36).background(Theme.panelRaised, in: Circle()).tapArea(4)
            }
            .accessibilityLabel("Убрать")
        }
    }

    /// Убрать лишнее окно или дверь (обмер ошибся или проём заложен) — стена станет сплошной; вернуть — одной кнопкой.
    @ViewBuilder private var openingsEditor: some View {
        let key = TwinEdits.key(twin)
        let removed = TwinEdits.removedOpenings(key)
        DisclosureGroup {
            VStack(spacing: 6) {
                ForEach(twin.openings) { o in
                    HStack(spacing: 10) {
                        Image(systemName: o.isDoor ? "door.left.hand.closed" : "window.vertical.closed").foregroundStyle(Theme.orange).frame(width: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text((o.isDoor ? "Дверь" : "Окно").tr).font(.subheadline.weight(.semibold))
                            Text(String(format: "Стена %lld · %@ × %@ м".tr, o.wall + 1, HouseTakeoff.fmt(o.width, 2), HouseTakeoff.fmt(o.height, 2)))
                                .font(.caption2).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        Button {
                            var set = removed
                            set.insert(o.id)
                            TwinEdits.setRemoved(set, key: key)
                            Haptics.tap()
                            onEdited()
                        } label: {
                            Image(systemName: "trash").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger)
                                .frame(width: 36, height: 36).background(Theme.panelRaised, in: Circle()).tapArea(4)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Убрать")
                    }
                }
                if !removed.isEmpty {
                    Button {
                        TwinEdits.setRemoved([], key: key)
                        Haptics.tap()
                        onEdited()
                    } label: {
                        Label(String(format: "Вернуть убранные (%lld)".tr, removed.count), systemImage: "arrow.uturn.backward").font(.caption.weight(.semibold))
                    }
                }
            }
            .padding(.top, 6)
        } label: {
            Text("Убрать лишнее окно или дверь").font(.caption.weight(.semibold)).foregroundStyle(Theme.ink)
        }
        .tint(Theme.orange)
    }

    private func objectRow(_ o: TwinObject) -> some View {
        let st = scene.state(of: o.id)
        let kind = st.kind ?? o.kind
        let info = TwinObject.kinds.first { $0.0 == kind } ?? ("object", "Предмет", "shippingbox.fill")
        return HStack(spacing: 10) {
            Image(systemName: info.2).font(.body).foregroundStyle(st.hidden ? Theme.muted : Theme.orange).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Menu {
                    ForEach(TwinObject.kinds, id: \.0) { k in Button { scene.setKind(o.id, k.0) } label: { Label(k.1.tr, systemImage: k.2) } }
                } label: {
                    HStack(spacing: 3) { Text(info.1.tr).font(.subheadline.weight(.semibold)); Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)) }
                        .foregroundStyle(st.hidden ? Theme.muted : Theme.ink)
                }
                Text(String(format: "%@ × %@ × %@ м".tr, HouseTakeoff.fmt(o.length, 1), HouseTakeoff.fmt(o.width, 1), HouseTakeoff.fmt(o.height, 1))
                     + (st.dx != 0 || st.dz != 0 ? " · передвинут".tr : ""))
                    .font(.caption2).foregroundStyle(Theme.muted)
            }
            Spacer()
            Button { scene.movingObject = scene.movingObject == o.id ? nil : o.id } label: {
                Image(systemName: "arrow.up.and.down.and.arrow.left.and.right").font(.subheadline.weight(.semibold))
                    .foregroundStyle(scene.movingObject == o.id ? Theme.onAccent : Theme.orange)
                    .frame(width: 36, height: 36).background(scene.movingObject == o.id ? Theme.orange : Theme.accentTint, in: Circle()).tapArea(4)
            }
            .disabled(st.hidden)
            .accessibilityLabel("Передвинуть")
            Button { scene.setHidden(o.id, !st.hidden); Haptics.tap() } label: {
                Image(systemName: st.hidden ? "eye.slash" : "eye").font(.subheadline.weight(.semibold)).foregroundStyle(st.hidden ? Theme.muted : Theme.orange)
                    .frame(width: 36, height: 36).background(Theme.panelRaised, in: Circle()).tapArea(4)
            }
            .accessibilityLabel(st.hidden ? "Показать" : "Убрать")
        }
    }

    private var dimensionsCard: some View {
        card("МОДЕЛЬ") {
            let area = { (value: Double) in String(format: "%@ м²".tr, HouseTakeoff.fmt(value, 1)) }
            let length = { (value: Double, digits: Int) in String(format: "%@ м".tr, HouseTakeoff.fmt(value, digits)) }
            grid([("Пятно застройки", area(twin.footprintArea)), ("Периметр", length(twin.perimeter, 1)),
                  ("Карниз", length(twin.eave, 2)), ("Конёк", length(twin.ridge, 2)),
                  ("Уклон", "\(HouseTakeoff.fmt(twin.pitchDeg, 1))°"), ("Кровля", area(twin.roofArea)),
                  ("Фасады без проёмов", area(twin.wallNet)),
                  ("Этажей", twin.attic ? String(format: "%lld + мансарда".tr, twin.floors) : "\(twin.floors)")])
        }
    }

    private var timeText: String {
        let h = Int(hour), mm = Int((hour - Double(h)) * 60)
        return day.formatted(.dateTime.day().month(.wide)) + String(format: ", %02d:%02d", h, mm)
    }
    private func dayLength(_ a: Date, _ b: Date) -> String {
        let minutes = Int(b.timeIntervalSince(a) / 60)
        return String(format: "%lld ч %lld мин".tr, minutes / 60, minutes % 60)
    }
    private func date(month: Int, day d: Int) -> Date {
        var c = Calendar.current.dateComponents([.year], from: Date()); c.month = month; c.day = d
        return Calendar.current.date(from: c) ?? Date()
    }
    private func sameDay(_ month: Int, _ d: Int) -> Bool {
        let c = Calendar.current.dateComponents([.month, .day], from: day)
        return c.month == month && c.day == d
    }
    private func updateSun() { scene.setSun(day.addingTimeInterval(hour * 3600)) }

    // MARK: Фотореализм дома

    /// Вернуться к этому дому с плашки задач (экран свернули, рендер дорисовался): готовое подхватывается из сохранённого.
    private var reopen: @MainActor () -> Void {
        let twin = twin, look = scene.look
        return { TaskCenter.shared.presented = .house(twin: twin, look: look) }
    }

    private var houseKey: String {
        let l = scene.look
        return "house-\(Int(twin.size * 100))-\(Int(twin.eave * 100))-\(l.facade.rawValue)-\(l.wallColor)-\(l.covering.rawValue)-\(l.roofColor)-\(l.frameColor)"
    }

    /// Задачи на плашке: кадры дома и рендер 360° с этой отделкой (те же id, что у `LiveProgress.start` ниже).
    private var housePhotosTaskID: String { "housephotos-" + houseKey }
    private var house360TaskID: String { "house360-" + live360Key }

    private func taskRunning(_ id: String) -> Bool { taskCenter.running.contains { $0.id == id } }

    /// Рендер 360° этого дома идёт: здесь или запущен с прошлого открытия экрана (его ход — на плашке задач).
    private var live360Busy: Bool { live360Progress != nil || taskRunning(house360TaskID) }

    /// Рендер 360° этого дома идёт не здесь, а с прошлого открытия экрана.
    private var live360RunningElsewhere: Bool { live360Progress == nil && taskRunning(house360TaskID) }

    /// Неточные кадры дома с этой отделкой (последний запуск), если они есть.
    private var currentDraft: HouseDraft? {
        guard let houseDraft, houseDraft.key == houseKey, !houseDraft.redraw.isEmpty else { return nil }
        return houseDraft
    }

    /// Сколько кадров нарисует следующий запуск: все ракурсы или только неточные.
    private var housePhotosCount: Int { currentDraft?.redraw.count ?? DemoContent.houseAngles.count }

    /// Наибольшее, что спишут кадры дома: кадры и запас проверочных перерисовок конвейера.
    private var housePhotosCredits: Int? {
        guard BillingCenter.shared.me?.enabled == true else { return nil }
        return GeometryLockedRender.credits(frames: housePhotosCount)
    }

    /// Цена кадров дома — на карточке, до нажатия (как у живого рендера 360°).
    private var housePhotosPrice: String {
        let count = housePhotosCount
        if currentDraft != nil {
            guard let credits = housePhotosCredits else { return String(format: "Перерисовать кадров: %lld".tr, count) }
            return String(format: "Перерисовать кадров: %lld · %lld кредитов".tr, count, credits)
        }
        guard let credits = housePhotosCredits else {
            return String(format: "ИИ · %lld кадра · оплата один раз".tr, count)
        }
        return String(format: "ИИ · %lld кадра · %lld кредитов".tr, count, credits)
    }

    private var housePhotosQuestion: String {
        let count = housePhotosCount
        if currentDraft != nil {
            guard let credits = housePhotosCredits else { return String(format: "Перерисовать кадров: %lld".tr, count) }
            return String(format: "Перерисовать кадров: %lld · %lld кредитов".tr, count, credits)
        }
        guard let credits = housePhotosCredits else {
            return String(format: "Фотореализм: %lld кадра".tr, count)
        }
        return String(format: "Фотореализм: %lld кадра — %lld кредитов".tr, count, credits)
    }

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

    private var live360Price: String {
        let points = scene.live360Ready && !scene.live360Legacy ? live360TodoCount : scene.live360Points().count
        // Каждая точка — 6 граней куба по 2K с запасом на проверочные повторы (цена — всё вместе, до нажатия).
        guard let credits = Live360V2.price(points: points), BillingCenter.shared.me?.enabled == true else {
            return String(format: "ИИ · %lld ракурсов 360° · оплата один раз".tr, points)
        }
        return String(format: "ИИ · %lld ракурсов 360°".tr, points) + " · " + CreditsText.estimate(approx: Live360V2.approx(points: points), max: credits)
    }

    private var live360Question: String { "Фото 360°".tr + " · " + live360Price }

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
        defer { live360Progress = nil; updateSun() }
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
            scene.setSun(DemoContent.goldenHour)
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
                        guard let sketches = await Live360V2.captureSketches(point, scene: scene.scene, rig: rig, hidden: [compass],
                                                                             size: Live360V2.captureSize) else {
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
                        String(format: "Таких ракурсов: %lld — нажмите «Дорисовать ракурсы», перерисуем только их.".tr, exactPoints)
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
        updateSun()
        if let first = points.first(where: { cubes[$0.id] != nil }) { await scene.showLive360(first.id) }
        if live360TodoCount == 0 {
            store.registerMeaningfulAction()
            Haptics.success()
        }
    }

    /// Черновик кадров дома с диска (`HouseDraftStore`): экран закрыли во время рендера или приложение перезапустили —
    /// готовые оплаченные кадры не теряются, «Фотореалистичный дом» дорисует только недостающие.
    private func restoreHouseDraft(force: Bool = false) {
        let key = houseKey
        guard force || houseDraft?.key != key else { return }
        Task {
            let saved = await Task.detached(priority: .userInitiated) { HouseDraftStore.load(key) }.value
            guard key == houseKey else { return }
            if let saved { houseDraft = HouseDraft(key: key, images: saved.images, exact: saved.exact) } else if force { houseDraft = nil }
        }
    }

    private func openHousePhotos() {
        if currentDraft != nil {
            confirmHousePhotos = true
        } else if let cached = PhotoTourStore.load(houseKey) {
            housePhotos = HousePhotoCover(frames: cached)
        } else {
            confirmHousePhotos = true
        }
    }

    /// Три ракурса в золотой час из 3D двойника → точные проходы (кадр, линии, глубина, классы) → общий геометрически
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
        defer { houseProgress = nil; updateSun() }
        scene.exitLive360()
        let shooter = SCNNode()
        shooter.camera = (scene.cameraNode.camera?.copy() as? SCNCamera) ?? SCNCamera()
        scene.scene.rootNode.addChildNode(shooter)
        defer { shooter.removeFromParentNode() }
        let rig = SketchRig(scene: scene.scene, device: device)
        // Ракурсы снимаются по очереди (одна сцена), рисуются — все сразу: по одному было втрое дольше.
        var sketches: [(index: Int, sketch: SketchPasses)] = []
        for index in todo {
            scene.setSun(DemoContent.goldenHour)
            scene.frameHouse(shooter, angle: angles[index])
            // Кадры SceneKit снимаются до первого ожидания (солнце и камера — этого ракурса), разбор — вне главного потока.
            if let passes = await LockedShots.captureAsync(rig: rig, scene: scene.scene, from: shooter, size: CGSize(width: 2048, height: 1536),
                                                           interior: false, hidden: [scene.compass]) {
                sketches.append((index, passes))
            }
        }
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
        LiveProgress.shared.start(liveID, kind: "walk", title: "Фотореализм дома".tr, symbol: "photo.fill",
                                  stage: String(format: "Готово кадров: %lld из %lld".tr, 0, sketches.count), expected: 60, open: reopen)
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
            PhotoTourStore.save(frames, key: key)
            houseDraft = nil
            Task.detached(priority: .utility) { HouseDraftStore.remove(key) }
        } else {
            houseDraft = frames.isEmpty ? nil : HouseDraft(key: key, images: images, exact: exactFrames)
        }
        if let failure {
            houseNote = failure
        } else if exact > 0 {
            houseNote = GeometryLockedRender.fallbackNote.tr + " " + "Нажмите «Фотореалистичный дом» — перерисуем только эти кадры.".tr
        }
        LiveProgress.shared.finish(liveID, stage: frames.isEmpty ? (failure ?? "Не получилось нарисовать кадры.".tr)
                                       : (exact > 0 ? GeometryLockedRender.fallbackNote.tr : "Кадры дома готовы".tr),
                                   failed: !complete, action: "Открыть".tr)
        if frames.isEmpty { return }
        if complete { Haptics.success() } else { Haptics.warning() }
        housePhotos = HousePhotoCover(frames: frames)
    }

    // MARK: Ведомость для мастеров

    private var takeoffLines: [TakeoffLine] {
        HouseTakeoff.lines(twin, covering: scene.look.covering, facade: scene.look.facade, parcelPerimeter: withFence ? parcelPerimeter : nil)
    }

    private var takeoffTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            card("МАТЕРИАЛЫ") {
                chips(TwinCovering.allCases.map { ($0.rawValue, $0.title) }, selected: scene.look.covering.rawValue) { scene.look.covering = TwinCovering(rawValue: $0) ?? .metaltile }
                chips(TwinFacade.allCases.map { ($0.rawValue, $0.title) }, selected: scene.look.facade.rawValue) { scene.look.facade = TwinFacade(rawValue: $0) ?? .plaster }
                if let p = parcelPerimeter {
                    Toggle("Забор по границе участка (\(HouseTakeoff.fmt(p, 0)) м)", isOn: $withFence).font(.subheadline).tint(Theme.orange)
                }
                Text("Посчитано по размерам макета дома: листы по длине ската, планки по длинам конька и карнизов, водосток по карнизам, сайдинг за вычетом окон.")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
            let lines = takeoffLines
            let sections = lines.reduce(into: [String]()) { if !$0.contains($1.section) { $0.append($1.section) } }
            ForEach(sections, id: \.self) { section in
                card(section.tr.uppercased()) {
                    ForEach(lines.filter { $0.section == section }) { line in
                        if line.unit.isEmpty {
                            Label(line.note { $0.tr }, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Theme.gold)
                        } else {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(line.name { $0.tr }).font(.subheadline.weight(.semibold))
                                    Spacer(minLength: 8)
                                    Text("\(HouseTakeoff.fmt(line.quantity, line.quantity < 20 ? 1 : 0)) \(line.unit.tr)").font(.subheadline.weight(.bold).monospacedDigit())
                                }
                                Text(line.note { $0.tr }).font(.caption2).foregroundStyle(Theme.muted)
                            }
                            if line.id != lines.filter({ $0.section == section }).last?.id { Divider() }
                        }
                    }
                }
            }
            if let prices { priceCard(prices) } else {
                PrimaryButton(title: pricing ? "Ищем цены…" : "Цены в вашем городе — со ссылками", icon: "rublesign.circle") { Task { await findPrices() } }
                    .disabled(pricing)
                PaidNote(kind: "priceEstimate25", items: 25)
            }
            if let priceError { Label(priceError.tr, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.danger) }
            let look = scene.look
            TenderStartButton(title: String(format: "Кровля и фасад · %@".tr, store.projectDisplayName),
                              about: String(format: "Дом %@ м² по макету дома: кровля «%@» %@ м², уклон %@°; фасад «%@» %@ м².".tr,
                                            HouseTakeoff.fmt(twin.footprintArea, 0), look.covering.title.tr, HouseTakeoff.fmt(twin.roofArea, 0),
                                            HouseTakeoff.fmt(twin.pitchDeg, 0), look.facade.title.tr, HouseTakeoff.fmt(twin.wallNet, 0))) {
                HouseTakeoff.works(twin, covering: scene.look.covering, facade: scene.look.facade).map { TenderLineDraft(name: $0.name, unit: $0.unit, quantity: $0.quantity) }
            }
            ShareLink(item: HouseTakeoff.text(lines, title: String(format: "Ведомость материалов · %@".tr, store.projectDisplayName)) { $0.tr } + priceText) {
                SecondaryActionLabel(title: prices == nil ? "Отправить ведомость мастеру" : "Отправить ведомость с ценами", icon: "square.and.arrow.up")
            }
            .buttonStyle(PremiumPressStyle())
            nextTab("Дальше: теплопотери и солнце", .energy)
        }
    }

    private var priceText: String {
        guard let prices else { return "\n\n" + Brand.shareFooter }
        let total = prices.items.reduce(0) { $0 + $1.total }
        let rows = prices.items.map { item in
            "• " + item.name.tr + ": " + (item.hasPrice ? CalculationEngine.money(item.total) : "нет цены".tr) + (item.sources?.first.map { " — " + $0.url } ?? "")
        }
        return "\n\n" + String(format: "ЦЕНЫ · %@".tr, prices.city) + "\n" + rows.joined(separator: "\n")
            + "\n" + String(format: "Итого: %@".tr, CalculationEngine.money(total)) + "\n\n" + Brand.shareFooter
    }

    private func priceCard(_ estimate: MarketEstimate) -> some View {
        let total = estimate.items.reduce(0) { $0 + $1.total }
        return card(String(format: "ЦЕНЫ · %@".tr, estimate.city.uppercased())) {
            Text(CalculationEngine.money(total)).font(.system(.title2, design: .default, weight: .bold)).monospacedDigit()
            VariantsRow(low: estimate.items.reduce(0) { $0 + $1.totalLow }, typical: total, high: estimate.items.reduce(0) { $0 + $1.totalHigh })
            ForEach(estimate.items) { row in
                HStack { Text(row.name.tr).font(.footnote); Spacer(); Text(row.hasPrice ? CalculationEngine.money(row.total) : "—").font(.footnote.weight(.semibold).monospacedDigit()) }
                PriceSourceLinks(sources: row.sources ?? [], hasPrice: row.hasPrice)
            }
        }
    }

    /// Найденные цены — на эти материалы, проёмы и город: другая отделка — другие цены.
    private var pricesKey: String {
        let look = scene.look
        let size = "\(Int((twin.worldOrigin.x * 100).rounded()))_\(Int((twin.worldOrigin.z * 100).rounded()))_\(twin.polygon.count)_\(twin.openings.count)"
        return ["twinPrices", size, look.covering.rawValue, look.facade.rawValue, withFence ? "fence" : "house", store.projectCity].joined(separator: ".")
    }

    /// Оплаченные цены — из памяти iPhone, чтобы не платить за них второй раз.
    private func loadPrices() {
        prices = UserDefaults.standard.data(forKey: pricesKey).flatMap { try? JSONDecoder().decode(MarketEstimate.self, from: $0) }
    }

    private func findPrices() async {
        guard let base = AIServerConfig.marketURL else { priceError = "Поиск цен работает через сервер приложения."; return }
        pricing = true; priceError = nil
        defer { pricing = false }
        let key = pricesKey
        let items = takeoffLines.filter { !$0.unit.isEmpty && !$0.name.hasPrefix("Площадь") && !$0.name.hasPrefix("Стены без") && !$0.name.hasSuffix(": всего") }
            .prefix(25).map { MarketEstimateRequestItem(name: $0.name, kind: "material", unit: $0.unit, quantity: ($0.quantity * 10).rounded() / 10) }
        do {
            let found = try await ServerAIClient(base: base).priceEstimate(city: store.projectCity, items: Array(items))
            // Пока искали, отделку могли сменить: показываем только цены на нынешние материалы.
            if key == pricesKey { prices = found }
            if let data = try? JSONEncoder().encode(found) { UserDefaults.standard.set(data, forKey: key) }
            Haptics.success()
        }
        catch { priceError = error.localizedDescription }
    }

    // MARK: Энергия: отопление и солнце

    private var energyTab: some View {
        let report = EnergyAudit.report(twin, energy)
        return VStack(alignment: .leading, spacing: 14) {
            card("ИЗ ЧЕГО ДОМ") {
                Picker("Стены", selection: $energy.walls) { ForEach(TwinWallKind.allCases) { Text($0.title.tr).tag($0) } }.pickerStyle(.menu)
                Stepper("Утеплитель фасада: \(Int(energy.wallInsulationMM)) мм", value: $energy.wallInsulationMM, in: 0...200, step: 50)
                Stepper("Утеплитель чердака: \(Int(energy.atticInsulationMM)) мм", value: $energy.atticInsulationMM, in: 0...400, step: 50)
                Picker("Окна", selection: $energy.windows) { ForEach(TwinWindowKind.allCases) { Text($0.title.tr).tag($0) } }.pickerStyle(.menu)
                Toggle("Пол утеплён", isOn: $energy.floorInsulated).tint(Theme.orange)
                Picker("Отопление", selection: $energy.gas) { Text("Газ").tag(true); Text("Электричество").tag(false) }.pickerStyle(.segmented)
                HStack {
                    Text(energy.gas ? (russia ? "Газ, ₽ за м³" : "Gas, $ per m³") : (russia ? "Свет, ₽ за кВт·ч" : "Power, $ per kWh")).font(.subheadline).foregroundStyle(Theme.muted)
                    Spacer()
                    TextField("", value: energy.gas ? $energy.gasPrice : $energy.electricityPrice, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80)
                }
            }
            .font(.subheadline)
            card("ОТОПЛЕНИЕ") {
                Text(money(report.fuelCost) + " " + "в год".tr).font(.system(.title, design: .default, weight: .bold)).monospacedDigit()
                Text("≈ \(HouseTakeoff.fmt(report.heatKWh, 0)) кВт·ч тепла · \(HouseTakeoff.fmt(report.perSquareMeter, 0)) кВт·ч на м² · класс \(energyClass(report.perSquareMeter))")
                    .font(.caption).foregroundStyle(Theme.muted)
                let total = max(1, report.heatKWh)
                ForEach(report.elements) { e in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(e.title.tr).font(.footnote.weight(.semibold))
                            if !e.ok { Text("ниже нормы СП 50").font(.caption2.weight(.bold)).foregroundStyle(Theme.danger) }
                            Spacer()
                            Text("\(Int(e.kWh / total * 100)) %").font(.footnote.monospacedDigit())
                        }
                        ProgressView(value: e.kWh / total).tint(e.ok ? Theme.orange : Theme.danger)
                        if heatDetails {
                            Text("R = \(HouseTakeoff.fmt(e.r, 2)) при норме \(HouseTakeoff.fmt(e.required, 2)) м²·°C/Вт · \(HouseTakeoff.fmt(e.area, 0)) м²").font(.caption2).foregroundStyle(Theme.muted)
                        }
                    }
                }
                HStack { Text("Вентиляция и щели").font(.footnote.weight(.semibold)); Spacer(); Text("\(Int(report.ventilationKWh / total * 100)) %").font(.footnote.monospacedDigit()) }
                // Формулы и нормы — по кнопке: сначала человек видит деньги и доли, цифры теплотехники — кому нужно.
                if heatDetails {
                    Text("Градусо‑сутки \(Int(report.gsop)) (СП 131.13330, \(energy.city.isEmpty ? "по широте".tr : energy.city)). Расчёт ориентировочный — по наружным размерам из макета дома.")
                        .font(.caption2).foregroundStyle(Theme.muted)
                } else {
                    Text("Расчёт ориентировочный — по наружным размерам из макета дома.")
                        .font(.caption2).foregroundStyle(Theme.muted)
                }
                heatDetailsButton
            }
            if !report.upgrades.isEmpty {
                card("ЧТО УТЕПЛИТЬ — ВЫГОДНЕЕ ВСЕГО") {
                    ForEach(report.upgrades) { u in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(u.title.tr).font(.subheadline.weight(.semibold))
                            Text("экономия \(money(u.savingPerYear)) в год · стоит ≈ \(money(u.cost)) · окупится за \(u.paybackYears.isFinite ? HouseTakeoff.fmt(u.paybackYears, 1) : "—") лет")
                                .font(.caption).foregroundStyle(u.paybackYears < 8 ? Theme.success : Theme.muted)
                        }
                    }
                }
            }
            solarCard
            nextTab("Дальше: чертежи в PDF", .drawings)
        }
    }

    private var heatDetailsButton: some View {
        let title: String = heatDetails ? "Свернуть" : "Подробнее о расчёте"
        let icon: String = heatDetails ? "chevron.up" : "chevron.down"
        return Button {
            withAnimation(.snappy) { heatDetails.toggle() }
        } label: {
            Label(title.tr, systemImage: icon).font(.caption.weight(.semibold))
        }
    }

    private var solarCard: some View {
        let plan = SolarPlanner.plan(twin)
        let usable = plan.facets.filter(\.suitable)
        let annual = usable.reduce(0) { $0 + $1.kWp * (pvgis[$1.facet.id]?.yield ?? $1.yieldPerKWp) }
        let kWp = usable.reduce(0) { $0 + $1.kWp }
        let tariff = energy.electricityPrice
        let saving = annual * tariff
        let cost = kWp * systemPricePerKW
        let monthly: [Double] = (0..<12).map { m in usable.reduce(0) { $0 + (pvgis[$1.facet.id]?.monthly[safe: m] ?? 0) * $1.kWp } }
        return card("СОЛНЕЧНАЯ СТАНЦИЯ НА ВАШЕЙ КРЫШЕ") {
            Text("\(usable.reduce(0) { $0 + $1.panels }) панелей · \(HouseTakeoff.fmt(kWp, 1)) кВт").font(.headline)
            Text("≈ \(HouseTakeoff.fmt(annual, 0)) кВт·ч в год · экономия ≈ \(money(saving)) в год").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.success)
            Text("Станция ≈ \(money(cost)) · окупится за \(saving > 0 ? HouseTakeoff.fmt(cost / saving, 1) : "—") лет").font(.caption).foregroundStyle(Theme.muted)
            if monthly.contains(where: { $0 > 0 }) {
                let top = max(1, monthly.max() ?? 1)
                HStack(alignment: .bottom, spacing: 4) {
                    ForEach(0..<12, id: \.self) { m in
                        VStack(spacing: 2) {
                            RoundedRectangle(cornerRadius: 3).fill(Theme.gold).frame(height: CGFloat(monthly[m] / top) * 70)
                            Text(Calendar.current.veryShortMonthSymbols[m]).font(.system(size: 9)).foregroundStyle(Theme.muted)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 90)
                Text("По месяцам — данные PVGIS (спутниковая база солнечной радиации ЕС).").font(.caption2).foregroundStyle(Theme.muted)
            }
            ForEach(plan.facets) { f in
                HStack {
                    Text("Скат: \(f.facet.direction.tr), \(Int(f.facet.pitchDeg.rounded()))°").font(.caption)
                    Spacer()
                    Text(f.suitable ? String(format: "%lld шт".tr, f.panels) : (f.reason ?? "").tr).font(.caption.weight(.semibold)).foregroundStyle(f.suitable ? Theme.ink : Theme.muted)
                }
            }
            if pvgis.isEmpty {
                Button { Task { await loadPVGIS(plan) } } label: {
                    SecondaryActionLabel(title: pvgisLoading ? "Считаем по спутниковым данным…" : "Точный расчёт по данным PVGIS", icon: "sun.max.fill")
                }
                .buttonStyle(PremiumPressStyle()).disabled(pvgisLoading)
                Text("Сейчас — оценка по широте. PVGIS учтёт облачность вашего места и тени рельефа; бесплатно.").font(.caption2).foregroundStyle(Theme.muted)
            }
            if let pvgisError { Text(pvgisError).font(.caption).foregroundStyle(Theme.danger) }
            HStack {
                Text(russia ? "Цена станции, ₽ за кВт" : "System price, $ per kW").font(.caption).foregroundStyle(Theme.muted)
                Spacer()
                TextField("", value: $systemPricePerKW, format: .number).keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 90).font(.caption)
            }
            if russia { Text("Излишки можно продавать в сеть по закону о микрогенерации (до 15 кВт).").font(.caption2).foregroundStyle(Theme.muted) }
        }
    }

    private func loadPVGIS(_ plan: (facets: [SolarFacetPlan], placements: [SolarPanelPlacement])) async {
        guard let base = AIServerConfig.marketURL else { pvgisError = "Нет связи с сервером."; return }
        let facets = plan.facets.filter(\.suitable)
        guard !facets.isEmpty else { return }
        pvgisLoading = true; pvgisError = nil
        defer { pvgisLoading = false }
        var request = URLRequest(url: base.appendingPathComponent("v1/house/solar"))
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = ["lat": latitude, "lon": longitude,
                                   "facets": facets.map { ["tilt": $0.facet.pitchDeg < 3 ? 30 : $0.facet.pitchDeg, "azimuth": $0.facet.pitchDeg < 3 ? 180 : $0.facet.azimuthDeg] }]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            guard (response as? HTTPURLResponse)?.statusCode == 200, let list = json["facets"] as? [[String: Any]], list.count == facets.count else {
                pvgisError = (json["error"] as? String) ?? "Сервис солнечных данных не ответил — показана оценка."; return
            }
            var out: [Int: (yield: Double, monthly: [Double])] = [:]
            for (f, r) in zip(facets, list) {
                out[f.facet.id] = ((r["kwhPerKWp"] as? Double) ?? Double(r["kwhPerKWp"] as? Int ?? 0), (r["monthly"] as? [Double]) ?? [])
            }
            pvgis = out
            Haptics.success()
        } catch { pvgisError = "Нет интернета — показана оценка." }
    }

    private func energyClass(_ perM2: Double) -> String {
        switch perM2 { case ..<60: "A"; case ..<90: "B"; case ..<120: "C"; case ..<150: "D"; case ..<200: "E"; case ..<250: "F"; default: "G" }
    }

    private func money(_ v: Double) -> String { russia ? CalculationEngine.money(v) : "$" + HouseTakeoff.fmt(v, 0) }

    // MARK: Чертежи

    private var drawingsTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(uiImage: HouseDrawings.planImage(twin)).resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 16)).overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.stroke))
            card("ОБМЕРНЫЕ ЧЕРТЕЖИ") {
                Label("План с размерными цепочками, окнами и дверями, стрелкой на север", systemImage: "square.dashed")
                Label("Фасады по сторонам света с отметками высот и размерами окон", systemImage: "building.columns")
                Label("План кровли: скаты, уклоны, площади, конёк и карнизы", systemImage: "triangle")
                Text("Для архитектора, кровельщика, фасадчика, банка или продажи дома. Масштаб подбирается сам; штамп — с вашими реквизитами из «Реквизиты для КП».")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
            .font(.footnote)
            PrimaryButton(title: "Чертежи в PDF", icon: "doc.richtext") {
                if let url = HouseDrawings.pdf(twin, title: store.inObject ? store.projectDisplayName : "Дом", address: store.passport.address) { shareFile = SharedFile(url: url); Haptics.success() }
            }
        }
    }

    // MARK: Мелкие элементы

    private func card<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.tr).font(.caption.weight(.heavy)).tracking(1.2).foregroundStyle(Theme.muted)
            content()
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private func chips(_ options: [(String, String)], selected: String, _ pick: @escaping (String) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(options, id: \.0) { option in
                    Button { withAnimation(.snappy) { pick(option.0) }; Haptics.tap() } label: {
                        Text(option.1.tr).font(.subheadline.weight(selected == option.0 ? .semibold : .regular))
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(selected == option.0 ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.panelRaised), in: Capsule())
                            .foregroundStyle(selected == option.0 ? Theme.onAccent : Theme.ink)
                    }
                }
            }
        }
    }

    private func swatches(_ colors: [UIColor], selected: Int, _ pick: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 10) {
            ForEach(colors.indices, id: \.self) { i in
                Button { pick(i); Haptics.tap() } label: {
                    Circle().fill(Color(colors[i])).frame(width: 30, height: 30)
                        .overlay(Circle().strokeBorder(selected == i ? Theme.accent : Theme.stroke, lineWidth: selected == i ? 3 : 1).padding(selected == i ? -3 : 0))
                        .scaleEffect(selected == i ? 1.08 : 1)
                        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: selected)
                        .tapArea(7)
                }
                .accessibilityLabel("Цвет \(i + 1)")
            }
        }
    }

    private func grid(_ items: [(String, String)]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
            ForEach(items, id: \.0) { item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.0.tr).font(.caption2).foregroundStyle(Theme.muted)
                    Text(item.1).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

/// Вход в двойника со страницы макета.
struct HouseTwinCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                GradientIconTile("cube.transparent.fill", palette: .teal, size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text("ЦИФРОВОЙ ДВОЙНИК ДОМА").font(.caption.weight(.heavy)).tracking(1.4).foregroundStyle(Theme.goldLight)
                    Text("Всё о доме из одного обхода").font(.system(.title3, design: .default, weight: .bold)).foregroundStyle(.white)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(Theme.goldLight)
            }
            Text("3D‑конструктор фасада и кровли · солнце и тени по часам · солнечные панели и выработка · теплопотери и что утеплить · ведомость для кровельщика и фасадчика · обмерные чертежи · дом в AR")
                .font(.footnote).foregroundStyle(.white.opacity(0.88)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.heroGradient, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.goldHairline, lineWidth: 1))
        .shadow(color: Theme.raisedShadowTight, radius: 4, y: 2)
        .shadow(color: Theme.raisedShadow, radius: 20, y: 18)
    }
}

/// Черновик кадров «Фотореалистичного дома» на диске (Application Support/HouseDrafts/<ключ дома>): кадры JPEG
/// и пометки «точный 3D». Пишется после каждого готового кадра, удаляется, когда набор готов целиком.
/// Без него кадры жили только в @State экрана и пропадали при его закрытии или перезапуске приложения.
enum HouseDraftStore {
    private struct Meta: Codable { var count: Int; var has: [Bool]; var exact: [Bool] }
    private static let lock = NSLock()

    private static func folder(_ key: String) -> URL? {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let safe = key.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" }
        return support.appendingPathComponent("HouseDrafts", isDirectory: true).appendingPathComponent(String(safe), isDirectory: true)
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
