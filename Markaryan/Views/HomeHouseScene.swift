import SwiftUI

// MARK: - Дом с окнами: живая картинка «Главной» и ролик за каждым окном
// Дом один и тот же у новичка и в разгар ремонта. Живёт по часам телефона: вечером окна загораются по одному, днём светится то, у
// которого сейчас огонёк. Где на снимке окна и время суток — Core/HomeHouse.swift.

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

extension Theme {
    /// Тёплый свет из окна вечером.
    static let windowGlow = Theme.rgb(0xFFB52E)
}

/// Снимок дома: тёмные окна, поверх — те же окна со светом, на них точки. `zoom` — подлететь к окну.
private struct HouseScene: View {
    let time: HouseTime
    /// Окна, в которых горит свет.
    let lit: Set<Int>
    /// У какого окна жёлтый огонёк.
    let spot: Int
    let zoom: Int?
    /// Свет вечером чуть дышит: с каждым шагом огонька — то темнее, то ярче.
    let dim: Bool
    /// Насколько поднять снимок: в карточке пониже сразу видно окна, а не сосны.
    let lift: Double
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
    }

    private var anchor: UnitPoint {
        guard let zoom else { return .center }
        let c = HomePanes.center(zoom)
        return UnitPoint(x: c.x / HomePanes.width, y: c.y / HomePanes.height)
    }

    /// Окно, к которому подлетели, встаёт в середину.
    private func pull(_ k: Double, _ size: CGSize, _ shift: CGPoint) -> CGSize {
        guard let zoom else { return .zero }
        let c = HomePanes.center(zoom)
        return CGSize(width: size.width / 2 - (c.x * k + shift.x), height: size.height * 0.56 - (c.y * k + shift.y))
    }

    private func picture(_ k: Double) -> some View {
        ZStack(alignment: .topLeading) {
            Image(time.pictures.plain).resizable()
            Group {
                // Вечером свет ложится и на стену вокруг окна.
                if time == .evening { each { $0.fill(Theme.windowGlow.opacity(0.5)).blur(radius: 22 * k) } }
                Image(time.pictures.lit).resizable().mask { each { $0 } }
            }
            .opacity(dim ? 0.84 : 1)
            // Не `repeatForever`: бесконечная анимация подхватывает и размер снимка, и свет «отлетает» от окон.
            .animation(.easeInOut(duration: 2.8), value: dim)
            ZStack(alignment: .topLeading) {
                ForEach(HomePanes.panes.indices, id: \.self) { pane in
                    let at = HomePanes.center(pane)
                    HouseDot(lit: pane == spot).position(x: at.x * k, y: at.y * k)
                }
            }
            .opacity(zoom == nil ? 1 : 0)
        }
        .frame(width: HomePanes.width * k, height: HomePanes.height * k)
        .accessibilityHidden(true)
    }

    /// Каждое стекло гаснет и загорается само по себе.
    private func each<Pane: View>(@ViewBuilder _ pane: @escaping (PanesShape) -> Pane) -> some View {
        ZStack {
            ForEach(HomePanes.panes.indices, id: \.self) { index in
                pane(PanesShape(panes: [HomePanes.panes[index]])).opacity(lit.contains(index) ? 1 : 0)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.9), value: lit)
            }
        }
    }
}

/// Точка «сюда можно нажать»: белая маленькая, у окна с огоньком — жёлтая и больше.
private struct HouseDot: View {
    let lit: Bool

    var body: some View {
        let tint = lit ? Theme.sceneAccent : Theme.onScene, side: CGFloat = lit ? 20 : 11
        Circle().fill(tint)
            .frame(width: side, height: side)
            .background { Circle().fill(tint.opacity(lit ? 0.34 : 0.26)).padding(lit ? -12 : -7) }
            .shadow(color: lit ? Theme.windowGlow.opacity(0.75) : Color.clear, radius: 16)
            .animation(.easeInOut(duration: 0.5), value: lit)
    }
}

/// Дом чуть сдвигается вслед за наклоном телефона. Датчика нет или включено «Уменьшение движения» — просто стоит.
private struct TiltShift<Content: View>: View {
    let active: Bool
    let content: Content
    @State private var shift = CGSize.zero
    /// Как телефон держат сейчас: сдвиг считается от этого, а не от стола.
    @State private var rest: SIMD3<Double>?
    @State private var sensor = LevelSensor()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(active: Bool, @ViewBuilder content: () -> Content) {
        self.active = active
        self.content = content()
    }

    var body: some View {
        content
            .scaleEffect(1.04)
            .offset(shift)
            .onChange(of: active && !reduceMotion, initial: true) { _, on in if on { start() } else { stop() } }
            .onDisappear { stop() }
    }

