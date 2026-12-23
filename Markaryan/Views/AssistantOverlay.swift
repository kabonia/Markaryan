import SwiftUI
import UIKit
import Combine

// MARK: - Помощник поверх всего приложения
//
// Своё прозрачное окно над окном приложения (выше листов и полноэкранных окон, ниже строки состояния, клавиатуры и
// системных запросов). Касания ловит только там, где шар или панель, — остальное уходит экранам под ним.
// • Плавающий шар — на любом экране (листы, студия, открытые функции), кроме случаев, когда виден шар панели вкладок
//   или шар студии, экран камеры попросил спрятать его (`AssistantBus.hideFloatingOrb`), открыта клавиатура, поднят
//   лист не во весь экран, идёт онбординг или экскурсия, на экране системный диалог. Шар (52 pt) можно перетащить —
//   место запоминается.
// • Панель разговора — компактная карточка внизу (~35 % высоты, не лист): «Смотрю на: …» с крестиком, большой шар, живая
//   подпись того, что говорит человек, слова помощника по мере речи, план с ценой перед «Выполнить», «Запомнить это?»,
//   кнопки «Вернуть» и «Показать в 3D». Шумно или рядом люди — кнопка с клавиатурой в шапке: вместо шара строка ввода
//   над клавиатурой, помощник отвечает голосом и текстом.

/// Окно помощника: пропускает касания мимо шара и панели.
final class AssistantPassthroughWindow: UIWindow {
    /// Где окно ловит касания (в его координатах).
    var hitRects: [CGRect] = []

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard hitRects.contains(where: { $0.insetBy(dx: -4, dy: -4).contains(point) }) else { return nil }
        return super.hitTest(point, with: event)
    }
}

/// Хост SwiftUI в окне помощника (и в окне сообщений, Core/NoticeWindow.swift): строку состояния и повороты решает экран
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

    /// Пока человек пишет помощнику, ключевое окно — это окно; код приложения, который показывает экран «поверх
    /// ключевого окна», попадёт сюда — показываем у приложения (в окне помощника касания уходят мимо).
    override func present(_ controller: UIViewController, animated: Bool, completion: (() -> Void)? = nil) {
        if let appTop, appTop !== self {
            appTop.present(controller, animated: animated, completion: completion)
        } else {
            super.present(controller, animated: animated, completion: completion)
        }
    }
}

@MainActor final class AssistantOverlay: ObservableObject {
    static let shared = AssistantOverlay()

    /// Над корнем приложения что‑то показано (лист, полноэкранное окно) — шара панели вкладок не видно.
    @Published private(set) var rootPresents = false
    /// Виден шар студии (или другой встроенный шар) на верхнем экране.
    @Published private(set) var inlineOrbVisible = false
    /// Сверху системный диалог, выбор фото, «Поделиться» — помощник не мешает.
    @Published private(set) var systemSheetShown = false
    /// Лист поднят не во весь экран (средняя высота): шар закрыл бы его кнопки — прячется.
    @Published private(set) var partialSheetShown = false
    /// Безопасные отступы окна (панель уходит под полоску «домой», шар не залезает под вырез).
    @Published private(set) var safeInsets = UIEdgeInsets.zero
    /// Место шара Ники на верхнем экране (`NikaOrbSlot`, в координатах окна): шар, пока его не двигали, встаёт сюда.
    @Published private(set) var orbSlot: CGRect?
    /// Закреплённые внизу кнопки верхнего экрана (`nikaOrbAvoids`, в координатах окна): шар встаёт над ними (OrbPlacement).
    @Published private(set) var orbAvoid: [CGRect] = []
    /// Открыта вкладка «Дом» — только там первая подсказка над шаром.
    @Published private(set) var onHomeTab = false

    /// Где окно ловит касания: панель разговора и шар.
    private var panelRects: [CGRect] = []
    private var orbRect: CGRect?
    /// Где сейчас шар (координаты окна); nil — его нет: плашка «Отменить» встаёт над ним.
    var orbFrame: CGRect? { orbRect }

    private var window: AssistantPassthroughWindow?
    private var poll: Task<Void, Never>?

