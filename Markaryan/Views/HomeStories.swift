import SwiftUI

// MARK: - «Главная» историями
// Десять экранов подряд: на каждом функция показывает себя во весь экран, под ней одна строчка, одна жёлтая кнопка и «ещё N» её
// раздела. Листаются сами, как истории; тронул экран — дальше листает только человек. Какие экраны и слова — Core/LiveCatalog.swift.
// Сцена всегда тёмная, и на светлой теме тоже: это снимок, а не страница.

struct HomeStoriesView: View {
    /// Вкладка на виду, и поверх неё ничего не открыто.
    let active: Bool

    @Environment(\.openPlace) private var open
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.clipsPaused) private var covered
    @ObservedObject private var bar = FloatingTabBarState.shared
    @State private var reel = StoryReel()
    /// Какой экран стоит в прокрутке.
    @State private var seen: Int? = 0
    @State private var shown = false
    /// Поверх «Главной» говорит Ника или идут подсказки: читают их, а не нас.
    @State private var talking = false
    /// Панель или переписка Ники: на iPad слова отходят от неё в сторону.
    @State private var called = false
    @State private var guided = false
    @State private var pointed = false

    private var running: Bool { active && shown && !covered && !talking && !guided && !pointed }
    private var flips: Bool { running && !reel.byHand && !reduceMotion && !voiceOver }

    var body: some View {
        GeometryReader { box in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(Array(HomeShow.allCases.enumerated()), id: \.offset) { index, story in
                        StoryPage(story: story, active: running && index == reel.index, bottom: bottom(box), called: called, hold: { hold() },
                                  go: { jump(to: $0) }, open: { act(story) }, more: { more(story) })
                            .frame(width: box.size.width, height: box.size.height)
                            .clipped()
                            .animation(reduceMotion ? nil : NikaStageView.curve, value: bar.nikaTop)
                            .id(index)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $seen)
            .scrollIndicators(.hidden)
            // Держат палец, чтобы дочитать, — сами не листаем.
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.05).onEnded { _ in hold() })
        }
        .ignoresSafeArea()
        .overlay(alignment: .top) {
            StoryBars(index: reel.index, seconds: flips ? reel.story.seconds : nil) { jump(to: HomeShow.allCases[$0]) }
                .padding(.horizontal, 17.5).padding(.top, -5).readableWidth()
        }
        .background { Theme.background.ignoresSafeArea() }
        .environment(\.colorScheme, .dark)
        .onChange(of: seen) { _, now in
            // Перелистнул человек, а не мы: сами больше не листаем.
            guard let now, now != reel.index else { return }
            reel.hold()
            reel.show(now)
        }
        .task(id: Turn(index: reel.index, flips: flips)) {
            guard flips else { return }
            try? await Task.sleep(for: .seconds(reel.story.seconds))
            guard !Task.isCancelled, flips else { return }
            reel.ended()
            // С последнего на первый — сразу, а не прокруткой через все.
            if reel.index == 0 { seen = 0 } else { withAnimation(.easeInOut(duration: 0.55)) { seen = reel.index } }
        }
        .task(id: reel.index) {
            // Снимки соседнего экрана — заранее: листают, а там уже картинка.
            for name in HomeShow.allCases[(reel.index + 1) % HomeShow.allCases.count].photos where !Task.isCancelled { _ = await CarouselImages.load(name, maxPixel: StoryPhoto.size) }
        }
        .onReceive(AssistantBus.shared.$nika.map { $0 != .orb }.removeDuplicates()) { talking = $0 }
        .onReceive(AssistantBus.shared.$nika.map { $0 == .panel || $0 == .chat }.removeDuplicates()) { now in withAnimation(.easeInOut(duration: 0.3)) { called = now } }
        .onReceive(HelperCenter.shared.$tourStep.map { $0 != nil }.removeDuplicates()) { guided = $0 }
        .onReceive(FingerSwitch.shared.$on.removeDuplicates()) { pointed = $0 }
        .onAppear { shown = true; HeaderPhoto.shared.set(.home, true) }
        .onDisappear { shown = false; HeaderPhoto.shared.set(.home, false) }
        #if DEBUG
        .onAppear { if let start = HomeDemo.open { HomeDemo.open = nil; reel.hold(); reel.show(start); seen = reel.index } }
        #endif
    }

    private struct Turn: Equatable { let index: Int, flips: Bool }

    /// Слова и кнопка стоят над вкладками (и над плашкой задачи, если она есть).
    private func bottom(_ box: GeometryProxy) -> CGFloat {
        let screen = box.frame(in: .global).maxY
        guard let top = [bar.barTop, bar.pillTop, bar.nikaTop].compactMap({ $0 }).min(), top < screen else { return box.safeAreaInsets.bottom + 28 }
        return screen - top + 6
    }

    private func hold() { reel.hold() }

    private func jump(to story: HomeShow) {
        Haptics.selection()
        reel.hold()
        reel.show(story)
        // Далеко — сразу: прокрутка пронесла бы через все экраны между ними.
        let far = abs(reel.index - (seen ?? 0)) > 1
        withAnimation(reduceMotion || far ? nil : .easeInOut(duration: 0.4)) { seen = reel.index }
    }

    private func act(_ story: HomeShow) {
        Haptics.tap()
        reel.hold()
        if story == .crew { InviteScreen.wish = .master }
        open(story.place == .scanRoom ? AppPlace(FirstRun.advised(.this)) : story.place)
    }

    private func more(_ story: HomeShow) {
        Haptics.tap()
        reel.hold()
        AllFunctionsView.wish = story.section
        open(.allFunctions)
    }
}

