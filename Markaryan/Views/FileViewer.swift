import AVKit
import SceneKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Рендер, ролик, модель во весь экран
// Из «Фото и файлов» — `FileViewer(shown: entry.id, among: entries, files: center)`: листать, приблизить, «Отправить», «Ещё».
// Один файл без списка (готовое по уведомлению, история кредитов) — `FileViewer(url:, title:, isVideo:)`.
// Фото объекта показывает `MaketPhotoViewer`: у них правят подпись, дату и место.

struct FileViewer: View {
    /// Что показываем: вещь списка или просто файл.
    struct Item: Identifiable {
        let id: String
        let url: URL?
        let title: String
        var note = ""
        var isVideo = false
        var ai = false
        var entry: FileEntry?
    }

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    private let start: [Item]
    /// Список, из которого пришли: удаляет и убирает из объекта он. nil — файл открыт сам по себе.
    private let files: FilesCenter?
    @State private var shown: String
    @State private var gone: Set<String> = []
    @State private var bare = false
    @State private var note: ViewerNote?
    @State private var fixing: Fixing?

    /// Рендер варианта комнаты: его правят в отмеченном месте.
    private struct Fixing: Identifiable {
        let id = UUID()
        let image: UIImage
        let title: String
        let editing: RenderResultView.Editing
    }

    init(shown: String, among entries: [FileEntry], files: FilesCenter) {
        self.files = files
        start = entries.map { entry in
            Item(id: entry.id, url: entry.file ?? entry.preview, title: entry.title, note: entry.note, isVideo: entry.isVideo, ai: entry.ai, entry: entry)
        }
        _shown = State(initialValue: shown)
    }

    init(url: URL, title: String, isVideo: Bool = false) {
        files = nil
        start = [Item(id: url.path, url: url, title: title, isVideo: isVideo)]
        _shown = State(initialValue: url.path)
    }

    private var items: [Item] { start.filter { !gone.contains($0.id) } }

