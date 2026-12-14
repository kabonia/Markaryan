import Foundation
// AR-часть адаптера (лидар, куски сетки кадра) — в Views/SurfaceCaptureView.swift: Core собирается в тестах без ARKit.

// MARK: - Обмер формы камерой: точки, отмеченные в AR (мир ARKit: y — вверх, метры) → размеры формы для SurfaceGeometry.
// Человек отмечает точки по шагам («левая пята», «правая пята», «точки по дуге», «конец навеса»), а здесь по ним
// подбирается дуга, купол, шатёр или плоский контур. Только Foundation — проверяется тестами (Tests/SurfaceCapture).
// Все обращения к сетке лидара (LidarMesher, MeshMeasure, LidarScanModel) — только в `SurfaceMeshAdapter` ниже:
// если их API поменяется, правка будет в одном месте.

/// Что отмечает человек на шаге.
enum CaptureRole: String, CaseIterable, Codable {
    case leftBase, rightBase, arc, end, rim, top, corner
}

struct CaptureStep: Equatable {
    let role: CaptureRole
    /// Подсказка поверх камеры.
    let prompt: String
    let minPoints: Int
    let maxPoints: Int
}

/// Итог обмера: форма и её размеры (в метрах) — для листа «По форме».
struct CaptureResult: Equatable {
    let kind: SurfaceShapeKind
    var values: [String: Double] = [:]
    /// Контур в своей плоскости (для `.polygon`), метры.
    var points: [CapturePoint2] = []
    /// Разброс точек относительно подобранной формы, м (СКО): чем меньше, тем точнее отмечено.
    var spread: Double = 0
    /// Предупреждение человеку (точки не в одной плоскости, дуга неровная…); nil — всё хорошо.
    var warning: String? = nil
    /// Дуга прогибается вниз (тент, чаша, воронка): площадь та же, на листе — «прогибом вниз».
    var downward = false
}

struct CapturePoint2: Equatable {
    var x: Double
    var y: Double
}

struct SurfaceCaptureError: Error, LocalizedError, Equatable {
    let message: String
    var errorDescription: String? { message }
}

enum SurfaceCapture {
    /// Порядок шагов для формы; nil — эту форму камерой не меряют (волна, сектор — вводят размеры).
    static func steps(for kind: SurfaceShapeKind) -> [CaptureStep]? {
        switch kind {
        case .vault, .semicircleVault:
            return [CaptureStep(role: .leftBase, prompt: "Наведите на левый край дуги — где она начинается — и добавьте точку", minPoints: 1, maxPoints: 1),
                    CaptureStep(role: .rightBase, prompt: "Теперь правый край дуги, с другой стороны", minPoints: 1, maxPoints: 1),
                    CaptureStep(role: .arc, prompt: "Отметьте 2–6 точек по дуге, обязательно самую высокую (или самую низкую). Больше точек — точнее", minPoints: 1, maxPoints: 8),
                    CaptureStep(role: .end, prompt: "Отойдите к другому концу и отметьте любую точку его края", minPoints: 1, maxPoints: 1)]
        case .segment:
            return [CaptureStep(role: .leftBase, prompt: "Наведите на левый край дуги — где она начинается — и добавьте точку", minPoints: 1, maxPoints: 1),
                    CaptureStep(role: .rightBase, prompt: "Теперь правый край дуги, с другой стороны", minPoints: 1, maxPoints: 1),
                    CaptureStep(role: .arc, prompt: "Отметьте 2–6 точек по дуге, обязательно самую высокую (или самую низкую)", minPoints: 1, maxPoints: 8)]
        case .dome, .cone:
            return [CaptureStep(role: .rim, prompt: "Отметьте 3–8 точек по нижнему краю, обходя его по кругу", minPoints: 3, maxPoints: 8),
                    CaptureStep(role: .top, prompt: kind == .dome ? "Наведите на самый верх купола (или на дно чаши)" : "Наведите на вершину конуса (или на дно воронки)", minPoints: 1, maxPoints: 1)]
        case .hipRoof:
            return [CaptureStep(role: .corner, prompt: "Отметьте 4 угла основания по порядку обхода", minPoints: 4, maxPoints: 4),
                    CaptureStep(role: .top, prompt: "Наведите на вершину шатра", minPoints: 1, maxPoints: 1)]
        case .circle:
            return [CaptureStep(role: .rim, prompt: "Отметьте 3–8 точек по краю круга", minPoints: 3, maxPoints: 8)]
        case .rectangle, .triangle, .trapezoid, .polygon:
            return [CaptureStep(role: .corner, prompt: "Отметьте углы по порядку обхода — по краю поверхности", minPoints: 3, maxPoints: 16)]
        case .wave, .sector, .cylinder, .curvedWall:
            return nil
        }
    }

