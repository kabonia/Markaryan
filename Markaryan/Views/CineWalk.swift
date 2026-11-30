import SwiftUI
import AVFoundation

// MARK: - «Кино‑прогулка»: видео по фотореалистичным кадрам с живым движением камеры,
// мини‑карта‑синька показывает, где камера и куда смотрит (по треку камеры из видеокарты).

/// Видео без звука по кругу; текущее время — для мини‑карты и подписей (всё на главном потоке).
final class CineVideoModel: ObservableObject {
    let player = AVQueuePlayer()
    @Published private(set) var time: Double = 0
    private var looper: AVPlayerLooper?
    private var observer: Any?

    init(url: URL, loop: Bool = true) {
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = true
        let item = AVPlayerItem(url: url)
        if loop { looper = AVPlayerLooper(player: player, templateItem: item) } else { player.insert(item, after: nil) }
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
            self?.time = t.seconds.isFinite ? t.seconds : 0
        }
    }

    func play() { player.play() }
    func pause() { player.pause() }
    deinit {
        if let observer { player.removeTimeObserver(observer) }
        player.pause()
    }
}

/// Слой видео (UIKit): заполнить или вписать.
struct CineVideoLayer: UIViewRepresentable {
    let player: AVPlayer
    var fill = true

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        view.backgroundColor = .clear
        view.playerLayer.player = player
        view.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {
        view.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
    }
}

struct CineWalkPlayer: View {
    @StateObject private var video: CineVideoModel
    let track: CineTrack?
    var map: WalkMap?
    var poses: [WalkPose?]
    var rooms: [Int?]
    var showMap = true
    var captions = true
    var paused = false
    /// Вертикальный экран: видео вписано, позади — размытое оно же (как в кино‑приложениях).
    var letterbox = false

    init(url: URL, track: CineTrack?, map: WalkMap?, frames: [PhotoTourFrame], showMap: Bool = true, captions: Bool = true,
         paused: Bool = false, letterbox: Bool = false) {
        _video = StateObject(wrappedValue: CineVideoModel(url: url))
        self.track = track
        self.map = map
        self.poses = frames.map(\.pose)
        self.rooms = frames.map(\.room)
        self.showMap = showMap
        self.captions = captions
        self.paused = paused
        self.letterbox = letterbox
    }

    var body: some View {
        let state = track?.state(at: video.time, poses: poses)
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Color.black
                if letterbox {
                    CineVideoLayer(player: video.player, fill: true).blur(radius: 28).opacity(0.55).allowsHitTesting(false)
                    CineVideoLayer(player: video.player, fill: false)
                } else {
                    CineVideoLayer(player: video.player, fill: true)
                }
                if showMap, let map, let state { minimap(map, state: state) }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .overlay(alignment: .bottomLeading) {
                if captions, let state { caption(state) }
            }
        }
        .clipped()
        .onAppear { paused ? video.pause() : video.play() }
        .onDisappear { video.pause() }
        .onChange(of: paused) { _, stop in stop ? video.pause() : video.play() }
        .accessibilityHidden(true)
    }

    private func minimap(_ map: WalkMap, state: (shot: Int, mix: Double, local: Double, pose: WalkPose?)) -> some View {
        let b = map.bounds
        let aspect = min(1.2, max(0.55, CGFloat(max(0.5, b.maxY - b.minY) / max(0.5, b.maxX - b.minX))))
        var room: Int? = rooms.indices.contains(state.shot) ? rooms[state.shot] : nil
        if state.mix > 0.5, rooms.indices.contains(state.shot + 1) { room = rooms[state.shot + 1] }
        return MiniMapCanvas(map: map, pose: state.pose, current: room)
            .frame(width: 104, height: 104 * aspect)
            .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
            .padding(10)
    }

    private func captionOpacity(_ state: (shot: Int, mix: Double, local: Double, pose: WalkPose?)) -> Double {
        let appear: Double = min(1, max(0, (state.local - 0.3) * 2.5))
        return appear * (1 - state.mix)
    }

    @ViewBuilder private func caption(_ state: (shot: Int, mix: Double, local: Double, pose: WalkPose?)) -> some View {
        if let map, rooms.indices.contains(state.shot), let r = rooms[state.shot], map.rooms.indices.contains(r) {
            let room = map.rooms[r]
            Text(room.name + " · " + Units.area(room.area))
                .font(.system(.subheadline, design: .serif, weight: .bold)).foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(.black.opacity(0.4), in: Capsule())
                .padding(12)
                .opacity(captionOpacity(state))
        }
    }
}

