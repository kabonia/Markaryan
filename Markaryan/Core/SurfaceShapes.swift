import Foundation

// MARK: - Поверхности любой формы: дуга, свод, полукруг, купол, конус, шатёр, волна, контур по точкам.
// Вся логика здесь, без экранов: площадь развёртки (сколько материала ляжет на поверхность), площадь проекции
// (сколько места занимает в плане), длины дуг и кромок, торцы и объём под формой. Экран выбора формы —
// Views/SurfaceShapeSheet.swift; его легко перенести в новый дизайн, расчёт от него не зависит.

/// Поле формы: как FieldSpec у калькуляторов — id, подпись, единица, начальное значение.
struct SurfaceParam: Identifiable, Equatable {
    let id: String
    let title: String
    let unit: String
    let initial: String
}

enum SurfaceShapeKind: String, CaseIterable, Codable, Identifiable {
    /// Кривые поверхности.
    case vault, semicircleVault, dome, cone, hipRoof, wave
    /// Плоские фигуры не прямоугольной формы.
    case rectangle, triangle, trapezoid, circle, sector, segment, polygon

    var id: String { rawValue }

    var isCurved: Bool {
        switch self {
        case .vault, .semicircleVault, .dome, .cone, .hipRoof, .wave: return true
        case .rectangle, .triangle, .trapezoid, .circle, .sector, .segment, .polygon: return false
        }
    }

    var title: String {
        switch self {
        case .vault: return "Дуга, арочный свод"
        case .semicircleVault: return "Полукруглый свод"
        case .dome: return "Купол"
        case .cone: return "Конус"
        case .hipRoof: return "Шатёр на 4 ската"
        case .wave: return "Волна"
        case .rectangle: return "Прямоугольник"
        case .triangle: return "Треугольник"
        case .trapezoid: return "Трапеция"
        case .circle: return "Круг"
        case .sector: return "Сектор круга"
        case .segment: return "Сегмент, торец арки"
        case .polygon: return "Контур по точкам"
        }
    }

    var summary: String {
        switch self {
        case .vault: return "Арочный навес, теплица, свод: пролёт, подъём, длина"
        case .semicircleVault: return "Полукруг по ширине пролёта: ангар, теплица, бочка"
        case .dome: return "Купол или полусфера: диаметр основания и высота"
        case .cone: return "Круглая крыша беседки, башенка"
        case .hipRoof: return "Четырёхскатная шатровая крыша над прямоугольником"
        case .wave: return "Волнистый навес или стена: ширина, высота волны, число волн"
        case .rectangle: return "Длина × ширина"
        case .triangle: return "Фронтон, косынка: основание и высота"
        case .trapezoid: return "Скат вальмы, откос: два основания и высота"
        case .circle: return "Круглая площадка, клумба, люк"
        case .sector: return "Часть круга по радиусу и углу"
        case .segment: return "Торец арочного навеса, арочное окно: хорда и подъём"
        case .polygon: return "Любой плоский контур: точки по порядку обхода"
        }
    }

    var icon: String {
        switch self {
        case .vault: return "rainbow"
        case .semicircleVault: return "circle.bottomhalf.filled"
        case .dome: return "circle.tophalf.filled"
        case .cone: return "cone"
        case .hipRoof: return "pyramid"
        case .wave: return "water.waves"
        case .rectangle: return "rectangle"
        case .triangle: return "triangle"
        case .trapezoid: return "trapezoid.and.line.horizontal"
        case .circle: return "circle"
        case .sector: return "chart.pie"
        case .segment: return "circle.lefthalf.filled"
        case .polygon: return "skew"
        }
    }

