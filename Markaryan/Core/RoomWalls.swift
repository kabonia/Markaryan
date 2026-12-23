import Foundation

// MARK: - Стены комнаты для макета, плана и списков: буква, длина, окна и двери на каждой
// Чистый Foundation (Tests/Room), метры, координаты плана (x вправо, y вниз).

/// Стена — сторона контура пола.
struct RoomWall: Identifiable, Equatable {
    /// Окно, дверь или проём на стене: от начала стены и от пола.
    struct Opening: Identifiable, Equatable {
        /// id отрезка плана (`PlanSegment`).
        let id: UUID
        let kind: PlanSegment.Kind
        let from: Double
        let to: Double
        let bottom: Double
        let top: Double
        var width: Double { to - from }
        var height: Double { top - bottom }
    }

    /// Чем стена заметна — подпись рядом с буквой.
    enum Mark: Equatable {
        case blank, window, door, windowAndDoor

        /// Русский ключ.
        var title: String {
            switch self {
            case .blank: return "без окон и дверей"
            case .window: return "с окном"
            case .door: return "с дверью"
            case .windowAndDoor: return "с окном и дверью"
            }
        }
    }

    /// Номер стороны контура: 0 — «Стена А». Его же хранят фото (`ProjectPhoto.wall`) — порядок сторон не менять.
    let index: Int
    let start: PlanPoint
    let end: PlanPoint
    /// Наружу из комнаты, единичный вектор.
    let outward: PlanPoint
    /// Высота потолка, м.
    let height: Double
    /// По порядку от начала стены.
    let openings: [Opening]

    var id: Int { index }
    var length: Double { start.distance(to: end) }
    var middle: PlanPoint { (start + end) * 0.5 }
    /// Осколок контура (уступ скана, скос в пару сантиметров): длину на макете не подписываем.
    var isShort: Bool { length < 0.4 }

    /// Точка на стене в `along` метрах от её начала.
    func point(_ along: Double) -> PlanPoint { start + (end - start) * (along / max(1e-9, length)) }

    /// Стоим в комнате лицом к стене: начало слева? Контур обходят в обе стороны, поэтому бывает и справа.
    private var startsLeft: Bool { (end - start).dot(PlanPoint(x: -outward.y, y: outward.x)) >= 0 }
    /// Левый и правый угол стены — как их видно из комнаты: от левого рисуем развёртку и считаем отступы.
    var left: PlanPoint { startsLeft ? start : end }
    var right: PlanPoint { startsLeft ? end : start }
    /// Проём на развёртке: от левого угла, м.
    func fromLeft(_ opening: Opening) -> (from: Double, to: Double) {
        startsLeft ? (opening.from, opening.to) : (length - opening.to, length - opening.from)
    }

    var mark: Mark {
        let window = openings.contains { $0.kind == .window }
        let door = openings.contains { $0.kind == .door || $0.kind == .opening }
        switch (window, door) {
        case (true, true): return .windowAndDoor
        case (true, false): return .window
        case (false, true): return .door
        case (false, false): return .blank
        }
    }

    /// Места для `count` номеров замечаний у этой стены: равномерно вдоль неё, в 35 см от стены внутри комнаты.
    func pins(_ count: Int) -> [PlanPoint] {
        guard count > 0 else { return [] }
        return (1...count).map { point(length * Double($0) / Double(count + 1)) - outward * 0.35 }
    }

    /// Стена за комнатой, если смотреть на повёрнутый макет (`turn` — радианы, x к y, как у `MaketProjection`): её рисуем
    /// целиком — с окнами и дверями; ближние — низкой кромкой, иначе они закрывают комнату.
    func isBack(turn: Double) -> Bool {
        let c = cos(turn), s = sin(turn)
        let x = outward.x * c - outward.y * s, y = outward.x * s + outward.y * c
        // Зритель — со стороны (+x, +y): «глубина» точки на макете — x + y.
        return x + y < 1e-6
    }
}

