import SwiftUI
import RealityKit
import SceneKit
import ModelIO
import QuickLook
import QuickLookThumbnailing

// MARK: - «Скан предметов и участка» (раньше «Фото‑3D скан»): фотореалистичная 3D‑копия предмета, кучи, двора (Apple Object Capture, сборка прямо на iPhone),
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
    /// Модель до правки руками (чтобы вернуть).
    static func original(_ id: UUID) -> URL { folder(id).appendingPathComponent("model-original.usdz") }
    /// Кадры съёмки (для сборки на Mac в полном качестве), если остались; размер, МБ.
    static func photos(_ id: UUID) -> (url: URL, megabytes: Int)? {
        let dir = root.appendingPathComponent(id.uuidString).appendingPathComponent("Images", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        guard !files.isEmpty else { return nil }
        let bytes = files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return (dir, max(1, bytes / 1_048_576))
    }
    static func deletePhotos(_ id: UUID) { try? FileManager.default.removeItem(at: root.appendingPathComponent(id.uuidString).appendingPathComponent("Images")) }
    static func list() -> [PhotoScanItem] {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return dirs.compactMap { dir in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("meta.json")),
                  let item = try? JSONDecoder().decode(PhotoScanItem.self, from: data),
                  FileManager.default.fileExists(atPath: dir.appendingPathComponent("model.usdz").path) else { return nil }
            return item
        }.sorted { $0.createdAt > $1.createdAt }
    }
    /// Съёмка без модели: приложение закрылось во время съёмки или сборки, кадры остались.
    struct Unfinished: Identifiable, Equatable {
        let id: UUID
        let area: Bool
        let heap: Bool
        let createdAt: Date
        let shots: Int
        /// Собрать модель можно от 20 кадров — как «Готово» при съёмке.
        var enough: Bool { shots >= 20 }
    }
    private struct CaptureNote: Codable { var area: Bool; var heap: Bool; var createdAt: Date }

    /// Что снимаем — в начале съёмки: по этой записи незаконченная съёмка показывается в списке.
    static func noteCapture(_ id: UUID, area: Bool, heap: Bool) {
        if let data = try? JSONEncoder().encode(CaptureNote(area: area, heap: heap, createdAt: Date())) {
            try? data.write(to: folder(id).appendingPathComponent("capture.json"), options: .atomic)
        }
    }

    static func unfinished() -> [Unfinished] {
        let fm = FileManager.default
        let dirs = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.creationDateKey])) ?? []
        return dirs.compactMap { dir -> Unfinished? in
            guard let id = UUID(uuidString: dir.lastPathComponent),
                  !fm.fileExists(atPath: dir.appendingPathComponent("meta.json").path) else { return nil }
            let shots = ((try? fm.contentsOfDirectory(atPath: dir.appendingPathComponent("Images").path)) ?? []).filter { !$0.hasPrefix(".") }.count
            guard shots > 0 else { return nil }
            // Съёмки прежних версий — без записи: считаем предметом.
            let note = (try? Data(contentsOf: dir.appendingPathComponent("capture.json"))).flatMap { try? JSONDecoder().decode(CaptureNote.self, from: $0) }
            let created = note?.createdAt ?? (try? dir.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date()
            return Unfinished(id: id, area: note?.area ?? false, heap: note?.heap ?? false, createdAt: created, shots: shots)
        }.sorted { $0.createdAt > $1.createdAt }
    }
    static func deleteUnfinished(_ id: UUID) { try? FileManager.default.removeItem(at: root.appendingPathComponent(id.uuidString)) }

    static func item(_ id: String) -> PhotoScanItem? { list().first { $0.id.uuidString == id } }
    static func save(_ item: PhotoScanItem) {
        if let data = try? JSONEncoder().encode(item) { try? data.write(to: folder(item.id).appendingPathComponent("meta.json")) }
        if DataLedger.project(of: .photoScan, key: item.id.uuidString) == nil { DataLedger.record(.photoScan, key: item.id.uuidString) }
    }
    /// Удалить модель: оплаченная 3D‑модель уходит в «Оплаченные» (Профиль → История кредитов).
    static func delete(_ id: UUID) {
        DataDeletion.remove(.photoScan, key: id.uuidString, title: item(id.uuidString)?.title ?? "3D‑модель")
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
    @State private var unfinished: [PhotoScanStore.Unfinished] = []
    @State private var resuming: PhotoScanStore.Unfinished?
    @State private var deleting: PhotoScanStore.Unfinished?
    @State private var capture: CaptureRequest?
    @State private var opened: PhotoScanItem?
    @State private var lidar = false
    /// Куча или яма: после сборки модель открывается сразу с инструментом «Объём».
    @State private var openTool: PhotoModelView.Tool = .look
    struct CaptureRequest: Identifiable { let id = UUID(); let area: Bool; var heap = false }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                hero
                StepsBar(steps: ["Снять", "iPhone соберёт", "Мерить и править"], current: items.isEmpty ? 0 : 2,
                         hint: items.isEmpty ? "выберите ниже, что снимаете, и обойдите это по кругу" : "откройте модель — меряйте, правьте, выгружайте")
                    .padding(14).softCard(radius: 22)
                FeatureGuideCard(.photoScan)
                if !unfinished.isEmpty { unfinishedSection }
                // Что снимаем: у каждого входа — что это и зачем в жизни.
                SectionHeader("Что снимаем")
                if !PhotoScanStore.captureSupported {
                    InfoNote(text: "Предметы и участок в 3D снимает iPhone Pro (12 Pro и новее). На этом iPhone работают «Панорама 360°» и «Размеры по фото» — они ниже. Готовые 3D‑модели открываются на любом iPhone.")
                }
                Group {
                    ways
                    // Панорама 360° — на любом iPhone (как у 3D‑сканеров): комната, двор, объект из одной точки.
                    PanoramaSection()
                    if !PhotoScanStore.captureSupported { photoRoomLink }
                    roomScanLink
                }
                uses
                if !items.isEmpty {
                    SectionHeader("Мои 3D‑модели")
                    LazyVGrid(columns: AdaptiveGrid.tiles, spacing: 12) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            Button { openTool = .look; opened = item } label: { PhotoScanTile(item: item) }
                                .buttonStyle(PremiumCardPressStyle())
                                .appearStagger(index: index)
                                .contextMenu {
                                    Button(role: .destructive) { UndoCenter.shared.deleteModel(item) { withAnimation { items = PhotoScanStore.list() } } } label: { Label("Удалить", systemImage: "trash") }
                                }
                        }
                    }
                }
            }
            .padding(20)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .navigationTitle("Скан предметов и участка").navigationBarTitleDisplayMode(.inline)
        .featureIntro(.photoScan)
        .fullScreenCover(item: $resuming, onDismiss: { reload() }) { draft in
            PhotoCaptureView(resume: draft) { item in
                reload()
                openTool = draft.heap ? .volume : .look
                opened = item
                store.registerMeaningfulAction()
            }
        }
        .confirmationDialog("Удалить кадры этой съёмки?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                if let deleting { PhotoScanStore.deleteUnfinished(deleting.id) }
                deleting = nil
                withAnimation { reload() }
            }
            Button("Отмена", role: .cancel) { deleting = nil }
        }
        .fullScreenCover(item: $capture, onDismiss: { reload() }) { req in
            PhotoCaptureView(area: req.area, heap: req.heap) { item in
                items = PhotoScanStore.list()
                openTool = req.heap ? .volume : .look
                opened = item
                store.registerMeaningfulAction()
            }
        }
        .fullScreenCover(isPresented: $lidar) {
            LidarScanView { item in
                items = PhotoScanStore.list()
                openTool = .look
                opened = item
                store.registerMeaningfulAction()
                store.track("lidar_scan_saved")
            }
        }
        .navigationDestination(item: $opened) { item in PhotoModelView(item: item, initialTool: openTool) { items = PhotoScanStore.list() } }
        .onAppear { reload() }
    }

    private func reload() {
        items = PhotoScanStore.list()
        unfinished = PhotoScanStore.unfinished()
    }

    /// Кадры есть, а модели нет: собрать по ним или удалить.
    private var unfinishedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("Незаконченные съёмки")
            ForEach(unfinished) { draft in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        GradientIconTile(draft.area ? "map.fill" : (draft.heap ? "mountain.2.fill" : "cube.fill"), palette: .amber, size: 42)
                        VStack(alignment: .leading, spacing: 2) {
                            Text((draft.area ? "Территория" : (draft.heap ? "Куча или яма" : "Предмет")).tr)
                                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                            Text(verbatim: draft.createdAt.formatted(date: .abbreviated, time: .shortened) + " · " + String(format: "кадров: %lld".tr, draft.shots))
                                .font(.caption).foregroundStyle(Theme.muted)
                        }
                        Spacer(minLength: 0)
                    }
                    Text((draft.enough ? "Съёмка прервалась, кадры сохранились — модель соберётся по ним." 
                                       : "Кадров мало для модели (нужно от 20) — снимите заново, а эти удалите.").tr)
                        .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        if draft.enough, PhotoScanStore.captureSupported {
                            MaketButton(title: "Собрать модель", icon: "cube", fill: true) { resuming = draft }
                        }
                        MaketButton(title: "Удалить", icon: "trash", primary: false) { deleting = draft }
                    }
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 22)
            }
        }
    }

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            FeatureScene(kind: .capture, fps: 24).frame(height: 240)
            VStack(alignment: .leading, spacing: 6) {
                HeroTag(title: "Скан предметов и участка")
                Text("3D‑копия предмета, кучи или двора").font(.system(size: 26, weight: .heavy)).tracking(-0.6).foregroundStyle(.white)
                Text("Собирается на iPhone за минуты и бесплатно — с фотографической текстурой и размерами в метрах.")
                    .font(.footnote).foregroundStyle(.white.opacity(0.88)).fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [.clear, Theme.heroShade], startPoint: .top, endPoint: .bottom))
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
        .shadow(color: Theme.raisedShadow, radius: 20, x: 0, y: 14)
    }

    /// Способы съёмки: у каждого — что это, зачем и что нужно. На iPhone без датчика глубины строки видны, но приглушены.
    private var ways: some View {
        let noDevice: String? = PhotoScanStore.captureSupported ? nil : "Нужен iPhone Pro (12 Pro и новее)"
        let noArea: String? = noDevice ?? (PhotoScanStore.areaSupported ? nil : "Нужна iOS 18 — обновите iPhone в «Настройках»")
        let noLidar: String? = LidarScanModel.supported ? nil : "Нужен iPhone Pro (12 Pro и новее)"
        return VStack(spacing: 10) {
            startRow(icon: "cube.fill", palette: .blue, title: "Предмет", what: "Мебель, техника, деталь, декор.",
                     why: "Зачем: примерить в комнате через камеру, показать покупателю или мастеру, отдать в 3D‑редактор.",
                     meta: "Нужен iPhone Pro · бесплатно · сборка 2–10 мин", disabledReason: noDevice) {
                capture = CaptureRequest(area: false)
            }
            startRow(icon: "mountain.2.fill", palette: .orange, title: "Куча или яма", what: "Песок, щебень, грунт, мусор, котлован.",
                     why: "Зачем: узнать кубометры и тонны, сколько нужно машин и сколько стоит вывоз.",
                     meta: "Нужен iPhone Pro · бесплатно · сборка 2–10 мин", disabledReason: noDevice) {
                capture = CaptureRequest(area: false, heap: true)
            }
            startRow(icon: "map.fill", palette: .green, title: "Территория", what: "Двор, участок, фасад, площадка.",
                     why: "Зачем: замеры и перепады высот, план работ, показать место подрядчику.",
                     meta: "Нужен iPhone Pro и iOS 18 · бесплатно · сборка 2–10 мин", disabledReason: noArea) {
                capture = CaptureRequest(area: true)
            }
            // Быстрый 3D‑скан: сетка на глазах, цвет с кадров (iPhone/iPad с датчиком глубины).
            startRow(icon: "bolt.fill", palette: .violet, title: "Быстрый 3D‑скан",
                     what: "Цветная 3D‑модель помещения или места за минуту: сетка растёт на глазах.",
                     why: "Зачем: быстро снять комнату, уголок двора или фасад как есть — без плана и размеров стен.",
                     meta: "Нужен iPhone Pro · бесплатно · готово за минуту, качество проще", disabledReason: noLidar) {
                lidar = true
            }
        }
    }

    /// «Размеры по фото» — комната на любом iPhone, когда снимать в 3D нечем.
    private var photoRoomLink: some View {
        NavigationLink {
            PhotoRoomView()
        } label: {
            HStack(alignment: .top, spacing: 14) {
                GradientIconTile("camera.aperture", palette: .violet, size: 42)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Размеры по фото").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Text("1–3 фото из угла — ИИ оценит длину, ширину и высоту. Любой iPhone.").font(.caption).foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    PaidNote(kind: "vision")
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.subheadline.weight(.bold)).foregroundStyle(Theme.faint)
            }
            .padding(14).softCard(radius: 22)
        }
        .buttonStyle(PremiumCardPressStyle())
    }

    /// Комнаты — не сюда: у них свой скан с точным планом и цветной моделью.
    private var roomScanLink: some View {
        Button { Haptics.tap(); store.showRoomScan = true } label: {
            HStack(alignment: .top, spacing: 14) {
                GradientIconTile("camera.metering.matrix", palette: .slate, size: 42)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Комнату, квартиру или дом внутри снимайте в «Скане комнаты»").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Text(LocalizedStringKey(RoomScanView.lidarAvailable
                         ? "Там точный план с размерами и цветная 3D‑модель комнаты как есть."
                         : "На этом iPhone точного скана нет — там предложим другой способ: по фото, обвести пол камерой или ввести размеры."))
                        .font(.caption).foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.subheadline.weight(.bold)).foregroundStyle(Theme.faint)
            }
            .padding(14).softCard(radius: 22)
        }
        .buttonStyle(PremiumCardPressStyle())
    }

    private var uses: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Что можно с моделью").font(.cardTitle).foregroundStyle(Theme.ink)
            useRow("cube.transparent", "Объём кучи или ямы одним касанием", "Песок, щебень, грунт, мусор, котлован: кубометры, тонны, сколько КамАЗов и цена вывоза.")
            useRow("ruler", "Замеры пальцем по модели", "Длина, перепад высот, площадь стены или ската по точкам — когда рулеткой не достать.")
            useRow("arkit", "Примерить и выгрузить", "Поставить модель у себя в комнате через камеру, выгрузить файл для SketchUp, Blender и других программ.")
            useRow("wand.and.stars", "Картинка от ИИ", "Тот же вид как в игре, в кино, ночью, зимой или после ремонта. Платно — цена видна до нажатия.")
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 22)
    }

    private func useRow(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            GradientIconTile(icon, palette: Self.palette(for: icon), size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(text.tr).font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private static func palette(for icon: String) -> IconPalette {
        switch icon {
        case "cube.transparent": return .orange
        case "ruler": return .blue
        case "arkit": return .teal
        default: return .violet
        }
    }

    /// Вход в съёмку: что снимаем, зачем это в жизни и что нужно (`meta`). Все строки — русские ключи.
    /// С `disabledReason` строка видна, но не нажимается: вместо требований — причина с замком.
    private func startRow(icon: String, palette: IconPalette, title: String, what: String, why: String, meta: String,
                          disabledReason: String? = nil, action: @escaping () -> Void) -> some View {
        let enabled = disabledReason == nil
        return Button { Haptics.tap(); action() } label: {
            HStack(alignment: .top, spacing: 14) {
                GradientIconTile(icon, palette: palette, size: 50).opacity(enabled ? 1 : 0.45)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title.tr).font(.cardTitle).foregroundStyle(enabled ? Theme.ink : Theme.muted)
                    Text(what.tr).font(.footnote).foregroundStyle(enabled ? Theme.ink : Theme.muted).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Text(why.tr).font(.caption).foregroundStyle(Theme.muted).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    if let disabledReason {
                        Label(disabledReason.tr, systemImage: "lock.fill").font(.caption2.weight(.semibold)).foregroundStyle(Theme.muted)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
                    } else {
                        Text(meta.tr).font(.caption2.weight(.semibold)).foregroundStyle(Theme.accent)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: enabled ? "chevron.right" : "lock.fill").font(.subheadline.weight(.bold)).foregroundStyle(Theme.faint).padding(.top, 4)
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 22)
        }
        .buttonStyle(PremiumCardPressStyle())
        .disabled(!enabled)
        .accessibilityElement(children: .combine)
    }
}

