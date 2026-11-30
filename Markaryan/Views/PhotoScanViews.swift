import SwiftUI
import RealityKit
import SceneKit
import ModelIO
import QuickLook
import QuickLookThumbnailing

// MARK: - «Фото‑3D скан»: фотореалистичная 3D‑копия чего угодно (Apple Object Capture, сборка прямо на iPhone),
// а дальше — польза: замеры пальцем, объём кучи по касанию, тонны и рейсы вывоза, AR, выгрузка в Unreal/Blender, ИИ‑стили.

struct PhotoScanItem: Codable, Identifiable, Hashable {
    var id: UUID
    var title: String
    var area: Bool
    var createdAt: Date
}

@MainActor enum PhotoScanStore {
    static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PhotoScans", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }
    static func folder(_ id: UUID) -> URL {
        let f = root.appendingPathComponent(id.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        return f
    }
    static func model(_ id: UUID) -> URL { folder(id).appendingPathComponent("model.usdz") }
    /// Кадры съёмки (для сборки на Mac в полном качестве), если остались; размер, МБ.
    static func photos(_ id: UUID) -> (url: URL, megabytes: Int)? {
        let dir = root.appendingPathComponent(id.uuidString).appendingPathComponent("Images", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        guard !files.isEmpty else { return nil }
        let bytes = files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return (dir, max(1, bytes / 1_048_576))
    }
    static func deletePhotos(_ id: UUID) { try? FileManager.default.removeItem(at: root.appendingPathComponent(id.uuidString).appendingPathComponent("Images")) }
    /// Кадры съёмки по порядку (для сборки на видеокарте).
    static func imageFiles(_ id: UUID) -> [URL] {
        let dir = root.appendingPathComponent(id.uuidString).appendingPathComponent("Images", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { ["heic", "jpg", "jpeg", "png"].contains($0.pathExtension.lowercased()) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
    /// Задание сборки на видеокарте, которое ещё идёт (чтобы продолжить следить после закрытия экрана).
    static func gpuJob(_ id: UUID) -> String? { try? String(contentsOf: folder(id).appendingPathComponent("gpu-job.txt"), encoding: .utf8) }
    static func setGPUJob(_ job: String?, for id: UUID) {
        let url = folder(id).appendingPathComponent("gpu-job.txt")
        if let job { try? job.write(to: url, atomically: true, encoding: .utf8) } else { try? FileManager.default.removeItem(at: url) }
    }
    static func list() -> [PhotoScanItem] {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return dirs.compactMap { dir in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("meta.json")),
                  let item = try? JSONDecoder().decode(PhotoScanItem.self, from: data),
                  FileManager.default.fileExists(atPath: dir.appendingPathComponent("model.usdz").path) else { return nil }
            return item
        }.sorted { $0.createdAt > $1.createdAt }
    }
    static func item(_ id: String) -> PhotoScanItem? { list().first { $0.id.uuidString == id } }
    static func save(_ item: PhotoScanItem) {
        if let data = try? JSONEncoder().encode(item) { try? data.write(to: folder(item.id).appendingPathComponent("meta.json")) }
    }
    static func delete(_ id: UUID) {
        try? FileManager.default.removeItem(at: root.appendingPathComponent(id.uuidString))
        ObjectLinks.shared.unlink(.photoScan, id: id.uuidString)
    }

    /// Можно ли снимать на этом iPhone (лидар, iOS 17+). В симуляторе — нет.
    static var captureSupported: Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        return ObjectCaptureSession.isSupported
        #endif
    }
    static var areaSupported: Bool { if #available(iOS 18.0, *) { return captureSupported } else { return false } }
}

// MARK: Список и запуск

struct PhotoScanHubView: View {
    @EnvironmentObject private var store: AppStore
    @State private var items: [PhotoScanItem] = []
    @State private var capture: CaptureRequest?
    @State private var opened: PhotoScanItem?
    /// Только что снятая модель — её сразу отправляем на видеокарту (полное качество без искажений).
    @State private var fresh: UUID?
    struct CaptureRequest: Identifiable { let id = UUID(); let area: Bool }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                hero
                if PhotoScanStore.captureSupported {
                    HStack(spacing: 10) {
                        startTile(icon: "cube.fill", title: "Предмет", text: "Куча, мебель, деталь, техника", area: false)
                        startTile(icon: "map.fill", title: "Территория", text: PhotoScanStore.areaSupported ? "Двор, комната, фасад" : "Нужна iOS 18", area: true)
                            .disabled(!PhotoScanStore.areaSupported).opacity(PhotoScanStore.areaSupported ? 1 : 0.5)
                    }
                } else {
                    InfoNote(text: "Фото‑3D скан снимает iPhone Pro (12 Pro и новее). Готовые модели можно открыть на любом iPhone; на этом доступны «Скан комнаты» и «Размеры по фото».")
                }
                uses
                if !items.isEmpty {
                    Text("МОИ 3D‑МОДЕЛИ").font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.gold)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        ForEach(items) { item in
                            Button { opened = item } label: { PhotoScanTile(item: item) }
                                .buttonStyle(PremiumCardPressStyle())
                                .contextMenu {
                                    Button(role: .destructive) { PhotoScanStore.delete(item.id); withAnimation { items = PhotoScanStore.list() } } label: { Label("Удалить", systemImage: "trash") }
                                }
                        }
                    }
                }
            }
            .padding(20)
        }
        .background(Theme.background)
        .navigationTitle("Фото‑3D скан").navigationBarTitleDisplayMode(.inline)
        .featureIntro(.photoScan)
        .fullScreenCover(item: $capture) { req in
            PhotoCaptureView(area: req.area) { item in
                items = PhotoScanStore.list()
                fresh = item.id
                opened = item
                store.registerMeaningfulAction()
            }
        }
        .navigationDestination(item: $opened) { item in PhotoModelView(item: item, autoGPU: item.id == fresh) { items = PhotoScanStore.list() } }
        .onAppear { items = PhotoScanStore.list() }
    }

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            FeatureScene(kind: .capture, fps: 24).frame(height: 210)
            VStack(alignment: .leading, spacing: 6) {
                Text("ФОТО‑3D СКАН").font(.caption.weight(.heavy)).tracking(1.4).foregroundStyle(Theme.goldLight)
                Text("Живая 3D‑копия чего угодно").font(.system(.title2, design: .serif, weight: .bold)).foregroundStyle(.white)
                Text((store.aiCapabilities.photo3d
                      ? "Снимите предмет или территорию — видеокарта соберёт точную копию без искажений: фототекстура и размеры в метрах."
                      : "Собирается на iPhone за минуты и бесплатно — с фотографической текстурой и размерами в метрах.").tr)
                    .font(.footnote).foregroundStyle(.white.opacity(0.88)).fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom))
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.goldHairline, lineWidth: 1))
    }

    private var uses: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("ЧТО МОЖНО С МОДЕЛЬЮ").font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.gold)
            useRow("cube.transparent", "Объём кучи или ямы одним касанием", "Песок, щебень, грунт, мусор, котлован: кубометры, тонны, сколько КамАЗов и цена вывоза.")
            useRow("ruler", "Замеры пальцем по модели", "Длина, перепад высот, площадь стены или ската по точкам — когда рулеткой не достать.")
            useRow("arkit", "AR и выгрузка", "Поставить модель в комнату, отправить USDZ / OBJ в Unreal Engine, Blender, SketchUp.")
            useRow("wand.and.stars", "ИИ‑кадр", "Тот же вид как в игре, в кино, ночью, зимой или после ремонта.")
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).panelCard(20)
    }

    private func useRow(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.body.weight(.semibold)).foregroundStyle(Theme.orange).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(text.tr).font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func startTile(icon: String, title: String, text: String, area: Bool) -> some View {
        Button { Haptics.tap(); capture = CaptureRequest(area: area) } label: {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon).font(.title2.weight(.semibold)).foregroundStyle(Theme.orange)
                    .frame(width: 46, height: 46).background(Theme.orange.opacity(0.11), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                Text(title.tr).font(.system(.headline, design: .serif, weight: .bold)).foregroundStyle(Theme.ink)
                Text(text.tr).font(.caption).foregroundStyle(Theme.muted).lineLimit(2)
                Text("Снять в 3D").font(.caption.weight(.bold)).foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 12).padding(.vertical, 6).background(Theme.accentGradient, in: Capsule())
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).panelCard(20)
        }
        .buttonStyle(PremiumCardPressStyle())
    }
}

