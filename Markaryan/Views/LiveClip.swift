import SwiftUI
import AVFoundation
import UIKit
import Combine

// MARK: - «Живые фото»: короткие ролики без звука поверх кадров каруселей и в «подглядывании» плиток.
// Ролик (DemoRenders/*.mp4) играет по кругу только у видимой карточки, пока приложение активно, нет «Уменьшения
// движения» и режима энергосбережения; иначе — пауза и прежний кадр‑постер. Звук приложения не трогаем:
// аудиосессию не активируем, ролики без звука и с выключенным звуком плеера — музыка пользователя не прерывается.
// Плееров одновременно не больше двух; ушла карточка с экрана — плеер освобождается.

/// Ролики «живых фото» в ресурсах приложения. Нет файла — показываем только постер.
enum LiveClips {
    static func url(_ name: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: "mp4")
    }

    static func exists(_ name: String?) -> Bool {
        guard let name else { return false }
        return url(name) != nil
    }

    /// Кадр‑постер ролика — тот же снимок, что в каруселях.
    static func poster(for clip: String) -> String {
        switch clip {
        case "clip-house": return "asset:DemoPinesHero"
        case "clip-docs": return "carousel-docs"
        case "clip-pile": return "carousel-pile"
        case "clip-design": return "carousel-design-after"
        case "clip-studio": return "demo-apt-4"
        default: return "asset:DemoPinesHero"
        }
    }

    /// Ролик‑значок для большого места: маленький (192 точки) там расплывётся. Нет похожего большого — остаётся он сам.
    static func large(_ clip: String) -> String {
        switch clip {
        case "shelf-scan": return "howto"
        case "shelf-magic", "shelf-variants": return "clip-design"
        case "shelf-docs": return "clip-docs"
        case "shelf-house", "shelf-housescan": return "clip-house"
        case "shelf-studio": return "clip-studio"
        case "shelf-tour", "shelf-reel": return "demo-walk"
        case "shelf-nika", "shelf-voice": return "home-nika"
        case "shelf-remarks": return "home-walk"
        case "shelf-cart": return "home-cart"
        case "shelf-crew": return "home-crew"
        case "shelf-receipt": return "home-receipt"
        case "shelf-smeta", "shelf-calc": return "home-smeta"
        case "shelf-ruler": return "home-tape"
        case "shelf-draw": return "home-draw"
        case "shelf-planfoto": return "home-plan"
        case "shelf-photo3d": return "carousel-item"
        case "shelf-fence": return "carousel-yard"
        default: return clip
        }
    }

    /// Ширина к высоте у ролика (как у его кадра‑постера): карточка превью не обрезает чип и подписи в кадре.
    static func aspect(for clip: String) -> CGFloat {
        switch clip {
        case "clip-house": return 16.0 / 9.0
        case "clip-pile": return 2
        case "clip-studio": return 4.0 / 3.0
        default: return 3.0 / 2.0   // clip-docs, clip-design
        }
    }
}

/// Ролик поверх постера: постер виден, пока первый кадр не готов и всегда, когда видео выключено.
struct LiveClipView<Poster: View>: View {
    let name: String?
    let active: Bool
    let poster: Poster

    init(_ name: String?, active: Bool, @ViewBuilder poster: () -> Poster) {
        self.name = name
        self.active = active
        self.poster = poster()
    }

