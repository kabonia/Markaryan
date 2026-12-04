import SwiftUI
import SceneKit
import AVFoundation
import CoreMotion

// MARK: - Живая витрина: функции приложения лентой на весь экран — живой результат, «зачем», «Попробовать»,
// «Как это работает» (видео‑инструкции Veo). Видео и панорама — с сервера, кэшируются на iPhone.

/// Медиа витрины: ролики Veo (H.264, 720p), превью‑кадры и панорама. Скачиваются один раз в Caches.
enum ShowcaseMedia {
    static let base = URL(string: "https://ai.45-157-118-220.sslip.io/demo-uHqwLHvJBfzL/showcase/")!

    static var folder: URL {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Showcase", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func local(_ name: String) -> URL? {
        let url = folder.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Файл с iPhone, если уже скачан; иначе — потоком с сервера.
    static func url(_ name: String) -> URL { local(name) ?? base.appendingPathComponent(name) }

    /// Скачать заранее (тихо, в фоне): следующая карточка откроется мгновенно и без сети.
    static func prefetch(_ names: [String]) {
        let missing = names.filter { local($0) == nil }
        guard !missing.isEmpty else { return }
        Task.detached(priority: .utility) {
            for name in missing {
                guard let (tmp, response) = try? await URLSession.shared.download(from: ShowcaseMedia.base.appendingPathComponent(name)),
                      (response as? HTTPURLResponse)?.statusCode == 200 else { continue }
                try? FileManager.default.moveItem(at: tmp, to: ShowcaseMedia.folder.appendingPathComponent(name))
            }
        }
    }

    private static var images: [String: UIImage] = [:]
    private static let lock = NSLock()

    static func cachedImage(_ name: String) -> UIImage? {
        lock.lock(); defer { lock.unlock() }
        if let image = images[name] { return image }
        if let url = local(name), let image = UIImage(contentsOfFile: url.path) { images[name] = image; return image }
        return nil
    }

    static func image(_ name: String) async -> UIImage? {
        if let image = cachedImage(name) { return image }
        guard let (data, response) = try? await URLSession.shared.data(from: base.appendingPathComponent(name)),
              (response as? HTTPURLResponse)?.statusCode == 200, let image = UIImage(data: data) else { return nil }
        try? data.write(to: folder.appendingPathComponent(name))
        remember(image, name)
        return image
    }

    private static func remember(_ image: UIImage, _ name: String) {
        lock.lock(); defer { lock.unlock() }
        images[name] = image
    }
}

struct ShowcaseItem: Identifiable, Hashable {
    enum Visual: Hashable { case video(String), beforeAfter, pano, house3D, studio3D }
    enum Filter: String, CaseIterable, Identifiable {
        case all, repair, house, smeta, check
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: return "Всё"
            case .repair: return "Ремонт"
            case .house: return "Дом"
            case .smeta: return "Смета"
            case .check: return "Проверка"
            }
        }
    }
    let id: String
    let kicker: String
    let title: String
    let why: String
    let visual: Visual
    let filter: Filter
    let tryTitle: String
    /// Видео‑инструкция (вертикальный ролик Veo) и три шага «как это работает».
    let howto: String
    let steps: [String]

    static let all: [ShowcaseItem] = [
        ShowcaseItem(id: "design", kicker: "ДИЗАЙН ПО ФОТО", title: "Комната в новом стиле — за минуту",
                     why: "Увидеть ремонт до начала работ и выбрать отделку без ошибок", visual: .beforeAfter, filter: .repair,
                     tryTitle: "Снять комнату", howto: "v-design-photo",
                     steps: ["Снимите комнату или выберите фото", "Выберите стиль или напишите, что поменять", "Стены и окна — на своих местах, уточняйте словами"]),
        ShowcaseItem(id: "live360", kicker: "ЖИВОЙ РЕНДЕР 360°", title: "Ходите по рендеру, как по своей квартире",
                     why: "Проверить планировку и свет до покупки мебели. Наклоняйте телефон — смотрите вокруг", visual: .pano, filter: .repair,
                     tryTitle: "Открыть прогулку", howto: "v-scan-room",
                     steps: ["Отсканируйте комнаты iPhone Pro", "Выберите дизайн комнаты", "ИИ рисует 360° точно по 3D — гуляйте"]),
        ShowcaseItem(id: "studio", kicker: "3D‑СТУДИЯ", title: "Мебель и отделка — как в профи‑программе",
                     why: "Двигать мебель пальцем, менять пол и стены, мерить — и сразу рендер этого вида", visual: .studio3D, filter: .repair,
                     tryTitle: "Открыть 3D‑студию", howto: "v-design-photo",
                     steps: ["Вся квартира в 3D по вашему скану", "Мебель, стены, отделка, свет и замер", "Рендер этого вида — одной кнопкой"]),
        ShowcaseItem(id: "walk", kicker: "КИНО‑ПРОГУЛКА", title: "Ваш будущий ремонт — как в кино",
                     why: "Ролик по квартире с новым дизайном — для семьи, Reels и объявления", visual: .video("w1-living"), filter: .repair,
                     tryTitle: "Смотреть пример", howto: "v-scan-room",
                     steps: ["Скан и дизайн всех комнат", "Камера пролетит через двери", "Видео 4K — в галерею и соцсети"]),
        ShowcaseItem(id: "house", kicker: "3D‑ОБМЕР ДОМА", title: "Дом в 3D — с размерами стен и крыши",
                     why: "Площади фасадов и кровли для сметы — без рулетки и лестниц", visual: .house3D, filter: .house,
                     tryTitle: "Обойти дом", howto: "v-house-walk",
                     steps: ["Обойдите дом в 4–8 м от стен", "Второй круг — крыша и фронтоны", "Через 2 минуты — 3D‑макет и площади"]),
        ShowcaseItem(id: "docs", kicker: "СМЕТА ПО ДОКУМЕНТАМ", title: "Чертежи → точная смета с ценами города",
                     why: "Знать бюджет до разговора с подрядчиком", visual: .video("v-blueprints"), filter: .smeta,
                     tryTitle: "Загрузить чертежи", howto: "v-blueprints",
                     steps: ["Загрузите PDF, Excel или фото листов", "ИИ‑сметчики считают объёмы и цены", "PDF и Excel со ссылками на источники"]),
        ShowcaseItem(id: "count", kicker: "СЧЁТ ПО ФОТО", title: "Сколько в пачке — по одному фото",
                     why: "Арматура, трубы, доски — ИИ считает торцы за секунды", visual: .video("v-rebar"), filter: .smeta,
                     tryTitle: "Посчитать по фото", howto: "v-rebar",
                     steps: ["Снимите пачку с торца", "ИИ отметит каждую штуку", "Поправьте касанием, если нужно"]),
        ShowcaseItem(id: "acceptance", kicker: "ПРИЁМКА БЕЗ ПРИЁМЩИКА", title: "Проверьте ремонт сами — по нормам СП",
                     why: "Ровность стен, дефекты по фото и акт осмотра — без переплат", visual: .video("v-acceptance"), filter: .check,
                     tryTitle: "Начать приёмку", howto: "v-acceptance",
                     steps: ["iPhone Pro меряет ровность по СП", "ИИ находит дефекты на фото", "Акт осмотра — PDF для подрядчика"]),
    ]

    /// Что подкачать заранее для витрины.
    static var media: [String] {
        all.flatMap { item -> [String] in
            var names = [item.howto + ".mp4", item.howto + ".jpg"]
            if case .video(let name) = item.visual { names += [name + ".mp4", name + ".jpg"] }
            if case .pano = item.visual { names.append("pano-living.jpg") }
            return names
        }
    }
}