    var body: some View {
        let list = items
        let index = list.firstIndex { $0.id == shown } ?? 0
        ZStack {
            Theme.scene.ignoresSafeArea()
            if list.indices.contains(index) {
                stage(list, index)
                if !bare {
                    VStack(spacing: 0) {
                        top(list[index], index, of: list.count)
                        Spacer(minLength: 0)
                        bottom(list[index])
                    }
                    .transition(.opacity)
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .statusBarHidden(bare)
        .helperScreen("Рендер")
        .onChange(of: shown) { note = nil }
        .fullScreenCover(item: $fixing) { item in RenderResultView(image: item.image, title: item.title, editing: item.editing) }
    }

    /// Чей это рендер: комната и вариант. nil — картинка не из студии или комната в другом объекте.
    private func editing(_ entry: FileEntry?) -> RenderResultView.Editing? {
        guard let entry, let room = entry.room, let plan = store.floorPlans.first(where: { $0.id == room }) else { return nil }
        let keys = entry.data == .studioRender ? [entry.key] : entry.copies.filter { $0.data == .studioRender }.map(\.key)
        let proposals = keys.compactMap { key in key.split(separator: "/").first.flatMap { UUID(uuidString: String($0)) } }
        guard let proposal = proposals.first(where: { id in plan.proposals.contains { $0.id == id } }) else { return nil }
        return RenderResultView.Editing(planID: room, proposalID: proposal)
    }

    private func fix(_ item: Item) {
        guard let editing = editing(item.entry), let url = item.url, let image = UIImage(contentsOfFile: url.path) else { return }
        fixing = Fixing(image: image, title: item.title, editing: editing)
    }

    /// Ролик смотрят один; картинки листают.
    @ViewBuilder private func stage(_ list: [Item], _ index: Int) -> some View {
        if list[index].isVideo, let url = list[index].url {
            FileVideo(url: url).id(url)
        } else {
            PicturePager(pages: list.indices.map { page(list[$0], $0, of: list.count) }, shown: $shown) {
                withAnimation(.easeInOut(duration: 0.2)) { bare.toggle() }
            }
        }
    }

    private func page(_ item: Item, _ index: Int, of count: Int) -> PicturePager.Page {
        let number = count > 1 ? String(format: "%lld из %lld".tr, index + 1, count) : ""
        let label = [item.title.tr, number].filter { !$0.isEmpty }.joined(separator: ", ")
        return PicturePager.Page(id: item.id, url: item.url, label: label)
    }

    // MARK: Верх и низ

    private func top(_ item: Item, _ index: Int, of count: Int) -> some View {
        HStack(spacing: 10) {
            CircleGlassButton("xmark", label: "Закрыть", tone: .dark) { dismiss() }
            Spacer(minLength: 0)
            if count > 1 { ViewerCounter(index: index, count: count) }
            Spacer(minLength: 0)
            Menu { more(item) } label: { ViewerMoreFace() }
        }
        .padding(.horizontal, 16).padding(.top, 8)
    }

    @ViewBuilder private func more(_ item: Item) -> some View {
        if let url = item.url {
            Button { Task { note = await ViewerNote.toPhotos(url, video: item.isVideo) } } label: { Label("В «Фото»", systemImage: "square.and.arrow.down") }
        }
        if let entry = item.entry, let files {
            if let room = entry.room, store.floorPlans.contains(where: { $0.id == room }) {
                Button { AppNavigator.shared.open(.room(room, .design)) } label: { Label("Открыть комнату", systemImage: "square.split.bottomrightquarter") }
            }
            if FilesCenter.isLinked(entry) {
                Button { files.takeOut(entry) } label: { Label("Убрать из объекта", systemImage: "minus.circle") }
            }
            Button(role: .destructive) { remove(entry, files) } label: { Label("Удалить", systemImage: "trash") }
        }
    }

    private func bottom(_ item: Item) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let note { ViewerNoteLine(note: note) }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: item.title.tr).font(.title3.weight(.semibold)).foregroundStyle(Theme.onScene).lineLimit(2)
                if !about(item).isEmpty { Text(verbatim: about(item)).font(.subheadline).foregroundStyle(Theme.onScene.opacity(0.85)).lineLimit(2) }
            }
            .accessibilityElement(children: .combine)
            if let url = item.url {
                let send = ShareLink(item: url) { MaketButtonFace(title: "Отправить", icon: "paperplane") }.buttonStyle(PressScaleStyle(scale: 0.98))
                if editing(item.entry) != nil {
                    MaketButtonRow {
                        send
                        MaketButton(title: "Поправить место", icon: "wand.and.stars", primary: false) { fix(item) }
                    }
                } else { send }
            }
        }
        .modifier(ViewerBottom())
    }

    private func about(_ item: Item) -> String {
        var parts = [item.note]
        if item.ai { parts.append("Сделано ИИ".tr) }
        if let date = item.entry?.date, date != .distantPast { parts.append(date.formatted(date: .abbreviated, time: .omitted)) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Удалили — показываем соседнюю; последнюю — закрываем. «Отменить» вернёт вещь в список.
    private func remove(_ entry: FileEntry, _ files: FilesCenter) {
        let list = items
        guard let index = list.firstIndex(where: { $0.id == entry.id }) else { return }
        files.remove(entry)
        guard list.count > 1 else { dismiss(); return }
        shown = list[index + 1 < list.count ? index + 1 : index - 1].id
        gone.insert(entry.id)
    }
}

/// Ролик: играет сразу, пауза и перемотка — системные.
private struct FileVideo: View {
    let url: URL
    @State private var player: AVPlayer?

    var body: some View {
        VideoPlayer(player: player)
            .padding(.top, 60).padding(.bottom, 190)
            .onAppear {
                let made = AVPlayer(url: url)
                player = made
                made.play()
            }
            .onDisappear { player?.pause() }
            .modifier(VideoSound(url: url))
    }
}

/// Ролик со звуком на экране: Ника на это время замолкает, а сам он слышен и при выключенном звонке. Немой разговору не мешает.
struct VideoSound: ViewModifier {
    let url: URL

    func body(content: Content) -> some View {
        content
            .task(id: url) {
                let sound = (try? await AVURLAsset(url: url).loadTracks(withMediaType: .audio)) ?? []
                guard !sound.isEmpty, !Task.isCancelled else { return }
                try? VoiceSession.shared.begin(.video)
            }
            .onDisappear { VoiceSession.shared.end(.video) }
    }
}

/// Файл «Моих файлов» без списка вокруг — тем же просмотром.
struct MyFileViewer: View {
    let item: MyFiles.Item
    var body: some View { FileViewer(url: item.url, title: MyFileName.title(item.url.lastPathComponent), isVideo: item.isVideo) }
}

// MARK: - Кадр ролика

/// Картинка ролика для плитки: у видео своей картинки нет.
struct VideoThumbnail: View {
    let url: URL
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Theme.panelRaised
            if let image { Image(uiImage: image).resizable().scaledToFill() } else { Image(systemName: "video.fill").font(.title3).foregroundStyle(Theme.muted) }
        }
        .task(id: url) { image = await Self.frame(url) }
    }

    private static func frame(_ url: URL) async -> UIImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 500, height: 500)
        guard let frame = try? await generator.image(at: .zero) else { return nil }
        return UIImage(cgImage: frame.image)
    }
}

