import Foundation

/// Геометрия 2D‑плана студии без UI: перетаскивание стены, новый проём по касанию, зазоры до стен,
/// выравнивание по соседним предметам, привязка точек рулетки. Всё — в координатах одной комнаты.
enum StudioPlanMath {
    /// Стену `number` тянут на `delta`. Длину меняет предыдущая по номеру стена P (её конец сдвигается вдоль неё),
    /// поэтому стена уходит параллельно себе. nil — стена почти вдоль P: её длину правят числом.
    static func wallDrag(plan: FloorPlan, wall number: Int, by delta: PlanPoint) -> (previous: Int, length: Double)? {
        // Контур комнаты — без перегородок (они не в кольце стен; у перегородки нет «предыдущей» стены).
        let sides = PlanWalls.numbered(plan).filter { !$0.isPartition }
        guard let index = sides.firstIndex(where: { $0.number == number }), sides.count >= 3 else { return nil }
        let wall = sides[index]
        let previous = sides[(index - 1 + sides.count) % sides.count]
        let out = wall.normal * -1
        let s = delta.dot(out)
        let c = previous.direction.dot(out)
        guard abs(c) >= 0.35 else { return nil }
        return (previous.number, previous.length + s / c)
    }

    /// Новый проём по касанию у стены: ближайшая стена, на которую точка проецируется внутрь её длины и не дальше
    /// `tolerance` от линии. Размеры — из шаблона, ужатые под стену и потолок; середина — под пальцем.
    static func openingSpec(template: PlanEditor.OpeningSpec, at point: PlanPoint, in plan: FloorPlan, tolerance: Double) -> PlanEditor.OpeningSpec? {
        var best: (side: WallSide, along: Double, offset: Double)?
        for side in PlanWalls.numbered(plan) {
            let (along, offset) = side.project(point)
            guard along >= 0, along <= side.length, abs(offset) <= tolerance else { continue }
            if best == nil || abs(offset) < abs(best?.offset ?? 0) { best = (side, along, offset) }
        }
        guard let best else { return nil }
        let length = best.side.length
        var spec = template
        spec.wall = best.side.number
        spec.width = min(spec.width, max(0.3, length - 0.1))
        if spec.kind == .window {
            spec.height = max(0.3, min(spec.height, plan.ceilingHeight - 0.05 - spec.sill))
        } else {
            spec.sill = 0
            spec.height = min(spec.height, plan.ceilingHeight - 0.05)
        }
        let upper = max(0.05, length - spec.width - 0.05)
        spec.from = min(max(best.along - spec.width / 2, 0.05), upper)
        return spec
    }

    /// Зазоры от предмета до стен по четырём его осям: откуда (край предмета), куда (стена) и сколько, м.
    static func gaps(_ item: DesignFurniture, in plan: FloorPlan) -> [(from: PlanPoint, to: PlanPoint, length: Double)] {
        let rect = item.footprint
        let center = rect.center
        let rays: [(PlanPoint, Double)] = [
            (rect.axisX, rect.width / 2), (rect.axisX * -1, rect.width / 2),
            (rect.axisY, rect.depth / 2), (rect.axisY * -1, rect.depth / 2),
        ]
        var result: [(from: PlanPoint, to: PlanPoint, length: Double)] = []
        for (direction, half) in rays {
            var nearest = Double.greatestFiniteMagnitude
            for wall in plan.walls {
                if let t = hit(from: center, direction: direction, a: wall.start, b: wall.end), t < nearest { nearest = t }
            }
            guard nearest < .greatestFiniteMagnitude, nearest - half > 0.005 else { continue }
            result.append((center + direction * half, center + direction * nearest, nearest - half))
        }
        return result
    }

    /// Луч из точки по единичному направлению до отрезка ab: расстояние или nil.
    static func hit(from origin: PlanPoint, direction: PlanPoint, a: PlanPoint, b: PlanPoint) -> Double? {
        let edge = b - a
        let denominator = direction.cross(edge)
        guard abs(denominator) > 1e-9 else { return nil }
        let w = a - origin
        let t = w.cross(edge) / denominator
        let u = w.cross(direction) / denominator
        guard t > 1e-6, u >= -1e-6, u <= 1 + 1e-6 else { return nil }
        return t
    }

