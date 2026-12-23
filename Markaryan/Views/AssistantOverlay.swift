import SwiftUI
import UIKit
import Combine

// MARK: - Ника поверх всего приложения
//
// Своё прозрачное окно над окном приложения (выше листов и полноэкранных окон, ниже сообщений, строки состояния, клавиатуры и
// системных запросов). Касания ловит только там, где стоит Ника, — остальное уходит экранам под ней.
// • Шар — на любом экране, кроме камеры, клавиатуры, системных окон, знакомства и экскурсии. Его можно перетащить, место
//   запоминается; на закреплённые кнопки он не встаёт (Core/OrbPlacement.swift).
// • Плашка, вопрос, панель и переписка — Views/NikaPill.swift и NikaSheet.swift; где им стоять — Core/NikaPlacement.swift.
// • Касание экрана мимо панели и переписки срабатывает на экране и тем же касанием сворачивает Нику.
// • Щит: размер сменился — прежнее место Ники 0,6 с не нажимается, второе касание двойного нажатия не попадёт в чужую кнопку.
// Об экранах окно ничего не решает: видит, что сверху, и говорит таблице (Core/NikaStage.swift), почему Ники сейчас не видно.

/// Окно Ники (и окно сообщений, Core/NoticeWindow.swift): пропускает касания мимо своих прямоугольников.
final class AssistantPassthroughWindow: UIWindow {
    /// Где окно ловит касания (в его координатах).
    var hitRects: [CGRect] = []
    /// Экрана коснулись мимо окна — один раз за касание.
    var onOutside: (() -> Void)?
    private var shield: (rects: [CGRect], until: TimeInterval)?
    private var outsideAt: TimeInterval = -1

    /// Запомнить, где Ника стоит сейчас: там касания ещё `seconds` ловятся впустую.
    func raiseShield(_ seconds: TimeInterval) {
        let now = ProcessInfo.processInfo.systemUptime
        var rects = hitRects
        if let shield, shield.until > now { rects += shield.rects }
        shield = rects.isEmpty ? nil : (rects, now + seconds)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if let shield {
            if ProcessInfo.processInfo.systemUptime >= shield.until {
                self.shield = nil
            } else if Self.contains(shield.rects, point) {
                return self
            }
        }
        guard Self.contains(hitRects, point) else {
            touchedOutside(event)
            return nil
        }
        return super.hitTest(point, with: event)
    }

    private static func contains(_ rects: [CGRect], _ point: CGPoint) -> Bool {
        rects.contains { $0.insetBy(dx: -4, dy: -4).contains(point) }
    }

    /// Проверку одного касания UIKit зовёт несколько раз; VoiceOver ощупывает экран, а не нажимает его.
    private func touchedOutside(_ event: UIEvent?) {
        guard let onOutside, let event, event.type == .touches, event.timestamp != outsideAt, !UIAccessibility.isVoiceOverRunning else { return }
        outsideAt = event.timestamp
        DispatchQueue.main.async { onOutside() }
    }
}

/// Хост SwiftUI в окне Ники (и в окне сообщений, Core/NoticeWindow.swift): строку состояния и повороты решает экран
/// приложения под ним.
final class AssistantOverlayHost: UIHostingController<AnyView> {
    private var appTop: UIViewController? { AssistantOverlay.shared.appTopController() }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        guard var source = appTop else { return .default }
        while let child = source.childForStatusBarStyle { source = child }
        return source.preferredStatusBarStyle
    }

    override var prefersStatusBarHidden: Bool {
        guard var source = appTop else { return false }
        while let child = source.childForStatusBarHidden { source = child }
        return source.prefersStatusBarHidden
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        appTop?.supportedInterfaceOrientations ?? .all
    }

    override var prefersHomeIndicatorAutoHidden: Bool { appTop?.prefersHomeIndicatorAutoHidden ?? false }

    /// Пока человек пишет Нике, ключевое окно — это окно; код приложения, который показывает экран «поверх
    /// ключевого окна», попадёт сюда — показываем у приложения (в окне Ники касания уходят мимо).
    override func present(_ controller: UIViewController, animated: Bool, completion: (() -> Void)? = nil) {
        if let appTop, appTop !== self {
            appTop.present(controller, animated: animated, completion: completion)
        } else {
            super.present(controller, animated: animated, completion: completion)
        }
    }
}

/// Где Ника сейчас — шар или плашка, в координатах окна: «Отменить» и ход задач встают над ней. Отдельно от окна: пока её тащат,
/// рамка меняется каждый кадр, а перерисовываться из‑за этого должны только они.
@MainActor final class NikaFrame: ObservableObject {
    static let shared = NikaFrame()
    @Published private(set) var rect: CGRect?
    /// Плашка стоит внизу: на столько выше поднимается ход задач. 0 — Ника шаром или её подняли.
    @Published private(set) var lift: CGFloat = 0
    /// Стоит над закреплёнными кнопками: столько места под ней оставляет страница, чтобы последняя строка была видна.
    @Published private(set) var pinned: CGFloat = 0