struct LiveShowcaseView: View {
    @Environment(\.dismiss) private var dismiss
    var start: String? = nil
    /// Запись для показа: лента листается сама и один раз открывает «Как это работает».
    var autoplay = false
    var onTry: (ShowcaseItem) -> Void = { _ in }
    @State private var filter: ShowcaseItem.Filter = .all
    @State private var current: String?
    @State private var howto: ShowcaseItem?

    private var items: [ShowcaseItem] { filter == .all ? ShowcaseItem.all : ShowcaseItem.all.filter { $0.filter == filter } }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        ShowcasePage(item: item, active: current == item.id && howto == nil, number: index + 1, count: items.count,
                                     onTry: { tryItem(item) }, onHow: { howto = item })
                            .containerRelativeFrame([.horizontal, .vertical])
                            .id(item.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $current)
            .ignoresSafeArea()
            topBar
            dots
        }
        .preferredColorScheme(.dark)
        .sensoryFeedback(.selection, trigger: current)
        .onAppear {
            if current == nil { current = start.flatMap { id in items.first { $0.id == id }?.id } ?? items.first?.id }
            ShowcaseMedia.prefetch(ShowcaseItem.media)
        }
        .onChange(of: filter) { _, _ in withAnimation(.snappy) { current = items.first?.id } }
        .fullScreenCover(item: $howto) { item in
            ShowcaseHowto(item: item) { howto = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { tryItem(item) } }
        }
        .task(id: autoplay) { await runDemo() }
    }

    private var topBar: some View {
        HStack(spacing: 6) {
            Button { Haptics.tap(); dismiss() } label: {
                Image(systemName: "xmark").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                    .frame(width: 38, height: 38).background(.ultraThinMaterial, in: Circle())
            }
            .accessibilityLabel("Закрыть")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(ShowcaseItem.Filter.allCases) { item in
                        Button { Haptics.tap(); filter = item } label: {
                            Text(item.title.tr).font(.footnote.weight(.bold))
                                .foregroundStyle(filter == item ? Theme.ink : .white)
                                .padding(.horizontal, 13).padding(.vertical, 8)
                                .background(filter == item ? AnyShapeStyle(Color.white) : AnyShapeStyle(.ultraThinMaterial), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
    }

    private var dots: some View {
        HStack {
            Spacer()
            VStack(spacing: 6) {
                ForEach(items) { item in
                    Capsule().fill(item.id == current ? AnyShapeStyle(Lux.goldGradient) : AnyShapeStyle(Color.white.opacity(0.35)))
                        .frame(width: 5, height: item.id == current ? 30 : 14)
                }
            }
            .animation(.snappy, value: current)
            .padding(.trailing, 12)
        }
        .frame(maxHeight: .infinity)
        .allowsHitTesting(false)
    }

    private func tryItem(_ item: ShowcaseItem) {
        Haptics.tap()
        onTry(item)
    }

    /// Демонстрация (запись для показа): по карточкам по очереди, на третьей — «Как это работает».
    private func runDemo() async {
        guard autoplay else { return }
        try? await Task.sleep(nanoseconds: 4_500_000_000)
        for (index, item) in ShowcaseItem.all.enumerated().dropFirst() {
            if index == 3 {
                howto = ShowcaseItem.all[2]
                try? await Task.sleep(nanoseconds: 7_000_000_000)
                howto = nil
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            withAnimation(.easeInOut(duration: 0.7)) { current = item.id }
            try? await Task.sleep(nanoseconds: 4_600_000_000)
        }
    }
}

/// Одна функция на весь экран: живой результат, «зачем», «Попробовать», «Как это работает».
struct ShowcasePage: View {
    let item: ShowcaseItem
    let active: Bool
    let number: Int
    let count: Int
    var onTry: () -> Void
    var onHow: () -> Void

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            visual
            LinearGradient(stops: [.init(color: .black.opacity(0.55), location: 0), .init(color: .clear, location: 0.24),
                                   .init(color: .clear, location: 0.42), .init(color: Color(red: 0.02, green: 0.06, blue: 0.05).opacity(0.92), location: 0.86)],
                           startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 10) {
                Text(String(format: "%lld ИЗ %lld · %@".tr, number, count, item.kicker.tr))
                    .font(.caption.weight(.heavy)).tracking(1.4).foregroundStyle(Theme.goldLight)
                Text(item.title.tr).font(.system(size: 31, weight: .bold, design: .serif)).foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Зачем:").font(.subheadline.weight(.bold)).foregroundStyle(Theme.goldLight)
                    Text(item.why.tr).font(.subheadline).foregroundStyle(.white.opacity(0.92)).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 10) {
                    Button(action: onTry) {
                        Text(item.tryTitle.tr).font(.headline).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity).frame(height: 52)
                            .background(Lux.goldGradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .shadow(color: Lux.goldMid.opacity(0.4), radius: 12, y: 5)
                    }
                    .buttonStyle(PremiumPressStyle())
                    Button(action: onHow) {
                        HStack(spacing: 8) {
                            Image(systemName: "play.fill").font(.caption.weight(.bold)).foregroundStyle(Theme.ink)
                                .frame(width: 26, height: 26).background(.white, in: Circle())
                            Text("Как это").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                        }
                        .padding(.horizontal, 14).frame(height: 52)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.3), lineWidth: 1))
                    }
                    .buttonStyle(PremiumPressStyle())
                }
                .padding(.top, 6)
            }
            .padding(.horizontal, 20)
            .padding(.trailing, 18)
            .padding(.bottom, 44)
        }
        .clipped()
    }

    @ViewBuilder private var visual: some View {
        switch item.visual {
        case .video(let name): ShowcaseVideo(name: name, active: active)
        case .beforeAfter: BeforeAfterWipe(paused: !active)
        case .pano: ShowcasePanorama(active: active)
        case .house3D: ShowcaseHouse(active: active)
        case .studio3D: ShowcaseStudio(active: active)
        }
    }
}

