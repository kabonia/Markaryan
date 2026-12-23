import SwiftUI
import AVFoundation
import Metal
import SceneKit

// MARK: - «Кино‑прогулка»: видео по фотореалистичным кадрам с живым движением камеры,
// мини‑карта‑синька показывает, где камера и куда смотрит (по треку камеры). Видео снимает сам iPhone.
// Новая прогулка (CineWalkPipeline): ИИ рисует опорные кадры в точных позах на пути тура строго по 3D (с проверкой
// геометрии), камера видео идёт по тому же пути, а кадры проецируются на точную 3D‑геометрию — без растяжек и разрывов.

/// Видео без звука по кругу; текущее время — для мини‑карты, подписей и полосы (всё на главном потоке).
final class CineVideoModel: ObservableObject {
    let player = AVQueuePlayer()
    @Published private(set) var time: Double = 0
    @Published private(set) var duration: Double = 0
    /// Поставил на паузу сам человек.
    @Published private(set) var held = false
    private var looper: AVPlayerLooper?
    private var observer: Any?

    init(url: URL, loop: Bool = true) {
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = true
        load(url, loop: loop)
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
            guard let self else { return }
            time = t.seconds.isFinite ? t.seconds : 0
            if let length = player.currentItem?.duration.seconds, length.isFinite, length > 0, length != duration { duration = length }
        }
    }

    /// Другое видео в том же окне (ролик пересобрали).
    func load(_ url: URL, loop: Bool = true) {
        looper?.disableLooping()
        looper = nil
        player.removeAllItems()
        let item = AVPlayerItem(url: url)
        if loop { looper = AVPlayerLooper(player: player, templateItem: item) } else { player.insert(item, after: nil) }
    }

    func play() { if !held { player.play() } }
    func pause() { player.pause() }

    /// Касание по видео: пауза и снова пуск.
    func toggle() {
        held.toggle()
        held ? player.pause() : player.play()
    }

    /// Ведут по полосе: показать этот момент.
    func seek(to seconds: Double) {
        time = max(0, min(duration, seconds))
        player.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: CMTime(value: 1, timescale: 15), toleranceAfter: CMTime(value: 1, timescale: 15))
    }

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
         paused: Bool = false, letterbox: Bool = false, video: CineVideoModel? = nil) {
        _video = StateObject(wrappedValue: video ?? CineVideoModel(url: url))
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
                Theme.scene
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
        // Свёрнутое приложение iOS ставит на паузу — после возврата ролик идёт дальше.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in if !paused { video.play() } }
        .accessibilityHidden(true)
    }

    private func minimap(_ map: WalkMap, state: (shot: Int, mix: Double, local: Double, pose: WalkPose?)) -> some View {
        let b = map.bounds
        let aspect = min(1.2, max(0.55, CGFloat(max(0.5, b.maxY - b.minY) / max(0.5, b.maxX - b.minX))))
        var room: Int? = rooms.indices.contains(state.shot) ? rooms[state.shot] : nil
        if state.mix > 0.5, rooms.indices.contains(state.shot + 1) { room = rooms[state.shot + 1] }
        return MiniMapCanvas(map: map, pose: state.pose, current: room)
            .frame(width: 104, height: 104 * aspect)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(4)
            .glassCard(radius: 16)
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
                .font(.system(.subheadline, design: .default, weight: .bold)).foregroundStyle(Theme.onScene)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Theme.darkGlass, in: MaketPlate())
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
    /// Дом снаружи или комнаты (старые вызовы; видео 4K теперь снимается по точной 3D‑сцене или по готовым кадрам).
    var exterior: Bool?
    /// Комнаты кадров, когда плана нет (ролик из «Фото и файлы»).
    var roomNames: [String] = []
    @Environment(\.openPlace) private var open
    @StateObject private var player: CineVideoModel
    @State private var linking = false
    /// Ведут пальцем по полосе; ролик шёл — после отпускания пойдёт дальше.
    @State private var scrubbing = false
    @State private var busy: String?
    @State private var share: SharedFile?
    @State private var shareImages: [URL]?
    @State private var note: String?
    /// «Видео сохранено в „Фото“» после кнопки «В „Фото“».
    @State private var saved: SavedNotice?
    /// Видео и кадры после перерисовки (nil — как пришли).
    @State private var current: Shown?
    /// Сколько опорных кадров нарисует перерисовка (0 — нечего или нет открытой прогулки этого проекта).
    @State private var redraw = 0
    @State private var redrawPrice: Int?
    /// У прогулки нет кадров, сверенных с 3D (старый фото‑тур): перерисовка снимет её заново по точной 3D‑модели.
    @State private var legacy = false
    @State private var confirmRedraw = false
    @State private var redrawTask: Task<Void, Never>?

    init(video: URL, track: CineTrack?, map: WalkMap? = nil, frames: [PhotoTourFrame], title: String, key: String? = nil,
         onNext: (() -> Void)? = nil, nextTitle: String = "Смета этого дизайна", exterior: Bool? = nil, roomNames: [String] = []) {
        self.video = video
        self.track = track
        self.map = map
        self.frames = frames
        self.title = title
        self.key = key
        self.onNext = onNext
        self.nextTitle = nextTitle
        self.exterior = exterior
        self.roomNames = roomNames
        _player = StateObject(wrappedValue: CineVideoModel(url: video))
    }

    private struct Shown {
        let video: URL
        let track: CineTrack?
        let frames: [PhotoTourFrame]
        let revision: Int
    }

    private var shownVideo: URL { current?.video ?? video }
    private var shownTrack: CineTrack? { current.map { $0.track } ?? track }
    private var shownFrames: [PhotoTourFrame] { current?.frames ?? frames }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Theme.scene.ignoresSafeArea()
                CineWalkPlayer(url: shownVideo, track: shownTrack, map: map, frames: shownFrames, captions: false, paused: busy != nil || scrubbing,
                               letterbox: geo.size.height > geo.size.width, video: player)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { if busy == nil { Haptics.tap(); player.toggle() } }
                if player.held, busy == nil {
                    Image(systemName: "play.fill").font(.system(size: 34, weight: .bold)).foregroundStyle(Theme.onScene)
                        .frame(width: 84, height: 84).background(Theme.darkGlass, in: Circle())
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                controls
                if let busy {
                    VStack(spacing: 14) {
                        ProgressView().tint(Theme.fill).controlSize(.large)
                        Text(busy).font(.headline).foregroundStyle(Theme.onScene).multilineTextAlignment(.center).monospacedDigit()
                        if let task = redrawTask {
                            Button { Haptics.tap(); task.cancel() } label: {
                                Text("Остановить").font(.subheadline.weight(.bold)).foregroundStyle(Theme.onScene)
                                    .padding(.horizontal, 22).frame(minHeight: 44)
                                    .background(Theme.onScene.opacity(0.16), in: MaketPlate())
                            }
                            .buttonStyle(.plain)
                            .padding(.top, 6)
                        }
                    }
                    .padding(.horizontal, 30)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.scene.opacity(0.8))
                }
            }
        }
        .statusBarHidden()
        .onAppear { refreshRedraw() }
        .onDisappear { redrawTask?.cancel() }
        .onChange(of: current?.revision) { _, _ in player.load(shownVideo); player.play() }
        .sheet(isPresented: $linking) {
            WalkLinkSheet(source: .frames(shownFrames, rooms: shownFrames.indices.map { roomName($0) }), title: title)
        }
        .sheet(item: $share) { file in ActivityShareSheet(items: [file.url]) }
        .sheet(isPresented: Binding(get: { shareImages != nil }, set: { if !$0 { shareImages = nil } })) {
            ActivityShareSheet(items: shareImages ?? [])
        }
        .confirmationDialog(redrawQuestion, isPresented: $confirmRedraw, titleVisibility: .visible) {
            Button(legacy ? "Переснять ролик".tr : "Дорисовать".tr) { startRedraw() }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text(legacy ? "ИИ нарисует кадры заново по вашей 3D‑модели, и ролик соберётся снова — стены встанут ровно.".tr
                 : "В этих кадрах ИИ сдвинул стены или мебель, поэтому там показана 3D‑модель. Нарисуем их заново, остальные не изменятся.".tr)
        }
    }

    // MARK: Перерисовка кадров точного 3D (и старых прогулок — по точной 3D‑модели)

    /// Открытая прогулка этого проекта (без неё перерисовать нечем).
    private var liveStage: WalkthroughStage? {
        guard let key, let live = CineWalkPipeline.liveStage, PhotoTourStore.key(live.map) == key else { return nil }
        return live
    }

    private func refreshRedraw() {
        guard let key, let live = liveStage else { redraw = 0; return }
        let keys = CineWalkPipeline.keyframes(for: live.map)
        let saved = CineWalkPipeline.savedRecords(key, keys: keys)
        redraw = CineWalkPipeline.toRender(keys, saved: saved).count
        legacy = saved.isEmpty
        redrawPrice = BillingCenter.shared.me?.enabled == true ? CineWalkPipeline.price(map: live.map) : nil
    }

    private var redrawQuestion: String {
        if let redrawPrice { return String(format: "Нарисовать %lld кадров — %lld кредитов".tr, redraw, redrawPrice) }
        return String(format: "Нарисовать %lld кадров".tr, redraw)
    }

    /// Подпись кнопки перерисовки: сколько кадров ИИ не нарисовал и цена до нажатия (без оплаты — без цены).
    private var redrawTitle: String {
        let head: String = legacy ? "Переснять ролик точнее".tr
            : String(format: "%@ ИИ не нарисовал — дорисовать".tr, WalkthroughView.framesText(redraw))
        guard let redrawPrice else { return head }
        return head + " · " + CreditsText.count(redrawPrice)
    }

    private var redrawButton: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !legacy {
                Text("В этих местах сейчас показана 3D‑модель вместо фото.").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button { Haptics.tap(); confirmRedraw = true } label: {
                Label(redrawTitle, systemImage: "wand.and.stars").font(.subheadline.weight(.bold)).foregroundStyle(Theme.sceneAccent)
                    .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Theme.darkGlass, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// Пример «Дом в соснах»: что это и как сделать свой ролик.
    private var demoBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Это пример — «Дом в соснах». Свой ролик снимается в прогулке по вашей комнате с дизайном.").font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.onScene).fixedSize(horizontal: false, vertical: true)
            Button { Haptics.tap(); dismiss(); open(.addRoom) } label: { MaketButtonFace(title: "Добавить свою комнату", icon: "plus") }
                .buttonStyle(PressScaleStyle(scale: 0.97))
        }
        .padding(14).background(Theme.darkGlass, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// 4K можно отправить, если оно уже собрано или открыта прогулка этого объекта (есть из чего собрать).
    private var can4K: Bool {
        guard let key else { return false }
        return CineWalkStore.video4K(key) != nil || liveStage != nil
    }

    /// Готовый ролик: отправить (ссылкой, видео, кадрами) и в «Фото».
    private var actionRow: some View {
        HStack(spacing: 10) {
            Menu { sendItems } label: { MaketButtonFace(title: "Отправить", icon: "square.and.arrow.up", kind: key == nil ? .second : .primary) }
            Button { Haptics.tap(); Task { await saveVideo() } } label: { MaketButtonFace(title: "В «Фото»", icon: "square.and.arrow.down", kind: .second) }
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .disabled(busy != nil)
    }

    @ViewBuilder private var sendItems: some View {
        if shownFrames.count > 1 {
            Button { linking = true } label: { Label("Ссылка клиенту — откроется в браузере, 60 дней", systemImage: "link") }
        }
        Button { share = SharedFile(url: named(shownVideo, "1080p")) } label: { Label("Обычное видео — для мессенджеров", systemImage: "paperplane") }
        if !shownFrames.isEmpty {
            Button { redrawTask = Task { await makeVertical(); redrawTask = nil } } label: { Label("Вертикальное видео — для телефона", systemImage: "rectangle.portrait") }
        }
        if can4K {
            Button { if redrawTask == nil { redrawTask = Task { await share4K(); redrawTask = nil } } } label: {
                Label("Лучшее качество, 4K — ТВ, объявление", systemImage: "4k.tv")
            }
        }
        Button { shareFrames() } label: { Label("Кадры — картинками", systemImage: "photo.on.rectangle") }
    }

    /// Вертикальное видео — из тех же кадров, бесплатно: горизонтальный ролик на телефоне остаётся узкой полоской.
    private func makeVertical() async {
        guard busy == nil else { return }
        note = nil
        busy = "Собираем вертикальное видео…".tr
        UIApplication.shared.isIdleTimerDisabled = true
        defer { busy = nil; UIApplication.shared.isIdleTimerDisabled = false }
        do {
            let url = try await PhotoTourVideo.render(frames: shownFrames, map: map, vertical: true, title: title) { value in
                busy = "Собираем вертикальное видео…".tr + " \(Int(value * 100)) %"
            }
            MyFiles.add(file: url, to: .videos, title: title)
            store.registerMeaningfulAction()
            Haptics.success()
            share = SharedFile(url: url)
        } catch {
            if !(error is CancellationError) { note = error.localizedDescription }
        }
    }

    // MARK: Полоса ролика

    private func roomName(_ frame: Int) -> String {
        if let map, shownFrames.indices.contains(frame), let r = shownFrames[frame].room, map.rooms.indices.contains(r) { return map.rooms[r].name }
        return roomNames.indices.contains(frame) ? roomNames[frame] : ""
    }

    /// Комната этого момента.
    private var roomNow: String {
        guard let track = shownTrack else { return "" }
        let state = track.state(at: player.time, poses: shownFrames.map(\.pose))
        return roomName(state.mix > 0.5 ? min(state.shot + 1, shownFrames.count - 1) : state.shot)
    }

    /// Тонкая полоса: ведите пальцем — ролик на этом месте; под ней — комната и время, засечки — где начинается следующая.
    private var scrubber: some View {
        VStack(spacing: 2) {
            GeometryReader { geo in
                let width: CGFloat = geo.size.width
                let share: CGFloat = player.duration > 0 ? CGFloat(min(1, player.time / player.duration)) : 0
                let knob: CGFloat = scrubbing ? 24 : 16
                let filled: CGFloat = width * share
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.onScene.opacity(0.35)).frame(height: 5)
                    Capsule().fill(Theme.fill).frame(width: max(5, filled), height: 5)
                    ForEach(ticks, id: \.self) { at in Rectangle().fill(Theme.scene).frame(width: 2, height: 5).offset(x: width * at - 1) }
                    Circle().fill(Theme.fill).frame(width: knob, height: knob).offset(x: filled - knob / 2)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        scrubbing = true
                        let at = Double(max(0, min(1, value.location.x / max(1, width))))
                        player.seek(to: player.duration * at)
                    }
                    .onEnded { _ in scrubbing = false })
            }
            .frame(height: 44)
            HStack {
                Text(verbatim: roomNow).lineLimit(1)
                Spacer(minLength: 8)
                Text(verbatim: DrawingCard.clock(player.time) + " / " + DrawingCard.clock(player.duration)).monospacedDigit()
            }
            .font(.subheadline.weight(.bold)).foregroundStyle(Theme.onScene)
        }
        .padding(.horizontal, 14).padding(.bottom, 10)
        .background(Theme.darkGlass, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Перемотка")
        .accessibilityValue(Text(verbatim: roomNow + ", " + DrawingCard.clock(player.time)))
        .accessibilityAdjustableAction { direction in player.seek(to: player.time + (direction == .increment ? 5 : -5)) }
    }

    private var ticks: [CGFloat] {
        guard let track = shownTrack, player.duration > 0 else { return [] }
        let length = player.duration
        return track.shotStarts.dropFirst().filter { $0 > 0 && $0 < length }.map { CGFloat($0 / length) }
    }

    /// Видео — в «Фото»: 4K, если оно уже собрано, иначе снятое.
    private func saveVideo() async {
        let file: URL = key.flatMap { CineWalkStore.video4K($0) } ?? shownVideo
        if await MediaSaver.save(videos: [file]) {
            Haptics.success()
            note = nil
            withAnimation { saved = SavedNotice(text: "Сохранено в «Фото».".tr) }
        } else {
            Haptics.warning()
            note = "Нет доступа к «Фото». Разрешите в Настройках iPhone или отправьте видео себе.".tr
        }
    }

    /// Кадры дорисовывает тот же конвейер, что снимал прогулку (свежий ключ запуска — сервер не вернёт прежнюю попытку),
    /// затем iPhone снимает видео заново.
    private func startRedraw() {
        guard let key, let live = liveStage, busy == nil, redrawTask == nil else { return }
        let map = live.map
        let lookKey = Live360Store.key(rooms: map.rooms.map(\.plan))
        busy = "Рисуем кадры видеоролика…".tr
        note = nil
        UIApplication.shared.isIdleTimerDisabled = true
        // Та же задача, что у первой съёмки (ключ «walk-…»): ход кадров — на плашке задач, в Dynamic Island и Live Activity.
        let liveID = "walk-\(key)"
        let total = max(1, CineWalkPipeline.keyframes(for: map).count)
        let todo = max(1, redraw)
        LiveProgress.shared.start(liveID, kind: "walk", title: "Видеоролик прогулки".tr, symbol: "sparkles",
                                  stage: String(format: "Готово кадров: %lld из %lld".tr, total - todo, total), steps: [], place: title,
                                  expected: RenderSpeed.walkSeconds(frames: todo, fast: store.renderFast, lanes: CineWalkPipeline.inFlight,
                                                                    pace: store.renderPace), stop: { redrawTask?.cancel() })
        redrawTask = Task {
            defer {
                busy = nil
                redrawTask = nil
                UIApplication.shared.isIdleTimerDisabled = false
                refreshRedraw()
            }
            let started = Date()
            var lastUpdate = Date.distantPast
            // Съёмка видео — своя часть задачи: «осталось» на ней считается по её ходу.
            var filmStarted: Date?
            do {
                let output = try await CineWalkPipeline.run(stage: live, map: map, lookKey: lookKey, key: key, title: title, store: store) { status in
                    let filming = status.filming
                    if busy != nil {
                        busy = filming ? status.title + " · \(status.done) %"
                            : String(format: "Готово кадров: %lld из %lld".tr, status.done, status.total)
                    }
                    guard Date().timeIntervalSince(lastUpdate) > 1 || status.done == status.total else { return }
                    lastUpdate = Date()
                    let progress = Double(status.done) / Double(max(1, status.total))
                    let text = filming ? status.title + " · \(Int(progress * 100)) %"
                        : String(format: "Готово кадров: %lld из %lld".tr, status.done, status.total) + (status.title.isEmpty ? "" : " · " + status.title)
                    let remaining: Double
                    if filming {
                        let since = filmStarted ?? Date()
                        filmStarted = since
                        remaining = LiveProgress.remaining(startedAt: since, progress: progress, fallback: 60)
                    } else {
                        remaining = LiveProgress.remaining(startedAt: started, progress: progress * 0.9, fallback: 120)
                    }
                    LiveProgress.shared.update(liveID, stage: text, progress: filming ? 0.9 + progress * 0.1 : progress * 0.9,
                                               step: filming ? nil : status.done, remaining: remaining)
                }
                store.registerMeaningfulAction()
                if let video = output.video {
                    current = Shown(video: video, track: output.track, frames: output.frames, revision: (current?.revision ?? 0) + 1)
                    Haptics.success()
                    LiveProgress.shared.finish(liveID, stage: "Видеоролик прогулки готов".tr, action: "Смотреть".tr)
                    // Ошибка запроса (связь, кредиты) важнее: кадры тогда не перерисовывались, а не «снова не удержали геометрию».
                    if let failure = output.failure {
                        note = failure
                    } else if output.exact > 0 {
                        note = String(format: "В %lld кадрах ИИ снова сдвинул стены — там показана 3D‑модель. Можно нарисовать ещё раз.".tr, output.exact)
                    }
                } else {
                    LiveProgress.shared.finish(liveID, stage: "Кадры готовы — видео снимем в следующий раз".tr, action: "Открыть".tr)
                    note = "Кадры нарисованы, а видео собрать не получилось. Закройте и откройте видеоролик прогулки — iPhone соберёт его бесплатно.".tr
                }
            } catch is CancellationError {
                LiveProgress.shared.finish(liveID, stage: "Съёмка остановлена".tr, failed: true)
                note = "Перерисовка остановлена. Готовые кадры сохранены — при повторе дорисуем только недостающие.".tr
            } catch {
                LiveProgress.shared.finish(liveID, stage: error.localizedDescription, failed: true, action: "Открыть".tr)
                note = error.localizedDescription
            }
        }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Text((key == nil ? "Пример ролика" : "Видеоролик прогулки").tr).font(.headline).foregroundStyle(Theme.onScene).lineLimit(2)
                    .padding(.horizontal, 14).frame(minHeight: 44).background(Theme.darkGlass, in: MaketPlate())
                Spacer(minLength: 0)
                CircleGlassButton("xmark", label: "Закрыть", size: 44, tone: .photo) { dismiss() }
            }
            .padding(.top, 8)
            .padding(.leading, map == nil ? 0 : 120)
            Spacer()
            if let saved {
                SavedNoticeBar(notice: saved, onClose: { withAnimation { self.saved = nil } }).padding(.horizontal, -16)
            }
            if let note {
                HStack(alignment: .top, spacing: 8) {
                    Text(note.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button { withAnimation { self.note = nil } } label: { Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(Theme.onScene).tapArea(14) }
                        .buttonStyle(.plain).accessibilityLabel("Закрыть")
                }
                .padding(14).background(Theme.darkGlass, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            if redraw > 0, busy == nil, liveStage != nil { redrawButton }
            scrubber
            if key == nil { demoBlock }
            actionRow
            if let onNext { nextButton(onNext) }
        }
        .padding(.horizontal, 16).padding(.bottom, 14)
    }

    /// Что дальше: одна понятная кнопка под «Отправить» и «В «Фото»».
    private func nextButton(_ action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
            dismiss()
        } label: {
            HStack(spacing: 6) {
                Text(nextTitle.tr)
                Image(systemName: "chevron.right")
            }
            .font(.headline).foregroundStyle(Theme.onScene)
            .padding(.horizontal, 16).frame(minHeight: 44).background(Theme.darkGlass, in: MaketPlate())
        }
        .buttonStyle(.plain)
    }

    /// Копия с понятным именем для «Отправить».
    private func named(_ url: URL, _ suffix: String) -> URL {
        let safe = title.replacingOccurrences(of: "/", with: "-")
        let target = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe) — \("видеоролик прогулки".tr) \(suffix).mp4")
        try? FileManager.default.removeItem(at: target)
        return (try? FileManager.default.copyItem(at: url, to: target)).map { target } ?? url
    }

    /// Видео 4K с мини‑картой и подписями — снимает iPhone (1–2 минуты) по точной 3D‑сцене проекта, дальше берётся готовое.
    /// Сцена есть, только пока открыта прогулка этого проекта; иначе отправляем снятое видео 1080p.
    private func share4K() async {
        guard let key, busy == nil else { return }
        // Перерисовка удаляет прежнее 4K до съёмки нового видео, так что готовое 4K всегда по текущим кадрам.
        if let ready = CineWalkStore.video4K(key) { share = SharedFile(url: named(ready, "4K")); return }
        guard let live = CineWalkPipeline.liveStage, PhotoTourStore.key(live.map) == key else {
            note = "Отправляем обычное видео: 4K собирается из открытой прогулки этого объекта.".tr
            share = SharedFile(url: named(shownVideo, "1080p"))
            return
        }
        // 4K снимается только проекцией кадров, сверенных с 3D; старые кадры на геометрию не ложатся.
        guard CineWalkPipeline.canProject(key: key, map: live.map) else {
            note = "У этой прогулки старые кадры — 4K из них не собрать. Отправляем обычное видео.".tr
            share = SharedFile(url: named(shownVideo, "1080p"))
            return
        }
        busy = "Снимаем видео 4K…".tr
        UIApplication.shared.isIdleTimerDisabled = true
        defer { busy = nil; UIApplication.shared.isIdleTimerDisabled = false }
        let target = CineWalkStore.folder(key).appendingPathComponent("walk-4k.mp4")
        do {
            _ = try await CineWalkPipeline.film(stage: live, key: key, frames: shownFrames, title: title, size: CGSize(width: 3840, height: 2160),
                                                overlays: true, to: target) { value in
                busy = "Снимаем видео 4K…".tr + " \(Int(value * 100)) %"
            }
            share = SharedFile(url: named(target, "4K"))
            store.registerMeaningfulAction()
        } catch {
            try? FileManager.default.removeItem(at: target)
            if error is CancellationError { return }
            note = error.localizedDescription
            share = SharedFile(url: named(shownVideo, "1080p"))
        }
    }

    private func shareFrames() {
        let safe = title.replacingOccurrences(of: "/", with: "-")
        shareImages = shownFrames.enumerated().compactMap { index, frame -> URL? in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe) — \(index + 1).jpg")
            guard let data = frame.image.jpegData(compressionQuality: 0.92), (try? data.write(to: url)) != nil else { return nil }
            return url
        }
    }
}

