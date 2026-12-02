import SwiftUI
import SceneKit
import AVFoundation

// MARK: - Фото‑тур: фотореалистичные кадры (ИИ по точному 3D проекта) играют как видео —
// камера медленно наезжает, кадры перетекают, мини‑карта‑синька показывает, где мы и куда смотрим.

struct PhotoTourFrame: Identifiable {
    let id = UUID()
    let image: UIImage
    var pose: WalkPose?
    var room: Int?
}

enum PhotoTourMath {
    static func lerp(_ a: WalkPose, _ b: WalkPose, _ u: Double) -> WalkPose {
        let turn = remainder(b.yaw - a.yaw, 2 * .pi)
        return WalkPose(x: a.x + (b.x - a.x) * u, y: a.y + (b.y - a.y) * u, yaw: a.yaw + turn * u, pitch: a.pitch + (b.pitch - a.pitch) * u)
    }

    /// Какой кадр идёт в момент t, доля внутри кадра и примесь следующего (перетекание последние `fade` секунд).
    static func position(_ t: Double, count: Int, duration: Double, fade: Double, loop: Bool = true) -> (i: Int, next: Int, u: Double, mix: Double) {
        guard count > 0 else { return (0, 0, 0, 0) }
        let cycle = Double(count) * duration
        let local = loop ? t.truncatingRemainder(dividingBy: cycle) : min(t, cycle - 0.001)
        let i = min(count - 1, Int(local / duration))
        let u = (local - Double(i) * duration) / duration
        let start = 1 - fade / duration
        let last = !loop && i == count - 1
        let mix = count > 1 && !last ? max(0, min(1, (u - start) / (1 - start))) : 0
        return (i, (i + 1) % count, u, mix)
    }

    /// Наезд камеры: чётные кадры приближаются, нечётные отдаляются, со сдвигом вбок.
    static func kenBurns(index: Int, u: Double) -> (scale: CGFloat, dx: CGFloat, dy: CGFloat) {
        let zoom = index % 2 == 0 ? u : 1 - u
        let side: Double = index % 3 == 0 ? 1 : (index % 3 == 1 ? -1 : 0.5)
        return (CGFloat(1.04 + 0.09 * zoom), CGFloat(side * (u - 0.5) * 0.045), CGFloat((u - 0.5) * -0.015))
    }
}

/// Мини‑карта без наблюдения: положение передаётся напрямую.
struct MiniMapCanvas: View {
    let map: WalkMap
    let pose: WalkPose?
    var current: Int?
    var body: some View {
        Canvas { context, size in
            context.withCGContext { cg in
                WalkMiniMap.draw(cg, rect: CGRect(origin: .zero, size: size), map: map, pose: pose, current: current, labels: false)
            }
        }
    }
}

