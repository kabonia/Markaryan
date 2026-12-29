import Foundation

// MARK: - «Предмет в 3D»: рамка вокруг вещи — длина, ширина и высота без рулетки
// Рамку поворачиваем вокруг вещи, пока она не станет самой тесной: снимают вещь под любым углом, а длина нужна по ней самой.
// Одинокие точки, которые съёмка прицепила сбоку, не раздувают размер. Только Foundation — Tests/Pile.

struct ItemBox: Equatable, Sendable {
    /// Середина низа.
    let base: P3
    /// Поворот длинной стороны от оси x к z, радианы.
    let turn: Double
    /// Длина (большая сторона), ширина и высота, м.
    let length: Double
    let width: Double
    let height: Double

    init?(_ points: [P3]) {
        // Пять тысяч точек описывают вещь не хуже миллиона.
        let step = max(1, points.count / 5000)
        let picked = stride(from: 0, to: points.count, by: step).map { points[$0] }.filter { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }
        guard picked.count >= 8 else { return nil }
        func ends(_ values: [Double]) -> (low: Double, high: Double) {
            let sorted = values.sorted(), cut = Int(Double(sorted.count) * 0.002)
            return (sorted[cut], sorted[sorted.count - 1 - cut])
        }
        var best: (area: Double, turn: Double, a: (low: Double, high: Double), b: (low: Double, high: Double))?
        func attempt(_ angle: Double) {
            let c = cos(angle), s = sin(angle)
            let a = ends(picked.map { $0.x * c + $0.z * s }), b = ends(picked.map { -$0.x * s + $0.z * c })
            let area = (a.high - a.low) * (b.high - b.low)
            if best == nil || area < best!.area - 1e-9 { best = (area, angle, a, b) }
        }
        for degree in stride(from: 0.0, to: 90, by: 5) { attempt(degree * .pi / 180) }
        let rough = best!.turn
        for degree in stride(from: -5.0, through: 5, by: 1) { attempt(rough + degree * .pi / 180) }
        let y = ends(picked.map(\.y)), found = best!
        let a = found.a.high - found.a.low, b = found.b.high - found.b.low
        guard a > 0.005, b > 0.005, y.high - y.low > 0.005 else { return nil }
        let c = cos(found.turn), s = sin(found.turn), u = (found.a.low + found.a.high) / 2, v = (found.b.low + found.b.high) / 2
        base = P3(x: u * c - v * s, y: y.low, z: u * s + v * c)
        turn = a >= b ? found.turn : found.turn + .pi / 2
        length = max(a, b)
        width = min(a, b)
        height = y.high - y.low
    }

    /// Восемь углов: низ по кругу, потом верх в том же порядке.
    var corners: [P3] {
        let c = cos(turn), s = sin(turn)
        let floor = [(-1.0, -1.0), (1, -1), (1, 1), (-1, 1)].map { i, j -> P3 in
            let u = i * length / 2, v = j * width / 2
            return P3(x: base.x + u * c - v * s, y: base.y, z: base.z + u * s + v * c)
        }
        return floor + floor.map { P3(x: $0.x, y: $0.y + height, z: $0.z) }
    }

    /// Рёбра рамки — пары номеров углов.
    static let edges = [(0, 1), (1, 2), (2, 3), (3, 0), (4, 5), (5, 6), (6, 7), (7, 4), (0, 4), (1, 5), (2, 6), (3, 7)]

    /// Рёбра, у которых стоят подписи: длина, ширина и высота.
    static let labels = [(0, 1), (1, 2), (1, 5)]
}
