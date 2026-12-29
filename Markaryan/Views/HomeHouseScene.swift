import SwiftUI

// MARK: - Дом с окнами: первый экран «Главной»
// Дом один и тот же у новичка и в разгар ремонта. Живёт по часам телефона: вечером окна загораются по одному, днём светится то, у
// которого сейчас огонёк. За каждым окном — свой экран историй (`HomeShow.windows`). Где на снимке окна — Core/HomeHouse.swift.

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
    let onPane: (Int) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { box in
            // Снимок закрывает экран по ширине и верхние две трети по высоте; окна — в верхней половине, над словами.
            let k = max(box.size.width / HomePanes.width * 1.1, box.size.height * 0.64 / HomePanes.height)
            let shift = CGPoint(x: (box.size.width - HomePanes.width * k) * 0.62, y: min(0, box.size.height * 0.4 - 580 * k))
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
        // Низ снимка тает в фоне, а не обрывается чертой за заголовком.
        .mask { LinearGradient(stops: [.init(color: .black, location: 0.84), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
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
    /// Один на экран: вид пересоздаётся на каждой перерисовке дома, датчик — нет.
    @State private var sensor: LevelSensor?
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
        let sensor = self.sensor ?? LevelSensor()
        self.sensor = sensor
        sensor.start { sample in
            let now = sample.gravity, base = rest ?? now
            rest = base + (now - base) * 0.012
            let next = CGSize(width: limit((now.x - base.x) * -34, 7), height: limit((now.y - base.y) * 26, 6))
            guard abs(next.width - shift.width) + abs(next.height - shift.height) > 0.35 else { return }
            withAnimation(.interactiveSpring(response: 0.35, dampingFraction: 0.86)) { shift = next }
        }
    }

    private func stop() {
        sensor?.stop()
        withAnimation(.easeOut(duration: 0.3)) { shift = .zero }
    }

    private func limit(_ value: Double, _ most: Double) -> Double { min(max(value, -most), most) }
}

// MARK: - Весь экран

/// Дом во весь экран. Огонёк обходит окна по очереди; касание окна подлетает к нему и открывает его экран.
struct HomeHouse: View {
    /// Окно, к которому подлетели.
    let zoom: Int?
    /// Экран на виду, и поверх него ничего не открыто.
    let active: Bool
    let open: (Int) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var time = HomeHouse.now
    @State private var lit: Set<Int> = []
    /// С большого окна посередине огонёк начинает.
    @State private var spot = 2
    @State private var dim = false

    /// Время суток сейчас.
    private static var now: HouseTime {
        #if DEBUG
        if let hour = HomeDemo.hour { return HouseTime(hour: hour) }
        #endif
        return HouseTime(hour: Calendar.current.component(.hour, from: .now))
    }

    var body: some View {
        TiltShift(active: active && zoom == nil) {
            HouseScene(time: time, lit: lit, spot: spot, zoom: zoom, dim: dim) { pane in
                Haptics.tap()
                spot = pane
                open(pane)
            }
        }
        .task(id: active) { if active { await live() } else { await settle() } }
        .onDisappear { lit = [] }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Дом с окнами: что умеет приложение"))
        .accessibilityChildren {
            VStack { ForEach(HomeShow.windows.indices, id: \.self) { index in Button(HomeShow.windows[index].title.tr) { open(index) } } }
        }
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

    /// Дом закрыт листом или Никой: вечером свет всё равно горит во всех окнах.
    private func settle() async {
        time = HomeHouse.now
        guard time == .evening, lit.count < HomePanes.panes.count, await pause(900) else { return }
        lit = Set(HomePanes.panes.indices)
    }

    /// false — страница ушла с экрана.
    private func pause(_ ms: Int) async -> Bool {
        try? await Task.sleep(for: .milliseconds(ms))
        return !Task.isCancelled
    }
}