    func set(_ next: CGRect?) {
        let next = next?.integral
        if next != rect { rect = next }
    }

    func set(lift next: CGFloat, pinned over: CGFloat) {
        let next = next.rounded(.up), over = over.rounded(.up)
        if next != lift { lift = next }
        if over != pinned { pinned = over }
    }
}

/// Ход задач над вкладками встаёт выше плашки Ники, а не под неё.
struct AboveNika: ViewModifier {
    @ObservedObject private var nika = NikaFrame.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .padding(.bottom, nika.lift)
            .animation(reduceMotion ? nil : NikaStageView.curve, value: nika.lift)
    }
}

/// Запас над закреплёнными кнопками страницы: последняя строка выезжает из‑под плашки Ники.
struct NikaPinnedRoom: View {
    @State private var height: CGFloat = 0

    var body: some View {
        Color.clear
            .frame(height: height)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onReceive(NikaFrame.shared.$pinned.removeDuplicates()) { height = $0 }
    }
}

@MainActor final class AssistantOverlay: ObservableObject {
    static let shared = AssistantOverlay()

    /// Над корнем приложения что‑то показано (лист, полноэкранное окно) — вкладок не видно.
    @Published private(set) var rootPresents = false
    /// Виден встроенный шар на верхнем экране: второй не нужен.
    @Published private(set) var inlineOrbVisible = false
    /// Сверху системный диалог, выбор фото, «Поделиться» или чат поддержки — Ника не мешает.
    @Published private(set) var systemSheetShown = false
    /// Лист поднят не во весь экран: шар закрыл бы его кнопки — прячется, а плашка уходит вверх.
    @Published private(set) var partialSheetShown = false
    /// Безопасные отступы окна.
    @Published private(set) var safeInsets = UIEdgeInsets.zero
    /// Место шара на верхнем экране (`NikaOrbSlot`, в координатах окна): шар, пока его не двигали, встаёт сюда.
    @Published private(set) var orbSlot: CGRect?
    /// Место плашки на верхнем экране (`NikaRoom`: студия, прогулка): там она стоит и не двигается.
    @Published private(set) var room: CGRect?
    /// Закреплённые внизу кнопки верхнего экрана (`nikaOrbAvoids`, в координатах окна).
    @Published private(set) var orbAvoid: [CGRect] = []
    /// Открыта вкладка «Дом» — только там первая подсказка над шаром.
    @Published private(set) var onHomeTab = false
    /// Экрана коснулись мимо Ники: подсказка над шаром уходит.
    let outside = PassthroughSubject<Void, Never>()

    /// Почему Ники сейчас не видно или она молчит (кроме звонка телефона и наушников — их знает слух).
    private(set) var aways: Set<NikaStage.Away> = []

    /// Где окно ловит касания: переписка и сама Ника.
    private var panelRects: [CGRect] = []
    private var orbRect: CGRect?
    /// Рамка шара или плашки (координаты окна); nil — Ники нет: «Отменить» встаёт над ней.
    var orbFrame: CGRect? { orbRect }

    private var window: AssistantPassthroughWindow?
    private var poll: Task<Void, Never>?