struct PhotoTourPlayer: View {
    let frames: [PhotoTourFrame]
    var map: WalkMap?
    var showMap = true
    var captions = true
    var duration = 4.6
    var paused = false
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: paused || frames.isEmpty)) { context in
            let t = context.date.timeIntervalSince(start)
            let p = PhotoTourMath.position(t, count: frames.count, duration: duration, fade: 1.1)
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    Color.black
                    if !frames.isEmpty {
                        layer(index: p.i, u: p.u, size: geo.size)
                        if p.mix > 0 { layer(index: p.next, u: 0, size: geo.size).opacity(p.mix) }
                        if showMap, let map { minimap(map, i: p.i, next: p.next, mix: p.mix) }
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if captions, let map, !frames.isEmpty { caption(map, i: p.i, u: p.u, mix: p.mix) }
                }
            }
            .clipped()
        }
        .onAppear { start = Date() }
        .accessibilityHidden(true)
    }

    private func layer(index: Int, u: Double, size: CGSize) -> some View {
        let k = PhotoTourMath.kenBurns(index: index, u: u)
        return Image(uiImage: frames[index].image).resizable().scaledToFill()
            .frame(width: size.width, height: size.height)
            .scaleEffect(k.scale)
            .offset(x: k.dx * size.width, y: k.dy * size.height)
            .frame(width: size.width, height: size.height)
            .clipped()
    }

    private func minimap(_ map: WalkMap, i: Int, next: Int, mix: Double) -> some View {
        let pose = blendedPose(i: i, next: next, mix: mix)
        let b = map.bounds
        let aspect = min(1.2, max(0.55, CGFloat(max(0.5, b.maxY - b.minY) / max(0.5, b.maxX - b.minX))))
        return MiniMapCanvas(map: map, pose: pose, current: mix > 0.5 ? frames[next].room : frames[i].room)
            .frame(width: 104, height: 104 * aspect)
            .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
            .padding(10)
    }

    private func blendedPose(i: Int, next: Int, mix: Double) -> WalkPose? {
        guard let a = frames[i].pose else { return nil }
        guard let b = frames[next].pose, mix > 0 else { return a }
        return PhotoTourMath.lerp(a, b, WalkMap.smooth(mix))
    }

    @ViewBuilder private func caption(_ map: WalkMap, i: Int, u: Double, mix: Double) -> some View {
        if let r = frames[i].room, map.rooms.indices.contains(r) {
            let room = map.rooms[r]
            Text(room.name + " · " + Units.area(room.area))
                .font(.system(.subheadline, design: .serif, weight: .bold)).foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(.black.opacity(0.4), in: Capsule())
                .padding(12)
                .opacity(min(1, u * 5) * (1 - mix))
        }
    }
}

// MARK: - Прогулка по готовому рендеру: точки обзора по комнатам, в каждой — фотореалистичный кадр ИИ.
// Пальцем — осмотреться (кадр шире экрана), «Вперёд»/«Назад», кадры внизу — шаг к другой точке: кадр приближается
// в сторону следующей точки и перетекает в неё, как шаг по комнате. Мини‑план показывает, где вы и куда смотрите.