/// Полоски сверху: сколько экранов, где вы и сколько ещё стоит этот.
private struct StoryBars: View {
    let index: Int
    /// nil — сами не листаем: полоска просто жёлтая.
    let seconds: Double?
    let go: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(HomeShow.allCases.indices, id: \.self) { number in
                Button { go(number) } label: {
                    Capsule().fill(Theme.onScene.opacity(number < index ? 0.95 : 0.3))
                        .overlay { if number == index { StoryFill(seconds: seconds).id("\(index)-\(seconds ?? 0)") } }
                        .frame(height: 4)
                        .padding(.horizontal, 2.5)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(HomeShow.allCases[number].title.tr))
                .accessibilityAddTraits(number == index ? .isSelected : [])
            }
        }
    }
}

private struct StoryFill: View {
    let seconds: Double?
    @State private var full = false

    var body: some View {
        GeometryReader { box in
            Capsule().fill(Theme.sceneAccent).frame(width: box.size.width * (seconds == nil || full ? 1 : 0))
        }
        .onAppear {
            guard let seconds else { return }
            withAnimation(.linear(duration: seconds)) { full = true }
        }
    }
}

// MARK: - Один экран

private struct StoryPage: View {
    let story: HomeShow
    let active: Bool
    let bottom: CGFloat
    let called: Bool
    /// Человек тронул сцену.
    let hold: () -> Void
    let go: (HomeShow) -> Void
    let open: () -> Void
    let more: () -> Void
    @ObservedObject private var billing = BillingCenter.shared
    /// Верх заголовка: плашки и реплики сцены стоят над ним на любом iPhone и при любом шрифте.
    @State private var ceiling = CGFloat.infinity
    @Environment(\.horizontalSizeClass) private var width
    @AppStorage(NikaFloatingOrb.onLeftKey) private var nikaOnLeft = false

    /// Снимки сделаны под телефон: на широком экране они карточкой над словами. Дом и смета крупны сами.
    private var framed: Bool { width == .regular && story != .house && story != .check }