/// Ролик Veo на весь экран: превью сразу, видео — когда карточка на экране.
struct ShowcaseVideo: View {
    let name: String
    let active: Bool
    @StateObject private var video: CineVideoModel
    @State private var poster: UIImage?

    init(name: String, active: Bool) {
        self.name = name
        self.active = active
        _video = StateObject(wrappedValue: CineVideoModel(url: ShowcaseMedia.url(name + ".mp4")))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let poster { Image(uiImage: poster).resizable().scaledToFill().frame(width: geo.size.width, height: geo.size.height).clipped() }
                CineVideoLayer(player: video.player)
            }
        }
        .task { poster = await ShowcaseMedia.image(name + ".jpg") }
        .onAppear { if active { video.play() } }
        .onChange(of: active) { _, on in if on { video.play() } else { video.pause() } }
        .onDisappear { video.pause() }
    }
}

/// Панорама 360°: наклоняйте телефон — смотрите вокруг; без гироскопа (симулятор) — медленно поворачивается сама.
struct ShowcasePanorama: UIViewRepresentable {
    let active: Bool

    final class Coordinator: NSObject, SCNSceneRendererDelegate {
        let motion = CMMotionManager()
        let camera = SCNNode()
        var yaw: Double = 0
        var drag: Double = 0
        var last: TimeInterval = 0
        var active = true

