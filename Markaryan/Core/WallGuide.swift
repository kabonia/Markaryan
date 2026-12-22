import Foundation

// MARK: - «Где сверлить»: что идёт по стене — словами и высотами
// Одни и те же слова на экране «Электрика и трубы» и на «Стене под плиткой». Главное: это расчёт приложения, а не
// снимок стены. Поэтому здесь нет «сверлить можно» и нет зелёной галочки: ни пока считаем, ни когда на стене пусто.
// Чистая геометрия, проверяется тестами на Linux (Tests/Engineering).

/// Провода и трубы одной стены комнаты: на какой высоте идут вдоль неё и где — вертикально.
struct WallGuide: Equatable {
    /// Точка на стене: от левого угла (если стоять к ней лицом) и от пола, м.
    struct Point: Equatable {
        var along: Double
        var up: Double
    }

    /// Кусок трассы на стене.
    struct Line: Equatable {
        let cable: Bool
        let points: [Point]
    }

    /// Высоты, занятые горизонтальными трассами, — с запасом `margin` сверху и снизу.
    struct Band: Equatable {
        var from: Double
        var to: Double
        var cables: Bool
        var pipes: Bool
    }

    /// Вертикальный участок: спуск к розетке, подъём к крану, стояк.
    struct Drop: Equatable {
        var along: Double
        var from: Double
        var to: Double
        var cable: Bool
    }

    /// Запас вокруг трассы, м: на месте её могли проложить не совсем там.
    static let margin = 0.15
    /// Дальше от линии стены трасса уже не на ней (в пределах — и та, что идёт по другой стороне перегородки).
    static let reach = 0.15

    let length: Double
    let height: Double
    let lines: [Line]
    let bands: [Band]
    let drops: [Drop]

    /// На стене нет ни одной трассы (совсем короткий хвостик — не в счёт).
    var isEmpty: Bool { bands.isEmpty && drops.isEmpty }

    init(length: Double, height: Double, lines: [Line]) {
        self.length = length
        self.height = height
        self.lines = lines
        bands = Self.bands(lines, height: height)
        drops = Self.drops(lines)
    }

    /// Стена `side` (сторона контура) комнаты: трассы схемы объекта.
    init(_ plan: EngineeringPlan, room: EngRoom, side: Int) {
        let runs = plan.runs.filter { $0.level == room.level }.map { (cable: $0.layer.isElectric || $0.layer == .lowVoltage, nodes: $0.nodes) }
        self.init(runs: runs, outline: room.outline, side: side, height: room.ceiling)
    }

    /// То же для трасс одной комнаты («Стена под плиткой»).
    init(_ runs: [MEPRun], outline: [PlanPoint], side: Int, height: Double) {
        self.init(runs: runs.map { (cable: $0.system.layer == .electric, nodes: $0.nodes) }, outline: outline, side: side, height: height)
    }

    init(runs: [(cable: Bool, nodes: [MEPNode])], outline: [PlanPoint], side: Int, height: Double) {
        guard outline.count >= 3, outline.indices.contains(side) else {
            self.init(length: 0, height: height, lines: [])
            return
        }
        // Левый угол — начало: контур по часовой стрелке (y плана — вниз) идёт вдоль стены слева направо.
        let clockwise = PlanMath.signedArea2(outline) >= 0
        let p = outline[side], q = outline[(side + 1) % outline.count]
        let a = clockwise ? p : q, b = clockwise ? q : p
        self.init(length: a.distance(to: b), height: height, lines: runs.flatMap { Self.pieces($0.nodes, cable: $0.cable, from: a, to: b, height: height) })
    }

    // MARK: Слова

    /// Главная строка; nil вместо стены — ещё считаем. Уже переведено.
    static func title(_ guide: WallGuide?) -> String {
        guard let guide else { return ScreenText.tr("Считаем схему…") }
        guard !guide.isEmpty else { return ScreenText.tr("По схеме здесь ничего нет") }
        guard !guide.bands.isEmpty else {
            let what = word(cables: guide.drops.contains { $0.cable }, pipes: guide.drops.contains { !$0.cable })
            return ScreenText.fill("По схеме %@", ScreenText.fill("%@ идут только вертикально", what))
        }
        let parts = guide.bands.map { band -> String in
            let what = word(cables: band.cables, pipes: band.pipes)
            let low = band.from <= 0.2, high = band.to >= guide.height - 0.2
            if low && high { return ScreenText.fill("%@ на всю высоту", what) }
            if low { return ScreenText.fill("%@ ниже %@", what, ScreenText.length(band.to)) }
            if high { return ScreenText.fill("%@ выше %@", what, ScreenText.length(band.from)) }
            return ScreenText.fill("%@ от %@ до %@", what, ScreenText.length(band.from), ScreenText.length(band.to))
        }
        return ScreenText.fill("По схеме %@", parts.dropFirst().reduce(parts[0]) { ScreenText.fill("%@, %@", $0, $1) })
    }

    /// Где трассы идут вертикально: «Вертикально — 0,45 м и 1,20 м от левого угла»; нет таких — nil. Уже переведено.
    var dropsText: String? {
        guard !drops.isEmpty else { return nil }
        let places = drops.prefix(4).map { ScreenText.length($0.along) }
        // Больше четырёх — первые четыре и многоточие: остальные видно на рисунке стены.
        let list = drops.count > 4 ? places.joined(separator: ", ") + "…" : ScreenText.list(places)
        return ScreenText.fill("Вертикально — %@ от левого угла", list)
    }