    // MARK: Подбор формы

    /// Размеры формы по отмеченным точкам (мир ARKit, метры). Плоские фигуры возвращаются контуром `.polygon`.
    static func solve(_ kind: SurfaceShapeKind, _ marks: [CaptureRole: [P3]]) throws -> CaptureResult {
        func need(_ role: CaptureRole, _ count: Int) throws -> [P3] {
            let points = marks[role] ?? []
            guard points.count >= count else { throw SurfaceCaptureError(message: "Не хватает точек: отметьте все шаги.") }
            return points
        }
        switch kind {
        case .vault, .semicircleVault, .segment:
            let left = try need(.leftBase, 1)[0], right = try need(.rightBase, 1)[0]
            let fit = try fitArc(left: left, right: right, arc: try need(.arc, 1))
            var result = CaptureResult(kind: kind == .segment ? .segment : .vault, values: ["span": fit.span, "rise": fit.rise], spread: fit.spread,
                                       downward: fit.downward)
            if kind != .segment {
                let end = try need(.end, 1)[0]
                let length = abs((end - left).dot(fit.normal))
                guard length > 0.05 else { throw SurfaceCaptureError(message: "Конец навеса там же, где арка: отойдите вдоль навеса к другому краю.") }
                result.values["length"] = length
            }
            if kind == .semicircleVault, abs(fit.rise - fit.span / 2) > 0.1 * fit.span {
                result.warning = localized("Это не полукруг: подъём %@ при пролёте %@ — посчитано как дуга.", lengthText(fit.rise), lengthText(fit.span))
            } else if fit.spread > 0.05 {
                result.warning = localized("Точки дуги разбросаны на %@ — переснимите их внимательнее.", lengthText(fit.spread))
            }
            return result
        case .dome, .cone, .circle:
            let rim = try need(.rim, 3)
            let circle = try fitCircle(rim)
            var result = CaptureResult(kind: kind, values: ["diameter": circle.radius * 2], spread: circle.spread)
            if kind != .circle {
                let top = try need(.top, 1)[0]
                // Выше края — купол, конус; ниже — чаша, воронка (прогиб вниз).
                let rise = (top - circle.center).dot(circle.normal.y >= 0 ? circle.normal : circle.normal * -1)
                guard abs(rise) > 0.05 else { throw SurfaceCaptureError(message: "Верх на уровне края: наведите на самую высокую (или самую низкую) точку.") }
                result.values["rise"] = abs(rise)
                result.downward = rise < 0
            }
            if circle.spread > 0.05 { result.warning = localized("Точки края не ложатся на круг (разброс %@) — переснимите их.", lengthText(circle.spread)) }
            return result
        case .hipRoof:
            let c = try need(.corner, 4), top = try need(.top, 1)[0]
            let length = ((c[1] - c[0]).length + (c[3] - c[2]).length) / 2
            let width = ((c[2] - c[1]).length + (c[0] - c[3]).length) / 2
            let plane = try fitPlane(Array(c.prefix(4)))
            let rise = abs((top - plane.origin).dot(plane.normal))
            guard rise > 0.05 else { throw SurfaceCaptureError(message: "Вершина на уровне углов: наведите на самую высокую точку шатра.") }
            var result = CaptureResult(kind: .hipRoof, values: ["length": length, "width": width, "rise": rise], spread: plane.spread)
            let diagonals = ((c[2] - c[0]).length, (c[3] - c[1]).length)
            if abs(diagonals.0 - diagonals.1) > 0.05 * max(diagonals.0, diagonals.1) {
                result.warning = localized("Основание не прямоугольное (диагонали %@ и %@) — площадь приблизительная.", lengthText(diagonals.0), lengthText(diagonals.1))
            }
            return result
        case .rectangle, .triangle, .trapezoid, .polygon:
            return try flatContour(try need(.corner, 3))
        case .wave, .sector, .cylinder, .curvedWall:
            throw SurfaceCaptureError(message: "Эту форму камерой не меряют — введите размеры.")
        }
    }

