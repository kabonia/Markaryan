import SwiftUI

// MARK: - Вкладка со снимком под шапкой
// «Главная» начинается со снимка во всю ширину: он уходит под часы и шапку, а прокрутили — у шапки снова свой фон.
// На светлой теме и на iPad снимок стоит карточкой в колонке. Шапку ставит `.tabRoot`, она читает `HeaderPhoto`.

/// Под шапкой какой вкладки сейчас снимок.
@MainActor final class HeaderPhoto: ObservableObject {
    static let shared = HeaderPhoto()
    @Published var tabs: Set<AppTab> = []

    func set(_ tab: AppTab, _ over: Bool) {
        guard tabs.contains(tab) != over else { return }
        withAnimation(.easeInOut(duration: 0.18)) {
            if over { tabs.insert(tab) } else { tabs.remove(tab) }
        }
    }
}

private struct HeroBleedsKey: EnvironmentKey { static let defaultValue = false }
private struct HeroShortKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Снимок уходит под часы и шапку, а не стоит карточкой.
    var heroBleeds: Bool {
        get { self[HeroBleedsKey.self] }
        set { self[HeroBleedsKey.self] = newValue }
    }

    /// Экран невысокий (iPhone SE): снимок пониже, чтобы дела под ним были видны сразу.
    var heroShort: Bool {
        get { self[HeroShortKey.self] }
        set { self[HeroShortKey.self] = newValue }
    }
}

struct PhotoTabPage<Hero: View, Column: View>: View {
    let tab: AppTab
    /// Снимка нет — обычная страница.
    let shows: Bool
    let hero: Hero
    let column: Column
    @Environment(\.colorScheme) private var scheme
    @Environment(\.horizontalSizeClass) private var width
    /// Снимок ушёл вверх из‑под шапки.
    @State private var passed = false
    @State private var short = false

    init(tab: AppTab, shows: Bool = true, @ViewBuilder hero: () -> Hero, @ViewBuilder column: () -> Column) {
        self.tab = tab
        self.shows = shows
        self.hero = hero()
        self.column = column()
    }

    private var bleeds: Bool { shows && scheme == .dark && width != .regular }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                if bleeds { hero.environment(\.heroBleeds, true).background(ScreenFrameReader { look($0) }) }
                VStack(alignment: .leading, spacing: 14) {
                    if shows, !bleeds { hero }
                    column
                }
                .tabRootColumn()
            }
        }
        .scrollIndicators(.hidden)
        #if DEBUG
        // Снимок низа вкладки: маршруты «…-low».
        .defaultScrollAnchor(ScreenshotRoute.current?.hasSuffix("-low") == true ? .bottom : .top)
        #endif
        .ignoresSafeArea(.container, edges: bleeds ? .top : [])
        .environment(\.heroShort, short)
        .background { ScreenFrameReader { short = $0.height > 40 && $0.height < 700 }.ignoresSafeArea() }
        .onChange(of: bleeds && !passed, initial: true) { _, over in HeaderPhoto.shared.set(tab, over) }
        .screenBackground()
    }

    private func look(_ frame: CGRect) {
        // Пока страница не разложена, высоты ещё нет — это не «прокрутили».
        guard frame.height > 40 else { return }
        let now = frame.maxY < 190
        if now != passed { passed = now }
    }
}