    /// Поставить окно Ники над приложением (RootView при появлении; повторный вызов ничего не ломает).
    func install() {
        #if DEBUG
        if ScreenshotRoute.current != nil { return }
        #endif
        // Модель Ники (история разговоров, подписки) — не на первом кадре, а чуть позже, когда главная уже на экране.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            _ = VoiceAssistantModel.shared
        }
        guard let scene = Self.activeScene() else { return }
        if let window, window.windowScene === scene {
            window.isHidden = false
            startPolling()
            return
        }
        window?.isHidden = true
        let window = AssistantPassthroughWindow(windowScene: scene)
        // Выше окна приложения со всеми его листами, ниже строки состояния (1000) и системных окон.
        window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 50)
        window.backgroundColor = .clear
        // Тема приложения («День»/«Вечер»): AppearanceCenter меняет её всем окнам, и этому тоже.
        window.overrideUserInterfaceStyle = AppearanceCenter.shared.interfaceStyle
        window.onOutside = { [weak self] in self?.touchedOutside() }
        // Ника растёт до самых крупных размеров шрифта: предела, как у экранов приложения, у неё нет.
        let host = AssistantOverlayHost(rootView: AnyView(AssistantOverlayRoot().tint(Theme.accent)))
        host.view.backgroundColor = .clear
        window.rootViewController = host
        window.isHidden = false
        self.window = window
        startPolling()
    }

    // MARK: Касания

    fileprivate func setHitRects(_ rects: [CGRect]) {
        panelRects = rects
        window?.hitRects = panelRects + (orbRect.map { [$0] } ?? [])
    }

    /// Шар, плашка или панель: окно ловит касания только по ним (nil — Ники нет или её нельзя нажать).
    fileprivate func setOrbRect(_ rect: CGRect?) {
        orbRect = rect
        window?.hitRects = panelRects + (rect.map { [$0] } ?? [])
    }

    /// Размер меняется: прежнее место Ники недолго ловит касания впустую. Зовётся до перерисовки — первым действием таблицы.
    func shieldOldPlace() { window?.raiseShield(NikaCall.shieldSeconds) }

    /// Коснулись экрана мимо Ники: он уже ответил на касание, а панель и переписка сворачиваются в плашку.
    private func touchedOutside() {
        outside.send()
        let size = AssistantBus.shared.nika
        if size == .panel || size == .chat { VoiceAssistantModel.shared.send(.fold) }
    }

    // MARK: Клавиатура

    /// Поле переписки: клавиатура работает в ключевом окне.
    func beginTyping() {
        guard let window, !window.isKeyWindow else { return }
        window.makeKey()
    }

    /// Ввод закончен: ключевым снова становится окно приложения (его листы и выбор контактов открываются у него).
    func endTyping() {
        guard let window, window.isKeyWindow else { return }
        appWindow()?.makeKey()
    }

    /// Насколько клавиатура закрывает окно снизу (0 — нет клавиатуры или она плавающая на iPad).
    fileprivate func keyboardOverlap(_ frame: CGRect) -> CGFloat {
        guard let window, frame.height > 0 else { return 0 }
        let local = window.convert(frame, from: window.screen.coordinateSpace)
        guard local.maxY >= window.bounds.maxY - 1, local.width >= window.bounds.width * 0.5 else { return 0 }
        return max(0, window.bounds.maxY - local.minY)
    }

    /// Клавиатура экрана приложения, а не поля Ники: она закрывает низ, человек пишет не ей — Ника уходит и не слушает.
    fileprivate func keyboardChanged(_ height: CGFloat) {
        setAway(.keyboard, height > 0 && window?.isKeyWindow != true)
    }

    // MARK: Почему её не видно

    /// Пройдёт — вернётся сама. Модели ещё нет — она спросит `aways`, когда появится.
    func setAway(_ why: NikaStage.Away, _ on: Bool) {
        guard aways.contains(why) != on else { return }
        if on { aways.insert(why) } else { aways.remove(why) }
        guard VoiceAssistantModel.isReady else { return }
        VoiceAssistantModel.shared.send(on ? .away(why) : .back(why))
    }

    // MARK: Окна приложения

    /// Верхний экран приложения (не окна Ники).
    func appTopController() -> UIViewController? {
        var top = appWindow()?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }

    private func appWindow() -> UIWindow? {
        let scene = window?.windowScene ?? Self.activeScene()
        let windows = (scene?.windows ?? []).filter { !($0 is AssistantPassthroughWindow) && $0.windowLevel == .normal }
        return windows.first { $0.isKeyWindow } ?? windows.first
    }

    private static func activeScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }

    // MARK: Что сейчас на экране приложения (лёгкий опрос 3 раза в секунду)

    private func startPolling() {
        guard poll == nil else { return }
        poll = Task { [weak self] in
            while !Task.isCancelled {
                self?.refresh()
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
    }

    /// Экран открылся или оставил место плашке — не ждать следующего опроса: плашка встаёт сразу.
    func look() {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    private func refresh() {
        if let window, window.windowScene == nil { self.window = nil; install(); return }
        guard let app = appWindow(), let root = app.rootViewController else { return }
        var top = root
        while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }
        let presents = top !== root
        let system = Self.isSystemSheet(top) || HelperCenter.shared.chatOnScreen
        let partial = presents && Self.isPartialSheet(top)
        let registry = AssistantOrbRegistry.shared
        let inline = registry.isVisible(in: top)
        let slot = registry.slotFrame(in: top), place = registry.roomFrame(in: top)
        let insets = app.safeAreaInsets
        if presents != rootPresents { rootPresents = presents }
        if system != systemSheetShown { systemSheetShown = system }
        if partial != partialSheetShown { partialSheetShown = partial }
        if inline != inlineOrbVisible { inlineOrbVisible = inline }
        if insets != safeInsets { safeInsets = insets }
        if Self.differs(slot, orbSlot) { orbSlot = slot }
        if Self.differs(place, room) { room = place }
        let avoid = registry.avoidFrames(in: top, window: app.bounds, bottomInset: insets.bottom)
        if avoid != orbAvoid { orbAvoid = avoid }
        let home = HelperCenter.shared.store?.tab == 0
        if home != onHomeTab { onHomeTab = home }
        TaskCenter.shared.dropSeen()
    }

    private static func differs(_ a: CGRect?, _ b: CGRect?) -> Bool {
        switch (a, b) {
        case let (a?, b?): return abs(a.midX - b.midX) > 0.5 || abs(a.midY - b.midY) > 0.5 || abs(a.width - b.width) > 0.5
        case (nil, nil): return false
        default: return true
        }
    }

    /// Лист на средней (или своей) высоте, не во весь экран.
    private static func isPartialSheet(_ controller: UIViewController) -> Bool {
        guard controller.modalPresentationStyle == .pageSheet || controller.modalPresentationStyle == .formSheet,
              let sheet = controller.sheetPresentationController,
              let selected = sheet.selectedDetentIdentifier ?? sheet.detents.first?.identifier else { return false }
        return selected != .large
    }

    /// Системные окна поверх приложения: Ника их не закрывает.
    private static func isSystemSheet(_ controller: UIViewController) -> Bool {
        if controller is UIAlertController || controller is UIActivityViewController || controller is UIImagePickerController
            || controller is UIDocumentPickerViewController {
            return true
        }
        let name = String(describing: type(of: controller))
        return name.contains("PHPicker") || name.contains("SFSafari") || name.contains("CNContactPicker") || name.contains("MFMail")
            || name.contains("MFMessage")
    }
}

// MARK: - Клавиатура: переписка поднимается над ней, чужая — прячет Нику

@MainActor final class AssistantKeyboard: ObservableObject {
    static let shared = AssistantKeyboard()
    @Published private(set) var height: CGFloat = 0
    private var observers: [NSObjectProtocol] = []

    private init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main) { [weak self] note in
            let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue ?? .zero
            MainActor.assumeIsolated { self?.update(AssistantOverlay.shared.keyboardOverlap(frame)) }
        })
        observers.append(center.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.update(0) }
        })
    }

    private func update(_ value: CGFloat) {
        let rounded = value.rounded()
        if rounded != height { height = rounded }
        AssistantOverlay.shared.keyboardChanged(rounded)
    }
}

