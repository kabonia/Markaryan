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
            ContentUnavailableView("Мало данных для модели", systemImage: "house.lodge", description: Text("Обмер без контура стен — доснимите дом со всех сторон."))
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
    }

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let twin: HouseTwin
    @StateObject private var scene: TwinSceneController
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

    /// Окно или дверь убраны/возвращены — двойник пересобирается.
    var onEdited: () -> Void = {}

    @MainActor init(twin: HouseTwin, look: TwinLook, initialTab: Tab = .model, onEdited: @escaping () -> Void = {}) {
        self.twin = twin
        self.onEdited = onEdited
        let key = "\(Int((twin.worldOrigin.x * 100).rounded()))_\(Int((twin.worldOrigin.z * 100).rounded()))_\(twin.polygon.count)"
        _scene = StateObject(wrappedValue: TwinSceneController(twin: twin, look: look, stateKey: key))
        _tab = State(initialValue: initialTab)
    }

    private var latitude: Double { twin.latitude ?? store.userRegion?.latitude ?? 55.75 }
    private var longitude: Double { twin.longitude ?? store.userRegion?.longitude ?? 37.62 }
    private var russia: Bool { AppLanguage.isRussian }
    private var parcelPerimeter: Double? {
        guard let parcel = ParcelStore.load(), !parcel.isEmpty else { return nil }
        let pts = GeoMath.local(parcel.outline, origin: parcel.centroid)
        var sum = 0.0
        for i in pts.indices {
            let a = pts[i], b = pts[(i + 1) % pts.count]
            let dx = b.x - a.x, dy = b.y - a.y
            sum += (dx * dx + dy * dy).squareRoot()
        }
        return sum
    }

    private var tabItems: [StudioTab<Tab>] {
        Tab.allCases.map { StudioTab($0, $0.title, $0.icon) }
    }

    @ViewBuilder private var tabContent: some View {
        switch tab {
        case .model: modelTab
        case .takeoff: takeoffTab
        case .energy: energyTab
        case .drawings: drawingsTab
        }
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
                    PillSegmented(selection: $tab, segments: tabItems.map { PillSegment($0.title, value: $0.value, icon: $0.icon) }, style: .neutral)
                        .id("tabs").appearStagger(index: 1)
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
        .sheet(item: $shareFile) { file in ActivityShareSheet(items: [file.url]) }
        .quickLookPreview($arURL)
        .fullScreenCover(item: $housePhotos) { cover in PhotoTourScreen(frames: cover.frames, map: nil, title: "Дом".tr) }
        .confirmationDialog(housePhotosQuestion, isPresented: $confirmHousePhotos, titleVisibility: .visible) {
            Button("Сделать фотореализм") { Task { await makeHousePhotos() } }
            Button("Отмена", role: .cancel) {}
        } message: { Text("ИИ превратит три ракурса вашего дома с выбранной отделкой в фотореалистичные кадры на закате.") }
        .confirmationDialog(live360Question, isPresented: $confirmLive360, titleVisibility: .visible) {
            Button("Сделать живой рендер 360°") { Task { await makeLive360() } }
            Button("Отмена", role: .cancel) {}
        } message: { Text("ИИ нарисует ваш дом с этой отделкой фотореалистично с пяти точек — со всех сторон и сверху — строго по 3D‑модели обмера. Крутите и приближайте дом: он как на рендере, ничего не гнётся. Оплата один раз.") }
        .overlay {
            if let p = live360Progress {
                VStack(spacing: 14) {
                    ProgressView(value: Double(p.done), total: Double(max(1, p.total))).tint(Theme.mint).frame(width: 220)
                    Text(String(format: "Рисуем дом в 360°: %lld из %lld".tr, p.done, p.total)).font(.headline).foregroundStyle(.white).monospacedDigit()
                    Text("iPhone снимает дом в 360° с пяти точек по 3D‑модели, ИИ рисует каждую фотореалистично — около минуты.")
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
            energy.city = store.projectCity
            energy.latitude = latitude
            systemPricePerKW = russia ? 75_000 : 2_800
            if !russia { energy.gasPrice = 0.45; energy.electricityPrice = 0.17 }
            // Ночью дом не разглядеть — открываем на 13:00 того же дня.
            if TwinSun.position(date: Date(), latitude: latitude, longitude: longitude).elevation < 5 { hour = 13 }
            updateSun()
        }
    }

    // MARK: Шапка — модель всегда наверху

    /// Переключатель поверх модели: обычное 3D или оплаченный живой рендер.
    private var live360Tabs: [StudioTab<Bool>] {
        [StudioTab(false, "3D", "cube"), StudioTab(true, "Рендер 360°", "sparkles")]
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
                if !scene.live360Ready { Text("Крутите и приближайте пальцами") }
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
        .overlay(alignment: .bottomTrailing) {
            if scene.live360Ready {
                PillSegmented(selection: $scene.live360On, segments: live360Tabs.map { PillSegment($0.title, value: $0.value, icon: $0.icon) })
                    .fixedSize()
                    .padding(12)
            }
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
            Text("Окна и двери — на своих местах из обмера: \(twin.openings.filter { !$0.isDoor }.count) окон, \(twin.openings.filter(\.isDoor).count) дверей.")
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
        let photosPrice: String = photosReady ? "Готово — смотреть бесплатно".tr : housePhotosPrice
        let livePrice: String? = scene.live360Ready ? nil : live360Price
        Button { openHousePhotos() } label: {
            promoCard(icon: "sparkles", title: "Фотореалистичный дом",
                      text: "Ваш дом с этой отделкой — как рендер архитектора, на закате. Кадры и видео 4K.", price: photosPrice)
        }
        .buttonStyle(PremiumCardPressStyle())
        Button { openLive360() } label: {
            promoCard(icon: "cube.transparent", title: "Живой рендер 360° дома", text: live360Text, price: livePrice)
        }
        .buttonStyle(PremiumCardPressStyle())
        .disabled(live360Progress != nil)
        if let houseNote { Text(houseNote.tr).font(.caption).foregroundStyle(Theme.danger) }
    }

    private var live360Text: String {
        scene.live360Ready
            ? "Готово — дом наверху как на рендере, крутите со всех сторон. «3D / Рендер 360°» — на модели."
            : "Дом со всех сторон и сверху — фотореализм прямо на 3D‑модели. Крутите и приближайте: ничего не гнётся."
    }

    private func openLive360() {
        Haptics.tap()
        if scene.live360Ready { withAnimation { scene.live360On = true } } else { confirmLive360 = true }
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
                 ? "\(timeText) · солнце \(TwinMath.compass(s.azimuth)), \(Int(s.elevation.rounded()))° над горизонтом"
                 : "\(timeText) · солнце за горизонтом")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                .contentTransition(.numericText())
            let light = TwinSun.daylight(on: day, latitude: latitude, longitude: longitude)
            if let rise = light.sunrise, let set = light.sunset {
                Text("Восход \(rise.formatted(date: .omitted, time: .shortened)) · закат \(set.formatted(date: .omitted, time: .shortened)) · световой день \(dayLength(rise, set))")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
            Text("Тени — по настоящему положению дома (компас при обмере) и солнца над вашим участком. Смотрите, где будет тень на террасе, грядках или машине в нужный час.")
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
                Text("Рельеф — по 3D‑обмеру: зелёная поверхность на 3D повторяет вашу землю. Объём грунта и дренаж — на вкладке «Ведомость».")
                    .font(.caption2).foregroundStyle(Theme.muted)
            }
            if twin.surroundingObjects.isEmpty {
                Text(twin.terrainStats == nil
                     ? "Новые обмеры показывают рельеф и всё вокруг: машины, деревья, людей. В конце обхода пройдите ещё раз, наклонив телефон к земле в 2–3 м от стен."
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
                Text("\(HouseTakeoff.fmt(o.length, 1)) × \(HouseTakeoff.fmt(o.width, 1)) × \(HouseTakeoff.fmt(o.height, 1)) м" + (st.dx != 0 || st.dz != 0 ? " · передвинут" : ""))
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
            grid([("Пятно застройки", "\(HouseTakeoff.fmt(twin.footprintArea, 1)) м²"), ("Периметр", "\(HouseTakeoff.fmt(twin.perimeter, 1)) м"),
                  ("Карниз", "\(HouseTakeoff.fmt(twin.eave, 2)) м"), ("Конёк", "\(HouseTakeoff.fmt(twin.ridge, 2)) м"),
                  ("Уклон", "\(HouseTakeoff.fmt(twin.pitchDeg, 1))°"), ("Кровля", "\(HouseTakeoff.fmt(twin.roofArea, 1)) м²"),
                  ("Фасады без проёмов", "\(HouseTakeoff.fmt(twin.wallNet, 1)) м²"), ("Этажей", twin.attic ? "\(twin.floors) + мансарда" : "\(twin.floors)")])
        }
    }

    private var timeText: String {
        let h = Int(hour), mm = Int((hour - Double(h)) * 60)
        return day.formatted(.dateTime.day().month(.wide)) + String(format: ", %02d:%02d", h, mm)
    }
    private func dayLength(_ a: Date, _ b: Date) -> String {
        let minutes = Int(b.timeIntervalSince(a) / 60)
        return "\(minutes / 60) ч \(minutes % 60) мин"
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

    /// Цена кадров дома — на карточке, до нажатия (как у живого рендера 360°).
    private var housePhotosPrice: String {
        let count = DemoContent.houseAngles.count
        guard let credits = BillingCenter.shared.credits(for: "imageEdit"), BillingCenter.shared.me?.enabled == true else {
            return String(format: "ИИ · %lld кадра · оплата один раз".tr, count)
        }
        return String(format: "ИИ · %lld кадра · %lld кредитов".tr, count, count * credits)
    }

    private var housePhotosQuestion: String {
        let count = DemoContent.houseAngles.count
        guard let credits = BillingCenter.shared.credits(for: "imageEdit"), BillingCenter.shared.me?.enabled == true else {
            return String(format: "Фотореализм: %lld кадра".tr, count)
        }
        return String(format: "Фотореализм: %lld кадра — %lld кредитов".tr, count, count * credits)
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

    private var live360Price: String {
        let spots = 5
        // Каждый ракурс — панорама 4K: с ценой по размеру задачи она дороже обычного кадра.
        guard let credits = BillingCenter.shared.frameCredits(resolution: "4K"), BillingCenter.shared.me?.enabled == true else {
            return String(format: "ИИ · %lld ракурсов 360° · оплата один раз".tr, spots)
        }
        return String(format: "ИИ · %lld ракурсов 360° · %lld кредитов".tr, spots, spots * credits)
    }

    private var live360Question: String { "Живой рендер 360°".tr + " · " + live360Price }

    /// Уже оплаченный рендер этого дома с этой отделкой — сразу на модели.
    private func loadLive360() {
        guard !scene.live360Ready, let device = MTLCreateSystemDefaultDevice() else { return }
        let spots = scene.live360Spots()
        guard Live360Store.exists(key: live360Key, spots: spots.count) else { return }
        let shots = spots.compactMap { spot in Live360Store.load(key: live360Key, spot: spot.id).map { (result: $0, spot: spot) } }
        guard shots.count == spots.count else { return }
        scene.live360Materials = Live360Maker.applyMulti(shots, to: scene.live360Roots, device: device, mix: 1)
        scene.live360Ready = true
        scene.live360On = true
    }

    /// Пять точек: снимки 360° на iPhone (в золотой час, как кадры дома) → ИИ‑панорамы по 3 одновременно → на модель.
    private func makeLive360() async {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        houseNote = nil
        let key = live360Key, spots = scene.live360Spots()
        live360Progress = (0, spots.count)
        defer { live360Progress = nil; updateSun() }
        scene.setSun(DemoContent.goldenHour)
        scene.compass.isHidden = true
        defer { scene.compass.isHidden = false }
        let camera = scene.cameraNode.camera
        var results: [Int: Live360Result] = [:]
        var jobs: [(Live360Spot, Live360Maker.Capture)] = []
        for spot in spots {
            if let cached = Live360Store.load(key: key, spot: spot.id) { results[spot.id] = cached; continue }
            if let capture = Live360Maker.capture(spot, scene: scene.scene, camera: camera, device: device) { jobs.append((spot, capture)) }
        }
        live360Progress = (results.count, spots.count)
        // Ход — на плашке задач и в Dynamic Island: экран можно свернуть, «Открыть» вернёт к дому.
        let liveID = "house360-\(key)"
        LiveProgress.shared.start(liveID, kind: "walk", title: "Дом в 360°".tr, symbol: "house.fill",
                                  stage: String(format: "Готово ракурсов: %lld из %lld".tr, results.count, spots.count),
                                  steps: spots.map(\.title), expected: 90, open: reopen)
        let finish: @MainActor (Live360Spot, Live360Maker.Capture) async -> (Int, Live360Result?, String?) = { spot, capture in
            do { return (spot.id, try await Live360Maker.finish(capture, spot: spot, store: store, key: live360Key), nil) }
            catch { return (spot.id, nil, error.localizedDescription) }
        }
        var failure: String?
        var pending = jobs[...]
        // «Осталось» — по настоящей скорости этого запуска (готовые из кэша в скорость не входят).
        let started = Date()
        let cachedCount = results.count
        await withTaskGroup(of: (Int, Live360Result?, String?).self) { group in
            for _ in 0..<3 { if let job = pending.popFirst() { group.addTask { await finish(job.0, job.1) } } }
            for await (id, result, error) in group {
                if let result { results[id] = result; Live360Store.save(result, key: key, spot: id) } else if failure == nil { failure = error }
                live360Progress = (results.count, spots.count)
                let fresh = Double(results.count - cachedCount) / Double(max(1, jobs.count))
                LiveProgress.shared.update(liveID, stage: String(format: "Готово ракурсов: %lld из %lld".tr, results.count, spots.count),
                                           progress: Double(results.count) / Double(max(1, spots.count)), step: results.count,
                                           remaining: LiveProgress.remaining(startedAt: started, progress: fresh, fallback: 90))
                if let job = pending.popFirst() { group.addTask { await finish(job.0, job.1) } }
            }
        }
        let shots = spots.compactMap { spot in results[spot.id].map { (result: $0, spot: spot) } }
        guard shots.count == spots.count else {
            houseNote = failure ?? String(format: "Готово %lld из %lld ракурсов — нажмите ещё раз, дорисуем недостающие.".tr, shots.count, spots.count)
            LiveProgress.shared.finish(liveID, stage: houseNote ?? "", failed: true, action: "Открыть".tr)
            return
        }
        LiveProgress.shared.finish(liveID, stage: "Дом в 360° готов — крутите со всех сторон".tr, action: "Открыть".tr)
        scene.live360Materials = Live360Maker.applyMulti(shots, to: scene.live360Roots, device: device, mix: 1)
        scene.live360Ready = true
        scene.live360On = true
        store.registerMeaningfulAction()
        Haptics.success()
    }

    private func openHousePhotos() {
        if let cached = PhotoTourStore.load(houseKey) { housePhotos = HousePhotoCover(frames: cached) } else { confirmHousePhotos = true }
    }

    /// Три ракурса в золотой час из 3D двойника → ИИ‑фотореализм. Кадры сохраняются — повторный просмотр бесплатный.
    private func makeHousePhotos() async {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        houseNote = nil
        let angles = DemoContent.houseAngles
        houseProgress = (0, angles.count)
        defer { houseProgress = nil; updateSun() }
        let shooter = SCNNode()
        shooter.camera = (scene.cameraNode.camera?.copy() as? SCNCamera) ?? SCNCamera()
        scene.scene.rootNode.addChildNode(shooter)
        defer { shooter.removeFromParentNode() }
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene.scene
        renderer.pointOfView = shooter
        scene.compass.isHidden = true
        defer { scene.compass.isHidden = false }
        // Ракурсы снимаются по очереди (одна сцена), рисуются — все сразу: по одному было втрое дольше.
        var bases: [UIImage] = []
        for angle in angles {
            scene.setSun(DemoContent.goldenHour)
            scene.frameHouse(shooter, angle: angle)
            bases.append(renderer.snapshot(atTime: 0, with: CGSize(width: 1536, height: 1152), antialiasingMode: .multisampling4X))
        }
        let key = houseKey
        var images = [UIImage?](repeating: nil, count: bases.count)
        var failure: String?
        let liveID = "housephotos-\(key)"
        LiveProgress.shared.start(liveID, kind: "walk", title: "Фотореализм дома".tr, symbol: "photo.fill",
                                  stage: String(format: "Готово кадров: %lld из %lld".tr, 0, bases.count), expected: 60, open: reopen)
        let started = Date()
        await withTaskGroup(of: (Int, UIImage?, String?).self) { group in
            for (index, base) in bases.enumerated() {
                group.addTask { @MainActor in
                    do {
                        let image = try await RenderRetry.run {
                            try await store.photorealRender(base, prompt: PhotoTourStore.exteriorPrompt, library: .walks, requestKey: "house:\(key):\(index)").image
                        }
                        return (index, image, nil)
                    } catch { return (index, nil, error.localizedDescription) }
                }
            }
            for await (index, image, error) in group {
                images[index] = image
                if image == nil, failure == nil { failure = error }
                houseProgress = (images.compactMap { $0 }.count, angles.count)
                let done = images.compactMap { $0 }.count
                let progress = Double(done) / Double(max(1, angles.count))
                LiveProgress.shared.update(liveID, stage: String(format: "Готово кадров: %lld из %lld".tr, done, angles.count),
                                           progress: progress, step: done,
                                           remaining: LiveProgress.remaining(startedAt: started, progress: progress, fallback: 60))
            }
        }
        let frames = images.compactMap { $0.map { PhotoTourFrame(image: $0) } }
        if let failure { houseNote = failure }
        LiveProgress.shared.finish(liveID, stage: frames.isEmpty ? (failure ?? "Не получилось нарисовать кадры.".tr) : "Кадры дома готовы".tr,
                                   failed: frames.count < angles.count, action: "Открыть".tr)
        if frames.isEmpty { return }
        if frames.count == angles.count { PhotoTourStore.save(frames, key: houseKey) }
        Haptics.success()
        housePhotos = HousePhotoCover(frames: frames)
    }

    // MARK: Ведомость для мастеров

    private var takeoffLines: [TakeoffLine] {
        HouseTakeoff.lines(twin, covering: scene.look.covering, facade: scene.look.facade, parcelPerimeter: withFence ? parcelPerimeter : nil)
    }

    private var takeoffTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            card("МАТЕРИАЛЫ") {
                chips(TwinCovering.allCases.map { ($0.rawValue, $0.title) }, selected: scene.look.covering.rawValue) { scene.look.covering = TwinCovering(rawValue: $0) ?? .metaltile; prices = nil }
                chips(TwinFacade.allCases.map { ($0.rawValue, $0.title) }, selected: scene.look.facade.rawValue) { scene.look.facade = TwinFacade(rawValue: $0) ?? .plaster; prices = nil }
                if let p = parcelPerimeter {
                    Toggle("Забор по границе участка (\(HouseTakeoff.fmt(p, 0)) м)", isOn: $withFence).font(.subheadline).tint(Theme.orange)
                }
                Text("Посчитано по размерам 3D‑обмера: листы по длине ската, планки по длинам конька и карнизов, водосток по карнизам, сайдинг за вычетом окон.")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
            let lines = takeoffLines
            let sections = lines.reduce(into: [String]()) { if !$0.contains($1.section) { $0.append($1.section) } }
            ForEach(sections, id: \.self) { section in
                card(section.tr.uppercased()) {
                    ForEach(lines.filter { $0.section == section }) { line in
                        if line.unit.isEmpty {
                            Label(line.note.tr, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Theme.gold)
                        } else {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(line.name.tr).font(.subheadline.weight(.semibold))
                                    Spacer(minLength: 8)
                                    Text("\(HouseTakeoff.fmt(line.quantity, line.quantity < 20 ? 1 : 0)) \(line.unit.tr)").font(.subheadline.weight(.bold).monospacedDigit())
                                }
                                Text(line.note.tr).font(.caption2).foregroundStyle(Theme.muted)
                            }
                            if line.id != lines.filter({ $0.section == section }).last?.id { Divider() }
                        }
                    }
                }
            }
            if let prices { priceCard(prices) } else {
                PrimaryButton(title: pricing ? "Ищем цены…" : "Цены в вашем городе — со ссылками", icon: "rublesign.circle") { Task { await findPrices() } }
                    .disabled(pricing)
                PaidNote(kind: "priceEstimate25")
            }
            if let priceError { Label(priceError.tr, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.danger) }
            TenderStartButton(title: "Кровля и фасад · \(store.projectDisplayName)",
                              about: "Дом \(HouseTakeoff.fmt(twin.footprintArea, 0)) м² по 3D‑обмеру: кровля «\(scene.look.covering.title)» \(HouseTakeoff.fmt(twin.roofArea, 0)) м², уклон \(HouseTakeoff.fmt(twin.pitchDeg, 0))°; фасад «\(scene.look.facade.title)» \(HouseTakeoff.fmt(twin.wallNet, 0)) м².") {
                HouseTakeoff.works(twin, covering: scene.look.covering, facade: scene.look.facade).map { TenderLineDraft(name: $0.name, unit: $0.unit, quantity: $0.quantity) }
            }
            ShareLink(item: HouseTakeoff.text(lines, title: "Ведомость материалов · \(store.projectDisplayName)") + priceText) {
                SecondaryActionLabel(title: prices == nil ? "Отправить ведомость мастеру" : "Отправить ведомость с ценами", icon: "square.and.arrow.up")
            }
            .buttonStyle(PremiumPressStyle())
            nextTab("Дальше: теплопотери и солнце", .energy)
        }
    }

    private var priceText: String {
        guard let prices else { return "\n\n" + Brand.shareFooter }
        let total = prices.items.reduce(0) { $0 + $1.total }
        return "\n\nЦЕНЫ · \(prices.city)\n" + prices.items.map { "• \($0.name): \($0.hasPrice ? CalculationEngine.money($0.total) : "нет цены")\($0.sources?.first.map { " — " + $0.url } ?? "")" }.joined(separator: "\n")
            + "\nИтого: \(CalculationEngine.money(total))\n\n" + Brand.shareFooter
    }

    private func priceCard(_ estimate: MarketEstimate) -> some View {
        let total = estimate.items.reduce(0) { $0 + $1.total }
        return card("ЦЕНЫ · \(estimate.city.uppercased())") {
            Text(CalculationEngine.money(total)).font(.system(.title2, design: .default, weight: .bold)).monospacedDigit()
            VariantsRow(low: estimate.items.reduce(0) { $0 + $1.totalLow }, typical: total, high: estimate.items.reduce(0) { $0 + $1.totalHigh })
            ForEach(estimate.items) { row in
                HStack { Text(row.name.tr).font(.footnote); Spacer(); Text(row.hasPrice ? CalculationEngine.money(row.total) : "—").font(.footnote.weight(.semibold).monospacedDigit()) }
                PriceSourceLinks(sources: row.sources ?? [], hasPrice: row.hasPrice)
            }
        }
    }

    private func findPrices() async {
        guard let base = AIServerConfig.marketURL else { priceError = "Поиск цен работает через сервер приложения."; return }
        pricing = true; priceError = nil
        defer { pricing = false }
        let items = takeoffLines.filter { !$0.unit.isEmpty && !$0.name.hasPrefix("Площадь") && !$0.name.hasPrefix("Стены без") && !$0.name.hasSuffix(": всего") }
            .prefix(25).map { MarketEstimateRequestItem(name: $0.name, kind: "material", unit: $0.unit, quantity: ($0.quantity * 10).rounded() / 10) }
        do { prices = try await ServerAIClient(base: base).priceEstimate(city: store.projectCity, items: Array(items)); Haptics.success() }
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
                    Text("Градусо‑сутки \(Int(report.gsop)) (СП 131.13330, \(energy.city.isEmpty ? "по широте" : energy.city)). Расчёт ориентировочный — по наружным размерам из обмера.")
                        .font(.caption2).foregroundStyle(Theme.muted)
                } else {
                    Text("Расчёт ориентировочный — по наружным размерам из обмера.")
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
                    Text("Скат: \(f.facet.direction), \(Int(f.facet.pitchDeg.rounded()))°").font(.caption)
                    Spacer()
                    Text(f.suitable ? "\(f.panels) шт" : (f.reason ?? "").tr).font(.caption.weight(.semibold)).foregroundStyle(f.suitable ? Theme.ink : Theme.muted)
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
                    Text("Всё о доме из одного обмера").font(.system(.title3, design: .default, weight: .bold)).foregroundStyle(.white)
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