struct PhotoScanTile: View {
    let item: PhotoScanItem
    @State private var thumb: UIImage?
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Lux.backdrop)
                if let thumb { Image(uiImage: thumb).resizable().scaledToFit().padding(6) } else { ProgressView().tint(Theme.goldLight) }
            }
            .frame(height: 120)
            Text(item.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
            Text(item.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.caption2).foregroundStyle(Theme.muted)
        }
        .padding(10).panelCard(18)
        .task {
            let request = QLThumbnailGenerator.Request(fileAt: PhotoScanStore.model(item.id), size: CGSize(width: 300, height: 240), scale: 2, representationTypes: .thumbnail)
            if let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { thumb = rep.uiImage }
        }
    }
}

// MARK: Съёмка (Object Capture) и сборка модели на iPhone

#if !targetEnvironment(simulator)
@MainActor final class PhotoCaptureModel: ObservableObject {
    enum Phase: Equatable { case capture, processing(Double), failed(String) }
    @Published var session: ObjectCaptureSession?
    @Published var phase: Phase = .capture
    let id = UUID()
    let area: Bool
    var onModel: ((PhotoScanItem) -> Void)?
    private var photogrammetry: PhotogrammetrySession?
    private var cancelling = false
    private var images: URL { PhotoScanStore.folder(id).appendingPathComponent("Images", isDirectory: true) }
    private var checkpoints: URL { PhotoScanStore.folder(id).appendingPathComponent("Checkpoints", isDirectory: true) }

    init(area: Bool) { self.area = area }

    func start() {
        try? FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: checkpoints, withIntermediateDirectories: true)
        let s = ObjectCaptureSession()
        var configuration = ObjectCaptureSession.Configuration()
        configuration.checkpointDirectory = checkpoints
        // Больше кадров с разных сторон — чётче текстура.
        configuration.isOverCaptureEnabled = true
        s.start(imagesDirectory: images, configuration: configuration)
        session = s
        let updates = s.stateUpdates
        Task { [weak self] in
            var completed = false
            for await state in updates {
                if case .completed = state { completed = true; break }
                if case .failed(let error) = state {
                    if self?.cancelling == false { self?.phase = .failed(error.localizedDescription) }
                    return
                }
            }
            if completed { await self?.reconstruct() }
        }
    }

    func cancel() {
        cancelling = true
        session?.cancel()
        session = nil
        photogrammetry?.cancel()
        photogrammetry = nil
        PhotoScanStore.delete(id)
    }

    /// Сборка модели прямо на iPhone (облегчённая детализация — так устроен iOS).
    /// Кадры съёмки остаются — по ним Mac соберёт модель в полном качестве.
    private func reconstruct() async {
        session = nil
        phase = .processing(0)
        let output = PhotoScanStore.model(id)
        // На iPhone Apple собирает только облегчённую детализацию; полная — на сервере с видеокартой или на Mac.
        let made = await build(detail: .reduced, output: output)
        guard made else {
            if case .processing = phase { phase = .failed("Не хватило кадров — снимите ещё круг медленнее и с разной высоты.") }
            return
        }
        let item = PhotoScanItem(id: id, title: (area ? "Территория" : "Предмет").tr, area: area, createdAt: Date())
        PhotoScanStore.save(item)
        try? FileManager.default.removeItem(at: checkpoints)
        Haptics.success()
        onModel?(item)
    }

    private func build(detail: PhotogrammetrySession.Request.Detail, output: URL) async -> Bool {
        var configuration = PhotogrammetrySession.Configuration()
        configuration.checkpointDirectory = checkpoints
        if area { configuration.isObjectMaskingEnabled = false }
        do {
            let p = try PhotogrammetrySession(input: images, configuration: configuration)
            photogrammetry = p
            try p.process(requests: [.modelFile(url: output, detail: detail)])
            var failed = false
            for try await event in p.outputs {
                switch event {
                case .requestProgress(_, let fraction): phase = .processing(fraction)
                case .requestError: failed = true
                case .processingComplete, .processingCancelled:
                    photogrammetry = nil
                    return !failed && FileManager.default.fileExists(atPath: output.path)
                default: break
                }
            }
            return !failed && FileManager.default.fileExists(atPath: output.path)
        } catch {
            photogrammetry = nil
            return false
        }
    }
}

