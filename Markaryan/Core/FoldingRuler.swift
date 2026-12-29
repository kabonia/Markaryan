import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Складной метр: на заставке пять звеньев из сложенной пачки становятся домиком (Views/SplashView.swift), на экранах входа тот же
/// метр складывается в телефон, конверт и галочку (`RulerFigure`). Здесь только геометрия. Единица длины — нижнее звено, то есть ширина дома; ось y — вверх, начало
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

    /// Плавный разгон и торможение.
    private static func eased(_ value: Double) -> Double {
        let time = min(max(value, 0), 1)
        return time < 0.5 ? 2 * time * time : 1 - 2 * (1 - time) * (1 - time)
    }

    /// Проём готового дома, по внутреннему краю звеньев: через него заставка открывает приложение.
    static let opening: [Point] = {
        let walls = Array(pose(at: 1).joints.prefix(5)), inset = width / 2
        return walls.indices.map { index in
            let before = walls[(index + 4) % 5], corner = walls[index], after = walls[(index + 1) % 5]
            let first = inward(before, corner), second = inward(corner, after)
            let share = inset / (1 + first.x * second.x + first.y * second.y)
            return Point(x: corner.x + (first.x + second.x) * share, y: corner.y + (first.y + second.y) * share)
        }
    }()

    /// Куда от стены внутрь дома: контур идёт по часовой стрелке.
    private static func inward(_ from: Point, _ to: Point) -> Point {
        let x = to.x - from.x, y = to.y - from.y, length = (x * x + y * y).squareRoot()
        return Point(x: y / length, y: -x / length)
    }
}

// MARK: - Фигуры на экранах входа

/// Метр на экране, в точках: начало первого звена, ширина, длины и углы звеньев (градусы против часовой стрелки).
struct RulerPose: Equatable {
    var x: Double
    var y: Double
    var width: Double
    var lengths: [Double]
    var angles: [Double]

    /// Концы звеньев по порядку; ось y — вниз.
    var joints: [FoldingRuler.Point] {
        var point = FoldingRuler.Point(x: x, y: y), out = [point]
        for (length, angle) in zip(lengths, angles) {
            point.x += length * cos(angle * .pi / 180)
            point.y -= length * sin(angle * .pi / 180)
            out.append(point)
        }
        return out
    }

    /// Одним рядом чисел: между двумя положениями метр складывает сама анимация.
    var numbers: [Double] {
        get { [x, y, width] + lengths + angles }
        set {
            guard newValue.count == numbers.count else { return }
            (x, y, width) = (newValue[0], newValue[1], newValue[2])
            lengths = Array(newValue[3..<3 + lengths.count])
            angles = Array(newValue.suffix(angles.count))
        }
    }
}

/// Во что сложены пять звеньев.
enum RulerFigure: Equatable {
    case house, phone, letter, line, tick
    /// Ровная линейка, раскрытая на столько звеньев; остальные лежат на последнем.
    case opened(Int)

    private var links: [(length: Double, angle: Double)] {
        switch self {
        case .house: return [(0.82, 90), (0.686, 43.2), (0.686, -43.2), (0.82, -90), (1, -180)]
        case .phone: return [(1.14, 90), (0.29, 0), (0.29, 0), (1.14, -90), (0.58, -180)]
        case .letter: return [(0.8, 90), (0.745, -33.7), (0.745, 33.7), (0.8, -90), (1.24, -180)]
        case .line: return Array(repeating: (0.44, 0), count: 5)
        case .tick: return [(0.36, -45), (0.36, -45), (0.5, 50), (0.5, 50), (0.5, 50)]
        case .opened(let count):
            var angle = 0.0
            return (0..<5).map { index in
                if index > 0, index >= count { angle += 180 }
                return (0.44, angle)
            }
        }
    }

    /// Толщина звена в тех же долях; линейка на снимке тоньше.
    private var thickness: Double { if case .opened = self { return 0.13 } else { return FoldingRuler.width } }

