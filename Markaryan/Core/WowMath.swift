import Foundation

/// Чистая математика «вау»‑эффектов (без UIKit/SwiftUI): кривые, задержки по очереди, морф контура.
/// Всё короткое: ни один эффект не длиннее `WowMath.maxDuration` и не держит касания.
enum WowMath {
    /// Самый длинный эффект, с.
    static let maxDuration = 0.9

    static func clamp01(_ x: Double) -> Double { x.isFinite ? min(1, max(0, x)) : 0 }

    /// Доля пройденного отрезка [start, start + duration] в момент t (0…1).
    static func local(_ t: Double, start: Double, duration: Double) -> Double {
        guard duration > 0 else { return t >= start ? 1 : 0 }
        return clamp01((t - start) / duration)
    }

    static func easeOutCubic(_ x: Double) -> Double {
        let p = 1 - clamp01(x)
        return 1 - p * p * p
    }

    static func easeInOutCubic(_ x: Double) -> Double {
        let x = clamp01(x)
        return x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
    }

    /// Выход с небольшим перелётом (пружинка «поп»): 0 → ~1.1 → 1.
    static func easeOutBack(_ x: Double, overshoot: Double = 1.70158) -> Double {
        let x = clamp01(x)
        let c3 = overshoot + 1
        let p = x - 1
        return 1 + c3 * p * p * p + overshoot * p * p
    }

    /// Задержка элемента номер `index` в очереди: шаг × номер, не больше `cap`.
    static func stagger(_ index: Int, step: Double, cap: Double = 0.4) -> Double {
        min(Double(max(index, 0)) * step, cap)
    }

    /// Появление «по запуску»: первый элемент открывает окно, остальные в окне тоже анимируются,
    /// после окна (возврат на экран) — сразу на месте.
    static func shouldAnimate(firstStart: Date?, now: Date, window: Double = 0.6) -> Bool {
        guard let firstStart else { return true }
        return now.timeIntervalSince(firstStart) < window
    }

    /// Морф контура: точки «как снял iPhone» → выровненные. Разное число точек — сразу итог.
    static func morph(from a: [SIMD2<Double>], to b: [SIMD2<Double>], t: Double) -> [SIMD2<Double>] {
        guard a.count == b.count, !a.isEmpty else { return b }
        let k = clamp01(t)
        return zip(a, b).map { p, q in p + (q - p) * k }
    }

    /// Масштаб падающего предмета: 0.6 → 1.05 → 1 (доля времени x 0…1).
    static func dropScale(_ x: Double) -> Double {
        let x = clamp01(x)
        if x < 0.65 { return 0.6 + 0.45 * easeOutCubic(x / 0.65) }
        return 1.05 - 0.05 * easeInOutCubic((x - 0.65) / 0.35)
    }

    /// Камера «сверху → в перспективу»: доля пути с плавным стартом и финишем.
    static func cameraBlend(_ x: Double) -> Double { easeInOutCubic(x) }

    /// Расписание галочек на углах: начало каждой (с), все уложены до `end`.
    static func tickTimes(count: Int, start: Double, end: Double) -> [Double] {
        guard count > 0 else { return [] }
        guard count > 1 else { return [start] }
        let step = max(0, end - start) / Double(count - 1)
        return (0..<count).map { start + Double($0) * step }
    }
}