struct RenderWalkView: View {
    let frames: [PhotoTourFrame]
    var map: WalkMap?
    let title: String
    /// Снять «кино» — видео с живым движением камеры из этих кадров.
    var onCine: (() -> Void)?
    /// Открыть 3D‑модель (быстрый просмотр без рендера).
    var onModel: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore
    @State private var shown = 0
    @State private var incoming: Int?
    @State private var phase: CGFloat = 0
    /// Куда смотрим в пределах кадра: −1 — левый край, 1 — правый.
    @State private var look: CGFloat = 0
    @State private var lookStart: CGFloat?
    @State private var autoplay = false
    @State private var hint = true
    @State private var exporting: Double?
    @State private var share: SharedFile?
    @State private var shareImages: [URL]?
    @State private var note: String?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if !frames.isEmpty {
                    layer(shown, size: geo.size, look: look)
                        .scaleEffect(incoming == nil ? 1 : 1 + 0.32 * phase, anchor: zoomAnchor)
                        .opacity(incoming == nil ? 1 : Double(1 - phase))
                    if let incoming {
                        layer(incoming, size: geo.size, look: 0)
                            .scaleEffect(1.12 - 0.12 * phase)
                            .opacity(Double(phase))
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 4)
                .onChanged { value in
                    guard !frames.isEmpty else { return }
                    let half = max(1, overflow(shown, size: geo.size) / 2)
                    if lookStart == nil { lookStart = look; hint = false; autoplay = false }
                    look = max(-1, min(1, (lookStart ?? 0) - value.translation.width / half))
                }
                .onEnded { _ in lookStart = nil })
        }
        .ignoresSafeArea()
        .overlay { hud }
        .overlay {
            if let exporting {
                VStack(spacing: 14) {
                    ProgressView(value: exporting).tint(Theme.goldLight).frame(width: 220)
                    Text("Снимаем видео прогулки…".tr + " \(Int(exporting * 100)) %").font(.headline).foregroundStyle(.white).monospacedDigit()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black.opacity(0.85))
            }
        }
        .statusBarHidden()
        .task(id: autoplay) { await walkOn() }
        .sheet(item: $share) { file in ActivityShareSheet(items: [file.url]) }
        .sheet(isPresented: Binding(get: { shareImages != nil }, set: { if !$0 { shareImages = nil } })) {
            ActivityShareSheet(items: shareImages ?? [])
        }
    }

    // MARK: Кадр

    private func size(of index: Int, in screen: CGSize) -> CGSize {
        let image = frames[index].image
        let aspect = image.size.width / max(1, image.size.height)
        let height = max(screen.height, screen.width / max(0.1, aspect))
        return CGSize(width: height * aspect, height: height)
    }

    private func overflow(_ index: Int, size screen: CGSize) -> CGFloat { max(0, size(of: index, in: screen).width - screen.width) }

    private func layer(_ index: Int, size screen: CGSize, look: CGFloat) -> some View {
        let full = size(of: index, in: screen)
        return Image(uiImage: frames[index].image).resizable()
            .frame(width: full.width, height: full.height)
            .offset(x: -look * max(0, full.width - screen.width) / 2)
            .frame(width: screen.width, height: screen.height)
            .clipped()
    }

    /// Приближаемся в ту сторону, где следующая точка (если она в поле зрения).
    private var zoomAnchor: UnitPoint {
        guard let incoming, let a = frames[shown].pose, let b = frames[incoming].pose else { return .center }
        let bearing = atan2(b.y - a.y, b.x - a.x)
        let relative = remainder(bearing - a.yaw, 2 * .pi)
        return UnitPoint(x: 0.5 + max(-0.42, min(0.42, relative / (78 * .pi / 180))), y: 0.55)
    }

    private func go(_ index: Int) {
        guard frames.indices.contains(index), index != shown, incoming == nil else { return }
        Haptics.tap()
        hint = false
        incoming = index
        phase = 0
        withAnimation(.easeInOut(duration: 0.85)) { phase = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
            shown = index
            incoming = nil
            phase = 0
            look = 0
        }
    }

    /// Авто‑прогулка: в каждой точке плавно осмотреться и шагнуть дальше.
    private func walkOn() async {
        guard autoplay, frames.count > 1 else { return }
        while autoplay, !Task.isCancelled {
            withAnimation(.easeInOut(duration: 2.8)) { look = look > 0 ? -0.6 : 0.6 }
            try? await Task.sleep(nanoseconds: 3_300_000_000)
            guard autoplay, !Task.isCancelled else { return }
            go((shown + 1) % frames.count)
            try? await Task.sleep(nanoseconds: 1_100_000_000)
        }
    }

    // MARK: Управление

    private var hud: some View {
        VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                if let map, frames.indices.contains(shown) {
                    let b = map.bounds
                    let aspect = min(1.2, max(0.55, CGFloat(max(0.5, b.maxY - b.minY) / max(0.5, b.maxX - b.minX))))
                    MiniMapCanvas(map: map, pose: frames[shown].pose, current: frames[shown].room)
                        .frame(width: 120, height: 120 * aspect)
                        .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
                }
                Spacer()
                Menu {
                    if let onCine { Button { dismiss(); onCine() } label: { Label("Кино‑видео с движением камеры", systemImage: "film") } }
                    Button { Task { await export(vertical: false) } } label: { Label("Видео 4K 16:9 — YouTube, объявление", systemImage: "4k.tv") }
                    Button { Task { await export(vertical: true) } } label: { Label("Видео 4K 9:16 — Reels, Stories, TikTok", systemImage: "rectangle.portrait") }
                    Button { shareFrames() } label: { Label("Поделиться кадрами", systemImage: "photo.on.rectangle") }
                    if let onModel { Button { dismiss(); onModel() } label: { Label("3D‑модель (без рендера)", systemImage: "cube") } }
                } label: {
                    Image(systemName: "ellipsis").font(.headline).foregroundStyle(.white).frame(width: 44, height: 44).background(.black.opacity(0.45), in: Circle())
                }
                .accessibilityLabel("Видео и кадры")
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.headline).foregroundStyle(.white).frame(width: 44, height: 44).background(.black.opacity(0.45), in: Circle())
                }
                .accessibilityLabel("Закрыть")
            }
            .padding(.horizontal, 16).padding(.top, 8)
            if let map, frames.indices.contains(shown), let r = frames[shown].room, map.rooms.indices.contains(r) {
                Text(map.rooms[r].name + " · " + String(format: "точка %lld из %lld".tr, shown + 1, frames.count))
                    .font(.system(.subheadline, design: .serif, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 7).background(.black.opacity(0.4), in: Capsule())
            }
            if hint {
                Text("Ведите пальцем — осмотреться. «Вперёд» или кадр внизу — шагнуть в другую точку.")
                    .font(.footnote.weight(.semibold)).foregroundStyle(.white).multilineTextAlignment(.center)
                    .padding(10).background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(.horizontal, 24)
            }
            Spacer()
            if let note { Text(note.tr).font(.caption).foregroundStyle(.white).padding(10).background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 12)) }
            HStack(spacing: 10) {
                step("Назад", icon: "chevron.left") { go((shown - 1 + frames.count) % max(1, frames.count)) }
                Button { Haptics.tap(); hint = false; autoplay.toggle() } label: {
                    Label(autoplay ? "Пауза" : "Авто", systemImage: autoplay ? "pause.fill" : "play.fill")
                        .font(.subheadline.weight(.bold)).foregroundStyle(.white).lineLimit(1).fixedSize()
                        .padding(.horizontal, 14).padding(.vertical, 13).background(.black.opacity(0.5), in: Capsule())
                }
                .buttonStyle(PremiumPressStyle())
                .accessibilityLabel(autoplay ? "Пауза" : "Авто‑прогулка")
                step("Вперёд", icon: "chevron.right", primary: true) { go((shown + 1) % max(1, frames.count)) }
            }
            .padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(frames.indices, id: \.self) { index in
                        Button { go(index) } label: {
                            Image(uiImage: frames[index].image).resizable().scaledToFill()
                                .frame(width: 76, height: 50).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(index == shown ? Theme.goldLight : .white.opacity(0.35), lineWidth: index == shown ? 3 : 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(format: "Точка %lld".tr, index + 1))
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 18)
        }
    }

    private func step(_ title: String, icon: String, primary: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if !primary { Image(systemName: icon) }
                Text(title.tr)
                if primary { Image(systemName: icon) }
            }
            .font(.headline).foregroundStyle(primary ? Theme.onAccent : .white)
            .frame(maxWidth: .infinity).padding(.vertical, 13)
            .background(primary ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Color.black.opacity(0.5)), in: Capsule())
        }
        .buttonStyle(PremiumPressStyle())
        .disabled(frames.count < 2)
    }

    private func export(vertical: Bool) async {
        guard exporting == nil else { return }
        autoplay = false
        exporting = 0
        defer { exporting = nil }
        do {
            let url = try await PhotoTourVideo.render(frames: frames, map: map, vertical: vertical, title: title) { exporting = $0 }
            Haptics.success()
            share = SharedFile(url: url)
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

// MARK: Полноэкранный фото‑тур: смотреть, выгрузить видео 4K и кадры

struct PhotoTourScreen: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore
    let frames: [PhotoTourFrame]
    var map: WalkMap?
    let title: String
    @State private var exporting: Double?
    @State private var share: SharedFile?
    @State private var shareImages: [URL]?
    @State private var note: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            PhotoTourPlayer(frames: frames, map: map, paused: exporting != nil).ignoresSafeArea()
            VStack {
                HStack {
                    Label("Фото‑тур", systemImage: "sparkles").font(.headline).foregroundStyle(.white)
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
                        Button { Task { await export(vertical: false) } } label: { Label("Видео 4K 16:9 — YouTube, объявление", systemImage: "4k.tv") }
                        Button { Task { await export(vertical: true) } } label: { Label("Видео 4K 9:16 — Reels, Stories, TikTok", systemImage: "rectangle.portrait") }
                    } label: {
                        Label("Видео тура", systemImage: "video.fill").font(.subheadline.weight(.bold)).foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 16).padding(.vertical, 12).background(Theme.accentGradient, in: Capsule())
                    }
                    Button { shareFrames() } label: {
                        Label("Кадры", systemImage: "photo.on.rectangle").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                            .padding(.horizontal, 16).padding(.vertical, 12).background(.black.opacity(0.45), in: Capsule())
                    }
                }
                .padding(.bottom, 24)
            }
            if let exporting {
                VStack(spacing: 14) {
                    ProgressView(value: exporting).tint(Theme.goldLight).frame(width: 220)
                    Text("Снимаем видео тура…".tr + " \(Int(exporting * 100)) %").font(.headline).foregroundStyle(.white).monospacedDigit()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black.opacity(0.85))
            }
        }
        .statusBarHidden()
        .sheet(item: $share) { file in ActivityShareSheet(items: [file.url]) }
        .sheet(isPresented: Binding(get: { shareImages != nil }, set: { if !$0 { shareImages = nil } })) {
            ActivityShareSheet(items: shareImages ?? [])
        }
    }

    private func export(vertical: Bool) async {
        guard exporting == nil else { return }
        exporting = 0
        defer { exporting = nil }
        do {
            let url = try await PhotoTourVideo.render(frames: frames, map: map, vertical: vertical, title: title) { exporting = $0 }
            Haptics.success()
            share = SharedFile(url: url)
            store.registerMeaningfulAction()
        } catch { note = error.localizedDescription }
    }

    private func shareFrames() {
        let safe = title.replacingOccurrences(of: "/", with: "-")
        let urls = frames.enumerated().compactMap { index, frame -> URL? in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe) — \(index + 1).jpg")
            guard let data = frame.image.jpegData(compressionQuality: 0.92), (try? data.write(to: url)) != nil else { return nil }
            return url
        }
        shareImages = urls
    }
}

