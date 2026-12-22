import SwiftUI
import SceneKit
import AVFoundation
import AVKit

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
        guard count > 0, duration > 0, t.isFinite else { return (0, 0, 0, 0) }
        let cycle = Double(count) * duration
        var local = loop ? t.truncatingRemainder(dividingBy: cycle) : min(t, cycle - 0.001)
        // Часы ленты могут отставать от `start`: после паузы лента отдаёт прежнее время, а `start` уже обновился.
        // Минус — не кадр «−2», а начало круга.
        if local < 0 { local = loop ? local + cycle : 0 }
        let i = max(0, min(count - 1, Int(local / duration)))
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
    /// Насколько поднять подпись комнаты над низом: под ней кнопки экрана.
    var captionLift: CGFloat = 0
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
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(4)
            .glassCard(radius: 16)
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
                .font(.system(.subheadline, design: .default, weight: .bold)).foregroundStyle(Theme.ink)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .glassSurface(in: MaketPlate())
                .padding(12)
                .padding(.bottom, captionLift)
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
    /// Подписи комнат по кадрам, когда плана квартиры нет (сохранённая прогулка из «Мои файлы»).
    var roomNames: [String] = []
    /// Только что нарисована и сохранена — сказать, где она и что с ней можно делать.
    var justSaved = false
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore
    @State private var sharingLink = false
    @State private var shown = 0
    @State private var incoming: Int?
    @State private var phase: CGFloat = 0
    /// Куда смотрим в пределах кадра: −1 — левый край, 1 — правый.
    @State private var look: CGFloat = 0
    @State private var lookStart: CGFloat?
    @State private var autoplay = false
    @State private var hint = true
    @State private var exporting: Double?
    @State private var exportTask: Task<Void, Never>?
    @State private var share: SharedFile?
    @State private var shareImages: [URL]?
    @State private var note: String?
    @State private var saved: SavedNotice?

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
                    ProgressView(value: exporting).tint(Theme.mint).frame(width: 220)
                    Text("Снимаем видео прогулки…".tr + " \(Int(exporting * 100)) %").font(.headline).foregroundStyle(.white).monospacedDigit()
                    Button { Haptics.tap(); exportTask?.cancel() } label: {
                        Text("Остановить").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                            .padding(.horizontal, 22).padding(.vertical, 11)
                            .background(Color.white.opacity(0.16), in: MaketPlate())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 6)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black.opacity(0.85))
            }
        }
        .overlay {
            if sharingLink {
                VStack(spacing: 12) {
                    ProgressView().tint(Theme.mint)
                    Text("Готовим ссылку для клиента…").font(.headline).foregroundStyle(.white)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.black.opacity(0.7))
            }
        }
        .statusBarHidden()
        .task(id: autoplay) { await walkOn() }
        .onAppear {
            if justSaved {
                saved = SavedNotice(text: "Прогулка сохранена: гулять по ней снова — бесплатно, она в «Профиль → Мои файлы». Видео, ссылка для клиента и кадры — кнопка «Видео и ссылка» вверху.".tr)
            }
        }
        .sheet(item: $share) { file in ActivityShareSheet(items: [file.url]) }
        .sheet(isPresented: Binding(get: { shareImages != nil }, set: { if !$0 { shareImages = nil } })) {
            ActivityShareSheet(items: shareImages ?? [])
        }
    }

    /// Подпись комнаты кадра: по плану квартиры, а без плана — из сохранённой прогулки.
    private func roomName(_ index: Int) -> String {
        if let map, frames.indices.contains(index), let r = frames[index].room, map.rooms.indices.contains(r) { return map.rooms[r].name }
        return roomNames.indices.contains(index) ? roomNames[index] : ""
    }

    /// Прогулка для клиента: страница в браузере без приложения, ссылка — сразу в буфере и в «Отправить».
    private func shareLink() async {
        guard !sharingLink else { return }
        autoplay = false
        sharingLink = true
        defer { sharingLink = false }
        do {
            let url = try await WalkShareLink.create(frames: frames, title: title, rooms: frames.indices.map { roomName($0) })
            UIPasteboard.general.url = url
            Haptics.success()
            withAnimation { saved = SavedNotice(text: "Ссылка для клиента готова и скопирована — действует 60 дней.".tr, files: [url]) }
        } catch {
            note = error.localizedDescription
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
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .padding(4)
                        .glassCard(radius: 16)
                }
                Spacer()
                Menu {
                    Section("Прогулка сохранена — откроется снова бесплатно") {
                        Button { Task { await shareLink() } } label: { Label("Ссылка для клиента — смотреть в браузере", systemImage: "link") }
                        Button { exportTask = Task { await export(vertical: false) } } label: { Label("Видео горизонтальное, 4K — YouTube, объявление", systemImage: "4k.tv") }
                        Button { exportTask = Task { await export(vertical: true) } } label: { Label("Видео вертикальное, 4K — Reels, Stories, TikTok", systemImage: "rectangle.portrait") }
                        if let onCine { Button { dismiss(); onCine() } label: { Label("Видеоролик прогулки — рисует ИИ, платно", systemImage: "film") } }
                        Button { Task { await saveFrames() } } label: { Label("Сохранить кадры в «Фото»", systemImage: "square.and.arrow.down") }
                        Button { shareFrames() } label: { Label("Отправить кадры", systemImage: "paperplane") }
                        if let onModel { Button { dismiss(); onModel() } label: { Label("3D‑модель (без рендера)", systemImage: "cube") } }
                    }
                } label: {
                    // Кнопка с подписью: видео, ссылка и кадры на виду.
                    Label("Видео и ссылка", systemImage: "film.stack")
                        .font(.footnote.weight(.bold)).foregroundStyle(Theme.ink)
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .padding(.horizontal, 12).frame(minHeight: 44)
                        .glassSurface(in: MaketPlate())
                        .contentShape(MaketPlate())
                }
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.headline).foregroundStyle(Theme.ink).frame(width: 44, height: 44).glassSurface(in: MaketPlate())
                }
                .accessibilityLabel("Закрыть")
            }
            .padding(.horizontal, 16).padding(.top, 8)
            if frames.indices.contains(shown), !roomName(shown).isEmpty {
                Text(roomName(shown) + " · " + String(format: "точка %lld из %lld".tr, shown + 1, frames.count))
                    .font(.system(.subheadline, design: .default, weight: .bold)).foregroundStyle(Theme.ink)
                    .padding(.horizontal, 12).padding(.vertical, 7).glassSurface(in: MaketPlate())
            }
            if hint {
                Text("Ведите пальцем — осмотреться. «Вперёд» или кадр внизу — шагнуть в другую точку.")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
                    .padding(10).glassSurface(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(.horizontal, 24)
            }
            Spacer()
            if let note { Text(note.tr).font(.footnote).foregroundStyle(Theme.ink).padding(10).glassSurface(in: RoundedRectangle(cornerRadius: 12)) }
            if let saved {
                SavedNoticeBar(notice: saved, onShare: { share = saved.files.first.map { SharedFile(url: $0) } }, onClose: { withAnimation { self.saved = nil } })
            }
            HStack(spacing: 10) {
                step("Назад", icon: "chevron.left") { go((shown - 1 + frames.count) % max(1, frames.count)) }
                Button { Haptics.tap(); hint = false; autoplay.toggle() } label: {
                    Label(autoplay ? "Пауза" : "Авто", systemImage: autoplay ? "pause.fill" : "play.fill")
                        .font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1).fixedSize()
                        .padding(.horizontal, 14).padding(.vertical, 13).glassSurface(in: MaketPlate())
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
                                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(index == shown ? Theme.mint : .white.opacity(0.55), lineWidth: index == shown ? 3 : 1))
                                .scaleEffect(index == shown ? 1.08 : 1)
                                .animation(.spring(response: 0.35, dampingFraction: 0.75), value: shown)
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
            .font(.headline).foregroundStyle(primary ? Theme.onAccent : Theme.ink)
            .frame(maxWidth: .infinity).padding(.vertical, 13)
            .background(primary ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Color.clear), in: MaketPlate())
            .glassSurface(in: MaketPlate())
        }
        .buttonStyle(PremiumPressStyle())
        .disabled(frames.count < 2)
    }

    private func export(vertical: Bool) async {
        guard exporting == nil else { return }
        autoplay = false
        exporting = 0
        // Съёмка идёт минуты: погасший экран обрывает запись видео.
        UIApplication.shared.isIdleTimerDisabled = true
        defer { exporting = nil; UIApplication.shared.isIdleTimerDisabled = false }
        do {
            let url = try await PhotoTourVideo.render(frames: frames, map: map, vertical: vertical, title: title) { exporting = $0 }
            Haptics.success()
            store.registerMeaningfulAction()
            // Видео — сразу в «Фото» и в «Мои файлы» (раньше оно жило во временной папке до закрытия окна «Поделиться»).
            MyFiles.add(file: url, to: .videos, title: title)
            if await MediaSaver.save(videos: [url]) {
                withAnimation { saved = SavedNotice(text: "Видео 4K сохранено в «Фото» и в «Мои файлы».".tr, files: [url]) }
            } else {
                note = "Нет доступа к «Фото» — видео есть в «Профиль → Мои файлы», можно отправить оттуда.".tr
                share = SharedFile(url: url)
            }
        } catch {
            // «Остановить» на экране съёмки — не ошибка.
            if !(error is CancellationError) { note = error.localizedDescription }
        }
    }

    /// Все кадры прогулки (фотореализм) — в «Фото».
    private func saveFrames() async {
        if await MediaSaver.save(images: frames.map(\.image)) {
            Haptics.success()
            withAnimation { saved = SavedNotice(text: String(format: "Кадров сохранено в «Фото»: %lld.".tr, frames.count)) }
        } else {
            note = "Нет доступа к «Фото» — отправьте кадры и сохраните их оттуда.".tr
            shareFrames()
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

// MARK: Полноэкранные кадры прогулки (или фото дома): смотреть, выгрузить видео 4K и кадры

struct PhotoTourScreen: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore
    let frames: [PhotoTourFrame]
    var map: WalkMap?
    let title: String
    /// Подпись в шапке; nil — «Кадры прогулки» для комнат и «Фото дома» для кадров без точек на плане.
    var heading: String?
    @State private var exporting: Double?
    @State private var exportTask: Task<Void, Never>?
    @State private var share: SharedFile?
    @State private var shareImages: [URL]?
    @State private var note: String?
    @State private var saved: SavedNotice?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            PhotoTourPlayer(frames: frames, map: map, paused: exporting != nil, captionLift: 170).ignoresSafeArea()
            VStack {
                HStack {
                    Label(headingText, systemImage: "sparkles").font(.headline).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 12).padding(.vertical, 8).glassSurface(in: MaketPlate())
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.headline).foregroundStyle(Theme.ink).frame(width: 44, height: 44).glassSurface(in: MaketPlate())
                    }
                    .accessibilityLabel("Закрыть")
                }
                .padding(.horizontal, 16).padding(.top, 8)
                .padding(.leading, map == nil ? 0 : 120)
                Spacer()
                if let note { Text(note.tr).font(.footnote).foregroundStyle(Theme.ink).padding(10).glassSurface(in: RoundedRectangle(cornerRadius: 12)) }
                if let saved {
                    SavedNoticeBar(notice: saved, onShare: { share = saved.files.first.map { SharedFile(url: $0) } }, onClose: { withAnimation { self.saved = nil } })
                }
                // Видео — на всю ширину; ниже две видимые кнопки для кадров: в «Фото» и отправить.
                VStack(spacing: 10) {
                    Menu {
                        Section("Бесплатно · снимает iPhone, экран не закрывайте") {
                            Button { exportTask = Task { await export(vertical: false) } } label: { Label("Видео горизонтальное, 4K — YouTube, объявление", systemImage: "4k.tv") }
                            Button { exportTask = Task { await export(vertical: true) } } label: { Label("Видео вертикальное, 4K — Reels, Stories, TikTok", systemImage: "rectangle.portrait") }
                        }
                    } label: {
                        Label("Сделать видео из кадров", systemImage: "video.fill").font(.subheadline.weight(.bold)).foregroundStyle(Theme.onAccent)
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity).padding(.vertical, 12)
                            .background(Theme.accentGradient, in: MaketPlate())
                            .contentShape(MaketPlate())
                    }
                    HStack(spacing: 10) {
                        frameAction("В «Фото»", icon: "square.and.arrow.down") { Task { await saveFrames() } }
                        frameAction("Отправить кадры", icon: "paperplane") { shareFrames() }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            if let exporting {
                VStack(spacing: 14) {
                    ProgressView(value: exporting).tint(Theme.mint).frame(width: 220)
                    Text("Снимаем видео…".tr + " \(Int(exporting * 100)) %").font(.headline).foregroundStyle(.white).monospacedDigit()
                    Text("Снимает сам iPhone — бесплатно. Не закрывайте экран.").font(.footnote).foregroundStyle(.white.opacity(0.7))
                        .multilineTextAlignment(.center).padding(.horizontal, 30)
                    Button { Haptics.tap(); exportTask?.cancel() } label: {
                        Text("Остановить").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                            .padding(.horizontal, 22).padding(.vertical, 11)
                            .background(Color.white.opacity(0.16), in: MaketPlate())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 6)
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

    /// Стеклянная кнопка с подписью для кадров (как в просмотре файла).
    private func frameAction(_ title: String, icon: String, _ run: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); run() } label: {
            Label(title.tr, systemImage: icon).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity).padding(.vertical, 12)
                .glassSurface(in: MaketPlate())
                .contentShape(MaketPlate())
        }
        .buttonStyle(PremiumPressStyle())
    }

    /// Шапка: что на экране — кадры прогулки по комнатам или фото дома.
    private var headingText: String {
        if let heading { return heading.tr }
        let placed = map != nil || frames.contains { $0.pose != nil }
        return placed ? "Кадры прогулки".tr : "Фото дома".tr
    }

    private func export(vertical: Bool) async {
        guard exporting == nil else { return }
        exporting = 0
        // Съёмка идёт минуты: погасший экран обрывает запись видео.
        UIApplication.shared.isIdleTimerDisabled = true
        defer { exporting = nil; UIApplication.shared.isIdleTimerDisabled = false }
        do {
            let url = try await PhotoTourVideo.render(frames: frames, map: map, vertical: vertical, title: title) { exporting = $0 }
            Haptics.success()
            store.registerMeaningfulAction()
            // Видео — сразу в «Фото» и в «Мои файлы» (раньше оно жило во временной папке до закрытия окна «Поделиться»).
            MyFiles.add(file: url, to: .videos, title: title)
            if await MediaSaver.save(videos: [url]) {
                withAnimation { saved = SavedNotice(text: "Видео 4K сохранено в «Фото» и в «Мои файлы».".tr, files: [url]) }
            } else {
                note = "Нет доступа к «Фото» — видео есть в «Профиль → Мои файлы», можно отправить оттуда.".tr
                share = SharedFile(url: url)
            }
        } catch {
            // «Остановить» на экране съёмки — не ошибка.
            if !(error is CancellationError) { note = error.localizedDescription }
        }
    }

    /// Все кадры прогулки (фотореализм) — в «Фото».
    private func saveFrames() async {
        if await MediaSaver.save(images: frames.map(\.image)) {
            Haptics.success()
            withAnimation { saved = SavedNotice(text: String(format: "Кадров сохранено в «Фото»: %lld.".tr, frames.count)) }
        } else {
            note = "Нет доступа к «Фото» — отправьте кадры и сохраните их оттуда.".tr
            shareFrames()
        }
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

// MARK: Видео из кадров (4K, наезд и перетекание, мини‑карта и подписи)

enum PhotoTourVideo {
    @MainActor static func render(frames: [PhotoTourFrame], map: WalkMap?, vertical: Bool, title: String,
                                  progress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        let size = vertical ? CGSize(width: 2160, height: 3840) : CGSize(width: 3840, height: 2160)
        let fps = 30, perFrame = 4.6, fade = 1.1
        let safe = title.replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe) — \("кадры 4K".tr)\(vertical ? " 9x16" : "").mp4")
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
            // «Остановить» на экране съёмки: бросаем запись и убираем недописанный файл.
            if Task.isCancelled {
                writer.cancelWriting()
                try? FileManager.default.removeItem(at: url)
                throw CancellationError()
            }
            let picture = composite(frames, p: p, size: size)
            while !input.isReadyForMoreMediaData {
                // Запись сорвалась (приложение свернули, кончилось место) — «готов» уже не станет: выходим с ошибкой.
                if writer.status != .writing { throw writer.error ?? WalkthroughVideo.Failure.writer }
                try await Task.sleep(nanoseconds: 3_000_000)
            }
            guard let pool = adaptor.pixelBufferPool else { throw writer.error ?? WalkthroughVideo.Failure.writer }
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
    /// Старые вызовы (новые кадры рисует GeometryLockedRender по рецепту сервера). Коротко и по делу: без «рекламных»
    /// слов, вида за окном и декора — они заставляли ИИ дорисовывать окна, предметы и пейзаж.
    static let interiorPrompt = "Turn this exact 3D render of a room into a photograph of the same real room. Keep the camera, perspective and framing, every wall, edge, corner, window, door and opening, and every piece of furniture exactly where and as large as they are; add, remove, move or reshape nothing; straight lines stay straight. Only make the materials, light and shadows real: wood, plaster, fabric, stone and metal with their natural texture, soft even daylight from the windows, soft contact shadows, no glare, no blown highlights, no light bursts. Windows stay clear glass from sill to top with thin frames; never cover any part of a window. No people, no text, no watermark."
    /// Промпт интерьера по типу объекта: у дома — как есть, у квартиры и помещения — вид с этажа.
    static func roomPrompt(for setting: ObjectSetting) -> String {
        guard setting.kind.inBuilding else { return interiorPrompt }
        return interiorPrompt + " Through the windows: the view from this floor described below (if the render shows it, keep it exactly). " + setting.interiorContextEnglish
    }
    static let exteriorPrompt = "Turn this exact 3D render of a house into a photograph of the same real house. Keep the camera, the house shape and proportions, the roof, windows, doors and the plot exactly as they are; add, remove or reshape nothing. Only make the materials, light and shadows real: facade and roof materials in the same colours, clear glass, the ground, plants and paths as in the render, soft late-afternoon daylight, a blue sky with light clouds, no glare, no lens flare. No people, no cars, no text, no watermark."

    private static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PhotoTours", isDirectory: true)
    }

    private static func folder(_ key: String) -> URL {
        root.appendingPathComponent(key.replacingOccurrences(of: "/", with: "-"), isDirectory: true)
    }

    private struct Meta: Codable { var room: Int?; var x: Double?; var y: Double?; var yaw: Double?; var pitch: Double? }
    /// Подпись прогулки: название, когда сделана, комнаты кадров (подписи и ссылка клиенту — без плана квартиры).
    private struct Info: Codable { var title: String; var createdAt: Date; var rooms: [String] }

    /// Сохранённая прогулка: оплачена один раз — гулять, снимать видео и отправлять клиенту бесплатно, сколько угодно,
    /// даже после смены дизайна (прежняя версия остаётся в «Мои файлы → Прогулки»).
    struct SavedWalk: Identifiable, Hashable {
        let key: String
        var title: String
        let date: Date
        let frames: Int
        let rooms: [String]
        var id: String { key }
    }

    static func saved() -> [SavedWalk] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return names.filter { !$0.hasSuffix("-partial") }.compactMap { name -> SavedWalk? in
            let dir = root.appendingPathComponent(name, isDirectory: true)
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("meta.json")),
                  let meta = try? JSONDecoder().decode([Meta].self, from: data), !meta.isEmpty else { return nil }
            let info = (try? Data(contentsOf: dir.appendingPathComponent("info.json"))).flatMap { try? JSONDecoder().decode(Info.self, from: $0) }
            let made = (try? FileManager.default.attributesOfItem(atPath: dir.path)[.creationDate]) as? Date
            return SavedWalk(key: name, title: info?.title ?? "Прогулка".tr, date: info?.createdAt ?? made ?? .distantPast, frames: meta.count, rooms: info?.rooms ?? [])
        }
        .sorted { $0.date > $1.date }
    }

    static func cover(_ walk: SavedWalk) async -> UIImage? {
        await UIImage(contentsOfFile: folder(walk.key).appendingPathComponent("0.jpg").path)?.byPreparingThumbnail(ofSize: CGSize(width: 640, height: 480))
    }

    static func rename(_ walk: SavedWalk, to title: String) {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let info = Info(title: name, createdAt: walk.date, rooms: walk.rooms)
        if let data = try? JSONEncoder().encode(info) { try? data.write(to: folder(walk.key).appendingPathComponent("info.json")) }
    }

    /// Удалить прогулку: кадры и кино‑прогулка уходят в «Оплаченные» (Профиль → История кредитов), из списков — сразу.
    static func delete(_ walk: SavedWalk) {
        DataDeletion.remove(.walk, key: walk.key, title: walk.title)
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: MyFiles.changed, object: nil)
            NotificationCenter.default.post(name: DataDeletion.changed, object: nil)
        }
    }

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

    /// Готовые кадры незаконченной прогулки (по номеру ракурса): при повторе рисуются только недостающие.
    private static func partialFolder(_ key: String) -> URL { folder(key + "-partial") }

    static func partial(_ key: String, count: Int) -> [Int: UIImage] {
        let dir = partialFolder(key)
        var result: [Int: UIImage] = [:]
        for index in 0..<count {
            if let image = UIImage(contentsOfFile: dir.appendingPathComponent("\(index).jpg").path) { result[index] = image }
        }
        return result
    }

    static func savePartial(_ image: UIImage, index: Int, key: String) {
        let dir = partialFolder(key)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? image.jpegData(compressionQuality: 0.92)?.write(to: dir.appendingPathComponent("\(index).jpg"))
    }

    static func clearPartial(_ key: String) { try? FileManager.default.removeItem(at: partialFolder(key)) }

    /// Сколько кадров уже нарисовано (без чтения картинок — для цены на кнопке).
    static func partialCount(_ key: String, count: Int) -> Int {
        let dir = partialFolder(key)
        return (0..<count).filter { FileManager.default.fileExists(atPath: dir.appendingPathComponent("\($0).jpg").path) }.count
    }

    /// Кадры уже есть (без чтения картинок — для подписи на кнопке).
    static func exists(_ key: String) -> Bool {
        FileManager.default.fileExists(atPath: folder(key).appendingPathComponent("meta.json").path)
    }

    static func save(_ frames: [PhotoTourFrame], key: String, title: String = "", rooms: [String] = []) {
        let dir = folder(key)
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (index, frame) in frames.enumerated() { try? frame.image.jpegData(compressionQuality: 0.9)?.write(to: dir.appendingPathComponent("\(index).jpg")) }
        let meta = frames.map { Meta(room: $0.room, x: $0.pose?.x, y: $0.pose?.y, yaw: $0.pose?.yaw, pitch: $0.pose?.pitch) }
        if let data = try? JSONEncoder().encode(meta) { try? data.write(to: dir.appendingPathComponent("meta.json")) }
        let info = Info(title: title.isEmpty ? "Прогулка".tr : title, createdAt: Date(), rooms: rooms)
        if let data = try? JSONEncoder().encode(info) { try? data.write(to: dir.appendingPathComponent("info.json")) }
        DataLedger.record(.walk, key: key)
        DispatchQueue.main.async { NotificationCenter.default.post(name: MyFiles.changed, object: nil) }
    }

    /// Ключ кэша: комнаты и их последние дизайны — новый дизайн, новый фото‑тур.
    /// Правка мебели или отделки той же концепции — тоже новая прогулка (иначе открывался бы ролик прежнего дизайна).
    static func key(_ map: WalkMap) -> String {
        DataDeletion.walkKey(map.rooms.map { room in
            let plan = room.plan.editedAt ?? room.plan.createdAt
            return (id: room.id, proposal: room.plan.proposals.last?.id, edited: max(plan, room.plan.proposals.last?.editedAt ?? plan))
        })
    }

    /// Прогулка, снятая до учёта правок дизайна в ключе: дизайн после съёмки не меняли — переносим под новый ключ,
    /// чтобы оплаченные кадры и ролик открывались бесплатно. Меняли — остаётся в «Моих файлах».
    static func adoptLegacy(_ map: WalkMap) {
        let fresh = key(map)
        let old = DataDeletion.walkKey(map.rooms.map { (id: $0.id, proposal: $0.plan.proposals.last?.id, edited: $0.plan.editedAt ?? $0.plan.createdAt) })
        guard fresh != old, !exists(fresh) else { return }
        let edited = map.rooms.compactMap { $0.plan.proposals.last?.editedAt }.max() ?? .distantPast
        let files = FileManager.default
        func move(_ from: URL, _ to: URL) {
            guard !files.fileExists(atPath: to.path),
                  let made = (try? files.attributesOfItem(atPath: from.path)[.creationDate]) as? Date, made >= edited else { return }
            try? files.moveItem(at: from, to: to)
        }
        move(folder(old), folder(fresh))
        move(partialFolder(old), partialFolder(fresh))
        move(CineWalkStore.folder(old), CineWalkStore.folder(fresh))
        if exists(fresh) { DataLedger.record(.walk, key: fresh, project: DataLedger.project(of: .walk, key: old)) }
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

/// Фотореалистичный пример «Дом в соснах»: кино‑прогулка по первому этажу (готовое видео, кадр k — ракурс k) с живой мини‑картой;
/// без видео — фото‑тур по 8 кадрам; без кадров — живой 3D.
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

// MARK: - «Мои файлы»: всё оплаченное и снятое — кадры, рендеры, видео, фото 4K — сохраняется само,
// даже если человек не нажал «Сохранить». Отсюда — в «Фото», отправить или удалить.

enum MyFiles {
    static let changed = Notification.Name("MyFilesChanged")

    enum Section: String, CaseIterable, Identifiable {
        case renders, walks, videos, photos
        var id: String { rawValue }
        var title: String {
            switch self {
            case .renders: return "Рендеры".tr
            case .walks: return "Кадры прогулок".tr
            case .videos: return "Видео".tr
            case .photos: return "Фото 4K".tr
            }
        }
    }

    struct Item: Identifiable, Hashable {
        let url: URL
        let section: Section
        let date: Date
        var id: URL { url }
        var isVideo: Bool { ["mp4", "mov"].contains(url.pathExtension.lowercased()) }
    }

    static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MyFiles", isDirectory: true)
    }

    static func folder(_ section: Section) -> URL {
        let url = root.appendingPathComponent(section.rawValue, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func fileName(_ title: String, ext: String) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH-mm-ss"
        let safe = String(title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-").prefix(60))
        return "\(format.string(from: Date())) \(safe) \(UUID().uuidString.prefix(4)).\(ext)"
    }

    private static func announce() {
        DispatchQueue.main.async { NotificationCenter.default.post(name: changed, object: nil) }
    }

    /// Кадр или фото — в «Мои файлы».
    @discardableResult
    static func add(_ image: UIImage, to section: Section, title: String) -> URL? {
        let url = folder(section).appendingPathComponent(fileName(title, ext: "jpg"))
        guard let data = image.jpegData(compressionQuality: 0.92), (try? data.write(to: url, options: .atomic)) != nil else { return nil }
        DataLedger.record(.myFile, key: MyFileKey.from(url))
        announce()
        return url
    }

    /// Готовый файл (видео) — копией в «Мои файлы».
    @discardableResult
    static func add(file source: URL, to section: Section, title: String) -> URL? {
        let url = folder(section).appendingPathComponent(fileName(title, ext: source.pathExtension.isEmpty ? "mp4" : source.pathExtension))
        guard (try? FileManager.default.copyItem(at: source, to: url)) != nil else { return nil }
        DataLedger.record(.myFile, key: MyFileKey.from(url))
        announce()
        return url
    }

    static func items() -> [Item] {
        Section.allCases.flatMap { section -> [Item] in
            let dir = root.appendingPathComponent(section.rawValue, isDirectory: true)
            let urls = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.creationDateKey])) ?? []
            return urls.map { url in
                let date = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .distantPast
                return Item(url: url, section: section, date: date)
            }
        }
        .sorted { $0.date > $1.date }
    }

    /// Удалить файл: оплаченный (рендер, кадр, видео прогулки) уходит в «Оплаченные», из списков — сразу.
    static func delete(_ item: Item) {
        DataDeletion.remove(.myFile, key: MyFileKey.from(item.url), title: item.section.title)
        announce()
        DispatchQueue.main.async { NotificationCenter.default.post(name: DataDeletion.changed, object: nil) }
    }

    static func thumbnail(_ item: Item) async -> UIImage? {
        if item.isVideo {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: item.url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 400, height: 400)
            guard let frame = try? await generator.image(at: .zero) else { return nil }
            return UIImage(cgImage: frame.image)
        }
        return await UIImage(contentsOfFile: item.url.path)?.byPreparingThumbnail(ofSize: CGSize(width: 320, height: 320))
    }
}