// MARK: - Снять кино‑прогулку из готовых кадров (старые прогулки и повторная съёмка видео)
// Открыта прогулка этого проекта и все опорные кадры сверены с 3D — камера идёт по пути тура, кадры ложатся на точную
// 3D‑геометрию (CineProjector); иначе — плавный наезд и перетекание кадров (без «объёма» из одной картинки и без
// проекции несверенных кадров: они рвались, тянулись и «плыли» по стенам).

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

    /// key — ключ кадров этого проекта: видео и трек хранятся рядом с кадрами. `exterior` оставлен для старых вызовов.
    func make(key: String, frames: [PhotoTourFrame], map: WalkMap?, title: String, exterior: Bool = false) async throws -> Output {
        guard !frames.isEmpty else { throw CineParallax.Failure.frames }
        guard !running else { throw CancellationError() }
        running = true
        cancelled = false
        progress = 0
        UIApplication.shared.isIdleTimerDisabled = true
        defer { progress = nil; running = false; UIApplication.shared.isIdleTimerDisabled = false }
        let folder = CineWalkStore.folder(key)
        let video = folder.appendingPathComponent("walk.mp4")
        let trackFile = folder.appendingPathComponent("track.json")
        // Трек пишется последним: пока его нет, видео считается недоснятым и не открывается как готовое.
        try? FileManager.default.removeItem(at: trackFile)
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("walk-4k.mp4"))
        var track: CineTrack?
        // Проекция на точную 3D‑геометрию — только по опорным кадрам, сверенным с 3D (CineWalkPipeline.canProject).
        // Кадры старых фото‑туров не проецируются (они не совмещены с геометрией и «плыли» бы): для них — наезд и перетекание.
        if let live = CineWalkPipeline.liveStage, PhotoTourStore.key(live.map) == key, CineWalkPipeline.canProject(key: key, map: live.map) {
            stage = "Сверяем кадры с 3D‑моделью".tr
            do {
                track = try await CineWalkPipeline.film(stage: live, key: key, frames: frames, title: title, size: CineWalkPipeline.videoSize,
                                                        overlays: false, to: video) { [weak self] value in
                    self?.report(0.99 * value)
                }
            } catch {
                try? FileManager.default.removeItem(at: video)
                if cancelled || Task.isCancelled { throw CancellationError() }
            }
        }
        if track == nil {
            stage = "Камера проходит по комнатам".tr
            do {
                track = try await CineParallax.render(frames: frames, map: map, title: title, size: CineWalkPipeline.videoSize,
                                                      overlays: false, to: video) { [weak self] value in
                    self?.report(0.99 * value)
                }
            } catch {
                try? FileManager.default.removeItem(at: video)
                if cancelled || Task.isCancelled { throw CancellationError() }
                throw error
            }
        }
        if let track, let data = try? JSONEncoder().encode(track) { try? data.write(to: trackFile, options: .atomic) }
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
            Image(systemName: "film.stack").font(.system(size: 34, weight: .semibold)).foregroundStyle(Theme.sceneAccent)
            ProgressView(value: progress).environment(\.colorScheme, .dark).frame(width: 230)
            Text("Собираем видеоролик прогулки".tr + " · \(Int(progress * 100)) %").font(.headline).foregroundStyle(Theme.onScene).monospacedDigit()
            Text(stage).font(.subheadline).foregroundStyle(Theme.onScene)
            Text("Около минуты, бесплатно. Собирает сам iPhone — не сворачивайте приложение.").font(.subheadline).foregroundStyle(Theme.onScene)
                .multilineTextAlignment(.center).padding(.horizontal, 34)
            if let onCancel {
                Button { Haptics.tap(); onCancel() } label: {
                    Text("Отмена").font(.subheadline.weight(.bold)).foregroundStyle(Theme.onScene)
                        .padding(.horizontal, 22).frame(minHeight: 44)
                        .background(Theme.onScene.opacity(0.16), in: MaketPlate())
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.scene.opacity(0.88))
    }
}