    /// Не крупнее этой доли ширины экрана: телефон и конверт — значки, дом — главный.
    private var most: Double {
        switch self {
        case .house: return 0.42
        case .tick: return 0.385
        case .line, .opened: return 1
        case .phone, .letter: return 0.215
        }
    }

    /// По центру места, целиком.
    func pose(in place: CGRect) -> RulerPose {
        let box = Self.box(links: shape), width = box.width + thickness, height = box.height + thickness
        let share = self == .line ? 0.62 : 0.94
        let base = min(place.width * share / width, place.height * 0.94 / height, place.width * most)
        return pose(base: base, x: place.midX, y: place.midY)
    }

    /// `base` — точек в единице длины; x и y — середина фигуры.
    func pose(base: Double, x: Double, y: Double) -> RulerPose {
        let box = Self.box(links: shape)
        return RulerPose(x: x - box.midX * base, y: y + box.midY * base, width: thickness * base, lengths: links.map { $0.length * base }, angles: links.map(\.angle))
    }

    /// Раскрытая линейка с первого звена стоит там, где будет вся.
    private var shape: [(length: Double, angle: Double)] { if case .opened = self { return RulerFigure.line.links } else { return links } }

    /// Поле фигуры по серединам звеньев; ось y — вверх.
    private static func box(links: [(length: Double, angle: Double)]) -> CGRect {
        let joints = RulerPose(x: 0, y: 0, width: 0, lengths: links.map(\.length), angles: links.map(\.angle)).joints
        let left = joints.map(\.x).min() ?? 0, right = joints.map(\.x).max() ?? 0
        let low = -(joints.map(\.y).max() ?? 0), high = -(joints.map(\.y).min() ?? 0)
        return CGRect(x: left, y: low, width: right - left, height: high - low)
    }
}

/// Разметка картинки `LaunchMark` — первого кадра приложения: сложенный метр, название, линейка. Одна и та же картинка стоит в системном
/// экране запуска (Info.plist, UILaunchScreen) и в `SplashView`, по центру всего экрана; поверх неё приложение рисует только
/// то, что движется. Картинку по этим же числам рисует tools/media/launch-mark.js — меняете здесь, меняйте и там.
enum LaunchMark {
    static let width = 320.0
    static let height = 500.0
    /// Место готового дома: верх и ширина нижнего звена (от него — все размеры метра). Сложенный метр стоит по его центру.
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

/// Экран загрузки при каждом холодном запуске. Метр складывается в дом, а приложение тем временем загружается за ним.
/// Готово раньше — ролик доигрывает; дольше — готовый дом стоит, и под названием видно, что загрузка идёт.
enum SplashPlan {
    /// Длина ролика, с.
    static let length = 1.45
    /// Полоса доходит до конца не быстрее этого, с: иначе последний кусок не движется, а прыгает.
    static let lastPush = 0.2

    /// Открывать ли приложение. Не загрузилось — никогда; касание и готовый дом («Уменьшение движения») ролика не ждут.
    static func opens(ready: Bool, elapsed: Double, tapped: Bool, still: Bool) -> Bool {
        ready && (tapped || still || elapsed >= length)
    }

    /// Доля полосы, пока приложение не готово. Сколько осталось, заранее не знаем, поэтому полоса не доходит до конца
    /// сама: за время ролика — до 0,8, дальше всё медленнее. Полная она, только когда приложение загрузилось.
    static func fill(at elapsed: Double) -> Double {
        guard elapsed > 0 else { return 0 }
        if elapsed < length { return 0.8 * elapsed / length }
        return 0.8 + 0.16 * (1 - exp(-(elapsed - length) / 4))
    }

    /// За сколько секунд полоса дойдёт до конца, когда приложение готово: вместе с роликом.
    static func finish(elapsed: Double, tapped: Bool, still: Bool) -> Double {
        tapped || still ? lastPush : max(length - elapsed, lastPush)
    }
}