struct MyFilesView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var items: [MyFiles.Item] = []
    @State private var open: MyFiles.Item?
    @State private var walks: [PhotoTourStore.SavedWalk] = []
    @State private var openWalk: OpenWalk?
    @State private var renaming: PhotoTourStore.SavedWalk?
    @State private var newTitle = ""
    /// «Удалено · Вернуть»: файл или прогулка пропадает сразу, удаляется через 4 с (оплаченное — в «Оплаченные»).
    @StateObject private var undo = UndoDeleteQueue()
    private var visibleWalks: [PhotoTourStore.SavedWalk] { walks.filter { !undo.hidden.contains($0.key) } }

    struct OpenWalk: Identifiable {
        let id = UUID()
        let walk: PhotoTourStore.SavedWalk
        let frames: [PhotoTourFrame]
        /// Готовая кино‑прогулка этой прогулки (если её уже сняли) — открывается сразу.
        var video: URL?
        var track: CineTrack?
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Всё оплаченное и снятое — кадры, рендеры, видео и фото 4K — сохраняется здесь само, даже если вы не нажали «Сохранить». Отсюда можно сохранить в «Фото», отправить или удалить — удалённое оплаченное остаётся в «Профиль → История кредитов → Оплаченные».")
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                if !visibleWalks.isEmpty {
                    HStack(spacing: 10) {
                        GradientIconTile("figure.walk", palette: .green, size: 34)
                        Text("Прогулки".tr + " · \(visibleWalks.count)").font(.sectionTitle).tracking(-0.6).foregroundStyle(Theme.ink)
                            .contentTransition(.numericText())
                    }
                    Text("Оплачены один раз — смотреть, выгружать видео 4K и кадры можно бесплатно.")
                        .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(visibleWalks) { walk in
                                Button { openSaved(walk) } label: { SavedWalkCard(walk: walk) }
                                    .buttonStyle(PremiumCardPressStyle())
                                    // Видимое «Ещё» поверх обложки (не внутри кнопки «Смотреть»): переименовать и удалить.
                                    .overlay(alignment: .topTrailing) { walkMenu(walk) }
                                    .contextMenu {
                                        Button { newTitle = walk.title; renaming = walk } label: { Label("Переименовать", systemImage: "pencil") }
                                        Button(role: .destructive) {
                                            undo.delete(id: walk.key, title: walk.title) { PhotoTourStore.delete(walk) }
                                        } label: { Label("Удалить", systemImage: "trash") }
                                    }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .scrollClipDisabled()
                }
                if items.isEmpty && visibleWalks.isEmpty {
                    ContentUnavailableView {
                        Label("Пока пусто", systemImage: "folder")
                    } description: {
                        Text("Здесь появятся ваши рендеры, видеоролики прогулок, записи и фото 4K. Начните в «Студии»: откройте комнату и выберите дизайн — рендеры и прогулка делаются там же.")
                    } actions: {
                        Button("Открыть Студию") {
                            Haptics.tap()
                            store.tab = 2
                            dismiss()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.accent)
                        .foregroundStyle(Theme.onAccent)
                    }
                }
                ForEach(MyFiles.Section.allCases) { section in
                    let list = items.filter { $0.section == section && !undo.hidden.contains($0.url.path) }
                    if !list.isEmpty {
                        Text(section.title + " · \(list.count)").font(.sectionTitle).tracking(-0.6).foregroundStyle(Theme.ink)
                            .padding(.top, 6)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                            ForEach(list) { item in
                                Button { open = item } label: { MyFileThumb(item: item) }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        ShareLink(item: item.url) { Label("Отправить", systemImage: "square.and.arrow.up") }
                                        Button(role: .destructive) {
                                            undo.delete(id: item.url.path, title: item.section.title) { MyFiles.delete(item) }
                                        } label: { Label("Удалить", systemImage: "trash") }
                                    }
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
        .screenBackground(mesh: false)
        .navigationTitle("Мои файлы")
        .onAppear { reload() }
        .onReceive(NotificationCenter.default.publisher(for: MyFiles.changed)) { _ in reload() }
        .undoDeleteToast(undo)
        .fullScreenCover(item: $open) { item in MyFileViewer(item: item) }
        .fullScreenCover(item: $openWalk) { item in
            savedWalkScreen(item).environmentObject(store)
        }
        .alert("Название прогулки", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Название", text: $newTitle)
            Button("Сохранить") { if let walk = renaming { PhotoTourStore.rename(walk, to: newTitle) }; reload() }
            Button("Отмена", role: .cancel) {}
        }
    }

    /// Меню сохранённой прогулки: значок с подписью «Ещё» в углу обложки.
    private func walkMenu(_ walk: PhotoTourStore.SavedWalk) -> some View {
        Menu {
            Button { newTitle = walk.title; renaming = walk } label: { Label("Переименовать", systemImage: "pencil") }
            Button(role: .destructive) {
                undo.delete(id: walk.key, title: walk.title) { PhotoTourStore.delete(walk) }
            } label: { Label("Удалить", systemImage: "trash") }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "ellipsis").font(.caption.weight(.bold))
                Text("Ещё").font(.footnote.weight(.bold)).lineLimit(1)
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 10).frame(minHeight: 32)
            .glassSurface(in: MaketPlate())
            .contentShape(MaketPlate())
            .tapArea(6)
        }
        .padding(8)
        .accessibilityLabel("Переименовать или удалить прогулку")
    }

    private func reload() {
        items = MyFiles.items()
        walks = PhotoTourStore.saved()
    }

    private func openSaved(_ walk: PhotoTourStore.SavedWalk) {
        guard let frames = PhotoTourStore.load(walk.key), !frames.isEmpty else { return }
        Haptics.tap()
        var item = OpenWalk(walk: walk, frames: frames)
        if CineWalkStore.ready(walk.key), let video = CineWalkStore.video(walk.key) {
            item.video = video
            item.track = CineWalkStore.track(walk.key)
        }
        openWalk = item
    }

    /// Сохранённая прогулка: есть снятое видео — кино‑прогулка, иначе — её кадры.
    @ViewBuilder private func savedWalkScreen(_ item: OpenWalk) -> some View {
        if let video = item.video {
            CineWalkScreen(video: video, track: item.track, map: nil, frames: item.frames, title: item.walk.title, key: item.walk.key, exterior: false)
        } else {
            PhotoTourScreen(frames: item.frames, map: nil, title: item.walk.title)
        }
    }
}