// MARK: - Рендер 360°: одна или несколько точек

struct PanoramaPager: View {
    let title: String
    let spots: [URL]
    @Environment(\.dismiss) private var dismiss
    @State private var index = 0
    @State private var image: UIImage?
    @State private var failed = false

    init(_ entry: FileEntry) {
        title = entry.title
        let folder = entry.file?.deletingLastPathComponent()
        let names = folder.flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.path) } ?? []
        let spots = names.filter { $0.hasSuffix("-pano.jpg") }.sorted(by: UserDataPaths.natural)
        self.spots = spots.compactMap { folder?.appendingPathComponent($0) }
    }

    var body: some View {
        ZStack {
            Theme.scene.ignoresSafeArea()
            if let image {
                PanoramaSphereView(image: image).id(index).ignoresSafeArea()
            } else if failed {
                Text("Файла нет на этом iPhone").font(.headline).foregroundStyle(Theme.onScene)
            } else {
                ProgressView().tint(Theme.onScene)
            }
            VStack {
                HStack(spacing: 10) {
                    CircleGlassButton("xmark", label: "Закрыть", tone: .dark) { dismiss() }
                    Spacer(minLength: 0)
                    if spots.count > 1 { ViewerCounter(index: index, count: spots.count) }
                    Spacer(minLength: 0)
                    Color.clear.frame(width: 44, height: 44)
                }
                .padding(.horizontal, 16).padding(.top, 8)
                Spacer()
                VStack(alignment: .leading, spacing: 12) {
                    Text(verbatim: title).font(.title3.weight(.semibold)).foregroundStyle(Theme.onScene)
                    if spots.count > 1 {
                        MaketButtonRow {
                            MaketButton(title: "Другое место", icon: "arrow.right", primary: false) { index = (index + 1) % spots.count }
                            share
                        }
                    } else { share }
                }
                .modifier(ViewerBottom())
            }
        }
        .environment(\.colorScheme, .dark)
        .task(id: index) {
            guard spots.indices.contains(index) else { failed = true; return }
            let url = spots[index]
            image = nil
            let loaded = await Task.detached(priority: .userInitiated) { HouseBuildBox(value: UIImage(contentsOfFile: url.path)) }.value
            guard !Task.isCancelled else { return }
            image = loaded.value
            failed = loaded.value == nil
        }
    }

    @ViewBuilder private var share: some View {
        if spots.indices.contains(index) {
            ShareLink(item: spots[index]) { MaketButtonFace(title: "Отправить", icon: "paperplane") }.buttonStyle(PressScaleStyle(scale: 0.98))
        }
    }
}

// MARK: - 3D‑модель из файла: покрутить и поставить в комнату

struct ImportedModelScreen: View {
    let key: String
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var share: ShareBundle?
    @State private var scene: SCNScene?
    @State private var camera: SCNNode?
    @State private var failed = false

    private var meta: ImportedModels.Meta? { ImportedModels.meta(key) }