    var body: some View {
        ZStack(alignment: .bottom) {
            if framed { backdrop } else { scene }
            LinearGradient(stops: [.init(color: Color.black.opacity(0.5), location: 0), .init(color: Color.black.opacity(0), location: 0.2),
                                   .init(color: Color.black.opacity(0), location: 0.42), .init(color: Color.black.opacity(0.72), location: 0.66),
                                   .init(color: Theme.background, location: 0.86)], startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
            if framed { card }
            words
                .background { GeometryReader { box in Color.clear.onChange(of: box.frame(in: .named("story")).minY, initial: true) { _, top in ceiling = top - 14 } } }
                .padding(.bottom, bottom)
        }
        .coordinateSpace(.named("story"))
        .accessibilityElement(children: .contain)
    }

    /// Ниже полосок историй, но выше слов.
    private var card: some View {
        GeometryReader { box in
            let top: CGFloat = 194
            scene.frame(width: min(560, box.size.width - 40), height: max(160, min(ceiling, box.size.height * 0.8) - top))
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.sheet, style: .continuous))
                .frame(maxWidth: .infinity)
                .padding(.top, top)
        }
    }

    /// Тот же снимок, размытый, — вместо пустоты вокруг карточки.
    @ViewBuilder private var backdrop: some View {
        if let photo = story.photos.first {
            CarouselPhoto(name: photo, maxPixel: 300, back: Theme.background).blur(radius: 40, opaque: true).overlay(Color.black.opacity(0.35)).clipped()
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    @ViewBuilder private var scene: some View {
        let ceiling = framed ? CGFloat.infinity : ceiling
        switch story {
        case .house: StoryHouse(active: active, touched: hold, go: go)
        case .scan: StoryScan(active: active, framed: framed)
        case .styles: StoryPictures(set: .styles, active: active, framed: framed, touched: hold)
        case .seasons: StoryPictures(set: .seasons, active: active, framed: framed, touched: hold)
        case .build: StoryBuild(active: active, framed: framed, ceiling: ceiling)
        case .check: StoryCheck(active: active)
        case .wall: WallLensDemo(active: active, touched: hold)
        case .xray: StoryPictures(set: .xray, active: active, framed: framed, touched: hold)
        case .crew: StoryTalk(clip: "home-crew", lines: StoryTalk.crew, active: active, ceiling: ceiling)
        case .nika: StoryTalk(clip: "home-nika", lines: StoryTalk.nika, active: active, ceiling: ceiling)
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: story.title.tr.held).maketFont(40, .semibold, relativeTo: .largeTitle).tracking(-1.5).foregroundStyle(Theme.onScene)
                .lineLimit(1).minimumScaleFactor(0.6)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: story.note.tr.held).font(.title3).foregroundStyle(Theme.onScene.opacity(0.82))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6).padding(.bottom, 16)
            Button(action: open) { MaketButtonFace(title: billing.priced(story.button, AppCatalog.function(story.place)), kind: .primary) }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            Button(action: more) {
                HStack(spacing: 7) {
                    Text(verbatim: rest).font(.body.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    Image(systemName: "chevron.right").font(.footnote.weight(.bold)).accessibilityHidden(true)
                }
                .foregroundStyle(Theme.onScene)
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.97))
        }
        .padding(.horizontal, 20)
        .readableWidth(600)
        .padding(nikaOnLeft ? .leading : .trailing, called && width == .regular ? NikaPlacement.panelWidest + NikaPlacement.panelMargin * 2 : 0)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    /// «Измерить: ещё 9»; у дома — «Все функции».
    private var rest: String {
        guard let section = story.section else { return "Все функции".tr }
        return String(format: "%@: ещё %lld".tr, section.name, LiveCatalog.cards(section).count - 1)
    }
}

// MARK: - Дом с окнами

private struct StoryHouse: View {
    let active: Bool
    let touched: () -> Void
    let go: (HomeShow) -> Void
    @State private var zoom: Int?

