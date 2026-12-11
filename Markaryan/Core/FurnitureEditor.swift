import Foundation

/// Moving furniture by hand: a finger drags an item, the editor keeps it square and flush to the walls it comes
/// close to, and the layout check says what is wrong. Pure logic, so it is tested on Linux.
enum FurnitureEditor {
    /// How close (metres) an item has to come to a wall to stand flush with it.
    static let snapDistance = 0.2

    /// Models that normally stand against a wall: a new one is put against a free wall.
    static let wallModels: Set<String> = ["sofa", "bed", "storage", "kitchen", "appliance", "toilet", "sink", "washer", "bathtub", "shower",
                                          "desk", "tv", "mirror", "towel", "boiler", "sconce", "accessory"]

    /// Degrees in 0..<360.
    static func normalized(_ degrees: Double) -> Double {
        let value = degrees.truncatingRemainder(dividingBy: 360)
        let positive = value < 0 ? value + 360 : value
        return positive >= 360 - 1e-9 ? 0 : positive
    }

    /// The item under a finger: solid furniture before things on walls, rugs and ceiling lights; the smallest first
    /// (a chair on a rug, a nightstand next to a bed).
    static func item(at point: PlanPoint, in furniture: [DesignFurniture], margin: Double = 0.08) -> Int? {
        func rank(_ item: DesignFurniture) -> Int { item.blocksFloor ? 0 : (item.isMounted && !item.isCeiling ? 1 : 2) }
        return furniture.indices.filter { furniture[$0].footprint.contains(point, margin: margin) }.min { a, b in
            let ra = rank(furniture[a]), rb = rank(furniture[b])
            if ra != rb { return ra < rb }
            return furniture[a].width * furniture[a].depth < furniture[b].width * furniture[b].depth
        }
    }

    /// Quarter turns (0…3) from "back to the wall" that are closest to the item's rotation.
    static func quarterTurns(_ rotation: Double, to side: WallSide) -> Int {
        Int((normalized(rotation - side.itemRotation) / 90).rounded()) % 4
    }

    /// Moves an item so its centre is at `center`. Close to a wall — and always, for things hung on walls — it turns
    /// square to that wall and stands flush with it; close to the end of that wall it slides into the corner.
    /// Rugs and ceiling lights go exactly where the finger puts them.
    static func move(_ item: DesignFurniture, to center: PlanPoint, walls: [WallSide], snap: Bool = true) -> DesignFurniture {
        var moved = item
        moved.x = center.x; moved.y = center.y
        moved.wall = nil
        guard snap, !item.isCeiling, !item.isFlat else { return moved }
        let gapToWall = LayoutRules.wallGap
        var best: (side: WallSide, turns: Int, gap: Double)?
        for side in walls where side.length >= PlanWalls.minimumLength {
            let projected = side.project(center)
            guard projected.along > -0.1, projected.along < side.length + 0.1 else { continue }
            let turns = item.isMounted ? 0 : quarterTurns(item.rotation, to: side)
            let half = turns % 2 == 0 ? item.depth / 2 : item.width / 2
            let gap = projected.offset - half
            let reach = item.isMounted ? Double.infinity : snapDistance + gapToWall
            guard gap < reach, gap > -half - 0.3 else { continue }
            if best == nil || abs(gap - gapToWall) < abs(best!.gap - gapToWall) { best = (side, turns, gap) }
        }
        guard let best else { return moved }
        let side = best.side
        moved.rotation = normalized(side.itemRotation + Double(best.turns) * 90)
        let halfAcross = best.turns % 2 == 0 ? item.depth / 2 : item.width / 2
        let halfAlong = best.turns % 2 == 0 ? item.width / 2 : item.depth / 2
        var along = side.project(center).along
        if along - halfAlong < snapDistance + gapToWall {
            along = halfAlong + gapToWall
        } else if side.length - (along + halfAlong) < snapDistance + gapToWall {
            along = side.length - halfAlong - gapToWall
        }
        let position = side.point(along, offset: halfAcross + gapToWall)
        moved.x = position.x; moved.y = position.y
        moved.wall = side.number
        return moved
    }

    /// Turns an item about its centre. A quarter turn of an item standing at a wall keeps it flush with the wall.
    static func rotated(_ item: DesignFurniture, by degrees: Double, walls: [WallSide], snap: Bool = true) -> DesignFurniture {
        var turned = item
        turned.rotation = normalized(item.rotation + degrees)
        let quarter = abs(remainder(degrees, 90)) < 0.5
        guard quarter else { turned.wall = nil; return turned }
        guard snap, item.wall != nil else { return turned }
        return move(turned, to: PlanPoint(x: item.x, y: item.y), walls: walls)
    }

    /// A new item at a sensible free place: wall furniture against a free wall, the rest on the free spot closest to
    /// the middle of the room; the middle of the room when nothing fits (the check then says why).
    static func placeNew(_ item: DesignFurniture, plan: FloorPlan, furniture: [DesignFurniture]) -> DesignFurniture {
        let space = LayoutSpace(plan: plan)
        let solid = furniture.filter(\.blocksFloor).map { $0.footprint.grown(by: -0.01) }
        let b = plan.bounds
        let middle = PlanPoint(x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2)
        func fits(_ candidate: DesignFurniture) -> Bool { Self.fits(candidate, space: space, solid: solid) }
        func closest(_ candidates: [DesignFurniture]) -> DesignFurniture? {
            candidates.filter(fits).min { PlanPoint(x: $0.x, y: $0.y).distance(to: middle) < PlanPoint(x: $1.x, y: $1.y).distance(to: middle) }
        }
        if wallModels.contains(item.model) {
            var candidates: [DesignFurniture] = []
            for side in space.walls where side.length >= item.width + 2 * LayoutRules.wallGap {
                var along = item.width / 2 + LayoutRules.wallGap
                while along <= side.length - item.width / 2 - LayoutRules.wallGap + 1e-9 {
                    var candidate = item
                    let p = side.point(along, offset: item.depth / 2 + LayoutRules.wallGap)
                    candidate.x = p.x; candidate.y = p.y
                    candidate.rotation = side.itemRotation; candidate.wall = side.number
                    candidates.append(candidate)
                    along += 0.1
                }
            }
            if let found = closest(candidates) { return found }
        }
        var free: [DesignFurniture] = []
        var y = b.minY + 0.075
        while y < b.maxY {
            var x = b.minX + 0.075
            while x < b.maxX {
                var candidate = item
                candidate.x = x; candidate.y = y; candidate.rotation = 0; candidate.wall = nil
                free.append(candidate)
                x += 0.15
            }
            y += 0.15
        }
        if let found = closest(free) { return found }
        var fallback = item
        fallback.x = middle.x; fallback.y = middle.y; fallback.rotation = 0; fallback.wall = nil
        return fallback
    }

    /// Inside the room, off the door's swing and (for solid things) clear of other solid furniture.
    private static func fits(_ candidate: DesignFurniture, space: LayoutSpace, solid: [PlanRect]) -> Bool {
        guard space.isInside(candidate.footprint) else { return false }
        if candidate.isCeiling || candidate.isFlat { return true }
        if space.blocksDoor(candidate) { return false }
        if candidate.isMounted { return true }
        let core = candidate.footprint.grown(by: -0.01)
        return !solid.contains { $0.overlaps(core) }
    }

    /// A copy of `original` right beside it: the same turn, colour, material, height above the floor and mirror,
    /// 10 cm to one side (along the item first — along the wall for things at a wall — then in front or behind).
    /// A copy of a thing at a wall stays flush with that wall. Nowhere free beside it — the usual free place.
    static func placeBeside(_ original: DesignFurniture, plan: FloorPlan, furniture: [DesignFurniture], snap: Bool = true) -> DesignFurniture {
        let space = LayoutSpace(plan: plan)
        let solid = furniture.filter(\.blocksFloor).map { $0.footprint.grown(by: -0.01) }
        let rect = original.footprint
        let centre = PlanPoint(x: original.x, y: original.y)
        let gap = 0.10
        var offsets: [(shift: PlanPoint, across: Bool)] = [(rect.axisX * (original.width + gap), false),
                                                          (rect.axisX * -(original.width + gap), false)]
        let atWall = original.wall != nil || (original.isMounted && !original.isCeiling)
        if !atWall {
            offsets += [(rect.axisY * (original.depth + gap), true), (rect.axisY * -(original.depth + gap), true)]
        }
        for offset in offsets {
            var copy = original
            copy.x = centre.x + offset.shift.x; copy.y = centre.y + offset.shift.y
            if offset.across { copy.wall = nil }
            if snap, original.wall != nil {
                let flush = move(copy, to: PlanPoint(x: copy.x, y: copy.y), walls: space.walls)
                guard flush.wall == original.wall else { continue }
                copy = flush
            }
            if copy.footprint.grown(by: -0.01).overlaps(rect.grown(by: -0.01)) { continue }
            if fits(copy, space: space, solid: solid) { return copy }
        }
        var loose = original
        loose.wall = nil
        let placed = placeNew(loose, plan: plan, furniture: furniture)
        guard placed.wall == nil, !wallModels.contains(original.model) else { return placed }
        var turned = placed
        turned.rotation = original.rotation
        return fits(turned, space: space, solid: solid) ? turned : placed
    }

