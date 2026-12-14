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

/// Хост SwiftUI в окне помощника: строку состояния и повороты решает экран приложения под ним.
private final class AssistantOverlayHost: UIHostingController<AnyView> {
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

    private var window: AssistantPassthroughWindow?
    private var poll: Task<Void, Never>?

    /// Поставить окно помощника над приложением (RootView при появлении; повторный вызов ничего не ломает).
    func install() {
        #if DEBUG
        if ScreenshotRoute.current != nil { return }
        #endif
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
        window?.hitRects = rects
    }

    /// Строка ввода в панели: клавиатура работает в ключевом окне.
    fileprivate func beginTyping() {
        guard let window, !window.isKeyWindow else { return }
        window.makeKey()
    }

    /// Ввод закончен: ключевым снова становится окно приложения (его листы и выбор контактов открываются у него).
    fileprivate func endTyping() {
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
        let insets = app.safeAreaInsets
        if presents != rootPresents { rootPresents = presents }
        if system != systemSheetShown { systemSheetShown = system }
        if partial != partialSheetShown { partialSheetShown = partial }
        if inline != inlineOrbVisible { inlineOrbVisible = inline }
        if insets != safeInsets { safeInsets = insets }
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

    func add(_ view: UIView) {
        views.removeAll { $0.view == nil || $0.view === view }
        views.append(Weak(view))
    }

    func remove(_ view: UIView) {
        views.removeAll { $0.view == nil || $0.view === view }
    }

    /// Встроенный шар на верхнем экране виден (в окне, не спрятан, на экране).
    func isVisible(in top: UIViewController) -> Bool {
        views.removeAll { $0.view == nil }
        return views.contains { entry in
            guard let view = entry.view, let window = view.window, !(window is AssistantPassthroughWindow),
                  let topView = top.view, view.isDescendant(of: topView) else { return false }
            var alpha: CGFloat = 1
            var current: UIView? = view
            while let v = current {
                if v.isHidden { return false }
                alpha *= v.alpha * CGFloat(v.layer.opacity)
                current = v.superview
            }
            let frame = view.convert(view.bounds, to: window)
            return alpha > 0.05 && frame.width > 1 && window.bounds.intersects(frame)
        }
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

final class AssistantOrbProbeView: UIView {
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { AssistantOrbRegistry.shared.add(self) } else { AssistantOrbRegistry.shared.remove(self) }
    }
}

// MARK: - Содержимое окна

private struct HitRectsKey: PreferenceKey {
    static let defaultValue: [CGRect] = []
    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) { value += nextValue() }
}

private extension View {
    /// Здесь окно помощника ловит касания.
    func assistantHitArea() -> some View {
        background(GeometryReader { geo in Color.clear.preference(key: HitRectsKey.self, value: [geo.frame(in: .global)]) })
    }
}

struct AssistantOverlayRoot: View {
    @ObservedObject private var overlay = AssistantOverlay.shared
    @ObservedObject private var bar = FloatingTabBarState.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("onboardingCompleted") private var onboardingCompleted = false
    @AppStorage("onboardingVersion") private var onboardingVersion = 0
    /// Свои копии флагов шины: громкость микрофона меняется 20 раз в секунду и не должна перерисовывать всё окно.
    @State private var panelOpen = false
    @State private var hideOrb = false
    @State private var touring = false
    @State private var typing = false
    @State private var keyboard: CGFloat = 0

    private var onboarded: Bool { onboardingCompleted && onboardingVersion >= LaunchGateView.onboardingCurrent }

    private var showsPanel: Bool { panelOpen && !overlay.systemSheetShown && !hideOrb }

