import Foundation

// MARK: - Трубы и провода в стене — по схеме, а не по снимку
// Чистый Foundation (Tests/Room). Схему считает приложение (`MEPRoom`, «Инженерные сети»): она не знает, что на самом деле
// лежит в стене. Поэтому здесь нет слов «сверлить можно»: только где идут трассы по схеме, а рядом — «проверьте детектором».

/// Что сказать о стене.
enum WallAdvice: Equatable {
    /// Схема ещё считается.
    case counting
    /// По схеме на этой стене ничего нет.
    case nothing
    /// Все трассы ниже этой отметки, м.
    case below(Double)
    /// Все трассы выше этой отметки, м (кабель под потолком).
    case above(Double)
    /// Трассы идут по всей высоте.
    case everywhere

    /// Запас от трассы: шире штробы и неточности схемы, м.
    static let margin = 0.15

    /// `heights` — высоты всех точек трасс на стене, м от пола; nil — ещё считаем. `ceiling` — высота стены.
    static func make(heights: [Double]?, ceiling: Double) -> WallAdvice {
        guard let heights else { return .counting }
        guard let low = heights.min(), let high = heights.max() else { return .nothing }
        let top = high + margin, bottom = low - margin
        // Свободной считаем полосу хотя бы в полметра: в меньшую ничего не вешают.
        if top <= ceiling - 0.5 { return .below(top) }
        if bottom >= 0.5 { return .above(bottom) }
        return .everywhere
    }

    /// Крупная строка — русский ключ, «%@» — высота.
    var title: String {
        switch self {
        case .counting: return "Считаем схему…"
        case .nothing: return "По схеме здесь ничего нет"
        case .below: return "По схеме трубы и провода ниже %@"
        case .above: return "По схеме трубы и провода выше %@"
        case .everywhere: return "По схеме трубы и провода есть на всей высоте"
        }
    }

    /// Отметка для «%@», м.
    var mark: Double? {
        switch self {
        case .below(let value), .above(let value): return value
        case .counting, .nothing, .everywhere: return nil
        }
    }

    /// Второй строкой — всегда, крупно: это не разрешение сверлить.
    static let warning = "Это расчёт, а не снимок стены. Перед сверлением проверьте детектором."
}

enum WallScheme {
    /// Точка трассы в комнате: на плане и по высоте, м.
    struct Node: Equatable {
        let at: PlanPoint
        let height: Double
    }

    /// Точка на развёртке стены: вдоль стены от её начала и высота, м.
    struct Point: Equatable {
        let along: Double
        let height: Double
    }

    /// Дальше этого от линии стены трасса идёт не в ней, м.
    static let reach = 0.15

    /// Куски одной трассы, которые идут по стене от `a` к `b`: подряд идущие точки у линии стены. Одна точка — не кусок.
    static func pieces(_ nodes: [Node], from a: PlanPoint, to b: PlanPoint) -> [[Point]] {
        let wall = b - a, length = wall.length
        guard length > 1e-6 else { return [] }
        func onWall(_ node: Node) -> Point? {
            let t = (node.at - a).dot(wall) / (length * length)
            guard t > -0.02, t < 1.02, node.at.distance(to: a + wall * t) < reach else { return nil }
            return Point(along: min(max(t, 0), 1) * length, height: node.height)
        }
        var pieces: [[Point]] = []
        var current: [Point] = []
        for node in nodes {
            if let point = onWall(node) { current.append(point); continue }
            if !current.isEmpty { pieces.append(current) }
            current = []
        }
        if !current.isEmpty { pieces.append(current) }
        return pieces.filter { $0.count >= 2 }
    }

    /// Длина куска, м.
    static func length(_ piece: [Point]) -> Double {
        zip(piece, piece.dropFirst()).reduce(0) { $0 + hypot($1.1.along - $1.0.along, $1.1.height - $1.0.height) }
    }
}

// MARK: - Плитка на стене

/// Плитка, которую выбрали для стен комнаты: сетку на развёртке рисуем только тогда.
struct WallTiling: Equatable {
    /// Размер плитки, м: вдоль стены и вверх.
    let width: Double
    let height: Double
    /// До какой высоты облицовка, м.
    let upTo: Double

    /// Из дизайна (плитка на стенах) или из расчёта материалов. nil — плитки нет, стена гладкая.
    static func of(_ plan: FloorPlan, works: RoomWorks?) -> WallTiling? {
        if let works, works.wallTiles {
            let top = works.wallTileHeight > 0.1 ? min(works.wallTileHeight, plan.ceilingHeight) : plan.ceilingHeight
            return WallTiling(width: max(0.05, works.wallTileWidthMM / 1000), height: max(0.05, works.wallTileLengthMM / 1000), upTo: top)
        }
        guard let walls = plan.chosenProposal?.walls, walls.pattern.hasPrefix("tile") else { return nil }
        let size: (Double, Double)
        switch walls.pattern {
        case "tile-metro": size = (0.2, 0.1)
        case "tile-square": size = (0.3, 0.3)
        case "tile-marble": size = (0.6, 1.2)
        default: size = (0.6, 0.3)
        }
        return WallTiling(width: size.0, height: size.1, upTo: plan.ceilingHeight)
    }
}