// MARK: - Что экраны оставили Нике: встроенный шар, место шара, место плашки, закреплённые кнопки

@MainActor final class AssistantOrbRegistry {
    static let shared = AssistantOrbRegistry()
    private final class Weak { weak var view: UIView?; init(_ view: UIView) { self.view = view } }
    private var views: [Weak] = []
    private var slots: [Weak] = []
    private var avoids: [Weak] = []
    private var rooms: [Weak] = []

    func add(_ view: UIView) {
        remove(view)
        if view is NikaOrbSlotView {
            slots.append(Weak(view))
        } else if view is NikaOrbAvoidView {
            avoids.append(Weak(view))
        } else if view is NikaRoomView {
            rooms.append(Weak(view))
        } else {
            views.append(Weak(view))
        }
    }

    func remove(_ view: UIView) {
        views.removeAll { $0.view == nil || $0.view === view }
        slots.removeAll { $0.view == nil || $0.view === view }
        avoids.removeAll { $0.view == nil || $0.view === view }
        rooms.removeAll { $0.view == nil || $0.view === view }
    }

    /// Закреплённые внизу кнопки верхнего экрана (в координатах окна, до целых: опрос три раза в секунду не дёргает шар).
    func avoidFrames(in top: UIViewController, window: CGRect, bottomInset: CGFloat) -> [CGRect] {
        avoids.removeAll { $0.view == nil }
        let marks = avoids.compactMap { entry in entry.view.flatMap { Self.visibleFrame($0, in: top)?.integral } }
        return OrbPlacement.pinned(marks, window: window, bottomInset: bottomInset)
    }

    /// Встроенный шар на верхнем экране виден (в окне, не спрятан, на экране).
    func isVisible(in top: UIViewController) -> Bool {
        views.removeAll { $0.view == nil }
        return views.contains { entry in entry.view.flatMap { Self.visibleFrame($0, in: top) } != nil }
    }

    /// Место шара Ники на верхнем экране (в координатах окна); nil — экран места не оставил.
    func slotFrame(in top: UIViewController) -> CGRect? {
        slots.removeAll { $0.view == nil }
        return slots.lazy.compactMap { entry in entry.view.flatMap { Self.visibleFrame($0, in: top) } }.first
    }

    /// Место плашки в студии и прогулке (`NikaRoom`): сам верхний экран — последний, кто его оставил.
    func roomFrame(in top: UIViewController) -> CGRect? {
        rooms.removeAll { $0.view == nil }
        return rooms.reversed().lazy.compactMap { entry in entry.view.flatMap { Self.visibleFrame($0, in: top) } }.first
    }

