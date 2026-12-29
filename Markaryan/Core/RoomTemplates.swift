import Foundation

// MARK: - Готовые комнаты (как в планировщиках): размеры, дверь и окно, мебель по местам, отделка стен и пола.
// Открываются как свой проект — дальше всё как обычно: двигать мебель, менять отделку, 3D, прогулка, смета.
// Комната строится как «по размерам»: дверь — посередине левой стены (x = 0), окно — посередине верхней (y = 0).
// Мебель: x, y — центр предмета, м; поворот по часовой: 0 — спиной к верхней стене, 90 — к правой,
// 180 — к нижней, 270 — к левой.

struct RoomTemplate: Identifiable {
    struct Item {
        let name: String
        let kind: String
        let x: Double
        let y: Double
        let width: Double
        let depth: Double
        var rotation: Double = 0
        var material: String? = nil
        var color: String? = nil
    }

    let id: String
    let title: String
    let group: String
    let width: Double
    let depth: Double
    var window = true
    /// Середина двери на левой стене (y, м); nil — посередине стены.
    var doorY: Double? = nil
    let style: String
    let purpose: String
    let palette: [String]
    /// Стены: цвет и отделка из `WallFinishCatalog` (nil — покраска).
    let wallHex: String
    var wallPattern: String? = nil
    let wallName: String
    let wallEnglish: String
    /// Пол: образец из «Отделки» (`FinishNames.floors`).
    let floor: String
    let floorName: String
    let items: [Item]

    var area: Double { width * depth }

    static let groups = ["Спальни", "Гостиные", "Кухни", "Ванные", "Другие"]

    /// План с концепцией, готовый к сохранению. nil — размеры вне допустимых.
    func make(floorHex: String, floorEnglish: String) -> FloorPlan? {
        guard var plan = FloorPlanBuilder.manual(name: title, width: width, depth: depth, window: window) else { return nil }
        // Комната, вытянутая вглубь, ложится на план боком: дверь и мебель поворачиваются вместе с ней.
        let pose = plan.placement ?? .identity, turn = (pose.rotation * 180 / .pi).rounded()
        if let doorY, let index = plan.segments.firstIndex(where: { $0.kind == .door }) {
            plan.segments[index].start = pose.unapply(PlanPoint(x: 0, y: doorY + 0.4))
            plan.segments[index].end = pose.unapply(PlanPoint(x: 0, y: doorY - 0.4))
        }
        let furniture: [[String: Any]] = items.map { item in
            let spot = pose.unapply(PlanPoint(x: item.x, y: item.y)), angle = (item.rotation - turn + 360).truncatingRemainder(dividingBy: 360)
            var entry: [String: Any] = ["name": item.name, "kind": item.kind, "x": spot.x, "y": spot.y,
                                        "width": item.width, "depth": item.depth, "rotation": angle]
            if let material = item.material { entry["material"] = material }
            if let color = item.color { entry["color"] = color }
            return entry
        }
        var walls: [String: Any] = ["material": wallName, "color": wallHex, "english": wallEnglish]
        if let wallPattern { walls["pattern"] = wallPattern }
        let json: [String: Any] = [
            "title": title, "style": style, "roomPurpose": purpose, "palette": palette,
            "summary": "Готовая комната: мебель расставлена с проходами, отделку и предметы можно менять.",
            "walls": walls,
            "floor": ["material": floorName, "color": floorHex, "english": floorEnglish],
            "ceiling": ["material": "Потолок: белый", "color": "#F6F5F2", "english": "smooth matte white ceiling"],
            "furniture": furniture,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: json),
              let proposal = try? JSONDecoder().decode(DesignProposal.self, from: data) else { return plan }
        plan.proposals = [proposal]
        return plan
    }
}

// MARK: Свой размер

extension RoomTemplate {
    /// До какого размера комнату тянем: дальше это уже другая комната.
    static let widths = 0.8...1.6