enum RoomWalls {
    /// Стены комнаты по порядку букв. Каждый проём — на одной стене: ближайшей, вдоль которой он идёт (окно у самого
    /// угла не попадает на обе). Проёмы перегородок внутри комнаты сюда не входят.
    static func list(_ plan: FloorPlan) -> [RoomWall] {
        let outline = plan.outline
        guard outline.count >= 3 else { return [] }
        let sides = outline.indices.map { (outline[$0], outline[($0 + 1) % outline.count]) }
        var found = [[RoomWall.Opening]](repeating: [], count: sides.count)
        let inner = Set(plan.partitionOpenings.map(\.id))
        for segment in plan.segments where segment.kind != .wall && !inner.contains(segment.id) {
            guard let index = side(of: segment, in: sides) else { continue }
            let (a, b) = sides[index]
            let length = a.distance(to: b), direction = (b - a) * (1 / length)
            let p = (segment.start - a).dot(direction), q = (segment.end - a).dot(direction)
            let from = max(0, min(p, q)), to = min(length, max(p, q))
            guard to - from > 0.05 else { continue }
            let bottom = max(0, segment.elevation ?? (segment.kind == .window ? 0.85 : 0))
            let top = min(max(bottom + 0.1, plan.ceilingHeight), bottom + max(0.1, segment.height))
            found[index].append(RoomWall.Opening(id: segment.id, kind: segment.kind, from: from, to: to, bottom: bottom, top: top))
        }
        return sides.enumerated().map { index, side in
            RoomWall(index: index, start: side.0, end: side.1, outward: outward(side.0, side.1, outline: outline), height: plan.ceilingHeight,
                     openings: found[index].sorted { $0.from < $1.from })
        }
    }

    /// Комнату пересняли: прежний номер стены → новый. Стена та же, если смотрит в ту же сторону и стоит не дальше 60 см от
    /// прежнего места. Стены больше нет (снесли, на её месте ниша) — номера в ответе нет.
    static func renumbering(from old: FloorPlan, to new: FloorPlan) -> [Int: Int] {
        let now = list(new)
        var out: [Int: Int] = [:]
        for wall in list(old) {
            let same = now.filter { $0.outward.dot(wall.outward) > 0.8 }.map { (index: $0.index, distance: PlanMath.distance(wall.middle, toSegment: $0.start, $0.end)) }
            if let best = same.min(by: { $0.distance < $1.distance }), best.distance < 0.6 { out[wall.index] = best.index }
        }
        return out
    }

    /// Сторона, на которой стоит проём: почти вдоль неё и не дальше 25 см; из подходящих — ближайшая.
    private static func side(of segment: PlanSegment, in sides: [(PlanPoint, PlanPoint)]) -> Int? {
        let middle = (segment.start + segment.end) * 0.5
        let along = segment.end - segment.start
        var best: (index: Int, distance: Double)?
        for (index, side) in sides.enumerated() {
            let wall = side.1 - side.0
            guard wall.length > 1e-6 else { continue }
            if along.length > 1e-6, abs(along.dot(wall)) < 0.7 * along.length * wall.length { continue }
            let distance = PlanMath.distance(middle, toSegment: side.0, side.1)
            if distance < 0.25, distance < (best?.distance ?? .infinity) { best = (index, distance) }
        }
        return best?.index
    }

    private static func outward(_ a: PlanPoint, _ b: PlanPoint, outline: [PlanPoint]) -> PlanPoint {
        let d = b - a, length = max(1e-9, d.length)
        let normal = PlanPoint(x: d.y / length, y: -d.x / length)
        return PlanMath.contains(outline, (a + b) * 0.5 + normal * 0.05) ? normal * -1 : normal
    }

    // MARK: Буквы

    private static let russian = ["А", "Б", "В", "Г", "Д", "Е", "Ж", "З", "И", "К", "Л", "М", "Н", "О", "П", "Р"]
    private static let latin = ["A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M", "N", "O", "P"]

    /// «А», «Б»… (на других языках — A, B); после шестнадцатой стены — номера.
    static func letter(_ index: Int, russian isRussian: Bool) -> String {
        let list = isRussian ? russian : latin
        return list.indices.contains(index) ? list[index] : "\(index + 1)"
    }