    // MARK: Дуга по двум пятам и точкам на ней

    struct ArcFit: Equatable {
        let span: Double
        let rise: Double
        /// Нормаль к плоскости дуги — вдоль навеса.
        let normal: P3
        let spread: Double
        /// Точки дуги ниже краёв — прогиб вниз (подъём `rise` — его глубина).
        var downward = false
    }

    /// Дуга окружности через обе пяты: центр — на перпендикуляре к середине пролёта, на высоте k над линией пят.
    /// Плоскость дуги — вертикальная плоскость через пяты (ось y мира — вверх). Подбор k — метод наименьших квадратов
    /// по уравнению окружности u² − c·u + v² − 2·v·k = 0 (замкнутая формула), разброс — СКО расстояний до дуги.
    static func fitArc(left: P3, right: P3, arc: [P3]) throws -> ArcFit {
        let chord = right - left
        let span = chord.length
        guard span > 0.2 else { throw SurfaceCaptureError(message: "Пяты слишком близко: отметьте низ дуги с двух сторон.") }
        let e1 = chord * (1 / span)
        let up = P3(x: 0, y: 1, z: 0)
        let vertical = up - e1 * up.dot(e1)
        guard vertical.length > 0.3 else { throw SurfaceCaptureError(message: "Пяты одна над другой: отметьте низ дуги слева и справа.") }
        let e2 = vertical.unit
        let normal = e1.cross(e2)
        var uv = arc.map { p -> (u: Double, v: Double) in let d = p - left; return (d.dot(e1), d.dot(e2)) }
        // Все точки ниже краёв — прогиб вниз: считаем как зеркальную дугу вверх, площадь та же.
        let downward = uv.allSatisfy { $0.v < -0.02 }
        if downward { uv = uv.map { ($0.u, -$0.v) } }
        let vv = uv.reduce(0) { $0 + $1.v * $1.v }
        guard vv > 1e-4, uv.allSatisfy({ $0.v > 0.02 }) else {
            throw SurfaceCaptureError(message: "Точки дуги должны быть все выше краёв или все ниже — отметьте одну дугу.")
        }
        let k = uv.reduce(0) { $0 + $1.v * ($1.u * $1.u - span * $1.u + $1.v * $1.v) } / (2 * vv)
        let radius = (span * span / 4 + k * k).squareRoot()
        let rise = k + radius
        guard rise > 0.02 else { throw SurfaceCaptureError(message: "Не получилось подобрать дугу — переснимите точки.") }
        let spread = (uv.reduce(0) { sum, p in let d = hypot(p.u - span / 2, p.v - k) - radius; return sum + d * d } / Double(uv.count)).squareRoot()
        return ArcFit(span: span, rise: rise, normal: normal, spread: spread, downward: downward)
    }

    // MARK: Плоскость и круг

    struct Plane: Equatable {
        let origin: P3
        let normal: P3
        /// Наибольшее отклонение точек от плоскости, м.
        let spread: Double
    }

    /// Плоскость по точкам контура: нормаль по Ньюэллу (устойчиво для неровного многоугольника), начало — центр точек.
    static func fitPlane(_ points: [P3]) throws -> Plane {
        guard points.count >= 3 else { throw SurfaceCaptureError(message: "Нужно не меньше трёх точек.") }
        var n = P3(x: 0, y: 0, z: 0)
        for i in points.indices {
            let a = points[i], b = points[(i + 1) % points.count]
            n = n + P3(x: (a.y - b.y) * (a.z + b.z), y: (a.z - b.z) * (a.x + b.x), z: (a.x - b.x) * (a.y + b.y))
        }
        guard n.length > 1e-6 else { throw SurfaceCaptureError(message: "Точки лежат на одной линии — отметьте их по краю, а не в ряд.") }
        let normal = n.unit
        let origin = points.reduce(P3(x: 0, y: 0, z: 0)) { $0 + $1 } * (1 / Double(points.count))
        let spread = points.map { abs(($0 - origin).dot(normal)) }.max() ?? 0
        return Plane(origin: origin, normal: normal, spread: spread)
    }