    var params: [SurfaceParam] {
        func p(_ id: String, _ title: String, _ unit: String, _ initial: String) -> SurfaceParam {
            SurfaceParam(id: id, title: title, unit: unit, initial: initial)
        }
        switch self {
        case .vault: return [p("span", "Пролёт (ширина по низу)", "м", "4"), p("rise", "Подъём дуги (стрела)", "м", "1"), p("length", "Длина свода", "м", "6")]
        case .semicircleVault: return [p("span", "Пролёт (диаметр)", "м", "6"), p("length", "Длина свода", "м", "12")]
        case .dome: return [p("diameter", "Диаметр основания", "м", "4"), p("rise", "Высота купола", "м", "2")]
        case .cone: return [p("diameter", "Диаметр основания", "м", "4"), p("rise", "Высота конуса", "м", "1,5")]
        case .hipRoof: return [p("length", "Длина основания", "м", "6"), p("width", "Ширина основания", "м", "4"), p("rise", "Высота шатра", "м", "1,5")]
        case .wave: return [p("span", "Ширина по прямой", "м", "6"), p("amplitude", "Высота волны (от низа до верха)", "м", "0,5"), p("waves", "Число волн", "шт.", "2"), p("length", "Длина", "м", "4")]
        case .rectangle: return [p("length", "Длина", "м", "5"), p("width", "Ширина", "м", "3")]
        case .triangle: return [p("base", "Основание", "м", "6"), p("height", "Высота", "м", "2")]
        case .trapezoid: return [p("bottom", "Нижнее основание", "м", "6"), p("top", "Верхнее основание", "м", "3"), p("height", "Высота", "м", "2")]
        case .circle: return [p("diameter", "Диаметр", "м", "3")]
        case .sector: return [p("radius", "Радиус", "м", "2"), p("angle", "Угол сектора", "°", "90")]
        case .segment: return [p("span", "Хорда (ширина по низу)", "м", "4"), p("rise", "Подъём дуги", "м", "1")]
        case .polygon: return []
        }
    }
}

/// Результат обмера формы. Все размеры — в метрах, площади — м², объём — м³.
struct SurfaceMeasure: Equatable {
    /// Площадь самой поверхности (развёртка): по ней считают покрытие, краску, утеплитель.
    let area: Double
    /// Площадь в плане (тень сверху) — для кривых поверхностей; у плоской фигуры равна `area`.
    let projection: Double
    /// Периметр поверхности по краю (для плоской фигуры — её периметр; для свода — две дуги и два края).
    let perimeter: Double
    /// Длина дуги поперёк свода или образующей купола/конуса; nil — у формы её нет.
    var arcLength: Double? = nil
    /// Два торца свода (сегменты под дугой); nil — у формы нет торцов.
    var endsArea: Double? = nil
    /// Объём под поверхностью; nil — для плоских фигур.
    var volume: Double? = nil
    /// Радиус дуги или сферы; nil — не применимо.
    var radius: Double? = nil
}

struct SurfaceShapeError: Error, LocalizedError, Equatable {
    let message: String
    var errorDescription: String? { message }
}

enum SurfaceGeometry {
    // MARK: Дуга окружности по хорде и подъёму (формулы — ArcMath в Calculator.swift, общие с калькулятором свода)

    static func arcRadius(chord: Double, rise: Double) -> Double { ArcMath.radius(chord: chord, rise: rise) }
    static func arcAngle(chord: Double, rise: Double) -> Double { ArcMath.angle(chord: chord, rise: rise) }
    static func arcLength(chord: Double, rise: Double) -> Double { ArcMath.length(chord: chord, rise: rise) }
    static func segmentArea(chord: Double, rise: Double) -> Double { ArcMath.segmentArea(chord: chord, rise: rise) }

    // MARK: Волна

    /// Длина синусоиды y = (A/2)·sin(2π·n·x / w) на ширине w — численно (Симпсон, 2000 шагов: точность лучше 1 мм на 10 м).
    static func waveLength(span: Double, amplitude: Double, waves: Double) -> Double {
        let k = 2 * Double.pi * waves / span, a = amplitude / 2
        let steps = 2000
        let h = span / Double(steps)
        func f(_ x: Double) -> Double { let d = a * k * cos(k * x); return (1 + d * d).squareRoot() }
        var sum = f(0) + f(span)
        for i in 1..<steps { sum += f(Double(i) * h) * (i % 2 == 0 ? 2 : 4) }
        return sum * h / 3
    }

    // MARK: Контур по точкам

