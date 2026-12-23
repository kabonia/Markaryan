import Foundation

/// Складной метр заставки: пять звеньев на шарнирах из сложенной пачки становятся домиком (Views/SplashView.swift).
/// Здесь только геометрия, без экрана. Единица длины — нижнее звено, то есть ширина дома; ось y — вверх, начало
/// координат — середина картинки, поэтому и пачка в начале, и дом в конце стоят по центру.
enum FoldingRuler {
    struct Point: Equatable {
        var x: Double
        var y: Double
    }

    /// Положение метра: угол каждого звена (градусы, против часовой стрелки) и шесть концов звеньев по порядку.
    struct Pose: Equatable {
        var angles: [Double]
        var joints: [Point]
    }

    /// Звенья по порядку: левая стена, левый скат, правый скат, правая стена, пол.
    static let lengths: [Double] = [0.82, 0.686, 0.686, 0.82, 1]
    /// Ширина звена и высота дома от пола до верхнего шарнира.
    static let width = 0.205
    static let rise = 1.29

    /// Поворот звена от предыдущего в готовом доме; в сложенном метре каждое звено лежит на предыдущем (−180°).
    private static let house: [Double] = [90, -46.8, -86.4, -46.8, -90]
    private static let folded = -180.0
    /// Когда звено поворачивается: доля ролика от начала до конца. Следующее трогается, пока предыдущее ещё идёт.
    private static let windows: [(from: Double, to: Double)] = [(0, 0), (0.06, 0.56), (0.16, 0.70), (0.28, 0.84), (0.40, 1)]
    /// К этой доле метр переезжает из середины экрана на место левой стены.
    private static let settle = 0.72

    /// Метр в момент `progress`: 0 — сложен, 1 — дом.
    static func pose(at progress: Double) -> Pose {
        let time = min(max(progress, 0), 1)
        var angle = house[0]
        var angles = [angle]
        for index in 1..<lengths.count {
            let part = eased((time - windows[index].from) / (windows[index].to - windows[index].from))
            angle += folded + (house[index] - folded) * part
            angles.append(angle)
        }
        // Сложенный метр высотой в самое длинное звено (1), дом — `rise`; оба по центру.
        let moved = eased(time / settle)
        var point = Point(x: -0.5 * moved, y: -(1 + (rise - 1) * moved) / 2)
        var joints = [point]
        for index in lengths.indices {
            let radians = angles[index] * .pi / 180
            point.x += lengths[index] * cos(radians)
            point.y += lengths[index] * sin(radians)
            joints.append(point)
        }
        return Pose(angles: angles, joints: joints)
    }

    /// Живая заставка начинается с готового дома — с того же кадра, что показал системный экран запуска: дом быстро
    /// разбирается в метр и складывается снова. `time` — доля ролика, ответ — положение для `pose(at:)`.
    static func replay(at time: Double) -> Double {
        let time = min(max(time, 0), 1)
        return time < unfold ? 1 - eased(time / unfold) : (time - unfold) / (1 - unfold)
    }
    /// Доля ролика, за которую дом разбирается.
    private static let unfold = 0.26

    /// Плавный разгон и торможение.
    private static func eased(_ value: Double) -> Double {
        let time = min(max(value, 0), 1)
        return time < 0.5 ? 2 * time * time : 1 - 2 * (1 - time) * (1 - time)
    }
}

/// Разметка картинки `LaunchMark` — первого кадра приложения: дом, название, линейка. Одна и та же картинка стоит в системном
/// экране запуска (Info.plist, UILaunchScreen) и в `SplashView`, по центру всего экрана; поверх неё приложение рисует только
/// то, что движется. Картинку по этим же числам рисует tools/media/launch-mark.js — меняете здесь, меняйте и там.
enum LaunchMark {
    static let width = 320.0
    static let height = 500.0
    /// Дом: верх и ширина нижнего звена (от него — все размеры метра).
    static let houseTop = 12.0
    static let base = 212.0
    static let houseHeight = 317.0
    /// Ниже этой линии от дома не остаётся ничего, даже тени: отсюда начинается название.
    static let titleTop = 344.0
    /// Полоса загрузки под делениями.
    static let trackTop = 441.0
    static let trackWidth = 210.0
    static let trackHeight = 7.0
    /// На iPad вся картинка крупнее.
    static let pad = 300.0 / 212.0
}

/// Живая заставка — раз в день: при первом запуске дня метр складывается, дальше сразу стоит готовый дом.
enum SplashDay {
    static func isDue(last: Date?, now: Date, calendar: Calendar = .current) -> Bool {
        guard let last else { return true }
        return !calendar.isDate(last, inSameDayAs: now)
    }
}
