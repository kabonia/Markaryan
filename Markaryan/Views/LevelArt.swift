import SwiftUI

// MARK: - Рисунок уровня: жёлтое тело, графитовые торцы, стеклянная колба и пузырёк
// Всё рисуется кодом (Canvas), без картинок: любой размер, инструмент один и тот же днём и вечером — меняется только
// страница вокруг. Телефон и есть уровень: тело — во всю его длину, торцы — на его концах, колба всегда лежит
// горизонтально. Ровно — тело становится зелёным: видно издалека и без чтения.
// Стоят на месте тело, колба, риски и блик; движется только готовый пузырёк — рисовать кадр заново не нужно.

/// Где что на инструменте. Размеры — от свободного места: iPhone SE, iPad и телефон на боку живут по одним правилам.
struct LevelPlan: Equatable {
    let size: CGSize
    /// Круглый глазок (телефон лежит) или трубка.
    let round: Bool
    /// Телефон на боку: число слева от колбы, что делать — справа.
    let wide: Bool
    /// Толщина графитового торца.
    let cap: CGFloat
    /// Стекло: капсула трубки или круг глазка.
    let glass: CGRect
    let bubble: CGSize
    /// Место для числа и подписи; у высокого тела тут же и подсказка.
    let number: CGRect
    /// Подсказка на боку; у высокого тела — то же место, что у числа.
    let note: CGRect
    /// Кегль числа.
    let digits: CGFloat

    /// Поле графитового окна вокруг трубки и кольца вокруг глазка.
    static let recess: CGFloat = 12
    /// Высота плашки «Поднимите левый край» и подписи под числом.
    static let pill: CGFloat = 42
    static let caption: CGFloat = 26

    init(size: CGSize, round: Bool, wide: Bool) {
        self.size = size
        self.round = round
        self.wide = wide
        cap = min(max((wide ? size.width : size.height) * 0.055, 18), 32)
        if wide {
            // Задержали плашмя, а смотрят на боку, — глазок стоит посередине длинного тела.
            let eye = max(min(size.height - Self.recess * 2 - 36, size.width * 0.30), 80)
            let height = round ? eye : min(size.height * 0.40, 84), width = round ? eye : min(size.width * 0.36, 380)
            glass = CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
            bubble = round ? CGSize(width: eye * 0.27, height: eye * 0.27) : CGSize(width: min(height * 1.7, width * 0.42), height: height * 0.72)
            let side = max(glass.minX - Self.recess - cap - 26, 60), tall = max(size.height - 36, 40)
            number = CGRect(x: cap + 14, y: 18, width: side, height: tall)
            note = CGRect(x: size.width - cap - 14 - side, y: 18, width: side, height: tall)
            digits = max(min(side * 0.40, tall * 0.46, 92), 30)
            return
        }
        let free = size.height - cap * 2
        if round {
            // Под глазком всегда должны поместиться число и подсказка — даже на iPhone SE с увеличенным экраном.
            let side = max(min(size.width - 76, free * 0.52, free - 142, 320), 76)
            glass = CGRect(x: (size.width - side) / 2, y: cap + Self.recess + min(16, free * 0.035), width: side, height: side)
            bubble = CGSize(width: side * 0.27, height: side * 0.27)
        } else {
            let height = max(min(free * 0.22, 82), 40), width = min(size.width - 76, 460)
            glass = CGRect(x: (size.width - width) / 2, y: cap + Self.recess + min(26, free * 0.06), width: width, height: height)
            bubble = CGSize(width: min(height * 1.7, width * 0.40), height: height * 0.72)
        }
        let top = glass.maxY + Self.recess + 8
        let area = CGRect(x: 22, y: top, width: size.width - 44, height: max(size.height - cap - 10 - top, 40))
        number = area
        note = area
        let rows: CGFloat = round ? Self.pill + 12 : Self.pill + Self.caption + 18
        let across: CGFloat = area.width * (round ? 0.25 : 0.34)
        let limit: CGFloat = round ? 84 : 108
        digits = max(min(area.height - rows, across, limit), 30)
    }