// MARK: - Кино‑прогулка по опорным кадрам: точные позы на пути тура → ИИ строго по 3D → видео проекцией на 3D

@MainActor enum CineWalkPipeline {
    struct Status {
        var done: Int
        var total: Int
        var title: String
        /// Виды всех кадров сняты: приложение можно свернуть, кадры дорисуются без него (Core/FrameCourier.swift).
        var prepared = false
        /// Камера уже идёт по комнатам: iPhone собирает ролик.
        var filming = false
    }

    /// Итог съёмки: фото‑тур, видео (nil — не вышло, кадры сохранены), трек камеры; сколько кадров осталось точным 3D
    /// (ИИ исказил геометрию — их можно перерисовать) и ошибка отдельных кадров, если была.
    struct Output {
        let frames: [PhotoTourFrame]
        let video: URL?
        let track: CineTrack?
        let exact: Int
        let failure: String?
    }

    /// Сцена открытой прогулки (ставит экран прогулки, nil — закрыта): 4K и пересъёмка видео — по точной геометрии.
    static weak var liveStage: WalkthroughStage?

    enum Failure: LocalizedError {
        case noScene
        case partial(done: Int, total: Int, reason: String?)
        var errorDescription: String? {
            switch self {
            case .noScene: return "Прогулка ещё строится — попробуйте через секунду.".tr
            case let .partial(done, total, reason):
                let text = String(format: "Готово %lld из %lld кадров видеоролика. Запустите ещё раз — дорисуем только недостающие.".tr, done, total)
                return reason.map { text + " " + $0 } ?? text
            }
        }
    }

