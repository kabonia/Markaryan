import SwiftUI
import AVFoundation

// MARK: - «Кино‑прогулка»: видео по фотореалистичным кадрам с живым движением камеры,
// мини‑карта‑синька показывает, где камера и куда смотрит (по треку камеры). Видео снимает сам iPhone.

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
                .font(.system(.subheadline, design: .default, weight: .bold)).foregroundStyle(.white)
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
    /// Следующий шаг после просмотра (например, смета этого дизайна): экран закроется, затем вызовется действие.
    var onNext: (() -> Void)?
    var nextTitle = "Смета этого дизайна"
    /// Дом снаружи или комнаты — для видео 4K; nil — решить по наличию плана.
    var exterior: Bool?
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
            .padding(.bottom, onNext == nil ? 24 : 10)
            if let onNext { nextButton(onNext) }
        }
    }

    /// Что дальше: одна понятная кнопка под «Поделиться».
    private func nextButton(_ action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
            dismiss()
        } label: {
            HStack(spacing: 6) {
                Text("Дальше:")
                Text(nextTitle.tr)
                Image(systemName: "chevron.right")
            }
            .font(.subheadline.weight(.bold)).foregroundStyle(.white)
            .padding(.horizontal, 16).padding(.vertical, 11)
            .background(.black.opacity(0.5), in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.goldLight.opacity(0.6), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .padding(.bottom, 20)
    }

    /// Копия с понятным именем для «Поделиться».
    private func named(_ url: URL, _ suffix: String) -> URL {
        let safe = title.replacingOccurrences(of: "/", with: "-")
        let target = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe) — \("кино‑прогулка".tr) \(suffix).mp4")
        try? FileManager.default.removeItem(at: target)
        return (try? FileManager.default.copyItem(at: url, to: target)).map { target } ?? url
    }

    /// Видео 4K с мини‑картой и подписями — снимает iPhone (1–2 минуты), дальше берётся готовое.
    private func share4K() async {
        guard let key, busy == nil else { return }
        if let ready = CineWalkStore.video4K(key) { share = SharedFile(url: named(ready, "4K")); return }
        busy = "Снимаем видео 4K…".tr
        UIApplication.shared.isIdleTimerDisabled = true
        defer { busy = nil; UIApplication.shared.isIdleTimerDisabled = false }
        let folder = CineWalkStore.folder(key)
        var depths = CineParallax.loadDepths(count: frames.count, from: folder)
        if depths.contains(where: { $0 == nil }) {
            depths = await CineParallax.depths(for: frames) { _ in }
            CineParallax.saveDepths(depths, to: folder)
        }
        let target = folder.appendingPathComponent("walk-4k.mp4")
        let outside: Bool = exterior ?? (map == nil)
        do {
            _ = try await CineParallax.render(frames: frames, depths: depths, map: map, title: title, exterior: outside,
                                              size: CGSize(width: 3840, height: 2160), overlays: true, to: target) { value in
                busy = "Снимаем видео 4K…".tr + " \(Int(value * 100)) %"
            }
            share = SharedFile(url: named(target, "4K"))
            store.registerMeaningfulAction()
        } catch {
            try? FileManager.default.removeItem(at: target)
            note = error.localizedDescription
        }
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

// MARK: - Снять кино‑прогулку на iPhone: глубина кадров (нейросеть на iPhone) → объёмные кадры → видео и трек камеры

@MainActor
final class CineWalkMaker: ObservableObject {
    @Published var progress: Double?
    @Published var stage = ""
    /// Идёт съёмка (в том числе когда её отменили и iPhone ещё останавливается).
    @Published private(set) var running = false
    private var cancelled = false

    /// «Отмена»: экран ожидания убирается сразу, недоснятое видео удаляется.
    func cancel() {
        guard running else { return }
        cancelled = true
        progress = nil
    }

    private func report(_ value: Double) {
        if !cancelled { progress = value }
    }

    struct Output { let video: URL; let track: CineTrack?; let frames: [PhotoTourFrame] }

    /// key — ключ кадров этого проекта: видео, трек и глубина кадров хранятся рядом с кадрами.
    func make(key: String, frames: [PhotoTourFrame], map: WalkMap?, title: String, exterior: Bool = false) async throws -> Output {
        guard frames.count >= 2 else { throw CineParallax.Failure.frames }
        guard !running else { throw CancellationError() }
        running = true
        cancelled = false
        progress = 0
        stage = "Нейросеть iPhone находит глубину кадров".tr
        UIApplication.shared.isIdleTimerDisabled = true
        defer { progress = nil; running = false; UIApplication.shared.isIdleTimerDisabled = false }
        let folder = CineWalkStore.folder(key)
        let video = folder.appendingPathComponent("walk.mp4")
        let trackFile = folder.appendingPathComponent("track.json")
        // Трек пишется последним: пока его нет, видео считается недоснятым и не открывается как готовое.
        try? FileManager.default.removeItem(at: trackFile)
        let depths = await CineParallax.depths(for: frames) { [weak self] value in self?.report(0.2 * value) }
        if cancelled || Task.isCancelled { throw CancellationError() }
        CineParallax.saveDepths(depths, to: folder)
        stage = "Камера проходит по комнатам".tr
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("walk-4k.mp4"))
        let track: CineTrack
        do {
            track = try await CineParallax.render(frames: frames, depths: depths, map: map, title: title, exterior: exterior,
                                                  size: CGSize(width: 1920, height: 1080), overlays: false, to: video) { [weak self] value in
                self?.report(0.2 + 0.79 * value)
            }
        } catch {
            try? FileManager.default.removeItem(at: video)
            if cancelled || Task.isCancelled { throw CancellationError() }
            throw error
        }
        if let data = try? JSONEncoder().encode(track) { try? data.write(to: trackFile) }
        // Отменили, но iPhone успел доснять — видео остаётся и в следующий раз откроется сразу.
        if cancelled { throw CancellationError() }
        Haptics.success()
        return Output(video: video, track: track, frames: frames)
    }
}

extension CineWalkStore {
    /// Кино‑прогулка снята до конца: есть и видео, и трек камеры (он пишется последним).
    static func ready(_ key: String) -> Bool {
        guard video(key) != nil else { return false }
        return FileManager.default.fileExists(atPath: folder(key).appendingPathComponent("track.json").path)
    }
}

/// Полоса прогресса «iPhone снимает» поверх экрана.
struct CineWalkProgressOverlay: View {
    let progress: Double
    let stage: String
    /// «Отмена» — если съёмку можно остановить.
    var onCancel: (() -> Void)?
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "film.stack").font(.system(size: 34, weight: .semibold)).foregroundStyle(Theme.goldLight)
            ProgressView(value: progress).tint(Theme.goldLight).frame(width: 230)
            Text("Снимаем кино‑прогулку".tr + " · \(Int(progress * 100)) %").font(.headline).foregroundStyle(.white).monospacedDigit()
            Text(stage).font(.subheadline).foregroundStyle(.white.opacity(0.75))
            Text("Около минуты, бесплатно. Снимает сам iPhone — не закрывайте экран.").font(.footnote).foregroundStyle(.white.opacity(0.6))
                .multilineTextAlignment(.center).padding(.horizontal, 34)
            if let onCancel {
                Button { Haptics.tap(); onCancel() } label: {
                    Text("Отмена").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                        .padding(.horizontal, 22).padding(.vertical, 11)
                        .background(Color.white.opacity(0.16), in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black.opacity(0.88))
    }
}