    /// Рамка метки в окне, если она на верхнем экране и её видно (не спрятана и не прозрачна).
    static func visibleFrame(_ view: UIView, in top: UIViewController) -> CGRect? {
        guard let window = view.window, !(window is AssistantPassthroughWindow),
              let topView = top.view, view.isDescendant(of: topView) else { return nil }
        var alpha: CGFloat = 1
        var current: UIView? = view
        while let v = current {
            if v.isHidden { return nil }
            alpha *= v.alpha * CGFloat(v.layer.opacity)
            current = v.superview
        }
        let frame = view.convert(view.bounds, to: window)
        return alpha > 0.05 && frame.width > 1 && window.bounds.intersects(frame) ? frame : nil
    }
}

/// Метка под встроенным шаром (VoiceOrbButton в студии): регистрируется, пока она в окне.
struct AssistantOrbProbe: UIViewRepresentable {
    func makeUIView(context: Context) -> AssistantOrbProbeView {
        let view = AssistantOrbProbeView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: AssistantOrbProbeView, context: Context) {}
}

/// Метка закреплённой внизу кнопки: шар Ники встаёт над ней (`View.nikaOrbAvoids()`). `skipsScrolled` — метка готовых кнопок
/// приложения (`maketButtonPlate`): они бывают и в прокрутке, а там шар прыгал бы над каждой проезжающей.
private struct NikaOrbAvoidProbe: UIViewRepresentable {
    var skipsScrolled = false

    func makeUIView(context: Context) -> NikaOrbAvoidView {
        let view = NikaOrbAvoidView()
        view.skipsScrolled = skipsScrolled
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: NikaOrbAvoidView, context: Context) {}
}

final class NikaOrbAvoidView: UIView {
    var skipsScrolled = false

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { AssistantOrbRegistry.shared.remove(self); return }
        if skipsScrolled && isScrolled { return }
        AssistantOrbRegistry.shared.add(self)
    }

    private var isScrolled: Bool {
        var above = superview
        while let view = above {
            if view is UIScrollView { return true }
            above = view.superview
        }
        return false
    }
}

extension View {
    /// Закреплённая внизу кнопка или их ряд: плавающий шар Ники их не закрывает — встаёт выше, даже если его туда перетащили.
    func nikaOrbAvoids() -> some View { background { NikaOrbAvoidProbe().accessibilityHidden(true) } }

    /// То же само для каждой готовой кнопки приложения, если она не в прокрутке: экрану с кнопкой внизу ничего отмечать не нужно.
    func nikaOrbAvoidsUnlessScrolled() -> some View { background { NikaOrbAvoidProbe(skipsScrolled: true).accessibilityHidden(true) } }
}

final class AssistantOrbProbeView: UIView {
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { AssistantOrbRegistry.shared.add(self) } else { AssistantOrbRegistry.shared.remove(self) }
    }
}

/// Место шара Ники в ряду кнопок экрана: пустое. Шар, пока его не двигали, встаёт сюда — рядом с кнопками действий, а не на
/// них; место меньше шара — шар уменьшается под него. Сам шар один — в окне Ники, на всех экранах.
struct NikaOrbSlot: View {
    var size: CGFloat = 60

    var body: some View {
        Color.clear
            .frame(width: size, height: size)
            .background { NikaOrbSlotProbe() }
            .accessibilityHidden(true)
    }
}

private struct NikaOrbSlotProbe: UIViewRepresentable {
    func makeUIView(context: Context) -> NikaOrbSlotView {
        let view = NikaOrbSlotView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: NikaOrbSlotView, context: Context) {}
}

final class NikaOrbSlotView: UIView {
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { AssistantOrbRegistry.shared.add(self) } else { AssistantOrbRegistry.shared.remove(self) }
    }
}

// MARK: - Содержимое окна

struct HitRectsKey: PreferenceKey {
    static let defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) { value += nextValue() }
}

extension View {
    /// Здесь окно Ники ловит касания.
    func assistantHitArea() -> some View {
        background(GeometryReader { geo in Color.clear.preference(key: HitRectsKey.self, value: [geo.frame(in: .global)]) })
    }
}

struct AssistantOverlayRoot: View {
    @ObservedObject private var overlay = AssistantOverlay.shared
    @ObservedObject private var bar = FloatingTabBarState.shared
    @ObservedObject private var consent = AIConsent.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var sizeClass
    @AppStorage("onboardingCompleted") private var onboardingCompleted = false
    @AppStorage("onboardingVersion") private var onboardingVersion = 0
    /// Свои копии флагов шины: громкость микрофона меняется 20 раз в секунду и не должна перерисовывать всё окно.
    @State private var size = NikaStage.Size.orb
    @State private var camera = false
    @State private var tourStep: Int?
    @State private var keyboard: CGFloat = 0
    /// Где шар сейчас (зона нажатия, координаты окна) — над ним подсказка.
    @State private var orbFrame: CGRect?

