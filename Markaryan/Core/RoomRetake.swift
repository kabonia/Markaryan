import Foundation

// MARK: - «Переснять»: новые размеры — в ту же комнату
// Раньше повторная съёмка добавляла вторую комнату рядом, а дизайн, фото и задачи оставались у старой. Здесь — чистая
// часть (Tests/Room): что взять из новой съёмки и как поставить её на место прежней. Файлы и списки — `AppStore.retakeRoom`.

extension FloorPlan {
    /// Комната после новой съёмки. Из `scan` — контур, высота, проёмы, предметы, колонны, детали и 3D‑модель; прежними
    /// остаются имя, дизайн, этаж, место в квартире и сам `id` — за него держатся фото, задачи и замечания. Детали,
    /// которые человек добавил сам, и выбранные типы окон и дверей тоже не теряются.
    func retaken(with scan: FloorPlan, at date: Date = Date()) -> FloorPlan {
        let fresh = scan.placed(over: self)
        var plan = self
        plan.source = fresh.source
        plan.floorPolygon = fresh.floorPolygon
        plan.segments = Self.keepingOpenings(fresh.segments, old: segments)
        plan.objects = fresh.objects
        plan.columns = fresh.columns
        plan.ceilingHeight = fresh.ceilingHeight
        plan.survey = fresh.survey
        plan.modelFilename = fresh.modelFilename
        plan.scan3D = fresh.scan3D
        plan.features = fresh.features + features.filter { $0.source == .manual }.map(plan.onItsWall)
        plan.editedAt = date
        return plan
    }

    /// Проём, который был и раньше, — тот же самый: номер (за него держатся детали) и выбранный тип окна или двери, от
    /// которого цена и список для замерщика. Пара — ближайший того же вида, не дальше 60 см, каждому — свой.
    private static func keepingOpenings(_ fresh: [PlanSegment], old: [PlanSegment]) -> [PlanSegment] {
        var pairs: [(new: Int, old: Int, distance: Double)] = []
        for (i, opening) in fresh.enumerated() where opening.kind != .wall {
            for (j, known) in old.enumerated() where known.kind == opening.kind {
                let distance = opening.middle.distance(to: known.middle)
                if distance < 0.6 { pairs.append((i, j, distance)) }
            }
        }
        var out = fresh, taken = Set<Int>(), done = Set<Int>()
        for pair in pairs.sorted(by: { $0.distance < $1.distance }) where !taken.contains(pair.old) && !done.contains(pair.new) {
            taken.insert(pair.old)
            done.insert(pair.new)
            out[pair.new].id = old[pair.old].id
            if out[pair.new].window == nil { out[pair.new].window = old[pair.old].window }
            if out[pair.new].door == nil { out[pair.new].door = old[pair.old].door }
        }
        return out
    }

    /// Деталь, добавленная вручную, — у той же стены: номера стен после новой съёмки могли сдвинуться.
    private func onItsWall(_ feature: PlanFeature) -> PlanFeature {
        guard feature.wall != nil, let center = feature.center,
              let near = PlanWalls.numbered(self).min(by: { a, b in
                  PlanMath.distance(center, toSegment: a.start, a.end) < PlanMath.distance(center, toSegment: b.start, b.end)
              }) else { return feature }
        var moved = feature
        moved.wall = near.number
        return moved
    }

    /// Эта же съёмка, поставленная на место прежней: повёрнута на четверть оборота, если камера начала с другой стены, и
    /// сдвинута. Стены идут с той же, что и раньше, — «Стена А» у фото остаётся «Стеной А», мебель дизайна — у своих стен.
    private func placed(over old: FloorPlan) -> FloorPlan {
        let still = PlanPoint(x: 0, y: 0)
        func center(_ plan: FloorPlan) -> PlanPoint {
            let b = plan.bounds
            return PlanPoint(x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2)
        }
        let turned = (0..<4).map { quarter -> FloorPlan in
            let plan = quarter == 0 ? self : moved(turn: Double(quarter) * .pi / 2, shift: still)
            return plan.moved(turn: 0, shift: center(old) - center(plan))
        }
        var best = turned.min { $0.difference(from: old) < $1.difference(from: old) } ?? self
        best.floorPolygon = Self.starting(best.floorPolygon, like: old.floorPolygon)
        return best
    }

    /// Насколько планы не похожи: разница габаритов и как далеко друг от друга одинаковые проёмы, м.
    private func difference(from old: FloorPlan) -> Double {
        func gap(_ from: FloorPlan, _ to: FloorPlan) -> Double {
            from.segments.filter { $0.kind != .wall }.reduce(0) { sum, opening in
                let near = to.segments.filter { $0.kind == opening.kind }.map { $0.middle.distance(to: opening.middle) }.min() ?? 2
                return sum + min(2, near)
            }
        }
        return (abs(width - old.width) + abs(depth - old.depth)) * 2 + gap(self, old) + gap(old, self)
    }

    /// Тот же контур, но обход и первый угол — как у прежнего.
    static func starting(_ polygon: [PlanPoint], like old: [PlanPoint]) -> [PlanPoint] {
        guard polygon.count >= 3, old.count >= 3 else { return polygon }
        let same = (PlanMath.signedArea2(polygon) >= 0) == (PlanMath.signedArea2(old) >= 0)
        let points = same ? polygon : polygon.reversed()
        let count = points.count
        // Углов столько же — сверяем все; сколько‑то прибавилось — ставим первым тот, что ближе к прежнему первому.
        func cost(_ first: Int) -> Double {
            count == old.count ? old.indices.reduce(0) { $0 + points[(first + $1) % count].distance(to: old[$1]) } : points[first].distance(to: old[0])
        }
        let first = points.indices.min { cost($0) < cost($1) } ?? 0
        return points.indices.map { points[(first + $0) % count] }
    }
}

private extension PlanSegment {
    var middle: PlanPoint { (start + end) * 0.5 }
}