struct MyFileThumb: View {
    let item: MyFiles.Item
    @State private var thumb: UIImage?

    var body: some View {
        Color.clear
            .frame(height: 104).frame(maxWidth: .infinity)
            .overlay {
                if let thumb { Image(uiImage: thumb).resizable().scaledToFill() } else { Theme.panelRaised }
            }
            .overlay {
                if item.isVideo { Image(systemName: "play.circle.fill").font(.largeTitle).foregroundStyle(.white).shadow(radius: 4) }
            }
            .overlay(alignment: .bottomLeading) {
                // Дата файла — чтобы отличать похожие миниатюры (неизвестную дату не показываем).
                if item.date != .distantPast {
                    Text(item.date.formatted(date: .abbreviated, time: .omitted))
                        .maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .padding(.horizontal, 6).padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: Theme.cardShadow, radius: 10, y: 5)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .task(id: item.url) { thumb = await MyFiles.thumbnail(item) }
            .accessibilityLabel(item.isVideo ? "Видео" : "Кадр")
    }
}

struct MyFileViewer: View {
    let item: MyFiles.Item
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var share: SharedFile?
    @State private var saved: SavedNotice?
    @State private var note: String?
    @State private var confirmDelete = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if item.isVideo {
                VideoPlayer(player: player).ignoresSafeArea()
                    .onAppear { player = AVPlayer(url: item.url); player?.play() }
                    .onDisappear { player?.pause() }
            } else if let image = UIImage(contentsOfFile: item.url.path) {
                Image(uiImage: image).resizable().scaledToFit()
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.headline).foregroundStyle(Theme.ink).frame(width: 44, height: 44).glassSurface(in: MaketPlate())
            }
            .accessibilityLabel("Закрыть").padding(16)
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 10) {
                if let saved { SavedNoticeBar(notice: saved, onClose: { withAnimation { self.saved = nil } }) }
                if let note { Text(note).font(.footnote).foregroundStyle(Theme.ink).padding(10).glassSurface(in: RoundedRectangle(cornerRadius: 12)) }
                HStack(spacing: 10) {
                    action("В «Фото»", icon: "square.and.arrow.down") { Task { await saveToPhotos() } }
                    action("Отправить", icon: "square.and.arrow.up") { share = SharedFile(url: item.url) }
                    action("Удалить", icon: "trash") { confirmDelete = true }
                }
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 20)
        }
        .sheet(item: $share) { file in ActivityShareSheet(items: [file.url]) }
        .confirmationDialog("Удалить файл из «Мои файлы»?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { MyFiles.delete(item); dismiss() }
        } message: {
            if item.section != .photos { Text("Оплаченное останется в «Профиль → История кредитов → Оплаченные».") }
        }
    }

    private func action(_ title: String, icon: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Label(title.tr, systemImage: icon).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity).padding(.vertical, 13).glassSurface(in: MaketPlate())
        }
        .buttonStyle(PremiumPressStyle())
    }

    private func saveToPhotos() async {
        let ok = item.isVideo ? await MediaSaver.save(videos: [item.url])
            : await MediaSaver.save(images: UIImage(contentsOfFile: item.url.path).map { [$0] } ?? [])
        if ok {
            Haptics.success()
            withAnimation { saved = SavedNotice(text: "Сохранено в «Фото» → «Недавние».".tr) }
        } else {
            note = "Нет доступа к «Фото» — разрешите в Настройках или отправьте файл себе.".tr
        }
    }
}