    /// Grid snap for an item under a finger (plan coordinates, metres): an item square to the plan — `turn`, its turn
    /// on the plan in degrees, within half a degree of a quarter turn — puts its edges on the grid, as the sizes in the
    /// sheet read; an item at an angle puts its centre there. Returns the new centre.
    static func gridCenter(_ center: PlanPoint, width: Double, depth: Double, turn: Double, step: Double) -> PlanPoint {
        guard step > 0 else { return center }
        func snapped(_ value: Double) -> Double { (value / step).rounded() * step }
        let quarter = (normalized(turn) / 90).rounded()
        guard abs(normalized(turn) - quarter * 90) < 0.5 else { return PlanPoint(x: snapped(center.x), y: snapped(center.y)) }
        let across = Int(quarter) % 2 == 1
        let halfX = (across ? depth : width) / 2, halfY = (across ? width : depth) / 2
        return PlanPoint(x: snapped(center.x - halfX) + halfX, y: snapped(center.y - halfY) + halfY)
    }
}

/// Items the furniture editor can add, with typical sizes; the room's own items first, nothing the room forbids.
enum FurnitureCatalog {
    struct Entry: Identifiable, Hashable {
        let name: String
        let kind: String
        /// Metres along the wall the item stands against.
        let width: Double
        let depth: Double
        var height: Double? = nil
        var id: String { name }
        var item: DesignFurniture { DesignFurniture(name: name, kind: kind, x: 0, y: 0, width: width, depth: depth, rotation: 0, height: height) }
    }

