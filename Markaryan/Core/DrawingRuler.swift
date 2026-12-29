import Foundation

// MARK: - Любой размер на листе пальцем
//
// Палец протянули между двумя стенами — размер берётся с чертежа, а не с картинки: точки листа переводятся в миллиметры натуры по
// масштабу вида, концы прилипают к линиям стен, окон и мебели. Чистый Foundation (Tests/Drawings).

struct DrawingRuler {
    struct Segment {
        let a: DPoint
        let b: DPoint
        /// Стена, проём, колонна — к ним прилипаем охотнее, чем к мебели.
        let solid: Bool
    }

    /// Изображение на листе: где стоит (мм бумаги), масштаб и линии, к которым прилипает палец (мм натуры).
    struct View {
        let paper: DRect
        let scale: Double
        let origin: DPoint
        let segments: [Segment]

        func model(_ p: DPoint) -> DPoint { DPoint(origin.x + (p.x - paper.minX) * scale, origin.y + (p.y - paper.minY) * scale) }
        func paper(_ p: DPoint) -> DPoint { DPoint(paper.minX + (p.x - origin.x) / scale, paper.minY + (p.y - origin.y) / scale) }
    }

    let views: [View]
    /// Мерить есть что: на таблицах и схемах масштаба нет.
    var isUseful: Bool { views.contains { !$0.segments.isEmpty } }

    struct Size: Equatable {
        /// Концы размера на листе, мм бумаги от левого нижнего угла.
        let from: DPoint
        let to: DPoint
        /// Метры натуры.
        let meters: Double
        /// Оба конца на линиях чертежа: размер точный, а не «от пальца до пальца».
        let exact: Bool
    }

    private static let solids: Set<DLayer> = [.wall, .wallNew, .partition, .column, .slab, .window, .door, .opening, .facade, .facadeOpening, .roof, .sectionCut]
    private static let things: Set<DLayer> = [.furniture, .kitchen, .sanitary, .equipment, .stair, .railing, .roofLine, .ground, .floorTile, .wallTile, .plumbingFixture, .radiator]
    /// Схемы и таблицы: линии есть, а расстояния между ними ничего не значат.
    private static let schemes: Set<String> = ["eom-scheme", "vk-axon", "general", "openings", "finish"]

    init(_ sheet: DSheet) {
        guard !Self.schemes.contains(sheet.kind), !sheet.kind.hasSuffix("general"), !sheet.kind.hasSuffix("norms"), !sheet.kind.hasSuffix("spec") else { views = []; return }
        views = sheet.views.filter { $0.scale > 1.01 }.map { view in
            var segments: [Segment] = []
            func add(_ a: DPoint, _ b: DPoint, _ solid: Bool) { if a.distance(b) > 20 { segments.append(Segment(a: a, b: b, solid: solid)) } }
            for item in view.items {
                let solid = Self.solids.contains(item.layer)
                guard solid || Self.things.contains(item.layer) else { continue }
                switch item.element {
                case .line(let a, let b): add(a, b, solid)
                case .polyline(let points, let closed):
                    for i in 0..<max(0, points.count - 1) { add(points[i], points[i + 1], solid) }
                    if closed, let first = points.first, let last = points.last { add(last, first, solid) }
                case .fill(let loops, _):
                    for loop in loops where loop.count > 2 { for i in loop.indices { add(loop[i], loop[(i + 1) % loop.count], solid) } }
                default: break
                }
            }
            return View(paper: view.paperBox, scale: view.scale, origin: DPoint(view.modelBox.minX, view.modelBox.minY), segments: segments)
        }
    }

    /// Вид под пальцем.
    func view(at p: DPoint) -> View? { views.first { $0.paper.inset(-2).contains(p) } }