    /// Опорный кадр: 2K, 16:9 (как кадр видео, 90° по горизонтали).
    static let keySize = CGSize(width: 2048, height: 1152)
    static let videoSize = CGSize(width: 1920, height: 1080)
    /// Сколько кадров ИИ рисуется одновременно: 4 (`RenderSpeed.walkInFlight`).
    static var inFlight: Int { RenderSpeed.walkInFlight(availableMemory: Live360V2.availableMemory()) }
    /// Срок одного опорного кадра со всеми попытками. Без него кадр мог ждать до 3 попыток × 10 минут, и 24 кадра
    /// по 4 одновременно шли часами; теперь кадр, не успевший за срок, — «не готов», остальные сохраняются,
    /// а повторный запуск дорисует только недостающие (оплаченный ответ сервер отдаст из кэша по ключу запуска).
    static let frameBudget: TimeInterval = 180
    static func pendingID(_ key: String, _ index: Int) -> String { "walk:\(key):k\(index)" }

    static func keyframes(for map: WalkMap) -> [CineKeyframe] { CinePath.keyframes(shots: map.tour()) }

    /// Цена следующего запуска — наибольшая, какую он может списать (кадры и запас на перерисовки): недостающие кадры
    /// и кадры, где остался запасной точный 3D. Уже нарисованные ИИ оплачены и не рисуются заново. nil — без оплаты.
    static func price(map: WalkMap) -> Int? {
        let count = redrawCount(map: map)
        guard let full = GeometryLockedRender.credits(frames: max(1, count)) else { return nil }
        return count == 0 ? 0 : full
    }