    private var showsOrb: Bool {
        // Прячется: камера, экскурсия, клавиатура, системное окно и лист, поднятый не во весь экран.
        guard !panelOpen, onboarded, !hideOrb, !touring, !bar.keyboardShown, !overlay.systemSheetShown,
              !overlay.partialSheetShown else { return false }
        // Шар панели вкладок виден — второй не нужен; шар студии виден — тоже.
        let dockedOrb = !overlay.rootPresents && bar.isVisible
        return !dockedOrb && !overlay.inlineOrbVisible
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                Color.clear
                if showsOrb {
                    FloatingAssistantOrb(container: geo.size, insets: overlay.safeInsets)
                        .transition(.scale(scale: 0.5).combined(with: .opacity))
                }
                if showsPanel {
                    // Пишет — панель ниже и стоит над клавиатурой; шапка не уходит под вырез экрана.
                    let lifted = typing && keyboard > 0
                    let room = geo.size.height - (lifted ? keyboard : overlay.safeInsets.bottom) - overlay.safeInsets.top - 12
                    AssistantPanel(height: min(panelHeight(geo.size.height), max(150, room)), bottomInset: lifted ? 0 : overlay.safeInsets.bottom)
                        .assistantHitArea()
                        .padding(.bottom, lifted ? keyboard : 0)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.86), value: showsPanel)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: showsOrb)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.9), value: keyboard)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.9), value: typing)
        .onPreferenceChange(HitRectsKey.self) { rects in
            MainActor.assumeIsolated { AssistantOverlay.shared.setHitRects(rects) }
        }
        // Панель открыта, но её спрятали (камера, системное окно) — помощник не слушает невидимо.
        .onChange(of: panelOpen && !showsPanel) { _, hidden in VoiceAssistantModel.shared.panelHidden(hidden) }
        .onReceive(VoiceAssistantModel.shared.$typing.removeDuplicates()) { typing = $0 }
        .onReceive(AssistantKeyboard.shared.$height.removeDuplicates()) { keyboard = $0 }
        .onReceive(AssistantBus.shared.$assistantOpen.removeDuplicates()) { panelOpen = $0 }
        .onReceive(AssistantBus.shared.$hideFloatingOrb.removeDuplicates()) { hideOrb = $0 }
        .onReceive(HelperCenter.shared.$tourStep.map { $0 != nil }.removeDuplicates()) { touring = $0 }
    }

    /// ~35 % высоты экрана, не меньше 270 и не больше 400 pt (плюс полоска «домой»); с полем ввода — ниже.
    private func panelHeight(_ screen: CGFloat) -> CGFloat {
        typing ? min(max(screen * 0.27, 220), 300) : min(max(screen * 0.35, 270), 400)
    }
}

// MARK: - Плавающий шар

private struct FloatingAssistantOrb: View {
    let container: CGSize
    let insets: UIEdgeInsets
    /// 0 — у левого края, 1 — у правого; высота — доля свободной высоты.
    @AppStorage("assistant.orb.side") private var side = 1.0
    @AppStorage("assistant.orb.y") private var height = 0.72
    @GestureState private var drag: CGSize = .zero
    @State private var dragging = false

    private let size: CGFloat = 62

    var body: some View {
        let base = position(side: side, height: height)
        // 52 pt, как в «Макете»: шар рядом с кнопками действий экрана.
        VoiceOrb(size: 52)
            .frame(width: size, height: size)
            .scaleEffect(dragging ? 1.08 : 1)
            .contentShape(Circle())
            .assistantHitArea()
            .onTapGesture {
                Haptics.tap()
                AssistantBus.shared.listen()
            }
            .gesture(
                DragGesture(minimumDistance: 8, coordinateSpace: .global)
                    .updating($drag) { value, state, _ in state = value.translation }
                    .onChanged { _ in if !dragging { dragging = true } }
                    .onEnded { value in
                        let point = CGPoint(x: base.x + value.translation.width, y: base.y + value.translation.height)
                        dragging = false
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.78)) {
                            side = point.x < container.width / 2 ? 0 : 1
                            height = fraction(point.y)
                        }
                        Haptics.selection()
                    }
            )
            .position(x: base.x + drag.width, y: base.y + drag.height)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(Text("Помощник"))
            .accessibilityHint(Text("Нажмите и скажите, что сделать"))
            .accessibilityAction { AssistantBus.shared.listen() }
    }

    private var top: CGFloat { insets.top + 70 }
    private var bottom: CGFloat { max(container.height - insets.bottom - 96, top + 1) }

    private func position(side: Double, height: Double) -> CGPoint {
        let left = insets.left + 14 + size / 2
        let right = container.width - insets.right - 14 - size / 2
        let x = side < 0.5 ? left : right
        let y = top + (bottom - top) * CGFloat(min(max(height, 0), 1))
        return CGPoint(x: x, y: y)
    }

    private func fraction(_ y: CGFloat) -> Double {
        Double(min(max((y - top) / (bottom - top), 0), 1))
    }
}

