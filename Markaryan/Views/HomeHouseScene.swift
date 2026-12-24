import SwiftUI

// MARK: - Дом с окнами: картинка главного экрана и всё, что открывается прямо на ней
// Где окна и какой в них свет — Core/HomeHouse.swift. Здесь: сам снимок со светом, верх «Дома» во всю ширину, «окно крупно» и новости.

/// Контуры стёкол поверх снимка.
private struct PanesShape: Shape {
    let panes: [[HomePanes.Point]]

    func path(in rect: CGRect) -> Path {
        let x = rect.width / HomePanes.width, y = rect.height / HomePanes.height
        var path = Path()
        for pane in panes {
            path.addLines(pane.map { CGPoint(x: rect.minX + $0.x * x, y: rect.minY + $0.y * y) })
            path.closeSubpath()
        }
        return path
    }
}

/// Дом на снимке: тёмные окна, поверх — те же окна со светом. `zoom` — подъехать к окну.
struct HouseScene: View {
    let time: HouseTime
    var lights: [Int: HouseLight] = [:]
    /// Дом готов: горит всё, и узкие окна сбоку тоже.
    var allLit = false
    /// Окна с белой точкой: внутри ещё не были.
    var dots: [Int] = []
    /// Окна с жёлтой точкой: за ними свои комнаты.
    var rooms: [Int] = []
    var zoom: Int?
    /// Насколько поднять снимок: в карточке пониже сразу видно окна, а не сосны.
    var lift: Double = 0
    let onPane: (Int) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { box in
            let k = box.size.width / 390 * 0.37
            let shift = CGPoint(x: -box.size.width / 39, y: -lift * k)
            picture(k)
                .scaleEffect(zoom == nil ? 1 : 4.4, anchor: anchor)
                .offset(x: shift.x + pull(k, box.size, shift).width, y: shift.y + pull(k, box.size, shift).height)
                .frame(width: box.size.width, height: box.size.height, alignment: .topLeading)
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { point in
                    guard zoom == nil, let pane = HomePanes.pane(x: (point.x - shift.x) / k, y: (point.y - shift.y) / k) else { return }
                    onPane(pane)
                }
        }
        .clipped()
    }

    private var anchor: UnitPoint {
        guard let zoom else { return .center }
        let c = HomePanes.center(zoom)
        return UnitPoint(x: c.x / HomePanes.width, y: c.y / HomePanes.height)
    }

    /// Окно, к которому подъехали, встаёт в середину.
    private func pull(_ k: Double, _ size: CGSize, _ shift: CGPoint) -> CGSize {
        guard let zoom else { return .zero }
        let c = HomePanes.center(zoom)
        return CGSize(width: size.width / 2 - (c.x * k + shift.x), height: size.height * 0.6 - (c.y * k + shift.y))
    }

    private func panes(_ wanted: (HouseLight) -> Bool) -> [[HomePanes.Point]] {
        lights.filter { wanted($0.value) }.keys.sorted().map { HomePanes.panes[$0] }
    }

    private func picture(_ k: Double) -> some View {
        let full = allLit ? HomePanes.panes + HomePanes.side : panes { $0.strength == 1 }
        let dim = allLit ? [] : panes { $0 == .dim }
        let waiting = allLit ? [] : panes { $0 == .waiting }
        return ZStack(alignment: .topLeading) {
            Image(time.pictures.plain).resizable()
            // Вечером свет ложится и на стену вокруг окна.
            if time == .evening, !full.isEmpty {
                PanesShape(panes: full).fill(Theme.windowGlow.opacity(0.55)).blur(radius: 22 * k)
            }
            if !dim.isEmpty { lit(dim).opacity(HouseLight.dim.strength) }
            if !full.isEmpty { lit(full) }
            if !waiting.isEmpty { Pulse(calm: reduceMotion) { PanesShape(panes: waiting).stroke(Theme.sceneAccent, style: StrokeStyle(lineWidth: 9 * k, lineJoin: .round)) } }
            ForEach(dots, id: \.self) { pane in dot(HomePanes.center(pane), k, own: false) }
            ForEach(rooms, id: \.self) { pane in dot(HomePanes.center(pane), k, own: true) }
        }
        .frame(width: HomePanes.width * k, height: HomePanes.height * k)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.7), value: lights)
        .accessibilityHidden(true)
    }

    private func lit(_ panes: [[HomePanes.Point]]) -> some View {
        Image(time.pictures.lit).resizable().mask { PanesShape(panes: panes) }.transition(.opacity)
    }

    private func dot(_ at: HomePanes.Point, _ k: Double, own: Bool) -> some View {
        SceneDot(own: own, calm: reduceMotion).position(x: at.x * k, y: at.y * k)
    }
}