    static let all: [Entry] = [
        Entry(name: "Диван", kind: "sofa", width: 2.2, depth: 0.95, height: 0.85),
        Entry(name: "Кресло", kind: "chair", width: 0.85, depth: 0.85, height: 0.9),
        Entry(name: "Журнальный столик", kind: "table", width: 1.0, depth: 0.55, height: 0.45),
        Entry(name: "ТВ‑тумба с телевизором", kind: "tv", width: 1.6, depth: 0.45),
        Entry(name: "Стеллаж", kind: "storage", width: 0.8, depth: 0.35, height: 2.0),
        Entry(name: "Комод", kind: "storage", width: 1.0, depth: 0.45, height: 0.85),
        Entry(name: "Шкаф", kind: "storage", width: 1.8, depth: 0.6, height: 2.2),
        Entry(name: "Шкаф‑купе", kind: "storage", width: 2.0, depth: 0.6, height: 2.4),
        Entry(name: "Обувница", kind: "storage", width: 0.8, depth: 0.35, height: 0.9),
        Entry(name: "Кровать 160×200", kind: "bed", width: 1.6, depth: 2.05, height: 0.9),
        Entry(name: "Кровать 90×200", kind: "bed", width: 0.9, depth: 2.05, height: 0.9),
        Entry(name: "Прикроватная тумба", kind: "storage", width: 0.45, depth: 0.4, height: 0.55),
        Entry(name: "Рабочий стол", kind: "desk", width: 1.2, depth: 0.6, height: 0.75),
        Entry(name: "Стул", kind: "chair", width: 0.45, depth: 0.5),
        Entry(name: "Обеденный стол", kind: "table", width: 1.2, depth: 0.8, height: 0.75),
        Entry(name: "Кухонный гарнитур", kind: "kitchen", width: 2.4, depth: 0.6),
        Entry(name: "Холодильник", kind: "appliance", width: 0.6, depth: 0.65, height: 2.0),
        Entry(name: "Посудомоечная машина", kind: "appliance", width: 0.6, depth: 0.6, height: 0.85),
        Entry(name: "Унитаз", kind: "toilet", width: 0.4, depth: 0.6),
        Entry(name: "Раковина с тумбой", kind: "sink", width: 0.6, depth: 0.47),
        Entry(name: "Душевая", kind: "shower", width: 0.9, depth: 0.9),
        Entry(name: "Ванна", kind: "bathtub", width: 1.7, depth: 0.75),
        Entry(name: "Стиральная машина", kind: "washer", width: 0.6, depth: 0.6, height: 0.85),
        Entry(name: "Зеркало", kind: "mirror", width: 0.6, depth: 0.03),
        Entry(name: "Полотенцесушитель", kind: "towel", width: 0.5, depth: 0.1),
        Entry(name: "Водонагреватель", kind: "boiler", width: 0.45, depth: 0.45),
        Entry(name: "Растение", kind: "plant", width: 0.4, depth: 0.4),
        Entry(name: "Торшер", kind: "light", width: 0.35, depth: 0.35),
        Entry(name: "Лестница прямая, марш 3,2 м", kind: "stairs", width: 1.0, depth: 3.2, height: 2.8),
        Entry(name: "Лестница компактная, марш 2,6 м", kind: "stairs", width: 0.9, depth: 2.6, height: 2.8),
        Entry(name: "Подвесной светильник", kind: "light", width: 0.5, depth: 0.5),
        Entry(name: "Ковёр", kind: "decor", width: 2.0, depth: 1.4),
        // Расширенный каталог (как у планировщиков): типовые размеры, 3D рисует по виду предмета.
        Entry(name: "Диван 2‑местный", kind: "sofa", width: 1.7, depth: 0.9, height: 0.85),
        Entry(name: "Диван 3‑местный", kind: "sofa", width: 2.4, depth: 0.95, height: 0.85),
        Entry(name: "Диван угловой", kind: "sofa", width: 2.8, depth: 1.7, height: 0.85),
        Entry(name: "Диван‑кровать", kind: "sofa", width: 2.0, depth: 1.0, height: 0.9),
        Entry(name: "Модульный диван", kind: "sofa", width: 3.2, depth: 1.0, height: 0.8),
        Entry(name: "Кресло‑качалка", kind: "chair", width: 0.7, depth: 0.95, height: 1.0),
        Entry(name: "Кресло‑мешок", kind: "chair", width: 0.8, depth: 0.8, height: 0.7),
        Entry(name: "Пуф", kind: "chair", width: 0.5, depth: 0.5, height: 0.45),
        Entry(name: "Банкетка", kind: "chair", width: 1.0, depth: 0.4, height: 0.45),
        Entry(name: "Приставной столик", kind: "table", width: 0.45, depth: 0.45, height: 0.55),
        Entry(name: "Журнальный стол круглый", kind: "table", width: 0.8, depth: 0.8, height: 0.45),
        Entry(name: "Консоль", kind: "storage", width: 1.2, depth: 0.35, height: 0.8),
        Entry(name: "ТВ‑тумба подвесная", kind: "tv", width: 1.8, depth: 0.4),
        Entry(name: "Книжный шкаф", kind: "storage", width: 1.0, depth: 0.35, height: 2.1),
        Entry(name: "Витрина", kind: "storage", width: 0.9, depth: 0.45, height: 1.9),
        Entry(name: "Стенка под ТВ", kind: "storage", width: 3.0, depth: 0.45, height: 2.2),
        Entry(name: "Электрокамин", kind: "storage", width: 1.2, depth: 0.35, height: 0.9),
        Entry(name: "Аквариум", kind: "storage", width: 1.2, depth: 0.5, height: 1.3),
        Entry(name: "Пианино", kind: "storage", width: 1.5, depth: 0.6, height: 1.25),
        Entry(name: "Ковёр круглый", kind: "decor", width: 1.6, depth: 1.6),
        Entry(name: "Ковёр большой", kind: "decor", width: 3.0, depth: 2.0),
        Entry(name: "Ширма", kind: "storage", width: 1.5, depth: 0.05, height: 1.7),
        Entry(name: "Обеденный стол на 6 персон", kind: "table", width: 1.8, depth: 0.9, height: 0.75),
        Entry(name: "Обеденный стол круглый", kind: "table", width: 1.1, depth: 1.1, height: 0.75),
        Entry(name: "Барный стул", kind: "chair", width: 0.45, depth: 0.45, height: 1.0),
        Entry(name: "Барная стойка", kind: "table", width: 1.6, depth: 0.5, height: 1.05),
        Entry(name: "Кухонный остров", kind: "kitchen", width: 1.8, depth: 0.9),
        Entry(name: "Кухня прямая 3 м", kind: "kitchen", width: 3.0, depth: 0.6),
        Entry(name: "Кухня 1,8 м", kind: "kitchen", width: 1.8, depth: 0.6),
        Entry(name: "Кухня угловая", kind: "kitchen", width: 3.0, depth: 0.6),
        Entry(name: "Плита отдельностоящая", kind: "appliance", width: 0.6, depth: 0.6, height: 0.85),
        Entry(name: "Духовой шкаф в колонне", kind: "appliance", width: 0.6, depth: 0.6, height: 2.0),
        Entry(name: "Холодильник Side‑by‑Side", kind: "appliance", width: 0.9, depth: 0.7, height: 1.8),
        Entry(name: "Морозильник", kind: "appliance", width: 0.6, depth: 0.65, height: 1.85),
        Entry(name: "Винный шкаф", kind: "appliance", width: 0.6, depth: 0.6, height: 0.85),
        Entry(name: "Буфет", kind: "storage", width: 1.2, depth: 0.45, height: 1.9),
        Entry(name: "Пенал кухонный", kind: "storage", width: 0.6, depth: 0.6, height: 2.2),
        Entry(name: "Обеденная скамья", kind: "chair", width: 1.4, depth: 0.4, height: 0.45),
        Entry(name: "Кровать 120×200", kind: "bed", width: 1.2, depth: 2.05, height: 0.9),
        Entry(name: "Кровать 140×200", kind: "bed", width: 1.4, depth: 2.05, height: 0.9),
        Entry(name: "Кровать 180×200", kind: "bed", width: 1.8, depth: 2.05, height: 0.9),
        Entry(name: "Кровать 200×200", kind: "bed", width: 2.0, depth: 2.1, height: 0.9),
        Entry(name: "Туалетный столик", kind: "desk", width: 1.0, depth: 0.45, height: 0.75),
        Entry(name: "Гардеробная система", kind: "storage", width: 2.4, depth: 0.6, height: 2.4),
        Entry(name: "Шкаф угловой", kind: "storage", width: 1.0, depth: 1.0, height: 2.2),
        Entry(name: "Шкаф двухдверный", kind: "storage", width: 1.0, depth: 0.6, height: 2.0),
        Entry(name: "Комод высокий", kind: "storage", width: 0.8, depth: 0.45, height: 1.2),
        Entry(name: "Сундук", kind: "storage", width: 0.9, depth: 0.5, height: 0.5),
        Entry(name: "Кресло для спальни", kind: "chair", width: 0.75, depth: 0.8, height: 0.85),
        Entry(name: "Двухъярусная кровать", kind: "bed", width: 0.9, depth: 2.0, height: 1.7),
        Entry(name: "Кровать‑чердак", kind: "bed", width: 0.9, depth: 2.0, height: 1.8),
        Entry(name: "Детская кроватка", kind: "bed", width: 0.65, depth: 1.25, height: 0.95),
        Entry(name: "Пеленальный комод", kind: "storage", width: 0.9, depth: 0.5, height: 0.95),
        Entry(name: "Детский стол", kind: "desk", width: 0.8, depth: 0.5, height: 0.55),
        Entry(name: "Детский стул", kind: "chair", width: 0.35, depth: 0.35, height: 0.6),
        Entry(name: "Игровой коврик", kind: "decor", width: 1.5, depth: 1.2),
        Entry(name: "Стеллаж для игрушек", kind: "storage", width: 0.8, depth: 0.35, height: 1.0),
        Entry(name: "Шведская стенка", kind: "storage", width: 0.8, depth: 0.15, height: 2.4),
        Entry(name: "Манеж", kind: "decor", width: 1.0, depth: 1.0),
        Entry(name: "Стол письменный угловой", kind: "desk", width: 1.4, depth: 1.2, height: 0.75),
        Entry(name: "Стол с регулировкой высоты", kind: "desk", width: 1.4, depth: 0.7, height: 0.75),
        Entry(name: "Кресло офисное", kind: "chair", width: 0.65, depth: 0.65, height: 1.1),
        Entry(name: "Тумба офисная", kind: "storage", width: 0.45, depth: 0.55, height: 0.6),
        Entry(name: "Шкаф для документов", kind: "storage", width: 0.8, depth: 0.4, height: 2.0),
        Entry(name: "Сейф", kind: "storage", width: 0.45, depth: 0.45, height: 0.6),
        Entry(name: "Тумба под принтер", kind: "storage", width: 0.6, depth: 0.45, height: 0.75),
        Entry(name: "Диван для переговоров", kind: "sofa", width: 1.6, depth: 0.8, height: 0.8),
        Entry(name: "Вешалка напольная", kind: "storage", width: 0.5, depth: 0.5, height: 1.8),
        Entry(name: "Гардероб в прихожую", kind: "storage", width: 1.2, depth: 0.6, height: 2.2),
        Entry(name: "Зеркало в полный рост", kind: "mirror", width: 0.6, depth: 0.03),
        Entry(name: "Скамья с обувницей", kind: "storage", width: 0.8, depth: 0.35, height: 0.5),
        Entry(name: "Унитаз подвесной", kind: "toilet", width: 0.36, depth: 0.52),
        Entry(name: "Биде", kind: "toilet", width: 0.36, depth: 0.55),
        Entry(name: "Раковина на столешнице", kind: "sink", width: 1.2, depth: 0.5),
        Entry(name: "Двойная раковина", kind: "sink", width: 1.4, depth: 0.5),
        Entry(name: "Душевой поддон 80×80", kind: "shower", width: 0.8, depth: 0.8),
        Entry(name: "Душевая кабина 100×100", kind: "shower", width: 1.0, depth: 1.0),
        Entry(name: "Душевая 120×90", kind: "shower", width: 1.2, depth: 0.9),
        Entry(name: "Ванна 150×70", kind: "bathtub", width: 1.5, depth: 0.7),
        Entry(name: "Ванна 180×80", kind: "bathtub", width: 1.8, depth: 0.8),
        Entry(name: "Ванна угловая", kind: "bathtub", width: 1.5, depth: 1.5),
        Entry(name: "Отдельностоящая ванна", kind: "bathtub", width: 1.7, depth: 0.8),
        Entry(name: "Сушильная машина", kind: "washer", width: 0.6, depth: 0.6, height: 0.85),
        Entry(name: "Пенал для ванной", kind: "storage", width: 0.4, depth: 0.35, height: 1.8),
        Entry(name: "Зеркало с подсветкой", kind: "mirror", width: 0.8, depth: 0.03),
        Entry(name: "Полотенцесушитель электрический", kind: "towel", width: 0.5, depth: 0.1),
        Entry(name: "Бойлер 100 л", kind: "boiler", width: 0.45, depth: 0.45),
        Entry(name: "Котёл газовый", kind: "boiler", width: 0.4, depth: 0.35),
        Entry(name: "Люстра", kind: "light", width: 0.6, depth: 0.6),
        Entry(name: "Бра", kind: "light", width: 0.25, depth: 0.15),
        Entry(name: "Точечные светильники", kind: "light", width: 0.1, depth: 0.1),
        Entry(name: "Светодиодная лента", kind: "light", width: 2.0, depth: 0.05),
        Entry(name: "Трековый светильник", kind: "light", width: 1.5, depth: 0.05),
        Entry(name: "Торшер дуга", kind: "light", width: 0.4, depth: 0.4),
        Entry(name: "Растение большое", kind: "plant", width: 0.6, depth: 0.6),
        Entry(name: "Пальма", kind: "plant", width: 0.7, depth: 0.7),
        Entry(name: "Кашпо напольное", kind: "plant", width: 0.35, depth: 0.35),
        Entry(name: "Верстак", kind: "desk", width: 1.5, depth: 0.7, height: 0.9),
        Entry(name: "Стеллаж металлический", kind: "storage", width: 1.0, depth: 0.5, height: 2.0),
        Entry(name: "Стеллаж для шин", kind: "storage", width: 1.2, depth: 0.4, height: 1.8),
        Entry(name: "Шкаф инструментальный", kind: "storage", width: 0.9, depth: 0.5, height: 1.9),
        Entry(name: "Холодильная витрина", kind: "appliance", width: 1.2, depth: 0.8, height: 1.3),
        Entry(name: "Прилавок", kind: "table", width: 1.5, depth: 0.6, height: 0.95),
        Entry(name: "Кассовая стойка", kind: "desk", width: 1.0, depth: 0.6, height: 1.0),
        Entry(name: "Стол кафе квадратный", kind: "table", width: 0.7, depth: 0.7, height: 0.75),
        Entry(name: "Стол кафе круглый", kind: "table", width: 0.7, depth: 0.7, height: 0.75),
        Entry(name: "Диван для кафе", kind: "sofa", width: 1.5, depth: 0.65, height: 0.85),
        Entry(name: "Барная стойка кафе", kind: "table", width: 2.4, depth: 0.6, height: 1.1),
        Entry(name: "Гладильная доска", kind: "desk", width: 1.2, depth: 0.35, height: 0.9),
        Entry(name: "Сушилка для белья", kind: "storage", width: 1.6, depth: 0.55, height: 1.0),
        Entry(name: "Беговая дорожка", kind: "storage", width: 1.8, depth: 0.8, height: 1.4),
        Entry(name: "Велотренажёр", kind: "storage", width: 1.0, depth: 0.5, height: 1.3),
        Entry(name: "Коврик для йоги", kind: "decor", width: 1.8, depth: 0.6)
    ]