    private var onboarded: Bool { onboardingCompleted && onboardingVersion >= LaunchGateView.onboardingCurrent }
    private var touring: Bool { tourStep != nil }

    /// Экскурсия на шаге «Поиск и Ника»: шар виден в её вырезе, но не нажимается.
    private var tourOnOrb: Bool {
        guard let step = tourStep, step >= 0 else { return false }
        let tour = HelperCenter.shared.tour
        guard step < tour.count, case .search = tour[step].place else { return false }
        return true
    }

    /// Системное окно, экскурсия, знакомство: Ники нет ни шаром, ни плашкой.
    private var blocked: Bool { overlay.systemSheetShown || touring || !onboarded }

    private var showsOrb: Bool {
        guard size == .orb, onboarded, !camera, !touring || tourOnOrb, !bar.keyboardShown, !overlay.systemSheetShown, !overlay.partialSheetShown else { return false }
        // Встроенный шар виден — второй не нужен.
        return !overlay.inlineOrbVisible
    }

    private var compact: Bool { sizeClass != .regular }
    /// Вкладки на экране: корень вкладки, панель не спрятана.
    private var tabsShown: Bool { !overlay.rootPresents && bar.isVisible }

    /// От низа безопасной зоны до шара, пока его не двигали: место, которое экран оставил шару (`NikaOrbSlot`),
    /// иначе — над панелью вкладок и 16 на экранах без вкладок (iPad — над системной полосой вкладок).
    private func orbDefaultBottom(_ window: CGSize) -> CGFloat {
        if let slot = overlay.orbSlot {
            return max(window.height - overlay.safeInsets.bottom - slot.midY - NikaFloatingOrb.touch / 2, 0)
        }
        if !tabsShown { return 16 }
        if compact { return FloatingTabBar.nikaOrbBottom }
        if #available(iOS 18.0, *) { return 24 }
        return 64
    }

    /// Закреплённые кнопки в координатах шара (его экран — без системных полей).
    private var orbButtons: [CGRect] {
        overlay.orbAvoid.map { $0.offsetBy(dx: -overlay.safeInsets.left, dy: -overlay.safeInsets.top) }
    }
    private var orbSlot: CGRect? { overlay.orbSlot?.offsetBy(dx: -overlay.safeInsets.left, dy: -overlay.safeInsets.top) }

    /// Экран под плашкой, панелью и перепиской.
    private func field(_ window: CGSize) -> NikaPlacement.Field {
        var field = NikaPlacement.Field(size: window, top: overlay.safeInsets.top, bottom: overlay.safeInsets.bottom)
        if tabsShown {
            if compact { field.tabs = bar.barTop } else if #unavailable(iOS 18.0) { field.tabs = window.height - overlay.safeInsets.bottom - 50 }
        }
        field.pinned = overlay.orbAvoid
        field.room = overlay.room
        field.lowSheet = overlay.partialSheetShown
        field.wide = !compact
        return field
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.clear
                if showsOrb { orb(geo.size) }
                NikaHint(frame: orbFrame, window: geo.size, allowed: showsOrb && !touring && tabsShown && overlay.onHomeTab)
                if size != .orb {
                    NikaStageView(field: field(geo.size), keyboard: keyboard)
                        .onDisappear { AssistantBus.shared.nikaRoom = 0 }
                        .transition(.opacity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .onPreferenceChange(NikaOrbFrameKey.self) { rect in
                MainActor.assumeIsolated { framed(rect, geo.size) }
            }
        }
        .ignoresSafeArea()
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : NikaStageView.curve, value: size == .orb)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: showsOrb)
        .onPreferenceChange(HitRectsKey.self) { rects in
            MainActor.assumeIsolated { AssistantOverlay.shared.setHitRects(rects) }
        }
        .onChange(of: blocked, initial: true) { _, now in AssistantOverlay.shared.setAway(.system, now) }
        .onChange(of: camera) { _, now in AssistantOverlay.shared.setAway(.camera, now) }
        .onReceive(AssistantKeyboard.shared.$height.removeDuplicates()) { keyboard = $0 }
        .onReceive(AssistantBus.shared.$nika.removeDuplicates()) { size = $0 }
        .onReceive(AssistantBus.shared.$orbHiders.map { !$0.isEmpty }.removeDuplicates()) { camera = $0 }
        .onReceive(HelperCenter.shared.$tourStep.removeDuplicates()) { tourStep = $0 }
    }

    private func orb(_ window: CGSize) -> some View {
        let insets = overlay.safeInsets
        return NikaFloatingOrb(isOff: consent.record?.granted == false, defaultBottom: orbDefaultBottom(window), buttons: orbButtons, slot: orbSlot) {
            VoiceAssistantModel.shared.orbTapped()
        }
        .padding(EdgeInsets(top: insets.top, leading: insets.left, bottom: insets.bottom, trailing: insets.right))
        // В экскурсии шар только показывают: касания уходят экскурсии.
        .allowsHitTesting(!touring)
        .transformPreference(NikaOrbFrameKey.self) { if touring { $0 = nil } }
        .transition(orbTransition(window))
    }

    /// Шар всплывает на своём месте.
    private func orbTransition(_ size: CGSize) -> AnyTransition {
        guard !reduceMotion else { return .opacity }
        let frame = orbFrame ?? CGRect(x: size.width - 76, y: size.height - 170, width: 64, height: 64)
        let anchor = UnitPoint(x: frame.midX / max(size.width, 1), y: frame.midY / max(size.height, 1))
        let pop = Animation.spring(response: 0.42, dampingFraction: 0.7).delay(0.08)
        return .asymmetric(insertion: .scale(scale: 0.3, anchor: anchor).combined(with: .opacity).animation(pop), removal: .opacity)
    }

    /// Рамка Ники: касания, место «Отменить» и хода задач; последняя строка страницы — выше плашки.
    private func framed(_ rect: CGRect?, _ window: CGSize) {
        if size == .orb, rect != nil { orbFrame = rect }
        AssistantOverlay.shared.setOrbRect(rect)
        NikaFrame.shared.set(rect)
        let field = field(window)
        let covers = size == .pill ? rect.flatMap { NikaPlacement.covers($0, in: field) } : nil
        NikaFrame.shared.set(lift: covers ?? 0, pinned: field.pinned.isEmpty ? 0 : covers ?? 0)
        FloatingTabBarState.shared.setNikaTop(covers != nil && field.pinned.isEmpty ? rect?.minY : nil)
    }
}

