import SwiftUI
import AVKit

// MARK: - «Оживить»: картинка становится коротким роликом — камера плывёт, свет дышит, шторы качаются
// Считает сам iPhone, бесплатно: глубину и шторы находит нейросеть (`OnDeviceVision`), движение — `PhotoAlive`.

@MainActor enum PhotoAliveMaker {
    /// Форма ролика: весь кадр картинки или вертикальный — для сторис.
    enum Shape: String, CaseIterable, Identifiable {
        case whole, story
        var id: String { rawValue }
        /// Русский ключ.
        var title: String { self == .whole ? "Как на картинке" : "Для сторис" }
    }

    /// Та же картинка в той же форме — тот же ролик.
    static func mark(_ image: UIImage, _ shape: Shape) -> String {
        String(pictureMark(Data(RenderSketch.rgba(image, width: 64, height: 64) ?? []) + Data(shape.rawValue.utf8)).prefix(8)).uppercased()
    }

    static func make(_ image: UIImage, shape: Shape, title: String, progress: @escaping (Double) -> Void) async throws -> URL {
        guard let cg = image.uprightCGImage(maxSide: 1920) else { throw FinishEngine.Failure.photo }
        progress(0.04)
        // Без глубины картинка тоже оживает: просто плывёт целиком.
        let depth = try? await OnDeviceVision.shared.depth(cg)
        progress(0.12)
        let parts = try? await OnDeviceVision.shared.segment(cg)
        progress(0.18)
        try Task.checkCancellation()
        let picture = HouseBuildBox(value: cg)
        let made = await Task.detached(priority: .userInitiated) { () -> PhotoAlive? in
            guard let pixels = FinishEngine.rgba(picture.value) else { return nil }
            return PhotoAlive(width: picture.value.width, height: picture.value.height, pixels: pixels,
                              near: { u, v in depth.map { Double($0.sample(Float(u), Float(v))) } ?? 0.5 },
                              curtain: { u, v in
                                  guard let parts, parts.width > 0, parts.height > 0 else { return 0 }
                                  let x = min(parts.width - 1, Int(u * Double(parts.width))), y = min(parts.height - 1, Int(v * Double(parts.height)))
                                  return OnDeviceVision.curtainLabels.contains(parts.labels[y * parts.width + x]) ? 1 : 0
                              })
        }.value
        guard let made else { throw FinishEngine.Failure.photo }

        let aspect = Double(cg.width) / Double(cg.height)
        let size = shape == .story ? CGSize(width: 1080, height: 1920) : frame(aspect)
        let crop = PhotoAlive.crop(aspect: aspect, frame: Double(size.width / size.height), focus: shape == .story ? await ReelFocusFinder.focus(cg) : (0.5, 0.5))
        let stamp = String(UUID().uuidString.prefix(6))
        let silent = ReelComposer.folder.appendingPathComponent("alive-\(stamp).mp4"), sound = ReelComposer.folder.appendingPathComponent("alive-\(stamp).m4a")
        let output = ReelComposer.folder.appendingPathComponent(ReelComposer.fileName(title, stamp: stamp))
        defer { for url in [silent, sound] { try? FileManager.default.removeItem(at: url) } }
        let writer = try CineVideoWriter(url: silent, size: size, fps: PhotoAlive.fps)
        do {
            for n in 0..<PhotoAlive.frames {
                try Task.checkCancellation()
                // Точки считаем в фоне: главный поток свободен, окно слушается.
                try await writer.append(n) { buffer in
                    let frame = HouseBuildBox(value: (alive: made, buffer: buffer))
                    await Task.detached(priority: .userInitiated) { draw(frame.value.alive, at: Double(n) / Double(PhotoAlive.frames), into: frame.value.buffer, crop: crop) }.value
                }
                if n % 5 == 0 { progress(0.2 + 0.74 * Double(n) / Double(PhotoAlive.frames)) }
            }
            try await writer.finish()
        } catch {
            writer.cancel()
            throw error
        }
        progress(0.96)
        // Звук — ветер за окном; не вышло со звуком — ролик без него, а не ошибка.
        let wind = ReelMusic.breeze.samples(seconds: PhotoAlive.seconds).map { $0 * 0.35 }
        if (try? ReelSound.write(wind, rate: ReelMusic.rate, to: sound)) != nil, (try? await ReelComposer.mux(video: silent, audio: sound, to: output, passthrough: true)) != nil {
            progress(1)
            return output
        }
        try? FileManager.default.removeItem(at: output)
        try FileManager.default.moveItem(at: silent, to: output)
        progress(1)
        return output
    }

    /// Размер видео в пропорции картинки: чётные стороны, длинная — 1920.
    private static func frame(_ aspect: Double) -> CGSize {
        func even(_ value: Double) -> CGFloat { CGFloat((value / 2).rounded() * 2) }
        return aspect >= 1 ? CGSize(width: 1920, height: even(1920 / aspect)) : CGSize(width: even(1920 * aspect), height: 1920)
    }