    /// Ожидаемая цена недостающих кадров (по точной цене кадра) — для «≈ N · не больше M».
    static func approx(map: WalkMap) -> Int? {
        let count = redrawCount(map: map)
        return count == 0 ? nil : GeometryLockedRender.approxCredits(frames: count)
    }

    /// Сколько опорных кадров нарисует следующий запуск: которых нет и где остался запасной точный 3D‑кадр.
    static func redrawCount(map: WalkMap) -> Int {
        let keys = keyframes(for: map), key = PhotoTourStore.key(map)
        return toRender(keys, saved: savedRecords(key, keys: keys)).filter { !paid($0.index, key: key) }.count
    }

    /// Кадр дорисовался, пока приложение было закрыто: он уже оплачен и ждёт на диске.
    static func paid(_ index: Int, key: String) -> Bool { FrameCourier.shared.isAnswered(prefix: "walk:\(key):k\(index)-") }

    /// Какие опорные кадры рисовать: которых нет, и те, где в прошлый раз остался запасной точный 3D‑кадр (ИИ исказил
    /// геометрию). Проверенные и мягко принятые кадры не перерисовываются.
    static func toRender(_ keys: [CineKeyframe], saved: [Int: KeyRecord]) -> [CineKeyframe] {
        keys.filter { saved[$0.index].map { $0.fallback } ?? true }
    }

    /// Видео можно снять проекцией на точную 3D‑геометрию: все опорные кадры этого тура нарисованы и сверены с 3D.
    /// Кадры старых фото‑туров (без проверки и совмещения с эскизом) на геометрию не проецируются — они «плыли» бы
    /// по стенам и полу; для них видео — плавный наезд и перетекание (CineParallax.render).
    static func canProject(key: String, map: WalkMap) -> Bool {
        let keys = keyframes(for: map)
        return !keys.isEmpty && savedRecords(key, keys: keys).count == keys.count
    }

    // MARK: Готовые опорные кадры на iPhone: CineWalks/<ключ>/keys/k<номер>.jpg и keys.json

    struct KeyRecord: Codable {
        struct Pose: Codable {
            var x: Double
            var y: Double
            var yaw: Double
            var pitch: Double
        }
        var index: Int
        var shot: Int
        var room: Int
        var pose: Pose
        var verified: Bool
        var fallback: Bool
        var score: RenderScore?
        var engine: String?
        /// Экспозиция эскиза кадра (EV); nil — старый кадр с автоэкспозицией своего эскиза.
        var exposure: Float? = nil
    }

    private struct KeyFile: Codable {
        var v: Int
        var engine: String?
        var keys: [KeyRecord]
    }

    static func keysFolder(_ key: String) -> URL { CineWalkStore.folder(key).appendingPathComponent("keys", isDirectory: true) }
    static func imageURL(_ key: String, index: Int) -> URL { keysFolder(key).appendingPathComponent("k\(index).jpg") }

    private static func loadFile(_ key: String) -> KeyFile? {
        (try? Data(contentsOf: keysFolder(key).appendingPathComponent("keys.json"))).flatMap { try? JSONDecoder().decode(KeyFile.self, from: $0) }
    }