    static func entries(for room: RoomKind) -> [Entry] {
        let own: [String]
        switch room {
        case .bathroom: own = ["Унитаз", "Раковина с тумбой", "Душевая", "Ванна", "Стиральная машина", "Зеркало", "Полотенцесушитель", "Водонагреватель"]
        case .kitchen: own = ["Кухонный гарнитур", "Холодильник", "Посудомоечная машина", "Обеденный стол", "Стул"]
        case .hall: own = ["Шкаф‑купе", "Обувница", "Зеркало", "Комод"]
        case .bedroom: own = ["Кровать 160×200", "Прикроватная тумба", "Шкаф", "Комод", "Рабочий стол", "Стул", "Ковёр"]
        case .kids: own = ["Кровать 90×200", "Рабочий стол", "Стул", "Шкаф", "Стеллаж", "Ковёр"]
        case .office: own = ["Рабочий стол", "Кресло", "Стеллаж", "Шкаф"]
        case .garage, .warehouse: own = ["Стеллаж", "Рабочий стол", "Шкаф"]
        case .shop: own = ["Стеллаж", "Рабочий стол", "Стул", "Растение"]
        case .cafe: own = ["Обеденный стол", "Стул", "Холодильник", "Стеллаж"]
        case .other: own = ["Стеллаж", "Рабочий стол", "Стул"]
        case .living: own = ["Диван", "Кресло", "Журнальный столик", "ТВ‑тумба с телевизором", "Стеллаж", "Обеденный стол", "Стул", "Ковёр", "Торшер"]
        }
        let first = own.compactMap { name in all.first { $0.name == name } }
        return first + all.filter { entry in !own.contains(entry.name) && room.allows(entry.item.model) }
    }
}

/// Plan ↔ screen: the same fit and centring as `FloorPlanCanvas`, so a finger lands where the item is drawn.
struct PlanViewport {
    let originX: Double, originY: Double
    let scale: Double
    let offsetX: Double, offsetY: Double

    init(plan: FloorPlan, width: Double, height: Double, margin: Double) {
        self.init(bounds: plan.bounds, width: width, height: height, margin: margin)
    }

    init(bounds b: (minX: Double, minY: Double, maxX: Double, maxY: Double), width: Double, height: Double, margin: Double) {
        originX = b.minX; originY = b.minY
        let spanX = max(0.5, b.maxX - b.minX), spanY = max(0.5, b.maxY - b.minY)
        scale = max(1e-6, min((width - margin * 2) / spanX, (height - margin * 2) / spanY))
        offsetX = (width - (b.maxX - b.minX) * scale) / 2
        offsetY = (height - (b.maxY - b.minY) * scale) / 2
    }

    func screen(_ point: PlanPoint) -> (x: Double, y: Double) {
        (offsetX + (point.x - originX) * scale, offsetY + (point.y - originY) * scale)
    }

    func plan(x: Double, y: Double) -> PlanPoint {
        PlanPoint(x: (x - offsetX) / scale + originX, y: (y - offsetY) / scale + originY)
    }
}

// MARK: - Предмет по названию: голос и поиск

extension FurnitureEditor {
    /// Синонимы предметов: основы слов (русские — началом слова, английские — целым словом) и виды каталога.
    static let synonymGroups: [(kinds: Set<String>, stems: [String])] = [
        (["decor"], ["ковер", "ковр", "коврик", "палас", "дорожк", "rug", "rugs", "carpet", "mat"]),
        (["sofa"], ["диван", "софа", "софу", "софы", "кушетк", "тахт", "sofa", "couch", "settee"]),
        (["bed"], ["кроват", "постел", "ложе", "bed", "beds"]),
        (["chair"], ["кресл", "armchair"]),
        (["chair"], ["стул", "табурет", "chair", "chairs", "stool"]),
        (["chair"], ["пуф", "банкетк", "pouf", "ottoman", "bench"]),
        (["table", "desk"], ["стол", "столик", "столешниц", "table", "tables"]),
        (["desk"], ["desk", "workstation"]),
        (["storage"], ["шкаф", "гардероб", "wardrobe", "closet", "cabinet"]),
        (["storage"], ["комод", "dresser", "drawers"]),
        (["storage"], ["стеллаж", "полк", "этажерк", "shelf", "shelves", "bookcase", "rack"]),
        (["storage"], ["тумб", "nightstand", "bedside"]),
        (["tv"], ["телевиз", "телик", "тв", "tv", "television"]),
        (["kitchen"], ["кухн", "гарнитур", "kitchen"]),
        (["appliance"], ["холодильн", "fridge", "refrigerator"]),
        (["appliance"], ["плит", "варочн", "stove", "cooker", "hob"]),
        (["appliance"], ["духовк", "духов", "oven"]),
        (["appliance"], ["посудомо", "dishwasher"]),
        (["toilet"], ["унитаз", "toilet"]),
        (["sink"], ["раковин", "умывальн", "мойк", "sink", "basin"]),
        (["shower"], ["душ", "душев", "shower"]),
        (["bathtub"], ["ванна", "ванну", "ванны", "ванной", "bathtub", "bath", "tub"]),
        (["washer"], ["стиральн", "стиралк", "washer", "washing"]),
        (["mirror"], ["зеркал", "mirror"]),
        (["plant"], ["растен", "цветок", "цветы", "цветоч", "фикус", "пальм", "монстер", "plant", "plants"]),
        (["light"], ["ламп", "люстр", "светильн", "торшер", "бра", "lamp", "light", "chandelier", "sconce"]),
        (["stairs"], ["лестниц", "stairs", "staircase"]),
        (["decor"], ["картин", "постер", "picture", "painting", "poster"]),
        (["decor"], ["ваз", "vase"]),
        (["boiler"], ["водонагрев", "бойлер", "boiler"]),
        (["towel"], ["полотенцесуш", "towel"]),
    ]

    /// Слова, которые не помогают найти предмет: «этот», «мой», «the».
    static let nameStopWords: Set<String> = ["этот", "эту", "это", "эта", "этого", "этой", "тот", "ту", "та", "мой", "мою", "моя", "твой", "твою", "твоя", "наш",
                                             "нашу", "который", "которая", "the", "a", "an", "this", "that", "my", "our", "в", "на", "у", "с", "и"]
    static let smallWords = ["маленьк", "мелк", "малый", "малая", "небольш", "компактн", "узк", "small", "little", "tiny", "narrow"]

    /// Слова названия: нижний регистр, «ё» → «е», без знаков.
    static func nameWords(_ text: String) -> [String] {
        let lower = text.lowercased().replacingOccurrences(of: "ё", with: "е")
        let cleaned = String(lower.map { $0.isLetter || $0.isNumber ? $0 : " " })
        return cleaned.split(separator: " ").map(String.init).filter { !nameStopWords.contains($0) }
    }

    /// Основа русского слова: «дивана» → «диван», «кроватью» → «кроват».
    static func nameStem(_ word: String) -> String {
        let ends = ["иями", "ями", "ами", "ого", "его", "ому", "ему", "ыми", "ими", "ой", "ей", "ую", "юю", "ая", "яя", "ое", "ее", "ые",
                    "ие", "ый", "ий", "ом", "ем", "ам", "ям", "ах", "ях", "ов", "ев", "ью", "а", "я", "о", "е", "у", "ю", "ы", "и", "ь", "й"]
        for end in ends where word.hasSuffix(end) && word.count - end.count >= 3 { return String(word.dropLast(end.count)) }
        return word
    }

    /// Группы синонимов, к которым относится слово.
    static func groups(of word: String) -> Set<Int> {
        let latin = word.unicodeScalars.first.map { $0.isASCII } ?? false
        var out = Set<Int>()
        for (index, group) in synonymGroups.enumerated() {
            let hit = group.stems.contains { stem in
                let stemLatin = stem.unicodeScalars.first.map { $0.isASCII } ?? false
                guard stemLatin == latin else { return false }
                if latin { return word == stem || word == stem + "s" || word == stem + "es" }
                if stem.count <= 3 { return word == stem || word.hasPrefix(stem) && word.count <= stem.count + 3 }
                return word.hasPrefix(stem)
            }
            if hit { out.insert(index) }
        }
        return out
    }

    static func sameWord(_ a: String, _ b: String) -> Bool {
        let x = nameStem(a), y = nameStem(b)
        if x == y { return true }
        return x.count >= 4 && y.count >= 4 && (x.hasPrefix(y) || y.hasPrefix(x))
    }

    /// Насколько предмет подходит под названные слова: общая группа синонимов — 3, каждое общее слово — 2,
    /// вид каталога — 1. 0 — не он: названный предмет («диван») другого вида.
    static func score(_ query: [String], _ item: DesignFurniture) -> Int {
        let own = nameWords(item.name)
        let queryGroups = query.reduce(into: Set<Int>()) { $0.formUnion(groups(of: $1)) }
        let ownGroups = own.reduce(into: Set<Int>()) { $0.formUnion(groups(of: $1)) }
        let kind = item.kind.lowercased()
        let kindGroups = Set(synonymGroups.indices.filter { synonymGroups[$0].kinds.contains(kind) || synonymGroups[$0].kinds.contains(item.model) })
        var total = 0
        let shared = !queryGroups.isDisjoint(with: ownGroups)
        if shared { total += 3 }
        let words = query.filter { word in own.contains { sameWord(word, $0) } }.count
        total += 2 * words
        if !queryGroups.isEmpty, !queryGroups.isDisjoint(with: kindGroups) { total += 1 }
        if query.contains(kind) || query.contains(item.model) { total += 3 }
        // Назвали предмет («кресло»), а у этого предмета своя группа и она другая — не он, даже если совпал вид.
        if !queryGroups.isEmpty, !ownGroups.isEmpty, !shared, words == 0 { return 0 }
        if !queryGroups.isEmpty, ownGroups.isEmpty, words == 0, queryGroups.isDisjoint(with: kindGroups) { return 0 }
        return total
    }