// MARK: - Панель разговора

struct AssistantPanel: View {
    var height: CGFloat = 320
    var bottomInset: CGFloat = 0
    @ObservedObject private var model = VoiceAssistantModel.shared
    @ObservedObject private var memory = AssistantMemory.shared
    /// Для «Смотрю на»: верхний экран, комната студии и раздел меняются, пока панель открыта.
    @ObservedObject private var screens = AssistantScreens.shared
    @ObservedObject private var bus = AssistantBus.shared
    @ObservedObject private var helper = HelperCenter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 10) {
            header
            if model.showsPlan {
                // «Поняла так: 1… 2…» с ценой — вместо шара и подписей, пока ждём «Выполнить».
                PanelPlan()
                    .frame(maxHeight: .infinity, alignment: .top)
                    .transition(.opacity)
            } else {
                if !model.typing {
                    PanelOrb()
                        .transition(.opacity.combined(with: .scale(scale: 0.8)))
                }
                PanelCaptions()
                    .frame(maxHeight: .infinity, alignment: .top)
                if !model.memoryOffer.isEmpty, model.confirmQuestion == nil {
                    PanelMemoryOffer()
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            chips
            if model.typing {
                PanelComposer()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 12 + bottomInset)
        .frame(maxWidth: 600)
        .frame(maxWidth: .infinity)
        .frame(height: height + bottomInset)
        .background(background)
        .animation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.86), value: model.phase)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.9), value: model.typing)
        .accessibilityElement(children: .contain)
    }

    private var background: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: Theme.Radius.sheet, bottomLeadingRadius: 0, bottomTrailingRadius: 0,
                                           topTrailingRadius: Theme.Radius.sheet, style: .continuous)
        return shape
            .fill(LinearGradient(colors: [Theme.panel, Theme.assistantTint], startPoint: .top, endPoint: .bottom))
            .overlay(shape.fill(RadialGradient(colors: [OrbPalette.violet.opacity(0.10), .clear], center: .top, startRadius: 10, endRadius: 320)))
            .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 1))
            .shadow(color: OrbPalette.indigo.opacity(0.18), radius: 28, x: 0, y: -6)
            .shadow(color: Color.black.opacity(0.08), radius: 6, x: 0, y: -1)
    }

    // MARK: Шапка: имя, что делает, закрыть

    private var header: some View {
        HStack(spacing: 10) {
            statusMark
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: memory.name)
                    .font(.subheadline.weight(.heavy))
                    .foregroundStyle(Theme.ink)
                Text(status)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(model.phase == .listening ? Theme.danger : Theme.assistant)
                    .contentTransition(.opacity)
                focusLine
            }
            Spacer(minLength: 8)
            // Голос ⇄ текст: шумно или рядом люди — написать; снова голосом — микрофон.
            if model.typing {
                CircleGlassButton("mic.fill", label: "Сказать голосом", size: 36) { model.stopTyping() }
            } else {
                CircleGlassButton("keyboard", label: "Написать", size: 36) { model.startTyping() }
            }
            // Сохранённые разговоры: продолжить, начать новый, удалить.
            CircleGlassButton("clock.arrow.circlepath", label: "Разговоры", size: 36) { model.openConversations() }
            CircleGlassButton("xmark", label: "Закрыть", size: 36) { model.endConversation() }
        }
    }

    /// «Смотрю на: Кухня ×» — на что опирается помощник; крестик — вопрос ко всему приложению.
    @ViewBuilder private var focusLine: some View {
        if let focus = model.focusTitle {
            HStack(spacing: 4) {
                Text("Смотрю на:").foregroundStyle(Theme.muted)
                Text(verbatim: focus).foregroundStyle(Theme.ink).lineLimit(1)
                Button { model.clearFocus() } label: {
                    Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(Theme.muted)
                        .frame(width: 24, height: 20).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Не смотреть на экран"))
            }
            .font(.caption.weight(.medium))
            .accessibilityElement(children: .contain)
        } else if model.focusCleared {
            Text("Без привязки к экрану").font(.caption.weight(.medium)).foregroundStyle(Theme.muted)
        }
    }

    @ViewBuilder private var statusMark: some View {
        switch model.phase {
        case .listening:
            Circle().fill(Theme.danger).frame(width: 9, height: 9)
                .padding(5).background(Theme.danger.opacity(0.15), in: Circle())
                .accessibilityHidden(true)
        case .thinking:
            ProgressView().controlSize(.small).tint(Theme.assistant)
                .accessibilityHidden(true)
        case .speaking, .idle:
            Image(systemName: model.phase == .speaking ? "waveform" : "sparkles")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Theme.assistant)
                .frame(width: 19)
                .accessibilityHidden(true)
        }
    }

    private var status: String {
        switch model.phase {
        case .listening: return (model.confirmQuestion == nil ? "Слушаю…" : "Скажите «да» или «нет»").tr
        case .thinking: return "Думаю…".tr
        case .speaking: return (model.working ? "Делаю…" : "Говорю…").tr
        case .idle:
            if model.confirmQuestion != nil { return (model.typing ? "Напишите «да» или «нет»" : "Да или нет — кнопки ниже").tr }
            if model.offline { return "Без связи — понимаю простые команды".tr }
            if model.noConsent { return "Без согласия — понимаю простые команды".tr }
            if model.needsTopUp { return (model.paidShortfall ? "Не хватает кредитов на это" : "Нужны кредиты — простые команды работают").tr }
            if model.typing { return "Напишите, что сделать".tr }
            return "Коснитесь шара, чтобы сказать".tr
        }
    }

    // MARK: Кнопки под разговором

    @ViewBuilder private var chips: some View {
        // Вопрос «делаем?» — только «Да» и «Не надо»: остальные кнопки вернутся после ответа.
        let asking = model.confirmQuestion != nil
        let showsUndo = model.canUndo && !asking
        let shows3D = model.usedStudio && AssistantBus.shared.studioMode != .inside && !asking
        // Отказали в согласии на обработку нейросетью — передумать можно одной кнопкой (окно согласия). Видна и пока
        // помощник слушает дальше («Слушать дальше после ответа» включено по умолчанию).
        let showsConsent = model.noConsent && (model.phase == .idle || model.phase == .listening) && !asking
        if model.working || asking || showsUndo || shows3D || model.needsSettings || model.needsTopUp || showsConsent {
            HStack(spacing: 10) {
                if model.working {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).tint(Theme.assistant)
                        Text("Делаю…").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background(Theme.panelRaised, in: Capsule())
                }
                if asking, !model.working {
                    if model.showsPlan {
                        let total = AssistantStepPlan.total(model.plan)
                        let run = total > 0 ? String(format: "Выполнить · %@".tr, String(format: "%lld кр.".tr, total)) : "Выполнить".tr
                        chip(run, icon: "checkmark", filled: true) { model.confirmTapped() }
                        chip("Отменить", icon: "xmark", filled: false) { model.declineTapped() }
                    } else {
                        chip("Да, сделать", icon: "checkmark", filled: true) { model.confirmTapped() }
                        chip("Не надо", icon: "xmark", filled: false) { model.declineTapped() }
                    }
                }
                if model.needsSettings {
                    chip("Открыть настройки", icon: "gearshape", filled: true) { model.openSettings() }
                }
                if model.needsTopUp, !model.working {
                    chip("Пополнить баланс", icon: "plus.circle.fill", filled: true) { model.openBilling() }
                }
                if showsConsent, !model.working {
                    chip("Дать согласие", icon: "hand.raised.fill", filled: true) { model.giveConsent() }
                }
                if showsUndo, !model.working {
                    chip("Вернуть", icon: "arrow.uturn.backward", filled: false) { model.undoLast() }
                }
                if shows3D, !model.working {
                    chip("Показать в 3D", icon: "cube", filled: true) { model.showIn3D() }
                }
            }
            .transition(.opacity)
        }
    }

    private func chip(_ title: String, icon: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title.tr, systemImage: icon)
                .font(.subheadline.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(filled ? Theme.onAccent : Theme.inkSecondary)
                .padding(.horizontal, 16)
                .frame(height: 44)
                .background {
                    if filled {
                        Capsule().fill(LinearGradient(colors: [OrbPalette.indigo, OrbPalette.violet], startPoint: .leading, endPoint: .trailing))
                            .shadow(color: OrbPalette.violet.opacity(0.3), radius: 10, y: 5)
                    } else {
                        Capsule().fill(Theme.panelRaised)
                    }
                }
        }
        .buttonStyle(.pressScale)
    }
}

