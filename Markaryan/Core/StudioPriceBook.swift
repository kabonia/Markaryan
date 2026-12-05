import Foundation

// MARK: - Живая смета студии: ориентир по средним ценам, без сети (STUDIO_PLAN.md §2.9, §3.6.9)
// Чистый Foundation: проверяется тестами на Linux (Tests/Studio). Строки — русские ключи, `.tr` вызывают экраны.

enum StudioPriceBook {
    struct Price: Equatable {
        var material: Double
        var labor: Double
        var total: Double { material + labor }
    }

    /// Цена своего материала пола (₽/м²) по ключу «user-…»; задаёт приложение (UserMaterialFiles), в тестах — nil.
    static var userFloorPrice: ((String) -> Double?)? = nil

    static let ceiling = Price(material: 300, labor: 500)
    static let skirting = Price(material: 350, labor: 250)

    /// Пол, ₽ за м².
    static func floor(_ id: String?) -> Price {
        guard let id, !id.isEmpty else { return Price(material: 2_500, labor: 1_000) }
        switch id {
        case "oak-light": return Price(material: 3_200, labor: 900)
        case "oak": return Price(material: 3_600, labor: 900)
        case "walnut": return Price(material: 4_800, labor: 1_000)
        case "aged": return Price(material: 4_200, labor: 1_000)
        case "loft": return Price(material: 5_500, labor: 1_100)
        case "marble": return Price(material: 3_800, labor: 1_600)
        case "microcement": return Price(material: 2_900, labor: 2_400)
        case "concrete": return Price(material: 1_800, labor: 1_400)
        case "tile-white": return Price(material: 1_600, labor: 1_500)
        case "tile-checker": return Price(material: 1_900, labor: 1_600)
        case "tile-azulejo": return Price(material: 2_600, labor: 1_700)
        default:
            if id.hasPrefix("user-") {
                if let price = userFloorPrice?(id), price > 0 { return Price(material: price, labor: 1_200) }
                return Price(material: 2_500, labor: 1_200)
            }
            return Price(material: 2_500, labor: 1_000)
        }
    }

    /// Стены (чистая площадь), ₽ за м²; nil или "" — покраска.
    static func walls(pattern: String?) -> Price {
        guard let pattern, !pattern.isEmpty else { return Price(material: 350, labor: 450) }
        if pattern.hasPrefix("wallpaper") { return Price(material: 650, labor: 450) }
        if pattern.hasPrefix("brick") { return Price(material: 2_400, labor: 1_600) }
        if pattern.hasPrefix("stone") { return Price(material: 3_000, labor: 2_000) }
        switch pattern {
        case "tile-metro": return Price(material: 1_900, labor: 1_800)
        case "tile-square": return Price(material: 1_400, labor: 1_600)
        case "tile-marble": return Price(material: 3_200, labor: 2_200)
        case "panel-oak": return Price(material: 4_500, labor: 1_500)
        case "panel-walnut": return Price(material: 5_200, labor: 1_500)
        default: return Price(material: 600, labor: 500)
        }
    }

    /// Вид мебели для цены: kind каталога, светильники — "light".
    static func priceKind(_ item: DesignFurniture) -> String {
        if ["pendant", "floorlamp", "sconce", "hiddenlight"].contains(item.model) || ["floorlamp", "pendant", "sconce"].contains(item.kind) { return "light" }
        return item.kind
    }

    /// Предмет, ₽ (до сотен); своя 3D‑модель из файла — 0 (цены нет).
    static func furniture(_ item: DesignFurniture) -> Double {
        if item.asset != nil { return 0 }
        let kind = priceKind(item)
        let base: Double
        var reference: (Double, Double)? = nil
        switch kind {
        case "sofa": base = 54_900; reference = (2.2, 0.95)
        case "bed": base = 45_000; reference = (1.6, 2.0)
        case "table": base = 18_000; reference = (1.2, 0.8)
        case "chair": base = 6_500
        case "storage": base = 24_000; reference = (1.0, 0.45)
        case "desk": base = 14_000
        case "tv": base = 39_000
        case "kitchen": return ((28_000 * max(0.6, item.width)) / 100).rounded() * 100
        case "appliance": base = 35_000
        case "toilet": base = 18_000
        case "sink": base = 12_000
        case "shower": base = 32_000
        case "bathtub": base = 28_000
        case "washer": base = 32_000
        case "mirror": base = 6_000
        case "towel": base = 9_000
        case "boiler": base = 45_000
        case "light": base = 7_500
        case "decor": base = 3_500
        case "plant": base = 4_000
        case "stairs": base = 120_000
        default: base = 10_000
        }
        var price = base
        if let reference {
            let ratio = (item.width * item.depth) / max(0.01, reference.0 * reference.1)
            price = base * min(1.8, max(0.6, ratio))
        }
        return (price / 100).rounded() * 100
    }
}