    var body: some View {
        ZStack {
            poster
            if let name, LiveClips.exists(name) {
                LiveClipLayer(name: name, active: active)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// Слой ролика (UIKit). Условия показа (приложение активно, энергосбережение, «Уменьшение движения», окно) —
/// внутри вида: так они работают и в превью контекстного меню, где окружение сцены SwiftUI может не дойти.
private struct LiveClipLayer: UIViewRepresentable {
    let name: String
    let active: Bool

    func makeUIView(context: Context) -> LiveClipHostView { LiveClipHostView() }

    func updateUIView(_ view: LiveClipHostView, context: Context) {
        view.update(name: name, requested: active)
    }

    static func dismantleUIView(_ view: LiveClipHostView, coordinator: ()) {
        view.teardown()
    }
}

/// Вид с `AVPlayerLayer`: проявляется, когда первый кадр готов, гаснет и отдаёт плеер, когда видео не нужно.
final class LiveClipHostView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    private var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

    private var name: String?
    /// Карточка просит видео (текущий слайд, превью и т. п.).
    private var requested = false
    /// Плеер забрал более новый ролик: ждём свободного места, не отбирая его обратно.
    private var evicted = false
    private var readyObservation: NSKeyValueObservation?
    private var fadeGeneration = 0

    init() {
        super.init(frame: .zero)
        backgroundColor = .clear
        // AVPlayerLayer с заполнением рисует за своими границами — в страничной карусели ролик залез бы на соседний слайд.
        clipsToBounds = true
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        alpha = 0
        playerLayer.videoGravity = .resizeAspectFill
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(conditionsChanged), name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(conditionsChanged), name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(conditionsChanged), name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(conditionsChanged), name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
        // Энергосбережение сообщается не на главном потоке — переходим на него.
        center.addObserver(self, selector: #selector(powerStateChanged), name: .NSProcessInfoPowerStateDidChange, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Можно ли сейчас играть: карточка просит, вид в окне, приложение активно, без энергосбережения и «Уменьшения движения».
    private var shouldPlay: Bool {
        requested && !evicted && window != nil
            && UIApplication.shared.applicationState == .active
            && !UIAccessibility.isReduceMotionEnabled
            && !ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    func update(name: String, requested: Bool) {
        if name != self.name {
            release()
            self.name = name
            evicted = false
        }
        if requested != self.requested {
            self.requested = requested
            // Новый запрос после вытеснения — снова на равных с остальными.
            if requested { evicted = false }
        }
        refresh()
    }

    func teardown() {
        requested = false
        release()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        refresh()
    }

    @objc private func conditionsChanged() { refresh() }

    @objc private nonisolated func powerStateChanged() {
        Task { @MainActor [weak self] in self?.refresh() }
    }

    /// Плеер вытеснен более новым роликом: сразу постер, ждём, пока место освободится.
    func evict() {
        evicted = true
        detachPlayer()
        alpha = 0
    }

    /// Место в пуле освободилось: снова пробуем играть, если всё ещё нужно.
    func retryAfterEviction() {
        guard evicted else { return }
        evicted = false
        refresh()
    }

    private func refresh() {
        if shouldPlay {
            start()
        } else if playerLayer.player != nil {
            fadeOutAndRelease()
        }
    }

    private func start() {
        guard let name else { return }
        fadeGeneration += 1
        guard let player = LiveClipPool.shared.acquire(name, host: self) else { return }
        if playerLayer.player !== player {
            playerLayer.player = player
            // KVO может прийти не на главном потоке: замыкание не привязано к MainActor, на него переходим явно.
            readyObservation = playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { @Sendable [weak self] layer, _ in
                let ready = layer.isReadyForDisplay
                Task { @MainActor [weak self] in self?.readyChanged(ready) }
            }
        } else if playerLayer.isReadyForDisplay {
            readyChanged(true)
        }
    }

    /// Первый кадр готов — плавно проявляем видео поверх постера.
    private func readyChanged(_ ready: Bool) {
        guard ready, shouldPlay, playerLayer.player != nil, alpha < 1 else { return }
        UIView.animate(withDuration: 0.45, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            self.alpha = 1
        }
    }

    /// Видео больше не нужно: гасим до постера, затем отдаём плеер (память!).
    private func fadeOutAndRelease() {
        fadeGeneration += 1
        let generation = fadeGeneration
        guard alpha > 0, window != nil else {
            release()
            return
        }
        UIView.animate(withDuration: 0.35, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseInOut]) {
            self.alpha = 0
        } completion: { [weak self] _ in
            guard let self, generation == self.fadeGeneration, !self.shouldPlay else { return }
            self.release()
        }
    }

    private func detachPlayer() {
        readyObservation?.invalidate()
        readyObservation = nil
        playerLayer.player = nil
    }

    private func release() {
        layer.removeAllAnimations()
        alpha = 0
        let hadPlayer = playerLayer.player != nil
        detachPlayer()
        if hadPlayer, let name { LiveClipPool.shared.release(name, host: self) }
        LiveClipPool.shared.forget(self)
    }
}

/// Общий пул плееров роликов: не больше двух одновременно. Один ролик на нескольких видах — один плеер.
@MainActor final class LiveClipPool {
    static let shared = LiveClipPool()
    private static let limit = 2

    private final class Entry {
        let name: String
        let player: AVQueuePlayer
        let looper: AVPlayerLooper
        let hosts = NSHashTable<LiveClipHostView>.weakObjects()
        var stamp: Int

        init(name: String, player: AVQueuePlayer, looper: AVPlayerLooper, stamp: Int) {
            self.name = name
            self.player = player
            self.looper = looper
            self.stamp = stamp
        }
    }

    private var entries: [Entry] = []
    /// Виды, у которых плеер забрали: ждут свободного места.
    private let waiting = NSHashTable<LiveClipHostView>.weakObjects()
    private var clock = 0

    private init() {}

    /// Плеер ролика для вида: общий, если ролик уже играет; иначе новый (старейший при нехватке места вытесняется).
    func acquire(_ name: String, host: LiveClipHostView) -> AVQueuePlayer? {
        clock += 1
        waiting.remove(host)
        if let entry = entries.first(where: { $0.name == name }) {
            entry.hosts.add(host)
            entry.stamp = clock
            if entry.player.timeControlStatus != .playing { entry.player.play() }
            return entry.player
        }
        guard let url = LiveClips.url(name) else { return nil }
        while entries.count >= Self.limit, let oldest = entries.min(by: { $0.stamp < $1.stamp }) {
            let hosts = oldest.hosts.allObjects
            destroy(oldest)
            for other in hosts {
                waiting.add(other)
                other.evict()
            }
        }
        let item = AVPlayerItem(url: url)
        item.preferredForwardBufferDuration = 2
        let player = AVQueuePlayer()
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.allowsExternalPlayback = false
        player.automaticallyWaitsToMinimizeStalling = false
        let looper = AVPlayerLooper(player: player, templateItem: item)
        let entry = Entry(name: name, player: player, looper: looper, stamp: clock)
        entry.hosts.add(host)
        entries.append(entry)
        player.play()
        return player
    }

    /// Вид отпустил ролик; больше никто не смотрит — плеер уничтожается и место отдаётся ждущим.
    func release(_ name: String, host: LiveClipHostView) {
        guard let entry = entries.first(where: { $0.name == name }) else { return }
        entry.hosts.remove(host)
        guard entry.hosts.allObjects.isEmpty else { return }
        destroy(entry)
        for other in waiting.allObjects where entries.count < Self.limit {
            waiting.remove(other)
            other.retryAfterEviction()
        }
    }

    func forget(_ host: LiveClipHostView) {
        waiting.remove(host)
    }

    private func destroy(_ entry: Entry) {
        entry.looper.disableLooping()
        entry.player.pause()
        entry.player.removeAllItems()
        entries.removeAll { $0 === entry }
    }
}

// MARK: - «Подглядывание» плитки: долгое нажатие показывает ролик функции

extension View {
    /// Долгое нажатие на плитку — карточка с роликом функции и её названием (контекстное меню с превью).
    /// Обычное нажатие и прокрутка не меняются. Нет ролика в сборке — модификатор ничего не делает.
    func livePeek(clip: String?, title: String, open: (() -> Void)? = nil) -> some View {
        modifier(LivePeekModifier(clip: clip, title: title, open: open))
    }
}

private struct LivePeekModifier: ViewModifier {
    let clip: String?
    let title: String
    let open: (() -> Void)?

    @ViewBuilder func body(content: Content) -> some View {
        if let clip, LiveClips.exists(clip) {
            content.contextMenu {
                if let open {
                    Button { open() } label: { Label("Открыть", systemImage: "arrow.up.right") }
                } else {
                    Text(title.tr)
                }
            } preview: {
                LivePeekCard(clip: clip, title: title)
            }
        } else {
            content
        }
    }
}

/// Карточка превью: ролик по кругу и название функции под ним.
private struct LivePeekCard: View {
    let clip: String
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LiveClipView(clip, active: true) {
                CarouselPhoto(name: LiveClips.poster(for: clip), maxPixel: 1200)
            }
            .frame(width: 320, height: (320 / LiveClips.aspect(for: clip)).rounded())
            .clipped()
            HStack(spacing: 8) {
                Image(systemName: "play.circle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                Text(title.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
        }
        .frame(width: 320)
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title.tr))
    }
}

// MARK: - «Как это работает»: ролик над способами начать на главной (первый запуск)
//
// Один файл DemoRenders/howto.mp4 — шесть сюжетов по 5 с подряд (скан, план по фото, нарисовать комнату, дизайн
// по фото, дом снаружи, готовый интерьер), без звука и без звуковой дорожки: музыка пользователя не прерывается.
// Подпись и полоски меняются по времени ролика. Играет, только пока карточка на экране, приложение активно и видео
// вообще разрешено играть само; иначе стоит на кадре текущего сюжета. Касание ролика — пауза, полоски — другой сюжет,
// функцию открывает только кнопка с её именем.

enum HowToClip {
    static let name = "howto"

    struct Step {
        let title: String
        let text: String
        /// Длина сюжета в ролике, с.
        let length: Double
    }

    static let steps: [Step] = [
        Step(title: "Скан комнаты", text: "Проведите телефоном по комнате — получится план с размерами.", length: 5),
        Step(title: "План по фото", text: "Сфотографируйте план — ИИ превратит его в 3D.", length: 5),
        Step(title: "Нарисовать комнату", text: "Нарисуйте стены пальцем — комната станет объёмной.", length: 5),
        Step(title: "Дизайн по фото", text: "Снимите пустую комнату — ИИ подберёт мебель и стиль.", length: 5),
        Step(title: "3D‑студия", text: "Двигайте мебель, меняйте стены и отделку в 3D.", length: 8),
        Step(title: "Прогулка", text: "Пройдите по дому, как будто ремонт уже готов.", length: 9),
        Step(title: "Дом снаружи", text: "Посмотрите дом в 3D ещё до стройки.", length: 5),
        Step(title: "Чертежи", text: "Планы, развёртки и размеры — готовы к печати.", length: 6)
    ]

    /// Начало каждого сюжета в ролике, с.
    static let starts: [Double] = steps.indices.map { i in steps[..<i].reduce(0) { $0 + $1.length } }

    /// Номер сюжета, который идёт на этой секунде.
    static func step(at seconds: Double) -> Int {
        guard seconds.isFinite else { return 0 }
        return max(0, (starts.lastIndex { $0 <= seconds + 0.01 }) ?? 0)
    }
}

/// Ролики играют сами: не включены «Уменьшение движения» и энергосбережение и в настройках iPhone не выключено
/// автовоспроизведение видео.
@MainActor enum ClipRules {
    static func autoplays(reduceMotion: Bool) -> Bool {
        !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled && UIAccessibility.isVideoAutoplayEnabled
    }
}

struct HowItWorksCard: View {
    /// «Попробовать» под роликом. В знакомстве её нет: приложение ещё не открыто, дальше ведёт своя кнопка.
    var tries = true
    @State private var step = 0
    /// Просьба перейти к сюжету: новый номер — новая просьба, даже если сюжет тот же.
    @State private var jump = HowToJump()
    /// Человек сам нажал «Пауза» или «Играть»; nil — как решил iPhone.
    @State private var wants: Bool?
    @State private var onScreen = false
    @Environment(\.openPlace) private var open
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase

    private var count: Int { HowToClip.steps.count }
    private var current: HowToClip.Step { HowToClip.steps[min(step, count - 1)] }
    private var runs: Bool { wants ?? ClipRules.autoplays(reduceMotion: reduceMotion) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { Haptics.tap(); wants = !runs } label: { film }
                .buttonStyle(PressScaleStyle(scale: 0.99))
                .accessibilityLabel(Text(verbatim: "Как это работает".tr + ". " + current.title.tr + ". " + current.text.tr))
                .accessibilityHint(Text(runs ? "Пауза" : "Играть"))
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: go((step + 1) % count)
                    case .decrement: go((step + count - 1) % count)
                    @unknown default: break
                    }
                }
            bars
            if tries { tryButton.padding(.horizontal, 14).padding(.bottom, 14) }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .softCard()
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
    }

    private var film: some View {
        ZStack(alignment: .bottomLeading) {
            Theme.gypsum
            HowToPlayerLayer(step: $step, jump: jump, playing: onScreen && phase == .active && runs)
            VStack(alignment: .leading, spacing: 3) {
                Text("Как это работает").font(.footnote.weight(.semibold)).foregroundStyle(Color.white.opacity(0.9))
                Text(current.title.tr).font(.title3.weight(.semibold)).foregroundStyle(Color.white)
                Text(current.text.tr).font(.subheadline).foregroundStyle(Color.white.opacity(0.94)).lineLimit(3).minimumScaleFactor(0.85)
            }
            .multilineTextAlignment(.leading)
            .padding(14).padding(.top, 26)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { Self.shade }
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
        .overlay(alignment: .topTrailing) {
            Image(systemName: runs ? "pause.fill" : "play.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene)
                .frame(width: 36, height: 36).background(Theme.photoTag, in: MaketPlate()).padding(10)
                .accessibilityHidden(true)
        }
        .clipped()
        .contentShape(Rectangle())
    }

    /// Затемнение — по высоте слов, а не с середины кадра: первая строка на светлом макете не читалась.
    private static let shade = LinearGradient(stops: [.init(color: Color.black.opacity(0), location: 0), .init(color: Color.black.opacity(0.58), location: 0.26),
                                                      .init(color: Color.black.opacity(0.76), location: 1)], startPoint: .top, endPoint: .bottom)

    /// Полоска на сюжет; касаться можно с запасом — 44 точки в высоту.
    private var bars: some View {
        HStack(spacing: 5) {
            ForEach(0..<count, id: \.self) { index in
                Button { Haptics.selection(); go(index) } label: {
                    MaketPlate().fill(index == step ? Theme.fill : Theme.track).frame(height: 6)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(HowToClip.steps[index].title.tr))
                .accessibilityAddTraits(index == step ? .isSelected : [])
            }
        }
        .padding(.horizontal, 14)
    }

    private var tryButton: some View {
        let places = AppCatalog.howItWorks(pro: RoomScanView.lidarAvailable)
        let place = places[min(step, places.count - 1)]
        let title = AppCatalog.function(place)?.title ?? current.title
        return MaketButton(title: String(format: "Попробовать: %@".tr, title.tr), primary: false, fill: true) { open(place) }
    }

    private func go(_ index: Int) {
        step = index
        jump = HowToJump(id: jump.id + 1, step: index)
    }
}

/// Просьба показать сюжет.
struct HowToJump: Equatable {
    var id = 0
    var step = 0
}

/// Слой ролика «Как это работает»: зацикленный плеер без звука; сообщает номер сюжета по времени.
private struct HowToPlayerLayer: UIViewRepresentable {
    @Binding var step: Int
    let jump: HowToJump
    let playing: Bool

    func makeUIView(context: Context) -> HowToPlayerView { HowToPlayerView(clip: HowToClip.name) }

    func updateUIView(_ view: HowToPlayerView, context: Context) {
        let binding = $step
        view.onStep = { s in if binding.wrappedValue != s { binding.wrappedValue = s } }
        view.update(playing: playing, jump: jump)
    }

    static func dismantleUIView(_ view: HowToPlayerView, coordinator: ()) { view.stop() }
}

final class HowToPlayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    private var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var timeObserver: Any?
    private var reported = -1
    private let clip: String
    var onStep: ((Int) -> Void)?

    init(clip: String) {
        self.clip = clip
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        playerLayer.videoGravity = .resizeAspectFill
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var jumped = 0

    func update(playing: Bool, jump: HowToJump = HowToJump()) {
        if player == nil { build() }
        guard let player else { return }
        if jump.id != jumped, HowToClip.starts.indices.contains(jump.step) {
            jumped = jump.id
            reported = jump.step
            // На паузе показываем середину сюжета: в первом кадре ещё ничего не произошло.
            let start = HowToClip.starts[jump.step] + (playing ? 0.05 : 1.5)
            player.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        }
        if playing {
            if player.rate == 0 { player.play() }
        } else if player.rate != 0 {
            player.pause()
        }
    }

    func stop() {
        if let timeObserver { player?.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player?.pause()
        looper?.disableLooping()
        looper = nil
        player = nil
        playerLayer.player = nil
    }

    private func build() {
        guard let url = LiveClips.url(clip) else { return }
        let queue = AVQueuePlayer()
        queue.isMuted = true
        queue.preventsDisplaySleepDuringVideoPlayback = false
        looper = AVPlayerLooper(player: queue, templateItem: AVPlayerItem(url: url))
        playerLayer.player = queue
        timeObserver = queue.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: .main) { [weak self] time in
            guard let self, time.seconds.isFinite else { return }
            let s = min(HowToClip.step(at: time.seconds), HowToClip.steps.count - 1)
            guard s != self.reported else { return }
            self.reported = s
            self.onStep?(s)
        }
        player = queue
    }
}

/// Короткий зацикленный ролик в плашке «Добро пожаловать» (DemoRenders/tile-*.mp4, 5 с, без звука). Под ним —
/// значок функции: он виден, пока первый кадр не готов, и когда файла нет. Играет на тех же условиях, что
/// «Как это работает»; иначе стоит на первом кадре.
/// Сколько роликов‑плиток играет разом. На экране со множеством значков остальные стоят на кадре‑постере:
/// плееры не плодятся без меры (память, декодер, батарея). Место освобождается, когда плитка уходит с экрана.
@MainActor enum TileClipBudget {
    static let limit = 20
    private(set) static var active = 0
    /// Место освободилось: плитка, которой его не хватило, пробует снова. Новая вкладка появляется раньше, чем уходит
    /// прежняя, — без этого её ролики так и стояли бы.
    static let freed = PassthroughSubject<Void, Never>()

    static func take() -> Bool {
        guard active < limit else { return false }
        active += 1
        return true
    }

    static func release() {
        active = max(0, active - 1)
        freed.send()
    }
}

private struct ClipsPausedKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// Поверх вкладок окно или камера: ролики под ними не играют и отдают плееры.
    var clipsPaused: Bool {
        get { self[ClipsPausedKey.self] }
        set { self[ClipsPausedKey.self] = newValue }
    }
}

/// Ставит RootView на вкладки: AssistantOverlay трижды в секунду смотрит, лежит ли что‑то поверх корня.
struct PausesClipsUnderWindows: ViewModifier {
    @State private var covered = false
    func body(content: Content) -> some View {
        content
            .environment(\.clipsPaused, covered)
            .onReceive(AssistantOverlay.shared.$rootPresents.removeDuplicates()) { covered = $0 }
    }
}

struct TileClipView<Poster: View>: View {
    let clip: String
    let poster: Poster

    /// Плитка на экране и получила место в `TileClipBudget`.
    @State private var onScreen = false
    /// Плитка на экране — с местом или без.
    @State private var wanted = false
    @Environment(\.clipsPaused) private var paused
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase

    init(_ clip: String, @ViewBuilder poster: () -> Poster) {
        self.clip = clip
        self.poster = poster()
    }

    var body: some View {
        ZStack {
            poster
            if onScreen, LiveClips.exists(clip) {
                TileClipLayer(clip: clip, playing: onScreen && phase == .active && ClipRules.autoplays(reduceMotion: reduceMotion))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .onAppear { wanted = true; start() }
        .onDisappear { wanted = false; stop() }
        .onReceive(TileClipBudget.freed) { _ in start() }
        .onChange(of: paused) { _, now in if now { stop() } else { start() } }
    }

    private func start() {
        guard wanted, !paused, !onScreen, TileClipBudget.take() else { return }
        onScreen = true
    }

    private func stop() {
        guard onScreen else { return }
        onScreen = false
        TileClipBudget.release()
    }
}

private struct TileClipLayer: UIViewRepresentable {
    let clip: String
    let playing: Bool

    func makeUIView(context: Context) -> HowToPlayerView { HowToPlayerView(clip: clip) }
    func updateUIView(_ view: HowToPlayerView, context: Context) { view.update(playing: playing) }
    static func dismantleUIView(_ view: HowToPlayerView, coordinator: ()) { view.stop() }
}