        func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
            let dt = last == 0 ? 0 : min(0.1, time - last)
            last = time
            var pitch = 0.0
            if let m = motion.deviceMotion {
                // Куда смотрит задняя камера, в осях «Z — вверх». Направление поворота кватерниона проверяем по гравитации.
                let a = m.attitude.quaternion
                let q = simd_quatd(ix: a.x, iy: a.y, iz: a.z, r: a.w)
                let g = simd_double3(m.gravity.x, m.gravity.y, m.gravity.z)
                let down = simd_double3(0, 0, -1)
                let toWorld = simd_distance(q.act(g), down) < simd_distance(q.inverse.act(g), down) ? q : q.inverse
                let forward = toWorld.act(simd_double3(0, 0, -1))
                yaw = atan2(-forward.x, forward.y)
                pitch = asin(max(-1, min(1, forward.z)))
            } else if active {
                yaw += dt * 0.14
            }
            pitch = max(-1.3, min(1.3, pitch))
            camera.simdOrientation = simd_quatf(angle: Float(yaw + drag), axis: SIMD3<Float>(0, 1, 0)) * simd_quatf(angle: Float(pitch), axis: SIMD3<Float>(1, 0, 0))
        }

        @objc func pan(_ g: UIPanGestureRecognizer) {
            let dx = g.translation(in: g.view).x
            g.setTranslation(.zero, in: g.view)
            drag += Double(dx) * 0.006
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .black
        view.antialiasingMode = .multisampling2X
        view.rendersContinuously = true
        let scene = SCNScene()
        let sphere = SCNSphere(radius: 10)
        sphere.segmentCount = 96
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.cullMode = .front
        material.diffuse.wrapS = .repeat
        material.diffuse.contentsTransform = SCNMatrix4Mult(SCNMatrix4MakeScale(-1, 1, 1), SCNMatrix4MakeTranslation(1, 0, 0))
        material.diffuse.contents = UIColor(white: 0.1, alpha: 1)
        sphere.firstMaterial = material
        scene.rootNode.addChildNode(SCNNode(geometry: sphere))
        let camera = context.coordinator.camera
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 72
        scene.rootNode.addChildNode(camera)
        view.scene = scene
        view.pointOfView = camera
        view.delegate = context.coordinator
        view.addGestureRecognizer(UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:))))
        Task { @MainActor in
            if let image = await ShowcaseMedia.image("pano-living.jpg") { material.diffuse.contents = image }
        }
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let c = context.coordinator
        c.active = active
        if active, c.motion.isDeviceMotionAvailable, !c.motion.isDeviceMotionActive {
            c.motion.deviceMotionUpdateInterval = 1.0 / 60
            c.motion.startDeviceMotionUpdates(using: .xArbitraryZVertical)
        } else if !active, c.motion.isDeviceMotionActive {
            c.motion.stopDeviceMotionUpdates()
        }
        view.isPlaying = active
    }

    static func dismantleUIView(_ view: SCNView, coordinator: Coordinator) {
        coordinator.motion.stopDeviceMotionUpdates()
    }
}