    /// Оговорка под главной строкой — всегда, и пока считаем тоже (ключ каталога строк).
    static let note = "Это расчёт, а не снимок ваших стен. Перед сверлением проверьте детектором проводки."

    private static func word(cables: Bool, pipes: Bool) -> String {
        ScreenText.tr(cables && pipes ? "провода и трубы" : (pipes ? "трубы" : "провода"))
    }

    // MARK: Геометрия

    /// Куски трассы, которые идут по стене a→b: дальше `reach` от её линии или в стяжке пола — не на стене. Режем
    /// отрезки, а не смотрим на узлы: по другой стороне перегородки провод проходит мимо этой комнаты насквозь, и его
    /// узлы — в углах соседней, за концами стены.
    static func pieces(_ nodes: [MEPNode], cable: Bool, from a: PlanPoint, to b: PlanPoint, height: Double) -> [Line] {
        let length = a.distance(to: b)
        guard length > 0.01 else { return [] }
        let axis = (b - a) * (1 / length)
        let slack = 0.02 * length + 1e-9
        /// Доля отрезка p→q, которая идёт по стене: между её концами и рядом с её линией; nil — мимо.
        func clip(_ p: MEPNode, _ q: MEPNode) -> ClosedRange<Double>? {
            let from = p.plan - a, step = q.plan - p.plan
            var low = 0.0, high = 1.0
            /// Оставить часть, где `start + delta · t` — между `least` и `most`.
            func keep(_ start: Double, _ delta: Double, _ least: Double, _ most: Double) -> Bool {
                guard abs(delta) > 1e-12 else { return start >= least && start <= most }
                let one = (least - start) / delta, two = (most - start) / delta
                low = max(low, min(one, two))
                high = min(high, max(one, two))
                return low <= high
            }
            guard keep(from.dot(axis), step.dot(axis), -slack, length + slack), keep(from.cross(axis), step.cross(axis), -reach, reach) else { return nil }
            return low...high
        }
        func point(_ p: MEPNode, _ q: MEPNode, _ t: Double) -> Point {
            let along = (p.plan + (q.plan - p.plan) * t - a).dot(axis)
            return Point(along: min(max(along, 0), length), up: min(max(p.z + (q.z - p.z) * t, 0), height))
        }
        var out: [Line] = []
        var current: [Point] = []
        func flush() {
            if current.count >= 2 { out.append(Line(cable: cable, points: current)) }
            current = []
        }
        func add(_ point: Point) {
            // Участок в полу или нулевой длины (проход сквозь стену) — не линия на стене.
            if let last = current.last, last.up < 0.02 && point.up < 0.02 { flush() }
            if let last = current.last, abs(last.along - point.along) < 0.01 && abs(last.up - point.up) < 0.01 { return }
            current.append(point)
        }
        for (p, q) in zip(nodes, nodes.dropFirst()) {
            guard let part = clip(p, q) else { flush(); continue }
            if part.lowerBound > 1e-9 { flush() }
            add(point(p, q, part.lowerBound))
            add(point(p, q, part.upperBound))
            if part.upperBound < 1 - 1e-9 { flush() }
        }
        flush()
        return out
    }

    private static func segments(_ line: Line) -> [(Point, Point)] { Array(zip(line.points, line.points.dropFirst())) }

    /// Вертикальный участок: вдоль стены почти не движется.
    private static func vertical(_ a: Point, _ b: Point) -> Bool { abs(a.along - b.along) <= 0.05 }

    static func bands(_ lines: [Line], height: Double) -> [Band] {
        var found: [Band] = []
        for line in lines {
            for (a, b) in segments(line) where !vertical(a, b) {
                found.append(Band(from: max(0, min(a.up, b.up) - margin), to: min(height, max(a.up, b.up) + margin), cables: line.cable, pipes: !line.cable))
            }
        }
        found.sort { $0.from < $1.from }
        var out: [Band] = []
        for band in found {
            guard let last = out.last, band.from <= last.to + 1e-9 else { out.append(band); continue }
            out[out.count - 1] = Band(from: last.from, to: max(last.to, band.to), cables: last.cables || band.cables, pipes: last.pipes || band.pipes)
        }
        return out
    }

    static func drops(_ lines: [Line]) -> [Drop] {
        var found: [Drop] = []
        for line in lines {
            for (a, b) in segments(line) where vertical(a, b) && abs(a.up - b.up) > 0.05 {
                found.append(Drop(along: (a.along + b.along) / 2, from: min(a.up, b.up), to: max(a.up, b.up), cable: line.cable))
            }
        }
        found.sort { $0.along < $1.along }
        var out: [Drop] = []
        for drop in found {
            // Ближе 10 см друг к другу (горячая и холодная к одному крану) — одно место.
            guard let last = out.last, drop.along - last.along < 0.1 else { out.append(drop); continue }
            out[out.count - 1] = Drop(along: last.along, from: min(last.from, drop.from), to: max(last.to, drop.to), cable: last.cable || drop.cable)
        }
        return out
    }
}
