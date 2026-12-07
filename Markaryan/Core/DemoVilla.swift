import Foundation

// MARK: - «Дом в соснах»: встроенный пример всего приложения (прогулка, кино‑тур, фото‑тур, мебель, отделка, смета).
// Только Foundation — проверяется тестами на Linux (Tests/DemoVilla).
//
// Координаты — метры плана (x вправо = восток, y вниз = юг). Комнаты заданы по осям стен проекта (house_spec:
// plan.x = spec.x + 6.4, plan.y = 11 − spec.y), а контур каждой комнаты — внутренняя грань стены: на `inset` внутрь
// со всех сторон. Перегородка между комнатами выходит 12 см, наружные стены WallBody рисует наружу.
// Раскладка квартиры не поворачивает дом: самая длинная стена — горизонтальная, слева направо (верх гостиной,
// гостевой спальни и спальни, 7,08 м), а все прочие стены длиннее 6,9 м разбиты на части. Поэтому план, прогулка
// и кадры примера — «север вверху», и координаты раскладки = координаты здесь − (0,06; 0,06).

enum DemoVilla {
    static let apartmentID = UUID(uuidString: "D0A1C000-5E55-4A00-8000-000000000001")!
    static let name = "Дом в соснах"
    /// Внутренняя грань стены — на столько внутрь от оси стены проекта (половина перегородки 12 см).
    static let inset = 0.06
    /// Комнаты, по которым идут готовые кадры и кино‑тур примера (в порядке тура по этажу).
    static let showcase: Set<String> = ["Холл", "Кухня‑столовая", "Гостиная", "Гостевая спальня",
                                        "Холл 2 этажа", "Семейная гостиная", "Спальня", "Детская 1"]
    /// Время создания первой комнаты: порядок комнат (Холл первым) держится на createdAt.
    static let createdAt = Date(timeIntervalSinceReferenceDate: 815_000_000)

    /// Весь дом: 19 комнат на двух этажах (первый — level nil, второй — 1).
    static func apartment() -> Apartment {
        Apartment(id: apartmentID, name: name, rooms: rooms())
    }

    /// Комнаты дома в порядке createdAt: сначала первый этаж (Холл первым), затем второй (Холл 2 этажа первым).
    static func rooms() -> [FloorPlan] {
        let specs = roomSpecs()
        return specs.enumerated().map { index, spec in build(spec, index: index, all: specs) }
    }

    /// Ракурсы готовых кадров и кино‑тура: тур по этажу (как его считает прогулка), только комнаты‑витрины,
    /// в каждой — два ракурса, на 0,2 и 0,8 кадра. В карте без витрин — все комнаты.
    static func tourPoses(_ map: WalkMap) -> [(room: Int, pose: WalkPose)] {
        let shots = map.tour()
        let picked = shots.filter { showcase.contains(map.rooms[$0.room].name) }
        return (picked.isEmpty ? shots : picked).flatMap { shot in
            [0.2, 0.8].map { (shot.room, WalkMap.pose(shot, at: shot.duration * $0)) }
        }
    }

    /// Карта прогулки по этажу — так же, как её строит приложение (`WalkMap(layout:)`).
    static func walkMap(level: Int) -> WalkMap {
        let layout = apartment().onLevel(level).layout
        return WalkMap(rooms: layout.rooms.map { WalkRoom(id: $0.id, name: $0.name, plan: $0.plan, label: $0.labelPoint) })
    }

    // MARK: Данные

    private struct Opening {
        var kind: PlanSegment.Kind
        var a: PlanPoint
        var b: PlanPoint
        var height: Double
        var elevation: Double?
    }

    /// Проход между двумя комнатами: дверь или проём на общей оси стены; каждой комнате — своя копия на её грани.
    private struct Link {
        var rooms: (String, String)
        var kind: PlanSegment.Kind
        var a: PlanPoint
        var b: PlanPoint
        var height: Double
    }

    private struct RoomSpec {
        var name: String
        var level: Int?
        var kind: RoomKind
        var ceiling: Double
        /// По осям стен, по часовой стрелке на экране.
        var axes: [PlanPoint]
        /// Окна и наружные двери (на оси наружной стены).
        var openings: [Opening]
        var furniture: [DesignFurniture]
        var style: String
        var summary: String
        var palette: [String]
        var floor: DesignFinish
        var walls: DesignFinish
        var ceilingFinish: DesignFinish
    }

