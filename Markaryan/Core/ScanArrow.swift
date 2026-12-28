import Foundation

// MARK: - Стрелка скана: куда повернуть телефон, чтобы доснять пропущенное
// Место выбирает `RoomModelCoverage` (самая большая неснятая часть стены, пола или потолка), здесь — куда к нему повернуть сейчас.
// Считается от взгляда камеры и вертикали, а не от осей телефона: держат ли его стоя или лёжа, стрелка показывает одинаково.

struct ScanArrow: Equatable {
    /// Куда смотрит стрелка на экране: 0 — вправо, π/2 — вниз, π — влево, −π/2 — вверх.
    var angle: Double
    /// Сколько ещё повернуть, радиан.
    var turn: Double
    /// Место уже в кадре: стрелка не нужна, мигает само место.
    var inView: Bool

    /// Половина кадра телефона, который держат вертикально.
    static let across = 24.0 * Double.pi / 180, up = 30.0 * Double.pi / 180

    /// `camera` — камера в мире (16 чисел по столбцам), `target` — место в тех же координатах. nil — телефон стоит на нём.
    static func aim(camera m: [Float], target: SIMD3<Float>) -> ScanArrow? {
        guard m.count == 16 else { return nil }
        let to = SIMD3<Double>(Double(target.x - m[12]), Double(target.y - m[13]), Double(target.z - m[14]))
        let look = SIMD3<Double>(-Double(m[8]), -Double(m[9]), -Double(m[10]))
        let far = (to.x * to.x + to.y * to.y + to.z * to.z).squareRoot(), size = (look.x * look.x + look.y * look.y + look.z * look.z).squareRoot()
        guard far > 0.15, size > 1e-6, far.isFinite else { return nil }
        let flatLook = (look.x * look.x + look.z * look.z).squareRoot(), flatTo = (to.x * to.x + to.z * to.z).squareRoot()
        // Смотрим почти в пол или в потолок, или место прямо над головой: поворота в сторону нет, только вверх или вниз.
        var side = 0.0
        if flatLook > 0.17 * size, flatTo > 0.17 * far {
            side = atan2(look.x * to.z - look.z * to.x, look.x * to.x + look.z * to.z)
        }
        let rise = atan2(to.y, flatTo) - atan2(look.y, flatLook)
        let inView = abs(side) < across && abs(rise) < up
        // Место сбоку или за спиной — сначала повернуться: наклон на таком повороте только сбивает.
        let height = abs(side) > .pi / 3 ? 0 : rise
        return ScanArrow(angle: atan2(-height, side), turn: (side * side + height * height).squareRoot(), inView: inView)
    }

    /// Стрелка не дёргается: новое направление подтягивается к прежнему, а не прыгает.
    func eased(from old: ScanArrow?, share: Double = 0.45) -> ScanArrow {
        guard let old, !old.inView, !inView else { return self }
        var out = self
        let step = remainder(angle - old.angle, 2 * .pi)
        out.angle = abs(step) > 2.6 ? angle : remainder(old.angle + step * share, 2 * .pi)
        out.turn = old.turn + (turn - old.turn) * share
        return out
    }
}