/// Точка «сюда можно нажать»: белая дышит — ещё не смотрели, жёлтая стоит — своя комната.
struct SceneDot: View {
    let own: Bool
    let calm: Bool
    /// Снимок светлый: вокруг белой точки — тёмный круг, иначе её не разглядеть.
    var onLight = false
    @State private var small = false

    var body: some View {
        let tint = own ? Theme.sceneAccent : Theme.onScene
        Circle().fill(tint.opacity(own ? 1 : 0.95))
            .frame(width: 17, height: 17)
            .background { Circle().fill(onLight ? Color.black.opacity(0.42) : tint.opacity(0.28)).frame(width: 33, height: 33) }
            .overlay { if onLight { Circle().strokeBorder(Color.white.opacity(0.8), lineWidth: 1.5).frame(width: 33, height: 33) } }
            .scaleEffect(small ? (onLight ? 0.8 : 0.68) : 1)
            .opacity(small ? (onLight ? 0.9 : 0.7) : 1)
            .animation(calm || own ? nil : .easeInOut(duration: 1.15).repeatForever(autoreverses: true), value: small)
            .onAppear { if !calm, !own { small = true } }
    }
}

/// Квартира: снимок комнаты вместо дома. Точки — возможности, в которые ещё не заглядывали; остальной снимок — своя квартира.
struct FlatScene: View {
    /// Стиль уже выбран: вместо голых стен — какой она станет.
    let styled: Bool
    let dots: [Int]
    let onSpot: (Int) -> Void
    let onPicture: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { box in
            let k = box.size.width / 390
            // В карточке пониже точки поднимаются вместе с кадром.
            let up = max(0, 306 * k - box.size.height)
            ZStack(alignment: .topLeading) {
                Color.clear.overlay {
                    if styled { MaketClipPicture(clip: "home-living") } else { Image("room-before").resizable().scaledToFill() }
                }
                .clipped()
                ForEach(dots, id: \.self) { spot in
                    SceneDot(own: false, calm: reduceMotion, onLight: true)
                        .position(x: HomeFlatSpots.points[spot].x * k, y: HomeFlatSpots.points[spot].y * k - up)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { point in
                if let spot = HomeFlatSpots.spot(x: point.x / k, y: (point.y + up) / k), dots.contains(spot) { onSpot(spot) } else { onPicture() }
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

/// Мигание рамки окна, где ждут вас; «Уменьшение движения» — просто рамка.
private struct Pulse<Content: View>: View {
    let calm: Bool
    let content: Content
    @State private var up = false

    init(calm: Bool, @ViewBuilder content: () -> Content) {
        self.calm = calm
        self.content = content()
    }

    var body: some View {
        content
            .opacity(calm || up ? 1 : 0.2)
            .animation(calm ? nil : .easeInOut(duration: 0.85).repeatForever(autoreverses: true), value: up)
            .onAppear { up = true }
    }
}

extension Theme {
    /// Тёплый свет из окна вечером.
    static let windowGlow = Theme.rgb(0xFFB52E)
}

// MARK: - Верх «Дома»

/// Плашка внизу снимка: «Нажмите на окно», «Нет сети».
struct HomeHeroChip: Equatable {
    let symbol: String, text: String
    /// Нажали — это место; nil — просто слова.
    var place: AppPlace?
}

/// Ярлык над окном комнаты, которая ждёт приёмки.
struct HomeHeroTag: Equatable {
    let text: String, pane: Int
    /// На сколько поднят снимок в карточке — в единицах снимка.
    static let lift = 235.0
}

/// Снимок дома или макет квартиры во всю ширину, под шапкой. На светлой теме и на iPad — карточкой в колонке.
struct HomeHero<Scene: View>: View {
    /// Снимок уходит под часы и шапку.
    let bleeds: Bool
    /// Светлый снимок (квартира): шапке нужна тень погуще.
    var bright = false
    var chip: HomeHeroChip?
    var tag: HomeHeroTag?
    /// Сколько объектов и какой открыт: точки внизу, смахивание меняет объект.
    var pages = 0
    var page = 0
    var turn: (Int) -> Void = { _ in }
    let scene: Scene

    init(bleeds: Bool, bright: Bool = false, chip: HomeHeroChip? = nil, tag: HomeHeroTag? = nil, pages: Int = 0, page: Int = 0, turn: @escaping (Int) -> Void = { _ in },
         @ViewBuilder scene: () -> Scene) {
        self.bleeds = bleeds
        self.bright = bright
        self.chip = chip
        self.tag = tag
        self.pages = pages
        self.page = page
        self.turn = turn
        self.scene = scene()
    }

    var body: some View {
        Color.clear
            .aspectRatio(bleeds ? 390 / 306 : 390 / 236, contentMode: .fit)
            .overlay { scene }
            .overlay { shade.allowsHitTesting(false) }
            .overlay { GeometryReader { box in marks(box.size) }.allowsHitTesting(false) }
            .overlay(alignment: .bottom) { bottom }
            .clipShape(RoundedRectangle(cornerRadius: bleeds ? 0 : Theme.Radius.hero, style: .continuous))
            .simultaneousGesture(DragGesture(minimumDistance: 28).onEnded { drag in
                guard pages > 1, abs(drag.translation.width) > 60, abs(drag.translation.width) > abs(drag.translation.height) * 1.6 else { return }
                turn(drag.translation.width < 0 ? 1 : -1)
            })
    }

    @ViewBuilder private var shade: some View {
        if bleeds {
            ZStack {
                LinearGradient(stops: [.init(color: Color.black.opacity(bright ? 0.78 : 0.62), location: 0), .init(color: Color.black.opacity(bright ? 0.62 : 0.4), location: bright ? 0.3 : 0.2), .init(color: Color.black.opacity(0), location: bright ? 0.55 : 0.42)],
                               startPoint: .top, endPoint: .bottom)
                LinearGradient(stops: [.init(color: Theme.background.opacity(0), location: 0.68), .init(color: Theme.background, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
        } else if chip != nil || pages > 1 {
            LinearGradient(colors: [Color.black.opacity(0), Color.black.opacity(0.45)], startPoint: .center, endPoint: .bottom)
        }
    }

    @ViewBuilder private func marks(_ size: CGSize) -> some View {
        if let tag {
            let k = size.width / 390 * 0.37
            let x = HomePanes.center(tag.pane).x * k - size.width / 39
            // У нижнего края окна: сверху метка легла бы на имя объекта в шапке.
            let y = (HomePanes.bottom(tag.pane) - (bleeds ? 0 : HomeHeroTag.lift)) * k
            Text(verbatim: tag.text).font(.footnote.weight(.semibold)).foregroundStyle(Theme.onAccent).lineLimit(1)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Theme.sceneAccent, in: Capsule())
                .fixedSize()
                .position(x: min(max(x, 90), size.width - 90), y: min(max(16, y + 6), size.height - 60))
        }
    }

    private var bottom: some View {
        VStack(spacing: 12) {
            if let place = chip?.place {
                PlaceLink(place: place) { words }.buttonStyle(PressScaleStyle(scale: 0.96))
            } else {
                words.allowsHitTesting(false).accessibilityHidden(true)
            }
            if pages > 1 {
                HStack(spacing: 7) {
                    ForEach(0..<pages, id: \.self) { index in
                        Capsule().fill(index == page ? Theme.sceneAccent : Theme.onScene.opacity(0.4)).frame(width: index == page ? 20 : 6, height: 6)
                    }
                }
                .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .padding(.bottom, 14).padding(.horizontal, 16)
    }

    @ViewBuilder private var words: some View {
        if let chip {
            Label { Text(verbatim: chip.text).font(.subheadline.weight(.semibold)) } icon: {
                Image(systemName: chip.symbol).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.sceneAccent)
            }
            .foregroundStyle(Theme.onScene)
            .lineLimit(1)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(Theme.photoTag.opacity(0.78), in: Capsule())
            .frame(minHeight: chip.place == nil ? nil : 44)
            .contentShape(Rectangle())
        }
    }
}

// MARK: - «Окно крупно»

/// Что за окном: у новичка — возможность приложения с роликом, дальше — своя комната.
struct HomePeek: Identifiable, Equatable {
    enum Page: Equatable { case feature(Int), room(UUID) }
    var page: Page
    var id: String {
        switch page {
        case .feature: return "feature"
        case .room: return "room"
        }
    }
}

/// Девять окон новичка: что показать за каждым и куда ведёт «Попробовать».
struct HomeWindow {
    let spot: AppPlace
    let clip: String
    /// Русский ключ.
    let note: String

    /// Название — то же, что на экране функции.
    var title: String { AppCatalog.function(spot)?.title ?? "" }

    static let all: [HomeWindow] = [
        HomeWindow(spot: .scanRoom, clip: "home-walk", note: "План комнаты камерой за 2 минуты"),
        HomeWindow(spot: .designPhoto, clip: "clip-design", note: "Ваша комната в новом стиле"),
        HomeWindow(spot: .walk, clip: "home-living", note: "Пройтись по дому до начала ремонта"),
        HomeWindow(spot: .price, clip: "home-smeta", note: "Работы и материалы по вашим размерам"),
        HomeWindow(spot: .shopping, clip: "home-cart", note: "Что купить и где дешевле"),
        HomeWindow(spot: .scanReceipt, clip: "home-receipt", note: "Сняли чек — расход записался сам"),
        HomeWindow(spot: .findMaster, clip: "home-crew", note: "Найти, сравнить цены и позвать"),
        HomeWindow(spot: .contracts, clip: "home-contract", note: "Составить и подписать с мастером"),
        HomeWindow(spot: .nika, clip: "home-nika", note: "Спросите или прикажите голосом"),
    ]

    /// Что уже смотрели: номера окон через запятую.
    static let seenKey = "home.windows"
    static func seen(_ saved: String) -> Set<Int> { Set(saved.split(separator: ",").compactMap { Int($0) }.filter(all.indices.contains)) }
    static func save(_ seen: Set<Int>) -> String { seen.sorted().map(String.init).joined(separator: ",") }
}

struct HomePeekView: View {
    let start: HomePeek
    /// Комнаты по порядку окон.
    let rooms: [UUID]
    let states: [UUID: RoomWorkState]
    /// Закрыть; место — если нажали «Открыть» или «Попробовать».
    let close: (AppPlace?) -> Void

    @EnvironmentObject private var store: AppStore
    @AppStorage(HomeWindow.seenKey) private var seenWindows = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var page: HomePeek.Page
    @State private var shown = false

    init(start: HomePeek, rooms: [UUID], states: [UUID: RoomWorkState], close: @escaping (AppPlace?) -> Void) {
        self.start = start
        self.rooms = rooms
        self.states = states
        self.close = close
        _page = State(initialValue: start.page)
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { box in
                picture.frame(width: box.size.width, height: max(0, box.size.height - (scheme == .light && isRoom ? 18 : 0))).clipped()
                    .overlay {
                        // В светлой теме снимок комнаты — своя карточка: растворять её низ не нужно.
                        if !(scheme == .light && isRoom) {
                            LinearGradient(stops: [.init(color: Theme.background.opacity(0), location: 0.62), .init(color: Theme.background, location: 0.99)],
                                           startPoint: .top, endPoint: .bottom)
                        }
                    }
            }
            .ignoresSafeArea(edges: .top)
            .id(pageKey)
            .transition(.opacity)
            words
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) {
            CircleGlassButton("xmark", label: "Закрыть", tone: .dark) { leave(nil) }.padding(.trailing, 20).padding(.top, 8)
        }
        .background { Theme.background.ignoresSafeArea() }
        .opacity(shown ? 1 : 0)
        .onAppear {
            mark()
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.35)) { shown = true }
        }
        .accessibilityAction(.escape) { leave(nil) }
    }

    private var isRoom: Bool { if case .room = page { return true } else { return false } }

    private var pageKey: String {
        switch page {
        case .feature(let index): return "f\(index)"
        case .room(let id): return id.uuidString
        }
    }

    @ViewBuilder private var picture: some View {
        switch page {
        case .feature(let index):
            let clip = HomeWindow.all[index].clip
            if clip.hasPrefix("clip-") {
                LiveClipView(clip, active: !reduceMotion) { CarouselPhoto(name: LiveClips.poster(for: clip), maxPixel: 1200) }
            } else {
                MaketClipPicture(clip: clip)
            }
        case .room(let id): MaketRoomPicture(planID: id, whole: true)
        }
    }

    private var words: some View {
        VStack(spacing: 18) {
            VStack(spacing: 6) {
                Text(verbatim: title).maketFont(30, .semibold, relativeTo: .title).tracking(-0.9).foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: note).font(.body).foregroundStyle(Theme.muted)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            if case .feature(let index) = page { nine(index) }
            VStack(spacing: 10) {
                Button { Haptics.tap(); leave(place) } label: { MaketButtonFace(title: button, kind: .primary) }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                Button { Haptics.tap(); step() } label: { MaketButtonFace(title: second, kind: .second) }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
            }
        }
        .padding(.horizontal, 20).padding(.bottom, 12)
        .readableWidth(560)
    }

    /// Девять окошек: какие уже смотрели.
    private func nine(_ now: Int) -> some View {
        HStack(spacing: 7) {
            ForEach(HomeWindow.all.indices, id: \.self) { index in
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(index == now || seen.contains(index) ? Theme.fill : Theme.track)
                    .frame(width: index == now ? 18 : 10, height: 14)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: String(format: "Открыто окон: %1$lld из %2$lld".tr, seen.count, HomeWindow.all.count)))
    }

    private var seen: Set<Int> { HomeWindow.seen(seenWindows) }

    // MARK: Слова

    private var plan: FloorPlan? {
        guard case .room(let id) = page else { return nil }
        return store.floorPlans.first { $0.id == id }
    }

    private var title: String {
        switch page {
        case .feature(let index): return HomeWindow.all[index].title.tr
        case .room: return plan?.name.tr ?? ""
        }
    }

    private var note: String {
        switch page {
        case .feature(let index): return HomeWindow.all[index].note.tr
        case .room(let id):
            let state = states[id] ?? .notStarted
            let area = plan.map { Units.area($0.area, digits: 1) } ?? ""
            let next = state == .notStarted ? plan.flatMap { store.roomSteps()[$0.id] }.map { $0.short.tr } : state.title.tr
            return [area, next ?? state.title.tr].filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }

    private var button: String {
        switch page {
        case .feature: return "Попробовать"
        case .room(let id): return states[id] == .done ? "Проверить и принять" : "Открыть комнату"
        }
    }

    private var place: AppPlace {
        switch page {
        case .feature(let index): return HomeWindow.all[index].spot
        case .room(let id): return states[id] == .done ? .acceptRoom(id) : .room(id)
        }
    }

    private var second: String {
        switch page {
        case .feature: return nextWindow == nil ? "Посмотреть на дом" : "Следующее окно"
        case .room: return rooms.count > 1 ? "Следующая комната" : "Вернуться к дому"
        }
    }

    // MARK: Дальше и закрыть

    private var nextWindow: Int? {
        guard case .feature(let now) = page else { return nil }
        let count = HomeWindow.all.count
        return (1..<count).map { (now + $0) % count }.first { !seen.contains($0) }
    }

    private func step() {
        switch page {
        case .feature:
            guard let next = nextWindow else { return leave(nil) }
            turn(to: .feature(next))
        case .room(let id):
            guard rooms.count > 1, let index = rooms.firstIndex(of: id) else { return leave(nil) }
            turn(to: .room(rooms[(index + 1) % rooms.count]))
        }
    }

    private func turn(to next: HomePeek.Page) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { page = next }
        mark()
    }

    private func mark() {
        guard case .feature(let index) = page else { return }
        seenWindows = HomeWindow.save(seen.union([index]))
    }

    private func leave(_ place: AppPlace?) {
        withAnimation(reduceMotion ? nil : .easeIn(duration: 0.2)) { shown = false }
        Task {
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 200))
            close(place)
        }
    }
}

// MARK: - «Пока вас не было»

/// Кружки новостей: жёлтое кольцо — ещё не смотрели.
struct HomeStoriesRow: View {
    let stories: [HomeStory]
    let seen: Set<String>
    let open: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Пока вас не было").font(.subheadline.weight(.medium)).foregroundStyle(Theme.muted).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) {
                HStack(spacing: 18) {
                    ForEach(Array(stories.enumerated()), id: \.element.id) { index, story in
                        Button { Haptics.tap(); open(index) } label: { face(story) }.buttonStyle(PressScaleStyle(scale: 0.96))
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
        }
    }

    private func face(_ story: HomeStory) -> some View {
        HStack(spacing: 10) {
            StoryPicture(story: story, pixels: 200, playing: false)
                .frame(width: 42, height: 42).clipShape(Circle())
                .padding(3)
                .overlay { Circle().strokeBorder(seen.contains(story.id) ? Theme.track : Theme.fill, lineWidth: 2) }
            Text(verbatim: story.label).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                .frame(maxWidth: 130, alignment: .leading).fixedSize()
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Фото мастера, а без него — ролик про то же.
private struct StoryPicture: View {
    let story: HomeStory
    var pixels: CGFloat = 1400
    var playing = true

    var body: some View {
        if let photo = story.photo {
            Color.clear.overlay { ProjectPhotoByID(id: photo, maxPixel: pixels) }.clipped()
        } else {
            // На весь экран — большой ролик: маленький от плитки расплывётся.
            MaketClipPicture(clip: playing ? "home-crew" : "shelf-" + story.clip, playing: playing)
        }
    }
}

/// Новость на весь экран: сама листается, касание слева и справа — назад и дальше.
struct HomeStoryView: View {
    let stories: [HomeStory]
    let onSeen: (String) -> Void
    let close: (AppPlace?) -> Void
    @State private var index: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    init(stories: [HomeStory], start: Int, onSeen: @escaping (String) -> Void, close: @escaping (AppPlace?) -> Void) {
        self.stories = stories
        self.onSeen = onSeen
        self.close = close
        _index = State(initialValue: min(max(start, 0), max(stories.count - 1, 0)))
    }

    var body: some View {
        let story = stories[index]
        ZStack(alignment: .bottom) {
            Color.black.ignoresSafeArea()
            // Снимок шире экрана не раздвигает страницу: он лежит поверх пустого места её размера.
            Color.clear.overlay { StoryPicture(story: story) }.clipped().ignoresSafeArea().id(story.id).transition(.opacity)
            LinearGradient(stops: [.init(color: Color.black.opacity(0.5), location: 0), .init(color: Color.black.opacity(0), location: 0.2),
                                   .init(color: Color.black.opacity(0), location: 0.5), .init(color: Color.black.opacity(0.92), location: 0.9)],
                           startPoint: .top, endPoint: .bottom).ignoresSafeArea().allowsHitTesting(false)
            HStack(spacing: 0) {
                Color.clear.contentShape(Rectangle()).onTapGesture { step(-1) }
                Color.clear.contentShape(Rectangle()).onTapGesture { step(1) }
            }
            .accessibilityHidden(true)
            words(story)
        }
        .overlay(alignment: .top) { top }
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .task(id: index) {
            onSeen(story.id)
            guard !reduceMotion, !voiceOver else { return }
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled, index < stories.count - 1 { step(1) }
        }
        .accessibilityAction(.escape) { close(nil) }
    }

    private var top: some View {
        VStack(alignment: .trailing, spacing: 12) {
            HStack(spacing: 5) {
                ForEach(stories.indices, id: \.self) { Capsule().fill($0 <= index ? Theme.sceneAccent : Theme.onScene.opacity(0.3)).frame(height: 3) }
            }
            .accessibilityHidden(true)
            CircleGlassButton("xmark", label: "Закрыть", tone: .dark) { close(nil) }
        }
        .padding(.horizontal, 16).padding(.top, 10)
    }

    private func words(_ story: HomeStory) -> some View {
        VStack(spacing: 8) {
            Text(verbatim: [story.who, story.date.formatted(.dateTime.day().month().hour().minute())].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.subheadline).foregroundStyle(Theme.onScene.opacity(0.75))
            Text(verbatim: story.title).maketFont(28, .semibold, relativeTo: .title).tracking(-0.8).foregroundStyle(Theme.onScene)
                .lineLimit(4).minimumScaleFactor(0.7).multilineTextAlignment(.center)
            Button { Haptics.tap(); close(story.open) } label: { MaketButtonFace(title: story.button, kind: .primary) }
                .buttonStyle(PressScaleStyle(scale: 0.98)).padding(.top, 10)
        }
        .padding(.horizontal, 20).padding(.bottom, 14)
        .readableWidth(560)
    }

    private func step(_ by: Int) {
        let next = index + by
        guard stories.indices.contains(next) else { return by > 0 ? close(nil) : () }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { index = next }
    }
}