/// Живая 3D‑модель дома (пример обмера) — камера медленно облетает дом в золотой час.
struct ShowcaseHouse: View {
    let active: Bool
    @StateObject private var twin: TwinSceneController
    @State private var orbiting = false

    @MainActor init(active: Bool) {
        self.active = active
        _twin = StateObject(wrappedValue: Self.makeTwin())
    }

    @MainActor private static func makeTwin() -> TwinSceneController {
        let result = DemoContent.house()
        let twin = HouseTwin.from(result).map(TwinEdits.applied) ?? HouseTwin.from(DemoContent.house(lShape: true))!
        let controller = TwinSceneController(twin: twin, look: HouseTwinEntry.look(result), stateKey: "showcase")
        controller.setSun(DemoContent.goldenHour)
        controller.compass.isHidden = true
        return controller
    }

    var body: some View {
        GeometryReader { geo in
            ShowcaseSceneView(scene: twin.scene, camera: twin.cameraNode, active: active)
                .onAppear {
                    guard !orbiting, geo.size.width > 10 else { return }
                    orbiting = true
                    twin.frameHouse(twin.cameraNode, angle: 0.6, elevation: 0.3, fill: 0.7, aspect: Double(geo.size.width / geo.size.height))
                    ShowcaseOrbit.start(camera: twin.cameraNode, in: twin.scene, around: SIMD3<Float>(0, 0, 0), period: 46)
                }
        }
        .background(Color(red: 0.62, green: 0.76, blue: 0.9))
    }
}

/// Живая 3D‑студия: пример квартиры целиком, камера облетает её по кругу.
struct ShowcaseStudio: View {
    let active: Bool
    @StateObject private var studio: ProStudioController
    @State private var orbiting = false

    @MainActor init(active: Bool) {
        self.active = active
        _studio = StateObject(wrappedValue: Self.makeStudio())
    }