    /// Та же комната своего размера. Что стояло у стены, у стены и остаётся; стулья идут со столом, тумбы — с кроватью; остальное
    /// раздвигается вместе со стенами. Размеры самой мебели не меняются.
    func resized(width newWidth: Double, depth newDepth: Double) -> RoomTemplate {
        guard abs(newWidth - width) > 0.001 || abs(newDepth - depth) > 0.001 else { return self }
        /// Половины предмета вдоль осей комнаты: на четверть оборота ширина и глубина меняются местами.
        func half(_ item: Item) -> (x: Double, y: Double) {
            let turned = abs(Int((item.rotation / 90).rounded()) % 2) == 1
            return turned ? (item.depth / 2, item.width / 2) : (item.width / 2, item.depth / 2)
        }
        func place(_ center: Double, _ half: Double, _ old: Double, _ new: Double) -> Double {
            let near = center - half, far = old - center - half
            if near < 0.3, near <= far { return max(half, center) }
            if far < 0.3 { return new - max(half, old - center) }
            return center * new / old
        }
        var spots = items.map { item in
            let h = half(item)
            return (x: place(item.x, h.x, width, newWidth), y: place(item.y, h.y, depth, newDepth))
        }
        let leaders: Set<String> = ["bed", "sofa", "table", "desk"]
        for (index, item) in items.enumerated() {
            let follows = item.kind == "chair" || item.kind == "pendant" || item.name.contains("Тумба прикроватная") || item.name.contains("Журнальный стол")
            guard follows else { continue }
            let lead = items.indices.filter { $0 != index && leaders.contains(items[$0].kind) && !items[$0].name.contains("Журнальный стол") }
                .map { (at: $0, far: hypot(items[$0].x - item.x, items[$0].y - item.y)) }.min { $0.far < $1.far }
            // Стул у окна сам по себе: идёт со столом только то, что стоит рядом с ним.
            guard let lead, lead.far < 1.75 else { continue }
            spots[index] = (item.x + spots[lead.at].x - items[lead.at].x, item.y + spots[lead.at].y - items[lead.at].y)
        }
        let moved = zip(items, spots).map { item, spot in
            Item(name: item.name, kind: item.kind, x: spot.x, y: spot.y, width: item.width, depth: item.depth, rotation: item.rotation, material: item.material, color: item.color)
        }
        // В названии образца — его размеры: у своей комнаты они другие.
        return RoomTemplate(id: id, title: purpose, group: group, width: newWidth, depth: newDepth, window: window, doorY: doorY.map { $0 * newDepth / depth }, style: style,
                            purpose: purpose, palette: palette, wallHex: wallHex, wallPattern: wallPattern, wallName: wallName, wallEnglish: wallEnglish,
                            floor: floor, floorName: floorName, items: moved)
    }

    /// Мебель встала с проходами и не мешает двери.
    var isRoomy: Bool {
        guard let plan = make(floorHex: "#9B7B5E", floorEnglish: ""), let design = plan.proposals.first else { return false }
        return LayoutCheck.issues(plan: plan, furniture: design.furniture).isEmpty
    }
}

enum RoomTemplates {
    private typealias I = RoomTemplate.Item