    /// Сколько от середины колбы до крайнего места пузырька.
    var reach: CGSize {
        if round {
            let radius = (glass.width - bubble.width) / 2 - 5
            return CGSize(width: radius, height: radius)
        }
        return CGSize(width: (glass.width - bubble.width) / 2 - glass.height * 0.10, height: 0)
    }

    /// Место пузырька от середины колбы. `place` — −1…1 по осям человека: x вправо, y от себя.
    func offset(_ place: SIMD2<Double>) -> CGSize {
        guard round else {
            // В трубке он прижат к верхней стенке.
            return CGSize(width: CGFloat(min(max(place.x, -1), 1)) * reach.width, height: -glass.height * 0.07)
        }
        let limit = min(1, 1 / max(LevelMath.length(place), 0.0001))
        return CGSize(width: CGFloat(place.x * limit) * reach.width, height: -CGFloat(place.y * limit) * reach.height)
    }

    /// От середины до главной риски: спокойный пузырёк встаёт между рисками с зазором в порог «ровно».
    var gate: CGFloat { bubble.width / 2 + CGFloat(LevelMath.travel(LevelGate.enter)) * reach.width + 2 }
}

enum LevelArt {
    // Краски рисунка: жёлтый и графит — как во всём приложении, жидкость — лайм настоящих колб, зелёный — «в норме».
    private static let yellow = Theme.rgb(0xFFC400)
    private static let ink = Theme.rgb(0x17181A)
    private static let graphite = Theme.rgb(0x1F2124)
    private static let coal = Theme.rgb(0x0F1011)
    private static let steel = Theme.rgb(0x44474C)
    private static let olive = Theme.rgb(0x39460B)

    private static func stops(_ list: [(Color, CGFloat)]) -> Gradient {
        Gradient(stops: list.map { Gradient.Stop(color: $0.0, location: $0.1) })
    }

    /// Сверху вниз по прямоугольнику.
    private static func down(_ rect: CGRect, _ list: [(Color, CGFloat)]) -> GraphicsContext.Shading {
        .linearGradient(stops(list), startPoint: CGPoint(x: rect.midX, y: rect.minY), endPoint: CGPoint(x: rect.midX, y: rect.maxY))
    }

    // MARK: Тело

    /// `lit` — ровно: тело зелёное.
    static func body(_ context: GraphicsContext, _ plan: LevelPlan, lit: Bool) {
        let size = plan.size
        let beam = plan.wide ? CGRect(x: plan.cap * 0.5, y: 2, width: size.width - plan.cap, height: size.height - 4)
            : CGRect(x: 2, y: plan.cap * 0.5, width: size.width - 4, height: size.height - plan.cap)
        // Тень под всем инструментом.
        var under = context
        under.addFilter(.shadow(color: .black.opacity(0.26), radius: 13, x: 0, y: 9))
        under.addFilter(.shadow(color: .black.opacity(0.20), radius: 2, x: 0, y: 2))
        under.fill(Path(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 3, dy: 3), cornerRadius: 16), with: .color(graphite))