// MARK: - Полноэкранная кино‑прогулка: смотреть, поделиться 4K и кадрами 4K

struct CineWalkScreen: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore
    let video: URL
    let track: CineTrack?
    var map: WalkMap?
    let frames: [PhotoTourFrame]
    let title: String
    /// Ключ на iPhone (nil — демо): у своей прогулки можно скачать 4K.
    var key: String?
    @State private var busy: String?
    @State private var share: SharedFile?
    @State private var shareImages: [URL]?
    @State private var note: String?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()
                CineWalkPlayer(url: video, track: track, map: map, frames: frames, letterbox: geo.size.height > geo.size.width)
                    .ignoresSafeArea()
                controls
                if let busy {
                    VStack(spacing: 14) {
                        ProgressView().tint(Theme.goldLight).controlSize(.large)
                        Text(busy).font(.headline).foregroundStyle(.white)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black.opacity(0.8))
                }
            }
        }
        .statusBarHidden()
        .sheet(item: $share) { file in ActivityShareSheet(items: [file.url]) }
        .sheet(isPresented: Binding(get: { shareImages != nil }, set: { if !$0 { shareImages = nil } })) {
            ActivityShareSheet(items: shareImages ?? [])
        }
    }

    private var controls: some View {
        VStack {
            HStack {
                Label("Кино‑прогулка", systemImage: "film.stack").font(.headline).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 8).background(.black.opacity(0.4), in: Capsule())
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.headline).foregroundStyle(.white).frame(width: 44, height: 44).background(.black.opacity(0.45), in: Circle())
                }
                .accessibilityLabel("Закрыть")
            }
            .padding(.horizontal, 16).padding(.top, 8)
            .padding(.leading, map == nil ? 0 : 120)
            Spacer()
            if let note { Text(note.tr).font(.caption).foregroundStyle(.white).padding(10).background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 12)) }
            HStack(spacing: 10) {
                Menu {
                    if key != nil { Button { Task { await share4K() } } label: { Label("Видео 4K — для ТВ, YouTube, объявления", systemImage: "4k.tv") } }
                    Button { share = SharedFile(url: named(video, "1080p")) } label: { Label("Видео 1080p — для мессенджеров", systemImage: "paperplane") }
                } label: {
                    Label("Поделиться видео", systemImage: "square.and.arrow.up").font(.subheadline.weight(.bold)).foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 16).padding(.vertical, 12).background(Theme.accentGradient, in: Capsule())
                }
                Button { shareFrames() } label: {
                    Label("Кадры", systemImage: "photo.on.rectangle").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                        .padding(.horizontal, 16).padding(.vertical, 12).background(.black.opacity(0.45), in: Capsule())
                }
            }
            .padding(.bottom, 24)
        }
    }

    /// Копия с понятным именем для «Поделиться».
    private func named(_ url: URL, _ suffix: String) -> URL {
        let safe = title.replacingOccurrences(of: "/", with: "-")
        let target = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe) — \("кино‑прогулка".tr) \(suffix).mp4")
        try? FileManager.default.removeItem(at: target)
        return (try? FileManager.default.copyItem(at: url, to: target)).map { target } ?? url
    }

    private func share4K() async {
        guard let key else { return }
        if let ready = CineWalkStore.video4K(key) { share = SharedFile(url: named(ready, "4K")); return }
        guard let job = CineWalkStore.job(key), let client = GPUMediaClient.shared else { return }
        busy = "Скачиваем видео 4K…".tr
        defer { busy = nil }
        let target = CineWalkStore.folder(key).appendingPathComponent("walk-4k.mp4")
        do {
            try await client.download(job, file: "walk-4k.mp4", to: target)
            share = SharedFile(url: named(target, "4K"))
            store.registerMeaningfulAction()
        } catch { note = error.localizedDescription }
    }

    private func shareFrames() {
        let safe = title.replacingOccurrences(of: "/", with: "-")
        shareImages = frames.enumerated().compactMap { index, frame -> URL? in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe) — \(index + 1).jpg")
            guard let data = frame.image.jpegData(compressionQuality: 0.92), (try? data.write(to: url)) != nil else { return nil }
            return url
        }
    }
}

