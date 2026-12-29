import Foundation

// MARK: - Участок на земле: куда в мире камеры ложится план
//
// Камера (ARKit) меряет от места, где её включили: x — восток, z — юг, y — вверх. План участка — x восток, y север. Сначала план
// ставится по GPS и компасу — это «примерно», ошибка бывает и 5–10 м. Встали на угол и сказали об этом — план сел на угол; второй
// угол выправил и поворот. Чистый Foundation (Tests/Parcel).

struct SiteFix: Equatable {
    /// Откуда знаем место.
    enum Way: Equatable {
        /// GPS и компас: ошибка в метрах.
        case gps(Double)
        /// Встали на один угол: место верное, поворот — по компасу.
        case corner
        /// Два угла и больше: место и поворот — по земле.
        case corners(Int)
    }

    /// Угол плана и где человек стоял, когда сказал «я на углу» (восток, север от начала камеры).
    struct Match: Equatable {
        var corner: SIMD2<Double>
        var at: SIMD2<Double>
    }

    /// Поворот плана против часовой, градусы.
    var turn: Double
    var shift: SIMD2<Double>
    var way: Way

    init(turn: Double = 0, shift: SIMD2<Double> = SIMD2(0, 0), way: Way = .gps(10)) { self.turn = turn; self.shift = shift; self.way = way }

    /// По GPS: телефон в точке `at` мира камеры стоит в точке `here` карты.
    init(gps here: GeoPoint, accuracy: Double, anchor: GeoPoint, at: SIMD2<Double>) {
        let mine = GeoMath.local([[here.lat, here.lon]], origin: anchor).first ?? SIMD2(0, 0)
        self.init(turn: 0, shift: at - mine, way: .gps(max(1, accuracy)))
    }

    /// Точка плана → мир (восток, север).
    func world(_ p: SIMD2<Double>) -> SIMD2<Double> { GeoMath.rotate(p, degrees: turn) + shift }
    /// Мир → план.
    func plan(_ p: SIMD2<Double>) -> SIMD2<Double> { GeoMath.rotate(p - shift, degrees: -turn) }

    enum Trouble: Error, Equatable {
        /// Между отмеченными углами на земле столько метров, а на плане — столько.
        case apart(ground: Double, plan: Double)
        /// Оба раза один и тот же угол или одно место.
        case same
    }

    /// План по отмеченным углам; `compass` — нынешнее положение: пока угол один, поворот берём у него.
    static func on(_ matches: [Match], compass: SiteFix) -> Result<SiteFix, Trouble> {
        guard let first = matches.first else { return .success(compass) }
        guard matches.count > 1 else {
            return .success(SiteFix(turn: compass.turn, shift: first.at - GeoMath.rotate(first.corner, degrees: compass.turn), way: .corner))
        }
        for i in matches.indices {
            for j in matches.indices where j > i {
                let ground = GeoMath.length(matches[i].at, matches[j].at), plan = GeoMath.length(matches[i].corner, matches[j].corner)
                if plan < 0.5 || ground < 0.5 { return .failure(.same) }
                // Рулетка и шаги расходятся; больше метра и 5 % — не тот угол.
                if abs(ground - plan) > max(1, plan * 0.05) { return .failure(.apart(ground: ground, plan: plan)) }
            }
        }
        // Поворот и сдвиг, при которых углы плана ложатся на отмеченные лучше всего.
        let n = Double(matches.count)
        let middle = matches.reduce(SIMD2(0, 0)) { $0 + $1.corner } / n, spot = matches.reduce(SIMD2(0, 0)) { $0 + $1.at } / n
        var c = 0.0, s = 0.0
        for m in matches {
            let a = m.corner - middle, b = m.at - spot
            c += a.x * b.x + a.y * b.y
            s += a.x * b.y - a.y * b.x
        }
        let turn = atan2(s, c) * 180 / .pi
        return .success(SiteFix(turn: turn, shift: spot - GeoMath.rotate(middle, degrees: turn), way: .corners(matches.count)))
    }

    // MARK: Где человек на участке

    struct Standing: Equatable {
        /// До ближайшей стороны, м.
        var distance: Double
        var side: Int
        var inside: Bool
        /// Ближайшая точка границы на плане.
        var nearest: SIMD2<Double>
    }

    /// Встали на угол — место проверено ногами; по GPS и компасу ошибка бывает и десять метров.
    var walked: Bool { if case .gps = way { false } else { true } }

    /// Человек не на участке, а дома или в дороге: до границы больше ста метров, и ошибкой GPS этого не объяснить.
    func away(_ standing: Standing?) -> Bool {
        guard case .gps(let error) = way, let standing, !standing.inside else { return false }
        return standing.distance > max(100, error * 3)
    }

    /// `at` — где стоит человек (восток, север от начала камеры).
    func standing(_ at: SIMD2<Double>, _ polygon: [SIMD2<Double>]) -> Standing? {
        guard polygon.count >= 3 else { return nil }
        let p = plan(at)
        var best: Standing?
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i + 1) % polygon.count], ab = b - a, long = (ab * ab).sum()
            let t = long > 0 ? max(0, min(1, ((p - a) * ab).sum() / long)) : 0
            let q = a + ab * t, far = GeoMath.length(p, q)
            if far < best?.distance ?? .infinity { best = Standing(distance: far, side: i, inside: false, nearest: q) }
        }
        best?.inside = GeoMath.contains(p, polygon)
        return best
    }

    /// Ближайший угол плана — его и предлагаем, когда человек говорит «я на углу».
    func corner(near at: SIMD2<Double>, _ polygon: [SIMD2<Double>]) -> Int? {
        polygon.indices.min { GeoMath.length(world(polygon[$0]), at) < GeoMath.length(world(polygon[$1]), at) }
    }
}
