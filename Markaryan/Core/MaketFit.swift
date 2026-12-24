import Foundation

/// Сколько места вокруг макета оставить, чтобы он вписался в свою рамку (Views/MaketModel.swift, `MaketModelView`).
/// На большом макете сверху нужны 44 точки под ярлыки комнат. В плитке списка вся рамка — 46 точек: с прежним постоянным
/// запасом на сам макет оставалось меньше нуля, и вместо квартиры внизу плитки лежала белая крошка.
enum MaketFit {
    struct Margins: Equatable {
        var top: Double
        var side: Double
        var bottom: Double
        /// Доля обычной толщины линий и тени: в маленькой плитке они тоньше, иначе стены сливаются в пятно.
        var line: Double
    }

    /// С этой высоты рамки всё как на большом макете; ниже `tile` — как в плитке; между ними — плавно.
    static let large = 120.0
    static let tile = 60.0

    static func margins(width: Double, height: Double) -> Margins {
        let share = min(max((min(height, width) - tile) / (large - tile), 0), 1)
        func between(_ small: Double, _ big: Double) -> Double { small + (big - small) * share }
        let short = max(min(width, height), 0)
        return Margins(top: between(short * 0.05, 44), side: between(short * 0.04, 8), bottom: between(short * 0.05, 8),
                       line: between(0.32, 1))
    }
}