    static let all: [RoomTemplate] = [
        // Спальни
        RoomTemplate(id: "bedroom-scandi", title: "Спальня 3,6 × 3,2", group: "Спальни", width: 3.6, depth: 3.2,
                     style: "Скандинавский", purpose: "Спальня", palette: ["#F2EEE6", "#C9B79C", "#7A8C7E", "#C8644E"],
                     wallHex: "#F2EEE6", wallName: "Краска: тёплый белый", wallEnglish: "smooth matte warm white painted walls",
                     floor: "oak-light", floorName: "Дуб светлый", items: [
                        I(name: "Кровать 160 × 200", kind: "bed", x: 2.6, y: 1.6, width: 1.6, depth: 2.0, rotation: 90, material: "fabric", color: "#D9CBB4"),
                        I(name: "Тумба прикроватная", kind: "storage", x: 3.38, y: 0.55, width: 0.45, depth: 0.4, rotation: 90, material: "oak"),
                        I(name: "Тумба прикроватная", kind: "storage", x: 3.38, y: 2.65, width: 0.45, depth: 0.4, rotation: 90, material: "oak"),
                        I(name: "Шкаф", kind: "storage", x: 0.9, y: 2.9, width: 1.2, depth: 0.6, rotation: 180, material: "white-gloss"),
                        I(name: "Кресло", kind: "chair", x: 0.85, y: 0.6, width: 0.75, depth: 0.75, rotation: 0, material: "velvet", color: "#9AA59A"),
                        I(name: "Торшер", kind: "floorlamp", x: 0.25, y: 0.25, width: 0.35, depth: 0.35),
                     ]),
        RoomTemplate(id: "bedroom-wardrobe", title: "Спальня 4,2 × 3,8 с гардеробом", group: "Спальни", width: 4.2, depth: 3.8,
                     style: "Современная классика", purpose: "Спальня", palette: ["#E9E1D3", "#B89C7D", "#3E5468", "#C8A15A"],
                     wallHex: "#E9E1D3", wallPattern: "wallpaper-diamond", wallName: "Обои с ромбом", wallEnglish: "geometric diamond-pattern wallpaper",
                     floor: "oak", floorName: "Дуб натуральный", items: [
                        I(name: "Кровать 180 × 200", kind: "bed", x: 3.2, y: 1.9, width: 1.8, depth: 2.0, rotation: 90, material: "velvet", color: "#3E5468"),
                        I(name: "Тумба прикроватная", kind: "storage", x: 3.98, y: 0.7, width: 0.45, depth: 0.4, rotation: 90, material: "walnut"),
                        I(name: "Тумба прикроватная", kind: "storage", x: 3.98, y: 3.1, width: 0.45, depth: 0.4, rotation: 90, material: "walnut"),
                        I(name: "Гардероб", kind: "storage", x: 1.1, y: 3.5, width: 2.0, depth: 0.6, rotation: 180, material: "white-gloss"),
                        I(name: "Комод", kind: "storage", x: 0.75, y: 0.23, width: 1.2, depth: 0.45, rotation: 0, material: "walnut"),
                        I(name: "Кресло", kind: "chair", x: 2.2, y: 0.55, width: 0.75, depth: 0.75, rotation: 0, material: "leather"),
                        I(name: "Торшер", kind: "floorlamp", x: 2.85, y: 0.25, width: 0.35, depth: 0.35),
                     ]),
        RoomTemplate(id: "kids-room", title: "Детская 3,5 × 3", group: "Спальни", width: 3.5, depth: 3.0,
                     style: "Скандинавский", purpose: "Детская", palette: ["#F2EEE6", "#B9C9D2", "#E2B66A", "#7A8C7E"],
                     wallHex: "#C9D3C0", wallPattern: "wallpaper-leaves", wallName: "Обои с листьями", wallEnglish: "botanical leaf-pattern wallpaper in soft sage",
                     floor: "oak-light", floorName: "Дуб светлый", items: [
                        I(name: "Кровать 90 × 200", kind: "bed", x: 2.5, y: 2.4, width: 0.9, depth: 2.0, rotation: 90, material: "oak"),
                        I(name: "Письменный стол", kind: "desk", x: 1.75, y: 0.3, width: 1.2, depth: 0.6, rotation: 0, material: "white-gloss"),
                        I(name: "Стул", kind: "chair", x: 1.75, y: 0.88, width: 0.45, depth: 0.45, rotation: 180, material: "fabric", color: "#E2B66A"),
                        I(name: "Шкаф", kind: "storage", x: 0.85, y: 2.7, width: 1.2, depth: 0.6, rotation: 180, material: "white-gloss"),
                        I(name: "Стеллаж", kind: "storage", x: 3.32, y: 0.6, width: 0.8, depth: 0.35, rotation: 90, material: "oak"),
                     ]),
        RoomTemplate(id: "bedroom-office", title: "Спальня с рабочим местом 3,8 × 3,2", group: "Спальни", width: 3.8, depth: 3.2,
                     style: "Минимализм", purpose: "Спальня", palette: ["#EDE8E0", "#A88B6F", "#5B6B73", "#C8644E"],
                     wallHex: "#EDE8E0", wallName: "Краска: слоновая кость", wallEnglish: "smooth matte ivory painted walls",
                     floor: "oak", floorName: "Дуб натуральный", items: [
                        I(name: "Кровать 160 × 200", kind: "bed", x: 2.8, y: 2.2, width: 1.6, depth: 2.0, rotation: 90, material: "fabric", color: "#5B6B73"),
                        I(name: "Тумба прикроватная", kind: "storage", x: 3.58, y: 1.15, width: 0.45, depth: 0.4, rotation: 90, material: "oak"),
                        I(name: "Письменный стол", kind: "desk", x: 1.9, y: 0.3, width: 1.2, depth: 0.6, rotation: 0, material: "oak"),
                        I(name: "Рабочее кресло", kind: "chair", x: 1.9, y: 0.88, width: 0.55, depth: 0.55, rotation: 180, material: "leather", color: "#2F2F2F"),
                        I(name: "Шкаф", kind: "storage", x: 1.1, y: 2.9, width: 1.2, depth: 0.6, rotation: 180, material: "white-gloss"),
                     ]),
        // Гостиные
        RoomTemplate(id: "living-large", title: "Гостиная 5 × 4", group: "Гостиные", width: 5.0, depth: 4.0,
                     style: "Современная классика", purpose: "Гостиная", palette: ["#EDE8E0", "#B89A7A", "#2F6F6A", "#C8A15A"],
                     wallHex: "#DDD0BC", wallName: "Краска: бежевый лён", wallEnglish: "smooth matte linen beige painted walls",
                     floor: "oak", floorName: "Дуб натуральный", items: [
                        I(name: "Диван", kind: "sofa", x: 1.9, y: 2.0, width: 2.6, depth: 1.0, rotation: 270, material: "velvet", color: "#2F6F6A"),
                        I(name: "Журнальный стол", kind: "table", x: 3.0, y: 2.0, width: 1.1, depth: 0.6, rotation: 270, material: "marble"),
                        I(name: "ТВ‑тумба с телевизором", kind: "tv", x: 4.77, y: 2.0, width: 1.8, depth: 0.45, rotation: 90, material: "walnut"),
                        I(name: "Кресло", kind: "chair", x: 3.0, y: 0.75, width: 0.85, depth: 0.85, rotation: 0, material: "leather"),
                        I(name: "Кресло", kind: "chair", x: 3.0, y: 3.25, width: 0.85, depth: 0.85, rotation: 180, material: "leather"),
                        I(name: "Торшер", kind: "floorlamp", x: 1.0, y: 0.35, width: 0.35, depth: 0.35),
                        I(name: "Растение", kind: "plant", x: 4.7, y: 0.35, width: 0.5, depth: 0.5),
                     ]),
        RoomTemplate(id: "living-compact", title: "Гостиная 4 × 3,5", group: "Гостиные", width: 4.0, depth: 3.5,
                     style: "Скандинавский", purpose: "Гостиная", palette: ["#F2EEE6", "#C9BFB2", "#4E6A82", "#C8644E"],
                     wallHex: "#F2EEE6", wallName: "Краска: тёплый белый", wallEnglish: "smooth matte warm white painted walls",
                     floor: "oak-light", floorName: "Дуб светлый", items: [
                        I(name: "Диван", kind: "sofa", x: 1.5, y: 1.75, width: 2.2, depth: 0.95, rotation: 270, material: "fabric", color: "#C9BFB2"),
                        I(name: "Журнальный стол", kind: "table", x: 2.55, y: 1.75, width: 1.0, depth: 0.55, rotation: 270, material: "oak"),
                        I(name: "ТВ‑тумба с телевизором", kind: "tv", x: 3.77, y: 1.75, width: 1.6, depth: 0.45, rotation: 90, material: "white-gloss"),
                        I(name: "Торшер", kind: "floorlamp", x: 1.1, y: 0.35, width: 0.35, depth: 0.35),
                        I(name: "Растение", kind: "plant", x: 3.7, y: 0.35, width: 0.5, depth: 0.5),
                     ]),
        RoomTemplate(id: "loft-studio", title: "Студия‑лофт 6,5 × 4,2", group: "Гостиные", width: 6.5, depth: 4.2,
                     style: "Лофт", purpose: "Студия", palette: ["#9C4E36", "#3D3F42", "#B08A62", "#E2B66A"],
                     wallHex: "#9C4E36", wallPattern: "brick-red", wallName: "Кирпич красный", wallEnglish: "exposed red brick walls with light mortar joints",
                     floor: "loft", floorName: "Массив лофт", items: [
                        I(name: "Кухня", kind: "kitchen", x: 6.2, y: 1.2, width: 2.4, depth: 0.6, rotation: 90, material: "metal-black"),
                        I(name: "Холодильник", kind: "appliance", x: 6.17, y: 2.75, width: 0.6, depth: 0.65, rotation: 90),
                        I(name: "Обеденный стол", kind: "table", x: 4.4, y: 1.2, width: 0.8, depth: 0.8, rotation: 0, material: "oak"),
                        I(name: "Стул", kind: "chair", x: 4.4, y: 0.55, width: 0.45, depth: 0.45, rotation: 0, material: "metal-black"),
                        I(name: "Стул", kind: "chair", x: 4.4, y: 1.85, width: 0.45, depth: 0.45, rotation: 180, material: "metal-black"),
                        I(name: "Кровать 160 × 200", kind: "bed", x: 1.75, y: 1.0, width: 1.6, depth: 2.0, rotation: 0, material: "fabric", color: "#3D3F42"),
                        I(name: "Диван", kind: "sofa", x: 2.6, y: 3.75, width: 2.0, depth: 0.9, rotation: 180, material: "leather"),
                        I(name: "Журнальный стол", kind: "table", x: 2.6, y: 3.0, width: 0.9, depth: 0.5, rotation: 0, material: "metal-black"),
                        I(name: "Шкаф", kind: "storage", x: 4.6, y: 3.9, width: 1.2, depth: 0.6, rotation: 180, material: "oak"),
                        I(name: "Растение", kind: "plant", x: 0.35, y: 3.85, width: 0.5, depth: 0.5),
                     ]),
        // Кухни
        RoomTemplate(id: "kitchen-window", title: "Кухня 3,6 × 3 со столом у окна", group: "Кухни", width: 3.6, depth: 3.0,
                     style: "Современный", purpose: "Кухня", palette: ["#F4F2EE", "#3A3F44", "#B08A62", "#C8644E"],
                     wallHex: "#F4F2EE", wallPattern: "tile-metro", wallName: "Плитка «кабанчик»", wallEnglish: "glossy white subway wall tiles",
                     floor: "tile-checker", floorName: "Шахматка", items: [
                        I(name: "Кухня", kind: "kitchen", x: 3.28, y: 1.2, width: 2.4, depth: 0.65, rotation: 90, material: "white-gloss"),
                        I(name: "Холодильник", kind: "appliance", x: 3.27, y: 2.7, width: 0.6, depth: 0.65, rotation: 90),
                        I(name: "Обеденный стол", kind: "table", x: 1.45, y: 0.45, width: 1.1, depth: 0.7, rotation: 0, material: "oak"),
                        I(name: "Стул", kind: "chair", x: 1.15, y: 1.05, width: 0.45, depth: 0.45, rotation: 180, material: "oak"),
                        I(name: "Стул", kind: "chair", x: 1.75, y: 1.05, width: 0.45, depth: 0.45, rotation: 180, material: "oak"),
                        I(name: "Стул", kind: "chair", x: 0.6, y: 0.45, width: 0.45, depth: 0.45, rotation: 270, material: "oak"),
                        I(name: "Подвесной светильник", kind: "pendant", x: 1.45, y: 0.45, width: 0.4, depth: 0.4),
                     ]),
        RoomTemplate(id: "kitchen-living", title: "Кухня‑гостиная 6 × 4", group: "Кухни", width: 6.0, depth: 4.0,
                     style: "Минимализм", purpose: "Кухня-гостиная", palette: ["#EDE8E0", "#3A3F44", "#B89A7A", "#2F6F6A"],
                     wallHex: "#EDE8E0", wallName: "Краска: слоновая кость", wallEnglish: "smooth matte ivory painted walls",
                     floor: "oak", floorName: "Дуб натуральный", items: [
                        I(name: "Кухня", kind: "kitchen", x: 5.67, y: 1.5, width: 3.0, depth: 0.65, rotation: 90, material: "metal-black"),
                        I(name: "Холодильник", kind: "appliance", x: 5.67, y: 3.3, width: 0.6, depth: 0.65, rotation: 90),
                        I(name: "Остров", kind: "table", x: 3.9, y: 1.5, width: 1.8, depth: 0.9, rotation: 90, material: "marble"),
                        I(name: "Барный стул", kind: "chair", x: 3.2, y: 0.95, width: 0.4, depth: 0.4, rotation: 270, material: "brass"),
                        I(name: "Барный стул", kind: "chair", x: 3.2, y: 1.5, width: 0.4, depth: 0.4, rotation: 270, material: "brass"),
                        I(name: "Барный стул", kind: "chair", x: 3.2, y: 2.05, width: 0.4, depth: 0.4, rotation: 270, material: "brass"),
                        I(name: "Диван", kind: "sofa", x: 1.7, y: 3.5, width: 2.4, depth: 1.0, rotation: 180, material: "velvet", color: "#2F6F6A"),
                        I(name: "Журнальный стол", kind: "table", x: 1.7, y: 2.55, width: 1.0, depth: 0.55, rotation: 0, material: "oak"),
                        I(name: "ТВ‑тумба с телевизором", kind: "tv", x: 1.2, y: 0.23, width: 1.8, depth: 0.45, rotation: 0, material: "walnut"),
                        I(name: "Торшер", kind: "floorlamp", x: 0.3, y: 3.7, width: 0.35, depth: 0.35),
                     ]),
        RoomTemplate(id: "dining", title: "Столовая 4 × 3,2", group: "Кухни", width: 4.0, depth: 3.2,
                     style: "Неоклассика", purpose: "Столовая", palette: ["#DCD3C4", "#6E4E36", "#C8A15A", "#3E5246"],
                     wallHex: "#DCD3C4", wallPattern: "wallpaper-stripe", wallName: "Обои в полоску", wallEnglish: "vertical pinstripe wallpaper",
                     floor: "walnut", floorName: "Орех", items: [
                        I(name: "Обеденный стол", kind: "table", x: 1.9, y: 1.7, width: 1.8, depth: 0.9, rotation: 0, material: "walnut"),
                        I(name: "Стул", kind: "chair", x: 1.3, y: 0.95, width: 0.45, depth: 0.45, rotation: 0, material: "velvet", color: "#3E5246"),
                        I(name: "Стул", kind: "chair", x: 1.9, y: 0.95, width: 0.45, depth: 0.45, rotation: 0, material: "velvet", color: "#3E5246"),
                        I(name: "Стул", kind: "chair", x: 2.5, y: 0.95, width: 0.45, depth: 0.45, rotation: 0, material: "velvet", color: "#3E5246"),
                        I(name: "Стул", kind: "chair", x: 1.3, y: 2.45, width: 0.45, depth: 0.45, rotation: 180, material: "velvet", color: "#3E5246"),
                        I(name: "Стул", kind: "chair", x: 1.9, y: 2.45, width: 0.45, depth: 0.45, rotation: 180, material: "velvet", color: "#3E5246"),
                        I(name: "Стул", kind: "chair", x: 2.5, y: 2.45, width: 0.45, depth: 0.45, rotation: 180, material: "velvet", color: "#3E5246"),
                        I(name: "Буфет", kind: "storage", x: 3.77, y: 1.6, width: 1.6, depth: 0.45, rotation: 90, material: "walnut"),
                        I(name: "Люстра", kind: "pendant", x: 1.9, y: 1.7, width: 0.6, depth: 0.6),
                     ]),
        // Ванные
        RoomTemplate(id: "bathroom-tub", title: "Ванная 2,8 × 2", group: "Ванные", width: 2.8, depth: 2.0, window: false,
                     style: "Современный", purpose: "Ванная", palette: ["#F4F2EE", "#3A3F44", "#B08A62", "#ECEAE6"],
                     wallHex: "#F4F2EE", wallPattern: "tile-metro", wallName: "Плитка «кабанчик»", wallEnglish: "glossy white subway wall tiles",
                     floor: "tile-white", floorName: "Белая плитка", items: [
                        I(name: "Ванна", kind: "bathtub", x: 1.95, y: 0.38, width: 1.7, depth: 0.75, rotation: 0),
                        I(name: "Унитаз", kind: "toilet", x: 2.47, y: 1.6, width: 0.4, depth: 0.65, rotation: 90),
                        I(name: "Раковина с тумбой", kind: "sink", x: 1.0, y: 1.77, width: 0.6, depth: 0.45, rotation: 180, material: "oak"),
                        I(name: "Зеркало", kind: "mirror", x: 1.0, y: 1.98, width: 0.6, depth: 0.04, rotation: 180),
                        I(name: "Полотенцесушитель", kind: "towel", x: 2.76, y: 1.0, width: 0.5, depth: 0.08, rotation: 90),
                     ]),
        RoomTemplate(id: "shower-room", title: "Санузел с душем 2,4 × 2", group: "Ванные", width: 2.4, depth: 2.0, window: false, doorY: 1.45,
                     style: "Минимализм", purpose: "Санузел", palette: ["#ECEAE6", "#3D3F42", "#C8C2B8", "#C8A15A"],
                     wallHex: "#ECEAE6", wallPattern: "tile-marble", wallName: "Керамогранит под мрамор", wallEnglish: "large-format marble-look porcelain wall slabs",
                     floor: "microcement", floorName: "Микроцемент", items: [
                        I(name: "Душ", kind: "shower", x: 0.45, y: 0.45, width: 0.9, depth: 0.9, rotation: 0),
                        I(name: "Унитаз", kind: "toilet", x: 1.8, y: 0.33, width: 0.4, depth: 0.65, rotation: 0),
                        I(name: "Раковина", kind: "sink", x: 2.17, y: 1.55, width: 0.5, depth: 0.45, rotation: 90, material: "marble"),
                        I(name: "Зеркало", kind: "mirror", x: 2.38, y: 1.55, width: 0.5, depth: 0.04, rotation: 90),
                     ]),
        // Другие
        RoomTemplate(id: "office", title: "Кабинет 3,2 × 2,8", group: "Другие", width: 3.2, depth: 2.8,
                     style: "Современная классика", purpose: "Кабинет", palette: ["#6E4E36", "#EDE3D1", "#3E5246", "#C8A15A"],
                     wallHex: "#6E4E36", wallPattern: "panel-walnut", wallName: "Рейки орех", wallEnglish: "vertical walnut slat wall panels",
                     floor: "walnut", floorName: "Орех", items: [
                        I(name: "Письменный стол", kind: "desk", x: 1.6, y: 0.35, width: 1.6, depth: 0.7, rotation: 0, material: "walnut"),
                        I(name: "Рабочее кресло", kind: "chair", x: 1.6, y: 1.0, width: 0.6, depth: 0.6, rotation: 180, material: "leather", color: "#2F2F2F"),
                        I(name: "Книжный стеллаж", kind: "storage", x: 3.02, y: 1.4, width: 1.6, depth: 0.35, rotation: 90, material: "walnut"),
                        I(name: "Кресло", kind: "chair", x: 1.0, y: 2.35, width: 0.8, depth: 0.8, rotation: 180, material: "leather"),
                        I(name: "Торшер", kind: "floorlamp", x: 0.35, y: 2.45, width: 0.35, depth: 0.35),
                     ]),
        RoomTemplate(id: "hallway", title: "Прихожая 3 × 1,8", group: "Другие", width: 3.0, depth: 1.8, window: false,
                     style: "Минимализм", purpose: "Прихожая", palette: ["#F2EEE6", "#B08A62", "#3D3F42", "#C8644E"],
                     wallHex: "#F2EEE6", wallName: "Краска: тёплый белый", wallEnglish: "smooth matte warm white painted walls",
                     floor: "tile-white", floorName: "Белая плитка", items: [
                        I(name: "Шкаф‑купе", kind: "storage", x: 1.95, y: 0.3, width: 1.8, depth: 0.6, rotation: 0, material: "white-gloss"),
                        I(name: "Банкетка", kind: "storage", x: 1.6, y: 1.6, width: 1.0, depth: 0.4, rotation: 180, material: "oak"),
                        I(name: "Обувница", kind: "storage", x: 2.5, y: 1.65, width: 0.8, depth: 0.3, rotation: 180, material: "oak"),
                        I(name: "Зеркало", kind: "mirror", x: 2.97, y: 1.15, width: 0.6, depth: 0.04, rotation: 90),
                     ]),
        RoomTemplate(id: "wardrobe-room", title: "Гардеробная 2,4 × 2", group: "Другие", width: 2.4, depth: 2.0, window: false,
                     style: "Минимализм", purpose: "Гардеробная", palette: ["#F2EEE6", "#B08A62", "#3D3F42", "#C8A15A"],
                     wallHex: "#EDE8E0", wallName: "Краска: слоновая кость", wallEnglish: "smooth matte ivory painted walls",
                     floor: "oak-light", floorName: "Дуб светлый", items: [
                        I(name: "Стеллаж для одежды", kind: "storage", x: 1.2, y: 0.3, width: 2.4, depth: 0.6, rotation: 0, material: "oak"),
                        I(name: "Шкаф с ящиками", kind: "storage", x: 1.65, y: 1.7, width: 1.5, depth: 0.6, rotation: 180, material: "oak"),
                        I(name: "Зеркало", kind: "mirror", x: 2.38, y: 1.0, width: 0.5, depth: 0.04, rotation: 90),
                     ]),
        RoomTemplate(id: "balcony", title: "Лоджия 3,2 × 1,2", group: "Другие", width: 3.2, depth: 1.2,
                     style: "Скандинавский", purpose: "Лоджия", palette: ["#EDEAE4", "#B08A62", "#7A8C7E", "#E2B66A"],
                     wallHex: "#EDEAE4", wallPattern: "brick-white", wallName: "Кирпич белёный", wallEnglish: "white painted brick walls",
                     floor: "tile-checker", floorName: "Шахматка", items: [
                        I(name: "Столик", kind: "table", x: 1.9, y: 0.7, width: 0.6, depth: 0.6, rotation: 0, material: "oak"),
                        I(name: "Кресло", kind: "chair", x: 1.3, y: 0.7, width: 0.55, depth: 0.55, rotation: 270, material: "fabric", color: "#7A8C7E"),
                        I(name: "Кресло", kind: "chair", x: 2.5, y: 0.7, width: 0.55, depth: 0.55, rotation: 90, material: "fabric", color: "#7A8C7E"),
                        I(name: "Растение", kind: "plant", x: 2.98, y: 0.25, width: 0.4, depth: 0.4),
                     ]),
    ]
}