    // MARK: Подписи длин на макете

    /// Стены, у которых на повёрнутом макете пишем длину: дальние (они видны целиком), от длинных к коротким, не больше
    /// `limit`. Дальних нет (тонкая комната боком) — самые длинные из остальных.
    static func labelled(_ walls: [RoomWall], turn: Double, limit: Int = 2) -> [RoomWall] {
        let long = walls.filter { !$0.isShort }.sorted { $0.length == $1.length ? $0.index < $1.index : $0.length > $1.length }
        let back = long.filter { $0.isBack(turn: turn) }
        return Array((back.isEmpty ? long : back).prefix(max(0, limit)))
    }
}

// MARK: - Мебель на макете

/// Предмет на макете: коробка по полу и высоте. Из выбранного дизайна, а без него — то, что увидел скан.
struct RoomMaketItem: Identifiable, Equatable {
    let id: Int
    /// Вид модели: «sofa», «bed», «kitchen»…
    let model: String
    let name: String
    /// Углы основания в координатах плана.
    let corners: [PlanPoint]
    let bottom: Double
    let top: Double
    /// Ковёр: лежит, без высоты.
    var isFlat: Bool { top - bottom < 0.05 }
}

extension FloorPlan {
    /// Мебель комнаты для макета. Подвесное (светильники, зеркала, полотенцесушитель) не рисуем: на макете оно превращается
    /// в мусор на стенах.
    var maketItems: [RoomMaketItem] {
        let list = chosenProposal.map { $0.placed(in: self).furniture } ?? scannedFurniture
        return list.enumerated().compactMap { index, item -> RoomMaketItem? in
            guard !item.isMounted, item.width > 0.02, item.depth > 0.02 else { return nil }
            let bottom = max(0, item.bottom)
            let top = item.isFlat ? bottom + 0.02 : min(max(bottom + 0.1, ceilingHeight), bottom + max(0.1, item.estimatedHeight))
            return RoomMaketItem(id: index, model: item.model, name: item.name, corners: item.corners, bottom: bottom, top: top)
        }
    }

    /// Предметы скана как мебель. Предмет, который камера увидела дважды, — один раз.
    var scannedFurniture: [DesignFurniture] {
        var shown: [PlanObject] = []
        for object in objects {
            let reach = max(0.25, min(object.width, object.depth) * 0.5)
            if shown.contains(where: { $0.name == object.name && $0.center.distance(to: object.center) < reach }) { continue }
            shown.append(object)
        }
        return shown.map { object in
            let kind = FixtureModel.scanned(object.name)
            return DesignFurniture(name: object.name, kind: kind, x: object.center.x, y: object.center.y, width: max(0.2, object.width),
                                   depth: max(0.2, object.depth), rotation: object.rotation * 180 / .pi,
                                   height: object.height ?? (kind == "storage" ? 0.9 : nil))
        }
    }
}

// MARK: - Подпись внутри комнаты

extension FloorPlan {
    /// Сколько места в комнате под подпись по центру точки, м: ширина, которая помещается внутри контура на всей высоте
    /// строки. Имя пишем на плане, только если оно влезает целиком; иначе — один номер.
    func roomForLabel(at point: PlanPoint, height: Double) -> Double {
        let outline = self.outline
        guard outline.count >= 3, PlanMath.contains(outline, point) else { return 0 }
        var half = Double.infinity
        for y in [point.y - height / 2, point.y, point.y + height / 2] {
            // Где строка пересекает стены: ближайшая слева и справа.
            var left = -Double.infinity, right = Double.infinity
            for i in outline.indices {
                let a = outline[i], b = outline[(i + 1) % outline.count]
                guard (a.y > y) != (b.y > y) else { continue }
                let x = a.x + (y - a.y) / (b.y - a.y) * (b.x - a.x)
                if x <= point.x { left = max(left, x) } else { right = min(right, x) }
            }
            guard left.isFinite, right.isFinite, PlanMath.contains(outline, PlanPoint(x: point.x, y: y)) else { return 0 }
            half = min(half, point.x - left, right - point.x)
        }
        return max(0, half * 2)
    }
}
