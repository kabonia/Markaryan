import Foundation

// MARK: - «Переснять»: новые размеры — в ту же комнату
// Раньше повторная съёмка добавляла вторую комнату рядом, а дизайн, фото и задачи оставались у старой. Здесь — чистая
// часть (Tests/Room): что взять из новой съёмки и как поставить её на место прежней. Файлы и списки — `AppStore.retakeRoom`.

/// Съёмка, которая стала прежней комнатой. Помним её, пока приложение работает: камера дописывает съёмку ещё несколько
/// минут — собирается 3D‑модель, ИИ ищет короба и розетки, — и найденное должно лечь в комнату, а не пропасть.
struct RoomRetake {
    /// Комната, которой съёмка стала.
    let room: FloorPlan.ID
    /// Съёмка, какой её сохранила камера: в её координатах приходит дописанное.
    private(set) var scan: FloorPlan
    /// Комната до съёмки и стены её фото (номер фото → номер стены) — для «Отменить».
    let before: FloorPlan
    var photoWalls: [UUID: Int] = [:]
    /// Как съёмку поставили на место прежней комнаты: четверть оборота, если камера начала с другой стены, и сдвиг.
    let turn: Double
    let shift: PlanPoint

    init(_ scan: FloorPlan, over old: FloorPlan) {
        func center(_ plan: FloorPlan) -> PlanPoint {
            let b = plan.bounds
            return PlanPoint(x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2)
        }
        let still = PlanPoint(x: 0, y: 0)
        let ways = (0..<4).map { quarter -> (turn: Double, shift: PlanPoint, difference: Double) in
            let turn = Double(quarter) * .pi / 2
            let shift = center(old) - center(scan.moved(turn: turn, shift: still))
            return (turn, shift, scan.moved(turn: turn, shift: shift).difference(from: old))
        }
        let best = ways.min { $0.difference < $1.difference } ?? (0, still, 0)
        room = old.id
        before = old
        self.scan = scan
        turn = best.turn
        shift = best.shift
    }

    /// Съёмка на месте комнаты. Номера стен после поворота могли сдвинуться (у комнаты без двери первая — верхняя) — переводим.
    private func placed(_ plan: FloorPlan) -> FloorPlan { PlanEditor.renumbered(plan.moved(turn: turn, shift: shift), from: plan) }

    /// Комната после съёмки. Из съёмки — контур, высота, проёмы, предметы, колонны, детали и 3D‑модель; прежними остаются
    /// имя, дизайн, этаж, место в квартире и сам `id` — за него держатся фото, задачи и замечания. Стены идут с той же,
    /// что и раньше: «Стена А» у фото остаётся «Стеной А». Детали, которые человек добавил или подтвердил сам, и выбранные
    /// типы окон и дверей тоже не теряются.
    func applied(to old: FloorPlan, at date: Date = Date()) -> FloorPlan {
        let fresh = placed(scan)
        var plan = old
        plan.source = fresh.source
        plan.floorPolygon = FloorPlan.starting(fresh.floorPolygon, like: old.floorPolygon)
        plan.segments = Self.keepingOpenings(fresh.segments, old: old.segments)
        plan.objects = fresh.objects
        plan.columns = fresh.columns
        plan.ceilingHeight = fresh.ceilingHeight
        plan.survey = fresh.survey
        plan.modelFilename = fresh.modelFilename
        plan.scan3D = fresh.scan3D
        // Точность — новой съёмки: прежние стены сверяли рулеткой, а эти — только если сверили сразу после неё. Буквы стен
        // остались прежними — у сверок они тоже.
        plan.measure = fresh.measure
        // Записанное рулеткой («Ниша под шкаф») — про вещи в комнате, а не про стены: переснятая комната его не теряет.
        if let notes = old.measure?.notes, !notes.isEmpty {
            var measure = plan.measure ?? RoomMeasure()
            measure.notes = notes + measure.notes
            plan.measure = measure
        }
        let names = RoomWalls.renumbering(from: fresh, to: plan)
        plan.measure?.checks = (fresh.measure?.checks ?? []).compactMap { check in
            names[check.wall].map { RoomMeasure.Check(wall: $0, length: check.length, date: check.date) }
        }
        let walls = PlanWalls.numbered(plan)
        let own = old.features.filter { $0.source == .manual || $0.confirmed }.map { Self.onItsWall($0, walls) }
        plan.features = PlanFeatures.merge(own, adding: fresh.features)
        plan.proposals = old.proposals.map { proposal in
            var kept = proposal
            kept.furniture = proposal.furniture.map { Self.onItsWall($0, walls) }
            return kept
        }
        plan.editedAt = date
        return plan
    }

    /// Камера дописала съёмку: `late` — она же с найденными деталями, неровностями или готовой 3D‑моделью. Новое ложится в
    /// комнату; что в комнате уже поправили сами, не трогаем.
    mutating func absorb(_ late: FloorPlan, into room: FloorPlan) -> FloorPlan {
        var out = PlanEditor.carryingLateScan(room, original: placed(scan), stored: placed(late))
        if late.ceilingHeight != scan.ceilingHeight, room.ceilingHeight == scan.ceilingHeight { out = out.withScannedCeiling(late.ceilingHeight) }
        if let folder = scan.scan3D?.folder, out.scan3D?.folder == folder {
            if let model = late.scan3D {
                out.scan3D?.seen = model.seen
                out.scan3D?.items = model.items
            } else {
                out.scan3D = nil
            }
        }
        scan = late
        return out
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

    private static func nearest(_ point: PlanPoint, _ walls: [WallSide]) -> Int? {
        walls.min { PlanMath.distance(point, toSegment: $0.start, $0.end) < PlanMath.distance(point, toSegment: $1.start, $1.end) }?.number
    }

    /// Деталь, добавленная вручную, и предмет дизайна — у той же стены: номера стен после новой съёмки могли сдвинуться.
    private static func onItsWall(_ feature: PlanFeature, _ walls: [WallSide]) -> PlanFeature {
        guard feature.wall != nil, let center = feature.center, let number = nearest(center, walls) else { return feature }
        var kept = feature
        kept.wall = number
        return kept
    }

    private static func onItsWall(_ item: DesignFurniture, _ walls: [WallSide]) -> DesignFurniture {
        // У стены предмет стоит спиной — ищем стену от неё, а не от середины: угловой диван ближе к чужой.
        guard item.wall != nil, let number = nearest(PlanPoint(x: item.x, y: item.y) - item.front * (item.depth / 2), walls) else { return item }
        var kept = item
        kept.wall = number
        return kept
    }
}

extension FloorPlan {
    /// Насколько планы не похожи: разница габаритов и как далеко друг от друга одинаковые проёмы, м.
    fileprivate func difference(from old: FloorPlan) -> Double {
        func gap(_ from: FloorPlan, _ to: FloorPlan) -> Double {
            from.segments.filter { $0.kind != .wall }.reduce(0) { sum, opening in
                let near = to.segments.filter { $0.kind == opening.kind }.map { $0.middle.distance(to: opening.middle) }.min() ?? 2
                return sum + min(2, near)
            }
        }
        let sides = abs(width - old.width) + abs(depth - old.depth)
        return sides * 2 + gap(self, old) + gap(old, self)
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
