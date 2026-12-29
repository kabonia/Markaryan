import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - «Участок»: чертёж — одни и те же линии на экране, в картинке и в PDF
//
// Здесь только геометрия: что, где и каким смыслом нарисовать. Цвета и шрифты ставят экран (ParcelCanvas) и лист
// (ParcelSheet). Чистый Foundation — Tests/Parcel (там же чертёж выводится в SVG, чтобы посмотреть глазами).

/// Как метры участка ложатся на лист: север (или верх чертежа) — вверх.
struct ParcelFrame: Equatable {
    /// Точек на метр.
    var scale: Double
    /// Середина участка, м, и середина листа.
    var middle: SIMD2<Double>
    var center: CGPoint

    /// Вписать участок в лист; `margin` — место под размеры вокруг.
    init(_ points: [SIMD2<Double>], width: Double, height: Double, margin: Double) {
        let xs = points.map(\.x), ys = points.map(\.y)
        let left = xs.min() ?? 0, right = xs.max() ?? 1, bottom = ys.min() ?? 0, top = ys.max() ?? 1
        let w = max(right - left, 1), h = max(top - bottom, 1)
        scale = max(0.05, min((width - margin * 2) / w, (height - margin * 2) / h))
        middle = SIMD2((left + right) / 2, (bottom + top) / 2)
        center = CGPoint(x: width / 2, y: height / 2)
    }

    func screen(_ p: SIMD2<Double>) -> CGPoint { CGPoint(x: center.x + (p.x - middle.x) * scale, y: center.y - (p.y - middle.y) * scale) }
    func plan(_ p: CGPoint) -> SIMD2<Double> { SIMD2((p.x - center.x) / scale + middle.x, (center.y - p.y) / scale + middle.y) }
}

enum ParcelDrawing {
    /// Смысл линии или заливки.
    enum Style: Equatable {
        case ground
        case border(ParcelSideKind)
        case building(SiteBuilding.Kind, bad: Bool, selected: Bool)
        /// Размерная линия от постройки до границы.
        case gap(bad: Bool)
        case tick(bad: Bool)
    }

    enum TextStyle: Equatable {
        case side, corner, gap(bad: Bool), street
        /// `onFill` — на жёлтой заливке выбранной постройки: там чёрный в любой теме.
        case building(bad: Bool, onFill: Bool)
    }

    enum Item: Equatable {
        case polygon([CGPoint], Style)
        case line(CGPoint, CGPoint, Style)
        /// Середина надписи, поворот в градусах по часовой стрелке (как на экране).
        case text(String, CGPoint, angle: Double, TextStyle)
    }

    struct Options {
        /// Постройка, у которой показать все расстояния.
        var selected: UUID?
        /// Высота строки надписей, точек.
        var line = 15.0
        /// Расстояния у всех построек, а не только у выбранной и у нарушений.
        var allGaps = false
        var corners = false
        /// Имя, которому нет места, не писать; на бумаге — писать все.
        var spares = false
        /// Места, занятые кнопками поверх чертежа (ручка поворота): надписи их обходят.
        var busy: [CGRect] = []
    }