    private static func p(_ x: Double, _ y: Double) -> PlanPoint { PlanPoint(x: x, y: y) }
    private static func rect(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> [PlanPoint] {
        [p(x0, y0), p(x1, y0), p(x1, y1), p(x0, y1)]
    }
    private static func window(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, sill: Double, height: Double) -> Opening {
        Opening(kind: .window, a: p(x0, y0), b: p(x1, y1), height: height, elevation: sill)
    }
    private static func item(_ name: String, _ kind: String, _ x: Double, _ y: Double, _ width: Double, _ depth: Double,
                             _ rotation: Double = 0, height: Double? = nil, color: String? = nil, material: String? = nil) -> DesignFurniture {
        DesignFurniture(name: name, kind: kind, x: x, y: y, width: width, depth: depth, rotation: rotation, height: height, color: color, material: material)
    }
    private static func finish(_ material: String, _ color: String, pattern: String = "", english: String) -> DesignFinish {
        var f = DesignFinish()
        f.material = material
        f.color = color
        f.pattern = pattern
        f.english = english
        return f
    }

    // Отделка — повторяющиеся варианты.
    private static let oakFloor = finish("Инженерная доска, светлый дуб, ёлочка", "#9B7B5E", pattern: "oak-light", english: "light oak engineered herringbone floor")
    private static let warmOakFloor = finish("Инженерная доска, дуб", "#83603F", pattern: "oak", english: "natural oak engineered wide-plank floor")
    private static let stoneFloor = finish("Керамогранит 1200×600 под камень", "#B8B8B8", pattern: "microcement", english: "large-format light grey stone-look porcelain tiles")
    private static let paintWhite = finish("Краска матовая, тёплый белый", "#F4F1EC", english: "warm white matte paint")
    private static let ceilingWhite = finish("Натяжной матовый потолок с треками", "#F7F5F2", english: "smooth white matte ceiling with recessed track lights")

    private static func roomSpecs() -> [RoomSpec] {
        let gf = 3.0, uf = 2.9
        let interior = "Тёплый минимализм"
        let warm = ["#F4F1EC", "#D8D2C8", "#9B7B5E", "#2F3134", "#C97A4A"]
        let tiles = ["#F2F0EC", "#ACAEB6", "#2F3134", "#B98B5E"]

        var list: [RoomSpec] = []

        // ── Первый этаж ──────────────────────────────────────────────────────────────────────────────────────
        // Холл: вход с юга, лестница вдоль западной стены (подъём на север), шкаф‑купе у восточной стены.
        list.append(RoomSpec(
            name: "Холл", level: nil, kind: .hall, ceiling: gf,
            axes: [p(6.4, 0), p(8.7, 0), p(8.7, 2.4), p(10.2, 2.4), p(10.2, 11), p(6.4, 11)],
            openings: [Opening(kind: .door, a: p(7.6, 11), b: p(8.8, 11), height: 2.9, elevation: nil),
                       window(8.8, 11, 10.0, 11, sill: 0, height: 2.9),
                       window(7.8, 0, 8.5, 0, sill: 0.3, height: 2.6)],
            furniture: [item("Лестница на второй этаж", "stairs", 7.1, 3.9, 1.1, 5.0, 0, height: 3.0, color: "#C9A47A", material: "oak"),
                        item("Шкаф‑купе", "storage", 9.81, 8.0, 2.4, 0.6, 90, height: 2.6, color: "#EDEAE4"),
                        item("Банкетка с обувницей", "chair", 6.69, 9.6, 1.2, 0.4, 270, height: 0.45, color: "#B98B5E", material: "oak"),
                        item("Зеркало в полный рост", "mirror", 10.12, 10.0, 0.8, 0.03, 90),
                        item("Растение", "plant", 9.85, 9.55, 0.5, 0.5),
                        item("Дорожка", "decor", 8.3, 8.6, 1.2, 2.4, color: "#CFC6B8"),
                        item("Подвесной светильник", "light", 8.3, 8.6, 0.5, 0.5)],
            style: interior, summary: "Просторный холл с дубовой лестницей, встроенным шкафом и входом с крыльца.",
            palette: warm, floor: stoneFloor, walls: finish("Краска матовая, светлый лён", "#F2EFEA", english: "light linen matte paint"),
            ceilingFinish: ceilingWhite))

        // Санузел у входа.
        list.append(RoomSpec(
            name: "Санузел", level: nil, kind: .bathroom, ceiling: gf,
            axes: rect(8.7, 0, 10.2, 2.4),
            openings: [window(9.2, 0, 9.8, 0, sill: 1.6, height: 0.6)],
            furniture: [item("Унитаз подвесной", "toilet", 9.3, 0.39, 0.4, 0.6, 0),
                        item("Раковина с тумбой", "sink", 9.875, 1.3, 0.6, 0.47, 90),
                        item("Зеркало", "mirror", 10.12, 1.3, 0.6, 0.03, 90)],
            style: interior, summary: "Гостевой санузел: подвесной унитаз, тумба с раковиной, мрамор.",
            palette: tiles, floor: finish("Керамогранит под мрамор", "#ACAEB6", pattern: "marble", english: "polished grey marble floor tiles"),
            walls: finish("Плитка под мрамор", "#E9E6E1", pattern: "tile-marble", english: "white marble wall tiles"),
            ceilingFinish: ceilingWhite))

        // Кухня‑столовая: гарнитур у северной стены, остров, стол на 8 у раздвижного остекления на террасу.
        var kitchenItems: [DesignFurniture] = [
            item("Кухня с колонной техники", "kitchen", 12.6, 4.415, 4.4, 0.65, 0, height: 2.4, color: "#2F3134"),
            item("Холодильник в колонне", "appliance", 15.15, 4.415, 0.6, 0.65, 0, height: 2.2, color: "#2F3134"),
            item("Кухонный остров", "storage", 12.9, 6.3, 3.0, 1.1, 180, height: 0.92, color: "#E8E4DE", material: "marble"),
            item("Обеденный стол", "table", 12.9, 9.2, 2.6, 1.05, 0, height: 0.75, color: "#B98B5E", material: "oak"),
            item("Подвесной светильник над столом", "light", 12.9, 9.2, 1.2, 0.3),
            item("Растение", "plant", 10.65, 10.55, 0.5, 0.5),
        ]
        for x in [12.0, 12.9, 13.8] {
            kitchenItems.append(item("Барный стул", "chair", x, 7.1, 0.45, 0.45, 180, height: 1.0, color: "#2F3134"))
        }
        for x in [12.0, 12.9, 13.8] {
            kitchenItems.append(item("Стул", "chair", x, 8.4, 0.45, 0.5, 0, color: "#D8D2C8", material: "fabric"))
            kitchenItems.append(item("Стул", "chair", x, 9.95, 0.45, 0.5, 180, color: "#D8D2C8", material: "fabric"))
        }
        kitchenItems.append(item("Стул", "chair", 11.3, 9.2, 0.45, 0.5, 270, color: "#D8D2C8", material: "fabric"))
        kitchenItems.append(item("Стул", "chair", 14.5, 9.2, 0.45, 0.5, 90, color: "#D8D2C8", material: "fabric"))
        list.append(RoomSpec(
            name: "Кухня‑столовая", level: nil, kind: .kitchen, ceiling: gf,
            axes: rect(10.2, 4, 15.6, 11),
            openings: [window(10.4, 11, 15.4, 11, sill: 0, height: 2.9)],
            furniture: kitchenItems,
            style: interior, summary: "Графитовая кухня с колонной техники, мраморный остров на три стула, дубовый стол на восемь персон у раздвижных окон на террасу.",
            palette: warm, floor: oakFloor, walls: paintWhite, ceilingFinish: ceilingWhite))

        // Гостиная: открыта в кухню, остекление на юг (терраса) и на восток (сад), каменный пилон в юго‑западном углу.
        list.append(RoomSpec(
            name: "Гостиная", level: nil, kind: .living, ceiling: gf,
            axes: [p(15.6, 4), p(22.8, 4), p(22.8, 11), p(16.8, 11), p(16.8, 10.4), p(15.6, 10.4)],
            openings: [window(17.0, 11, 22.6, 11, sill: 0, height: 2.9),
                       window(22.8, 4.2, 22.8, 10.8, sill: 0, height: 2.9)],
            furniture: [item("Модульный диван", "sofa", 19.6, 7.0, 3.4, 1.05, 0, height: 0.8, color: "#D8D2C8", material: "fabric"),
                        item("Журнальный стол", "table", 19.6, 8.6, 1.3, 0.8, 0, height: 0.35, color: "#6B4B33", material: "walnut"),
                        item("Кресло", "chair", 17.6, 8.9, 0.85, 0.85, 300, height: 0.8, color: "#C97A4A", material: "velvet"),
                        item("Стеллаж с книгами", "storage", 19.6, 4.29, 4.0, 0.4, 0, height: 2.6, color: "#6B4B33", material: "walnut"),
                        item("Торшер", "floorlamp", 21.9, 5.0, 0.45, 0.45),
                        item("Фикус", "plant", 22.3, 10.45, 0.6, 0.6),
                        item("Ковёр", "decor", 19.6, 8.4, 3.6, 2.6, color: "#CFC6B8")],
            style: interior, summary: "Гостиная с модульным диваном лицом к саду, стеллажом во всю стену и панорамными окнами на террасу и сосны.",
            palette: warm, floor: oakFloor, walls: paintWhite, ceilingFinish: ceilingWhite))

        // Кладовая из холла.
        list.append(RoomSpec(
            name: "Кладовая", level: nil, kind: .warehouse, ceiling: gf,
            axes: rect(10.2, 0, 13.2, 4),
            openings: [window(10.8, 0, 12.4, 0, sill: 1.2, height: 1.0)],
            furniture: [item("Стеллаж", "storage", 12.935, 2.0, 3.0, 0.35, 90, height: 2.2, color: "#EDEAE4"),
                        item("Морозильник", "appliance", 10.615, 1.0, 0.6, 0.65, 270, height: 1.85, color: "#DADADA"),
                        item("Винный шкаф", "appliance", 10.59, 1.9, 0.6, 0.6, 270, height: 0.85, color: "#2F3134")],
            style: interior, summary: "Кладовая: стеллаж, морозильник и винный шкаф.",
            palette: warm, floor: finish("Керамогранит серый", "#777D78", pattern: "concrete", english: "grey porcelain floor"),
            walls: paintWhite, ceilingFinish: ceilingWhite))

        // Душевая при гостевой спальне.
        list.append(RoomSpec(
            name: "Душевая", level: nil, kind: .bathroom, ceiling: gf,
            axes: rect(13.2, 0, 15.6, 4),
            openings: [window(14.7, 0, 15.4, 0, sill: 1.6, height: 0.6)],
            furniture: [item("Унитаз подвесной", "toilet", 14.1, 0.39, 0.4, 0.6, 0),
                        item("Раковина с тумбой", "sink", 15.275, 1.4, 0.6, 0.47, 90),
                        item("Зеркало", "mirror", 15.52, 1.4, 0.6, 0.03, 90),
                        item("Душевая 120×90", "shower", 13.89, 3.46, 1.2, 0.9, 180),
                        item("Полотенцесушитель", "towel", 13.29, 2.0, 0.5, 0.1, 270)],
            style: interior, summary: "Душевая с трапом в микроцементе.",
            palette: tiles, floor: finish("Микроцемент", "#B8B8B8", pattern: "microcement", english: "seamless light grey microcement floor"),
            walls: finish("Микроцемент", "#C9C6C0", pattern: "microcement", english: "seamless warm grey microcement walls"),
            ceilingFinish: ceilingWhite))

        // Гостевая спальня: окна на север и восток.
        list.append(RoomSpec(
            name: "Гостевая спальня", level: nil, kind: .bedroom, ceiling: gf,
            axes: rect(15.6, 0, 22.8, 4),
            openings: [window(17.9, 0, 21.4, 0, sill: 0.6, height: 2.2),
                       window(22.8, 0.8, 22.8, 3.0, sill: 0.6, height: 2.2)],
            // Изголовье и бра — на глухой южной стене: перед стеклом северного окна ничего не стоит и не висит,
            // из кровати — вид на сосны.
            furniture: [item("Кровать 160×200", "bed", 19.15, 2.86, 1.6, 2.1, 180, height: 0.9, color: "#EFECE6", material: "fabric"),
                        item("Прикроватная тумба", "storage", 17.9, 3.71, 0.4, 0.4, 180, height: 0.55, color: "#B98B5E", material: "oak"),
                        item("Прикроватная тумба", "storage", 20.25, 3.71, 0.4, 0.4, 180, height: 0.55, color: "#B98B5E", material: "oak"),
                        item("Бра", "light", 17.9, 3.92, 0.2, 0.15, 180),
                        item("Бра", "light", 20.25, 3.92, 0.2, 0.15, 180),
                        item("Шкаф", "storage", 21.6, 3.61, 1.8, 0.6, 180, height: 2.2, color: "#EDEAE4"),
                        item("Кресло", "chair", 16.5, 1.0, 0.8, 0.8, 90, color: "#B07A52", material: "fabric"),
                        item("Ковёр", "decor", 19.15, 1.5, 2.4, 1.4, color: "#D9D1C4")],
            style: interior, summary: "Гостевая спальня: кровать 160 с видом на сосны в окнах на север и восток, свой душ и шкаф.",
            palette: warm, floor: warmOakFloor, walls: finish("Краска матовая, тёплый беж", "#ECE6DD", english: "warm beige matte paint"),
            ceilingFinish: ceilingWhite))

        // Гараж.
        list.append(RoomSpec(
            name: "Гараж", level: nil, kind: .garage, ceiling: gf,
            axes: rect(0, 0, 6.4, 9.4),
            openings: [Opening(kind: .door, a: p(0.5, 9.4), b: p(5.9, 9.4), height: 2.4, elevation: nil),
                       window(0, 3.0, 0, 7.0, sill: 1.8, height: 0.6)],
            furniture: [item("Стеллаж", "storage", 3.2, 0.265, 3.0, 0.4, 0, height: 2.2, color: "#9AA0A6", material: "metal-black"),
                        item("Верстак", "desk", 0.39, 1.8, 1.6, 0.6, 270, height: 0.9, color: "#83603F", material: "oak"),
                        item("Котёл газовый", "boiler", 6.1, 4.0, 0.45, 0.4, 90)],
            style: "Технический", summary: "Гараж на одну машину с верстаком, стеллажом и котельной.",
            palette: ["#E9E7E2", "#777D78", "#2F3134"],
            floor: finish("Полимерный наливной пол", "#777D78", pattern: "concrete", english: "grey polished concrete floor"),
            walls: finish("Краска моющаяся", "#E9E7E2", english: "washable light grey paint"), ceilingFinish: ceilingWhite))

        // ── Второй этаж ──────────────────────────────────────────────────────────────────────────────────────
        list.append(RoomSpec(
            name: "Холл 2 этажа", level: 1, kind: .hall, ceiling: uf,
            axes: rect(5.6, 0, 10.2, 5.5),
            openings: [window(7.9, 0, 9.9, 0, sill: 0.4, height: 2.3),
                       window(5.6, 1.5, 5.6, 3.5, sill: 0.4, height: 2.3)],
            // Проём над лестницей — настоящая дыра в перекрытии с ограждением (HouseStack.well / RoomCuts), а не тёмный ковёр.
            furniture: [item("Кресло", "chair", 9.5, 0.75, 0.85, 0.85, 200, color: "#C97A4A", material: "velvet"),
                        item("Книжный шкаф", "storage", 9.935, 3.0, 1.0, 0.35, 90, height: 2.1, color: "#6B4B33", material: "walnut"),
                        item("Растение", "plant", 6.0, 0.45, 0.5, 0.5),
                        item("Подвесной светильник", "light", 7.1, 3.4, 0.5, 0.5)],
            style: interior, summary: "Светлый холл второго этажа над лестницей: кресло для чтения у окна.",
            palette: warm, floor: oakFloor, walls: paintWhite, ceilingFinish: ceilingWhite))

        list.append(RoomSpec(
            name: "Детская 2", level: 1, kind: .kids, ceiling: uf,
            axes: rect(5.6, 5.5, 10.2, 8.8),
            // Подоконник — выше столешницы (0,8 м): стол у окна не заходит на стекло.
            openings: [window(5.6, 6.2, 5.6, 8.0, sill: 0.8, height: 1.9)],
            furniture: [item("Кровать 90×200", "bed", 9.085, 7.9, 0.9, 2.05, 90, height: 0.9, color: "#9DB4C0", material: "fabric"),
                        item("Рабочий стол", "desk", 5.99, 6.75, 1.2, 0.6, 270, color: "#EDEAE4"),
                        item("Стул", "chair", 6.6, 6.75, 0.45, 0.5, 90, color: "#C97A4A"),
                        item("Шкаф", "storage", 6.4, 8.41, 1.2, 0.6, 180, height: 2.2, color: "#EDEAE4"),
                        item("Ковёр круглый", "decor", 7.6, 6.9, 1.6, 1.6, color: "#D9E2E6")],
            style: interior, summary: "Детская: кровать, письменный стол у окна, шкаф.",
            palette: ["#E4EBEE", "#9DB4C0", "#EDEAE4", "#C97A4A"], floor: oakFloor,
            walls: finish("Краска матовая, светло‑голубая", "#E4EBEE", english: "pale blue matte paint"), ceilingFinish: ceilingWhite))

        list.append(RoomSpec(
            name: "Детская 1", level: 1, kind: .kids, ceiling: uf,
            axes: rect(5.6, 8.8, 10.2, 14.2),
            openings: [window(6.4, 14.2, 9.4, 14.2, sill: 0, height: 2.8),
                       window(5.6, 10.7, 5.6, 12.5, sill: 0.6, height: 2.1)],
            furniture: [item("Кровать 90×200", "bed", 6.2, 9.915, 0.9, 2.05, 0, height: 0.9, color: "#E9C9A8", material: "fabric"),
                        item("Рабочий стол", "desk", 9.81, 11.2, 1.2, 0.6, 90, color: "#EDEAE4"),
                        item("Стул", "chair", 9.3, 11.2, 0.45, 0.5, 270, color: "#9DB4C0"),
                        item("Стеллаж для игрушек", "storage", 7.6, 9.065, 0.8, 0.35, 0, height: 2.0, color: "#EDEAE4"),
                        item("Кресло‑мешок", "chair", 6.3, 13.4, 0.8, 0.8, 0, height: 0.7, color: "#C97A4A", material: "fabric"),
                        item("Ковёр", "decor", 7.9, 12.0, 2.0, 1.4, color: "#E8DCCB")],
            style: interior, summary: "Большая детская с французским окном на юг и окном на запад, к соснам.",
            palette: ["#F1E6DA", "#E9C9A8", "#9DB4C0", "#C97A4A"], floor: oakFloor,
            walls: finish("Краска матовая, персиковая", "#F1E6DA", english: "soft peach matte paint"), ceilingFinish: ceilingWhite))

        list.append(RoomSpec(
            name: "Семейная гостиная", level: 1, kind: .living, ceiling: uf,
            axes: rect(10.2, 4.6, 15.6, 10),
            openings: [window(10.4, 10, 15.4, 10, sill: 0, height: 2.8)],
            furniture: [item("ТВ", "tv", 12.9, 4.89, 1.8, 0.4, 0),
                        item("Диван", "sofa", 12.9, 7.2, 2.8, 1.0, 180, height: 0.8, color: "#5E7F7A", material: "fabric"),
                        item("Журнальный столик", "table", 12.9, 6.0, 1.0, 0.55, 0, height: 0.45, color: "#B98B5E", material: "oak"),
                        item("Стеллаж для игрушек и книг", "storage", 10.49, 7.5, 2.0, 0.4, 270, height: 1.2, color: "#EDEAE4"),
                        item("Кресло‑мешок", "chair", 14.6, 6.3, 0.8, 0.8, 0, height: 0.7, color: "#C97A4A", material: "fabric"),
                        item("Растение", "plant", 15.2, 9.6, 0.5, 0.5),
                        item("Ковёр", "decor", 12.9, 6.6, 2.6, 1.8, color: "#D8D2C8")],
            style: interior, summary: "Семейная гостиная с телевизором и выходом на террасу второго этажа.",
            palette: ["#EFEBE4", "#5E7F7A", "#B98B5E", "#C97A4A"], floor: warmOakFloor,
            walls: finish("Краска матовая, тёплый белый", "#EFEBE4", english: "warm white matte paint"), ceilingFinish: ceilingWhite))

        list.append(RoomSpec(
            name: "Ванная", level: 1, kind: .bathroom, ceiling: uf,
            axes: rect(10.2, 0, 13.2, 4.6),
            openings: [window(10.9, 0, 12.4, 0, sill: 1.4, height: 1.0)],
            furniture: [item("Ванна", "bathtub", 11.7, 0.465, 1.7, 0.75, 0),
                        item("Двойная раковина", "sink", 12.86, 2.3, 1.2, 0.5, 90),
                        item("Зеркало", "mirror", 13.12, 2.3, 1.2, 0.03, 90),
                        item("Унитаз подвесной", "toilet", 12.81, 3.6, 0.4, 0.6, 90),
                        item("Душевая", "shower", 10.74, 4.06, 0.9, 0.9, 180),
                        item("Полотенцесушитель", "towel", 10.29, 3.0, 0.5, 0.1, 270)],
            style: interior, summary: "Детская ванная: ванна под окном, двойная раковина, душ.",
            palette: tiles, floor: finish("Плитка «шахматка»", "#554B44", pattern: "tile-checker", english: "checkerboard ceramic floor tiles"),
            walls: finish("Плитка «кабанчик»", "#F2F0EC", pattern: "tile-metro", english: "white metro wall tiles"), ceilingFinish: ceilingWhite))

        list.append(RoomSpec(
            name: "Кабинет", level: 1, kind: .office, ceiling: uf,
            axes: rect(13.2, 0, 15.6, 4.6),
            openings: [window(13.6, 0, 15.2, 0, sill: 0.6, height: 2.1)],
            furniture: [item("Рабочий стол", "desk", 13.64, 2.2, 1.6, 0.7, 270, color: "#6B4B33", material: "walnut"),
                        item("Кресло офисное", "chair", 14.35, 2.2, 0.6, 0.6, 90, color: "#2F3134", material: "leather"),
                        item("Книжный шкаф", "storage", 15.335, 1.05, 1.0, 0.35, 90, height: 2.1, color: "#6B4B33", material: "walnut")],
            style: interior, summary: "Кабинет с ореховым столом и видом на сосны.",
            palette: ["#E8E4DC", "#6B4B33", "#2F3134"], floor: finish("Инженерная доска, орех", "#6C4313", pattern: "walnut", english: "walnut engineered plank floor"),
            walls: finish("Краска матовая, тёплый серый", "#E8E4DC", english: "warm greige matte paint"), ceilingFinish: ceilingWhite))

        list.append(RoomSpec(
            name: "Спальня", level: 1, kind: .bedroom, ceiling: uf,
            axes: [p(15.6, 7.0), p(22.8, 7.0), p(22.8, 13.6), p(16.8, 13.6), p(16.8, 10.4), p(15.6, 10.4)],
            openings: [window(17.2, 13.6, 22.4, 13.6, sill: 0, height: 2.8),
                       window(22.8, 7.4, 22.8, 13.4, sill: 0, height: 2.8)],
            furniture: [item("Кровать 200×200", "bed", 19.8, 9.45, 2.0, 2.1, 0, height: 0.9, color: "#F1EEE8", material: "fabric"),
                        item("Прикроватная тумба", "storage", 18.45, 8.6, 0.45, 0.4, 0, height: 0.55, color: "#B98B5E", material: "oak"),
                        item("Прикроватная тумба", "storage", 21.15, 8.6, 0.45, 0.4, 0, height: 0.55, color: "#B98B5E", material: "oak"),
                        item("Подвесной светильник у кровати", "light", 18.45, 8.6, 0.3, 0.3),
                        item("Подвесной светильник у кровати", "light", 21.15, 8.6, 0.3, 0.3),
                        item("Кресло для чтения", "chair", 22.0, 12.9, 0.8, 0.8, 135, color: "#B07A52", material: "leather"),
                        item("Комод", "storage", 17.115, 12.0, 1.2, 0.45, 270, height: 0.85, color: "#B98B5E", material: "oak"),
                        item("Ковёр", "decor", 19.8, 10.8, 3.2, 2.4, color: "#D9D1C4")],
            style: interior, summary: "Хозяйская спальня: кровать 200 лицом к соснам, стекло от пола до потолка на юг и восток, гардероб и своя ванная.",
            palette: warm, floor: warmOakFloor, walls: finish("Краска матовая, тёплый белый", "#EEE9E1", english: "warm white matte paint"),
            ceilingFinish: ceilingWhite))

        list.append(RoomSpec(
            name: "Гардероб", level: 1, kind: .hall, ceiling: uf,
            axes: rect(15.6, 3.6, 18.8, 7.0),
            openings: [],
            furniture: [item("Гардеробная система", "storage", 15.99, 5.4, 2.0, 0.6, 270, height: 2.4, color: "#EDEAE4"),
                        item("Гардеробная система", "storage", 17.6, 3.99, 2.0, 0.6, 0, height: 2.4, color: "#EDEAE4"),
                        item("Гардеробная система", "storage", 18.41, 5.95, 1.6, 0.6, 90, height: 2.4, color: "#EDEAE4"),
                        item("Пуф", "chair", 17.2, 5.4, 0.5, 0.5, 0, height: 0.45, color: "#C97A4A", material: "velvet"),
                        item("Зеркало", "mirror", 17.9, 6.92, 0.8, 0.03, 180)],
            style: interior, summary: "Гардеробная при спальне: системы хранения по трём стенам.",
            palette: warm, floor: warmOakFloor, walls: paintWhite, ceilingFinish: ceilingWhite))

        list.append(RoomSpec(
            name: "Ванная хозяйская", level: 1, kind: .bathroom, ceiling: uf,
            axes: rect(18.8, 3.0, 22.8, 7.0),
            openings: [window(22.8, 3.5, 22.8, 6.5, sill: 0.9, height: 1.8)],
            furniture: [item("Отдельностоящая ванна", "bathtub", 22.2, 5.0, 1.7, 0.8, 90),
                        item("Двойная раковина", "sink", 20.3, 3.34, 1.4, 0.5, 0),
                        item("Зеркало", "mirror", 20.3, 3.08, 1.4, 0.03, 0),
                        item("Душевая 120×90", "shower", 19.34, 5.0, 1.2, 0.9, 270),
                        item("Унитаз подвесной", "toilet", 19.19, 6.2, 0.4, 0.6, 270),
                        item("Полотенцесушитель", "towel", 22.72, 3.28, 0.4, 0.1, 90)],
            style: interior, summary: "Хозяйская ванная: отдельностоящая ванна у окна, душ, двойная раковина.",
            palette: tiles, floor: finish("Керамогранит под мрамор", "#ACAEB6", pattern: "marble", english: "polished grey marble floor tiles"),
            walls: finish("Плитка под мрамор", "#E9E6E1", pattern: "tile-marble", english: "white marble wall tiles"), ceilingFinish: ceilingWhite))

        list.append(RoomSpec(
            name: "Постирочная", level: 1, kind: .bathroom, ceiling: uf,
            axes: rect(15.6, 0, 18.8, 3.6),
            openings: [window(16.4, 0, 17.9, 0, sill: 1.4, height: 1.0)],
            furniture: [item("Стиральная машина", "washer", 16.0, 0.39, 0.6, 0.6, 0),
                        item("Сушильная машина", "washer", 16.65, 0.39, 0.6, 0.6, 0),
                        item("Раковина с тумбой", "sink", 17.35, 0.325, 0.6, 0.47, 0),
                        item("Шкаф для хозяйственных принадлежностей", "storage", 17.3, 3.21, 1.2, 0.6, 180, height: 2.2, color: "#EDEAE4")],
            style: interior, summary: "Постирочная: стиральная и сушильная машины, раковина, шкаф.",
            palette: tiles, floor: finish("Плитка белая", "#F8F8F8", pattern: "tile-white", english: "white ceramic floor tiles"),
            walls: paintWhite, ceilingFinish: ceilingWhite))

        list.append(RoomSpec(
            name: "Гостевая спальня 2", level: 1, kind: .bedroom, ceiling: uf,
            axes: rect(18.8, 0, 22.8, 3.0),
            openings: [window(19.4, 0, 21.9, 0, sill: 0.6, height: 2.1),
                       window(22.8, 0.5, 22.8, 2.5, sill: 0.6, height: 2.1)],
            furniture: [item("Кровать 140×200", "bed", 20.8, 1.885, 1.4, 2.05, 180, height: 0.9, color: "#EFECE6", material: "fabric"),
                        item("Прикроватная тумба", "storage", 19.6, 2.69, 0.45, 0.4, 180, height: 0.55, color: "#B98B5E", material: "oak"),
                        item("Прикроватная тумба", "storage", 22.0, 2.69, 0.45, 0.4, 180, height: 0.55, color: "#B98B5E", material: "oak")],
            style: interior, summary: "Вторая гостевая спальня с окнами на север и восток.",
            palette: warm, floor: oakFloor, walls: finish("Краска матовая, светлый лён", "#EAE6DF", english: "light linen matte paint"),
            ceilingFinish: ceilingWhite))

        return list
    }

    /// Двери и проёмы между комнатами (на общей оси стены). Ширина двери 0,8–0,9 м, проём кухни в гостиную — 5,3 м.
    private static let links: [Link] = [
        // Первый этаж
        Link(rooms: ("Холл", "Санузел"), kind: .door, a: p(9.0, 2.4), b: p(9.7, 2.4), height: 2.4),
        Link(rooms: ("Холл", "Кладовая"), kind: .door, a: p(10.2, 2.9), b: p(10.2, 3.7), height: 2.4),
        Link(rooms: ("Холл", "Кухня‑столовая"), kind: .door, a: p(10.2, 5.6), b: p(10.2, 6.6), height: 2.4),
        Link(rooms: ("Холл", "Гараж"), kind: .door, a: p(6.4, 7.9), b: p(6.4, 8.8), height: 2.2),
        Link(rooms: ("Кухня‑столовая", "Гостиная"), kind: .opening, a: p(15.6, 5.0), b: p(15.6, 10.3), height: 2.9),
        Link(rooms: ("Гостиная", "Гостевая спальня"), kind: .door, a: p(16.0, 4.0), b: p(16.9, 4.0), height: 2.4),
        Link(rooms: ("Гостевая спальня", "Душевая"), kind: .door, a: p(15.6, 2.9), b: p(15.6, 3.6), height: 2.4),
        // Второй этаж
        Link(rooms: ("Холл 2 этажа", "Детская 2"), kind: .door, a: p(8.0, 5.5), b: p(8.8, 5.5), height: 2.2),
        Link(rooms: ("Холл 2 этажа", "Ванная"), kind: .door, a: p(10.2, 1.6), b: p(10.2, 2.4), height: 2.2),
        Link(rooms: ("Холл 2 этажа", "Семейная гостиная"), kind: .door, a: p(10.2, 4.7), b: p(10.2, 5.4), height: 2.2),
        Link(rooms: ("Семейная гостиная", "Детская 1"), kind: .door, a: p(10.2, 9.0), b: p(10.2, 9.8), height: 2.2),
        Link(rooms: ("Семейная гостиная", "Кабинет"), kind: .door, a: p(14.4, 4.6), b: p(15.2, 4.6), height: 2.2),
        Link(rooms: ("Семейная гостиная", "Спальня"), kind: .door, a: p(15.6, 8.3), b: p(15.6, 9.1), height: 2.2),
        Link(rooms: ("Спальня", "Гардероб"), kind: .door, a: p(16.4, 7.0), b: p(17.2, 7.0), height: 2.2),
        Link(rooms: ("Спальня", "Ванная хозяйская"), kind: .door, a: p(19.6, 7.0), b: p(20.4, 7.0), height: 2.2),
        Link(rooms: ("Кабинет", "Постирочная"), kind: .door, a: p(15.6, 2.1), b: p(15.6, 2.9), height: 2.2),
        Link(rooms: ("Постирочная", "Гостевая спальня 2"), kind: .door, a: p(18.8, 1.1), b: p(18.8, 1.9), height: 2.2),
    ]

    // MARK: Сборка

    /// Контур внутрь на `inset` со всех сторон (стороны — по осям, углы прямые).
    static func insetOutline(_ axes: [PlanPoint], by d: Double = inset) -> [PlanPoint] {
        let n = axes.count
        guard n >= 3 else { return axes }
        // По часовой на экране (y вниз) комната справа от направления обхода: нормаль внутрь (−dy, dx).
        let clockwise = PlanMath.signedArea2(axes) > 0
        func normal(_ a: PlanPoint, _ b: PlanPoint) -> PlanPoint {
            let v = b - a, l = max(1e-9, v.length)
            let inward = PlanPoint(x: -v.y / l, y: v.x / l)
            return clockwise ? inward : inward * -1
        }
        return (0..<n).map { i in
            let prev = axes[(i + n - 1) % n], here = axes[i], next = axes[(i + 1) % n]
            return here + normal(prev, here) * d + normal(here, next) * d
        }
    }

    /// Отрезок на оси стены → на ближайшую параллельную грань контура (стену этой комнаты).
    private static func snap(_ a: PlanPoint, _ b: PlanPoint, to outline: [PlanPoint]) -> (PlanPoint, PlanPoint)? {
        let v = b - a, l = v.length
        guard l > 1e-9 else { return nil }
        let u = v * (1 / l), m = (a + b) * 0.5
        var best: (distance: Double, start: PlanPoint, direction: PlanPoint)?
        for i in outline.indices {
            let c = outline[i], e = outline[(i + 1) % outline.count]
            let w = e - c, wl = w.length
            guard wl > 1e-9 else { continue }
            let wu = w * (1 / wl)
            guard abs(wu.cross(u)) < 1e-6 else { continue }
            let along = (m - c).dot(wu)
            guard along > -0.01, along < wl + 0.01 else { continue }
            let distance = abs((m - c).cross(wu))
            if distance < (best?.distance ?? 0.5) { best = (distance, c, wu) }
        }
        guard let best else { return nil }
        func project(_ q: PlanPoint) -> PlanPoint { best.start + best.direction * (q - best.start).dot(best.direction) }
        return (project(a), project(b))
    }

    private static func uuid(_ group: Int, _ room: Int, _ item: Int) -> UUID {
        UUID(uuidString: String(format: "D0A1C%03X-5E55-4A00-8000-%04X%08X", group, room, item))!
    }

    private static func build(_ spec: RoomSpec, index: Int, all: [RoomSpec]) -> FloorPlan {
        let outline = insetOutline(spec.axes)
        var extra: [PlanSegment] = []
        // Сначала наружные двери (вход — первая дверь холла), затем проходы в соседние комнаты, затем окна.
        for opening in spec.openings where opening.kind != .window {
            if let (a, b) = snap(opening.a, opening.b, to: outline) {
                extra.append(PlanSegment(kind: opening.kind, start: a, end: b, height: opening.height, elevation: opening.elevation))
            }
        }
        for link in links where link.rooms.0 == spec.name || link.rooms.1 == spec.name {
            if let (a, b) = snap(link.a, link.b, to: outline) {
                extra.append(PlanSegment(kind: link.kind, start: a, end: b, height: link.height))
            }
        }
        for opening in spec.openings where opening.kind == .window {
            if let (a, b) = snap(opening.a, opening.b, to: outline) {
                extra.append(PlanSegment(kind: .window, start: a, end: b, height: opening.height, elevation: opening.elevation))
            }
        }
        // Стены по граням контура. Длинные (≥ 6,9 м), кроме горизонтальных слева направо, — частями:
        // так самая длинная стена дома горизонтальна и раскладка его не поворачивает.
        var walls: [PlanSegment] = []
        for i in outline.indices {
            let a = outline[i], b = outline[(i + 1) % outline.count]
            let v = b - a, length = v.length
            let forwardX = abs(v.y) < 1e-9 && v.x > 0
            var cuts: [Double] = []
            if !forwardX && length >= 6.9 {
                let parts = Int((length / 6.0).rounded(.up))
                let u = v * (1 / length)
                // Шов не попадает в дверь или окно на этой стене.
                let spans = extra.compactMap { s -> (Double, Double)? in
                    let s0 = (s.start - a), s1 = (s.end - a)
                    guard abs(s0.cross(u)) < 0.01, abs(s1.cross(u)) < 0.01 else { return nil }
                    return (min(s0.dot(u), s1.dot(u)), max(s0.dot(u), s1.dot(u)))
                }
                for k in 1..<parts {
                    var t = length * Double(k) / Double(parts)
                    if let span = spans.first(where: { t > $0.0 - 0.05 && t < $0.1 + 0.05 }) {
                        t = span.0 - 0.05 > 0.5 ? span.0 - 0.05 : span.1 + 0.05
                    }
                    cuts.append(t)
                }
            }
            let marks = [0.0] + cuts.sorted() + [length]
            let u = length > 0 ? v * (1 / length) : v
            for k in 0..<(marks.count - 1) {
                walls.append(PlanSegment(kind: .wall, start: a + u * marks[k], end: a + u * marks[k + 1], height: spec.ceiling))
            }
        }
        var segments = walls + extra
        for k in segments.indices { segments[k].id = uuid(1, index, k) }

        var plan = FloorPlan(name: spec.name, source: .contour, segments: segments, objects: [], floorPolygon: outline,
                             ceilingHeight: spec.ceiling, modelFilename: nil)
        plan.id = uuid(0, index, 0)
        plan.createdAt = createdAt.addingTimeInterval(Double(index))
        plan.apartmentID = apartmentID
        plan.apartmentName = name
        plan.level = spec.level
        plan.proposals = [proposal(spec, index: index)]
        return plan
    }

    private static func proposal(_ spec: RoomSpec, index: Int) -> DesignProposal {
        // У концепции нет поэлементного init: читаем пустую и заполняем поля.
        var proposal = (try? JSONDecoder().decode(DesignProposal.self, from: Data("{}".utf8)))!
        proposal.id = uuid(2, index, 0)
        proposal.createdAt = createdAt.addingTimeInterval(Double(index))
        proposal.title = spec.name
        proposal.style = spec.style
        proposal.summary = spec.summary
        proposal.roomPurpose = spec.kind.purposeTitle
        proposal.roomKind = spec.kind.rawValue
        proposal.layoutVersion = 2
        proposal.palette = spec.palette
        proposal.furniture = spec.furniture
        proposal.floor = spec.floor
        proposal.walls = spec.walls
        proposal.ceiling = spec.ceilingFinish
        proposal.lighting = "Тёплый свет 2700–3000 K: треки и подвесы, вечером — торшеры и бра."
        proposal.materials = [
            DesignMaterial(name: spec.floor.material, where: "Пол", amount: ""),
            DesignMaterial(name: spec.walls.material, where: "Стены", amount: ""),
            DesignMaterial(name: spec.ceilingFinish.material, where: "Потолок", amount: ""),
        ]
        proposal.renderPromptEnglish = "Photoreal interior of a modern villa in a pine forest, \(spec.kind.english), \(spec.floor.english), \(spec.walls.english), warm evening light."
        return proposal
    }
}