    /// Базис в плоскости: первая ось — от центра к первой точке, вторая — перпендикулярно в плоскости.
    private static func basis(_ plane: Plane, toward first: P3) -> (P3, P3) {
        var e1 = (first - plane.origin) - plane.normal * (first - plane.origin).dot(plane.normal)
        if e1.length < 1e-6 { e1 = abs(plane.normal.y) < 0.9 ? P3(x: 0, y: 1, z: 0).cross(plane.normal) : P3(x: 1, y: 0, z: 0).cross(plane.normal) }
        let u = e1.unit
        return (u, plane.normal.cross(u))
    }

    struct CircleFit: Equatable {
        let center: P3
        let radius: Double
        let normal: P3
        let spread: Double
    }

    /// Круг по точкам края (в любой плоскости): плоскость — по точкам, круг в ней — алгебраический подбор (Каса).
    static func fitCircle(_ points: [P3]) throws -> CircleFit {
        let plane = try fitPlane(points)
        let (e1, e2) = basis(plane, toward: points[0])
        let flat = points.map { p -> (Double, Double) in let d = p - plane.origin; return (d.dot(e1), d.dot(e2)) }
        // x² + y² + D·x + E·y + F = 0 → наименьшие квадраты по D, E, F (нормальные уравнения 3 × 3).
        var a = [[Double]](repeating: [0, 0, 0], count: 3), b = [0.0, 0, 0]
        for (x, y) in flat {
            let row = [x, y, 1.0], rhs = -(x * x + y * y)
            for i in 0..<3 { for j in 0..<3 { a[i][j] += row[i] * row[j] }; b[i] += row[i] * rhs }
        }
        guard let s = solve3(a, b) else { throw SurfaceCaptureError(message: "Точки края на одной линии — обойдите край по кругу.") }
        let cx = -s[0] / 2, cy = -s[1] / 2
        let r2 = cx * cx + cy * cy - s[2]
        guard r2 > 1e-4 else { throw SurfaceCaptureError(message: "Не получилось подобрать круг — переснимите точки края.") }
        let radius = r2.squareRoot()
        let spread = (flat.reduce(0) { sum, p in let d = hypot(p.0 - cx, p.1 - cy) - radius; return sum + d * d } / Double(flat.count)).squareRoot()
        let center = plane.origin + e1 * cx + e2 * cy
        return CircleFit(center: center, radius: radius, normal: plane.normal, spread: max(spread, plane.spread))
    }

    /// Плоский контур в любой плоскости (стена, скат, фронтон): точки в своей плоскости → контур для `.polygon`.
    static func flatContour(_ points: [P3]) throws -> CaptureResult {
        let plane = try fitPlane(points)
        let (e1, e2) = basis(plane, toward: points[0])
        let flat = points.map { p -> CapturePoint2 in let d = p - plane.origin; return CapturePoint2(x: d.dot(e1), y: d.dot(e2)) }
        // Сдвиг к нулю — чтобы в листе были понятные числа (левый нижний угол — 0 0).
        let minX = flat.map(\.x).min() ?? 0, minY = flat.map(\.y).min() ?? 0
        let shifted = flat.map { CapturePoint2(x: $0.x - minX, y: $0.y - minY) }
        var result = CaptureResult(kind: .polygon, points: shifted, spread: plane.spread)
        let size = max((shifted.map(\.x).max() ?? 0), (shifted.map(\.y).max() ?? 0))
        if plane.spread > max(0.04, 0.02 * size) {
            result.warning = localized("Точки не в одной плоскости (до %@). Для кривой поверхности выберите свод, купол или шатёр.", lengthText(plane.spread))
        }
        return result
    }