    /// Всё, что на чертеже, снизу вверх.
    static func items(_ plan: ParcelPlan, _ frame: ParcelFrame, _ words: ParcelWords, _ options: Options = Options()) -> [Item] {
        let polygon = plan.polygon
        guard polygon.count >= 2 else { return [] }
        var items: [Item] = []
        if polygon.count >= 3 { items.append(.polygon(polygon.map(frame.screen), .ground)) }
        let ccw = GeoMath.signedArea(polygon) > 0
        let lengths = plan.sideLengths

        // Стороны: линия, длина снаружи, у улицы — слово.
        for i in polygon.indices {
            let next = (i + 1) % polygon.count
            guard polygon.count > 2 || i == 0 else { continue }
            let a = frame.screen(polygon[i]), b = frame.screen(polygon[next])
            items.append(.line(a, b, .border(plan.side(i))))
            let long = hypot(b.x - a.x, b.y - a.y)
            guard long > 1 else { continue }
            let out = outward(polygon[i], polygon[next], ccw: ccw)
            let middle = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            let angle = readable(atan2(b.y - a.y, b.x - a.x) * 180 / .pi)
            // Короткая сторона: подпись ровно, иначе она длиннее самой стороны и наезжает на соседние.
            let label = words.length(lengths[i])
            let wide = Double(label.count) * options.line * 0.56
            let along = long > wide * 0.9
            let reach = along ? options.line * 0.85 : options.line * 0.5 + (abs(out.x) * wide + abs(out.y) * options.line) / 2
            let at = CGPoint(x: middle.x + out.x * reach, y: middle.y - out.y * reach)
            items.append(.text(label, at, angle: along ? angle : 0, .side))
            let kind = plan.side(i)
            if kind != .neighbor, long > options.line * 4 {
                let far = reach + options.line * 1.15
                items.append(.text(words.side(kind), CGPoint(x: middle.x + out.x * far, y: middle.y - out.y * far), angle: angle, .street))
            }
        }
        if options.corners {
            for i in polygon.indices {
                let p = frame.screen(polygon[i]), out = cornerOut(polygon, i, ccw: ccw)
                items.append(.text(String(i + 1), CGPoint(x: p.x + out.x * options.line, y: p.y - out.y * options.line), angle: 0, .corner))
            }
        }

        // Постройки; выбранная — последней, поверх остальных.
        let order = plan.buildings.filter { $0.id != options.selected } + plan.buildings.filter { $0.id == options.selected }
        var labels: [Item] = []
        /// Где чертёж уже занят: постройки, имена под маленькими и поставленные расстояния.
        var taken = order.map { (id: $0.id, box: box($0.footprint.map(frame.screen))) } + options.busy.map { (id: UUID(), box: $0) }
        // Имена раскладываем по очереди: следующее не ложится на уже поставленные. Дерево узнают по кружку — его имя только у выбранного.
        var spots: [UUID: (at: CGPoint, small: Bool, crowded: Bool)] = [:], names: [CGRect] = []
        for building in order where building.kind != .tree || building.id == options.selected {
            let spot = nameSpot(building, plan, frame, words, options, names)
            if spot.crowded, options.spares, building.id != options.selected { continue }
            spots[building.id] = spot
            let place = plate(words.tr(building.kind.title), spot.at, options)
            names.append(place)
            if spot.small { taken.append((building.id, place)) }
        }
        for building in order {
            let inside = ParcelRules.isInside(building, plan), gaps = ParcelRules.gaps(building, in: plan)
            let bad = !inside || gaps.contains { !$0.ok }
            let selected = building.id == options.selected
            let footprint = building.footprint
            items.append(.polygon(footprint.map(frame.screen), .building(building.kind, bad: bad, selected: selected)))
            let shown = selected || options.allGaps
            // На листе — все расстояния дома, а у бани и сарая только ближнее: иначе чертёж тонет в линиях.
            let nearestSide = gaps.min { $0.distance < $1.distance }?.side
            for gap in gaps where gap.distance > 0.05 && inside && (shown || !gap.ok) {
                if options.allGaps, !selected, building.kind != .house, gap.ok, gap.side != nearestSide { continue }
                let a = polygon[gap.side], b = polygon[(gap.side + 1) % polygon.count]
                let (from, to) = nearest(footprint, a, b)
                // Ближняя точка — угол участка: это расстояние уже показала соседняя сторона.
                let corner = min(GeoMath.length(to, a), GeoMath.length(to, b)) < 0.02
                if corner, gap.ok { continue }
                let p = frame.screen(from), q = frame.screen(to)
                items.append(.line(p, q, .gap(bad: !gap.ok)))
                items += ticks(p, q, options.line * 0.3, bad: !gap.ok)
                let label = words.length(gap.distance)
                let long = hypot(q.x - p.x, q.y - p.y)
                // Не помещается на линии — рядом с ней.
                let fits = long > Double(label.count) * options.line * 0.56 + 6 || (abs(q.y - p.y) > options.line * 1.3)
                var at = CGPoint(x: (p.x + q.x) / 2, y: (p.y + q.y) / 2)
                if !fits, long > 0 {
                    // Рядом с линией и внутрь от границы: снаружи стоит длина самой стороны.
                    let wide = Double(label.count) * options.line * 0.56 + 8
                    let ux = (p.x - q.x) / long, uy = (p.y - q.y) / long
                    let inward = (abs(ux) * wide + abs(uy) * options.line) / 2 + 4
                    at = CGPoint(x: q.x + ux * inward + uy * options.line, y: q.y + uy * inward - ux * options.line)
                } else {
                    at = free(p, q, label, taken.filter { $0.id != building.id }.map(\.box), options)
                }
                taken.append((UUID(), plate(label, at, options)))
                labels.append(.text(label, at, angle: 0, .gap(bad: !gap.ok)))
            }
            guard let spot = spots[building.id] else { continue }
            let name = words.tr(building.kind.title), at = spot.at, small = spot.small
            let style = TextStyle.building(bad: bad, onFill: selected && !bad && !small)
            labels.append(.text(name, at, angle: 0, style))
            if !small, building.kind == .house, box(footprint.map(frame.screen)).height > options.line * 2.6 {
                labels.append(.text(ParcelWords.size(building), CGPoint(x: at.x, y: at.y + options.line * 1.15), angle: 0, style))
            }
        }
        return items + labels
    }