// MARK: Видео фото‑тура (4K, наезд и перетекание, мини‑карта и подписи)

enum PhotoTourVideo {
    @MainActor static func render(frames: [PhotoTourFrame], map: WalkMap?, vertical: Bool, title: String,
                                  progress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        let size = vertical ? CGSize(width: 2160, height: 3840) : CGSize(width: 3840, height: 2160)
        let fps = 30, perFrame = 4.6, fade = 1.1
        let safe = title.replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe) — фото‑тур 4K\(vertical ? " 9x16" : "").mp4")
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 40_000_000, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width), kCVPixelBufferHeightKey as String: Int(size.height),
        ])
        guard writer.canAdd(input) else { throw WalkthroughVideo.Failure.writer }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? WalkthroughVideo.Failure.writer }
        writer.startSession(atSourceTime: .zero)
        let total = Int(Double(frames.count) * perFrame * Double(fps))
        for n in 0..<max(1, total) {
            let t = Double(n) / Double(fps)
            let p = PhotoTourMath.position(t, count: frames.count, duration: perFrame, fade: fade, loop: false)
            let picture = composite(frames, p: p, size: size)
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 3_000_000) }
            guard let pool = adaptor.pixelBufferPool else { throw WalkthroughVideo.Failure.writer }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else { throw WalkthroughVideo.Failure.writer }
            let fadeIn = min(1, t / 0.6), fadeOut = min(1, (Double(total - n) / Double(fps)) / 0.6)
            let dark = 1 - min(fadeIn, fadeOut)
            if let map, let a = frames[p.i].pose {
                let b = frames[p.next].pose ?? a
                let pose = PhotoTourMath.lerp(a, b, WalkMap.smooth(p.mix))
                let room = frames[p.mix > 0.5 ? p.next : p.i].room ?? 0
                let item = map.rooms.indices.contains(room) ? map.rooms[room] : nil
                let alpha = min(1, p.u * 5) * (1 - p.mix)
                WalkthroughVideo.compose(buffer, size: size, frame: picture, map: map, pose: pose, current: room, dark: dark,
                                         caption: item?.name ?? "", subcaption: item.map { Units.area($0.area) } ?? "", captionAlpha: item == nil ? 0 : alpha,
                                         vertical: vertical, title: title)
            } else {
                WalkthroughVideo.composePlain(buffer, size: size, frame: picture, dark: dark, vertical: vertical, title: title)
            }
            _ = adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(n), timescale: CMTimeScale(fps)))
            if n % 4 == 0 { progress(Double(n) / Double(max(1, total))); await Task.yield() }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? WalkthroughVideo.Failure.writer }
        progress(1)
        return url
    }

    /// Кадр видео: текущая картинка с наездом и примесь следующей.
    private static func composite(_ frames: [PhotoTourFrame], p: (i: Int, next: Int, u: Double, mix: Double), size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            draw(frames[p.i].image, index: p.i, u: p.u, size: size, alpha: 1)
            if p.mix > 0 { draw(frames[p.next].image, index: p.next, u: 0, size: size, alpha: CGFloat(p.mix)) }
        }
    }

    private static func draw(_ image: UIImage, index: Int, u: Double, size: CGSize, alpha: CGFloat) {
        let k = PhotoTourMath.kenBurns(index: index, u: u)
        let fill = max(size.width / image.size.width, size.height / image.size.height) * k.scale
        let w = image.size.width * fill, h = image.size.height * fill
        let rect = CGRect(x: (size.width - w) / 2 + k.dx * size.width, y: (size.height - h) / 2 + k.dy * size.height, width: w, height: h)
        image.draw(in: rect, blendMode: .normal, alpha: alpha)
    }
}

