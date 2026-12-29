import SwiftUI
import UIKit
import Vision

// MARK: - Помощь показывает пальцем
//
// Спросили «как?» — на настоящем экране светится нужная кнопка, нажали её — светится следующая. Экран под подсказкой живой:
// касания уходят ему, подсказка ловит только свою карточку. Какая кнопка сейчас — `FingerPath`; где она стоит — говорят сами кнопки
// приложения (`fingerSpot`), а если кнопка о себе не говорит — находим её надпись на экране, на телефоне.

@MainActor final class FingerCenter: ObservableObject {
    static let shared = FingerCenter()

    @Published private(set) var route: FingerPath.Route?
    @Published private(set) var hint = FingerPath.Hint.lost
    /// Рамка кнопки в координатах окна; nil — подсвечивать нечего.
    @Published private(set) var spot: CGRect?

    private final class Weak { weak var view: FingerProbeView?; init(_ view: FingerProbeView) { self.view = view } }
    private var probes: [Weak] = []
    private var poll: Task<Void, Never>?
    private var reached = 0
    private var lostSince: Date?
    /// Надпись, найденная на снимке экрана: у этой кнопки своей метки нет.
    private var read: (step: Int, rect: CGRect, at: Date)?
    private var reading = false

    // MARK: Начать и закончить

    /// false — сейчас нельзя (идёт скан, форма не сохранена) или дороги нет.
    @discardableResult func start(_ place: AppPlace) async -> Bool {
        guard let route = FingerPath.route(to: place, fresh: HelperCenter.shared.store?.isFreshStart == true), !AppNavigator.shared.busy else { return false }
        // С вложенного экрана до вкладок не дотянуться: возвращаемся к началу своей вкладки.
        if !atTab {
            guard await AppNavigator.shared.closeWindows() else { return false }
            AppNavigator.shared.go(.tab(AppNavigator.shared.page == .profile ? .home : AppNavigator.shared.page))
        }
        reached = 0
        lostSince = nil
        read = nil
        FingerSwitch.shared.on = true
        self.route = route
        hint = .press(0)
        spot = nil
        run()
        return true
    }

    func stop() {
        poll?.cancel()
        poll = nil
        route = nil
        spot = nil
        FingerSwitch.shared.on = false
    }

    /// «Открыть сразу»: надоело нажимать самому.
    func jump() {
        guard let place = route?.place else { return }
        stop()
        AppNavigator.shared.go(place)
    }

    private var atTab: Bool {
        guard case .tab? = NikaDoor.shared.here else { return false }
        return FloatingTabBarState.shared.isVisible
    }

    func add(_ view: FingerProbeView) {
        probes.removeAll { $0.view == nil || $0.view === view }
        probes.append(Weak(view))
    }

    // MARK: Что светится