    // MARK: Место для надписи

    private static func box(_ points: [CGPoint]) -> CGRect {
        let xs = points.map(\.x), ys = points.map(\.y)
        let left = xs.min() ?? 0, top = ys.min() ?? 0
        return CGRect(x: left, y: top, width: (xs.max() ?? 0) - left, height: (ys.max() ?? 0) - top)
    }

    /// Подложка надписи с серединой в `at`.
    private static func plate(_ text: String, _ at: CGPoint, _ options: Options) -> CGRect {
        let wide = Double(text.count) * options.line * 0.56 + 8, high = options.line * 1.2
        return CGRect(x: at.x - wide / 2, y: at.y - high / 2, width: wide, height: high)
    }

    /// На маленькой постройке слово не помещается — оно ложится под неё.
    private static func isSmall(_ building: ParcelBuilding, _ frame: ParcelFrame, _ words: ParcelWords, _ options: Options) -> Bool {
        box(building.footprint.map(frame.screen)).width < Double(words.tr(building.kind.title).count) * options.line * 0.6
    }

    /// Под постройкой, а если там стоит другая — над ней, сбоку или наискось: имя колодца не должно лежать на доме.
    private static func nameSpot(_ building: ParcelBuilding, _ plan: ParcelPlan, _ frame: ParcelFrame, _ words: ParcelWords, _ options: Options,
                                 _ names: [CGRect] = []) -> (at: CGPoint, small: Bool, crowded: Bool) {
        let center = frame.screen(building.center)
        guard isSmall(building, frame, words, options) else { return (center, false, false) }
        let own = box(building.footprint.map(frame.screen)), name = words.tr(building.kind.title)
        let others = plan.buildings.filter { $0.id != building.id }.map { box($0.footprint.map(frame.screen)) } + names + options.busy
        let aside = Double(name.count) * options.line * 0.28 + 8, high = options.line * 0.7
        let spots = [CGPoint(x: center.x, y: own.maxY + high), CGPoint(x: center.x, y: own.minY - high),
                     CGPoint(x: own.maxX + aside, y: center.y), CGPoint(x: own.minX - aside, y: center.y),
                     CGPoint(x: own.maxX + aside, y: own.maxY + high), CGPoint(x: own.minX - aside, y: own.maxY + high),
                     CGPoint(x: own.maxX + aside, y: own.minY - high), CGPoint(x: own.minX - aside, y: own.minY - high)]
        let free = spots.first { spot in !others.contains { $0.intersects(plate(name, spot, options)) } }
        return (free ?? spots[0], true, free == nil)
    }