    var body: some View {
        HomeHouse(zoom: zoom, active: active) { window in
            guard zoom == nil else { return }
            touched()
            let story = HomeShow.windows[window]
            guard !UIAccessibility.isReduceMotionEnabled else { return go(story) }
            withAnimation(.easeIn(duration: 0.5)) { zoom = window }
            Task {
                try? await Task.sleep(for: .milliseconds(420))
                go(story)
                try? await Task.sleep(for: .milliseconds(500))
                zoom = nil
            }
        }
    }
}

// MARK: - Скан комнаты

private struct StoryScan: View {
    let active: Bool
    /// Сцена в карточке: над ней нет ни шапки, ни полосок.
    let framed: Bool
    /// Сколько снято, 0…1.
    @State private var done = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        StoryClip(clip: "live-room")
            .overlay(alignment: .top) {
                StoryPill(text: done < 1 ? String(format: "Снято %lld %%".tr, Int(done * 100)) : "План готов".tr, ready: done >= 1)
                    .padding(.top, framed ? 24 : 190)
            }
            .task(id: active) {
                guard ClipRules.autoplays(reduceMotion: reduceMotion) else { done = 1; return }
                done = 0
                // Ролик — чуть больше шести секунд: плашка идёт вместе с ним.
                while active, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(100))
                    guard !Task.isCancelled else { return }
                    done = done >= 1.22 ? 0 : done + 0.02
                }
            }
            .accessibilityHidden(true)
    }
}

/// Ролик или его кадр во весь экран.
private struct StoryClip: View {
    let clip: String

    var body: some View {
        TileClipView(clip) { StoryPhoto(name: Self.poster(clip)) }.accessibilityHidden(true)
    }

    static func poster(_ clip: String) -> String { clip.hasPrefix("home-") ? "asset:" + clip : clip }
}

/// Снимок сцены. Новый снимок — новый вид: прежний на миг не мелькнёт, а пока грузится, под ним темнота.
private struct StoryPhoto: View {
    static let size = 1300
    let name: String
    var focus = UnitPoint.center

    var body: some View { CarouselPhoto(name: name, maxPixel: Self.size, focus: focus, back: Theme.background).id(name) }
}

private extension HomeShow {
    /// Из каких снимков сцена.
    var photos: [String] {
        switch self {
        case .house: return []
        case .scan: return ["live-room"]
        case .styles: return StorySet.styles.items.map(\.photo)
        case .seasons: return StorySet.seasons.items.map(\.photo)
        case .build: return StoryBuild.photos
        case .check: return []
        case .wall: return ["live-wall", "live-wall-done"]
        case .xray: return StorySet.xray.items.map(\.photo)
        case .crew: return [StoryClip.poster("home-crew")]
        case .nika: return [StoryClip.poster("home-nika")]
        }
    }
}

private struct StoryPill: View {
    let text: String
    var ready = false

    var body: some View {
        Text(verbatim: text).font(.body.weight(.semibold)).monospacedDigit()
            .foregroundStyle(ready ? Theme.onAccent : Theme.onScene)
            .padding(.horizontal, 18).frame(minHeight: 44)
            .background(ready ? Theme.sceneAccent : Theme.photoTag.opacity(0.85), in: Capsule())
    }
}

// MARK: - Картинки одна поверх другой: стили, погода, рентген

/// Что листается справа: круглые снимки (стили) или слова (погода, сети).
struct StorySet {
    struct Item { let photo: String, title: String }
    let items: [Item]
    var round = false
    /// Рисунок на чёрном, а не снимок во весь экран.
    var dark = false
    var focus = UnitPoint.center