    /// Размер между двумя касаниями, мм бумаги. nil — палец не на чертеже или прошёл меньше полутора миллиметров листа.
    func measure(_ p: DPoint, _ q: DPoint) -> Size? {
        guard p.distance(q) > 1.5, let view = view(at: p) ?? view(at: q) else { return nil }
        var a = view.model(p), b = view.model(q)
        // Палец закрывает линию: ищем её до 7 мм листа вперёд и назад по ходу пальца.
        let reach = 7 * view.scale, way = b - a, long = way.length, u = way.unit
        var first: (t: Double, line: Segment, far: Double)?, second: (t: Double, line: Segment, far: Double)?
        for line in view.segments {
            guard let t = Self.crossing(a, u, line, slack: 1.5 * view.scale) else { continue }
            let near = abs(t) * (line.solid ? 1 : 1.7), far = abs(t - long) * (line.solid ? 1 : 1.7)
            if near < reach, near < (first?.far ?? .infinity), t < long * 0.5 { first = (t, line, near) }
            if far < reach, far < (second?.far ?? .infinity), t > long * 0.5 { second = (t, line, far) }
        }
        let start = a
        if let first { a = start + u * first.t }
        if let second { b = start + u * second.t }
        if let first, let second {
            let d1 = (first.line.b - first.line.a).unit, d2 = (second.line.b - second.line.a).unit
            // Стены параллельны, палец шёл почти поперёк — между ними по прямому углу, как рулеткой.
            if abs(d1.cross(d2)) < 0.035, abs(u.dot(d1)) < 0.35 {
                let normal = d1.left, across = (b - a).dot(normal)
                let middle = (a + b) * 0.5
                a = middle - normal * (across / 2)
                b = middle + normal * (across / 2)
            }
        } else if let line = (first ?? second)?.line {
            // Один конец на стене: ведём от неё под прямым углом, если палец шёл почти так.
            let d = (line.b - line.a).unit
            if abs(u.dot(d)) < 0.2 {
                let normal = d.left, across = (b - a).dot(normal)
                if first != nil { b = a + normal * across } else { a = b - normal * across }
            }
        } else if abs(u.x) < 0.09 { b.x = a.x } else if abs(u.y) < 0.09 { b.y = a.y }
        let meters = a.distance(b) / 1000
        guard meters > 0.01 else { return nil }
        return Size(from: view.paper(a), to: view.paper(b), meters: (meters * 1000).rounded() / 1000, exact: first != nil && second != nil)
    }

    /// Где прямая от `a` вдоль `u` пересекает отрезок; `slack` — отрезок чуть длиннее (угол комнаты). Вдоль стены — не пересечение.
    private static func crossing(_ a: DPoint, _ u: DPoint, _ line: Segment, slack: Double) -> Double? {
        let e = line.b - line.a, length = e.length, d = e.unit
        let side = u.cross(d)
        guard abs(side) > 0.25 else { return nil }
        let w = line.a - a, t = w.cross(d) / side, s = w.cross(u) / side
        return s >= -slack && s <= length + slack ? t : nil
    }
}

// MARK: - Лист оживает: где на бумаге стоит квартира

/// План этажа на листе → место 3D‑модели над бумагой: масштаб и сдвиг от середины листа, метры. Модель — в метрах плана
/// (x вправо, z вниз по плану), лист лежит лицом вверх: x вправо, z к нижнему краю.
struct DrawingStage: Equatable, Identifiable {
    var id: Int { page }
    /// Страница комплекта, с нуля.
    let page: Int
    let level: Int
    /// Размер листа, м.
    let width: Double
    let height: Double
    /// Во сколько раз уменьшить модель: 1:100 → 0,01.
    let scale: Double
    let x: Double
    let z: Double

    init?(_ sheet: DSheet, page: Int, level: Int) {
        let plans: Set<String> = ["plan", "survey", "mount", "furniture", "floor", "eom-power", "eom-light", "vk-plan", "ov-plan"]
        guard plans.contains(sheet.kind), let view = sheet.views.max(by: { $0.paperBox.width * $0.paperBox.height < $1.paperBox.width * $1.paperBox.height }), view.scale > 5 else { return nil }
        self.page = page
        self.level = level
        width = sheet.paper.width / 1000
        height = sheet.paper.height / 1000
        scale = 1 / view.scale
        x = (view.paperOrigin.x - view.modelBox.minX / view.scale - sheet.paper.width / 2) / 1000
        z = (sheet.paper.height / 2 - view.paperOrigin.y + view.modelBox.minY / view.scale) / 1000
    }

    /// Точка плана (метры) → точка листа от его середины (метры): вправо и к нижнему краю.
    func onPaper(_ px: Double, _ py: Double) -> (x: Double, z: Double) { (x + px * scale, z + py * scale) }
}

/// Готовый комплект на экране: чем мерить каждый лист и какие листы оживают.
struct DrawingLive {
    let rulers: [DrawingRuler]
    /// Страница → где на ней стоит квартира.
    let stages: [Int: DrawingStage]
    let floors: [DrawingProject.Level]

    init(_ sheets: [DSheet], floors: [DrawingProject.Level]) {
        rulers = sheets.map(DrawingRuler.init)
        var found: [Int: DrawingStage] = [:]
        for (page, sheet) in sheets.enumerated() {
            let level = sheet.level ?? 0
            guard floors.indices.contains(level), let stage = DrawingStage(sheet, page: page, level: level) else { continue }
            found[page] = stage
        }
        stages = found
        self.floors = floors
    }

    /// Линейка листа; nil — мерить нечего (таблица, схема).
    func ruler(_ page: Int) -> DrawingRuler? { rulers.indices.contains(page) && rulers[page].isUseful ? rulers[page] : nil }

    /// Лист, который оживает: открытый, а если он без плана — первый план комплекта.
    func stage(_ page: Int) -> DrawingStage? { stages[page] ?? stages.min { $0.key < $1.key }?.value }
}