// MARK: - Ссылка для клиента: прогулка открывается в браузере без приложения (/w/<id>, 60 дней)

enum WalkShareLink {
    static func create(frames: [PhotoTourFrame], title: String, rooms: [String]) async throws -> URL {
        guard let base = AIServerConfig.baseURL else { throw ClaudeError.api("Ссылки работают через сервер приложения.") }
        var request = AIServerConfig.request(base, "v1/share/walk", method: "POST", timeout: 180)
        let items: [[String: Any]] = frames.prefix(12).enumerated().compactMap { index, frame in
            guard let data = shrink(frame.image).jpegData(compressionQuality: 0.82) else { return nil }
            return ["image": data.base64EncodedString(), "room": rooms.indices.contains(index) ? rooms[index] : ""]
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: ["title": title, "lang": AppLanguage.code, "frames": items])
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200...299).contains(status), let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let link = json["url"] as? String, let url = URL(string: link) else { throw ClaudeError.from(data, status: status) }
        return url
    }

    /// Для браузера хватает 1600 px по длинной стороне: страница грузится быстро и на мобильном интернете.
    private static func shrink(_ image: UIImage, maxSide: CGFloat = 1600) -> UIImage {
        let scale = min(1, maxSide / max(image.size.width, image.size.height))
        guard scale < 1 else { return image }
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }
}