    private static func writeFile(_ file: KeyFile, key: String) {
        try? FileManager.default.createDirectory(at: keysFolder(key), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(file) { try? data.write(to: keysFolder(key).appendingPathComponent("keys.json"), options: .atomic) }
    }

    /// Сохранённые кадры, которые подходят к этим опорным кадрам (та же поза, та же комната, картинка на месте).
    static func savedRecords(_ key: String, keys: [CineKeyframe]) -> [Int: KeyRecord] {
        guard let file = loadFile(key) else { return [:] }
        var out: [Int: KeyRecord] = [:]
        for record in file.keys where keys.indices.contains(record.index) {
            let k = keys[record.index]
            guard k.index == record.index, k.room == record.room, abs(k.x - record.pose.x) < 1e-3, abs(k.y - record.pose.y) < 1e-3,
                  abs(remainder(k.yaw - record.pose.yaw, 2 * .pi)) < 1e-3, abs(k.pitch - record.pose.pitch) < 1e-3,
                  FileManager.default.fileExists(atPath: imageURL(key, index: record.index).path) else { continue }
            out[record.index] = record
        }
        return out
    }

    private static func view(of k: CineKeyframe, map: WalkMap) -> RenderView {
        map.room(at: k.pose.point) == nil ? .exterior : .interior
    }

    /// Одна экспозиция на кадр тура — средняя автоэкспозиция по позам его опорных кадров: кадры одного прохода камеры
    /// одной яркости, видео не «дышит» и не даёт ступенек там, где пиксель берёт цвет то из A, то из B. Если в кадре тура
    /// уже есть нарисованные кадры со своей экспозицией — берётся она, чтобы перерисованные совпали с ними.
    /// Пробные кадры — как сами опорные кадры: изнутри без стёкол, снаружи (кадр тура на улице) со стеклом фасада.
    /// Та же функция даёт экспозиции проверке CI (frames:cine2).
    static func shotExposures(stage: WalkthroughStage, rig: SketchRig, keys: [CineKeyframe], shots: [WalkShot],
                              wanted: Set<Int>, saved: [Int: KeyRecord] = [:]) -> [Int: Float] {
        var out: [Int: Float] = [:]
        for s in wanted.sorted() where shots.indices.contains(s) {
            let own = keys.filter { $0.shot == s }
            if let kept = own.compactMap({ saved[$0.index]?.exposure }).first {
                out[s] = kept
                continue
            }
            guard let first = own.first else { continue }
            let eye = SIMD3<Float>(Float(first.x), Float(WalkMap.eye), Float(first.y))
            let interior = stage.map.room(at: first.pose.point) != nil
            out[s] = stage.withCaptureState(room: shots[s].room, eye: eye) { () -> Float in
                let probes = own.map { k -> SCNNode in
                    let node = SCNNode()
                    let lens = RenderSketch.sketchCamera(from: stage.camera.camera, fov: CinePath.keyFOV)
                    lens.categoryBitMask = -1
                    node.camera = lens
                    stage.scene.rootNode.addChildNode(node)
                    stage.place(k.pose, node: node)
                    return node
                }
                defer { probes.forEach { $0.removeFromParentNode() } }
                return rig.autoExposure(pointsOfView: probes, size: CGSize(width: 320, height: 180), interior: interior)
            }
        }
        return out
    }

    /// Опорный кадр для проектора видео: сохранённая картинка и точная глубина её позы. Эскиз снимается, только когда
    /// кадр нужен видео (не все сразу: память и главный поток), с той же экспозицией, что у кадра.
    private static func source(stage: WalkthroughStage, rig: SketchRig, key: String, keys: [CineKeyframe],
                               records: [Int: KeyRecord]) -> @MainActor (Int) async -> CineProjector.Source? {
        // Глубина во весь кадр: силуэты полок, книг и косяков в видео без «ступенек» половинной глубины.
        rig.keepsFullDepth = true
        return { index in
            guard keys.indices.contains(index), let record = records[index],
                  let image = UIImage(contentsOfFile: Self.imageURL(key, index: index).path) else { return nil }
            let k = keys[index]
            // Снимки SceneKit — на главном потоке, разбор пикселей 2K — вне его (видео не подвисает на каждом кадре).
            guard let passes = await stage.sketchAsync(k.pose, room: k.room, fov: CinePath.keyFOV, size: Self.keySize, rig: rig,
                                                       exposure: record.exposure),
                  let depth = passes.fullDepth ?? passes.depth else { return nil }
            return CineProjector.Source(id: index, image: image, depth: depth, pose: k.pose, fov: passes.fov,
                                        exposure: record.exposure ?? passes.exposure,
                                        sketchWidth: Int((passes.beauty.size.width * passes.beauty.scale).rounded()),
                                        interior: stage.map.room(at: k.pose.point) != nil)
        }
    }

    /// Сохранённый движок, если сервер его ещё предлагает. Список движков ещё не пришёл — движок остаётся (проверить нечем).
    private static func usableEngine(_ saved: String?, store: AppStore) -> String? {
        guard let saved, !saved.isEmpty else { return nil }
        let offered = store.aiCapabilities.imageEngines
        guard !offered.isEmpty else { return saved }
        return offered.contains { $0.id == saved } ? saved : nil
    }

    /// Кадр на диск вне главного потока (JPEG 2K).
    private static func write(_ image: UIImage, to url: URL) async -> Bool {
        await Task.detached(priority: .utility) { () -> Bool in
            guard let data = image.jpegData(compressionQuality: 0.92) else { return false }
            return (try? data.write(to: url, options: .atomic)) != nil
        }.value
    }

    // MARK: Съёмка

    private struct Outcome: Sendable {
        let index: Int
        let image: UIImage?
        let exposure: Float?
        let verified: Bool
        let fallback: Bool
        let score: RenderScore?
        let engine: String?
        let error: String?
    }

    /// Опорные кадры (ИИ — только недостающие, по 4 одновременно, каждый готовый сразу сохраняется), фото‑тур из лучших
    /// кадров комнат и видео 1080p проекцией на точную 3D‑геометрию. Видео не вышло — кадры всё равно возвращаются.
    static func run(model: WalkthroughModel, key: String, title: String, store: AppStore,
                    progress: @escaping @MainActor (Status) -> Void) async throws -> (frames: [PhotoTourFrame], video: URL?, track: CineTrack?) {
        guard let stage = model.stage else { throw Failure.noScene }
        let output = try await run(stage: stage, map: model.map, lookKey: model.lookKey, key: key, title: title, store: store, progress: progress)
        return (output.frames, output.video, output.track)
    }

    /// То же по сцене открытой прогулки (перерисовка кадров с экрана кино‑прогулки).
    static func run(stage: WalkthroughStage, map: WalkMap, lookKey: String, key: String, title: String, store: AppStore,
                    progress: @escaping @MainActor (Status) -> Void) async throws -> Output {
        guard let device = MTLCreateSystemDefaultDevice() else { throw CineParallax.Failure.gpu }
        let shots = map.tour()
        let keys = CinePath.keyframes(shots: shots)
        guard !keys.isEmpty else { throw CineParallax.Failure.frames }
        try? FileManager.default.createDirectory(at: keysFolder(key), withIntermediateDirectories: true)
        var records = savedRecords(key, keys: keys)
        // Движок дома — только закреплённый строгой проверкой (не движок первого мягко принятого кадра) и только тот,
        // что сервер ещё предлагает: иначе каждый запуск после перезапуска снова отправлял бы кадры в отключённый движок.
        var engine = usableEngine(loadFile(key)?.engine, store: store)
        let roomName = { (room: Int) -> String in map.rooms.indices.contains(room) ? map.rooms[room].name : "" }

        // Один движок и один «образец» дома на все кадры (тот же, что у «Живого рендера 360°» этого этажа).
        let job = RenderJobState.shared(lookKey)
        if !records.isEmpty {
            var anchors: [RenderView: UIImage] = [:]
            for k in keys {
                guard let record = records[k.index], record.verified, !record.fallback, anchors[view(of: k, map: map)] == nil,
                      let image = UIImage(contentsOfFile: imageURL(key, index: k.index).path) else { continue }
                anchors[view(of: k, map: map)] = image
            }
            job.restore(engine: engine, anchors: anchors)
        }
        let missing = toRender(keys, saved: records)
        // Свой запуск: перерисовки этих кадров — из запаса, посчитанного в цене кино‑прогулки, даже если «Живой рендер 360°»
        // того же дома тем временем начнёт свой.
        let run = job.begin(frames: missing.count)
        // Готовые кадры (проверенные или мягко принятые) — уже «сделаны»; перерисовка запасных идёт поверх них.
        var finished = keys.count - missing.count
        // Свой ключ запуска у каждого кадра: сервер 3 часа отдаёт готовый ответ по тому же ключу, и перерисовка запасного
        // кадра без него вернула бы ту же отвергнутую попытку. Внутри запуска ключ один — потерянный ответ не оплачивается дважды.
        let nonce = String(UUID().uuidString.prefix(6))

        let rig = stage.sketchRig(device: device)
        progress(Status(done: finished, total: keys.count, title: "Сверяем кадры с 3D‑моделью".tr))
        let exposures = shotExposures(stage: stage, rig: rig, keys: keys, shots: shots, wanted: Set(missing.map(\.shot)), saved: records)

        let analysis = SketchGate()
        // Кредиты кончились — новые кадры не начинаем (каждый получил бы тот же отказ).
        let credits = CreditsFlag()
        // Запрос кадра по его эскизу — один и тот же сейчас и для «свернули приложение».
        let makeRequest: @MainActor (CineKeyframe, SketchPasses) -> LockedRenderRequest = { k, passes in
            var recipe = RenderRecipe(feature: .walk, view: Self.view(of: k, map: map), fov: CinePath.keyFOV, aspect: "16:9", resolution: "2K")
            recipe.light = .day
            recipe.outside = .sketch
            let plan: FloorPlan? = map.rooms.indices.contains(k.room) ? map.rooms[k.room].plan : nil
            var facts = plan.map { Room3DBuilder.facts(plan: $0, proposal: $0.proposals.last) } ?? ""
            let context = stage.promptContext
            if !context.isEmpty { facts += (facts.isEmpty ? "" : " ") + context }
            var request = LockedRenderRequest(sketch: passes, recipe: recipe, facts: facts)
            request.products = FurniturePhotos.references(for: plan?.proposals.last?.furniture ?? [])
            // Кадр, оборванный на полпути (срок, сбой связи, «Стоп»), дорисовывается с прежней меткой: ответ, который сервер
            // успел нарисовать и списать, придёт из его кэша, а не будет оплачен второй раз. Метка снимается, когда кадр сохранён.
            let launch = Live360Pending.nonce(Self.pendingID(key, k.index), fresh: nonce)
            request.requestKey = "walk:\(key):k\(k.index)-\(launch)"
            request.run = run
            request.library = nil
            request.composeOutside = stage.outsideReady
            request.timeBudget = Self.frameBudget
            return request
        }
        let render: @MainActor (CineKeyframe) async -> Outcome = { k in
            // Разбор эскиза 2K — вне главного потока и по одному (четыре кадра в полёте не держат вчетверо больше буферов).
            let passes = await analysis.run { () async -> SketchPasses? in
                guard !Task.isCancelled else { return nil }
                return await stage.sketchAsync(k.pose, room: k.room, fov: CinePath.keyFOV, size: Self.keySize, rig: rig, exposure: exposures[k.shot])
            }
            if Task.isCancelled {
                return Outcome(index: k.index, image: nil, exposure: nil, verified: false, fallback: false, score: nil, engine: nil, error: nil)
            }
            guard let passes else {
                return Outcome(index: k.index, image: nil, exposure: nil, verified: false, fallback: false, score: nil, engine: nil,
                               error: "Не получилось снять 3D‑эскиз кадра.".tr)
            }
            let request = makeRequest(k, passes)
            do {
                let result = try await GeometryLockedRender.render(request, job: job, store: store)
                return Outcome(index: k.index, image: result.image, exposure: passes.exposure, verified: result.verified,
                               fallback: result.fallback, score: result.score, engine: result.engine, error: nil)
            } catch {
                if (error as? ClaudeError)?.needsTopUp == true { credits.out = true }
                // Срок кадра — не «10 минут» общего сторожа, а свой.
                let text = (error as? RenderStop) == .timedOut ? "ИИ не успел нарисовать кадр за 3 минуты.".tr : error.localizedDescription
                return Outcome(index: k.index, image: nil, exposure: passes.exposure, verified: false, fallback: false, score: nil,
                               engine: nil, error: error is CancellationError ? nil : text)
            }
        }

        var failure: String?
        var failedInRow = 0
        var pending = missing[...]
        let lanes = Self.inFlight
        // Пока у дома нет «образца манеры», первый кадр идёт один (`RenderSpeed.lanes`): иначе первая волна (до 8 кадров)
        // рисуется без образца и выходит в разной манере. Память меряется перед каждым кадром (`RenderSpeed.canStart`).
        let anchored = missing.first.map { job.anchor(Self.view(of: $0, map: map)) != nil } ?? true
        var running = 0, completed = 0
        // Виды кадров, до которых очередь ещё не дошла, снимаются заранее и ждут запросами на диске: свернут приложение —
        // уйдут все разом. Пока у дома нет «образца манеры», ждём первый кадр, иначе остальные вышли бы в другой манере.
        var prepared = missing.count <= 1
        var started = Set<Int>()
        let prepare = Task { @MainActor in
            while !anchored, completed == 0 {
                try? await Task.sleep(nanoseconds: 400_000_000)
                if Task.isCancelled { return }
            }
            for k in missing where !started.contains(k.index) {
                let passes = await analysis.run { () async -> SketchPasses? in
                    guard !Task.isCancelled, !started.contains(k.index) else { return nil }
                    return await stage.sketchAsync(k.pose, room: k.room, fov: CinePath.keyFOV, size: Self.keySize, rig: rig, exposure: exposures[k.shot])
                }
                if Task.isCancelled { return }
                guard let passes else { continue }
                await GeometryLockedRender.enlist(makeRequest(k, passes), title: "Видеоролик прогулки".tr, job: job, store: store)
            }
            prepared = true
            progress(Status(done: finished, total: keys.count, title: "", prepared: true))
        }
        defer {
            prepare.cancel()
            FrameCourier.shared.stop(key)
        }
        await withTaskGroup(of: Outcome.self) { group in
            while let k = pending.first,
                  RenderSpeed.canStart(running: running, lanes: RenderSpeed.lanes(lanes, anchored: anchored, finished: completed),
                                       availableMemory: Live360V2.availableMemory(), perItem: RenderSpeed.walkFrameMemory) {
                pending.removeFirst()
                started.insert(k.index)
                group.addTask { await render(k) }
                running += 1
            }
            for await outcome in group {
                running -= 1
                completed += 1
                let k = keys[outcome.index]
                // Запасной точный 3D‑кадр тоже сохраняется (он точен; экспозиция — общая для кадра тура), но помечен:
                // следующий запуск перерисует его со свежим ключом.
                if let image = outcome.image, await write(image, to: imageURL(key, index: outcome.index)) {
                    finished += 1
                    records[outcome.index] = KeyRecord(index: k.index, shot: k.shot, room: k.room,
                                                       pose: KeyRecord.Pose(x: k.x, y: k.y, yaw: k.yaw, pitch: k.pitch),
                                                       verified: outcome.verified, fallback: outcome.fallback, score: outcome.score,
                                                       engine: outcome.engine, exposure: outcome.exposure)
                    // Сохраняется закреплённый движок (после строгого кадра; снятый после отказа сервера — тоже снят).
                    engine = job.engine
                    writeFile(KeyFile(v: 1, engine: engine, keys: keys.compactMap { records[$0.index] }), key: key)
                    DataLedger.record(.walk, key: key)
                    Live360Pending.clear(pendingID(key, outcome.index))
                    failedInRow = 0
                } else if let error = outcome.error {
                    if failure == nil { failure = error }
                    failedInRow += 1
                }
                progress(Status(done: finished, total: keys.count, title: roomName(k.room), prepared: prepared))
                // Сервер не отвечает (целая волна кадров подряд без единого готового) или кредиты кончились — новые кадры
                // не начинаем: каждый ждал бы тот же срок впустую. Готовые сохранены, повторный запуск продолжит с недостающих.
                let serverDown = credits.out || failedInRow >= lanes
                while !Task.isCancelled, !serverDown, let next = pending.first,
                      RenderSpeed.canStart(running: running, lanes: RenderSpeed.lanes(lanes, anchored: anchored, finished: completed),
                                           availableMemory: Live360V2.availableMemory(), perItem: RenderSpeed.walkFrameMemory) {
                    pending.removeFirst()
                    started.insert(next.index)
                    group.addTask { await render(next) }
                    running += 1
                }
            }
        }
        try Task.checkCancellation()
        guard records.count == keys.count else { throw Failure.partial(done: records.count, total: keys.count, reason: failure) }
        let exact = records.values.filter(\.fallback).count

        // Фото‑тур — из тех же кадров: по комнате лучший (проверенный, без запасного 3D; при равенстве — конец кадра тура).
        let ends = Set(shots.indices.compactMap { s in keys.last(where: { $0.shot == s })?.index })
        func rank(_ k: CineKeyframe) -> Double {
            guard let record = records[k.index] else { return -1e9 }
            var value: Double = (record.fallback ? 0 : 100) + (record.verified ? 10 : 0)
            if let s = record.score { value += s.recall - 5 * s.invented - 20 * s.glare }
            return value + (ends.contains(k.index) ? 0.05 : 0)
        }
        var rooms: [Int] = []
        for shot in shots where !rooms.contains(shot.room) { rooms.append(shot.room) }
        var frames: [PhotoTourFrame] = []
        var frameOf: [Int: Int] = [:]
        for room in rooms {
            guard let best = keys.filter({ $0.room == room }).max(by: { rank($0) < rank($1) }),
                  let image = UIImage(contentsOfFile: imageURL(key, index: best.index).path) else { continue }
            frameOf[room] = frames.count
            frames.append(PhotoTourFrame(image: image, pose: best.pose, room: room))
        }
        let tour = frames, names = frames.map { roomName($0.room ?? -1) }
        await Task.detached(priority: .userInitiated) { PhotoTourStore.save(tour, key: key, title: title, rooms: names) }.value

        // Видео: камера по пути тура, кадры — проекцией на точную 3D‑геометрию; трек пишется последним.
        let folder = CineWalkStore.folder(key)
        let video = folder.appendingPathComponent("walk.mp4")
        let trackFile = folder.appendingPathComponent("track.json")
        try? FileManager.default.removeItem(at: trackFile)
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("walk-4k.mp4"))
        prepare.cancel()
        progress(Status(done: 0, total: 100, title: "Камера проходит по комнатам".tr, filming: true))
        let projector = CineProjector(stage: stage, device: device)
        let path = CineProjector.Path(map: map, shots: shots, keys: keys, frameOf: frameOf,
                                      source: source(stage: stage, rig: rig, key: key, keys: keys, records: records))
        do {
            let track = try await projector.film(path, size: videoSize, overlays: false, title: title, to: video) { value in
                progress(Status(done: Int((value * 100).rounded()), total: 100, title: "Камера проходит по комнатам".tr, filming: true))
            }
            if let data = try? JSONEncoder().encode(track) { try? data.write(to: trackFile, options: .atomic) }
            return Output(frames: frames, video: video, track: track, exact: exact, failure: failure)
        } catch {
            try? FileManager.default.removeItem(at: video)
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            return Output(frames: frames, video: nil, track: nil, exact: exact, failure: failure)
        }
    }