// MARK: Фото‑тур по своему проекту: кадры из 3D → ИИ → фотореализм (кэш на iPhone)

enum PhotoTourStore {
    static let interiorPrompt = "Transform this 3D render into a photorealistic high-end interior architectural visualization, like an Unreal Engine 5 or V-Ray archviz render: real materials (natural wood floor, matte plaster walls, soft fabrics, natural textures), soft natural daylight from the windows, warm recessed ceiling lights, realistic shadows and global illumination, a sunny landscape visible through the windows, tasteful decor (rugs, cushions, plants, art, lamps). Keep exactly the same camera angle, room geometry, walls, windows, doors, furniture placement and colors. No people, no text, no watermark."
    static let exteriorPrompt = "Transform this 3D render into a photorealistic architectural exterior visualization at golden hour, like an Unreal Engine 5 archviz render: real facade materials, the same roof covering and colors, glass windows with soft reflections, a landscaped lawn with trees and shrubs, a paved path, warm low sunlight with long soft shadows, blue sky with light clouds. Keep exactly the same house shape, proportions, roof, windows, door and camera angle. No people, no text, no watermark."

    private static func folder(_ key: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PhotoTours", isDirectory: true)
        let safe = key.replacingOccurrences(of: "/", with: "-")
        return base.appendingPathComponent(safe, isDirectory: true)
    }

