import SwiftUI

// MARK: - Вкладка со снимком под шапкой
// «Дом», «Дизайн» и «Работы» начинаются со снимка во всю ширину: он уходит под часы и шапку, а прокрутили — у шапки снова свой фон.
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

extension EnvironmentValues {
    /// Снимок уходит под часы и шапку, а не стоит карточкой.
    var heroBleeds: Bool {
        get { self[HeroBleedsKey.self] }
        set { self[HeroBleedsKey.self] = newValue }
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

/// Верх вкладки: картинка, низ растворяется в странице, на нём — свои слова.
struct TabHero<Picture: View, Words: View>: View {
    /// Высота на экране шириной 390 вместе с шапкой.
    let tall: CGFloat
    let picture: Picture
    let words: Words
    @Environment(\.heroBleeds) private var bleeds

    init(tall: CGFloat, @ViewBuilder picture: () -> Picture, @ViewBuilder words: () -> Words) {
        self.tall = tall
        self.picture = picture()
        self.words = words()
    }

    var body: some View {
        Color.clear
            .aspectRatio(390 / (bleeds ? tall : tall - 70), contentMode: .fit)
            .overlay { picture }
            .clipped()
            .overlay { shade.allowsHitTesting(false) }
            .overlay(alignment: .bottom) { words.environment(\.colorScheme, .dark) }
            .clipShape(RoundedRectangle(cornerRadius: bleeds ? 0 : Theme.Radius.hero, style: .continuous))
    }

    private var shade: some View {
        let end = bleeds ? Theme.background : Color.black.opacity(0.88)
        return ZStack {
            if bleeds {
                LinearGradient(stops: [.init(color: Color.black.opacity(0.72), location: 0), .init(color: Color.black.opacity(0.5), location: 0.18), .init(color: Color.black.opacity(0), location: 0.46)], startPoint: .top, endPoint: .bottom)
            }
            LinearGradient(stops: [.init(color: end.opacity(0), location: 0.42), .init(color: end.opacity(0.78), location: 0.74), .init(color: end, location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
    }
}

/// Имя и пояснение по центру на снимке.
struct TabHeroWords: View {
    /// Уже переведены: там имена комнат и работ.
    let title: String
    let note: String

    var body: some View {
        VStack(spacing: 5) {
            Text(verbatim: title.held).maketFont(28, .semibold, relativeTo: .title).tracking(-0.8).foregroundStyle(Theme.ink)
                .lineLimit(2).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
            if !note.isEmpty { Text(verbatim: note.held).font(.body).foregroundStyle(Theme.inkSecondary).lineLimit(2) }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20)
    }
}