    /// Точки контура из текста: «0 0; 4 0; 4 3; 0 3» — пары x y через пробел, точку с запятой или с новой строки.
    /// Десятичная запятая допускается («2,5 1»). Возвращает nil, если пару не разобрать.
    static func parsePoints(_ text: String) -> [(x: Double, y: Double)]? {
        let groups = text.split(whereSeparator: { $0 == ";" || $0 == "\n" }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var points: [(x: Double, y: Double)] = []
        for group in groups {
            let parts = group.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "/" }).map(String.init)
            guard parts.count == 2,
                  let x = Double(parts[0].replacingOccurrences(of: ",", with: ".")),
                  let y = Double(parts[1].replacingOccurrences(of: ",", with: ".")),
                  x.isFinite, y.isFinite else { return nil }
            points.append((x, y))
        }
        return points
    }

    /// Площадь многоугольника по формуле Гаусса (шнурка) и его периметр.
    static func polygon(_ points: [(x: Double, y: Double)]) -> (area: Double, perimeter: Double) {
        guard points.count >= 3 else { return (0, 0) }
        var twice = 0.0, perimeter = 0.0
        for i in points.indices {
            let a = points[i], b = points[(i + 1) % points.count]
            twice += a.x * b.y - b.x * a.y
            perimeter += hypot(b.x - a.x, b.y - a.y)
        }
        return (abs(twice) / 2, perimeter)
    }

    /// Пересекаются ли стороны контура (восьмёрка, бабочка): у такого контура площадь не имеет смысла.
    static func selfIntersects(_ points: [(x: Double, y: Double)]) -> Bool {
        let n = points.count
        guard n >= 4 else { return false }
        func cross(_ o: (x: Double, y: Double), _ a: (x: Double, y: Double), _ b: (x: Double, y: Double)) -> Double {
            (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
        }
        for i in 0..<n {
            for j in (i + 1)..<n {
                // Соседние стороны (и первая с последней) делят вершину — их не сравниваем.
                if j == i + 1 || (i == 0 && j == n - 1) { continue }
                let p1 = points[i], p2 = points[(i + 1) % n], q1 = points[j], q2 = points[(j + 1) % n]
                let d1 = cross(q1, q2, p1), d2 = cross(q1, q2, p2), d3 = cross(p1, p2, q1), d4 = cross(p1, p2, q2)
                if ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) && ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0)) { return true }
            }
        }
        return false
    }

    // MARK: Обмер формы

    /// Обмер формы по введённым размерам. `values` — числа по id из `kind.params`; для контура — `points`.
    static func measure(_ kind: SurfaceShapeKind, _ values: [String: Double], points: [(x: Double, y: Double)] = []) throws -> SurfaceMeasure {
        func v(_ id: String) throws -> Double {
            guard let value = values[id], value.isFinite, value > 0, value <= 100_000 else {
                let title = kind.params.first { $0.id == id }?.title ?? id
                throw SurfaceShapeError(message: "Проверьте поле «\(title)»: введите положительное число.")
            }
            return value
        }
        switch kind {
        case .vault, .semicircleVault:
            let span = try v("span"), length = try v("length")
            let rise = kind == .semicircleVault ? span / 2 : try v("rise")
            guard rise <= span * 2 else { throw SurfaceShapeError(message: "Подъём дуги больше двух пролётов — проверьте размеры.") }
            let arc = arcLength(chord: span, rise: rise), segment = segmentArea(chord: span, rise: rise)
            return SurfaceMeasure(area: arc * length, projection: span * length, perimeter: 2 * arc + 2 * length,
                                  arcLength: arc, endsArea: 2 * segment, volume: segment * length, radius: arcRadius(chord: span, rise: rise))
        case .dome:
            let a = try v("diameter") / 2, h = try v("rise")
            guard h <= 2 * a * 10 else { throw SurfaceShapeError(message: "Купол выше десяти диаметров — проверьте размеры.") }
            // Сферический сегмент: S = π(a² + h²), R = (a² + h²) / 2h, V = πh²(3R − h) / 3.
            let r = (a * a + h * h) / (2 * h)
            let meridian = r * 2 * atan(h / a) // дуга от края до вершины: угол 2·atan(h/a) от оси сферы
            return SurfaceMeasure(area: Double.pi * (a * a + h * h), projection: Double.pi * a * a, perimeter: 2 * Double.pi * a,
                                  arcLength: meridian, volume: Double.pi * h * h * (3 * r - h) / 3, radius: r)
        case .cone:
            let r = try v("diameter") / 2, h = try v("rise")
            let slant = (r * r + h * h).squareRoot()
            return SurfaceMeasure(area: Double.pi * r * slant, projection: Double.pi * r * r, perimeter: 2 * Double.pi * r,
                                  arcLength: slant, volume: Double.pi * r * r * h / 3)
        case .hipRoof:
            let a = try v("length"), b = try v("width"), h = try v("rise")
            // Две трапеции-треугольника по длине (апофема к стороне a) и две по ширине (к стороне b), вершина одна — пирамида.
            let toLong = (h * h + b * b / 4).squareRoot(), toShort = (h * h + a * a / 4).squareRoot()
            let area = a * toLong + b * toShort
            let hip = (h * h + a * a / 4 + b * b / 4).squareRoot()
            return SurfaceMeasure(area: area, projection: a * b, perimeter: 2 * (a + b), arcLength: hip, volume: a * b * h / 3)
        case .wave:
            let span = try v("span"), amplitude = try v("amplitude"), waves = try v("waves"), length = try v("length")
            guard waves.rounded() == waves || waves * 2 == (waves * 2).rounded() else {
                throw SurfaceShapeError(message: "Число волн — целое или половинка (1; 1,5; 2…).")
            }
            let profile = waveLength(span: span, amplitude: amplitude, waves: waves)
            return SurfaceMeasure(area: profile * length, projection: span * length, perimeter: 2 * profile + 2 * length, arcLength: profile)
        case .rectangle:
            let a = try v("length"), b = try v("width")
            return SurfaceMeasure(area: a * b, projection: a * b, perimeter: 2 * (a + b))
        case .triangle:
            // Равнобедренный треугольник по основанию и высоте (фронтон); площадь от формы не зависит.
            let base = try v("base"), h = try v("height")
            let side = (h * h + base * base / 4).squareRoot()
            return SurfaceMeasure(area: base * h / 2, projection: base * h / 2, perimeter: base + 2 * side)
        case .trapezoid:
            let bottom = try v("bottom"), top = try v("top"), h = try v("height")
            let side = (h * h + pow((bottom - top) / 2, 2)).squareRoot()
            let area = (bottom + top) / 2 * h
            return SurfaceMeasure(area: area, projection: area, perimeter: bottom + top + 2 * side)
        case .circle:
            let r = try v("diameter") / 2
            return SurfaceMeasure(area: Double.pi * r * r, projection: Double.pi * r * r, perimeter: 2 * Double.pi * r, radius: r)
        case .sector:
            let r = try v("radius"), angle = try v("angle")
            guard angle <= 360 else { throw SurfaceShapeError(message: "Угол сектора — до 360°.") }
            let t = angle * Double.pi / 180
            let area = r * r * t / 2
            return SurfaceMeasure(area: area, projection: area, perimeter: r * t + (angle < 360 ? 2 * r : 0), arcLength: r * t, radius: r)
        case .segment:
            let chord = try v("span"), rise = try v("rise")
            guard rise <= chord * 2 else { throw SurfaceShapeError(message: "Подъём дуги больше двух хорд — проверьте размеры.") }
            let area = segmentArea(chord: chord, rise: rise), arc = arcLength(chord: chord, rise: rise)
            return SurfaceMeasure(area: area, projection: area, perimeter: arc + chord, arcLength: arc, radius: arcRadius(chord: chord, rise: rise))
        case .polygon:
            guard points.count >= 3 else { throw SurfaceShapeError(message: "Нужно не меньше трёх точек контура.") }
            guard !selfIntersects(points) else { throw SurfaceShapeError(message: "Стороны контура пересекаются — введите точки по порядку обхода.") }
            let result = polygon(points)
            guard result.area > 0 else { throw SurfaceShapeError(message: "Точки лежат на одной линии — площадь нулевая.") }
            return SurfaceMeasure(area: result.area, projection: result.area, perimeter: result.perimeter)
        }
    }
}