    /// Точка рулетки: к ближайшему углу комнаты, иначе к ближайшей стене — если они не дальше `tolerance`.
    static func snapPoint(_ point: PlanPoint, in plan: FloorPlan, tolerance: Double) -> PlanPoint {
        var best: (point: PlanPoint, distance: Double)?
        for corner in plan.outline + plan.walls.flatMap({ [$0.start, $0.end] }) {
            let d = corner.distance(to: point)
            if d <= tolerance, d < (best?.distance ?? .greatestFiniteMagnitude) { best = (corner, d) }
        }
        if let best { return best.point }
        for wall in plan.walls {
            let ab = wall.end - wall.start
            let lengthSquared = ab.dot(ab)
            guard lengthSquared > 1e-9 else { continue }
            let t = max(0, min(1, (point - wall.start).dot(ab) / lengthSquared))
            let projected = wall.start + ab * t
            let d = projected.distance(to: point)
            if d <= tolerance, d < (best?.distance ?? .greatestFiniteMagnitude) { best = (projected, d) }
        }
        return best?.point ?? point
    }

    /// Выравнивание по соседям: края и центр предмета (поворот кратен 90°) прилипают к краям и центрам других
    /// таких же предметов ближе `tolerance`. `locked` — нормаль стены, к которой предмет уже прижат: поперёк неё
    /// не сдвигаем. Возвращает предмет и линии‑подсказки.
    static func align(_ item: DesignFurniture, to others: [DesignFurniture], tolerance: Double, locked: PlanPoint? = nil)
        -> (item: DesignFurniture, guides: [(PlanPoint, PlanPoint)]) {
        guard let extents = halfExtents(item) else { return (item, []) }
        let hx = extents.0, hy = extents.1
        var moved = item
        var guides: [(PlanPoint, PlanPoint)] = []
        let candidates = others.compactMap { other -> (DesignFurniture, Double, Double)? in
            guard let extents = halfExtents(other) else { return nil }
            return (other, extents.0, extents.1)
        }
        for axis in 0..<2 {
            if let locked, abs(axis == 0 ? locked.x : locked.y) > 0.7 { continue }
            let mine: [Double] = axis == 0 ? [item.x - hx, item.x, item.x + hx] : [item.y - hy, item.y, item.y + hy]
            var best: (shift: Double, value: Double, other: DesignFurniture, ox: Double, oy: Double)?
            for (other, ox, oy) in candidates {
                let theirs: [Double] = axis == 0 ? [other.x - ox, other.x, other.x + ox] : [other.y - oy, other.y, other.y + oy]
                for a in mine {
                    for b in theirs where abs(b - a) <= tolerance && abs(b - a) < abs(best?.shift ?? .greatestFiniteMagnitude) {
                        best = (b - a, b, other, ox, oy)
                    }
                }
            }
            guard let best else { continue }
            if axis == 0 {
                moved.x += best.shift
                let low = min(moved.y - hy, best.other.y - best.oy), high = max(moved.y + hy, best.other.y + best.oy)
                guides.append((PlanPoint(x: best.value, y: low), PlanPoint(x: best.value, y: high)))
            } else {
                moved.y += best.shift
                let low = min(moved.x - hx, best.other.x - best.ox), high = max(moved.x + hx, best.other.x + best.ox)
                guides.append((PlanPoint(x: low, y: best.value), PlanPoint(x: high, y: best.value)))
            }
        }
        return (moved, guides)
    }

    /// Половины габаритов по осям x и y, если предмет стоит под прямым углом; иначе nil.
    static func halfExtents(_ item: DesignFurniture) -> (Double, Double)? {
        let r = FurnitureEditor.normalized(item.rotation)
        let quarter = (r / 90).rounded()
        guard abs(r - quarter * 90) < 0.5 else { return nil }
        let odd = Int(quarter) % 2 != 0
        return odd ? (item.depth / 2, item.width / 2) : (item.width / 2, item.depth / 2)
    }

    /// Угол поворота шагами по 5°, у кратных 90° — прилипает в пределах 6°.
    static func snappedAngle(_ degrees: Double) -> Double {
        let quarter = (degrees / 90).rounded() * 90
        if abs(degrees - quarter) <= 6 { return FurnitureEditor.normalized(quarter) }
        return FurnitureEditor.normalized((degrees / 5).rounded() * 5)
    }

    /// Новый размер предмета, когда тянут угол `corner` (знаки по осям предмета ±1) к точке; противоположный угол стоит.
    static func resized(_ item: DesignFurniture, corner: (Double, Double), to point: PlanPoint) -> DesignFurniture {
        let rect = item.footprint
        let fixed = rect.center + rect.axisX * (-corner.0 * rect.width / 2) + rect.axisY * (-corner.1 * rect.depth / 2)
        let d = point - fixed
        func step(_ value: Double) -> Double { min(6, max(0.1, (value / 0.05).rounded() * 0.05)) }
        let width = step(abs(d.dot(rect.axisX))), depth = step(abs(d.dot(rect.axisY)))
        let center = fixed + rect.axisX * (corner.0 * width / 2) + rect.axisY * (corner.1 * depth / 2)
        var result = item
        result.width = width; result.depth = depth
        result.x = center.x; result.y = center.y
        return result
    }
}