    // MARK: Повторная съёмка видео (4K для «Поделиться», пересъёмка)

    /// Снять видео заново по точной 3D‑сцене открытой прогулки (4K с мини‑картой — для «Поделиться»). Только по опорным
    /// кадрам этого тура, сверенным с 3D (`canProject`); иначе `CineParallax.Failure.frames`.
    static func film(stage: WalkthroughStage, key: String, frames: [PhotoTourFrame], title: String, size: CGSize, overlays: Bool, to url: URL,
                     progress: @escaping @MainActor (Double) -> Void) async throws -> CineTrack {
        guard let device = MTLCreateSystemDefaultDevice() else { throw CineParallax.Failure.gpu }
        let map = stage.map
        let shots = map.tour()
        let keys = CinePath.keyframes(shots: shots)
        let records = savedRecords(key, keys: keys)
        guard !keys.isEmpty, records.count == keys.count else { throw CineParallax.Failure.frames }
        let rig = stage.sketchRig(device: device)
        var frameOf: [Int: Int] = [:]
        for (i, frame) in frames.enumerated() {
            if let room = frame.room, frameOf[room] == nil { frameOf[room] = i }
        }
        let projector = CineProjector(stage: stage, device: device)
        let path = CineProjector.Path(map: map, shots: shots, keys: keys, frameOf: frameOf,
                                      source: source(stage: stage, rig: rig, key: key, keys: keys, records: records))
        return try await projector.film(path, size: size, overlays: overlays, title: title, to: url, progress: progress)
    }
}

/// Кредиты кончились на одном из кадров (кадры рисуются параллельно, флаг общий).
@MainActor private final class CreditsFlag {
    var out = false
}

/// Очередь разбора эскизов: один разбор кадра 2K за раз (≈115 МБ буферов на кадр), остальные ждут своей очереди.
@MainActor private final class SketchGate {
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func run<T>(_ body: () async -> T) async -> T {
        if busy {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in waiting.append(continuation) }
        } else {
            busy = true
        }
        defer {
            // Очередь переходит следующему ждущему (busy остаётся true), иначе освобождается.
            if waiting.isEmpty { busy = false } else { waiting.removeFirst().resume() }
        }
        return await body()
    }
}