        let paint: [(Color, CGFloat)] = lit
            ? [(Theme.rgb(0x2C9158), 0), (Theme.rgb(0x1E7443), 0.16), (Theme.rgb(0x1E7443), 0.66), (Theme.rgb(0x196238), 1)]
            : [(Theme.rgb(0xFFD84E), 0), (yellow, 0.16), (yellow, 0.66), (Theme.rgb(0xF4B600), 1)]
        context.fill(Path(beam), with: down(beam, paint))
        flanges(context, plan, beam: beam, lit: lit)
        caps(context, plan)
    }

    /// Полки профиля вдоль длинных сторон: канавка у каждой, на одной — деления линейки.
    private static func flanges(_ context: GraphicsContext, _ plan: LevelPlan, beam: CGRect, lit: Bool) {
        let depth: CGFloat = 13
        let near = plan.wide ? beam.minY + depth : beam.minX + depth
        let far = plan.wide ? beam.maxY - depth : beam.maxX - depth
        groove(context, plan, beam: beam, at: near, shade: 0, light: 1.5, lit: lit)
        groove(context, plan, beam: beam, at: far, shade: -1.5, light: 0, lit: lit)
        context.fill(ticks(plan, beam: beam, depth: depth), with: .color(lit ? .white.opacity(0.75) : ink.opacity(0.82)))
        // Кромка: сверху на свету, снизу в тени.
        context.stroke(Path(beam.insetBy(dx: 0.75, dy: 0.75)),
                       with: down(beam, [(.white.opacity(0.75), 0), (.white.opacity(0.10), 0.5), (.black.opacity(0.20), 1)]), lineWidth: 1.5)
    }

    private static func groove(_ context: GraphicsContext, _ plan: LevelPlan, beam: CGRect, at place: CGFloat, shade: CGFloat, light: CGFloat, lit: Bool) {
        func line(_ shift: CGFloat) -> Path {
            Path { path in
                path.move(to: plan.wide ? CGPoint(x: beam.minX, y: place + shift) : CGPoint(x: place + shift, y: beam.minY))
                path.addLine(to: plan.wide ? CGPoint(x: beam.maxX, y: place + shift) : CGPoint(x: place + shift, y: beam.maxY))
            }
        }
        context.stroke(line(shade), with: .color(lit ? Theme.rgb(0x11502C) : Theme.rgb(0xE3A900)), lineWidth: 2)
        context.stroke(line(light), with: .color(.white.opacity(lit ? 0.25 : 0.45)), lineWidth: 1)
    }

    /// Деления, как на складном метре: каждое пятое длиннее.
    private static func ticks(_ plan: LevelPlan, beam: CGRect, depth: CGFloat) -> Path {
        Path { path in
            let start = plan.cap + 8, end = (plan.wide ? plan.size.width : plan.size.height) - plan.cap - 8
            let count = Int((end - start) / 7)
            guard count > 0 else { return }
            for index in 0...count {
                let place = start + (end - start) * CGFloat(index) / CGFloat(count)
                let long = index % 5 == 0
                let tall = long ? depth - 4 : depth * 0.38
                let thick: CGFloat = long ? 1.6 : 1
                path.addRect(plan.wide ? CGRect(x: place - thick / 2, y: beam.maxY - tall - 1, width: thick, height: tall)
                                       : CGRect(x: beam.minX + 1, y: place - thick / 2, width: tall, height: thick))
            }
        }
    }

    /// Графитовые торцы: резина с тремя рёбрами.
    private static func caps(_ context: GraphicsContext, _ plan: LevelPlan) {
        let size = plan.size, cap = plan.cap
        let first = CGRect(x: 0, y: 0, width: plan.wide ? cap : size.width, height: plan.wide ? size.height : cap)
        let second = first.offsetBy(dx: plan.wide ? size.width - cap : 0, dy: plan.wide ? 0 : size.height - cap)
        for (rect, isFirst) in [(first, true), (second, false)] {
            let shape = capShape(rect, plan, first: isFirst)
            var cast = context
            cast.addFilter(.shadow(color: .black.opacity(0.35), radius: 3, x: 0, y: plan.wide ? 0 : 2))
            cast.fill(shape, with: down(rect, [(steel, 0), (Theme.rgb(0x2B2D31), 0.22), (ink, 1)]))
            for index in 1...3 {
                let part = CGFloat(index) / 4
                let rib = Path { path in
                    path.move(to: plan.wide ? CGPoint(x: rect.minX + rect.width * part, y: rect.minY + 12)
                                            : CGPoint(x: rect.minX + 14, y: rect.minY + rect.height * part))
                    path.addLine(to: plan.wide ? CGPoint(x: rect.minX + rect.width * part, y: rect.maxY - 12)
                                               : CGPoint(x: rect.maxX - 14, y: rect.minY + rect.height * part))
                }
                context.stroke(rib, with: .color(.black.opacity(0.55)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            }
            context.stroke(capShape(rect.insetBy(dx: 0.6, dy: 0.6), plan, first: isFirst),
                           with: down(rect, [(.white.opacity(0.30), 0), (.white.opacity(0.02), 1)]), lineWidth: 1.2)
        }
    }

    /// Торец: наружные углы скруглены, к телу — почти прямые.
    private static func capShape(_ rect: CGRect, _ plan: LevelPlan, first: Bool) -> Path {
        let big = min(16, plan.cap * 0.62), small: CGFloat = 3
        // По кругу от левого верхнего угла.
        let radii: [CGFloat] = plan.wide ? (first ? [big, small, small, big] : [small, big, big, small])
            : (first ? [big, big, small, small] : [small, small, big, big])
        return Path { path in
            path.move(to: CGPoint(x: rect.minX + radii[0], y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX - radii[1], y: rect.minY))
            path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + radii[1]), control: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - radii[2]))
            path.addQuadCurve(to: CGPoint(x: rect.maxX - radii[2], y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX + radii[3], y: rect.maxY))
            path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - radii[3]), control: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + radii[0]))
            path.addQuadCurve(to: CGPoint(x: rect.minX + radii[0], y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
            path.closeSubpath()
        }
    }

    // MARK: Колба

    static func well(_ context: GraphicsContext, _ plan: LevelPlan, lit: Bool) {
        if plan.round { dish(context, plan, lit: lit) } else { tube(context, plan, lit: lit) }
    }

    /// Фаска окна: сверху в тени, снизу на свету.
    private static func bevel(_ rect: CGRect, lit: Bool) -> GraphicsContext.Shading {
        down(rect, lit ? [(Theme.rgb(0x0E4526), 0), (Theme.rgb(0x7FC79D), 1)] : [(Theme.rgb(0xB98700), 0), (Theme.rgb(0xFFE796), 1)])
    }

    /// Графитовое окно и трубка с жидкостью в нём.
    private static func tube(_ context: GraphicsContext, _ plan: LevelPlan, lit: Bool) {
        let window = plan.glass.insetBy(dx: -LevelPlan.recess, dy: -LevelPlan.recess)
        let radius = min(26, window.height / 2)
        let frame = Path(roundedRect: window, cornerRadius: radius)
        context.fill(Path(roundedRect: window.insetBy(dx: -2, dy: -2), cornerRadius: radius + 2), with: bevel(window, lit: lit))
        context.fill(frame, with: down(window, [(coal, 0), (Theme.rgb(0x2A2C30), 1)]))
        sunk(context, frame, bounds: window, color: .black.opacity(0.65), blur: 5, drop: 5)

        let glass = plan.glass
        let pill = Path(roundedRect: glass, cornerRadius: glass.height / 2)
        context.fill(pill, with: down(glass, [
            (Theme.rgb(0x6F8420), 0), (Theme.rgb(0xB4CA3E), 0.12), (Theme.rgb(0xE6F28A), 0.38),
            (Theme.rgb(0xD3E563), 0.62), (Theme.rgb(0xA2B838), 0.90), (Theme.rgb(0x66791D), 1)
        ]))
        // Концы трубки уходят в тень.
        let dark = Theme.rgb(0x3E4A10)
        context.fill(pill, with: .linearGradient(stops([(dark.opacity(0.75), 0), (dark.opacity(0), 0.13), (dark.opacity(0), 0.87), (dark.opacity(0.75), 1)]),
                                                 startPoint: CGPoint(x: glass.minX, y: glass.midY), endPoint: CGPoint(x: glass.maxX, y: glass.midY)))
    }

    /// Глазок: графитовое кольцо и чашка с жидкостью.
    private static func dish(_ context: GraphicsContext, _ plan: LevelPlan, lit: Bool) {
        let glass = plan.glass
        let ring = glass.insetBy(dx: -LevelPlan.recess, dy: -LevelPlan.recess)
        context.fill(Path(ellipseIn: ring.insetBy(dx: -2, dy: -2)), with: bevel(ring, lit: lit))
        context.fill(Path(ellipseIn: ring), with: .linearGradient(stops([(steel, 0), (graphite, 0.35), (coal, 1)]),
                                                                  startPoint: CGPoint(x: ring.minX, y: ring.minY), endPoint: CGPoint(x: ring.maxX, y: ring.maxY)))
        let bowl = Path(ellipseIn: glass)
        let light = CGPoint(x: glass.midX - glass.width * 0.12, y: glass.midY - glass.height * 0.16)
        context.fill(bowl, with: .radialGradient(stops([
            (Theme.rgb(0xEDF79C), 0), (Theme.rgb(0xD8E96A), 0.45), (Theme.rgb(0xAFC441), 0.80), (Theme.rgb(0x74891F), 1)
        ]), center: light, startRadius: 0, endRadius: glass.width * 0.66))
        sunk(context, bowl, bounds: glass, color: Theme.rgb(0x2C360A).opacity(0.75), blur: 9, drop: 8)
    }

    /// Тень внутрь от края — глубина окна.
    private static func sunk(_ context: GraphicsContext, _ shape: Path, bounds: CGRect, color: Color, blur: CGFloat, drop: CGFloat) {
        var hole = context
        hole.clip(to: shape)
        hole.addFilter(.shadow(color: color, radius: blur, x: 0, y: drop))
        var around = Path(bounds.insetBy(dx: -60, dy: -60))
        around.addPath(shape)
        hole.fill(around, with: .color(color), style: FillStyle(eoFill: true))
    }

    // MARK: Пузырёк

    /// Пузырёк с серединой в `center`. Рисуется один раз, дальше экран только двигает его.
    static func bubble(_ context: GraphicsContext, _ plan: LevelPlan, center: CGPoint) {
        var layer = context
        layer.translateBy(x: center.x, y: center.y)
        if plan.round { drop(layer, plan.bubble.width) } else { slug(layer, plan.bubble) }
    }

    /// Поле вокруг пузырька под его тень.
    static let bubbleMargin: CGFloat = 14

    /// Пузырёк трубки: сверху блик, снизу мениск.
    private static func slug(_ context: GraphicsContext, _ size: CGSize) {
        let rect = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
        let shape = Path(roundedRect: rect, cornerRadius: size.height / 2)
        cast(context, Path(roundedRect: rect.offsetBy(dx: 0, dy: 4), cornerRadius: size.height / 2), blur: 3)
        context.fill(shape, with: down(rect, [(Theme.rgb(0xFBFFE6), 0), (Theme.rgb(0xF4FBC6), 0.35), (Theme.rgb(0xE4F19A), 0.70), (Theme.rgb(0xFAFFDC), 1)]))
        rim(context, shape, rect)
        var gleam = context
        gleam.addFilter(.blur(radius: 1))
        let strip = CGRect(x: rect.minX + size.height * 0.36, y: rect.minY + size.height * 0.13, width: size.width - size.height * 0.72, height: size.height * 0.13)
        gleam.fill(Path(roundedRect: strip, cornerRadius: strip.height / 2), with: .color(.white.opacity(0.9)))
    }

    /// Пузырёк глазка.
    private static func drop(_ context: GraphicsContext, _ side: CGFloat) {
        let rect = CGRect(x: -side / 2, y: -side / 2, width: side, height: side)
        let shape = Path(ellipseIn: rect)
        cast(context, Path(ellipseIn: rect.offsetBy(dx: 2, dy: 5)), blur: 4)
        context.fill(shape, with: .radialGradient(stops([
            (Theme.rgb(0xF6FDD0), 0), (Theme.rgb(0xEAF5AC), 0.55), (Theme.rgb(0xFBFFE4), 0.86), (Theme.rgb(0xCFE070), 1)
        ]), center: CGPoint(x: side * 0.06, y: side * 0.08), startRadius: 0, endRadius: side * 0.56))
        rim(context, shape, rect)
        var gleam = context
        gleam.addFilter(.blur(radius: 1))
        gleam.rotate(by: .degrees(-38))
        gleam.fill(Path(ellipseIn: CGRect(x: -side * 0.17, y: -side * 0.40, width: side * 0.34, height: side * 0.15)), with: .color(.white))
    }

    private static func cast(_ context: GraphicsContext, _ shape: Path, blur: CGFloat) {
        var under = context
        under.addFilter(.blur(radius: blur))
        under.fill(shape, with: .color(Theme.rgb(0x55661A).opacity(0.58)))
    }

    /// Край пузырька: снаружи тёмная кромка, внутри — тень преломления.
    private static func rim(_ context: GraphicsContext, _ shape: Path, _ rect: CGRect) {
        var inside = context
        inside.clip(to: shape)
        inside.addFilter(.blur(radius: 3))
        inside.stroke(shape, with: .color(Theme.rgb(0x7B8F24).opacity(0.85)), lineWidth: 6)
        context.stroke(shape, with: down(rect, [(olive, 0), (Theme.rgb(0x55661A).opacity(0.85), 1)]), lineWidth: 2.2)
    }

    // MARK: Риски и блик — поверх пузырька

    static func marks(_ context: GraphicsContext, _ plan: LevelPlan) {
        if plan.round { rings(context, plan) } else { lines(context, plan) }
    }

    /// Две главные риски по краям спокойного пузырька и тонкие дальше: 1°, 2° и 4°.
    private static func lines(_ context: GraphicsContext, _ plan: LevelPlan) {
        let glass = plan.glass
        var inside = context
        inside.clip(to: Path(roundedRect: glass, cornerRadius: glass.height / 2))
        for side in [CGFloat(-1), 1] {
            inside.stroke(hoop(glass, at: glass.midX + side * plan.gate, bow: side * 3), with: .color(ink), lineWidth: 3.4)
            for degrees in [1.0, 2, 4] {
                let shift = plan.gate + CGFloat(LevelMath.travel(degrees)) * plan.reach.width
                guard shift < glass.width / 2 - glass.height * 0.2 else { continue }
                inside.stroke(hoop(glass.insetBy(dx: 0, dy: glass.height * 0.24), at: glass.midX + side * shift, bow: side * 2),
                              with: .color(ink.opacity(0.75)), lineWidth: 1.6)
            }
        }
        // Блик вдоль стекла.
        var gleam = inside
        gleam.addFilter(.blur(radius: 1.2))
        let strip = CGRect(x: glass.minX + glass.height * 0.42, y: glass.minY + glass.height * 0.10, width: glass.width - glass.height * 0.84, height: glass.height * 0.10)
        gleam.fill(Path(roundedRect: strip, cornerRadius: strip.height / 2), with: .linearGradient(
            stops([(.white.opacity(0.15), 0), (.white.opacity(0.85), 0.22), (.white.opacity(0.55), 0.70), (.white.opacity(0.10), 1)]),
            startPoint: CGPoint(x: strip.minX, y: strip.midY), endPoint: CGPoint(x: strip.maxX, y: strip.midY)))
        context.stroke(Path(roundedRect: glass.insetBy(dx: 0.7, dy: 0.7), cornerRadius: glass.height / 2),
                       with: down(glass, [(.white.opacity(0.42), 0), (.white.opacity(0.05), 0.5), (.white.opacity(0.22), 1)]), lineWidth: 1.2)
    }

    /// Риска вокруг трубки: на круглом стекле она чуть выгнута.
    private static func hoop(_ glass: CGRect, at x: CGFloat, bow: CGFloat) -> Path {
        Path { path in
            path.move(to: CGPoint(x: x, y: glass.minY))
            path.addQuadCurve(to: CGPoint(x: x, y: glass.maxY), control: CGPoint(x: x + bow, y: glass.midY))
        }
    }

    /// Главное кольцо — в него ложится пузырёк, дальше 1°, 2° и 4°, перекрестье и свет из окна на выпуклом стекле.
    private static func rings(_ context: GraphicsContext, _ plan: LevelPlan) {
        let glass = plan.glass
        let center = CGPoint(x: glass.midX, y: glass.midY)
        func circle(_ radius: CGFloat) -> Path {
            Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
        var inside = context
        inside.clip(to: Path(ellipseIn: glass))
        for degrees in [1.0, 2, 4] {
            inside.stroke(circle(plan.gate + CGFloat(LevelMath.travel(degrees)) * plan.reach.width), with: .color(ink.opacity(0.38)), lineWidth: 1.4)
        }
        for quarter in 0..<4 {
            let angle = CGFloat(quarter) * .pi / 2
            let cross = Path { path in
                path.move(to: CGPoint(x: center.x + cos(angle) * (plan.gate + 7), y: center.y + sin(angle) * (plan.gate + 7)))
                path.addLine(to: CGPoint(x: center.x + cos(angle) * glass.width / 2, y: center.y + sin(angle) * glass.width / 2))
            }
            inside.stroke(cross, with: .color(ink.opacity(0.55)), lineWidth: 1.6)
        }
        inside.stroke(circle(plan.gate), with: .color(ink), lineWidth: 3.4)
        var gleam = inside
        gleam.addFilter(.blur(radius: 2.5))
        for (from, to, alpha) in [(200.0, 262.0, 0.70), (272.0, 280.0, 0.55)] {
            let arc = Path { path in
                path.addArc(center: center, radius: glass.width * 0.425, startAngle: .degrees(from), endAngle: .degrees(to), clockwise: false)
            }
            gleam.stroke(arc, with: .color(.white.opacity(alpha)), style: StrokeStyle(lineWidth: glass.width * 0.045, lineCap: .round))
        }
        context.stroke(Path(ellipseIn: glass.insetBy(dx: 0.6, dy: 0.6)), with: .linearGradient(stops([(.black.opacity(0.35), 0), (.white.opacity(0.35), 1)]),
                       startPoint: CGPoint(x: glass.minX, y: glass.minY), endPoint: CGPoint(x: glass.maxX, y: glass.maxY)), lineWidth: 1.4)
    }

    // MARK: Указатели на кольце глазка

    /// Жёлтая стрелка на кольце смотрит на край, который надо поднять. Нарисована «вправо», экран её поворачивает.
    static func pointer(_ context: GraphicsContext, _ plan: LevelPlan) {
        let radius = plan.glass.width / 2 + LevelPlan.recess / 2
        let half = LevelPlan.recess * 0.78
        let arrow = Path { path in
            path.move(to: CGPoint(x: plan.glass.midX + radius + half * 0.72, y: plan.glass.midY))
            path.addLine(to: CGPoint(x: plan.glass.midX + radius - half * 0.52, y: plan.glass.midY - half))
            path.addLine(to: CGPoint(x: plan.glass.midX + radius - half * 0.52, y: plan.glass.midY + half))
            path.closeSubpath()
        }
        context.fill(arrow, with: .color(yellow))
        context.stroke(arrow, with: .color(coal), style: StrokeStyle(lineWidth: 1.2, lineJoin: .round))
    }

    // MARK: Настройка: стол сверху и телефон на нём

    /// Круглый стол с делениями. Отметка начала — сверху, жёлтая цель — напротив: сюда надо повернуть верх телефона.
    /// `turned` — сколько уже повернули (> 0 — против часовой): пройденная дуга жёлтая.
    static func table(_ context: GraphicsContext, side: CGFloat, turned: Double) {
        let center = CGPoint(x: side / 2, y: side / 2)
        let radius = side / 2 - 4
        func circle(_ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)) }
        func point(_ r: CGFloat, _ degrees: Double) -> CGPoint {
            let angle = CGFloat(degrees * .pi / 180)
            return CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
        }
        context.fill(circle(radius), with: .color(Theme.panel))
        context.stroke(circle(radius), with: .color(Theme.stroke), lineWidth: 1)
        for index in 0..<36 {
            let long = index % 9 == 0
            let tick = Path { path in
                path.move(to: point(radius - 5, Double(index) * 10))
                path.addLine(to: point(radius - (long ? 17 : 11), Double(index) * 10))
            }
            context.stroke(tick, with: .color(Theme.ink.opacity(long ? 0.75 : 0.30)), style: StrokeStyle(lineWidth: long ? 2.4 : 1.4, lineCap: .round))
        }
        let track = radius - 27
        if abs(turned) > 1 {
            let arc = Path { path in
                path.addArc(center: center, radius: track, startAngle: .degrees(-90), endAngle: .degrees(-90 - turned), clockwise: turned > 0)
            }
            context.stroke(arc, with: .color(yellow), style: StrokeStyle(lineWidth: 10, lineCap: .round))
        }
        context.fill(Path(ellipseIn: CGRect(x: center.x - 7, y: center.y - track - 7, width: 14, height: 14)), with: .color(Theme.ink))
        let goal = CGRect(x: center.x - 12, y: center.y + track - 12, width: 24, height: 24)
        context.fill(Path(ellipseIn: goal), with: .color(yellow))
        context.stroke(Path(ellipseIn: goal), with: .color(ink), lineWidth: 2.5)
    }

    /// Телефон сверху: плашмя — экраном вверх, на ребре — узкая полоса, жёлтым светится сторона экрана.
    static func phone(_ context: GraphicsContext, side: CGFloat, standing: Bool) {
        let long = side * 0.54
        let size = standing ? CGSize(width: long, height: max(side * 0.075, 16)) : CGSize(width: long * 0.49, height: long)
        let rect = CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height)
        let radius = standing ? size.height * 0.32 : size.width * 0.17
        var body = context
        body.addFilter(.shadow(color: .black.opacity(0.30), radius: 7, x: 0, y: 4))
        body.fill(Path(roundedRect: rect, cornerRadius: radius), with: down(rect, [(steel, 0), (graphite, 0.5), (ink, 1)]))
        // Светлая кромка: вечером стол тоже тёмный.
        context.stroke(Path(roundedRect: rect.insetBy(dx: 0.6, dy: 0.6), cornerRadius: radius), with: .color(.white.opacity(0.28)), lineWidth: 1.2)
        if standing {
            let glow = CGRect(x: rect.minX + 5, y: rect.maxY - 5, width: rect.width - 10, height: 5)
            context.fill(Path(roundedRect: glow, cornerRadius: 2.5), with: .color(yellow))
            return
        }
        let screen = rect.insetBy(dx: 5, dy: 5)
        context.fill(Path(roundedRect: screen, cornerRadius: max(radius - 4, 2)), with: .color(yellow))
        let eye = CGRect(x: rect.midX - rect.width * 0.25, y: rect.midY - rect.width * 0.25, width: rect.width * 0.5, height: rect.width * 0.5)
        context.fill(Path(ellipseIn: eye.insetBy(dx: -3, dy: -3)), with: .color(ink))
        context.fill(Path(ellipseIn: eye), with: .color(Theme.rgb(0xD8E96A)))
        context.fill(Path(ellipseIn: eye.insetBy(dx: eye.width * 0.33, dy: eye.width * 0.33)), with: .color(.white))
        // Верх телефона — по вырезу камеры.
        let notch = CGRect(x: rect.midX - rect.width * 0.14, y: rect.minY + 10, width: rect.width * 0.28, height: 6)
        context.fill(Path(roundedRect: notch, cornerRadius: 3), with: .color(ink))
    }
}