    /// Предмет по названию, как его сказали: «ковёр», «палас», «большой шкаф», «диван у окна», "sofa".
    /// Сначала точное название, потом синонимы и основы слов; из равных — самый большой («маленький» — самый маленький).
    static func match(_ name: String, in items: [DesignFurniture]) -> Int? {
        let query = nameWords(name)
        guard !query.isEmpty, !items.isEmpty else { return nil }
        let small = query.contains { word in smallWords.contains { word.hasPrefix($0) } }
        func area(_ i: Int) -> Double { items[i].width * items[i].depth }
        func better(_ a: Int, than b: Int) -> Bool { small ? area(a) < area(b) : area(a) > area(b) }
        let wanted = query.joined(separator: " ")
        let exact = items.indices.filter { nameWords(items[$0].name).joined(separator: " ") == wanted }
        if let first = exact.first { return exact.reduce(first) { better($1, than: $0) ? $1 : $0 } }
        var best: (index: Int, score: Int)? = nil
        for index in items.indices {
            let value = score(query, items[index])
            guard value > 0 else { continue }
            if let current = best, value < current.score || value == current.score && !better(index, than: current.index) { continue }
            best = (index, value)
        }
        return best?.index
    }

    /// Запись каталога для замены («замени стол на круглый», «поменяй диван на угловой», «на кресло»): по словам запроса;
    /// только признак («круглый») — запись того же вида, что заменяемый предмет. Ничего похожего — nil.
    static func catalogEntry(for query: String, replacing item: DesignFurniture? = nil) -> FurnitureCatalog.Entry? {
        let words = nameWords(query)
        guard !words.isEmpty else { return nil }
        let entries = FurnitureCatalog.all.filter { entry in item.map { entry.name != $0.name } ?? true }
        if let exact = entries.first(where: { $0.kind == query.lowercased() }) { return exact }
        let named = words.reduce(into: Set<Int>()) { $0.formUnion(groups(of: $1)) }
        var pool = entries
        if named.isEmpty, let item {
            // Только признак: среди записей того же вида (и той же группы, если она есть у предмета).
            let own = nameWords(item.name).reduce(into: Set<Int>()) { $0.formUnion(groups(of: $1)) }
            pool = entries.filter { entry in
                entry.kind == item.kind || !own.isEmpty && !own.isDisjoint(with: nameWords(entry.name).reduce(into: Set<Int>()) { $0.formUnion(groups(of: $1)) })
            }
            let featured = pool.filter { entry in words.contains { word in nameWords(entry.name).contains { sameWord(word, $0) } } }
            return closest(featured.isEmpty ? pool : featured, to: item)
        }
        let scored = pool.map { (entry: $0, score: score(words, $0.item)) }.filter { $0.score > 0 }
        guard let top = scored.map(\.score).max() else { return nil }
        return closest(scored.filter { $0.score == top }.map(\.entry), to: item)
    }

    /// Из равных записей — ближе к заменяемому предмету: больше общих слов в названии («обеденный стол» → «Обеденный стол
    /// круглый», а не журнальный), потом ближе по размеру; без предмета — первая по каталогу.
    static func closest(_ entries: [FurnitureCatalog.Entry], to item: DesignFurniture?) -> FurnitureCatalog.Entry? {
        guard let item, entries.count > 1 else { return entries.first }
        let own = nameWords(item.name)
        func kinship(_ entry: FurnitureCatalog.Entry) -> Int { nameWords(entry.name).filter { word in own.contains { sameWord(word, $0) } }.count }
        func gap(_ entry: FurnitureCatalog.Entry) -> Double {
            abs(entry.width * entry.depth - item.width * item.depth) + abs((entry.height ?? 0) - (item.height ?? entry.height ?? 0))
        }
        return entries.min { a, b in
            let ka = kinship(a), kb = kinship(b)
            if ka != kb { return ka > kb }
            return gap(a) < gap(b) - 1e-9
        }
    }

    /// Куда сдвинуть предмет голосом. direction: "left"/"right" — по плану −x/+x, "forward"/"back" — куда предмет смотрит
    /// или назад, "center" — в середину комнаты, "wall" — спиной к ближайшей стене; toward: «окно», «дверь», «стена»,
    /// «угол» или название другого предмета из `others` (window, door, wall, corner — тоже). meters — на сколько
    /// (nil — 0,5 м, а к цели — до неё). Стоит у стены — привязка как при перетаскивании (`move`).
    /// nil — двигать некуда: цели нет или предмет не помещается в комнате.
    static func moved(_ item: DesignFurniture, direction: String?, meters: Double?, toward: String?, plan: FloorPlan,
                      others: [DesignFurniture] = []) -> DesignFurniture? {
        let walls = PlanWalls.numbered(plan)
        let center = PlanPoint(x: item.x, y: item.y)
        let step = meters.flatMap { $0.isFinite && $0 > 0 ? min(20, $0) : nil }
        let gap = LayoutRules.wallGap
        var target: PlanPoint? = nil
        var snap = true

        func nearestWall(_ point: PlanPoint) -> WallSide? {
            walls.min { PlanMath.distance(point, toSegment: $0.start, $0.end) < PlanMath.distance(point, toSegment: $1.start, $1.end) }
        }
        func againstWall(_ side: WallSide, along: Double) -> PlanPoint {
            let half = item.width / 2 + gap
            let position = side.length >= 2 * half ? min(max(along, half), side.length - half) : side.length / 2
            return side.point(position, offset: item.depth / 2 + gap)
        }

        if let toward = toward?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !toward.isEmpty {
            if toward.hasPrefix("окн") || toward.hasPrefix("окош") || toward == "window" {
                // Под ближайшее окно, спиной к его стене.
                let options = walls.flatMap { side in side.windows.map { (side, $0.middle) } }
                guard let best = options.min(by: { $0.0.point($0.1).distance(to: center) < $1.0.point($1.1).distance(to: center) }) else { return nil }
                target = againstWall(best.0, along: best.1)
            } else if toward.hasPrefix("двер") || toward.hasPrefix("вход") || toward == "door" || toward == "entrance" {
                // Рядом с дверью, не загораживая её: сбоку от проёма, где больше места.
                let options = walls.flatMap { side in side.doors.map { (side, $0) } }
                guard let best = options.min(by: { $0.0.point($0.1.middle).distance(to: center) < $1.0.point($1.1.middle).distance(to: center) }) else { return nil }
                let side = best.0, door = best.1
                let before = door.from, after = side.length - door.to
                let along = after >= before ? door.to + 0.2 + item.width / 2 : door.from - 0.2 - item.width / 2
                target = againstWall(side, along: along)
            } else if toward.hasPrefix("стен") || toward == "wall" {
                guard let side = nearestWall(center) else { return nil }
                target = againstWall(side, along: side.project(center).along)
            } else if toward.hasPrefix("угол") || toward.hasPrefix("угл") || toward == "corner" {
                // Ближайший угол: к концу ближайшей к нему стены.
                var best: (side: WallSide, atStart: Bool, distance: Double)? = nil
                for side in walls {
                    for atStart in [true, false] {
                        let corner = atStart ? side.start : side.end
                        let d = corner.distance(to: center)
                        if best == nil || d < best!.distance - 1e-9 { best = (side, atStart, d) }
                    }
                }
                guard let best else { return nil }
                target = againstWall(best.side, along: best.atStart ? 0 : best.side.length)
            } else if let index = match(toward, in: others) {
                // Рядом с другим предметом: сбоку от него по его ширине, где помещается.
                let other = others[index]
                let r = other.rotation * .pi / 180
                let axis = PlanPoint(x: cos(r), y: sin(r))
                let distance = other.width / 2 + item.width / 2 + 0.1
                let space = LayoutSpace(plan: plan)
                let candidates = [1.0, -1.0].map { PlanPoint(x: other.x, y: other.y) + axis * (distance * $0) }
                let fits = candidates.filter { point in
                    var probe = item
                    probe.x = point.x; probe.y = point.y; probe.rotation = other.rotation
                    return space.isInsideWalls(probe.footprint)
                }
                guard let spot = (fits.isEmpty ? candidates : fits).min(by: { $0.distance(to: center) < $1.distance(to: center) }) else { return nil }
                target = spot
                snap = other.wall != nil
            } else {
                return nil
            }
            // «К окну на 50 см» — только на столько в ту сторону.
            if let step, let goal = target {
                let way = goal - center, length = way.length
                if length > step { target = center + way * (step / length); snap = false }
            }
        } else if let direction = direction?.lowercased() {
            let r = item.rotation * .pi / 180
            let front = PlanPoint(x: -sin(r), y: cos(r))
            let distance = step ?? 0.5
            switch direction {
            case "left": target = center + PlanPoint(x: -distance, y: 0)
            case "right": target = center + PlanPoint(x: distance, y: 0)
            case "forward": target = center + front * distance
            case "back": target = center + front * (-distance)
            case "center", "centre", "middle":
                let b = plan.bounds
                target = PlanPoint(x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2)
                snap = false
            case "wall":
                guard let side = nearestWall(center) else { return nil }
                target = againstWall(side, along: side.project(center).along)
            default: return nil
            }
        } else if let step {
            // Только «на 30 см» — вперёд, куда предмет смотрит.
            let r = item.rotation * .pi / 180
            target = center + PlanPoint(x: -sin(r), y: cos(r)) * step
        }
        guard let goal = target else { return nil }

        // Не помещается — отступаем к исходному месту по 5 см.
        let space = LayoutSpace(plan: plan)
        func fits(_ candidate: DesignFurniture) -> Bool { candidate.isCeiling || space.isInsideWalls(candidate.footprint) }
        let path = goal - center
        let steps = max(1, Int((path.length / 0.05).rounded(.up)))
        for k in stride(from: steps, through: 1, by: -1) {
            let point = center + path * (Double(k) / Double(steps))
            let candidate = move(item, to: point, walls: walls, snap: snap)
            if fits(candidate) { return candidate }
        }
        return nil
    }
}