// MARK: - Подсказка над шаром

/// Первая подсказка: только на «Доме» нового человека, раз за запуск и не больше двух раз. Уходит по крестику, по касанию шара и
/// как только человек взялся за экран, — сама по времени не пропадает.
private struct NikaHint: View {
    let frame: CGRect?
    let window: CGSize
    let allowed: Bool
    /// Шар уже перетаскивали (≥ 0) — подсказка больше не нужна.
    @AppStorage(NikaFloatingOrb.yKey) private var orbY: Double = -1
    @AppStorage("voiceHintShows") private var shows = 0
    @State private var shown = false
    private static var shownThisLaunch = false

    var body: some View {
        ZStack {
            Color.clear.allowsHitTesting(false)
            if shown, allowed, let frame { card(frame) }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: shown)
        .task(id: allowed && orbY < 0) { await run() }
        .onReceive(AssistantOverlay.shared.outside) { shown = false }
    }

    private func card(_ frame: CGRect) -> some View {
        let onLeft = frame.midX < window.width / 2
        let side: Edge.Set = onLeft ? .leading : .trailing
        return NikaHintCard(onLeft: onLeft, tailCenter: frame.width / 2) {
            // × — больше не показывать.
            shows = max(shows, 2)
            shown = false
        }
        .assistantHitArea()
        .frame(maxWidth: max(window.width - 24, 0), alignment: onLeft ? .leading : .trailing)
        .padding(side, onLeft ? frame.minX : window.width - frame.maxX)
        .padding(.bottom, window.height - frame.minY + 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: onLeft ? .bottomLeading : .bottomTrailing)
        .transition(.scale(scale: 0.85, anchor: onLeft ? .bottomLeading : .bottomTrailing).combined(with: .opacity))
    }

    private func run() async {
        guard allowed, orbY < 0 else {
            shown = false
            return
        }
        guard !Self.shownThisLaunch, shows < 2 else { return }
        try? await Task.sleep(for: .milliseconds(1_600))
        guard !Task.isCancelled, !FeatureIntro.presenting else { return }
        Self.shownThisLaunch = true
        shows += 1
        shown = true
    }
}

/// «Нажмите на шар и скажите, что сделать» с крестиком; хвостик внизу смотрит на шар.
private struct NikaHintCard: View {
    let onLeft: Bool
    /// От края карточки до центра шара: хвостик смотрит на шар.
    let tailCenter: CGFloat
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Нажмите на шар и скажите, что сделать").maketFont(16, .heavy, relativeTo: .headline).foregroundStyle(Theme.ink)
            Text("«Хочу ремонт в ванной»").maketFont(15, .medium, relativeTo: .subheadline).foregroundStyle(Theme.muted)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 230, alignment: .leading)
        .padding(EdgeInsets(top: 12, leading: 14, bottom: 13, trailing: 44))
        .overlay(alignment: .topTrailing) {
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.muted)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Закрыть"))
        }
        .background(alignment: onLeft ? .bottomLeading : .bottomTrailing) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(Theme.panel)
                .frame(width: 12, height: 12)
                .rotationEffect(.degrees(45))
                .offset(x: onLeft ? tailCenter - 6 : 6 - tailCenter, y: 6)
        }
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .compositingGroup()
        .shadow(color: Theme.raisedShadowTight, radius: 3, x: 0, y: 2)
        .shadow(color: Theme.raisedShadow, radius: 16, x: 0, y: 10)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Сохранённые разговоры

