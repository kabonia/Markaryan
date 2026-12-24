import SwiftUI
import UIKit

// MARK: - Окно сообщений: ошибка и «Удалено · Отменить» видны поверх любого экрана и листа
//
// Наложение на корень приложения закрывают студия, прогулка и любой лист: рендер в студии не получился, а сообщение —
// под студией. Поэтому у сообщений своё окно: над приложением и шаром Ники (normal+50), под согласием на ИИ (normal+100).
// Касания мимо плашек проходят к экрану под ними; лист из сообщения («Пополнить») открывается у верхнего экрана приложения.
//
// Включает корень (RootView): при появлении и при возвращении в приложение. Второго места для сообщений на корне нет.

@MainActor final class NoticeWindow {
    static let shared = NoticeWindow()
    private var window: AssistantPassthroughWindow?

    /// Повторный вызов ничего не ломает; сцена сменилась — окно переезжает.
    func install() {
        guard !ScreenshotMode.active, let app = AssistantOverlay.shared.appTopController()?.view.window, let scene = app.windowScene else { return }
        if let window, window.windowScene === scene { window.isHidden = false; return }
        window?.isHidden = true
        let window = AssistantPassthroughWindow(windowScene: scene)
        window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 60)
        window.backgroundColor = .clear
        window.overrideUserInterfaceStyle = AppearanceCenter.shared.interfaceStyle
        let root = NoticeHost().environmentObject(AppStore.main()).tint(Theme.accent).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        // Тот же хост, что у помощника: строка состояния и повороты — как у экрана под ним, листы — поверх приложения.
        let host = AssistantOverlayHost(rootView: AnyView(root))
        host.view.backgroundColor = .clear
        window.rootViewController = host
        window.isHidden = false
        self.window = window
    }

    fileprivate func setHitRects(_ rects: [CGRect]) { window?.hitRects = rects }
}

/// Сообщение сверху, плашка снизу — над вкладками, закреплённой кнопкой и шаром.
private struct NoticeHost: View {
    @ObservedObject private var undo = UndoCenter.shared
    @ObservedObject private var helper = HelperCenter.shared
    @ObservedObject private var bar = FloatingTabBarState.shared
    @ObservedObject private var overlay = AssistantOverlay.shared
    /// Шар стал плашкой, её переставили — «Отменить» переезжает следом.
    @ObservedObject private var nika = NikaFrame.shared
    @ObservedObject private var keyboard = AssistantKeyboard.shared
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let toastHeight: CGFloat = 60

    var body: some View {
        GeometryReader { geo in
            Color.clear
                .overlay(alignment: .top) {
                    HelperNoticeBanner().readableWidth().hitArea(helper.notices.current != nil).padding(.top, 4)
                }
                .overlay(alignment: .bottom) {
                    if let toast = undo.current {
                        AppToastView(toast: toast)
                            .hitArea(true)
                            .padding(.horizontal, 16)
                            .padding(.bottom, bottom(geo))
                            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                            .id(toast.id)
                    }
                }
        }
        .animation(.spring(response: 0.4), value: helper.notices)
        .ignoresSafeArea(.keyboard)
        .onPreferenceChange(HitRectsKey.self) { rects in
            MainActor.assumeIsolated { NoticeWindow.shared.setHitRects(rects) }
        }
    }

    private func bottom(_ geo: GeometryProxy) -> CGFloat {
        let insets = geo.safeAreaInsets, size = geo.size
        if keyboard.height > 0 { return max(12, keyboard.height - insets.bottom + 8) }
        let tabs = !overlay.rootPresents && bar.isVisible
        let base: CGFloat = !tabs ? 12 : sizeClass == .regular ? 90 : FloatingTabBar.overlayInset + 8
        // Закреплённые кнопки этого экрана и плашка задачи: «Отменить» встаёт над ними, а не поверх.
        var tops = overlay.orbAvoid.map(\.minY)
        if !overlay.rootPresents, let pill = bar.pillTop { tops.append(pill) }
        let raised = OrbPlacement.bottom(base: base, over: tops, inset: insets.top, height: size.height)
        let orb = overlay.orbFrame.map { $0.offsetBy(dx: -insets.leading, dy: -insets.top) }
        return OrbPlacement.toastBottom(base: raised, height: Self.toastHeight, orb: orb, in: size)
    }
}

private extension View {
    /// Здесь окно ловит касания; плашки нет — ничего не ловит (сам вид остаётся тем же: у него лист «Пополнить»).
    func hitArea(_ on: Bool) -> some View {
        background(GeometryReader { geo in Color.clear.preference(key: HitRectsKey.self, value: on ? [geo.frame(in: .global)] : []) })
    }
}

/// Плашка «Акт удалён · Отменить», «Сохранено · Отправить»: значок, текст и одна кнопка справа. Смахнуть вниз — убрать.
struct AppToastView: View {
    let toast: AppToast
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Самый крупный шрифт приложения (xxxLarge): кнопка со словом — под текстом, иначе она рвётся по слогам, а текст обрезается.
        let stacked = typeSize >= .xxxLarge && toast.button != nil
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 0)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            HStack(spacing: 10) {
                Image(systemName: toast.kind.symbol).font(.headline.weight(.bold)).foregroundStyle(Theme.sceneAccent).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: toast.text).font(.subheadline.weight(.semibold))
                    if let note = toast.note { Text(verbatim: note).font(.footnote).opacity(0.8) }
                }
                .foregroundStyle(Theme.onScene)
                .lineLimit(stacked ? nil : 3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.top, stacked ? 10 : 0).padding(.trailing, stacked ? 12 : 0)
            Button { UndoCenter.shared.pressCurrent() } label: {
                Group {
                    if let button = toast.button { Text(button.tr).font(.headline.weight(.heavy)).lineLimit(1).fixedSize() } else { Image(systemName: "xmark").font(.footnote.weight(.bold)) }
                }
                .foregroundStyle(Theme.sceneAccent)
                .padding(.horizontal, 14).frame(minWidth: 44, minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(PremiumPressStyle())
            .accessibilityLabel(Text((toast.button ?? "Закрыть").tr))
        }
        .padding(.leading, 16).padding(.trailing, 4).padding(.vertical, 4)
        .background(Theme.bar, in: MaketPlate())
        // Вечером плашка и страница почти одного цвета — тонкая линия их разделяет.
        .overlay(MaketPlate().strokeBorder(Theme.onScene.opacity(0.14), lineWidth: 1))
        .shadow(color: Theme.raisedShadow, radius: 12, x: 0, y: 6)
        .frame(maxWidth: 520)
        .gesture(DragGesture(minimumDistance: 12).onEnded { value in
            if value.translation.height > 16 { UndoCenter.shared.dismiss() }
        })
        .accessibilityElement(children: .contain)
    }
}
