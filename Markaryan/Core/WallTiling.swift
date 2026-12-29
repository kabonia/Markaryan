import Foundation

// MARK: - Плитка на стене — для развёртки «Стены А»
// Чистый Foundation (Tests/Room). Что внутри стены по схеме — `WallGuide`.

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

    /// Сколько плиток на стены комнаты, без запаса: проёмы — как в смете, только там, где есть облицовка.
    func count(_ plan: FloorPlan, joint: Double = 0.002) -> Int {
        let area = RoomMaterials.wallTiles(plan, tile: TileSize(width: width, length: height), joint: joint, height: upTo).reduce(0) { $0 + $1.area }
        return Int((area / (width * height) - 1e-9).rounded(.up))
    }
}