    private struct Meta: Codable { var room: Int?; var x: Double?; var y: Double?; var yaw: Double?; var pitch: Double? }

    static func load(_ key: String) -> [PhotoTourFrame]? {
        let dir = folder(key)
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("meta.json")),
              let meta = try? JSONDecoder().decode([Meta].self, from: data), !meta.isEmpty else { return nil }
        let frames = meta.enumerated().compactMap { index, m -> PhotoTourFrame? in
            guard let image = UIImage(contentsOfFile: dir.appendingPathComponent("\(index).jpg").path) else { return nil }
            let pose = m.x.flatMap { x in m.y.map { WalkPose(x: x, y: $0, yaw: m.yaw ?? 0, pitch: m.pitch ?? 0) } }
            return PhotoTourFrame(image: image, pose: pose, room: m.room)
        }
        return frames.count == meta.count ? frames : nil
    }

    /// Кадры уже есть (без чтения картинок — для подписи на кнопке).
    static func exists(_ key: String) -> Bool {
        FileManager.default.fileExists(atPath: folder(key).appendingPathComponent("meta.json").path)
    }

    static func save(_ frames: [PhotoTourFrame], key: String) {
        let dir = folder(key)
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (index, frame) in frames.enumerated() { try? frame.image.jpegData(compressionQuality: 0.9)?.write(to: dir.appendingPathComponent("\(index).jpg")) }
        let meta = frames.map { Meta(room: $0.room, x: $0.pose?.x, y: $0.pose?.y, yaw: $0.pose?.yaw, pitch: $0.pose?.pitch) }
        if let data = try? JSONEncoder().encode(meta) { try? data.write(to: dir.appendingPathComponent("meta.json")) }
    }

    /// Ключ кэша: комнаты и их последние дизайны — новый дизайн, новый фото‑тур.
    static func key(_ map: WalkMap) -> String {
        let text = map.rooms.map { "\($0.id.uuidString):\($0.plan.proposals.last?.id.uuidString ?? "-"):\(Int(($0.plan.editedAt ?? $0.plan.createdAt).timeIntervalSince1970))" }.joined(separator: "|")
        var hash: UInt64 = 1469598103934665603
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        return String(hash, radix: 36)
    }

    /// Ракурсы: по два на комнату (до 4 комнат), дальше — по одному, всего не больше 8.
    static func poses(_ map: WalkMap) -> [(room: Int, pose: WalkPose)] {
        let shots = map.tour()
        let perRoom: [Double] = shots.count <= 4 ? [0.2, 0.8] : [0.5]
        return Array(shots.flatMap { shot in perRoom.map { (shot.room, WalkMap.pose(shot, at: shot.duration * $0)) } }.prefix(8))
    }
}