struct PhotoScanTile: View {
    let item: PhotoScanItem
    @State private var thumb: UIImage?
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(LinearGradient(colors: [Theme.panelRaised, Color.white], startPoint: .top, endPoint: .bottom))
                if let thumb { Image(uiImage: thumb).resizable().scaledToFit().padding(6).transition(.opacity) } else { SkeletonBlock(height: 120, radius: 16) }
            }
            .frame(height: 120)
            Text(item.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
            Text(item.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.caption2).foregroundStyle(Theme.muted)
        }
        .padding(10).softCard(radius: 22)
        .animation(.easeOut(duration: 0.3), value: thumb != nil)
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
    let id: UUID
    let area: Bool
    var onModel: ((PhotoScanItem) -> Void)?
    private var photogrammetry: PhotogrammetrySession?
    private var cancelling = false
    /// Пересборка готовой модели по её кадрам (модель плохая): съёмки нет, старая модель живёт, пока новая не собрана.
    private let existing: PhotoScanItem?
    private var images: URL { PhotoScanStore.folder(id).appendingPathComponent("Images", isDirectory: true) }
    private var checkpoints: URL { PhotoScanStore.folder(id).appendingPathComponent("Checkpoints", isDirectory: true) }
    /// Новая модель при пересборке — сначала сюда; на место старой — только если собралась.
    private var rebuildOutput: URL { PhotoScanStore.folder(id).appendingPathComponent("model-rebuild.usdz") }

    init(area: Bool, heap: Bool = false) {
        self.area = area
        self.heap = heap
        self.id = UUID()
        self.existing = nil
        self.resumed = false
    }

    /// Незаконченная съёмка: модель собирается по оставшимся кадрам; отмена и сбой кадры не стирают.
    init(resume draft: PhotoScanStore.Unfinished) {
        self.area = draft.area
        self.heap = draft.heap
        self.id = draft.id
        self.existing = nil
        self.resumed = true
    }

    /// Сборка по готовым кадрам, без камеры: пересборка модели или незаконченная съёмка.
    var fromPhotos: Bool { isRebuild || resumed }
    private let heap: Bool
    private let resumed: Bool

    init(rebuild item: PhotoScanItem) {
        self.area = item.area
        self.id = item.id
        self.existing = item
        self.heap = false
        self.resumed = false
    }

    var isRebuild: Bool { existing != nil }

    /// Кадров хватает, чтобы собрать модель ещё раз (как минимум для «Готово» при съёмке — 20).
    var canRebuild: Bool {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: images.path)) ?? []
        return files.count >= 20
    }

    /// «Собрать ещё раз»: по уже снятым кадрам, без новой съёмки.
    func rebuild() {
        if case .processing = phase { return }
        guard photogrammetry == nil else { return }
        // Кадров меньше 20 — собрать нельзя: говорим об этом, а не оставляем пустой экран с одним крестиком.
        guard canRebuild else { phase = .failed("Не хватило кадров — снимите ещё круг медленнее и с разной высоты."); return }
        cancelling = false
        session = nil
        phase = .processing(0)
        Task { [weak self] in await self?.reconstruct() }
    }

    func start() {
        try? FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: checkpoints, withIntermediateDirectories: true)
        PhotoScanStore.noteCapture(id, area: area, heap: heap)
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

    /// Есть снятые кадры, которые пропадут при закрытии.
    var hasShots: Bool { (session?.numberOfShotsTaken ?? 0) > 0 || PhotoScanStore.photos(id) != nil }

    func cancel() {
        cancelling = true
        session?.cancel()
        session = nil
        photogrammetry?.cancel()
        photogrammetry = nil
        // Пересборку остановили — готовая модель и её кадры остаются.
        if existing != nil { try? FileManager.default.removeItem(at: rebuildOutput) }
        else if resumed { try? FileManager.default.removeItem(at: PhotoScanStore.model(id)) }
        else { PhotoScanStore.delete(id) }
    }

    /// Сборка модели прямо на iPhone (облегчённая детализация — так устроен iOS).
    /// Кадры съёмки остаются — по ним Mac соберёт модель в полном качестве.
    private func reconstruct() async {
        session = nil
        phase = .processing(0)
        let output = existing == nil ? PhotoScanStore.model(id) : rebuildOutput
        // Остаток прошлой неудачной сборки мешает новой.
        try? FileManager.default.removeItem(at: output)
        // На iPhone Apple собирает только облегчённую детализацию; полная — на Mac (Reality Composer Pro).
        let made = await build(detail: .reduced, output: output)
        guard made else {
            if cancelling { return }
            if case .processing = phase { phase = .failed("Не хватило кадров — снимите ещё круг медленнее и с разной высоты.") }
            return
        }
        if existing != nil {
            // Новая модель — на место старой; правка руками относилась к старой, её «исходник» больше не нужен.
            let model = PhotoScanStore.model(id)
            try? FileManager.default.removeItem(at: model)
            guard (try? FileManager.default.moveItem(at: output, to: model)) != nil else {
                phase = .failed("Не удалось сохранить новую модель. Попробуйте ещё раз.")
                return
            }
            try? FileManager.default.removeItem(at: PhotoScanStore.original(id))
        }
        // При пересборке — та же запись (название могли поменять — берём сохранённое).
        let item = existing.map { PhotoScanStore.item($0.id.uuidString) ?? $0 }
            ?? PhotoScanItem(id: id, title: (area ? "Территория" : "Предмет").tr, area: area, createdAt: Date())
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
    /// Крестик во время съёмки, когда кадры уже есть.
    @State private var confirmDiscard = false
    let onDone: (PhotoScanItem) -> Void
    /// Снимаем кучу или яму — в шапке своё название, а не «Предмет».
    private let heap: Bool

    init(area: Bool, heap: Bool = false, onDone: @escaping (PhotoScanItem) -> Void) {
        _model = StateObject(wrappedValue: PhotoCaptureModel(area: area, heap: heap))
        self.heap = heap
        self.onDone = onDone
    }

    /// Собрать модель по кадрам незаконченной съёмки.
    init(resume draft: PhotoScanStore.Unfinished, onDone: @escaping (PhotoScanItem) -> Void) {
        _model = StateObject(wrappedValue: PhotoCaptureModel(resume: draft))
        self.heap = draft.heap
        self.onDone = onDone
    }

    /// «Собрать ещё раз» готовую модель по её кадрам.
    init(rebuild item: PhotoScanItem, onDone: @escaping (PhotoScanItem) -> Void) {
        _model = StateObject(wrappedValue: PhotoCaptureModel(rebuild: item))
        self.heap = false
        self.onDone = onDone
    }

    /// Что снимаем — в шапке съёмки.
    private var captureTitle: String { model.area ? "Территория" : (heap ? "Куча или яма" : "Предмет") }
    private var captureIcon: String { model.area ? "map.fill" : (heap ? "mountain.2.fill" : "cube.fill") }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let s = model.session {
                ObjectCaptureView(session: s).ignoresSafeArea().hidesAssistantOrb()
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
                Label(captureTitle.tr, systemImage: captureIcon)
                    .font(.headline).foregroundStyle(isCapturing ? .white : Theme.ink)
                    .padding(.horizontal, 16).frame(minHeight: 44)
                    .glassSurface(in: Capsule(), tone: isCapturing ? .dark : .light)
                Spacer()
                CircleGlassButton("xmark", label: "Закрыть", tone: isCapturing ? .dark : .light) {
                    if case .processing = model.phase { confirmClose = true }
                    // Снятые кадры крестик стёр бы без вопроса.
                    else if !model.fromPhotos, model.hasShots { confirmDiscard = true }
                    else { model.cancel(); dismiss() }
                }
            }
            .padding(.horizontal, 20).padding(.top, 6)
        }
        .confirmationDialog("Закрыть съёмку? Снятые кадры удалятся.", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Удалить и закрыть", role: .destructive) { model.cancel(); dismiss() }
            Button("Продолжить", role: .cancel) {}
        }
        .confirmationDialog("Остановить сборку модели?", isPresented: $confirmClose, titleVisibility: .visible) {
            if model.fromPhotos {
                Button("Остановить", role: .destructive) { model.cancel(); dismiss() }
            } else {
                Button("Остановить и удалить", role: .destructive) { model.cancel(); dismiss() }
            }
            Button("Продолжить сборку", role: .cancel) {}
        }
        .onAppear {
            model.onModel = { item in onDone(item); dismiss() }
            UIApplication.shared.isIdleTimerDisabled = true
            if model.fromPhotos {
                if case .capture = model.phase { model.rebuild() }
            } else if model.session == nil, case .capture = model.phase { model.start() }
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    /// Камера на экране (а не светлая сборка или ошибка) — элементы управления на тёмном стекле.
    private var isCapturing: Bool {
        if case .capture = model.phase { return true }
        return false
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
                ProgressView().tint(.white).controlSize(.large)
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
                    else if s.numberOfShotsTaken < 20 { Text(String(format: "Медленно обходите по кругу. Кадров: %lld из 20 — потом можно собирать.".tr, s.numberOfShotsTaken)) }
                    else { Text(String(format: "Медленно обходите по кругу. Кадров: %lld — можно собирать или снять ещё круг.".tr, s.numberOfShotsTaken)) }
                }
                .modifier(CaptureHint())
                // Почему «Готово» пока серая: на паузе или кадров меньше 20.
                if let reason = finishBlocked(s) {
                    Label(reason.tr, systemImage: "info.circle").font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 14).padding(.vertical, 8).glassSurface(in: Capsule())
                }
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

    /// Причина, по которой собрать модель пока нельзя; nil — можно. Русский ключ.
    private func finishBlocked(_ s: ObjectCaptureSession) -> String? {
        if s.isPaused { return "На паузе собрать нельзя — нажмите «Продолжить»." }
        // Для предмета счёт «из 20» уже в подсказке выше; здесь — для территории и после пройденного круга.
        if s.numberOfShotsTaken < 20 && (model.area || s.userCompletedScanPass) { return "«Готово» включится после 20 кадров." }
        return nil
    }

    private func captureButton(_ title: String, filled: Bool = true, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Text(title.tr).font(.headline).lineLimit(1).minimumScaleFactor(0.75).frame(maxWidth: .infinity).padding(.vertical, 16).padding(.horizontal, 8)
                .foregroundStyle(filled ? Theme.onAccent : .white)
                .background {
                    if filled {
                        RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.accentGradient)
                            .shadow(color: Theme.accent.opacity(0.4), radius: 12, x: 0, y: 8)
                    } else {
                        Color.clear.glassSurface(in: RoundedRectangle(cornerRadius: 18, style: .continuous), tone: .dark, interactive: true)
                    }
                }
        }
        .buttonStyle(PremiumPressStyle())
    }

    private func processing(_ f: Double) -> some View {
        VStack(spacing: 20) {
            FeatureScene(kind: .capture, fps: 24).frame(height: 220)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
                .shadow(color: Theme.raisedShadow, radius: 20, x: 0, y: 14)
                .padding(.horizontal, 24)
            ProgressRing(progress: f, size: 96, lineWidth: 7, caption: "готово")
            Text("Собираем фото‑модель…").font(.sectionTitle).tracking(-0.6).foregroundStyle(Theme.ink)
            Text("Всё считается на iPhone, бесплатно. Обычно 2–10 минут — не сворачивайте приложение.").font(.footnote).foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center).padding(.horizontal, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(MeshBackground())
    }

    private func failed(_ text: String) -> some View {
        VStack(spacing: 16) {
            GradientIconTile("exclamationmark.triangle.fill", palette: .amber, size: 72)
            Text(text.tr).font(.body.weight(.medium)).foregroundStyle(Theme.ink).multilineTextAlignment(.center).padding(.horizontal, 30)
            // Кадры уже сняты — собрать ещё раз по ним, без новой съёмки.
            if model.canRebuild {
                PrimaryButton(title: "Собрать ещё раз", icon: "arrow.clockwise") { model.rebuild() }
                    .padding(.horizontal, 40)
            }
            Button { model.cancel(); dismiss() } label: {
                SecondaryActionLabel(title: model.fromPhotos || !model.canRebuild ? "Закрыть" : "Закрыть и удалить кадры", icon: "xmark")
            }
            .buttonStyle(PremiumPressStyle()).padding(.horizontal, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(MeshBackground())
    }
}
#else
/// Симулятор: камеры и лидара нет — только объяснение.
struct PhotoCaptureView: View {
    @Environment(\.dismiss) private var dismiss
    let area: Bool
    let onDone: (PhotoScanItem) -> Void
    init(area: Bool, heap: Bool = false, onDone: @escaping (PhotoScanItem) -> Void) {
        self.area = area
        self.onDone = onDone
    }
    init(resume draft: PhotoScanStore.Unfinished, onDone: @escaping (PhotoScanItem) -> Void) {
        self.area = draft.area
        self.onDone = onDone
    }
    init(rebuild item: PhotoScanItem, onDone: @escaping (PhotoScanItem) -> Void) {
        self.area = item.area
        self.onDone = onDone
    }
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
        // Подсказки над камерой: светлое стекло и тёмный текст; предупреждение — красная плашка с белым текстом.
        content.font(.subheadline.weight(.semibold)).foregroundStyle(warning ? Color.white : Theme.ink).multilineTextAlignment(.center)
            .padding(.horizontal, 16).padding(.vertical, 11)
            .background {
                if warning {
                    RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.danger.opacity(0.9))
                } else {
                    Color.clear.glassSurface(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
            }
    }
}

// MARK: Модель: смотреть, мерить, объём, выгрузка

@MainActor final class PhotoModelController: ObservableObject {
    private(set) var scene: SCNScene?
    /// Растёт, когда модель перечитана с диска (после правки).
    @Published private(set) var revision = 0
    private let overlay = SCNNode()
    private(set) var vertices: [P3] = []
    private(set) var triangles: [(Int, Int, Int)] = []
    @Published var points: [P3] = []
    @Published var heap: MeshMeasure.Heap?
    @Published var heapMissed = false
    @Published var pit = false
    weak var view: SCNView?

    init(url: URL) { load(url) }

    /// Перечитать модель после правки: новая сцена, новые треугольники для замеров.
    func reload(url: URL) {
        clear()
        overlay.removeFromParentNode()
        load(url)
        revision += 1
    }

    private func load(_ url: URL) {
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
        view.backgroundColor = UIColor(red: 0.075, green: 0.08, blue: 0.095, alpha: 1)
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.inertiaEnabled = true
        Self.frame(view, controller: controller)
        view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap(_:))))
        controller.view = view
        return view
    }

    /// Начальный вид — сверху под углом, модель целиком в кадре.
    static func frame(_ view: SCNView, controller: PhotoModelController) {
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
    }
    func updateUIView(_ view: SCNView, context: Context) {
        context.coordinator.onTap = onTap
        // Модель поправили и перечитали — показываем новую.
        if view.scene !== controller.scene {
            view.scene = controller.scene
            Self.frame(view, controller: controller)
        }
    }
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
    /// «Готово за 40 с» под сканом в образе.
    @State private var styledTime: String?
    @State private var title: String
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var confirmDelete = false
    @State private var photos: (url: URL, megabytes: Int)?
    /// «Собрать ещё раз» по кадрам съёмки (модель вышла плохой).
    @State private var rebuilding = false
    @State private var editing = false
    @State private var confirmRestore = false
    @State private var linking = false
    @State private var modelLink: SharedLink?
    /// Готовим файл другого формата (GLB собирается в фоне).
    @State private var preparing = false
    @State private var confirmDeletePhotos = false
    struct SharedLink: Identifiable { let id = UUID(); let url: URL }
    @AppStorage("photoScan.material") private var materialIndex = 0
    @AppStorage("photoScan.tripPrice") private var tripPrice = 0.0

    enum Tool: String, CaseIterable, Identifiable { case look, measure, volume; var id: String { rawValue } }
    /// Насыпная плотность, т/м³ — для тонн и машин.
    static let materials: [(name: String, density: Double)] = [("Песок", 1.6), ("Щебень", 1.5), ("Грунт", 1.7), ("Строительный мусор", 1.2), ("Снег", 0.4)]

    init(item: PhotoScanItem, initialTool: Tool = .look, demoTap: P3? = nil, onChange: @escaping () -> Void = {}) {
        self.item = item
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
                        Label((tool == .measure ? "Касайтесь точек на модели" : "Коснитесь кучи или ямы").tr, systemImage: tool == .measure ? "hand.tap" : "cube.transparent")
                            .font(.caption.weight(.semibold)).foregroundStyle(Theme.ink)
                            .padding(.horizontal, 12).padding(.vertical, 8).glassSurface(in: Capsule())
                            .padding(12).allowsHitTesting(false)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .frame(height: 420).clipShape(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
                .shadow(color: Theme.raisedShadow, radius: 20, x: 0, y: 14)
                .animation(.spring(response: 0.35, dampingFraction: 0.85), value: tool)
                PillSegmented(selection: $tool, segments: [
                    PillSegment("Смотреть", value: Tool.look, icon: "hand.draw"),
                    PillSegment("Замер", value: Tool.measure, icon: "ruler"),
                    PillSegment("Объём", value: Tool.volume, icon: "cube.transparent")
                ], style: .neutral)
                .onChange(of: tool) { _, _ in controller.clear() }
                toolCard.animation(.spring(response: 0.35, dampingFraction: 0.85), value: controller.points.count)
                actions
                if let styled {
                    Image(uiImage: styled).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    ShareLink(item: Image(uiImage: styled), preview: SharePreview(title, image: Image(uiImage: styled))) { SecondaryActionLabel(title: "Отправить картинку", icon: "square.and.arrow.up") }
                        .buttonStyle(PremiumPressStyle())
                    if let styledTime { PerfDoneLabel(text: styledTime) }
                    SavePictureToObjectButton(image: styled, title: title)
                }
                if let note { Text(note.tr).font(.caption).foregroundStyle(Theme.danger) }
                SaveToObjectButton(kind: .photoScan, id: item.id.uuidString, title: title, subtitle: item.createdAt.formatted(date: .abbreviated, time: .omitted))
                manageRow
            }
            .padding(16)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .screenBackground(mesh: false)
        .hidesFloatingTabBar()
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { newTitle = title; renaming = true } label: { Label("Переименовать", systemImage: "pencil") }
                    Button { editing = true } label: { Label("Править модель", systemImage: "eraser") }
                    if FileManager.default.fileExists(atPath: PhotoScanStore.original(item.id).path) {
                        Button { confirmRestore = true } label: { Label("Вернуть исходную модель", systemImage: "arrow.uturn.backward") }
                    }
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
        } message: {
            Text("Оплаченное останется в «Профиль → История кредитов → Оплаченные».")
        }
        .confirmationDialog("Вернуть модель, какой она была до правки?", isPresented: $confirmRestore, titleVisibility: .visible) {
            Button("Вернуть исходную") { restoreOriginal() }
        }
        .sheet(item: $modelLink) { link in ActivityShareSheet(items: [link.url]) }
        .fullScreenCover(isPresented: $rebuilding) {
            PhotoCaptureView(rebuild: item) { _ in
                controller.reload(url: PhotoScanStore.model(item.id))
                shareURL = namedCopy()
                onChange()
            }
        }
        .fullScreenCover(isPresented: $editing) {
            MeshEditorView(url: PhotoScanStore.model(item.id), original: PhotoScanStore.original(item.id), title: title) {
                controller.reload(url: PhotoScanStore.model(item.id))
                shareURL = namedCopy()
                onChange()
            }
        }
        .task {
            shareURL = namedCopy()
            photos = PhotoScanStore.photos(item.id)
            if tripPrice == 0 { tripPrice = CalculationEngine.currencySymbol == "₽" ? 6000 : 450 }
            if let demoTap { controller.measureHeap(at: demoTap) }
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
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 22)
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
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 22)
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
                    materialField
                }
                Text("От материала зависят тонны и число машин.").font(.caption2).foregroundStyle(Theme.muted)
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
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).softCard(radius: 22)
    }

    /// Выбор материала кучи — видимое поле «Материал: …», как поле выбора, а не мелкая подпись.
    private var materialField: some View {
        let current: String = Self.materialTitle(min(materialIndex, Self.materials.count - 1), separator: " · ")
        return HStack(spacing: 10) {
            Text("Материал").font(.caption).foregroundStyle(Theme.muted)
            Spacer(minLength: 8)
            Text(current).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.8)
            Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
        }
        .padding(.horizontal, 12).frame(minHeight: 44)
        .fieldSurface(12)
        .contentShape(Rectangle())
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
        let footer: String = "Посчитано по 3D‑модели в".tr + " " + Brand.name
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

    /// Есть исходник до правки руками — можно вернуть модель, какой она была.
    private var hasOriginal: Bool { FileManager.default.fileExists(atPath: PhotoScanStore.original(item.id).path) }

    private var actions: some View {
        VStack(spacing: 10) {
            Button { editing = true } label: { SecondaryActionLabel(title: "Править: стереть лишнее, замазать, срезать низ", icon: "eraser") }
                .buttonStyle(PremiumPressStyle())
            if hasOriginal {
                Button { Haptics.tap(); confirmRestore = true } label: {
                    Label("Вернуть модель, какой она была до правки", systemImage: "arrow.uturn.backward")
                        .font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent).multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(PremiumPressStyle())
            }
            shareActions
            if let photos { qualityCard(photos) }
            VStack(alignment: .leading, spacing: 6) {
                Text("Картинка от ИИ по этому виду модели").font(.caption.weight(.semibold)).foregroundStyle(Theme.assistant)
                Menu {
                    ForEach(Self.styles, id: \.0) { style in Button(style.0.tr) { Task { await restyle(style.1) } } }
                } label: {
                    SecondaryActionLabel(title: styling ? "Рисуем…" : "Выбрать вид: как в игре, кино, ночь…", icon: "wand.and.stars")
                }
                .disabled(styling)
                LockedPriceNote(frames: 1)
            }
        }
    }

    /// Как отдать модель: примерить у себя, выгрузить файл, ссылка; под кнопками — чем файл отличается от ссылки.
    private var shareActions: some View {
        VStack(spacing: 10) {
            Button { Task { await shareLink() } } label: {
                SecondaryActionLabel(title: linking ? "Загружаем модель…" : "Ссылка на 3D‑модель", icon: "link")
            }
            .buttonStyle(PremiumPressStyle())
            .disabled(linking)
            HStack(spacing: 10) {
                Button { arURL = PhotoScanStore.model(item.id) } label: { SecondaryActionLabel(title: "Примерить у себя", icon: "arkit") }
                ShareLink(item: shareURL ?? PhotoScanStore.model(item.id)) { SecondaryActionLabel(title: "Выгрузить 3D‑модель", icon: "arrow.down.doc") }
            }
            .buttonStyle(PremiumPressStyle())
            Menu {
                Button { deliver(export("obj")) } label: { Label("Для SketchUp (OBJ)", systemImage: "shippingbox") }
                Button { deliver(export("stl")) } label: { Label("Для 3D‑печати (STL)", systemImage: "printer") }
                Button { deliver(export("ply")) } label: { Label("Для точных замеров (PLY)", systemImage: "circle.grid.3x3") }
                Button { deliver(namedCopy()) } label: { Label("Для iPhone и Mac (USDZ)", systemImage: "arkit") }
                Button { Task { await exportGLB() } } label: { Label("Для программ и сайтов (GLB)", systemImage: "cube") }
            } label: {
                SecondaryActionLabel(title: preparing ? "Готовим файл…" : "Другой формат", icon: "shippingbox")
            }
            .disabled(preparing)
            .buttonStyle(PremiumPressStyle())
            if let objURL {
                ShareLink(item: objURL) {
                    Label(String(format: "Файл %@ готов — отправить ещё раз".tr, objURL.pathExtension.uppercased()), systemImage: "square.and.arrow.up")
                        .font(.caption.weight(.semibold)).frame(minHeight: 44)
                }
            }
            Text("Ссылка — просто посмотреть на телефоне, без приложения, 30 дней. Файл — для тех, у кого есть 3D‑программа. Размеры — в метрах.")
                .font(.caption2).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Кадры съёмки ещё на iPhone: собрать заново или отдать на Mac; освободить место — с вопросом.
    private func qualityCard(_ photos: (url: URL, megabytes: Int)) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Модель вышла плохой?").font(.cardTitleSmall).foregroundStyle(Theme.ink)
            Text("Соберите её заново по тем же кадрам — без новой съёмки, бесплатно.")
                .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            Button { rebuilding = true } label: { SecondaryActionLabel(title: "Собрать ещё раз", icon: "arrow.clockwise") }
                .buttonStyle(PremiumPressStyle())
            Divider().padding(.vertical, 4)
            Text("Нужно качество выше?").font(.cardTitleSmall).foregroundStyle(Theme.ink)
            Text("На iPhone модель облегчённая. Отправьте кадры на Mac — в бесплатной программе Reality Composer Pro соберётся подробная.")
                .font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            ShareLink(item: photos.url) { SecondaryActionLabel(title: "Отправить кадры на Mac", icon: "desktopcomputer") }
                .buttonStyle(PremiumPressStyle())
            Button { Haptics.tap(); confirmDeletePhotos = true } label: {
                Label(String(format: "Освободить %lld МБ".tr, photos.megabytes), systemImage: "trash")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.danger)
                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(PremiumPressStyle())
            .confirmationDialog("Удалить кадры съёмки?", isPresented: $confirmDeletePhotos, titleVisibility: .visible) {
                Button("Удалить кадры", role: .destructive) { PhotoScanStore.deletePhotos(item.id); self.photos = nil }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Пересобрать модель и отправить кадры на Mac будет нельзя. Сама модель останется.")
            }
        }
        .padding(14).softCard(radius: 22)
    }

    /// Переименовать и удалить — на виду внизу экрана (то же есть в меню «…»).
    private var manageRow: some View {
        HStack(spacing: 20) {
            Button { Haptics.tap(); newTitle = title; renaming = true } label: {
                Label("Переименовать", systemImage: "pencil").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
            Button { Haptics.tap(); confirmDelete = true } label: {
                Label("Удалить модель", systemImage: "trash").font(.footnote.weight(.semibold)).foregroundStyle(Theme.danger)
                    .frame(minHeight: 44).contentShape(Rectangle())
            }
            Spacer(minLength: 0)
        }
        .buttonStyle(PremiumPressStyle())
    }

    /// Файл другого формата готов — сразу открываем окно отправки; ниже остаётся ссылка «отправить ещё раз».
    private func deliver(_ url: URL?) {
        objURL = url
        if let url { modelLink = SharedLink(url: url) }
    }

    static let styles: [(String, String)] = [
        ("Как в игре (Unreal Engine)", "Turn this 3D scan view into a cinematic AAA video game screenshot in Unreal Engine 5 style: dramatic lighting, volumetric light, ultra detailed, keep the same composition, objects and geometry."),
        ("Кино", "Turn this 3D scan view into a cinematic movie still: anamorphic lens, film grain, golden hour light, keep the same composition, objects and geometry."),
        ("Ночь с фонарями", "Show this same scene at night with warm street lights and soft lamps, photorealistic, keep the same composition, objects and geometry."),
        ("Зима", "Show this same scene in winter with fresh snow and soft overcast light, photorealistic, keep the same composition, objects and geometry."),
        ("После ремонта", "Show this same place after a high-quality renovation: clean surfaces, new finishes, tidy, realistic architectural photo, keep the same composition and geometry."),
    ]

    /// ИИ‑кадр по виду скана — через общий геометрически точный конвейер: кадр вида ≥ 2048 px, рецепт на сервере,
    /// проверка линий на iPhone (у скана нет имён поверхностей — по линиям самого кадра), повтор с поправкой;
    /// не вышло — точный кадр 3D с пометкой.
    /// Выбранный образ («Как в игре», «Зима», «Ночь с фонарями»…) идёт стилем рецепта (`style`), а не фактами сцены:
    /// для скана со стилем сервер ставит его главным указанием образа вместо дневного света фотографа недвижимости,
    /// разрешая менять свет, погоду и сезон при том же замке геометрии.
    private func restyle(_ look: String) async {
        guard let view = controller.view, let full = LockedShots.snapshot(view) else { return }
        styling = true; note = nil; styledTime = nil
        defer { styling = false }
        let aspect = Double(full.size.width / max(1, full.size.height))
        let lens = view.pointOfView?.camera.map { RenderSketch.horizontalFOV($0, aspect: aspect) } ?? 74
        // Эскиз — ровно в пропорции рецепта: кадр ИИ ложится на него без растяжения.
        let (image, fov) = LockedShots.standard(full, fov: lens)
        let sketch = SketchPasses(image: image, fov: fov)
        // Скан территории снят под открытым небом — вид снаружи; предмет — как прежде, вид «изнутри» без участка.
        var recipe = RenderRecipe(feature: .scan, view: item.area ? .exterior : .interior, fov: fov, aspect: LockedShots.aspect(of: image))
        recipe.light = look.contains("night") ? .evening : (look.contains("golden hour") ? .golden : .day)
        recipe.outside = .none
        recipe.style = look
        let job = RenderJobState.shared("scan-\(item.id)")
        job.begin(frames: 1)
        do {
            // Свой ключ на каждое нажатие: повтор после обрыва связи или возврата из фона присоединяется к рисующемуся
            // кадру (или берёт готовый из кэша) и не оплачивается второй раз; новое нажатие — новый вариант.
            let requestKey = "render:scan-\(item.id):\(UUID().uuidString.prefix(8))"
            let result = try await LockedShots.render(sketch, recipe: recipe, facts: "", requestKey: requestKey, library: .renders,
                                                      useAnchor: false, job: job, store: store)
            styledTime = result.seconds.map { PerfText.done($0) }
            withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { styled = result.image }
            if result.fallback { note = result.fallbackMessage(" ") } else { Haptics.success() }
        } catch {
            note = error.localizedDescription
            HelperCenter.shared.offerTopUp(error)
        }
    }

    /// Копия модели с понятным именем — «Куча песка.usdz», а не model.usdz.
    private func namedCopy() -> URL? {
        let safe = title.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespaces)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe.isEmpty ? "model" : safe).usdz")
        try? FileManager.default.removeItem(at: url)
        do { try FileManager.default.copyItem(at: PhotoScanStore.model(item.id), to: url); return url } catch { return nil }
    }

    /// Выгрузка в другие форматы (ModelIO): OBJ, STL, PLY. Не вышло — USDZ подходит везде.
    private func export(_ ext: String) -> URL? {
        guard MDLAsset.canExportFileExtension(ext) else { note = String(format: "Формат %@ на этом iPhone недоступен — отправьте USDZ.".tr, ext.uppercased()); return nil }
        let asset = MDLAsset(url: PhotoScanStore.model(item.id))
        let safe = title.replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe).\(ext)")
        try? FileManager.default.removeItem(at: url)
        do { try asset.export(to: url); Haptics.success(); return url } catch {
            note = String(format: "Не получилось выгрузить %@ — отправьте USDZ.".tr, ext.uppercased())
            return nil
        }
    }

    /// GLB (glTF) с фототекстурой: Blender, Unity, Unreal, Sketchfab, сайты и Android.
    private func exportGLB() async {
        let model = PhotoScanStore.model(item.id)
        let name = title
        note = nil
        preparing = true
        defer { preparing = false }
        do {
            let url = try await Task.detached(priority: .userInitiated) { try GLBExport.export(model: model, name: name) }.value
            deliver(url)
            Haptics.success()
            store.track("model_export_glb")
        } catch {
            note = String(format: "Не получилось выгрузить %@ — отправьте USDZ.".tr, "GLB")
        }
    }

    /// Ссылка на модель: на iPhone получателя она откроется в AR, на компьютере — скачается.
    private func shareLink() async {
        guard !linking else { return }
        linking = true
        note = nil
        defer { linking = false }
        do {
            let url = try await ModelShare.upload(model: PhotoScanStore.model(item.id), title: title, poster: controller.view?.snapshot())
            modelLink = SharedLink(url: url)
            Haptics.success()
            store.track("model_link_shared")
        } catch { note = error.localizedDescription }
    }

    /// Вернуть модель до правки руками.
    private func restoreOriginal() {
        let original = PhotoScanStore.original(item.id), model = PhotoScanStore.model(item.id)
        guard FileManager.default.fileExists(atPath: original.path) else { return }
        try? FileManager.default.removeItem(at: model)
        guard (try? FileManager.default.moveItem(at: original, to: model)) != nil else { return }
        controller.reload(url: model)
        shareURL = namedCopy()
        Haptics.success()
        onChange()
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