struct StudioEstimate: Equatable {
    struct Line: Equatable, Identifiable {
        var id: String
        var roomID: UUID
        var room: String
        /// Ключи: "Полы", "Стены", "Потолок", "Плинтус", "Мебель" (`.tr` — в экранах).
        var group: String
        var title: String
        var quantity: Double
        /// "м²", "м", "шт."
        var unit: String
        var material: Double
        var labor: Double
        var furniture: Double
        var total: Double { material + labor + furniture }
    }

    var lines: [Line] = []
    var materials: Double { lines.reduce(0) { $0 + $1.material } }
    var works: Double { lines.reduce(0) { $0 + $1.labor } }
    var furniture: Double { lines.reduce(0) { $0 + $1.furniture } }
    var total: Double { materials + works + furniture }

    static let empty = StudioEstimate()

    /// Запас на подрезку: пол и стены +10 % материала.
    static let waste = 1.1

    static func make(_ rooms: [(plan: FloorPlan, proposal: DesignProposal?)]) -> StudioEstimate {
        var lines: [Line] = []
        for (plan, proposal) in rooms {
            guard let proposal else { continue }
            let s = RoomMaterials.surfaces(plan)
            let id = plan.id, name = plan.name
            let floor = StudioPriceBook.floor(proposal.floor.pattern.isEmpty ? nil : proposal.floor.pattern)
            lines.append(Line(id: "\(id)-floor", roomID: id, room: name, group: "Полы", title: proposal.floor.material.isEmpty ? "Пол" : proposal.floor.material,
                              quantity: s.floor, unit: "м²", material: s.floor * waste * floor.material, labor: s.floor * floor.labor, furniture: 0))
            let walls = StudioPriceBook.walls(pattern: proposal.walls.pattern)
            lines.append(Line(id: "\(id)-walls", roomID: id, room: name, group: "Стены", title: proposal.walls.material.isEmpty ? "Стены" : proposal.walls.material,
                              quantity: s.wallsNet, unit: "м²", material: s.wallsNet * waste * walls.material, labor: s.wallsNet * walls.labor, furniture: 0))
            let ceiling = StudioPriceBook.ceiling
            lines.append(Line(id: "\(id)-ceiling", roomID: id, room: name, group: "Потолок", title: proposal.ceiling.material.isEmpty ? "Потолок" : proposal.ceiling.material,
                              quantity: s.ceiling, unit: "м²", material: s.ceiling * ceiling.material, labor: s.ceiling * ceiling.labor, furniture: 0))
            let run = max(0, s.perimeter - s.doorsWidth)
            let skirting = StudioPriceBook.skirting
            lines.append(Line(id: "\(id)-skirting", roomID: id, room: name, group: "Плинтус", title: "Плинтус",
                              quantity: run, unit: "м", material: run * skirting.material, labor: run * skirting.labor, furniture: 0))
            for (index, item) in proposal.furniture.enumerated() {
                lines.append(Line(id: "\(id)-f\(index)", roomID: id, room: name, group: "Мебель", title: item.name,
                                  quantity: 1, unit: "шт.", material: 0, labor: 0, furniture: StudioPriceBook.furniture(item)))
            }
        }
        return StudioEstimate(lines: lines)
    }

    /// Суммы по комнатам — в порядке комнат.
    func byRoom() -> [(roomID: UUID, name: String, total: Double)] {
        var order: [UUID] = []
        var sums: [UUID: (String, Double)] = [:]
        for line in lines {
            if sums[line.roomID] == nil { order.append(line.roomID); sums[line.roomID] = (line.room, 0) }
            sums[line.roomID]?.1 += line.total
        }
        return order.compactMap { id in sums[id].map { (roomID: id, name: $0.0, total: $0.1) } }
    }