/// Карточка сохранённой прогулки в «Мои файлы»: обложка, название, дата, «Смотреть».
struct SavedWalkCard: View {
    let walk: PhotoTourStore.SavedWalk
    @State private var cover: UIImage?

    /// Снят видеоролик — откроется он, иначе — слайд‑шоу кадров.
    private var hasVideo: Bool { CineWalkStore.ready(walk.key) }

    private var detailLine: String {
        let kind: String = hasVideo ? "Видеоролик".tr : String(format: "Кадры: %lld".tr, walk.frames)
        return kind + " · " + walk.date.formatted(date: .abbreviated, time: .omitted)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(width: 230, height: 150)
                .overlay { if let cover { Image(uiImage: cover).resizable().scaledToFill() } else { Theme.panelRaised } }
                .overlay(alignment: .bottomLeading) {
                    Label(LocalizedStringKey(hasVideo ? "Смотреть ролик" : "Смотреть кадры"), systemImage: "play.fill").font(.footnote.weight(.bold)).foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 10).padding(.vertical, 6).background(Theme.accentGradient, in: MaketPlate()).padding(10)
                }
                .clipped()
            VStack(alignment: .leading, spacing: 3) {
                Text(walk.title).font(.system(.subheadline, design: .default, weight: .bold)).foregroundStyle(Theme.ink).lineLimit(1)
                Text(detailLine)
                    .font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
            }
            .padding(12)
        }
        .frame(width: 230)
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .softCard(radius: 20)
        .task(id: walk.key) { cover = await PhotoTourStore.cover(walk) }
        .accessibilityElement(children: .combine)
    }
}