/// Лист «Разговоры»: новый разговор, продолжить прежний, удалить один или все. Хранятся только на этом iPhone.
struct AssistantConversationsView: View {
    var close: () -> Void
    @ObservedObject private var model = VoiceAssistantModel.shared
    @State private var askDeleteAll = false

    var body: some View {
        NavigationStack {
            MaketList {
                Section {
                    Button {
                        close()
                        model.newConversation()
                    } label: {
                        Label("Новый разговор", systemImage: "plus.bubble.fill").font(.body.weight(.semibold)).foregroundStyle(Theme.assistant)
                    }
                } footer: {
                    Text("Разговоры хранятся только на этом iPhone.")
                }
                if model.conversations.isEmpty {
                    Text("Разговоров пока нет").foregroundStyle(Theme.muted)
                } else {
                    Section {
                        ForEach(model.conversations) { item in
                            NavigationLink {
                                AssistantConversationDetail(id: item.id, close: close)
                            } label: {
                                row(item)
                            }
                        }
                        .onDelete { offsets in
                            for id in offsets.map({ model.conversations[$0].id }) { model.deleteConversation(id) }
                        }
                    }
                }
            }
            .navigationTitle("Разговоры")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть", action: close) }
                ToolbarItem(placement: .destructiveAction) {
                    Button("Удалить все", role: .destructive) { askDeleteAll = true }
                        .tint(Theme.danger)
                        .disabled(model.conversations.isEmpty)
                }
            }
            .confirmationDialog("Удалить все разговоры?", isPresented: $askDeleteAll, titleVisibility: .visible) {
                Button("Удалить все", role: .destructive) { model.removeAllConversations() }
            } message: {
                Text("Разговоры удалятся с этого iPhone. Что помощник запомнил о вас, останется.")
            }
        }
    }

    private func row(_ item: AssistantConversation) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(verbatim: item.title).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                if item.id == model.currentConversation {
                    Text("Сейчас").font(.footnote.weight(.bold)).foregroundStyle(Theme.assistant)
                }
            }
            if let last = item.turns.last(where: { $0.role == "assistant" }) {
                Text(verbatim: last.text).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(2)
            }
            Text(item.updated.formatted(date: .abbreviated, time: .shortened)).font(.footnote).foregroundStyle(Theme.muted)
        }
        .padding(.vertical, 2)
    }
}

/// Один разговор: реплики по порядку, «Продолжить» и «Удалить».
private struct AssistantConversationDetail: View {
    let id: UUID
    var close: () -> Void
    @ObservedObject private var model = VoiceAssistantModel.shared
    @ObservedObject private var memory = AssistantMemory.shared
    @Environment(\.dismiss) private var dismiss
    @State private var askDelete = false

    var body: some View {
        let item = model.conversations.first { $0.id == id }
        ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(Array((item?.turns ?? []).enumerated()), id: \.offset) { _, turn in
                    bubble(turn)
                }
            }
            .padding(16)
        }
        .background(Theme.background)
        .navigationTitle(item?.updated.formatted(date: .abbreviated, time: .shortened) ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button {
                close()
                model.continueConversation(id)
            } label: {
                MaketButtonFace(title: "Продолжить", icon: "bubble.left.fill")
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
        .toolbar {
            ToolbarItem(placement: .destructiveAction) {
                Button(role: .destructive) { askDelete = true } label: { Image(systemName: "trash") }
                    .accessibilityLabel("Удалить разговор")
                    .tint(Theme.danger)
            }
        }
        .confirmationDialog("Удалить разговор?", isPresented: $askDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                model.deleteConversation(id)
                dismiss()
            }
        } message: {
            Text("Разговор удалится с этого iPhone. Что помощник запомнил о вас, останется.")
        }
    }

    private func bubble(_ turn: AssistantTurn) -> some View {
        let mine = turn.role == "user"
        return HStack {
            if mine { Spacer(minLength: 40) }
            VStack(alignment: .leading, spacing: 3) {
                if let photo = turn.photo { NikaTalkPhoto(name: photo, talk: id) }
                if !mine {
                    Text(verbatim: memory.name).font(.footnote.weight(.bold)).foregroundStyle(Theme.assistant)
                }
                Text(verbatim: turn.text).font(.body).foregroundStyle(Theme.ink).textSelection(.enabled)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(mine ? Theme.accentTint : Theme.assistantTint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            if !mine { Spacer(minLength: 40) }
        }
    }
}