// MARK: - Новая комната рядом с комнатами этажа

/// «Добавить комнату» в студии: прямоугольник по размерам встаёт рядом с комнатами этажа через стену 12 см — так,
/// чтобы общая стена была подлиннее, а квартира покомпактнее, и не закрывая соседям окна и двери. Дверь соседа, которая
/// оказалась напротив целиком, ведёт в новую комнату (в её стене — такая же); иначе в общей стене прорезается дверь
/// в обе комнаты (не за шкафом соседа, если есть место). На свободной внешней стене — окно (не в прихожей и не в санузле).
/// Координаты — квартиры, как у комнат студии: `turn` и `shift` переводят план комнаты в квартиру; `placement` новой
/// комнаты — в координатах скана, как у соседей, и при новом открытии квартира соберётся так же, не повернувшись.
/// Чистая логика — проверяется тестами на Linux.
enum StudioRoomPlacement {
    /// Комната этажа: план в своих координатах, её место в квартире и мебель (дверь не прорезаем за шкафом).
    struct Placed {
        var plan: FloorPlan
        var turn: Double
        var shift: PlanPoint
        var furniture: [DesignFurniture] = []

        func toApartment(_ p: PlanPoint) -> PlanPoint {
            let c = cos(turn), s = sin(turn)
            return PlanPoint(x: p.x * c - p.y * s + shift.x, y: p.x * s + p.y * c + shift.y)
        }

        func toRoom(_ q: PlanPoint) -> PlanPoint {
            let c = cos(turn), s = sin(turn), x = q.x - shift.x, y = q.y - shift.y
            return PlanPoint(x: x * c + y * s, y: -x * s + y * c)
        }

        /// Направление из координат комнаты в координаты квартиры (без сдвига).
        func turned(_ v: PlanPoint) -> PlanPoint {
            let c = cos(turn), s = sin(turn)
            return PlanPoint(x: v.x * c - v.y * s, y: v.x * s + v.y * c)
        }

        /// Контур пола в координатах квартиры.
        var outline: [PlanPoint] { plan.outline.map(toApartment) }
    }

    struct Result {
        /// Новая комната: план с дверью и окном и её место в квартире. `placement` — в координатах скана, как у соседей;
        /// этаж и квартира — как у комнат этажа, время создания — после всех комнат проекта (при открытии она последняя).
        var room: Placed
        /// Сосед, в чьей стене прорезана новая дверь: индекс в `rooms` и его план с этой дверью. nil — стену соседа не трогали.
        var neighbour: (index: Int, plan: FloorPlan)?
        /// Комната, куда ведёт дверь новой (прорезанная или прежняя дверь соседа напротив); nil — двери нет.
        var connected: Int?
    }

    /// Стена между комнатами, м: такой зазор между контурами и план, и 3D считают одной перегородкой.
    static let gap = 0.12

    /// Ставит прямоугольную комнату `width × depth` рядом с `rooms` (комнаты этажа в координатах квартиры студии);
    /// `prefer` — комната, к которой её лучше пристроить (та, что в фокусе); `others` — комнаты проекта на других этажах
    /// (раскладка при открытии общая для всех этажей). nil — комнат нет или размеры вне 0,8…50 м.
    static func place(name: String, width: Double, depth: Double, ceiling: Double, beside rooms: [Placed], prefer: Int?,
                      others: [FloorPlan] = []) -> Result? {
        guard !rooms.isEmpty, width.isFinite, depth.isFinite else { return nil }
        let long = max(width, depth), short = min(width, depth)
        let height = ceiling.isFinite ? min(8, max(1.8, ceiling)) : 2.7
        guard var blank = FloorPlanBuilder.manual(name: name, width: long, depth: short, ceilingHeight: height, door: false, window: false) else { return nil }
        let outlines = rooms.map(\.outline)
        let boxes = outlines.map { Box($0) }
        let sides = rooms.map { PlanWalls.numbered($0.plan).filter { !$0.isPartition } }
        let all = boxes.dropFirst().reduce(boxes[0]) { $0.union($1) }
        let preferred = prefer.flatMap { rooms.indices.contains($0) ? $0 : nil }

        // Этаж и квартира — как у комнат этажа; создана — после всех комнат проекта: при новом открытии она последняя.
        let model = rooms[preferred ?? 0].plan
        blank.level = model.level
        blank.apartmentID = model.apartmentID
        blank.apartmentName = model.apartmentName
        if let latest = (rooms.map(\.plan) + others).map(\.createdAt).max() {
            blank.createdAt = max(blank.createdAt, latest.addingTimeInterval(0.001))
        }

        // Длинная стена новой комнаты идёт по x. Поперёк — только если она короче самой длинной стены проекта: при новом
        // открытии раскладка поворачивает всё по самой длинной стене, и вид не должен повернуться.
        let longest = (rooms.map(\.plan) + others).flatMap(\.walls).map(\.length).max() ?? 0
        var shapes: [(width: Double, depth: Double, turned: Bool)] = [(long, short, false)]
        if long - short > 0.05, long < longest - 0.01 { shapes.append((short, long, true)) }

        var order = Array(rooms.indices)
        if let preferred { order.removeAll { $0 == preferred }; order.insert(preferred, at: 0) }

        // Места вплотную к каждой комнате (справа, ниже, слева, выше), по её краям, по середине и по краям всего этажа.
        var candidates: [Candidate] = []
        for index in order {
            let b = boxes[index]
            for shape in shapes {
                let ys = [b.minY, b.maxY - shape.depth, (b.minY + b.maxY - shape.depth) / 2, all.minY, all.maxY - shape.depth]
                let xs = [b.minX, b.maxX - shape.width, (b.minX + b.maxX - shape.width) / 2, all.minX, all.maxX - shape.width]
                var origins: [PlanPoint] = []
                origins += ys.map { PlanPoint(x: b.maxX + gap, y: $0) }
                origins += xs.map { PlanPoint(x: $0, y: b.maxY + gap) }
                origins += ys.map { PlanPoint(x: b.minX - gap - shape.width, y: $0) }
                origins += xs.map { PlanPoint(x: $0, y: b.minY - gap - shape.depth) }
                for origin in origins {
                    let box = Box(minX: origin.x, minY: origin.y, maxX: origin.x + shape.width, maxY: origin.y + shape.depth)
                    guard outlines.allSatisfy({ !box.overlaps($0, margin: gap - 0.01) }) else { continue }
                    let near = rooms.indices.filter { boxes[$0].isNear(box, within: gap + 0.5) }
                    let contact = rooms.indices.map { near.contains($0) ? box.contact(with: outlines[$0]) : 0 }
                    let cover = coverage(of: box, rooms: rooms, sides: sides, near: near)
                    candidates.append(Candidate(box: box, turned: shape.turned, contact: contact, doors: cover.doors,
                                                blocked: cover.blocked, windows: cover.windows))
                }
            }
        }
        // Есть место с общей стеной от метра — только такие. Лучше — компактнее, с длинной общей стеной, у комнаты в фокусе.
        // Окна и двери соседей не закрываем, пока есть другое место. Прихожая и коридор встают перед дверью соседа (через
        // неё в них и входят), жилая комната её без нужды не закрывает. Равные — по порядку (у комнаты в фокусе — первые).
        let touching = candidates.filter { $0.contact.reduce(0, +) >= 1.0 }
        let pool = touching.isEmpty ? candidates : touching
        guard !pool.isEmpty else { return nil }
        let kind = RoomKind.keyword(name)
        func score(_ candidate: Candidate) -> Double {
            var value = all.union(candidate.box).area - 2 * candidate.contact.reduce(0, +)
            if let preferred, candidate.contact[preferred] < 1.0 { value += 4 }
            value += 100 * Double(candidate.blocked + candidate.windows)
            if !candidate.doors.isEmpty { value += kind == .hall ? -3 : 1.5 }
            return value
        }
        let scores = pool.map(score)
        let ranked = pool.indices.sorted { (scores[$0], $0) < (scores[$1], $1) }
        // Из лучших мест — первое, где в комнату есть дверь (дверь соседа напротив или новая в общей стене).
        var chosen = pool[ranked[0]]
        for index in ranked.prefix(12) {
            let side = orientations(pool[index])[0]
            let trial = finish(blank, turn: side.turn, shift: side.shift, chosen: pool[index], rooms: rooms, outlines: outlines,
                               preferred: preferred, windowed: false)
            if trial.connected != nil { chosen = pool[index]; break }
        }

        // Комната встаёт на место длинной стеной по x или против x (поперёк — вниз или вверх по квартире): берём ту
        // сторону, при которой новое открытие повернёт квартиру так же, как сейчас. Равные стены решает округление —
        // пробуем и крошечные (доли микрона) сдвиги места в координатах скана.
        let windowed = kind != .hall && kind != .bathroom
        var first: Result?
        for side in orientations(chosen) {
            var result = finish(blank, turn: side.turn, shift: side.shift, chosen: chosen, rooms: rooms, outlines: outlines,
                                preferred: preferred, windowed: windowed)
            if first == nil { first = result }
            let base = result.room.plan.placement ?? .identity
            for nudge in 0..<8 {
                let k = Double(nudge)
                result.room.plan.placement = PlanPlacement(x: base.x + k * 1e-7, y: base.y + k * 1e-7, rotation: base.rotation + k * 1e-11)
                if keepsView(result.room.plan, rooms: rooms, others: others) { return result }
            }
        }
        return first
    }