struct PhotoCaptureView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore
    @StateObject private var model: PhotoCaptureModel
    @State private var confirmClose = false
    let onDone: (PhotoScanItem) -> Void

    init(area: Bool, onDone: @escaping (PhotoScanItem) -> Void) {
        _model = StateObject(wrappedValue: PhotoCaptureModel(area: area))
        self.onDone = onDone
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let s = model.session {
                ObjectCaptureView(session: s).ignoresSafeArea()
                VStack(spacing: 10) {
                    if let tip = feedback(s.feedback) {
                        Label(tip.tr, systemImage: "exclamationmark.circle.fill").modifier(CaptureHint(warning: true))
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    Spacer()
                    controls(s)
                }
                .padding(.top, 70).padding(.bottom, 30)
                .animation(.spring(response: 0.35, dampingFraction: 0.85), value: feedback(s.feedback))
            }
            switch model.phase {
            case .processing(let f): processing(f)
            case .failed(let text): failed(text)
            case .capture: EmptyView()
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                Text((model.area ? "Территория" : "Предмет").tr.uppercased()).font(.headline).tracking(2).foregroundStyle(.white)
                Spacer()
                Button {
                    if case .processing = model.phase { confirmClose = true } else { model.cancel(); dismiss() }
                } label: {
                    Image(systemName: "xmark").font(.headline).foregroundStyle(.white).padding(12).background(.black.opacity(0.45), in: Circle())
                }
                .accessibilityLabel("Закрыть")
            }
            .padding(.horizontal, 20).padding(.top, 6)
        }
        .confirmationDialog("Остановить сборку модели?", isPresented: $confirmClose, titleVisibility: .visible) {
            Button("Остановить и удалить", role: .destructive) { model.cancel(); dismiss() }
            Button("Продолжить сборку", role: .cancel) {}
        }
        .onAppear {
            model.onModel = { item in onDone(item); dismiss() }
            UIApplication.shared.isIdleTimerDisabled = true
            if model.session == nil, case .capture = model.phase { model.start() }
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private func feedback(_ f: Set<ObjectCaptureSession.Feedback>) -> String? {
        if f.contains(.movingTooFast) { return "Медленнее — кадры смазываются" }
        if f.contains(.environmentTooDark) { return "Слишком темно — включите свет" }
        if f.contains(.environmentLowLight) { return "Мало света — модель выйдет хуже" }
        if f.contains(.objectTooClose) { return "Слишком близко — отойдите на шаг" }
        if f.contains(.objectTooFar) { return "Далеко — подойдите ближе" }
        if f.contains(.outOfFieldOfView) { return "Предмет ушёл из кадра — наведите камеру" }
        return nil
    }

    @ViewBuilder private func controls(_ s: ObjectCaptureSession) -> some View {
        VStack(spacing: 10) {
            switch s.state {
            case .initializing:
                ProgressView().tint(.white)
            case .ready:
                Text((model.area ? "Встаньте в начале обхода и нажмите «Начать». Идите медленно, снимая всё вокруг." : "Наведите центр экрана на предмет и нажмите «Найти предмет».").tr)
                    .modifier(CaptureHint())
                captureButton(model.area ? "Начать" : "Найти предмет") {
                    if model.area { s.startCapturing() } else { _ = s.startDetecting() }
                }
            case .detecting:
                Text("Подгоните рамку под предмет — потяните за края. Затем «Начать съёмку».").modifier(CaptureHint())
                captureButton("Начать съёмку") { s.startCapturing() }
            case .capturing:
                Group {
                    if s.isPaused { Text("Пауза — кадры не снимаются. Перейдите куда нужно и нажмите «Продолжить»; начните с уже снятого места, чтобы кадры перекрывались.") }
                    else if s.userCompletedScanPass { Text("Круг пройден. Ещё круг выше или ниже — модель будет точнее.") }
                    else if model.area { Text("Идите медленно, снимайте с перекрытием. Лишнее — людей, машины, небо — нейросеть уберёт сама. Кадров: \(s.numberOfShotsTaken)") }
                    else { Text("Медленно обходите по кругу. Кадров: \(s.numberOfShotsTaken)") }
                }
                .modifier(CaptureHint())
                HStack(spacing: 10) {
                    captureButton(s.isPaused ? "Продолжить" : "Пауза", filled: false) {
                        if s.isPaused { s.resume() } else { s.pause() }
                    }
                    .frame(maxWidth: 140)
                    if s.userCompletedScanPass && !model.area && !s.isPaused { captureButton("Ещё круг", filled: false) { s.beginNewScanPass() } }
                    captureButton("Готово — собрать модель") { s.finish() }
                        .disabled(s.numberOfShotsTaken < 20 || s.isPaused).opacity(s.numberOfShotsTaken < 20 || s.isPaused ? 0.5 : 1)
                }
            case .finishing:
                ProgressView().tint(.white)
                Text("Сохраняем кадры…").modifier(CaptureHint())
            default:
                EmptyView()
            }
        }
        .padding(.horizontal, 20)
    }

    private func captureButton(_ title: String, filled: Bool = true, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Text(title.tr).font(.headline).frame(maxWidth: .infinity).padding(.vertical, 16)
                .foregroundStyle(filled ? Theme.onAccent : .white)
                .background(filled ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(.white.opacity(0.18)), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(PremiumPressStyle())
    }

    private func processing(_ f: Double) -> some View {
        VStack(spacing: 18) {
            FeatureScene(kind: .capture, fps: 24).frame(height: 220)
            ProgressView(value: f).tint(Theme.goldLight).frame(width: 240)
            Text("Собираем фото‑модель…".tr + " \(Int(f * 100)) %").font(.headline).foregroundStyle(.white).monospacedDigit()
            Text((store.aiCapabilities.photo3d
                  ? "Сначала быстрый черновик на iPhone (2–10 минут), затем видеокарта соберёт модель в полном качестве — без искажений и «плывущих» краёв."
                  : "Всё считается на iPhone, бесплатно. Обычно 2–10 минут — не сворачивайте приложение.").tr).font(.footnote).foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center).padding(.horizontal, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black.opacity(0.92))
    }

    private func failed(_ text: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill").font(.largeTitle).foregroundStyle(Theme.goldLight)
            Text(text.tr).foregroundStyle(.white).multilineTextAlignment(.center).padding(.horizontal, 30)
            Button("Закрыть") { model.cancel(); dismiss() }.font(.headline).foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black.opacity(0.9))
    }
}
#else
/// Симулятор: камеры и лидара нет — только объяснение.
struct PhotoCaptureView: View {
    @Environment(\.dismiss) private var dismiss
    let area: Bool
    let onDone: (PhotoScanItem) -> Void
    var body: some View {
        VStack(spacing: 16) {
            InfoNote(text: "Съёмка работает на iPhone Pro (12 Pro и новее).")
            Button("Закрыть") { dismiss() }
        }
        .padding(30)
    }
}
#endif

private struct CaptureHint: ViewModifier {
    var warning = false
    func body(content: Content) -> some View {
        content.font(.subheadline.weight(.semibold)).foregroundStyle(warning ? Theme.ink : .white).multilineTextAlignment(.center)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(warning ? AnyShapeStyle(Lux.goldGradient) : AnyShapeStyle(Color.black.opacity(0.5)), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: Модель: смотреть, мерить, объём, выгрузка

@MainActor final class PhotoModelController: ObservableObject {
    let scene: SCNScene?
    private let overlay = SCNNode()
    private(set) var vertices: [P3] = []
    private(set) var triangles: [(Int, Int, Int)] = []
    @Published var points: [P3] = []
    @Published var heap: MeshMeasure.Heap?
    @Published var heapMissed = false
    @Published var pit = false
    weak var view: SCNView?

    init(url: URL) {
        scene = try? SCNScene(url: url, options: nil)
        if let root = scene?.rootNode {
            // Чёткая фототекстура: мип‑уровни и анизотропная фильтрация.
            root.enumerateHierarchy { node, _ in
                for material in node.geometry?.materials ?? [] {
                    for property in [material.diffuse, material.normal, material.roughness, material.ambientOcclusion] {
                        property.mipFilter = .linear
                        property.minificationFilter = .linear
                        property.magnificationFilter = .linear
                        property.maxAnisotropy = 16
                    }
                }
            }
            (vertices, triangles) = Self.geometry(of: root)
            overlay.name = "overlay"
            root.addChildNode(overlay)
        }
    }

    /// Треугольники модели в мировых координатах сцены — тех же, что и у касаний (hit test).
    private static func geometry(of root: SCNNode) -> ([P3], [(Int, Int, Int)]) {
        var verts: [P3] = [], tris: [(Int, Int, Int)] = []
        root.enumerateHierarchy { node, _ in
            guard let g = node.geometry, let src = g.sources(for: .vertex).first, src.usesFloatComponents else { return }
            let m = node.simdWorldTransform
            let first = verts.count
            let count = src.vectorCount, step = src.dataStride, offset = src.dataOffset, size = src.bytesPerComponent
            src.data.withUnsafeBytes { raw in
                for i in 0..<count {
                    let o = offset + i * step
                    guard o + 3 * size <= raw.count else { break }
                    let p: SIMD3<Float> = size == 8
                        ? SIMD3(Float(raw.loadUnaligned(fromByteOffset: o, as: Double.self)), Float(raw.loadUnaligned(fromByteOffset: o + 8, as: Double.self)), Float(raw.loadUnaligned(fromByteOffset: o + 16, as: Double.self)))
                        : SIMD3(raw.loadUnaligned(fromByteOffset: o, as: Float.self), raw.loadUnaligned(fromByteOffset: o + 4, as: Float.self), raw.loadUnaligned(fromByteOffset: o + 8, as: Float.self))
                    let w = m * SIMD4<Float>(p, 1)
                    verts.append(P3(x: Double(w.x), y: Double(w.y), z: Double(w.z)))
                }
            }
            let added = verts.count - first
            for e in g.elements where e.primitiveType == .triangles {
                let bytes = e.bytesPerIndex, n = e.primitiveCount * 3
                e.data.withUnsafeBytes { raw in
                    guard raw.count >= n * bytes else { return }
                    func index(_ k: Int) -> Int {
                        switch bytes {
                        case 1: return Int(raw.load(fromByteOffset: k, as: UInt8.self))
                        case 2: return Int(raw.loadUnaligned(fromByteOffset: k * 2, as: UInt16.self))
                        default: return Int(raw.loadUnaligned(fromByteOffset: k * 4, as: UInt32.self))
                        }
                    }
                    for k in stride(from: 0, to: n, by: 3) {
                        let a = index(k), b = index(k + 1), c = index(k + 2)
                        guard a < added, b < added, c < added else { continue }
                        tris.append((first + a, first + b, first + c))
                    }
                }
            }
        }
        return (verts, tris)
    }

    // Замер: точки и отрезки.
    func addPoint(_ p: P3) {
        points.append(p)
        overlay.addChildNode(dot(p))
        if points.count >= 2 { overlay.addChildNode(segment(points[points.count - 2], p)) }
    }

    func clear() {
        points = []
        heap = nil
        heapMissed = false
        pit = false
        overlay.childNodes.forEach { $0.removeFromParentNode() }
    }

    // Объём: куча по касанию, подошва обводится на модели.
    func measureHeap(at p: P3) {
        clear()
        guard let found = MeshMeasure.heapOrPit(vertices, triangles: triangles, seed: P2(x: p.x, z: p.z)) else {
            heapMissed = true
            return
        }
        let h = found.heap
        heap = h
        pit = found.pit
        let ring = h.toe.map { P3(x: $0.x, y: $0.y + 0.015, z: $0.z) }
        for i in ring.indices { overlay.addChildNode(segment(ring[i], ring[(i + 1) % ring.count], radius: 0.012)) }
        overlay.addChildNode(fan(ring))
        overlay.addChildNode(dot(p))
    }

    private func material(_ color: UIColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.diffuse.contents = color
        m.lightingModel = .constant
        m.isDoubleSided = true
        return m
    }
    private func dot(_ p: P3) -> SCNNode {
        let s = SCNSphere(radius: 0.03); s.firstMaterial = material(.systemYellow)
        let n = SCNNode(geometry: s); n.simdPosition = SIMD3(Float(p.x), Float(p.y), Float(p.z)); n.renderingOrder = 10
        return n
    }
    private func segment(_ a: P3, _ b: P3, radius: CGFloat = 0.01) -> SCNNode {
        let line = SCNCylinder(radius: radius, height: CGFloat((b - a).length)); line.firstMaterial = material(.systemYellow)
        let n = SCNNode(geometry: line)
        n.simdPosition = SIMD3(Float((a.x + b.x) / 2), Float((a.y + b.y) / 2), Float((a.z + b.z) / 2))
        let d = (b - a).unit
        n.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: SIMD3<Float>(Float(d.x), Float(d.y), Float(d.z)))
        return n
    }
    /// Полупрозрачное основание кучи — плоскость, от которой считается объём.
    private func fan(_ ring: [P3]) -> SCNNode {
        let k = Double(ring.count)
        let cx = ring.map(\.x).reduce(0, +) / k, cy = ring.map(\.y).reduce(0, +) / k, cz = ring.map(\.z).reduce(0, +) / k
        var pts = [SCNVector3(Float(cx), Float(cy), Float(cz))] + ring.map { SCNVector3(Float($0.x), Float($0.y), Float($0.z)) }
        pts.append(pts[1])
        var idx: [Int32] = []
        for i in 1..<(pts.count - 1) { idx += [0, Int32(i), Int32(i + 1)] }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: pts)], elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        let m = material(UIColor.systemYellow.withAlphaComponent(0.22)); m.writesToDepthBuffer = false
        g.firstMaterial = m
        return SCNNode(geometry: g)
    }
}

struct PhotoModelSceneView: UIViewRepresentable {
    @ObservedObject var controller: PhotoModelController
    let onTap: (P3) -> Void

    final class Coordinator: NSObject {
        var onTap: (P3) -> Void
        init(_ onTap: @escaping (P3) -> Void) { self.onTap = onTap }
        @objc func tap(_ g: UITapGestureRecognizer) {
            guard let view = g.view as? SCNView else { return }
            let hits = view.hitTest(g.location(in: view), options: [.searchMode: SCNHitTestSearchMode.all.rawValue])
            guard let hit = hits.first(where: { !Self.isOverlay($0.node) }) else { return }
            onTap(P3(x: Double(hit.worldCoordinates.x), y: Double(hit.worldCoordinates.y), z: Double(hit.worldCoordinates.z)))
        }
        static func isOverlay(_ node: SCNNode) -> Bool {
            var n: SCNNode? = node
            while let current = n { if current.name == "overlay" { return true }; n = current.parent }
            return false
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(onTap) }
    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = controller.scene
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = true
        view.antialiasingMode = .multisampling4X
        view.backgroundColor = UIColor(red: 0.07, green: 0.12, blue: 0.10, alpha: 1)
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.inertiaEnabled = true
        // Начальный вид — сверху под углом, модель целиком в кадре.
        if let root = controller.scene?.rootNode {
            let (lo, hi) = root.boundingBox
            let center = SCNVector3((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, (lo.z + hi.z) / 2)
            let size = max(hi.x - lo.x, hi.y - lo.y, hi.z - lo.z)
            if size > 0 {
                let camera = SCNCamera()
                camera.zNear = 0.01
                camera.zFar = Double(size) * 30
                let node = SCNNode()
                node.camera = camera
                node.position = SCNVector3(center.x, center.y + size * 0.6, center.z + size * 0.85)
                node.look(at: center)
                root.addChildNode(node)
                view.pointOfView = node
                view.defaultCameraController.target = center
            }
        }
        view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:))))
        controller.view = view
        return view
    }
    func updateUIView(_ view: SCNView, context: Context) { context.coordinator.onTap = onTap }
}