    /// Суммы по видам работ: полы, стены, потолок, плинтус, мебель.
    func byGroup() -> [(group: String, total: Double)] {
        ["Полы", "Стены", "Потолок", "Плинтус", "Мебель"].compactMap { group in
            let sum = lines.filter { $0.group == group }.reduce(0) { $0 + $1.total }
            return sum > 0 ? (group: group, total: sum) : nil
        }
    }
}

/// Куда поставить предмет по голосу: «у окна», «у двери», «у стены», «по центру».
enum StudioPlacement {
    static func place(_ item: DesignFurniture, near: String?, plan: FloorPlan, furniture: [DesignFurniture]) -> DesignFurniture {
        let fallback = FurnitureEditor.placeNew(item, plan: plan, furniture: furniture)
        let walls = PlanWalls.numbered(plan)
        var candidate: DesignFurniture?
        switch near {
        case "window":
            var best: (WallSide, WallSide.Opening)?
            for side in walls {
                for window in side.windows {
                    let width = window.to - window.from
                    if let current = best, current.1.to - current.1.from >= width { continue }
                    best = (side, window)
                }
            }
            if let (side, window) = best {
                var copy = item
                let center = side.point(window.middle, offset: item.depth / 2 + 0.05)
                copy.rotation = FurnitureEditor.normalized(side.itemRotation)
                copy.x = center.x
                copy.y = center.y
                candidate = FurnitureEditor.move(copy, to: center, walls: walls, snap: true)
            }
        case "door":
            if let side = walls.first(where: { !$0.doors.isEmpty }), let door = side.doors.first {
                let along = min(side.length - item.width / 2 - 0.05, door.to + item.width / 2 + 0.15)
                let center = side.point(max(item.width / 2, along), offset: item.depth / 2 + 0.05)
                var copy = item
                copy.rotation = FurnitureEditor.normalized(side.itemRotation)
                copy.x = center.x
                copy.y = center.y
                candidate = FurnitureEditor.move(copy, to: center, walls: walls, snap: true)
            }
        case "center":
            let b = plan.bounds
            var copy = item
            copy.x = (b.minX + b.maxX) / 2
            copy.y = (b.minY + b.maxY) / 2
            candidate = copy
        default:
            return fallback
        }
        guard let candidate else { return fallback }
        let issues = LayoutCheck.issues(plan: plan, furniture: furniture + [candidate])
        let index = furniture.count
        let blocked = issues.contains { ($0.kind == .overlap || $0.kind == .door || $0.kind == .outside) && $0.items.contains(index) }
        return blocked ? fallback : candidate
    }
}

/// Слово человека → запись каталога: «дуб» → "oak", «серый» → цвет из семейства.
enum StudioMatch {
    /// Цветовые слова → куски названий материалов.
    static let colourWords: [String: [String]] = [
        "сер": ["сер", "графит", "бетон", "микроцемент", "шёлк"],
        "бел": ["бел", "слонов", "мрамор"],
        "чёрн": ["чёрн", "графит", "шахмат"],
        "черн": ["чёрн", "графит", "шахмат"],
        "зелён": ["зелён", "шалфей"],
        "зелен": ["зелён", "шалфей"],
        "син": ["син", "голуб"],
        "голуб": ["голуб", "син"],
        "беж": ["беж", "лён", "грейдж", "слонов"],
        "тёмн": ["орех", "графит", "тёмно"],
        "темн": ["орех", "графит", "тёмно"],
        "светл": ["светл", "бел"],
        "дерев": ["дуб", "орех", "доск", "массив", "рейки"],
        "плитк": ["плитк", "кабанчик", "шахмат", "азулежу"],
    ]

    /// id лучшей записи: название содержит запрос (или наоборот), затем цветовые слова.
    static func best(_ query: String, in names: [(id: String, name: String)]) -> String? {
        let q = query.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return nil }
        let stem = q.count > 4 ? String(q.dropLast(q.count > 6 ? 2 : 1)) : q
        if let hit = names.first(where: { $0.name.lowercased().contains(stem) || q.contains($0.name.lowercased()) || $0.id.lowercased() == q }) { return hit.id }
        for (word, parts) in colourWords where q.contains(word) {
            if let hit = names.first(where: { entry in parts.contains { entry.name.lowercased().contains($0) } }) { return hit.id }
        }
        return nil
    }
}