    /// Место-кандидат: прямоугольник по осям квартиры и что он даёт соседям.
    private struct Candidate {
        var box: Box
        var turned: Bool
        /// Метры общей стены с каждой комнатой этажа.
        var contact: [Double]
        /// Двери соседей, целиком смотрящие в это место через стену: через них в новую комнату и войдут.
        var doors: [(room: Int, side: WallSide, opening: WallSide.Opening)]
        /// Двери соседей, которые место закроет частично или не вплотную, и закрытые им окна.
        var blocked: Int
        var windows: Int
    }

    /// Две стороны места: длинной стеной по x или против x (поперёк — вниз или вверх по квартире) и начало комнаты.
    private static func orientations(_ candidate: Candidate) -> [(turn: Double, shift: PlanPoint)] {
        let box = candidate.box
        return candidate.turned
            ? [(.pi / 2, PlanPoint(x: box.maxX, y: box.minY)), (-.pi / 2, PlanPoint(x: box.minX, y: box.maxY))]
            : [(0, PlanPoint(x: box.minX, y: box.minY)), (.pi, PlanPoint(x: box.maxX, y: box.maxY))]
    }

    /// Комната на месте: дверь (дверь соседа напротив — такая же в её стене, иначе новая в общей стене), окно и место
    /// в координатах скана — от комнаты, куда ведёт дверь.
    private static func finish(_ blank: FloorPlan, turn: Double, shift: PlanPoint, chosen: Candidate, rooms: [Placed],
                               outlines: [[PlanPoint]], preferred: Int?, windowed: Bool) -> Result {
        var room = Placed(plan: blank, turn: turn, shift: shift)
        var neighbour: (index: Int, plan: FloorPlan)?
        var connected: Int?
        for door in chosen.doors {
            guard let plan = twin(of: door.opening, side: door.side, in: rooms[door.room], for: room) else { continue }
            room.plan = plan
            if connected == nil { connected = door.room }
        }
        // Двери напротив нет — новая в общей стене: с комнатой в фокусе, если стена с ней от 1,1 м, иначе — с самой длинной.
        if connected == nil {
            let wide = chosen.contact.indices.filter { chosen.contact[$0] >= 1.1 }
            let next = preferred.flatMap { wide.contains($0) ? $0 : nil } ?? wide.max { chosen.contact[$0] < chosen.contact[$1] }
            if let next, let pair = doors(between: rooms[next], and: room, box: chosen.box) {
                neighbour = (next, pair.neighbour)
                connected = next
                room.plan = pair.room
            }
        }
        if windowed, let plan = window(in: room, others: outlines) { room.plan = plan }

        // Место в координатах скана — от соседа: при новом открытии квартира соберётся так же.
        let reference = rooms[connected ?? preferred ?? 0]
        let placement = reference.plan.placement ?? .identity
        let origin = placement.apply(reference.toRoom(shift))
        let rotation = placement.rotation - reference.turn + turn
        room.plan.placement = PlanPlacement(x: origin.x, y: origin.y, rotation: atan2(sin(rotation), cos(rotation)))
        return Result(room: room, neighbour: neighbour, connected: connected)
    }

    /// При новом открытии квартира раскладывается заново (`ApartmentLayout`, как в студии): самая длинная стена — по x.
    /// Комнаты этажа с новой комнатой должны встать так же, как стоят сейчас, — иначе план повернётся.
    private static func keepsView(_ plan: FloorPlan, rooms: [Placed], others: [FloorPlan]) -> Bool {
        guard let reference = rooms.first(where: { $0.plan.floorPolygon.count >= 3 }) else { return true }
        let plans = (rooms.map(\.plan) + others + [plan]).sorted { $0.createdAt < $1.createdAt }
        let apartment = Apartment(id: reference.plan.apartmentID ?? reference.plan.id, name: "", rooms: plans)
        guard let laid = ApartmentLayout(apartment).rooms.first(where: { $0.id == reference.plan.id }) else { return true }
        let source = reference.plan.floorPolygon.map(reference.toApartment), target = laid.plan.floorPolygon
        guard target.count == source.count,
              let far = source.indices.max(by: { source[$0].distance(to: source[0]) < source[$1].distance(to: source[0]) }),
              source[far].distance(to: source[0]) > 0.05 else { return true }
        let turn = atan2(target[far].y - target[0].y, target[far].x - target[0].x) - atan2(source[far].y - source[0].y, source[far].x - source[0].x)
        return abs(atan2(sin(turn), cos(turn))) < 0.01
    }

    /// Что место `box` закроет у соседей: двери, которые целиком смотрят в него через стену (`doors`), двери, закрытые
    /// частично или не вплотную (`blocked`), и окна (`windows`).
    private static func coverage(of box: Box, rooms: [Placed], sides: [[WallSide]], near: [Int])
        -> (doors: [(room: Int, side: WallSide, opening: WallSide.Opening)], blocked: Int, windows: Int) {
        let edges = box.edges
        var doors: [(room: Int, side: WallSide, opening: WallSide.Opening)] = []
        var blocked = 0, windows = 0
        for index in near {
            let room = rooms[index]
            for side in sides[index] {
                let outward = room.turned(side.normal) * -1
                // Расстояние по лучу из точек проёма наружу до места (nil — мимо).
                func hits(_ opening: WallSide.Opening) -> [Double?] {
                    let steps = max(2, Int(((opening.to - opening.from) / 0.05).rounded()))
                    return (0...steps).map { k -> Double? in
                        let t = opening.from + (opening.to - opening.from) * Double(k) / Double(steps)
                        return ray(room.toApartment(side.point(t)), outward, edges)
                    }
                }
                for door in side.doors {
                    let found = hits(door)
                    if found.allSatisfy({ hit in hit.map { $0 >= gap - 0.02 && $0 <= gap + 0.08 } ?? false }) {
                        doors.append((index, side, door))
                    } else if found.contains(where: { hit in hit.map { $0 <= gap + 0.4 } ?? false }) {
                        blocked += 1
                    }
                }
                for window in side.windows where hits(window).contains(where: { hit in hit.map { $0 <= gap + 0.4 } ?? false }) {
                    windows += 1
                }
            }
        }
        return (doors, blocked, windows)
    }

    /// Дверь соседа по ту сторону стены — такая же в стене новой комнаты: та же ширина, вид (дверь или проём) и тип.
    private static func twin(of door: WallSide.Opening, side: WallSide, in neighbour: Placed, for room: Placed) -> FloorPlan? {
        let a = room.toRoom(neighbour.toApartment(side.point(door.from)))
        let b = room.toRoom(neighbour.toApartment(side.point(door.to)))
        let middle = (a + b) * 0.5
        for wall in PlanWalls.numbered(room.plan) where !wall.isPartition {
            let (along, offset) = wall.project(middle)
            guard offset <= -(gap - 0.03), offset >= -(gap + 0.09), along > 0, along < wall.length else { continue }
            let ends = [wall.project(a).along, wall.project(b).along]
            let from = max(0, ends.min() ?? 0), to = min(wall.length, ends.max() ?? 0)
            guard to - from >= 0.3 else { continue }
            var spec = PlanEditor.OpeningSpec(kind: door.segment.kind, wall: wall.number, from: from, width: to - from,
                                              height: min(door.segment.height, room.plan.ceilingHeight), sill: 0)
            spec.door = door.segment.door
            if let done = try? PlanEditor.addOpening(room.plan, spec) { return done.plan }
        }
        return nil
    }

    // MARK: Дверь и окно