    /// Поставить окно помощника над приложением (RootView при появлении; повторный вызов ничего не ломает).
    func install() {
        #if DEBUG
        if ScreenshotRoute.current != nil { return }
        #endif
        // Модель помощника (звук, сеть, история разговоров) — не на первом кадре, а чуть позже, когда главная уже на экране.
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
        let root = AssistantOverlayRoot()
            .tint(Theme.accent)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        let host = AssistantOverlayHost(rootView: AnyView(root))
        host.view.backgroundColor = .clear
        window.rootViewController = host
        window.isHidden = false
        self.window = window
        startPolling()
    }

    fileprivate func setHitRects(_ rects: [CGRect]) {
        panelRects = rects
        window?.hitRects = panelRects + (orbRect.map { [$0] } ?? [])
    }

    /// Шар Ники: окно ловит касания только по нему (nil — шара нет или его нельзя нажать).
    fileprivate func setOrbRect(_ rect: CGRect?) {
        orbRect = rect
        window?.hitRects = panelRects + (rect.map { [$0] } ?? [])
    }

    /// Строка ввода в панели: клавиатура работает в ключевом окне.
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

    /// Верхний экран приложения (не окна помощника).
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

    private func refresh() {
        if let window, window.windowScene == nil { self.window = nil; install(); return }
        guard let app = appWindow(), let root = app.rootViewController else { return }
        var top = root
        while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }
        let presents = top !== root
        let system = Self.isSystemSheet(top)
        let partial = presents && Self.isPartialSheet(top)
        let inline = AssistantOrbRegistry.shared.isVisible(in: top)
        let slot = AssistantOrbRegistry.shared.slotFrame(in: top)
        let insets = app.safeAreaInsets
        if presents != rootPresents { rootPresents = presents }
        if system != systemSheetShown { systemSheetShown = system }
        if partial != partialSheetShown { partialSheetShown = partial }
        if inline != inlineOrbVisible { inlineOrbVisible = inline }
        if insets != safeInsets { safeInsets = insets }
        if Self.differs(slot, orbSlot) { orbSlot = slot }
        let avoid = AssistantOrbRegistry.shared.avoidFrames(in: top, window: app.bounds, bottomInset: insets.bottom)
        if avoid != orbAvoid { orbAvoid = avoid }
        let home = HelperCenter.shared.store?.tab == 0
        if home != onHomeTab { onHomeTab = home }
        TaskCenter.shared.dropSeen()
    }

    private static func differs(_ a: CGRect?, _ b: CGRect?) -> Bool {
        switch (a, b) {
        case let (a?, b?): return abs(a.midX - b.midX) > 0.5 || abs(a.midY - b.midY) > 0.5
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

    /// Системные окна поверх приложения: помощник их не закрывает.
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

// MARK: - Клавиатура над окном помощника: панель с полем ввода поднимается над ней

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
    }
}

// MARK: - Встроенные шары (студия): пока такой шар виден, плавающий не нужен

@MainActor final class AssistantOrbRegistry {
    static let shared = AssistantOrbRegistry()
    private final class Weak { weak var view: UIView?; init(_ view: UIView) { self.view = view } }
    private var views: [Weak] = []
    private var slots: [Weak] = []
    private var avoids: [Weak] = []

    func add(_ view: UIView) {
        remove(view)
        if view is NikaOrbSlotView {
            slots.append(Weak(view))
        } else if view is NikaOrbAvoidView {
            avoids.append(Weak(view))
        } else {
            views.append(Weak(view))
        }
    }