    private func run() {
        poll?.cancel()
        poll = Task { [weak self] in
            while !Task.isCancelled {
                self?.look()
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    private func look() {
        guard let route, let top = AssistantOverlay.shared.appTopController(), let window = top.view.window else { return }
        let found = frames(route, in: top, window: window)
        let next = FingerPath.hint(route, seen: found.mapValues { side($0, in: window) }, here: NikaDoor.shared.here?.key, tabsShown: tabs, reached: reached)
        switch next {
        case .done: finish(); return
        case .press(let step):
            reached = max(reached, step)
            lostSince = nil
            show(step == 0 ? tab(route, in: window.bounds.size) : found[step])
            // Кнопку нашли по надписи: перечитываем, пока светится, — страницу могли прокрутить.
            if read?.step == step { readScreen(step, route, window) }
        case .scroll(let step, _):
            lostSince = nil
            show(nil)
            readScreen(step, route, window)
        case .lost:
            // Экран ещё открывается — не пугаем сразу.
            let since = lostSince ?? Date()
            lostSince = since
            readScreen(nil, route, window)
            guard Date().timeIntervalSince(since) > 1.2 else { return }
            show(nil)
        }
        if hint != next { hint = next; announce(next, route) }
    }

    private var tabs: Bool { !AssistantOverlay.shared.rootPresents && FloatingTabBarState.shared.isVisible }

    private func show(_ rect: CGRect?) {
        let rect = rect?.integral
        if rect != spot { spot = rect }
    }

    private func finish() {
        show(nil)
        hint = .done
        poll?.cancel()
        Haptics.success()
        poll = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    /// Кнопки шагов на верхнем экране — и за его краем: туда просим листать.
    private func frames(_ route: FingerPath.Route, in top: UIViewController, window: UIWindow) -> [Int: CGRect] {
        probes.removeAll { $0.view == nil }
        var out: [Int: CGRect] = [:]
        for (index, step) in route.steps.enumerated() {
            guard case .button(let names) = step else { continue }
            let wanted = Set(names.map(\.tr))
            for probe in probes {
                guard let view = probe.view, wanted.contains(view.title), view.window === window, view.isDescendant(of: top.view), view.bounds.width > 1 else { continue }
                let frame = view.convert(view.bounds, to: window)
                // Одинаковых надписей может быть несколько: видимая важнее.
                if out[index].map({ side($0, in: window) == .inside }) != true { out[index] = frame }
            }
            if out[index] == nil, let read, read.step == index, Date().timeIntervalSince(read.at) < 2.4 { out[index] = read.rect }
        }
        return out
    }

    private func side(_ frame: CGRect, in window: UIWindow) -> FingerPath.Seen {
        let bottom = tabs ? FloatingTabBarState.shared.barTop ?? window.bounds.maxY : window.bounds.maxY - window.safeAreaInsets.bottom
        if frame.midY > bottom - 8 { return .below }
        return frame.midY < window.safeAreaInsets.top + 8 ? .above : .inside
    }

    private func tab(_ route: FingerPath.Route, in size: CGSize) -> CGRect? {
        guard case .tab(let tab)? = route.steps.first else { return nil }
        if let frame = HelperCenter.shared.tourFrames[.tab(tab.rawValue)], frame.width > 1 { return frame }
        guard AppNavigator.shared.compact, let center = FloatingTabBar.tabCenter(tab.rawValue, in: size) else { return nil }
        return CGRect(x: center.x - 34, y: center.y - 28, width: 68, height: 56)
    }

    /// Метки у кнопки нет — ищем её надпись на снимке экрана (на телефоне, 0,2–0,4 с, не чаще раза в секунду).
    private func readScreen(_ step: Int?, _ route: FingerPath.Route, _ window: UIWindow) {
        if let read, Date().timeIntervalSince(read.at) < 1 { return }
        guard !reading, UIApplication.shared.applicationState == .active else { return }
        reading = true
        let steps = route.steps.enumerated().compactMap { index, step -> (Int, [String])? in
            guard case .button(let names) = step else { return nil }
            return (index, names.map { FingerWords.plain($0.tr) })
        }
        let size = window.bounds.size, format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        let shot = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: false) }
        let box = HouseBuildBox(value: shot)
        Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) { FingerWords.find(steps, on: box.value, size: size) }.value
            guard let self else { return }
            self.reading = false
            guard self.route == route else { return }
            self.read = found.map { ($0.step, $0.rect.insetBy(dx: -12, dy: -12), Date()) } ?? (-1, .zero, Date())
        }
    }

    private func announce(_ hint: FingerPath.Hint, _ route: FingerPath.Route) {
        guard UIAccessibility.isVoiceOverRunning else { return }
        UIAccessibility.post(notification: .announcement, argument: FingerWords.line(hint, route))
    }
}

/// Включена ли подсказка: метки на кнопках ставятся только на это время, остальное приложение о ней не знает.
@MainActor final class FingerSwitch: ObservableObject {
    static let shared = FingerSwitch()
    @Published fileprivate(set) var on = false
}

enum FingerWords {
    /// Строка карточки: что нажать сейчас.
    @MainActor static func line(_ hint: FingerPath.Hint, _ route: FingerPath.Route) -> String {
        func name(_ index: Int) -> String {
            switch route.steps[index] {
            case .tab(let tab): return tab.name
            case .button(let names): return names[0].tr
            }
        }
        switch hint {
        case .press(0): return String(format: (AppNavigator.shared.compact ? "Нажмите «%@» внизу" : "Нажмите «%@»").tr, name(0))
        case .press(let step): return String(format: "Нажмите «%@»".tr, name(step))
        case .scroll(let step, let up): return String(format: (up ? "Листайте вверх: там «%@»" : "Листайте вниз: там «%@»").tr, name(step))
        case .lost: return "Этой кнопки здесь нет. Вернитесь назад или откройте сразу.".tr
        case .done: return "Вы на месте".tr
        }
    }

    nonisolated static func plain(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "ё", with: "е").filter { $0.isLetter || $0.isNumber || $0 == " " }.trimmingCharacters(in: .whitespaces)
    }

    /// Надпись самого дальнего шага, которую видно на снимке.
    nonisolated static func find(_ steps: [(Int, [String])], on image: UIImage, size: CGSize) -> (step: Int, rect: CGRect)? {
        guard let picture = image.cgImage else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["ru-RU", "en-US", "es-ES", "zh-Hans"]
        try? VNImageRequestHandler(cgImage: picture, options: [:]).perform([request])
        let lines = (request.results ?? []).compactMap { line in line.topCandidates(1).first.map { (plain($0.string), line.boundingBox) } }
        for (step, names) in steps.reversed() {
            guard let line = lines.first(where: { names.contains($0.0) }) else { continue }
            let box = line.1
            return (step, CGRect(x: box.minX * size.width, y: (1 - box.maxY) * size.height, width: box.width * size.width, height: box.height * size.height))
        }
        return nil
    }
}