    private nonisolated static func draw(_ alive: PhotoAlive, at t: Double, into buffer: CVPixelBuffer, crop: (x: Double, y: Double, width: Double, height: Double)) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer), stride = CVPixelBufferGetBytesPerRow(buffer)
        let out = HouseBuildBox(value: base.assumingMemoryBound(to: UInt8.self))
        // Полосами по всем ядрам: строки друг от друга не зависят.
        let bands = 12
        DispatchQueue.concurrentPerform(iterations: bands) { band in
            alive.draw(at: t, into: out.value, w: w, h: h, stride: stride, crop: crop, rows: (h * band / bands)..<(h * (band + 1) / bands))
        }
    }
}

/// Окно «Оживить»: ролик начинает делаться сам, готовый крутится по кругу; под ним — «Отправить» и «В «Фото»».
struct PhotoAliveSheet: View {
    let image: UIImage
    /// Русский ключ или готовая подпись: имя файла.
    let title: String
    @Environment(\.dismiss) private var dismiss
    @State private var shape = PhotoAliveMaker.Shape.story
    @State private var clips: [PhotoAliveMaker.Shape: URL] = [:]
    @State private var progress = 0.0
    @State private var started = Date()
    @State private var problem: String?
    @State private var saved: Bool?
    @State private var player: AVQueuePlayer?
    @State private var looper: AVPlayerLooper?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Живое фото")
                MaketSegments(selection: $shape, items: PhotoAliveMaker.Shape.allCases.map { ($0, $0.title, nil) }, fill: true)
                stage
                if let problem { DesignFailureCard(text: problem) { self.problem = nil } }
                switch saved {
                case true: SavedLine(text: "Сохранено в «Фото»")
                case false: DesignFailureCard(text: PictureActions.noAccess)
                default: EmptyView()
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 20).readableWidth()
        }
        .screenBackground()
        .maketPinned {
            if let clip = clips[shape] {
                ShareLink(item: clip) { MaketButtonFace(title: "Отправить", icon: "paperplane") }.buttonStyle(.pressScale)
                Button { Haptics.tap(); save(clip) } label: { SecondaryActionLabel(title: "В «Фото»", icon: "square.and.arrow.down") }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
            }
        }
        .helperScreen("Живое фото")
        .task(id: problem == nil ? shape.rawValue : "") { await prepare() }
        .onDisappear { player?.pause(); VoiceSession.shared.end(.video) }
    }

    @ViewBuilder private var stage: some View {
        if clips[shape] != nil, let player {
            VideoPlayer(player: player)
                .aspectRatio(shape == .story ? 9.0 / 16.0 : max(0.5, image.size.width / max(1, image.size.height)), contentMode: .fit)
                .frame(maxHeight: 520)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .frame(maxWidth: .infinity)
        } else if problem == nil {
            WaitCard(title: "Оживляем картинку…", picture: image, startedAt: started, expected: 25, progress: progress,
                     lines: [.init("iphone", "Бесплатно, считает сам iPhone. Не закрывайте это окно.")])
        }
    }

    /// Нужной формы ещё нет — собрать; есть — показать.
    private func prepare() async {
        guard problem == nil else { return }
        player?.pause()
        saved = nil
        if let ready = clips[shape] { play(ready); return }
        let wanted = shape, mark = PhotoAliveMaker.mark(image, wanted)
        if let ready = MyFiles.find(mark, in: .videos) { clips[wanted] = ready; play(ready); return }
        started = Date()
        progress = 0
        ScreenAwake.hold("alive")
        defer { ScreenAwake.release("alive") }
        do {
            let url = try await PhotoAliveMaker.make(image, shape: wanted, title: title.tr) { value in if wanted == shape { progress = value } }
            clips[wanted] = url
            MyFiles.add(file: url, to: .videos, title: title.tr, mark: mark)
            Haptics.success()
            if wanted == shape { play(url) }
        } catch is CancellationError {
            // Выбрали другую форму или закрыли окно.
        } catch {
            if wanted == shape { problem = "Не получилось оживить картинку. Попробуйте ещё раз." }
        }
    }

    private func play(_ url: URL) {
        try? VoiceSession.shared.begin(.video)
        let queue = AVQueuePlayer()
        looper = AVPlayerLooper(player: queue, templateItem: AVPlayerItem(url: url))
        player = queue
        queue.play()
    }

    private func save(_ url: URL) {
        Task {
            let ok = await MediaSaver.save(videos: [url])
            withAnimation(.snappy) { saved = ok }
            if ok { Haptics.success() } else { Haptics.warning() }
        }
    }
}

/// Картинка, которую оживляют (для листа).
struct AlivePicture: Identifiable {
    let id = UUID()
    let image: UIImage
    let title: String
}