/// «Запомнить это?»: что помощник хочет запомнить о человеке — только после «Да».
private struct PanelMemoryOffer: View {
    @ObservedObject private var model = VoiceAssistantModel.shared

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "brain.head.profile")
                .font(.title3)
                .foregroundStyle(Theme.assistant)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Запомнить это?")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Theme.ink)
                Text(verbatim: model.memoryOffer.joined(separator: "; "))
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 4)
            Button("Не надо") { model.declineMemory() }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.inkSecondary)
                .buttonStyle(.plain)
                .frame(minHeight: 44)
            Button("Да") { model.acceptMemory() }
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 16)
                .frame(minHeight: 36)
                .background(Theme.accentTint, in: Capsule())
                .buttonStyle(.plain)
                .frame(minHeight: 44)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Theme.stroke, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
        )
    }
}

/// План отложенной просьбы: шаги по порядку, у каждого — цена или «бесплатно»; внизу — итог и сколько останется.
private struct PanelPlan: View {
    @ObservedObject private var model = VoiceAssistantModel.shared
    @ObservedObject private var billing = BillingCenter.shared

    var body: some View {
        let steps = model.plan
        let total = AssistantStepPlan.total(steps)
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                Text((HumanVoice.voiceSetting == "male" ? "Понял так:" : "Поняла так:").tr)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.inkSecondary)
                VStack(spacing: 0) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                        row(index + 1, step)
                        if index < steps.count - 1 { Divider().overlay(Theme.hairline) }
                    }
                }
                .padding(.horizontal, 14)
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
                if total > 0 { price(total) }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func row(_ number: Int, _ step: AssistantPlanStep) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(verbatim: "\(number)")
                .font(.footnote.weight(.bold)).monospacedDigit()
                .foregroundStyle(Theme.inkSecondary)
                .frame(width: 26, height: 26)
                .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 1.5))
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: step.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(2)
                if step.byAI {
                    Text("Сделает ИИ")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Theme.assistant)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Theme.assistantTint, in: Capsule())
                }
            }
            Spacer(minLength: 8)
            Text(cost(step))
                .font(.footnote.weight(.bold)).monospacedDigit()
                .foregroundStyle(step.credits.map { $0 > 0 } == true ? Theme.assistant : Theme.muted)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    private func cost(_ step: AssistantPlanStep) -> String {
        switch step.credits {
        case nil: return "бесплатно".tr
        case 0: return "из пакета".tr
        case let n?: return String(format: "%lld кр.".tr, n)
        }
    }

    /// «4 кр. · У вас 38 кр. — останется 34 · Если ИИ не справился — кредиты вернутся сами».
    private func price(_ total: Int) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(String(format: "%lld кр.".tr, total))
                .font(.title3.weight(.heavy)).monospacedDigit()
                .foregroundStyle(Theme.assistant)
            VStack(alignment: .leading, spacing: 2) {
                if let left = AssistantStepPlan.left(balance: billing.me?.credits, steps: model.plan), let balance = billing.me?.credits {
                    Text(String(format: "У вас %@ — останется %@".tr, String(format: "%lld кр.".tr, balance), "\(max(0, left))"))
                        .font(.caption.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
                }
                Text("Если ИИ не справился — кредиты вернутся сами")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.assistantTint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// Большой шар панели: волны идут за голосом человека, пока слушает, и за речью помощника, пока говорит.
/// Касание: слушает — «я договорил»; говорит или думает — перебить и слушать; молчит — слушать.
private struct PanelOrb: View {
    @ObservedObject private var model = VoiceAssistantModel.shared
    @ObservedObject private var bus = AssistantBus.shared
    @ObservedObject private var voice = HumanVoice.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button { model.orbTapped() } label: {
            TimelineView(.animation(minimumInterval: 0.12, paused: model.phase != .thinking || reduceMotion)) { context in
                VoiceOrb(size: 84, listening: active, level: level(context.date))
            }
            .frame(width: 150, height: 104)
            .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .accessibilityLabel(Text(label))
        .accessibilityHint(Text(hint))
    }

    private var active: Bool { model.phase == .listening || model.phase == .thinking || voice.isSpeaking }

    private func level(_ date: Date) -> Double {
        switch model.phase {
        case .listening: return bus.assistantLevel
        case .thinking:
            guard !reduceMotion else { return 0.3 }
            return 0.28 + 0.18 * sin(date.timeIntervalSinceReferenceDate * 3.2)
        default: return voice.level
        }
    }

    private var label: String {
        switch model.phase {
        case .listening: return "Готово".tr
        case .speaking, .thinking: return "Перебить и сказать".tr
        case .idle: return "Говорить".tr
        }
    }

    private var hint: String {
        model.phase == .listening ? "Закончить фразу".tr : "Помощник сразу начнёт слушать".tr
    }
}

/// Подписи: что говорит человек и слова помощника по мере речи.
private struct PanelCaptions: View {
    @ObservedObject private var model = VoiceAssistantModel.shared
    @ObservedObject private var voice = HumanVoice.shared

    var body: some View {
        VStack(spacing: 8) {
            if model.phase == .listening {
                listening
            } else if model.typing, model.transcript.isEmpty, model.problem == nil, voice.caption.isEmpty {
                VStack(spacing: 4) {
                    Text("Напишите — я отвечу голосом и здесь")
                        .font(.system(size: 19, weight: .heavy))
                        .tracking(-0.3)
                        .foregroundStyle(Theme.ink)
                    Text("Например: «сколько я уже потратил на отделку»")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Theme.muted)
                }
            } else {
                if !model.transcript.isEmpty {
                    Text(verbatim: String(format: "«%@»".tr, model.transcript))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(model.phase == .thinking ? 3 : 1)
                        .truncationMode(.head)
                }
                if let problem = model.problem {
                    Text(verbatim: problem)
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(Theme.ink)
                } else if model.phase != .thinking, !voice.caption.isEmpty {
                    spoken
                    if let reason = voice.silentReason { silentNote(reason) }
                }
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .minimumScaleFactor(0.75)
    }

    @ViewBuilder private var listening: some View {
        if model.transcript.isEmpty {
            VStack(spacing: 4) {
                Text("Говорите — я слушаю")
                    .font(.system(size: 21, weight: .heavy))
                    .tracking(-0.4)
                    .foregroundStyle(Theme.ink)
                if !model.heardSomething {
                    Text("Скажите, например: «убери ковёр в спальне»")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Theme.muted)
                }
            }
        } else {
            Text(verbatim: String(format: "«%@»".tr, model.transcript))
                .font(.system(size: 21, weight: .heavy))
                .tracking(-0.4)
                .foregroundStyle(Theme.ink)
                .lineLimit(4)
                .truncationMode(.head)
                .contentTransition(.interpolate)
                .animation(.easeOut(duration: 0.15), value: model.transcript)
                .accessibilityLabel(Text(verbatim: model.transcript))
        }
    }

    /// Ответ (или его конец) пришёл текстом, без голоса: почему — одной строкой, чтобы тишина не казалась поломкой.
    private func silentNote(_ reason: String) -> some View {
        Label {
            Text(verbatim: reason)
        } icon: {
            Image(systemName: "text.bubble").accessibilityHidden(true)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(Theme.muted)
        .lineLimit(2)
    }

    /// Слова помощника: прозвучавшая часть — тёмная, остальное пока прозрачное (строки не прыгают).
    private var spoken: some View {
        let text = voice.caption
        let shown = min(max(voice.revealed, 0), text.count)
        let head = String(text.prefix(shown))
        let tail = String(text.dropFirst(shown))
        return (Text(verbatim: head).foregroundStyle(Theme.ink) + Text(verbatim: tail).foregroundStyle(Theme.ink.opacity(0.12)))
            .font(.system(size: 19, weight: .bold))
            .lineLimit(5)
            .accessibilityLabel(Text(verbatim: text))
    }
}

/// Строка ввода: написать помощнику, когда говорить неудобно. Отправка — кнопка или «Отправить» на клавиатуре;
/// клавиатура остаётся — можно продолжать разговор текстом.
private struct PanelComposer: View {
    @ObservedObject private var model = VoiceAssistantModel.shared
    @State private var text = ""
    @FocusState private var focused: Bool

    private var blank: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        HStack(spacing: 10) {
            TextField("Напишите, что сделать", text: $text)
                .font(.body)
                .focused($focused)
                .submitLabel(.send)
                .onSubmit(send)
                .padding(.horizontal, 16)
                .frame(minHeight: 46)
                .background(Theme.panelRaised, in: Capsule())
                .overlay(Capsule().strokeBorder(focused ? OrbPalette.violet.opacity(0.45) : Theme.hairline, lineWidth: 1))
            Button(action: send) {
                Image(systemName: "arrow.up")
                    .font(.body.weight(.heavy))
                    .foregroundStyle(Theme.onAccent)
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(LinearGradient(colors: [OrbPalette.indigo, OrbPalette.violet], startPoint: .topLeading, endPoint: .bottomTrailing)))
                    .opacity(blank ? 0.4 : 1)
            }
            .buttonStyle(.pressScale)
            .disabled(blank)
            .accessibilityLabel(Text("Отправить"))
        }
        .onAppear {
            AssistantOverlay.shared.beginTyping()
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(120))
                focused = true
            }
        }
        .onDisappear { AssistantOverlay.shared.endTyping() }
    }

    private func send() {
        guard !blank else { return }
        Haptics.tap()
        let said = text
        text = ""
        model.send(typed: said)
        focused = true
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
            List {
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
                    Text("Сейчас").font(.caption2.weight(.bold)).foregroundStyle(Theme.assistant)
                }
            }
            if let last = item.turns.last(where: { $0.role == "assistant" }) {
                Text(verbatim: last.text).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(2)
            }
            Text(item.updated.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(Theme.muted)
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
                Label("Продолжить", systemImage: "mic.fill").font(.body.weight(.bold)).frame(maxWidth: .infinity).padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.assistant)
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
                    Text(verbatim: memory.name).font(.caption.weight(.bold)).foregroundStyle(Theme.assistant)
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