    func remove(_ view: UIView) {
        views.removeAll { $0.view == nil || $0.view === view }
        slots.removeAll { $0.view == nil || $0.view === view }
        avoids.removeAll { $0.view == nil || $0.view === view }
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

/// Место шара Ники в нижнем ряду кнопок экрана: пустое, 54 pt. Шар Ники, пока его не двигали, встаёт сюда — рядом
/// с кнопками действий, а не на них. Сам шар один — в окне помощника, на всех экранах.
struct NikaOrbSlot: View {
    var body: some View {
        Color.clear
            .frame(width: 54, height: 54)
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
    /// Здесь окно помощника ловит касания.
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
    /// Шар Ники уже перетаскивали (≥ 0) — первая подсказка над ним больше не нужна.
    @AppStorage(NikaFloatingOrb.yKey) private var orbY: Double = -1
    /// Сколько раз уже показали подсказку над шаром (всего не больше двух).
    @AppStorage("voiceHintShows") private var hintShows = 0
    /// Свои копии флагов шины: громкость микрофона меняется 20 раз в секунду и не должна перерисовывать всё окно.
    @State private var panelOpen = false
    @State private var hideOrb = false
    @State private var tourStep: Int?
    @State private var typing = false
    @State private var keyboard: CGFloat = 0
    /// Голосовой режим — звонок: панель внизу без затемнения.
    @State private var inCall = false
    /// Где шар Ники сейчас (зона нажатия, координаты окна) — над ним подсказка.
    @State private var orbFrame: CGRect?
    /// Где шар стоял в последний раз — оттуда он всплывает, когда лист закрыли.
    @State private var lastOrbFrame: CGRect?
    @State private var showsHint = false
    /// Перелёт шара в шапку листа: новый номер после каждого закрытия — шар не летит обратно, а всплывает на месте.
    @Namespace private var orbSpace
    @State private var flightID = UUID()

    /// Подсказка над шаром — не чаще раза за запуск.
    private static var hintShownThisLaunch = false

    private var onboarded: Bool { onboardingCompleted && onboardingVersion >= LaunchGateView.onboardingCurrent }

    private var showsPanel: Bool { panelOpen && !overlay.systemSheetShown && !hideOrb }

    private var touring: Bool { tourStep != nil }

    /// Экскурсия на шаге «Голосовой помощник»: шар виден в её вырезе, но не нажимается.
    private var tourOnOrb: Bool {
        guard let step = tourStep, step >= 0 else { return false }
        let tour = HelperCenter.shared.tour
        guard step < tour.count, case .search = tour[step].place else { return false }
        return true
    }

    private var showsOrb: Bool {
        // Прячется: камера, экскурсия, клавиатура, системное окно и лист, поднятый не во весь экран.
        guard !panelOpen, onboarded, !hideOrb, !touring || tourOnOrb, !bar.keyboardShown, !overlay.systemSheetShown,
              !overlay.partialSheetShown else { return false }
        // Встроенный шар (студия) виден — второй не нужен.
        return !overlay.inlineOrbVisible
    }

    /// Вкладки на экране: корень вкладки, панель не спрятана.
    private var tabsShown: Bool { !overlay.rootPresents && bar.isVisible }

    /// От низа безопасной зоны до шара, пока его не двигали: место, которое экран оставил шару (`NikaOrbSlot`),
    /// иначе — над панелью вкладок и 16 на экранах без вкладок (iPad — над системной полосой вкладок).
    private func orbDefaultBottom(_ window: CGSize) -> CGFloat {
        if let slot = overlay.orbSlot {
            return max(window.height - overlay.safeInsets.bottom - slot.midY - NikaFloatingOrb.touch / 2, 0)
        }
        if !tabsShown { return 16 }
        if sizeClass != .regular { return FloatingTabBar.nikaOrbBottom }
        if #available(iOS 18.0, *) { return 24 }
        return 64
    }

    /// Закреплённые кнопки в координатах шара (его экран — без системных полей).
    private var orbButtons: [CGRect] {
        overlay.orbAvoid.map { $0.offsetBy(dx: -overlay.safeInsets.left, dy: -overlay.safeInsets.top) }
    }

    private var orbSlot: CGRect? { overlay.orbSlot?.offsetBy(dx: -overlay.safeInsets.left, dy: -overlay.safeInsets.top) }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                Color.clear
                if showsOrb {
                    let insets = overlay.safeInsets
                    NikaFloatingOrb(isOff: consent.record?.granted == false, defaultBottom: orbDefaultBottom(geo.size),
                                    buttons: orbButtons, slot: orbSlot, onDragStart: dismissHint) {
                        dismissHint()
                        // Как в макете: касание — лист «Чем помочь?»; голос включает фиолетовый микрофон в листе.
                        VoiceAssistantModel.shared.openSheet()
                    }
                    .padding(EdgeInsets(top: insets.top, leading: insets.left, bottom: insets.bottom, trailing: insets.right))
                    // В экскурсии шар только показывают: касания уходят экскурсии.
                    .allowsHitTesting(!touring)
                    .transformPreference(NikaOrbFrameKey.self) { if touring { $0 = nil } }
                    .transition(orbTransition(geo.size))
                }
                hintBubble(geo.size)
                if showsPanel {
                    // Под листом — затемнение экрана, с которого позвали Нику; касание закрывает лист. В звонке затемнения
                    // нет: панель внизу, как у первой Ники, — что Ника открывает, видно над ней, и экран нажимается.
                    if !inCall {
                        NikaInk.scrim
                            .contentShape(Rectangle())
                            .onTapGesture { VoiceAssistantModel.shared.scrimTapped() }
                            .assistantHitArea()
                            .accessibilityHidden(true)
                            .transition(.opacity)
                    }
                    // Лист висит отдельно: 8 от краёв и от низа (пишет — 8 над клавиатурой); во весь рост — сразу под
                    // строкой состояния.
                    let bottom = (typing && keyboard > 0 ? keyboard : 0) + 8
                    let full = geo.size.height - overlay.safeInsets.top - 8 - bottom
                    // Лист поднимается над экраном, а шар в это время перелетает в его шапку (`nikaFlight`).
                    NikaSheet(maxHeight: max(220, full))
                        .padding(.horizontal, 8)
                        .padding(.bottom, bottom)
                        .transition(reduceMotion ? .opacity
                                    : .offset(y: 40).combined(with: .scale(scale: 0.97, anchor: .bottom)).combined(with: .opacity))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .environment(\.nikaOrbFlight, NikaOrbFlight(space: orbSpace, id: flightID))
        .animation(MaketMotion.resolved(showsPanel ? Self.sheetIn : MaketMotion.sheetOut, reduceMotion: reduceMotion), value: showsPanel)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: showsOrb)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.9), value: keyboard)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.9), value: typing)
        .onPreferenceChange(HitRectsKey.self) { rects in
            MainActor.assumeIsolated { AssistantOverlay.shared.setHitRects(rects) }
        }
        .onPreferenceChange(NikaOrbFrameKey.self) { rect in
            MainActor.assumeIsolated {
                orbFrame = rect
                if let rect { lastOrbFrame = rect }
                AssistantOverlay.shared.setOrbRect(rect)
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.78), value: showsHint)
        .task(id: hintAllowed) { await runHint() }
        // Панель открыта, но её спрятали (камера, системное окно) — помощник не слушает невидимо.
        .onChange(of: panelOpen && !showsPanel) { _, hidden in VoiceAssistantModel.shared.panelHidden(hidden) }
        .onReceive(AssistantBus.shared.$assistantTyping.removeDuplicates()) { typing = $0 }
        .onReceive(AssistantKeyboard.shared.$height.removeDuplicates()) { keyboard = $0 }
        .onReceive(AssistantBus.shared.$assistantOpen.removeDuplicates()) { open in
            // Подписка повторяется при каждой перерисовке и сразу отдаёт текущее значение: новый `flightID` — только
            // когда лист действительно закрыли (было открыто → закрыто), иначе перерисовка зацикливается.
            let wasOpen = panelOpen
            panelOpen = open
            // Закрыли — шар на экране всплывает на месте, а не летит из шапки обратно.
            if wasOpen && !open { flightID = UUID() }
        }
        .onReceive(AssistantBus.shared.$hideFloatingOrb.removeDuplicates()) { hideOrb = $0 }
        .onReceive(HelperCenter.shared.$tourStep.removeDuplicates()) { tourStep = $0 }
        .onReceive(AssistantBus.shared.$assistantCall.removeDuplicates()) { inCall = $0 }
    }

    /// Шар перелетает в шапку листа за 0,56 с.
    private static let sheetIn = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.56)

    /// Шар уходит в лист (перелёт делает `nikaFlight`) и всплывает на своём месте, когда лист закрыли.
    private func orbTransition(_ size: CGSize) -> AnyTransition {
        guard !reduceMotion else { return .opacity }
        let frame = lastOrbFrame ?? CGRect(x: size.width - 72, y: size.height - 160, width: 60, height: 60)
        let anchor = UnitPoint(x: frame.midX / max(size.width, 1), y: frame.midY / max(size.height, 1))
        return .asymmetric(
            insertion: .scale(scale: 0.3, anchor: anchor).combined(with: .opacity)
                .animation(.spring(response: 0.42, dampingFraction: 0.62).delay(0.12)),
            removal: .opacity)
    }

    // MARK: Первая подсказка над шаром

    /// «Скажите Нике: «Хочу ремонт в ванной»» над шаром, хвостиком к нему; касание или × прячет.
    @ViewBuilder private func hintBubble(_ size: CGSize) -> some View {
        if showsHint, showsOrb, !touring, let frame = orbFrame {
            let onLeft = frame.midX < size.width / 2
            NikaHintCard(onLeft: onLeft, tailCenter: frame.width / 2) {
                // × — больше не показывать.
                hintShows = max(hintShows, 2)
                dismissHint()
            }
                .onTapGesture { dismissHint() }
                .assistantHitArea()
                .frame(maxWidth: max(size.width - 24, 0), alignment: onLeft ? .leading : .trailing)
                .padding(onLeft ? .leading : .trailing, onLeft ? frame.minX : size.width - frame.maxX)
                .padding(.bottom, size.height - frame.minY + 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: onLeft ? .bottomLeading : .bottomTrailing)
                .transition(.scale(scale: 0.85, anchor: onLeft ? .bottomLeading : .bottomTrailing).combined(with: .opacity))
        }
    }

    /// Только на «Доме» нового человека, пока шар стоит на месте по умолчанию: после первого перетаскивания — больше никогда.
    private var hintAllowed: Bool {
        showsOrb && !touring && tabsShown && overlay.onHomeTab && orbY < 0
    }

    private func runHint() async {
        guard hintAllowed else {
            dismissHint()
            return
        }
        guard !Self.hintShownThisLaunch, hintShows < 2 else { return }
        try? await Task.sleep(nanoseconds: 1_600_000_000)
        guard !Task.isCancelled, hintAllowed, !FeatureIntro.presenting else { return }
        Self.hintShownThisLaunch = true
        hintShows += 1
        showsHint = true
        try? await Task.sleep(nanoseconds: 7_000_000_000)
        guard !Task.isCancelled else { return }
        dismissHint()
    }

    private func dismissHint() {
        guard showsHint else { return }
        showsHint = false
    }

}