// MARK: - Метка кнопки

final class FingerProbeView: UIView {
    var title = ""

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { FingerCenter.shared.add(self) }
    }
}

private struct FingerProbe: UIViewRepresentable {
    let title: String

    func makeUIView(context: Context) -> FingerProbeView {
        let view = FingerProbeView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: FingerProbeView, context: Context) { view.title = title }
}

private struct FingerSpot: ViewModifier {
    let title: String
    @ObservedObject private var finger = FingerSwitch.shared

    func body(content: Content) -> some View {
        content.background { if finger.on { FingerProbe(title: title.tr).accessibilityHidden(true) } }
    }
}

extension View {
    /// Кнопка говорит, где она стоит, пока помощь показывает пальцем. `title` — её надпись (русский ключ или готовая).
    func fingerSpot(_ title: String) -> some View { modifier(FingerSpot(title: title)) }
}

// MARK: - Подсветка и карточка (окно Ники)

struct FingerTourOverlay: View {
    @ObservedObject private var finger = FingerCenter.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        if let route = finger.route {
            GeometryReader { geo in
                ZStack {
                    scrim(finger.spot)
                    if let spot = finger.spot { ring(spot) }
                    card(route, in: geo.size)
                }
                .animation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.85), value: finger.spot)
            }
            .ignoresSafeArea()
            .transition(.opacity)
            .onAppear { if !reduceMotion { withAnimation(.easeInOut(duration: 1).repeatForever(autoreverses: true)) { pulse = true } } }
            .onDisappear { pulse = false }
        }
    }

    /// Всё чуть темнее, кнопка — нет. Касаний не ловит: нажимают настоящую кнопку.
    @ViewBuilder private func scrim(_ spot: CGRect?) -> some View {
        if let spot {
            Rectangle().fill(Color.black.opacity(0.34))
                .mask {
                    ZStack {
                        Rectangle()
                        hole(spot).blendMode(.destinationOut)
                    }
                    .compositingGroup()
                }
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    private func hole(_ spot: CGRect) -> some View {
        RoundedRectangle(cornerRadius: min(24, spot.height / 2 + 5), style: .continuous).frame(width: spot.width + 10, height: spot.height + 10).position(x: spot.midX, y: spot.midY)
    }

    private func ring(_ spot: CGRect) -> some View {
        let shape = RoundedRectangle(cornerRadius: min(24, spot.height / 2 + 5), style: .continuous)
        return shape.strokeBorder(Theme.fill, lineWidth: 4)
            .shadow(color: Theme.fill.opacity(pulse ? 0.9 : 0.2), radius: pulse ? 16 : 4)
            .frame(width: spot.width + 10, height: spot.height + 10)
            .position(x: spot.midX, y: spot.midY)
            .allowsHitTesting(false).accessibilityHidden(true)
    }

    /// Карточка — в другой половине экрана, чем кнопка.
    private func card(_ route: FingerPath.Route, in size: CGSize) -> some View {
        let low = (finger.spot?.midY ?? 0) < size.height / 2, insets = AssistantOverlay.shared.safeInsets
        return HStack(spacing: 12) {
            Image(systemName: finger.hint == .done ? "checkmark.circle.fill" : "hand.tap.fill").font(.title2.weight(.semibold))
                .foregroundStyle(finger.hint == .done ? Theme.success : Theme.accent).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: FingerWords.line(finger.hint, route)).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                if finger.hint != .done {
                    Button { Haptics.tap(); finger.jump() } label: {
                        Text("Открыть сразу").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if finger.hint != .done { CircleGlassButton("xmark", label: "Закрыть") { finger.stop() } }
        }
        .padding(.leading, 16).padding(.trailing, 10).padding(.top, 14).padding(.bottom, finger.hint == .done ? 14 : 4)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .shadow(color: Theme.raisedShadow, radius: 18, y: 10)
        .assistantHitArea()
        .frame(maxWidth: 520)
        .padding(.horizontal, 16)
        .padding(.top, insets.top + 8)
        .padding(.bottom, insets.bottom + (FloatingTabBarState.shared.isVisible ? FloatingTabBar.height + FloatingTabBar.bottomPadding + 8 : 16))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: low ? .bottom : .top)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}