struct PhotoModelView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let item: PhotoScanItem
    var onChange: () -> Void
    @StateObject private var controller: PhotoModelController
    @State private var tool: Tool
    private let demoTap: P3?
    @State private var arURL: URL?
    @State private var shareURL: URL?
    @State private var objURL: URL?
    @State private var styled: UIImage?
    @State private var styling = false
    @State private var note: String?
    @State private var title: String
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var confirmDelete = false
    @State private var photos: (url: URL, megabytes: Int)?
    @State private var gpuProgress: Double?
    @State private var gpuStage = ""
    @State private var confirmGPU = false
    @State private var gpuDone: String?
    @AppStorage("photoScan.material") private var materialIndex = 0
    @AppStorage("photoScan.tripPrice") private var tripPrice = 0.0

    enum Tool: String, CaseIterable, Identifiable { case look, measure, volume; var id: String { rawValue } }
    /// Насыпная плотность, т/м³ — для тонн и машин.
    static let materials: [(name: String, density: Double)] = [("Песок", 1.6), ("Щебень", 1.5), ("Грунт", 1.7), ("Строительный мусор", 1.2), ("Снег", 0.4)]

    /// Открыта сразу после съёмки: полная сборка на видеокарте запускается сама.
    private let autoGPU: Bool

    init(item: PhotoScanItem, initialTool: Tool = .look, demoTap: P3? = nil, autoGPU: Bool = false, onChange: @escaping () -> Void = {}) {
        self.item = item
        self.autoGPU = autoGPU
        self.onChange = onChange
        self.demoTap = demoTap
        _controller = StateObject(wrappedValue: PhotoModelController(url: PhotoScanStore.model(item.id)))
        _tool = State(initialValue: initialTool)
        _title = State(initialValue: item.title)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ZStack(alignment: .bottomLeading) {
                    PhotoModelSceneView(controller: controller) { p in
                        switch tool {
                        case .measure: controller.addPoint(p); Haptics.tap()
                        case .volume: controller.measureHeap(at: p); if controller.heap == nil { Haptics.tap() } else { Haptics.success() }
                        case .look: break
                        }
                    }
                    if tool != .look {
                        Text((tool == .measure ? "Касайтесь точек на модели" : "Коснитесь кучи или ямы").tr)
                            .font(.caption.weight(.semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 6).background(.black.opacity(0.45), in: Capsule())
                            .padding(12).allowsHitTesting(false)
                    }
                }
                .frame(height: 400).clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.goldHairline, lineWidth: 1))
                if let gpuProgress {
                    // Сразу видно, что полное качество уже собирается (подробности — ниже, в «Максимальное качество»).
                    HStack(spacing: 10) {
                        ProgressView(value: gpuProgress).tint(Theme.gold).frame(width: 70)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Видеокарта собирает полное качество").font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                            Text(gpuStage).font(.caption2).foregroundStyle(Theme.muted).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12).panelCard(14)
                } else if let gpuDone {
                    Label(gpuDone, systemImage: "checkmark.seal.fill").font(.footnote.weight(.semibold)).foregroundStyle(Theme.success)
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading).panelCard(14)
                }
                Picker("", selection: $tool) {
                    Label("Смотреть", systemImage: "hand.draw").tag(Tool.look)
                    Label("Замер", systemImage: "ruler").tag(Tool.measure)
                    Label("Объём", systemImage: "cube.transparent").tag(Tool.volume)
                }
                .pickerStyle(.segmented)
                .onChange(of: tool) { _, _ in controller.clear() }
                toolCard.animation(.spring(response: 0.35, dampingFraction: 0.85), value: controller.points.count)
                actions
                if let styled {
                    Image(uiImage: styled).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    ShareLink(item: Image(uiImage: styled), preview: SharePreview(title, image: Image(uiImage: styled))) { SecondaryActionLabel(title: "Отправить картинку", icon: "square.and.arrow.up") }
                        .buttonStyle(PremiumPressStyle())
                    SavePictureToObjectButton(image: styled, title: title)
                }
                if let note { Text(note.tr).font(.caption).foregroundStyle(Theme.danger) }
                SaveToObjectButton(kind: .photoScan, id: item.id.uuidString, title: title, subtitle: item.createdAt.formatted(date: .abbreviated, time: .omitted))
            }
            .padding(16)
        }
        .background(Theme.background)
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { newTitle = title; renaming = true } label: { Label("Переименовать", systemImage: "pencil") }
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Удалить модель", systemImage: "trash") }
                } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel("Ещё")
            }
        }
        .quickLookPreview($arURL)
        .alert("Название модели", isPresented: $renaming) {
            TextField("Например, «Куча песка у ворот»", text: $newTitle)
            Button("Сохранить") { rename() }
            Button("Отмена", role: .cancel) {}
        }
        .confirmationDialog("Удалить 3D‑модель?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { PhotoScanStore.delete(item.id); onChange(); dismiss() }
        }
        .confirmationDialog(gpuQuestion, isPresented: $confirmGPU, titleVisibility: .visible) {
            Button("Собрать на видеокарте") { Task { await buildOnGPU() } }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text(String(format: "Отправим %lld кадров (%lld МБ) — лучше по Wi‑Fi. Сборка 5–15 минут; модель iPhone сохранится как запасная. Если не получится — кредиты вернутся.".tr,
                        min(400, PhotoScanStore.imageFiles(item.id).count), photos?.megabytes ?? 0))
        }
        .task {
            shareURL = namedCopy()
            photos = PhotoScanStore.photos(item.id)
            if tripPrice == 0 { tripPrice = CalculationEngine.currencySymbol == "₽" ? 6000 : 450 }
            if let demoTap { controller.measureHeap(at: demoTap) }
            if let job = PhotoScanStore.gpuJob(item.id) { await follow(job) }
            else if autoGPU, store.aiCapabilities.photo3d, gpuProgress == nil, gpuDone == nil, PhotoScanStore.imageFiles(item.id).count >= 12 {
                // Не привязываем к экрану: отправка кадров продолжится, даже если человек перейдёт на другой экран.
                Task { await buildOnGPU() }
            }
        }
    }

    // MARK: Сборка на видеокарте

    private var gpuQuestion: String {
        guard let credits = BillingCenter.shared.credits(for: "photo3d"), BillingCenter.shared.me?.enabled == true else { return "Собрать модель на видеокарте?".tr }
        return String(format: "Собрать модель на видеокарте — %lld кредитов?".tr, credits)
    }

    /// Наибольший габарит модели iPhone, м — видеокарта соберёт в том же масштабе (размеры из лидара).
    private var modelSize: Double {
        guard let first = controller.vertices.first else { return 0 }
        var lo = first, hi = first
        for p in controller.vertices {
            lo = P3(x: min(lo.x, p.x), y: min(lo.y, p.y), z: min(lo.z, p.z))
            hi = P3(x: max(hi.x, p.x), y: max(hi.y, p.y), z: max(hi.z, p.z))
        }
        return max(hi.x - lo.x, hi.y - lo.y, hi.z - lo.z)
    }

    private func buildOnGPU() async {
        guard let client = GPUMediaClient.shared, gpuProgress == nil else { return }
        let files = Array(PhotoScanStore.imageFiles(item.id).prefix(400))
        guard files.count >= 12 else { note = "Мало кадров для сборки — снимите модель ещё раз.".tr; return }
        note = nil
        gpuProgress = 0.01
        gpuStage = "Отправляем кадры".tr
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false }
        do {
            let job = try await client.photo3dCreate()
            for (index, url) in files.enumerated() {
                guard let image = UIImage(contentsOfFile: url.path), let jpeg = GPUMediaClient.jpeg(image, maxSide: 3200) else { continue }
                try await client.photo3dUpload(job, index: index, jpeg: jpeg)
                gpuProgress = 0.02 + 0.28 * Double(index + 1) / Double(files.count)
                gpuStage = String(format: "Отправляем кадры: %lld из %lld".tr, index + 1, files.count)
            }
            _ = try await client.photo3dStart(job, scaleTo: modelSize)
            PhotoScanStore.setGPUJob(job, for: item.id)
            await follow(job)
        } catch {
            gpuProgress = nil
            note = error.localizedDescription
            HelperCenter.shared.failed(error, action: "Фото‑3D скан на видеокарте")
        }
    }

    /// Следим за сборкой; готово — модель видеокарты заменяет модель iPhone (та остаётся запасной).
    private func follow(_ job: String) async {
        guard let client = GPUMediaClient.shared else { return }
        gpuProgress = max(gpuProgress ?? 0, 0.3)
        if gpuStage.isEmpty { gpuStage = "Видеокарта собирает модель".tr }
        while !Task.isCancelled {
            if let state = try? await client.photo3dStatus(job) {
                if state.status == "done" {
                    gpuStage = "Забираем модель".tr
                    do {
                        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("gpu-\(job).usdz")
                        try await client.photo3dModel(job, to: temp)
                        let model = PhotoScanStore.model(item.id)
                        let backup = PhotoScanStore.folder(item.id).appendingPathComponent("model-iphone.usdz")
                        if !FileManager.default.fileExists(atPath: backup.path) { try? FileManager.default.copyItem(at: model, to: backup) }
                        try? FileManager.default.removeItem(at: model)
                        try FileManager.default.moveItem(at: temp, to: model)
                        PhotoScanStore.setGPUJob(nil, for: item.id)
                        gpuProgress = nil
                        Haptics.success()
                        store.registerMeaningfulAction()
                        gpuDone = "Готово: модель собрана на видеокарте в полном качестве. Откройте её заново, чтобы увидеть.".tr
                        onChange()
                    } catch {
                        gpuProgress = nil
                        note = error.localizedDescription
                    }
                    return
                }
                if state.status == "failed" {
                    PhotoScanStore.setGPUJob(nil, for: item.id)
                    gpuProgress = nil
                    note = state.error ?? "Сборка не удалась — кредиты не списаны.".tr
                    return
                }
                gpuProgress = 0.3 + 0.7 * min(1, max(0, state.progress))
                gpuStage = GPUMediaClient.photo3dStage(state)
            }
            try? await Task.sleep(nanoseconds: 8_000_000_000)
        }
    }

    // MARK: Инструменты

    @ViewBuilder private var toolCard: some View {
        switch tool {
        case .look:
            VStack(alignment: .leading, spacing: 6) {
                Text("Крутите одним пальцем, приближайте двумя.").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text("«Замер» — касайтесь точек на модели. «Объём» — коснитесь кучи: границу найдём сами.").font(.caption).foregroundStyle(Theme.muted)
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).panelCard(16)
        case .measure:
            measureCard
        case .volume:
            volumeCard
        }
    }

    private var measureCard: some View {
        let pts = controller.points
        return VStack(alignment: .leading, spacing: 8) {
            if pts.count >= 2 {
                let a = pts[pts.count - 2], b = pts[pts.count - 1]
                Text(Units.length((b - a).length)).font(.system(.largeTitle, design: .rounded, weight: .bold)).monospacedDigit().foregroundStyle(Theme.ink)
                    .contentTransition(.numericText())
                let horizontal = P2(x: b.x - a.x, z: b.z - a.z).length
                Text(Self.segmentInfo(horizontal: horizontal, rise: abs(b.y - a.y)))
                    .font(.caption).foregroundStyle(Theme.muted)
                if pts.count > 2 {
                    Text(Self.polygonInfo(pts)).font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text((pts.isEmpty ? "Коснитесь первой точки на модели." : "Теперь вторую — покажем расстояние.").tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text("Точность — как у модели: обычно 1–2 см на метр. Для закупки перепроверяйте рулеткой.").font(.caption).foregroundStyle(Theme.muted)
            }
            if !pts.isEmpty {
                Button { controller.clear() } label: { Label("Начать заново", systemImage: "arrow.counterclockwise") }.font(.caption.weight(.semibold))
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).panelCard(16)
    }

    private var volumeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let h = controller.heap {
                let material = Self.materials[min(materialIndex, Self.materials.count - 1)]
                let loose = controller.pit ? h.volume * MeshMeasure.swell : h.volume
                let small = MeshMeasure.trucks(loose, body: Self.truckSmall), big = MeshMeasure.trucks(loose, body: Self.truckBig)
                Label((controller.pit ? "Яма / котлован — объём выемки" : "Куча — объём над землёй").tr, systemImage: controller.pit ? "arrow.down.to.line" : "arrow.up.to.line")
                    .font(.caption.weight(.bold)).foregroundStyle(Theme.gold)
                HStack(alignment: .firstTextBaseline) {
                    Text(Units.volume(h.volume)).font(.system(.largeTitle, design: .rounded, weight: .bold)).monospacedDigit().foregroundStyle(Theme.ink)
                    Spacer()
                    Text("≈ " + Units.weight(h.volume * material.density)).font(.system(.title3, design: .rounded, weight: .semibold)).foregroundStyle(Theme.orange)
                }
                Menu {
                    ForEach(Self.materials.indices, id: \.self) { i in
                        Button(Self.materialTitle(i, separator: " — ")) { materialIndex = i }
                    }
                } label: {
                    let label = Self.materialTitle(min(materialIndex, Self.materials.count - 1), separator: " · ")
                    Label(label, systemImage: "chevron.up.chevron.down").font(.caption.weight(.semibold))
                }
                Divider()
                HStack(spacing: 10) {
                    truckTile(Self.truckLabel(small: true), small)
                    truckTile(Self.truckLabel(small: false), big)
                }
                HStack {
                    Text("Рейс".tr + " " + Self.truckLabel(small: true)).font(.caption).foregroundStyle(Theme.muted)
                    TextField("Цена", value: $tripPrice, format: .number).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                        .font(.subheadline.weight(.semibold)).frame(maxWidth: 110)
                    Text(CalculationEngine.currencySymbol).font(.caption).foregroundStyle(Theme.muted)
                    Spacer()
                    Text("Вывоз".tr + " ≈ " + CalculationEngine.money(Double(small) * tripPrice)).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                }
                if controller.pit {
                    Text("Грунт в кузове рыхлее: машины посчитаны с коэффициентом разрыхления 1,25.").font(.caption2).foregroundStyle(Theme.muted)
                }
                Text(heapFacts(h)).font(.caption2).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                ShareLink(item: heapText(h, material: material, trucks: small)) { Label("Отправить расчёт", systemImage: "square.and.arrow.up").font(.caption.weight(.semibold)) }
            } else if controller.heapMissed {
                Text("Здесь не видно ни кучи, ни ямы — коснитесь ближе к вершине кучи или ко дну ямы.").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text("Земля вокруг кучи должна попасть в съёмку хотя бы на полметра.").font(.caption).foregroundStyle(Theme.muted)
            } else {
                Text("Коснитесь кучи или ямы на модели.").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text("Границу найдём сами — по склонам, и на участке с уклоном тоже. Покажем кубометры, тонны, сколько машин и цену вывоза; для ямы — объём выемки с учётом разрыхления грунта.")
                    .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).panelCard(16)
    }

    private func truckTile(_ body: String, _ trips: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "truck.box.fill").foregroundStyle(Theme.orange)
            VStack(alignment: .leading, spacing: 0) {
                Text("\(trips) × \(body)").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).monospacedDigit()
                Text("рейсов с запасом").font(.caption2).foregroundStyle(Theme.muted).lineLimit(1)
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    /// Кузов самосвала: 10 и 20 м³ (КамАЗ, Shacman) или 10 и 20 yd³ в США.
    static var truckSmall: Double { Units.imperial ? 10 / 1.30795 : 10 }
    static var truckBig: Double { Units.imperial ? 20 / 1.30795 : 20 }
    static func truckLabel(small: Bool) -> String { Units.imperial ? (small ? "10 yd³" : "20 yd³") : (small ? "10 " : "20 ") + "м³".tr }

    static func materialTitle(_ i: Int, separator: String) -> String {
        let name: String = materials[i].name.tr
        let density: String = HouseTakeoff.fmt(materials[i].density, 1) + " " + "т/м³".tr
        return name + separator + density
    }

    private func heapFacts(_ h: MeshMeasure.Heap) -> String {
        let pit = controller.pit
        let base: String = (pit ? "Площадь ямы" : "Основание кучи").tr + " " + Units.area(h.footprint)
        let size: String = (pit ? "глубина" : "высота").tr + " " + Units.length(h.height)
        let slope: String = "уклон земли".tr + " \(Int(h.slopePct.rounded())) %"
        let surface: String = Units.area(h.surface)
        let cover: String = "поверхность".tr + " " + surface + " " + "(столько плёнки укрыть)".tr
        return [base, size, slope, cover].joined(separator: " · ")
    }

    private func heapText(_ h: MeshMeasure.Heap, material: (name: String, density: Double), trucks: Int) -> String {
        let pit = controller.pit
        let head: String = title + " — " + material.name.tr
        let tons: String = Units.weight(h.volume * material.density)
        let volume: String = "Объём".tr + ": " + Units.volume(h.volume) + " ≈ " + tons
        let base: String = (pit ? "Площадь ямы" : "Основание кучи").tr + ": " + Units.area(h.footprint)
        let size: String = (pit ? "глубина" : "высота").tr + " " + Units.length(h.height)
        let money: String = CalculationEngine.money(Double(trucks) * tripPrice)
        let truck: String = "\(trucks) × " + Self.truckLabel(small: true)
        let haul: String = "Вывоз".tr + ": " + truck + " ≈ " + money
        let footer: String = "Посчитано по фото‑3D модели в".tr + " " + Brand.name
        return [head, volume, base + ", " + size, haul, footer].joined(separator: "\n")
    }

    static func segmentInfo(horizontal: Double, rise: Double) -> String {
        let h: String = "по горизонтали".tr + " " + Units.length(horizontal)
        let r: String = "перепад высот".tr + " " + Units.length(rise)
        return h + " · " + r
    }

    /// Ломаная, площадь по точкам (стена, скат — в их плоскости) и площадь в плане.
    static func polygonInfo(_ pts: [P3]) -> String {
        var total = 0.0
        for i in 1..<pts.count { total += (pts[i] - pts[i - 1]).length }
        let line: String = "Вся ломаная:".tr + " " + Units.length(total)
        let face: String = "Площадь по точкам (стена, скат):".tr + " " + Units.area(MeshMeasure.polygonArea(pts), digits: 2)
        let plan: String = "площадь контура (план):".tr + " " + Units.area(planArea(pts), digits: 2)
        return [line, face, plan].joined(separator: " · ")
    }

    static func planArea(_ p: [P3]) -> Double {
        guard p.count >= 3 else { return 0 }
        var s = 0.0
        for i in p.indices { let a = p[i], b = p[(i + 1) % p.count]; s += a.x * b.z - b.x * a.z }
        return abs(s) / 2
    }

    // MARK: Действия

    private var actions: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button { arURL = PhotoScanStore.model(item.id) } label: { SecondaryActionLabel(title: "В комнату", icon: "arkit") }
                ShareLink(item: shareURL ?? PhotoScanStore.model(item.id)) { SecondaryActionLabel(title: "Отправить", icon: "square.and.arrow.up") }
                Button { objURL = exportOBJ() } label: { SecondaryActionLabel(title: "OBJ", icon: "shippingbox") }
            }
            .buttonStyle(PremiumPressStyle())
            if let objURL {
                ShareLink(item: objURL) { Label("Отправить OBJ", systemImage: "square.and.arrow.up").font(.caption.weight(.semibold)) }
            }
            Text("USDZ с фототекстурой открывают Unreal Engine 5 (плагин USD), Blender, Reality Composer; OBJ — SketchUp, ArchiCAD, 3ds Max. Размеры — в метрах.")
                .font(.caption2).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading)
            if let photos {
                VStack(alignment: .leading, spacing: 8) {
                    Text("МАКСИМАЛЬНОЕ КАЧЕСТВО").font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.gold)
                    if store.aiCapabilities.photo3d {
                        Text("На iPhone модель собирается облегчённой. Видеокарта сервера соберёт её из тех же кадров в полной детализации, с чёткой фототекстурой и тем же масштабом.")
                            .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                        if let gpuDone {
                            Label(gpuDone, systemImage: "checkmark.seal.fill").font(.caption.weight(.semibold)).foregroundStyle(Theme.success)
                        }
                        if let gpuProgress {
                            VStack(alignment: .leading, spacing: 6) {
                                ProgressView(value: gpuProgress).tint(Theme.gold)
                                Text(gpuStage).font(.caption.weight(.semibold))
                                Text("Можно закрыть экран — сборка продолжится, результат появится здесь.").font(.caption2).foregroundStyle(Theme.muted)
                            }
                        } else if gpuDone == nil {
                            Button { confirmGPU = true } label: {
                                HStack {
                                    Image(systemName: "cpu")
                                    Text("Собрать на видеокарте").fontWeight(.semibold)
                                    Spacer()
                                    Text("5–15 мин").font(.caption)
                                }
                                .padding(14).foregroundStyle(Theme.onAccent)
                                .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(PremiumPressStyle())
                        }
                    } else {
                        Text("На iPhone модель собирается облегчённой. Отправьте кадры на Mac — в Reality Composer Pro (бесплатно) получится полная детализация с текстурами до 8K.")
                            .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 10) {
                        ShareLink(item: photos.url) { SecondaryActionLabel(title: "Кадры для Mac", icon: "desktopcomputer") }
                        Button { PhotoScanStore.deletePhotos(item.id); self.photos = nil } label: {
                            SecondaryActionLabel(title: String(format: "Удалить кадры (%lld МБ)".tr, photos.megabytes), icon: "trash")
                        }
                        .disabled(gpuProgress != nil)
                    }
                    .buttonStyle(PremiumPressStyle())
                }
                .padding(14).panelCard(16)
            }
            Menu {
                ForEach(Self.styles, id: \.0) { style in Button(style.0.tr) { Task { await restyle(style.1) } } }
            } label: {
                SecondaryActionLabel(title: styling ? "Рисуем…" : "ИИ‑кадр: как в игре, кино, ночь…", icon: "wand.and.stars")
            }
            .disabled(styling)
            PaidNote(kind: "imageEdit")
        }
    }

    static let styles: [(String, String)] = [
        ("Как в игре (Unreal Engine)", "Turn this 3D scan view into a cinematic AAA video game screenshot in Unreal Engine 5 style: dramatic lighting, volumetric light, ultra detailed, keep the same composition, objects and geometry."),
        ("Кино", "Turn this 3D scan view into a cinematic movie still: anamorphic lens, film grain, golden hour light, keep the same composition, objects and geometry."),
        ("Ночь с фонарями", "Show this same scene at night with warm street lights and soft lamps, photorealistic, keep the same composition, objects and geometry."),
        ("Зима", "Show this same scene in winter with fresh snow and soft overcast light, photorealistic, keep the same composition, objects and geometry."),
        ("После ремонта", "Show this same place after a high-quality renovation: clean surfaces, new finishes, tidy, realistic architectural photo, keep the same composition and geometry."),
    ]

    private func restyle(_ prompt: String) async {
        guard let view = controller.view else { return }
        styling = true; note = nil
        defer { styling = false }
        do {
            let image = try await store.photorealRender(view.snapshot(), prompt: prompt).image
            withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { styled = image }
            Haptics.success()
        } catch { note = error.localizedDescription }
    }

    /// Копия модели с понятным именем — «Куча песка.usdz», а не model.usdz.
    private func namedCopy() -> URL? {
        let safe = title.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespaces)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe.isEmpty ? "model" : safe).usdz")
        try? FileManager.default.removeItem(at: url)
        do { try FileManager.default.copyItem(at: PhotoScanStore.model(item.id), to: url); return url } catch { return nil }
    }

    private func exportOBJ() -> URL? {
        let asset = MDLAsset(url: PhotoScanStore.model(item.id))
        let safe = title.replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe).obj")
        try? FileManager.default.removeItem(at: url)
        do { try asset.export(to: url); Haptics.success(); return url } catch { note = "Не получилось выгрузить OBJ — отправьте USDZ."; return nil }
    }

    private func rename() {
        let name = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        title = name
        var updated = item; updated.title = name
        PhotoScanStore.save(updated)
        if let object = ObjectLinks.shared.object(of: .photoScan, id: item.id.uuidString) {
            ObjectLinks.shared.link(.photoScan, id: item.id.uuidString, to: object, title: name)
        }
        shareURL = namedCopy()
        onChange()
    }
}