    /// Расстояние пишется на своей линии, но не поверх гаража или другой надписи: занято посередине — сдвинуть вдоль линии,
    /// занято вдоль — рядом с ней.
    private static func free(_ p: CGPoint, _ q: CGPoint, _ label: String, _ taken: [CGRect], _ options: Options) -> CGPoint {
        let long = hypot(q.x - p.x, q.y - p.y), middle = CGPoint(x: (p.x + q.x) / 2, y: (p.y + q.y) / 2)
        guard long > 0 else { return middle }
        let across = CGPoint(x: -(q.y - p.y) / long, y: (q.x - p.x) / long)
        for step in [0, 1, -1, 2, -2, 3, -3, 4, -4] {
            for t in [0.5, 0.35, 0.65, 0.2, 0.8] {
                let aside = Double(step) * options.line * 0.8
                let at = CGPoint(x: p.x + (q.x - p.x) * t + across.x * aside, y: p.y + (q.y - p.y) * t + across.y * aside)
                let place = plate(label, at, options)
                if !taken.contains(where: { $0.intersects(place) }) { return at }
            }
        }
        return middle
    }

    // MARK: Мелочи

    /// Наружу от стороны, единичный вектор (y вверх).
    static func outward(_ a: SIMD2<Double>, _ b: SIMD2<Double>, ccw: Bool) -> SIMD2<Double> {
        let d = b - a, long = max(GeoMath.length(a, b), 1e-9)
        return ccw ? SIMD2(d.y, -d.x) / long : SIMD2(-d.y, d.x) / long
    }

    private static func cornerOut(_ polygon: [SIMD2<Double>], _ i: Int, ccw: Bool) -> SIMD2<Double> {
        let n = polygon.count
        let one = outward(polygon[(i + n - 1) % n], polygon[i], ccw: ccw), two = outward(polygon[i], polygon[(i + 1) % n], ccw: ccw)
        let sum = one + two, long = (sum * sum).sum().squareRoot()
        return long > 1e-6 ? sum / long : one
    }

    /// Надпись не вверх ногами: от −90 до 90.
    static func readable(_ angle: Double) -> Double {
        var a = angle
        if a > 90 { a -= 180 }
        if a <= -90 { a += 180 }
        return a
    }

    private static func ticks(_ a: CGPoint, _ b: CGPoint, _ half: Double, bad: Bool) -> [Item] {
        let long = hypot(b.x - a.x, b.y - a.y)
        guard long > half * 3 else { return [] }
        let x = -(b.y - a.y) / long * half, y = (b.x - a.x) / long * half
        return [a, b].map { .line(CGPoint(x: $0.x - x, y: $0.y - y), CGPoint(x: $0.x + x, y: $0.y + y), .tick(bad: bad)) }
    }

    private static func foot(_ p: SIMD2<Double>, _ a: SIMD2<Double>, _ b: SIMD2<Double>) -> SIMD2<Double> {
        let ab = b - a, long = (ab * ab).sum()
        let t = long > 0 ? max(0, min(1, ((p - a) * ab).sum() / long)) : 0
        return a + ab * t
    }

    /// Ближайшие точки контура и стороны. Дом вровень с забором — линия от середины стены, а не от угла.
    static func nearest(_ footprint: [SIMD2<Double>], _ a: SIMD2<Double>, _ b: SIMD2<Double>) -> (SIMD2<Double>, SIMD2<Double>) {
        var pairs: [(SIMD2<Double>, SIMD2<Double>)] = footprint.map { ($0, foot($0, a, b)) }
        for i in footprint.indices {
            for corner in [a, b] { pairs.append((foot(corner, footprint[i], footprint[(i + 1) % footprint.count]), corner)) }
        }
        let best = pairs.map { GeoMath.length($0.0, $0.1) }.min() ?? 0
        let level = pairs.filter { GeoMath.length($0.0, $0.1) < best + 0.02 }
        let count = Double(max(level.count, 1))
        let from = level.reduce(SIMD2<Double>(0, 0)) { $0 + $1.0 } / count, to = level.reduce(SIMD2<Double>(0, 0)) { $0 + $1.1 } / count
        return (from, to)
    }

    /// Масштабная линейка: круглое число метров, которое займёт до трети листа.
    static func ruler(_ frame: ParcelFrame, width: Double) -> (metres: Double, points: Double) {
        let room = width / 3 / frame.scale
        let steps = [1.0, 2, 5, 10, 20, 50, 100, 200, 500, 1000]
        let metres = steps.last { $0 <= room } ?? 1
        return (metres, metres * frame.scale)
    }
}