    static let styles = StorySet(items: [Item(photo: "live-before", title: "Как сейчас"), Item(photo: "style-scandi", title: "Скандинавский"), Item(photo: "style-loft", title: "Лофт"),
                                         Item(photo: "style-artdeco", title: "Ар‑деко"), Item(photo: "style-minimal", title: "Минимализм")], round: true)
    static let seasons = StorySet(items: [Item(photo: "live-home", title: "Лето"), Item(photo: "live-autumn", title: "Осень"), Item(photo: "live-winter", title: "Зима"),
                                          Item(photo: "live-rain", title: "Дождь")])
    static let xray = StorySet(items: [Item(photo: "live-xray", title: "Всё"), Item(photo: "live-water", title: "Вода"), Item(photo: "live-power", title: "Свет")], dark: true)
}

struct StoryPictures: View {
    let set: StorySet
    let active: Bool
    /// Сцена в карточке: снимок до самого низа, выбор — у её верха.
    var framed = false
    let touched: () -> Void
    @State private var now = 0
    @State private var under = 0
    /// Докуда дошла жёлтая линия, 0…1.
    @State private var wipe = 1.0
    @State private var own = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { box in
            ZStack(alignment: .topLeading) {
                if set.dark { Color.black }
                picture(under, box.size)
                picture(now, box.size)
                    .mask(alignment: .leading) { Rectangle().frame(width: box.size.width * wipe) }
                Rectangle().fill(Theme.sceneAccent).frame(width: 3)
                    .offset(x: box.size.width * wipe - 1.5)
                    .opacity(wipe > 0.01 && wipe < 0.99 ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .overlay(alignment: .topTrailing) { picker.padding(.trailing, 16).padding(.top, framed ? 20 : max(150, box.size.height * 0.19)) }
        }
        .task(id: active && !own) {
            guard active, !own, !reduceMotion else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.9))
                guard !Task.isCancelled else { return }
                show((now + 1) % set.items.count)
            }
        }
    }

    @ViewBuilder private func picture(_ index: Int, _ size: CGSize) -> some View {
        let name = set.items[index].photo
        if set.dark {
            // Дом из проводов: крупно и выше слов.
            let side = framed ? min(size.width, size.height) : size.width
            StoryPhoto(name: name)
                .frame(width: side * 1.2, height: side * 1.2)
                .mask { RadialGradient(colors: [Color.black, Color.black, Color.black.opacity(0)], center: .center, startRadius: 0, endRadius: side * 0.62) }
                .position(x: size.width / 2, y: size.height * (framed ? 0.5 : 0.37))
        } else {
            StoryPhoto(name: name, focus: set.focus).frame(width: size.width, height: size.height * (framed ? 1 : set.round ? 0.86 : 0.9))
        }
    }

    private var picker: some View {
        VStack(alignment: .trailing, spacing: 10) {
            ForEach(set.items.indices, id: \.self) { index in
                let item = set.items[index]
                Button {
                    Haptics.selection()
                    own = true
                    touched()
                    show(index)
                } label: {
                    if set.round {
                        CarouselPhoto(name: item.photo, maxPixel: 300).frame(width: 50, height: 50).clipShape(Circle())
                            .overlay { Circle().strokeBorder(index == now ? Theme.sceneAccent : Theme.onScene.opacity(0.7), lineWidth: index == now ? 4 : 2) }
                    } else {
                        Text(item.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(index == now ? Theme.onAccent : Theme.onScene)
                            .padding(.horizontal, 16).frame(minHeight: 44)
                            .background(index == now ? Theme.sceneAccent : Theme.photoTag.opacity(0.78), in: Capsule())
                    }
                }
                .buttonStyle(PressScaleStyle(scale: 0.93))
                .accessibilityLabel(Text(item.title.tr))
                .accessibilityAddTraits(index == now ? .isSelected : [])
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func show(_ next: Int) {
        guard next != now else { return }
        under = now
        now = next
        guard !reduceMotion else { wipe = 1; return }
        wipe = 0
        withAnimation(.easeInOut(duration: 0.85)) { wipe = 1 }
    }
}

// MARK: - Построить словами

private struct StoryBuild: View {
    private struct Order { let words: String, photo: String, price: Double }
    private static let orders = [Order(words: "Баня из бревна", photo: "live-bath", price: 1_197_100), Order(words: "Беседка 4 на 5", photo: "live-gazebo", price: 308_600),
                                 Order(words: "Детская площадка", photo: "live-play", price: 186_400)]
    static let photos = orders.map(\.photo)
    let active: Bool
    let framed: Bool
    /// Ниже не ставить: там заголовок.
    let ceiling: CGFloat
    @State private var number = 0
    @State private var typed = 3
    @State private var built = 1.0
    @State private var price = 0.0
    @State private var under = 2
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var order: Order { Self.orders[number] }

    var body: some View {
        GeometryReader { box in
            ZStack {
                StoryPhoto(name: Self.orders[under].photo)
                StoryPhoto(name: order.photo)
                    .mask(alignment: .bottom) { Rectangle().frame(height: box.size.height * built) }
            }
            .frame(width: box.size.width, height: box.size.height)
            .overlay(alignment: .topTrailing) {
                StoryBubble(text: String(order.words.tr.prefix(typed)), mine: true).padding(.trailing, 16).padding(.top, framed ? 20 : 170)
            }
            .overlay(alignment: .top) {
                StoryPill(text: "≈ " + CalculationEngine.money(price), ready: true).padding(.top, min(box.size.height * 0.5, ceiling - 44)).opacity(price > 0 ? 1 : 0)
            }
        }
        .task(id: active) {
            guard active, !reduceMotion else { (typed, built, price) = (99, 1, order.price); return }
            while !Task.isCancelled { await play(); under = number; number = (number + 1) % Self.orders.count }
        }
        .accessibilityHidden(true)
    }

    private func play() async {
        (typed, price, built) = (0, 0, 0)
        for letter in 1...max(1, order.words.tr.count) {
            guard await pause(45) else { return }
            typed = letter
        }
        guard await pause(260) else { return }
        withAnimation(.spring(response: 0.7, dampingFraction: 0.85)) { built = 1 }
        for step in 1...20 {
            guard await pause(34) else { return }
            price = (order.price * Double(step) / 20 / 100).rounded() * 100
        }
        _ = await pause(2_200)
    }

    private func pause(_ ms: Int) async -> Bool {
        try? await Task.sleep(for: .milliseconds(ms))
        return !Task.isCancelled
    }
}

// MARK: - Проверка сметы мастера

private struct StoryCheck: View {
    private struct Row { let title: String, sum: Double, over: Int? }
    private static let rows = [Row(title: "Штукатурка стен", sum: 52_900, over: 47), Row(title: "Грунтовка", sum: 5_520, over: nil), Row(title: "Стяжка пола", sum: 19_800, over: nil),
                               Row(title: "Паркет", sum: 46_800, over: 79), Row(title: "Плинтус", sum: 8_900, over: nil)]
    let active: Bool
    /// Сколько строк уже проверено.
    @State private var checked = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { box in
            ZStack(alignment: .top) {
                RadialGradient(colors: [Theme.rgb(0x3A352B), Theme.rgb(0x15130F)], center: UnitPoint(x: 0.5, y: 0.3), startRadius: 10, endRadius: box.size.height * 0.6)
                paper.frame(maxWidth: min(box.size.width - 56, 430)).rotationEffect(.degrees(-2)).padding(.top, max(150, box.size.height * 0.18))
            }
        }
        .task(id: active) {
            guard active, !reduceMotion else { checked = Self.rows.count; return }
            while !Task.isCancelled {
                checked = 0
                for number in 1...Self.rows.count {
                    try? await Task.sleep(for: .milliseconds(number == 1 ? 900 : 520))
                    guard !Task.isCancelled else { return }
                    withAnimation(.snappy) { checked = number }
                }
                try? await Task.sleep(for: .seconds(3.6))
            }
        }
        .accessibilityHidden(true)
    }

    private var paper: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Смета мастера").font(.title3.weight(.bold)).padding(.bottom, 8)
            ForEach(Self.rows.indices, id: \.self) { index in
                let row = Self.rows[index], bad = index < checked && row.over != nil
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.title.tr).font(.body.weight(bad ? .semibold : .regular))
                        if bad, let over = row.over { Text(verbatim: String(format: "дороже на %lld %%".tr, over)).font(.footnote.weight(.semibold)) }
                    }
                    Spacer(minLength: 8)
                    Text(verbatim: CalculationEngine.money(row.sum)).font(.body.weight(.semibold)).monospacedDigit()
                }
                .foregroundStyle(bad ? Theme.Day.danger : Theme.paperInk)
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(bad ? Theme.rgb(0xFFD9D4) : Color.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .foregroundStyle(Theme.paperInk)
        .padding(16)
        .background(Theme.rgb(0xF7F3E9), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: Color.black.opacity(0.4), radius: 26, y: 14)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

// MARK: - Разговор: мастер и Ника

private struct StoryBubble: View {
    let text: String
    /// Говорит человек — справа, отвечают ему — слева.
    let mine: Bool
    var bright = false

    var body: some View {
        Text(verbatim: text).font(.body.weight(.semibold))
            .foregroundStyle(bright ? Theme.onAccent : (mine ? Theme.onScene : Theme.paperInk))
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(bright ? Theme.sceneAccent : (mine ? Theme.photoTag.opacity(0.88) : Theme.rgb(0xFFFFFF)),
                        in: UnevenRoundedRectangle(topLeadingRadius: 22, bottomLeadingRadius: mine ? 22 : 6, bottomTrailingRadius: mine ? 6 : 22, topTrailingRadius: 22, style: .continuous))
            .opacity(text.isEmpty ? 0 : 1)
    }
}

struct StoryTalk: View {
    struct Line { let ask: String?, answer: String, bright: Bool }
    static let crew = [Line(ask: nil, answer: "Плитка готова, посмотрите", bright: false), Line(ask: "Принято, спасибо", answer: "Завтра начну затирку", bright: false)]
    static let nika = [Line(ask: "Сколько плитки в ванную?", answer: "5 пачек, уже с подрезкой", bright: true),
                       Line(ask: "Мастер просит 52 900. Это дорого?", answer: "Да, выше обычного на 47 %", bright: true),
                       Line(ask: "Включи рентген дома", answer: "Включаю", bright: true)]
    let clip: String
    let lines: [Line]
    let active: Bool
    /// Ниже не ставить: там заголовок.
    var ceiling = CGFloat.infinity
    @State private var number = 0
    @State private var said = 2
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { box in
            StoryClip(clip: clip)
                .overlay(alignment: .top) {
                    VStack(spacing: 10) {
                        if let ask = lines[number].ask, said > 0 { StoryBubble(text: ask.tr, mine: true).frame(maxWidth: .infinity, alignment: .trailing) }
                        if said > 1 { StoryBubble(text: lines[number].answer.tr, mine: false, bright: lines[number].bright).frame(maxWidth: .infinity, alignment: .leading) }
                    }
                    .padding(.horizontal, 20)
                    .readableWidth(600)
                    .frame(height: box.size.height * 0.2, alignment: .bottom)
                    .padding(.top, max(0, min(box.size.height * 0.56, ceiling) - box.size.height * 0.2))
                }
        }
        .task(id: active) {
            guard active, !reduceMotion else { said = 2; return }
            while !Task.isCancelled {
                said = 0
                for step in 1...2 {
                    try? await Task.sleep(for: .milliseconds(step == 1 ? 600 : 900))
                    guard !Task.isCancelled else { return }
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) { said = step }
                }
                try? await Task.sleep(for: .seconds(2.2))
                guard !Task.isCancelled else { return }
                number = (number + 1) % lines.count
            }
        }
        .accessibilityHidden(true)
    }
}
