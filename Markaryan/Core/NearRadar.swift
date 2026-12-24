import Foundation

// MARK: - «Магазины рядом»: круги вокруг объекта
// Чертит только то, что известно: расстояние и сторона света. Круги — целые километры под самые дальние точки, север вверху.
// Точки, что легли бы друг на друга, чуть разводятся по кругу: расстояние остаётся верным. Только Foundation (Tests/ShopCompare).

struct NearRadar: Equatable {
    struct Dot: Equatable, Identifiable {
        var id: Int
        /// Место в круге радиусом 1: x — на восток, y — вниз (на юг).
        var x: Double, y: Double
    }

    /// Радиусы трёх кругов, км.
    var rings: [Double]
    var dots: [Dot]

    private static let scales: [[Double]] = [[0.3, 0.6, 1], [0.5, 1, 2], [1, 3, 6], [2, 5, 10], [5, 10, 20], [10, 20, 40]]

    /// `points` — от объекта на восток и на север, метры; номер точки — её место в списке.
    init(points: [(east: Double, north: Double)]) {
        let far = points.map { ($0.east * $0.east + $0.north * $0.north).squareRoot() / 1_000 }.max() ?? 0
        let rings = Self.scales.first { far <= $0[2] } ?? Self.scales[Self.scales.count - 1]
        self.rings = rings
        dots = []
        for (index, point) in points.enumerated() {
            let km = (point.east * point.east + point.north * point.north).squareRoot() / 1_000
            // Ближе 0,16 точка легла бы на сам объект.
            let radius = min(1, max(0.16, Self.radius(km, rings)))
            var angle = atan2(-point.north, point.east), step = 0
            func place(_ a: Double) -> Dot { Dot(id: index, x: radius * cos(a), y: radius * sin(a)) }
            let base = angle
            while step < 24, dots.contains(where: { Self.near($0, place(angle)) }) {
                step += 1
                angle = base + (step % 2 == 0 ? -1 : 1) * Double((step + 1) / 2) * 0.13
            }
            dots.append(place(angle))
        }
    }

    /// Круги стоят ровно через треть, хотя километры между ними разные: рядом с домом — подробнее.
    static func radius(_ km: Double, _ rings: [Double]) -> Double {
        guard rings.count == 3, km > 0 else { return 0 }
        if km <= rings[0] { return km / rings[0] / 3 }
        if km <= rings[1] { return (1 + (km - rings[0]) / (rings[1] - rings[0])) / 3 }
        return (2 + (km - rings[1]) / (rings[2] - rings[1])) / 3
    }

    private static func near(_ a: Dot, _ b: Dot) -> Bool { (a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y) < 0.2 * 0.2 }

    /// Метры на восток и на север от одной точки до другой: для города хватает плоской карты.
    static func offset(from a: (latitude: Double, longitude: Double), to b: (latitude: Double, longitude: Double)) -> (east: Double, north: Double) {
        let metre = 111_320.0
        return ((b.longitude - a.longitude) * metre * cos(a.latitude * .pi / 180), (b.latitude - a.latitude) * metre)
    }
}