// MARK: - Подсказка над шаром

/// Белая карточка «Скажите Нике: «Хочу ремонт в ванной»» с крестиком; хвостик внизу смотрит на шар (у его края).
private struct NikaHintCard: View {
    let onLeft: Bool
    /// От края карточки до центра шара: хвостик смотрит на шар.
    let tailCenter: CGFloat
    let close: () -> Void
    @ObservedObject private var memory = AssistantMemory.shared
    @AppStorage(HumanVoice.voiceKey) private var voiceGender = "female"

    /// «Скажите Нике:» / «Скажите Максу:»; своё имя не склоняем — «Скажите помощнику:».
    private var sayTo: String {
        switch AssistantNameForm.of(customName: memory.customName, voice: voiceGender) {
        case .nika: return "Скажите Нике:".tr
        case .max: return "Скажите Максу:".tr
        case .custom: return "Скажите помощнику:".tr
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: sayTo)
            Text("«Хочу ремонт в ванной»").fontWeight(.semibold)
        }
        .font(.system(size: 14))
        .lineSpacing(2)
        .foregroundStyle(Theme.ink)
        .fixedSize()
        .padding(EdgeInsets(top: 10, leading: 13, bottom: 11, trailing: 34))
        .overlay(alignment: .topTrailing) {
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(NikaInk.text3)
                    .frame(width: 20, height: 20)
                    .quietPlate()
                    .frame(width: 36, height: 36)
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
        .glassPanel(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .compositingGroup()
        .shadow(color: Theme.raisedShadowTight, radius: 3, x: 0, y: 2)
        .shadow(color: Theme.raisedShadow, radius: 16, x: 0, y: 10)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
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
                        model.newConversation()
                        close()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { model.listen() }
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
                model.continueConversation(id)
                close()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { model.listen() }
            } label: {
                MaketButtonFace(title: "Продолжить", icon: "mic.fill")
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