    /// Дверь 0,8 м в общей стене: в стене соседа и напротив — в стене новой комнаты. Сначала места, где у соседа перед
    /// дверью нет мебели, от середины общего участка к краям; нет таких — любое, где дверь помещается.
    private static func doors(between neighbour: Placed, and room: Placed, box: Box) -> (neighbour: FloorPlan, room: FloorPlan)? {
        let edges = box.edges
        var spans: [(side: WallSide, from: Double, to: Double)] = []
        for side in PlanWalls.numbered(neighbour.plan) where !side.isPartition {
            let outward = neighbour.turned(side.normal) * -1
            let steps = max(1, Int((side.length / 0.05).rounded()))
            var start: Double?
            var last = 0.0
            for k in 0...steps {
                let t = side.length * Double(k) / Double(steps)
                if let hit = ray(neighbour.toApartment(side.point(t)), outward, edges), hit >= gap - 0.02, hit <= gap + 0.08 {
                    if start == nil { start = t }
                    last = t
                } else if let first = start {
                    spans.append((side, first, last))
                    start = nil
                }
            }
            if let first = start { spans.append((side, first, last)) }
        }
        var spots: [(side: WallSide, center: Double)] = []
        for span in spans.sorted(by: { $0.to - $0.from > $1.to - $1.from }) where span.to - span.from >= 1.1 {
            let low = span.from + 0.55, high = span.to - 0.55, middle = (span.from + span.to) / 2
            var offsets = [0.0]
            var step = 0.25
            while step <= (high - low) / 2 + 1e-9 { offsets += [step, -step]; step += 0.25 }
            for offset in offsets where middle + offset >= low - 1e-9 && middle + offset <= high + 1e-9 {
                spots.append((span.side, middle + offset))
            }
        }
        let doorHeight = min(2.1, min(neighbour.plan.ceilingHeight, room.plan.ceilingHeight) - 0.05)
        let roomSides = PlanWalls.numbered(room.plan).filter { !$0.isPartition }
        for clearOnly in [true, false] {
            for spot in spots {
                if clearOnly {
                    let side = spot.side
                    let zone = PlanRect(center: side.point(spot.center, offset: 0.5), width: 1.0, depth: 1.0, rotation: atan2(side.direction.y, side.direction.x))
                    let blocked = neighbour.furniture.contains { !$0.isCeiling && ($0.elevation ?? 0) < 2 && $0.footprint.overlaps(zone) }
                    if blocked { continue }
                }
                var spec = PlanEditor.OpeningSpec.door(wall: spot.side.number, from: spot.center - 0.4)
                spec.height = doorHeight
                guard let opened = try? PlanEditor.addOpening(neighbour.plan, spec) else { continue }
                // Та же точка по ту сторону стены — в стене новой комнаты.
                let middle = room.toRoom(neighbour.toApartment(spot.side.point(spot.center)))
                for side in roomSides {
                    let (along, offset) = side.project(middle)
                    guard offset <= -(gap - 0.03), offset >= -(gap + 0.09), along >= 0.4, along <= side.length - 0.4 else { continue }
                    var mine = spec
                    mine.wall = side.number
                    mine.from = along - 0.4
                    if let done = try? PlanEditor.addOpening(room.plan, mine) { return (opened.plan, done.plan) }
                }
            }
        }
        return nil
    }

    /// Окно 1,2 м посередине самого длинного свободного участка стены, перед которым нет других комнат: лучше — напротив
    /// двери, потом — сбоку от неё. Свободного участка от 1,4 м нет — без окна.
    private static func window(in room: Placed, others: [[PlanPoint]]) -> FloorPlan? {
        let segments = others.flatMap(edges)
        let sides = PlanWalls.numbered(room.plan).filter { !$0.isPartition }
        let doorMiddle = room.plan.doors.first.map { ($0.start + $0.end) * 0.5 }
        let doorSide = doorMiddle.flatMap { m in sides.min { abs($0.project(m).offset) < abs($1.project(m).offset) } }
        var options: [(side: WallSide, from: Double, to: Double, rank: Int)] = []
        for side in sides {
            let outward = room.turned(side.normal) * -1
            let rank: Int
            if let doorSide {
                let facing = side.normal.dot(doorSide.normal)
                rank = facing < -0.9 ? 0 : (facing > 0.9 ? 2 : 1)
            } else {
                rank = 0
            }
            let steps = max(1, Int(((side.length - 0.2) / 0.05).rounded()))
            var start: Double?
            var last = 0.0
            for k in 0...steps {
                let t = 0.1 + (side.length - 0.2) * Double(k) / Double(steps)
                let free = (ray(room.toApartment(side.point(t)), outward, segments) ?? .infinity) > 0.6
                if free {
                    if start == nil { start = t }
                    last = t
                } else if let first = start {
                    options.append((side, first, last, rank))
                    start = nil
                }
            }
            if let first = start { options.append((side, first, last, rank)) }
        }
        let fitting = options.filter { $0.to - $0.from >= 1.4 }
        guard let best = fitting.min(by: { $0.rank != $1.rank ? $0.rank < $1.rank : $0.to - $0.from > $1.to - $1.from }) else { return nil }
        var spec = PlanEditor.OpeningSpec.window(wall: best.side.number, from: (best.from + best.to) / 2 - 0.6)
        if spec.sill + spec.height > room.plan.ceilingHeight - 0.1 { spec.height = max(0.6, room.plan.ceilingHeight - 0.1 - spec.sill) }
        return (try? PlanEditor.addOpening(room.plan, spec))?.plan
    }

    // MARK: Геометрия

    /// Расстояние по лучу от `p` в сторону `direction` (единичный вектор) до ближайшего отрезка; nil — луч ни во что не упёрся.
    private static func ray(_ p: PlanPoint, _ direction: PlanPoint, _ segments: [(PlanPoint, PlanPoint)]) -> Double? {
        var best: Double?
        for (a, b) in segments {
            let e = b - a
            let denominator = direction.cross(e)
            guard abs(denominator) > 1e-12 else { continue }
            let t = (a - p).cross(e) / denominator
            let u = (a - p).cross(direction) / denominator
            guard t > 1e-9, u >= -1e-9, u <= 1 + 1e-9 else { continue }
            if best.map({ t < $0 }) ?? true { best = t }
        }
        return best
    }

    private static func edges(_ outline: [PlanPoint]) -> [(PlanPoint, PlanPoint)] {
        outline.indices.map { (outline[$0], outline[($0 + 1) % outline.count]) }
    }

    /// Прямоугольник по осям квартиры.
    private struct Box {
        var minX: Double, minY: Double, maxX: Double, maxY: Double

        init(minX: Double, minY: Double, maxX: Double, maxY: Double) {
            self.minX = minX; self.minY = minY; self.maxX = maxX; self.maxY = maxY
        }

        init(_ points: [PlanPoint]) {
            minX = points.map(\.x).min() ?? 0; minY = points.map(\.y).min() ?? 0
            maxX = points.map(\.x).max() ?? 0; maxY = points.map(\.y).max() ?? 0
        }

        var area: Double { (maxX - minX) * (maxY - minY) }
        var center: PlanPoint { PlanPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2) }
        /// По часовой на экране: верх, право, низ, лево.
        var edges: [(PlanPoint, PlanPoint)] {
            let a = PlanPoint(x: minX, y: minY), b = PlanPoint(x: maxX, y: minY), c = PlanPoint(x: maxX, y: maxY), d = PlanPoint(x: minX, y: maxY)
            return [(a, b), (b, c), (c, d), (d, a)]
        }

        func union(_ other: Box) -> Box {
            Box(minX: min(minX, other.minX), minY: min(minY, other.minY), maxX: max(maxX, other.maxX), maxY: max(maxY, other.maxY))
        }

        func isNear(_ other: Box, within distance: Double) -> Bool {
            minX - distance <= other.maxX && other.minX <= maxX + distance && minY - distance <= other.maxY && other.minY <= maxY + distance
        }

        /// Контур комнаты заходит в прямоугольник, раздутый на `margin` со всех сторон.
        func overlaps(_ outline: [PlanPoint], margin: Double) -> Bool {
            if PlanMath.contains(outline, center) { return true }
            let rect = PlanRect(center: center, width: maxX - minX + margin * 2, depth: maxY - minY + margin * 2, rotation: 0)
            return StudioRoomPlacement.edges(outline).contains { rect.crosses($0.0, $0.1) }
        }

        /// Сколько метров стен прямоугольника идёт вдоль контура комнаты через стену `gap` (± несколько сантиметров).
        func contact(with outline: [PlanPoint]) -> Double {
            let segments = StudioRoomPlacement.edges(outline)
            let outward = [PlanPoint(x: 0, y: -1), PlanPoint(x: 1, y: 0), PlanPoint(x: 0, y: 1), PlanPoint(x: -1, y: 0)]
            var total = 0.0
            for (index, edge) in edges.enumerated() {
                let length = edge.0.distance(to: edge.1)
                let steps = max(1, Int((length / 0.05).rounded()))
                for k in 0..<steps {
                    let p = edge.0 + (edge.1 - edge.0) * ((Double(k) + 0.5) / Double(steps))
                    if let hit = StudioRoomPlacement.ray(p, outward[index], segments), hit >= StudioRoomPlacement.gap - 0.02, hit <= StudioRoomPlacement.gap + 0.08 {
                        total += length / Double(steps)
                    }
                }
            }
            return total
        }
    }
}