// MARK: Демо (онбординг, инструкции, главная): готовые фотореалистичные кадры в приложении

enum DemoRenders {
    static func image(_ name: String) -> UIImage? {
        Bundle.main.url(forResource: name, withExtension: "jpg").flatMap { UIImage(contentsOfFile: $0.path) }
    }
    static let apartment: (map: WalkMap, frames: [PhotoTourFrame])? = {
        let map = WalkMap(layout: DemoContent.apartment().layout)
        let poses = DemoContent.tourPoses(map)
        // Кадры по номеру ракурса; неудачный можно не класть в приложение — тур пойдёт по остальным.
        let frames = poses.enumerated().compactMap { index, item -> PhotoTourFrame? in
            image("demo-apt-\(index)").map { PhotoTourFrame(image: $0, pose: item.pose, room: item.room) }
        }
        return frames.count >= 3 ? (map, frames) : nil
    }()
    static let house: [PhotoTourFrame]? = {
        let frames = DemoContent.houseAngles.indices.compactMap { image("demo-house-\($0)").map { PhotoTourFrame(image: $0) } }
        return frames.count >= 2 ? frames : nil
    }()
}

/// Фотореалистичная квартира: кино‑прогулка (готовое видео) с живой мини‑картой; без видео — фото‑тур; без кадров — живой 3D.
struct DemoApartmentVisual: View {
    var showMap = true
    var paused = false
    var restart = false
    var body: some View {
        if let demo = DemoRenders.apartment {
            if let video = DemoCine.video("demo-walk") {
                CineWalkPlayer(url: video, track: DemoCine.track("demo-walk"), map: demo.map, frames: demo.frames, showMap: showMap, captions: false, paused: paused)
                    .id(restart)
            } else {
                PhotoTourPlayer(frames: demo.frames, map: demo.map, showMap: showMap, captions: false, paused: paused)
                    .id(restart)
            }
        } else {
            LiveWalkDemo(showMap: showMap, paused: paused, restart: restart)
        }
    }
}

/// Фотореалистичный дом: облёт (готовое видео); без видео — фото дома; без кадров — живой 3D‑двойник.
struct DemoHouseVisual: View {
    var paused = false
    var body: some View {
        if let video = DemoCine.video("demo-house") {
            CineWalkPlayer(url: video, track: nil, map: nil, frames: [], showMap: false, captions: false, paused: paused)
        } else if let frames = DemoRenders.house {
            PhotoTourPlayer(frames: frames, map: nil, showMap: false, captions: false, duration: 5, paused: paused)
        } else {
            LiveTwinDemo(paused: paused)
        }
    }
}