    @MainActor private static func makeStudio() -> ProStudioController {
        let apartment = DemoContent.apartment()
        return ProStudioController(rooms: StudioRoom.rooms(apartment.rooms, focus: nil), title: apartment.name, twin: nil, twinIsSample: true)
    }

    var body: some View {
        GeometryReader { geo in
            ShowcaseSceneView(scene: studio.scene, camera: studio.camera, active: active)
                .onAppear {
                    guard !orbiting, geo.size.width > 10 else { return }
                    orbiting = true
                    studio.frameCamera(top: false, aspect: geo.size.width / geo.size.height)
                    let b = studio.bounds
                    ShowcaseOrbit.start(camera: studio.camera, in: studio.scene,
                                        around: SIMD3<Float>(Float(b.minX + b.maxX) / 2, 0, Float(b.minY + b.maxY) / 2), period: 60)
                }
        }
        .background(Color(red: 0.9, green: 0.9, blue: 0.89))
    }
}

/// Облёт: камера вешается на ось через середину модели, ось вращается сама (действие SceneKit).
enum ShowcaseOrbit {
    static func start(camera: SCNNode, in scene: SCNScene, around center: SIMD3<Float>, period: TimeInterval) {
        let pivot = SCNNode()
        pivot.simdPosition = center
        scene.rootNode.addChildNode(pivot)
        let world = camera.simdWorldTransform
        camera.removeFromParentNode()
        pivot.addChildNode(camera)
        camera.simdWorldTransform = world
        pivot.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: period)))
    }
}

/// SceneKit без жестов — для витрины (камеру ведёт сама витрина).
struct ShowcaseSceneView: UIViewRepresentable {
    let scene: SCNScene
    let camera: SCNNode
    let active: Bool

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = scene
        view.pointOfView = camera
        view.antialiasingMode = .multisampling4X
        view.backgroundColor = .clear
        view.allowsCameraControl = false
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        view.isPlaying = active
        view.rendersContinuously = active
    }
}

/// «Как это работает»: вертикальный ролик Veo, три шага по очереди, «Попробовать сейчас».
struct ShowcaseHowto: View {
    let item: ShowcaseItem
    var onTry: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var step = 0

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            ShowcaseVideo(name: item.howto, active: true).ignoresSafeArea()
            LinearGradient(stops: [.init(color: .black.opacity(0.55), location: 0), .init(color: .clear, location: 0.22),
                                   .init(color: .clear, location: 0.45), .init(color: .black.opacity(0.85), location: 1)],
                           startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    ForEach(0..<item.steps.count, id: \.self) { k in
                        Capsule().fill(k <= step ? Color.white : Color.white.opacity(0.3)).frame(height: 3)
                    }
                }
                HStack {
                    Text(String(format: "Как это работает · %@".tr, item.kicker.tr)).font(.footnote.weight(.bold)).foregroundStyle(.white).lineLimit(1)
                    Spacer()
                    Button { dismiss() } label: { Image(systemName: "xmark").font(.headline).foregroundStyle(.white).padding(8) }
                        .accessibilityLabel("Закрыть")
                }
                .padding(.top, 8)
                Spacer()
                Text(String(format: "ШАГ %lld ИЗ %lld".tr, step + 1, item.steps.count)).font(.caption.weight(.heavy)).tracking(1.4).foregroundStyle(Theme.goldLight)
                Text(item.steps[step].tr).font(.system(size: 30, weight: .bold, design: .serif)).foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                    .id(step).transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                Button { onTry() } label: {
                    Text("Попробовать сейчас").font(.headline).foregroundStyle(Theme.ink)
                        .frame(maxWidth: .infinity).frame(height: 54)
                        .background(Lux.goldGradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(PremiumPressStyle())
                .padding(.top, 22)
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 30)
        }
        .preferredColorScheme(.dark)
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.snappy) { step = (step + 1) % item.steps.count } }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_200_000_000)
                withAnimation(.snappy) { step = (step + 1) % item.steps.count }
            }
        }
    }
}