    var body: some View {
        VStack(spacing: 0) {
            MaketTopBar(title: meta?.name ?? "3D‑модель".tr, subtitle: size, trailingCaption: "Отправить", trailingAction: send, back: { dismiss() }) { EmptyView() }
            .padding(.horizontal, 16)
            ZStack {
                if let scene {
                    SceneView(scene: scene, pointOfView: camera, options: [.allowsCameraControl, .autoenablesDefaultLighting])
                        .accessibilityLabel(Text(verbatim: meta?.name ?? ""))
                } else if failed {
                    MaketEmptyState(symbol: "rotate.3d", title: "Модель не открылась", text: "Загрузите файл ещё раз: он мог не переехать на этот iPhone.")
                        .padding(20)
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .screenBackground()
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("3D‑модель")
        .maketPinned { place }
        .sheet(item: $share) { ActivityShareSheet(items: $0.urls) }
        .task { await load() }
    }

    private func send() { if let meta { share = ShareBundle(urls: [ImportedModels.file(meta)]) } }

    private var size: String {
        guard let meta else { return "" }
        let sides = [meta.width, meta.depth, meta.height].map { Units.length($0) }
        return sides.joined(separator: " × ")
    }

    @ViewBuilder private var place: some View {
        if store.floorPlans.isEmpty {
            PrimaryButton(title: "Поставить в комнату", icon: "square.split.bottomrightquarter") {}
                .disabled(true)
            MaketDisabledReason("Сначала добавьте комнату", actionTitle: "Добавить комнату") { AppNavigator.shared.open(.addRoom) }
        } else if store.floorPlans.count == 1, let plan = store.floorPlans.first {
            PrimaryButton(title: "Поставить в комнату", icon: "square.split.bottomrightquarter") { put(plan) }
        } else {
            Menu {
                ForEach(store.floorPlans) { plan in Button(plan.name.tr) { put(plan) } }
            } label: { MaketButtonFace(title: "Поставить в комнату", icon: "square.split.bottomrightquarter") }
        }
    }

    /// 3D‑студия этой комнаты откроется уже с моделью.
    private func put(_ plan: FloorPlan) {
        guard let meta else { return }
        StudioStart.model = meta
        AppNavigator.shared.open(.studioRoom(plan.id))
    }

    private func load() async {
        guard scene == nil, let meta else { failed = scene == nil; return }
        // Файл бывает в сотни мегабайт — читаем не на главном потоке.
        let ready = await Task.detached(priority: .userInitiated) { () -> HouseBuildBox<SCNNode?> in
            let node = ImportedModels.node(meta.key, width: meta.width, depth: meta.depth, height: meta.height)
            // Изменения SceneKit — применить здесь, до показа: иначе он дописывает их в своём потоке, когда модель уже рисуется.
            SCNTransaction.flush()
            return HouseBuildBox(value: node)
        }.value
        guard !Task.isCancelled else { return }
        guard let node = ready.value else { failed = true; return }
        let made = SCNScene()
        made.background.contents = UIColor.clear
        made.rootNode.addChildNode(node)
        let look = SCNNode(), lens = SCNCamera()
        lens.fieldOfView = 40
        look.camera = lens
        let reach = Float(max(meta.width, meta.depth, meta.height, 0.2)) * 2.1
        look.position = SCNVector3(reach * 0.55, Float(meta.height) / 2 + reach * 0.4, reach)
        look.look(at: SCNVector3(0, Float(meta.height) / 2, 0))
        made.rootNode.addChildNode(look)
        camera = look
        scene = made
    }
}

extension View {
    /// «Из файла» → окно «Модель из файла» → сохранённая модель; `done` — её ключ.
    func modelImport(_ shown: Binding<Bool>, done: @escaping (String) -> Void) -> some View { modifier(ModelImporting(shown: shown, done: done)) }
}

private struct ModelImporting: ViewModifier {
    @Binding var shown: Bool
    let done: (String) -> Void
    @State private var draft: ModelImportDraft?

    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $shown, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { read(urls) }
            }
            .sheet(item: $draft) { item in
                NavigationStack {
                    ModelImportSheet(url: item.url) { meta in
                        draft = nil
                        done(meta.key)
                    }
                }
            }
    }

    private func read(_ urls: [URL]) {
        do {
            if case .model(let url) = try ImportedModels.read(urls) { draft = ModelImportDraft(url: url); return }
            tell("Это картинка, а нужна 3D‑модель: USDZ, GLB, OBJ, STL или PLY.".tr)
        } catch { tell(error.localizedDescription) }
    }

    private func tell(_ text: String) {
        HelperCenter.shared.tell(AppNotice(kind: .failure, scope: "model-file", title: "Модель не открылась".tr, text: text, buttons: [], at: Date()))
    }
}

/// С чем открыть 3D‑студию: модель из «Фото и файлов» встаёт в комнату сразу. Берётся один раз.
@MainActor enum StudioStart {
    static var model: ImportedModels.Meta?
}