    private func start() {
        rest = nil
        sensor.start { sample in
            let now = sample.gravity, base = rest ?? now
            rest = base + (now - base) * 0.012
            let next = CGSize(width: limit((now.x - base.x) * -34, 7), height: limit((now.y - base.y) * 26, 6))
            guard abs(next.width - shift.width) + abs(next.height - shift.height) > 0.35 else { return }
            withAnimation(.interactiveSpring(response: 0.35, dampingFraction: 0.86)) { shift = next }
        }
    }

    private func stop() {
        sensor.stop()
        withAnimation(.easeOut(duration: 0.3)) { shift = .zero }
    }

    private func limit(_ value: Double, _ most: Double) -> Double { min(max(value, -most), most) }
}

// MARK: - Верх «Главной»

/// Дом во всю ширину под шапкой (на светлой теме и на iPad — карточкой). Огонёк обходит окна по очереди, под домом — что за ними.
struct HomeHouse: View {
    /// Окно, к которому подлетели.
    let zoom: Int?
    /// Страница на экране, и поверх неё ничего не открыто.
    let active: Bool
    /// Нажали на окно или на плашку с его названием.
    let open: (Int) -> Void

    @Environment(\.heroBleeds) private var bleeds
    @Environment(\.heroShort) private var short
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var time = HomeHouse.now
    @State private var lit: Set<Int> = []
    @State private var spot = HomeWindow.first
    @State private var dim = false

    /// Время суток сейчас.
    private static var now: HouseTime {
        #if DEBUG
        if let hour = HomeDemo.hour { return HouseTime(hour: hour) }
        #endif
        return HouseTime(hour: Calendar.current.component(.hour, from: .now))
    }

    /// Высота на экране шириной 390 и на сколько поднят снимок.
    private var frame: (tall: CGFloat, lift: Double) {
        if bleeds { return short ? (336, 100) : (392, 0) }
        return width == .regular ? (270, 200) : (320, 140)
    }

    var body: some View {
        Color.clear
            .aspectRatio(390 / frame.tall, contentMode: .fit)
            .overlay {
                TiltShift(active: active && zoom == nil) {
                    HouseScene(time: time, lit: lit, spot: spot, zoom: zoom, dim: dim, lift: frame.lift) { pane in
                        spot = pane
                        open(pane)
                    }
                }
            }
            .overlay { shade.allowsHitTesting(false) }
            .overlay(alignment: .bottom) { chip }
            .clipShape(RoundedRectangle(cornerRadius: bleeds ? 0 : Theme.Radius.hero, style: .continuous))
            .task(id: active) { if active { await live() } }
            .onDisappear { lit = [] }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Дом с окнами: что умеет приложение"))
            .accessibilityChildren {
                VStack { ForEach(HomeWindow.all.indices, id: \.self) { index in Button(HomeWindow.all[index].title.tr) { open(index) } } }
            }
    }

    @ViewBuilder private var shade: some View {
        if bleeds {
            ZStack {
                LinearGradient(stops: [.init(color: Color.black.opacity(0.62), location: 0), .init(color: Color.black.opacity(0), location: 0.32)],
                               startPoint: .top, endPoint: .bottom)
                LinearGradient(stops: [.init(color: Theme.background.opacity(0), location: 0.62), .init(color: Theme.background, location: 0.985)],
                               startPoint: .top, endPoint: .bottom)
            }
        } else {
            LinearGradient(stops: [.init(color: Color.black.opacity(0), location: 0.6), .init(color: Color.black.opacity(0.5), location: 1)],
                           startPoint: .top, endPoint: .bottom)
        }
    }

    /// Как называется окно с огоньком; касание открывает его.
    private var chip: some View {
        Button { open(spot) } label: {
            HStack(spacing: 10) {
                Circle().fill(Theme.sceneAccent).frame(width: 9, height: 9)
                Text(HomeWindow.all[spot].title.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.onScene).lineLimit(1)
                    .id(spot)
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(y: 7)), removal: .identity))
            }
            .padding(.horizontal, 20).frame(minHeight: 46)
            .background(Theme.photoTag.opacity(0.85), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .opacity(zoom == nil ? 1 : 0)
        .padding(.bottom, bleeds ? 26 : 16).padding(.horizontal, 16)
    }

    // MARK: Живёт

    /// Вечером окна загораются одно за другим, потом огонёк начинает обход.
    private func live() async {
        time = HomeHouse.now
        if time != .evening {
            lit = [spot]
        } else if reduceMotion {
            lit = Set(HomePanes.panes.indices)
        } else if lit.count < HomePanes.panes.count {
            guard await pause(500) else { return }
            for pane in HomePanes.lighting {
                lit.insert(pane)
                guard await pause(230) else { return }
            }
        }
        // Чтение вслух и «Уменьшение движения»: огонёк стоит.
        guard !reduceMotion, !voiceOver else { return }
        while await pause(3_000) {
            withAnimation(.easeOut(duration: 0.45)) { spot = HomePanes.next(after: spot) }
            if time == .evening { dim.toggle() } else { lit = [spot] }
        }
    }

    /// false — страница ушла с экрана.
    private func pause(_ ms: Int) async -> Bool {
        try? await Task.sleep(for: .milliseconds(ms))
        return !Task.isCancelled
    }
}