#if DEBUG
extension PhotoScanStore {
    /// Демо для снимков экрана: куча песка R = 2,5 м, H = 1,6 м на неровной земле (≈ 15,7 м³).
    static func sample() -> PhotoScanItem {
        let id = UUID(uuidString: "00000000-0000-0000-0000-00000000D3D0")!
        let item = PhotoScanItem(id: id, title: "Куча песка", area: true, createdAt: Date())
        guard !FileManager.default.fileExists(atPath: model(id).path) else { return item }
        let n = 120, size = 10.0
        func y(_ x: Double, _ z: Double) -> Double {
            let q = (x * x + z * z) / 6.25
            return 0.04 * sin(x * 1.3) * cos(z * 0.9) + 0.01 * sin(x * 17) * cos(z * 13) + (q < 1 ? 1.6 * (1 - q) : 0)
        }
        var pos: [SCNVector3] = [], nor: [SCNVector3] = []
        for j in 0...n { for i in 0...n {
            let x = -size / 2 + size * Double(i) / Double(n), z = -size / 2 + size * Double(j) / Double(n), e = 0.01
            pos.append(SCNVector3(Float(x), Float(y(x, z)), Float(z)))
            let nx = -(y(x + e, z) - y(x - e, z)) / (2 * e), nz = -(y(x, z + e) - y(x, z - e)) / (2 * e)
            let l = (nx * nx + 1 + nz * nz).squareRoot()
            nor.append(SCNVector3(Float(nx / l), Float(1 / l), Float(nz / l)))
        } }
        var sand: [Int32] = [], ground: [Int32] = []
        for j in 0..<n { for i in 0..<n {
            let a = Int32(j * (n + 1) + i), b = a + 1, c = a + Int32(n) + 2, d = a + Int32(n) + 1
            let x = -size / 2 + size * (Double(i) + 0.5) / Double(n), z = -size / 2 + size * (Double(j) + 0.5) / Double(n)
            if x * x + z * z < 6.5 { sand += [a, d, c, a, c, b] } else { ground += [a, d, c, a, c, b] }
        } }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: pos), SCNGeometrySource(normals: nor)],
                            elements: [SCNGeometryElement(indices: sand, primitiveType: .triangles), SCNGeometryElement(indices: ground, primitiveType: .triangles)])
        let s = SCNMaterial(); s.diffuse.contents = UIColor(red: 0.85, green: 0.72, blue: 0.48, alpha: 1); s.roughness.contents = 0.9
        let m = SCNMaterial(); m.diffuse.contents = UIColor(red: 0.36, green: 0.42, blue: 0.27, alpha: 1); m.roughness.contents = 1
        g.materials = [s, m]
        let scene = SCNScene()
        scene.rootNode.addChildNode(SCNNode(geometry: g))
        _ = scene.write(to: model(id), options: nil, delegate: nil, progressHandler: nil)
        save(item)
        return item
    }
}
#endif