// MARK: - Снять кино‑прогулку на видеокарте: кадры → видео, кадры 4K заменяют кадры фото‑тура

@MainActor
final class CineWalkMaker: ObservableObject {
    @Published var progress: Double?
    @Published var stage = ""

    struct Output { let video: URL; let track: CineTrack?; let frames: [PhotoTourFrame] }

    /// key — ключ фото‑тура этого проекта; кадры 4K сохраняются вместо прежних.
    func make(key: String, frames: [PhotoTourFrame], map: WalkMap?, title: String, exterior: Bool = false) async throws -> Output {
        guard let client = GPUMediaClient.shared else { throw ClaudeError.api("Видеокарта сервера недоступна.".tr) }
        progress = 0
        stage = "Отправляем кадры на видеокарту".tr
        defer { progress = nil }
        let plan = CineWalkPlan.make(map: map, frames: frames, title: title, exterior: exterior)
        let state = try await client.run(.walk, plan: plan, images: frames.map(\.image)) { [weak self] p, text in
            self?.progress = p
            self?.stage = text
        }
        CineWalkStore.remember(job: state.id, key: key)
        let folder = CineWalkStore.folder(key)
        stage = "Забираем видео".tr
        try await client.download(state.id, file: "walk.mp4", to: folder.appendingPathComponent("walk.mp4"))
        try? await client.download(state.id, file: "track.json", to: folder.appendingPathComponent("track.json"))
        // Кадры 4K — те же ракурсы, нейросеть довела детали: теперь фото‑тур и «Кадры» в 4K.
        var better = frames
        for (index, file) in (state.files ?? []).filter({ $0.hasPrefix("stills-") }).sorted().enumerated() where better.indices.contains(index) {
            let url = folder.appendingPathComponent(file)
            if (try? await client.download(state.id, file: file, to: url)) != nil, let image = UIImage(contentsOfFile: url.path) {
                better[index] = PhotoTourFrame(image: image, pose: frames[index].pose, room: frames[index].room)
            }
            try? FileManager.default.removeItem(at: url)
        }
        if !exterior { PhotoTourStore.save(better, key: key) }
        Haptics.success()
        return Output(video: folder.appendingPathComponent("walk.mp4"), track: CineWalkStore.track(key), frames: better)
    }
}

/// Полоса прогресса «видеокарта снимает» поверх экрана.
struct CineWalkProgressOverlay: View {
    let progress: Double
    let stage: String
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "film.stack").font(.system(size: 34, weight: .semibold)).foregroundStyle(Theme.goldLight)
            ProgressView(value: progress).tint(Theme.goldLight).frame(width: 230)
            Text("Снимаем кино‑прогулку".tr + " · \(Int(progress * 100)) %").font(.headline).foregroundStyle(.white).monospacedDigit()
            Text(stage).font(.subheadline).foregroundStyle(.white.opacity(0.75))
            Text("Видеокарта превращает кадры в видео с живым движением камеры. Около 2–3 минут.").font(.footnote).foregroundStyle(.white.opacity(0.6))
                .multilineTextAlignment(.center).padding(.horizontal, 34)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black.opacity(0.88))
    }
}