    /// Текст точек для поля «Контур по точкам»: «0 0; 4,2 0; …» в метрах или футах.
    static func pointsText(_ points: [CapturePoint2], feet: Bool) -> String {
        let k = feet ? 1 / 0.3048 : 1
        return points.map { "\(format($0.x * k)) \(format($0.y * k))" }.joined(separator: "; ")
    }

    // MARK: Помощники

    private static func format(_ value: Double) -> String { CalculationEngine.format((value * 100).rounded() / 100) }

    /// Длина для текста предупреждения: «1,20 м» или «3,94 ft» — как выбрано в профиле (ключ Units.key).
    /// Здесь только Foundation (без L10n.swift), поэтому настройку читаем напрямую — тем же ключом и правилом, что Units.imperial.
    static func lengthText(_ meters: Double) -> String {
        let defaults = UserDefaults.standard
        let imperial = defaults.object(forKey: "units.imperial") != nil ? defaults.bool(forKey: "units.imperial") : Locale.current.measurementSystem == .us
        return imperial ? format(meters / 0.3048) + " ft" : format(meters) + " " + localized("м")
    }

    /// Перевод из Localizable.xcstrings (в тестах на Linux — исходный русский текст) и подстановка аргументов.
    static func localized(_ key: String, _ args: CVarArg...) -> String {
        let format = Bundle.main.localizedString(forKey: key, value: key, table: nil)
        return args.isEmpty ? format : String(format: format, arguments: args)
    }

    /// Решение 3 × 3 по Крамеру; nil — система вырождена.
    static func solve3(_ a: [[Double]], _ b: [Double]) -> [Double]? {
        func det(_ m: [[Double]]) -> Double {
            m[0][0] * (m[1][1] * m[2][2] - m[1][2] * m[2][1]) - m[0][1] * (m[1][0] * m[2][2] - m[1][2] * m[2][0]) + m[0][2] * (m[1][0] * m[2][1] - m[1][1] * m[2][0])
        }
        let d = det(a)
        guard abs(d) > 1e-12 else { return nil }
        return (0..<3).map { col in det(a.enumerated().map { row in row.element.enumerated().map { $0.offset == col ? b[row.offset] : $0.element } }) / d }
    }
}

// MARK: - Адаптер к сетке лидара: единственное место, где «Поверхности любой формы» вызывают LidarMesher и MeshMeasure.

enum SurfaceMeshAdapter {
    /// Площадь реальной поверхности по сетке лидара внутри контура, отмеченного в плане (вид сверху, оси x и z мира).
    /// Подходит для навесов, куполов, кровель, насыпей — всего, что видно сверху или снизу; стены меряют контуром.
    static func area(chunks: [LidarChunk], outline: [P3]) -> Double {
        let (vertices, triangles) = worldMesh(chunks)
        let polygon = outline.map { P2(x: $0.x, z: $0.z) }
        guard polygon.count >= 3 else { return 0 }
        return MeshMeasure.surfaceArea(vertices, triangles: triangles) { inside(polygon, $0) }
    }

    /// Куски сетки → вершины в мире и треугольники (через LidarMesher.apply — как в LiDAR‑скане).
    static func worldMesh(_ chunks: [LidarChunk]) -> ([P3], [(Int, Int, Int)]) {
        var vertices: [P3] = [], triangles: [(Int, Int, Int)] = []
        for chunk in chunks {
            let base = vertices.count
            for v in chunk.vertices {
                let w = LidarMesher.apply(chunk.transform, v)
                vertices.append(P3(x: Double(w.x), y: Double(w.y), z: Double(w.z)))
            }
            var i = 0
            while i + 2 < chunk.faces.count {
                triangles.append((base + Int(chunk.faces[i]), base + Int(chunk.faces[i + 1]), base + Int(chunk.faces[i + 2])))
                i += 3
            }
        }
        return (vertices, triangles)
    }

    /// Точка внутри многоугольника в плане (луч вдоль x).
    static func inside(_ polygon: [P2], _ p: P2) -> Bool {
        var result = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let a = polygon[i], b = polygon[j]
            if (a.z > p.z) != (b.z > p.z), p.x < (b.x - a.x) * (p.z - a.z) / (b.z - a.z) + a.x { result.toggle() }
            j = i
        }
        return result
    }

}
