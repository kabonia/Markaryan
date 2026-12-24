import Foundation

// MARK: - Деталь помещения: место на стене «от угла», перетаскивание, «Остальное верно»
// Раньше деталь, добавленная вручную, вставала посередине стены, и сдвинуть её было нечем. Теперь у неё есть «От угла»,
// а палец на плане ведёт её вдоль стены. Чистая логика, проверяется тестами на Linux (Tests/Scan).

extension PlanFeatureShape {
    /// Место детали на её стене.
    struct Spot: Equatable {
        /// От угла (начала стены), м: у короба и ниши — до ближнего края, у розетки, трубы и стояка — до центра, как
        /// меряет мастер.
        var fromCorner: Double
        /// Угол, от которого меряем, — отметить его на плане.
        var corner: PlanPoint
        /// Что можно ввести, м: деталь не выходит за стену.
        var range: ClosedRange<Double>
        var toCenter: Bool

        /// Подпись поля (ключ каталога строк).
        var title: String { toCenter ? "От угла до центра" : "От угла" }
    }

    /// Розетку, выключатель, решётку, трубу и стояк меряют до центра, остальное — до края.
    private static func measuredToCenter(_ kind: PlanFeature.Kind) -> Bool {
        spec(kind).mark == .round || [.socket, .lightSwitch, .vent].contains(kind)
    }

    /// Половина размера детали вдоль стены, м: у блока розеток — половина всего блока.
    private static func half(_ f: PlanFeature) -> Double {
        let spec = spec(f.kind)
        let group = spec.countable ? Double(max(1, min(64, f.count)) - 1) * spec.spacing : 0
        return (extent(f).along + group) / 2
    }

    /// Двигается ли деталь вдоль этой стены: плинтус или балка на всю стену — нет.
    static func slides(_ f: PlanFeature, on wall: WallSide) -> Bool {
        let spec = spec(f.kind)
        guard spec.mount == .wall || (spec.linear && f.wall == wall.number) else { return false }
        return half(f) * 2 < wall.length - 0.01
    }

    /// «От угла» детали; nil — её нет на плане, она не у стены или занимает всю стену.
    static func spot(_ f: PlanFeature, on wall: WallSide) -> Spot? {
        guard let center = f.center, slides(f, on: wall) else { return nil }
        let half = half(f), toCenter = measuredToCenter(f.kind)
        let shift = toCenter ? 0 : half
        let range = (half - shift)...(wall.length - half - shift)
        let value = wall.project(center).along - shift
        return Spot(fromCorner: min(range.upperBound, max(range.lowerBound, value)), corner: wall.start, range: range, toCenter: toCenter)
    }

    /// Поставить деталь в `distance` метрах от угла — тем же счётом, что у `spot`.
    static func place(_ f: PlanFeature, on wall: WallSide, fromCorner distance: Double) -> PlanFeature {
        slide(f, on: wall, along: distance + (measuredToCenter(f.kind) ? 0 : half(f)))
    }

    /// Поменяли размер или число штук: «От угла» остаётся тем, что ввели, — деталь растёт от угла, а не от середины. Не
    /// поместилась — отодвигается, длиннее стены — посередине.
    static func resize(_ f: PlanFeature, on wall: WallSide, _ change: (inout PlanFeature) -> Void) -> PlanFeature {
        var next = f
        change(&next)
        guard f.center != nil else { return next }
        guard let before = spot(f, on: wall) else { return place(next, on: wall) }
        return place(next, on: wall, fromCorner: before.fromCorner)
    }

    /// Центр детали — в `along` м от начала стены, но не за её концами; деталь длиннее стены — посередине.
    private static func slide(_ f: PlanFeature, on wall: WallSide, along: Double) -> PlanFeature {
        let half = half(f)
        let at = wall.length <= 2 * half ? wall.length / 2 : min(wall.length - half, max(half, along))
        return place(f, on: wall, along: at)
    }

    /// Палец ведёт деталь по плану: она остаётся на стене. Увели к другой стене (ближе полуметра) — переходит на неё.
    static func drag(_ f: PlanFeature, to point: PlanPoint, walls: [WallSide]) -> PlanFeature {
        guard spec(f.kind).mount == .wall || spec(f.kind).linear else { return f }
        let own = f.wall.flatMap { number in walls.first { $0.number == number } }
        let near = nearestWall(point, walls: walls, within: 0.5)
        let wall: WallSide
        switch (own, near) {
        // Рядом с углом обе стены одинаково близко — деталь не прыгает, пока другая не станет заметно ближе.
        case (let own?, let near?): wall = abs(own.project(point).offset) <= abs(near.project(point).offset) + 0.1 ? own : near
        case (let own?, nil): wall = own
        case (nil, let near?): wall = near
        case (nil, nil): return f
        }
        return slide(f, on: wall, along: wall.project(point).along)
    }
}

extension PlanFeatures {
    /// Сколько деталей ещё ждут «Верно».
    static func unchecked(_ features: [PlanFeature]) -> Int { features.filter { $0.needsCheck && !$0.confirmed }.count }

    /// «Остальное верно»: всё, что осталось проверить, — подтверждено; уже проверенное и поправленное не трогаем.
    static func confirmRest(_ features: [PlanFeature]) -> [PlanFeature] {
        features.map { feature in
            guard feature.needsCheck && !feature.confirmed else { return feature }
            var sure = feature
            sure.needsCheck = false
            sure.confirmed = true
            return sure
        }
    }
}