// MARK: - Что за окнами

/// Девять окон — девять функций: по одной за каждым. Порядок — номера окон на снимке (`HomePanes.panes`).
struct HomeWindow {
    let spot: AppPlace
    let clip: String
    /// Русские ключи.
    let title: String
    let note: String

    static let all: [HomeWindow] = [
        HomeWindow(spot: .scanRoom, clip: "home-walk", title: "Снять комнату", note: "План и размеры камерой за 2 минуты"),
        HomeWindow(spot: .scanReceipt, clip: "home-receipt", title: "Проверить чек", note: "Сняли чек, трата записалась сама"),
        HomeWindow(spot: .designPhoto, clip: "clip-design", title: "Новый дизайн", note: "Ваша комната в другом стиле"),
        HomeWindow(spot: .walk, clip: "home-living", title: "Прогулка по дому", note: "Пройтись ещё до ремонта"),
        HomeWindow(spot: .price, clip: "home-smeta", title: "Цена ремонта", note: "Работы и материалы по вашим размерам"),
        HomeWindow(spot: .ruler, clip: "home-tape", title: "Рулетка", note: "Длина и высота камерой"),
        HomeWindow(spot: .findMaster, clip: "home-crew", title: "Найти мастера", note: "Сравнить цены и позвать"),
        HomeWindow(spot: .contracts, clip: "home-contract", title: "Договор", note: "Составить и подписать с мастером"),
        HomeWindow(spot: .shopping, clip: "home-cart", title: "Закупка", note: "Что купить и где дешевле"),
    ]

    /// С какого окна огонёк начинает.
    static let first = 2

    /// Живые карточки под домом: окно и короткое «что я получу».
    static let cards: [(window: Int, title: String)] = [(2, "Увидеть ремонт"), (4, "Узнать цену"), (6, "Найти мастера"), (5, "Измерить")]
}

/// Ролик функции на всю отведённую площадь.
struct HomeWindowClip: View {
    let clip: String
    var pixels = 700

    var body: some View {
        if clip.hasPrefix("clip-") {
            TileClipView(clip) { CarouselPhoto(name: LiveClips.poster(for: clip), maxPixel: pixels) }.accessibilityHidden(true)
        } else {
            MaketClipPicture(clip: clip)
        }
    }
}

/// Какое окно открыто.
struct HomePeek: Identifiable, Equatable {
    let window: Int
    var id: Int { window }
}

/// Ролик за окном во весь экран: что это, «Попробовать» и следующее окно.
struct HomePeekView: View {
    /// Закрыть; место — если нажали «Попробовать».
    let close: (AppPlace?) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var window: Int
    @State private var shown = false

    init(start: HomePeek, close: @escaping (AppPlace?) -> Void) {
        self.close = close
        _window = State(initialValue: start.window)
    }

    private var item: HomeWindow { HomeWindow.all[window] }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { box in
                HomeWindowClip(clip: item.clip, pixels: 1200).frame(width: box.size.width, height: box.size.height).clipped()
                    .overlay {
                        LinearGradient(stops: [.init(color: Theme.background.opacity(0), location: 0.62), .init(color: Theme.background, location: 0.99)],
                                       startPoint: .top, endPoint: .bottom)
                    }
            }
            .ignoresSafeArea(edges: .top)
            .id(window)
            .transition(.opacity)
            words
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) {
            CircleGlassButton("xmark", label: "Закрыть", tone: .dark) { leave(nil) }.padding(.trailing, 20).padding(.top, 8)
        }
        .background { Theme.background.ignoresSafeArea() }
        .opacity(shown ? 1 : 0)
        .onAppear { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.35)) { shown = true } }
        .accessibilityAction(.escape) { leave(nil) }
    }

    private var words: some View {
        VStack(spacing: 18) {
            VStack(spacing: 6) {
                Text(item.title.tr).maketFont(34, .semibold, relativeTo: .largeTitle).tracking(-1.1).foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(verbatim: item.note.tr.held).font(.title3).foregroundStyle(Theme.inkSecondary)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 10) {
                Button { Haptics.tap(); leave(item.spot) } label: { MaketButtonFace(title: "Попробовать", kind: .primary) }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                Button { Haptics.tap(); step() } label: { MaketButtonFace(title: "Следующее окно", kind: .second) }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
            }
        }
        .padding(.horizontal, 20).padding(.bottom, 12)
        .readableWidth(560)
    }

    private func step() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) { window = (window + 1) % HomeWindow.all.count }
    }

    private func leave(_ place: AppPlace?) {
        withAnimation(reduceMotion ? nil : .easeIn(duration: 0.2)) { shown = false }
        Task {
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 200))
            close(place)
        }
    }
}
