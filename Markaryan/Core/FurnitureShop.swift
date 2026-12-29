import Foundation

// MARK: - Настоящая мебель: где искать товар для предмета из дизайна
//
// Только ссылки на поиск магазинов с готовым запросом (маркетплейсы и сети) и карты рядом. Никаких выдуманных товаров,
// цен, наличия и отзывов, никакого разбора чужих сайтов: выбранный товар пользователь вставляет сам (`FurnitureProduct`).

enum FurnitureShop {
    /// Магазин с поиском по сайту.
    struct Store: Identifiable, Hashable {
        let id: String
        let name: String
        /// Подпись под названием (по‑русски; `.tr` — в экранах).
        let note: String
        /// Адрес поиска; закодированный запрос дописывается в конец.
        let search: String
        /// Сайты магазина — узнать магазин по вставленной ссылке.
        let hosts: [String]
        /// Виды предметов (`FurnitureShop.category`), которые там продают; пусто — всё.
        let categories: Set<String>

        func sells(_ category: String) -> Bool { categories.isEmpty || categories.contains(category) }
    }

    private static let furniture: Set<String> = ["sofa", "chair", "table", "desk", "storage", "bed", "tv", "decor", "object"]
    private static let lights: Set<String> = ["pendant", "sconce", "floorlamp", "hiddenlight"]
    private static let bath: Set<String> = ["toilet", "sink", "shower", "bathtub", "mirror", "towel", "boiler", "accessory"]
    private static let other: Set<String> = ["kitchen", "appliance", "washer", "plant", "stairs"]

    /// Маркетплейсы — первыми (есть почти всё), потом мебельные и строительные сети, в конце — Авито (б/у).
    static let stores: [Store] = [
        Store(id: "ozon", name: "Ozon", note: "Маркетплейс", search: "https://www.ozon.ru/search/?text=",
              hosts: ["ozon.ru"], categories: []),
        Store(id: "wildberries", name: "Wildberries", note: "Маркетплейс", search: "https://www.wildberries.ru/catalog/0/search.aspx?search=",
              hosts: ["wildberries.ru", "wb.ru"], categories: []),
        Store(id: "yandex-market", name: "Яндекс Маркет", note: "Маркетплейс", search: "https://market.yandex.ru/search?text=",
              hosts: ["market.yandex.ru"], categories: []),
        Store(id: "hoff", name: "Hoff", note: "Мебель и товары для дома", search: "https://hoff.ru/search/?q=",
              hosts: ["hoff.ru"], categories: furniture.union(lights).union(["kitchen", "mirror", "plant", "sink", "appliance"] as Set<String>)),
        Store(id: "divan", name: "Divan.ru", note: "Мебель", search: "https://www.divan.ru/search?query=",
              hosts: ["divan.ru"], categories: furniture.union(lights).union(["mirror"] as Set<String>)),
        Store(id: "askona", name: "Askona", note: "Кровати и матрасы", search: "https://www.askona.ru/search/?q=",
              hosts: ["askona.ru"], categories: ["bed"]),
        Store(id: "lemanapro", name: "Лемана ПРО", note: "Кухни, ванные, хранение, свет", search: "https://lemanapro.ru/search/?q=",
              hosts: ["lemanapro.ru", "leroymerlin.ru"],
              categories: bath.union(lights).union(["kitchen", "storage", "stairs", "plant", "decor", "appliance", "washer"] as Set<String>)),
        Store(id: "avito", name: "Авито", note: "Б/у и с рук", search: "https://www.avito.ru/rossiya?q=",
              hosts: ["avito.ru"], categories: []),
    ]

    /// Вид предмета для подбора: модель предмета (`DesignFurniture.model`), незнакомое — «object» (просто мебель).
    static func category(_ item: DesignFurniture) -> String {
        let model = item.model
        if furniture.contains(model) || lights.contains(model) || bath.contains(model) || other.contains(model) { return model }
        if model == "light" { return "pendant" }
        if model == "bath" { return "bathtub" }
        return "object"
    }

    /// Магазины, где такой предмет продают.
    static func stores(for item: DesignFurniture) -> [Store] {
        let kind = category(item)
        return stores.filter { $0.sells(kind) }
    }

    // MARK: Запрос

    /// Слова поиска по виду предмета — когда название не годится («Предмет», латиница).
    private static let words: [String: String] = [
        "sofa": "диван", "chair": "кресло", "table": "стол", "desk": "письменный стол", "storage": "шкаф", "bed": "кровать",
        "tv": "тумба под телевизор", "decor": "ковер", "object": "мебель", "kitchen": "кухонный гарнитур", "appliance": "бытовая техника",
        "washer": "стиральная машина", "plant": "растение в кашпо", "stairs": "лестница", "toilet": "унитаз", "sink": "тумба с раковиной",
        "shower": "душевой уголок", "bathtub": "ванна", "mirror": "зеркало", "towel": "полотенцесушитель", "boiler": "водонагреватель",
        "accessory": "аксессуары для ванной", "pendant": "люстра", "sconce": "бра", "floorlamp": "торшер", "hiddenlight": "светодиодная лента",
    ]

    /// Материалы мебели (`FurnitureMaterialCatalog`) — так их ищут в магазинах.
    private static let materials: [String: String] = [
        "oak": "дуб", "walnut": "орех", "white-gloss": "белый глянец", "fabric": "ткань", "velvet": "велюр", "leather": "кожа",
        "metal-black": "черный металл", "brass": "латунь", "marble": "мрамор", "glass": "стекло",
    ]

    static func materialWord(_ id: String?) -> String? { id.flatMap { materials[$0] } }

    /// Готовый запрос по‑русски: что (из названия или вида), размер в см, цвет и материал —
    /// «диван угловой 240 см серый велюр», «кровать 160x200 белый».
    static func query(for item: DesignFurniture, roomKind: String?) -> String {
        let base = baseWords(item, roomKind: roomKind)
        var parts = [base]
        if let size = sizeWords(item) { parts.append(size) }
        let material = materialWord(item.material)
        if let colour = item.color.flatMap({ colorName(hex: $0) })?.ru, !base.contains(colour), !(material ?? "").contains(colour) {
            parts.append(colour)
        }
        if let material, !base.contains(material) { parts.append(material) }
        return parts.joined(separator: " ")
    }

    /// Название без размеров и знаков, в нижнем регистре, не длиннее шести слов.
    static func cleanName(_ name: String) -> String {
        var text = name.lowercased().replacingOccurrences(of: "ё", with: "е")
        for dash in ["\u{2011}", "\u{2010}", "\u{2012}", "\u{2013}"] { text = text.replacingOccurrences(of: dash, with: "-") }
        // Размеры из названия («160×200», «80 см») — свой размер допишется из плана.
        for pattern in [#"\d+([.,]\d+)?\s*[×xх*]\s*\d+([.,]\d+)?(\s*(см|мм))?"#, #"\d+([.,]\d+)?\s*(см|мм|м)(?=$|[\s,.;)])"#] {
            text = text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        for mark in [",", ";", "(", ")", "«", "»", "\"", "/"] { text = text.replacingOccurrences(of: mark, with: " ") }
        let parts = text.split(whereSeparator: { $0.isWhitespace }).map(String.init).filter { $0 != "-" }
        return parts.prefix(6).joined(separator: " ")
    }

    private static func hasCyrillic(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
    }

    /// Что искать: название предмета или слова по виду, с уточнением по комнате («детская кровать», «шкаф для ванной»).
    static func baseWords(_ item: DesignFurniture, roomKind: String?) -> String {
        let kind = category(item)
        let generic = words[kind] ?? "мебель"
        var base = cleanName(item.name)
        if base.isEmpty || !hasCyrillic(base) || ["предмет", "мебель", "объект"].contains(base) { base = generic }
        let room = RoomKind(rawValue: roomKind ?? "")
        switch kind {
        case "tv":
            if base.contains("тумб") || base.contains("стенк") {
                base = base.replacingOccurrences(of: "с телевизором", with: "").trimmingCharacters(in: .whitespaces)
            } else {
                base = generic
            }
        case "bed":
            if room == .kids, !base.contains("детск") { base = "детская " + base }
        case "storage":
            if room == .bathroom, !base.contains("ванн") { base += " для ванной" }
            if room == .hall, !base.contains("прихож") { base += " в прихожую" }
        case "shower":
            if base == "душевая" { base = "душевая кабина" }
        default:
            break
        }
        return base.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Размер так, как его ищут: спальное место кровати («160x200»), ширина дивана и шкафа («240 см»), стол и ванна «ДxШ».
    static func sizeWords(_ item: DesignFurniture) -> String? {
        func cm(_ metres: Double) -> Int { Int((metres * 100 / 5).rounded()) * 5 }
        func nearest(_ value: Double, _ options: [Int]) -> Int {
            options.min { abs(Double($0) - value) < abs(Double($1) - value) } ?? Int(value.rounded())
        }
        let w = cm(item.width), d = cm(item.depth)
        guard w > 0, d > 0 else { return nil }
        switch category(item) {
        case "bed":
            let short = min(item.width, item.depth), long = max(item.width, item.depth)
            // Рама шире матраса на несколько сантиметров: ищут по спальному месту.
            let width = nearest(short * 100 - 3, [60, 70, 80, 90, 120, 140, 160, 180, 200])
            let length = nearest(long * 100 - 3, [120, 140, 160, 180, 190, 200])
            return "\(width)x\(length)"
        case "sofa", "storage", "kitchen", "tv", "sink", "mirror", "appliance":
            return "\(w) см"
        case "table", "desk":
            return w == d ? "\(w) см" : "\(max(w, d))x\(min(w, d))"
        case "bathtub", "shower":
            return "\(max(w, d))x\(min(w, d))"
        case "decor":
            return item.isFlat ? "\(min(w, d))x\(max(w, d))" : nil
        default:
            return nil
        }
    }

    // MARK: Цвет

    struct ColorName: Hashable {
        let ru: String
        let en: String
    }

    /// Цвета палитры студии (`StudioColors.all`) — точными словами.
    private static let palette: [String: ColorName] = [
        "#F2EEE6": ColorName(ru: "белый", en: "white"), "#D9CBB4": ColorName(ru: "бежевый", en: "beige"),
        "#B89C7D": ColorName(ru: "дуб", en: "light oak"), "#7A5A3E": ColorName(ru: "орех", en: "walnut brown"),
        "#3D3F42": ColorName(ru: "графит", en: "graphite grey"), "#9AA59A": ColorName(ru: "серо-зеленый", en: "sage green"),
        "#4E6A82": ColorName(ru: "синий", en: "blue"), "#B5654A": ColorName(ru: "терракотовый", en: "terracotta"),
        "#C8A15A": ColorName(ru: "золотой", en: "gold"), "#1F1F1F": ColorName(ru: "черный", en: "black"),
    ]

    /// Название цвета #RRGGBB: из палитры студии, иначе — ближайшее простое слово по тону и светлоте.
    static func colorName(hex: String) -> ColorName? {
        let clean = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let key = clean.hasPrefix("#") ? clean : "#" + clean
        if let named = palette[key] { return named }
        let digits = String(key.dropFirst())
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255, g = Double((value >> 8) & 0xFF) / 255, b = Double(value & 0xFF) / 255
        let high = max(r, g, b), low = min(r, g, b), light = (high + low) / 2, chroma = high - low
        let saturation = chroma < 1e-6 ? 0 : chroma / max(1e-6, 1 - abs(2 * light - 1))
        if saturation < 0.12 || chroma < 0.06 {
            if light > 0.86 { return ColorName(ru: "белый", en: "white") }
            if light > 0.66 { return ColorName(ru: "светло-серый", en: "light grey") }
            if light > 0.4 { return ColorName(ru: "серый", en: "grey") }
            if light > 0.17 { return ColorName(ru: "графит", en: "graphite grey") }
            return ColorName(ru: "черный", en: "black")
        }
        var hue: Double
        if high == r { hue = 60 * ((g - b) / chroma).truncatingRemainder(dividingBy: 6) }
        else if high == g { hue = 60 * ((b - r) / chroma + 2) }
        else { hue = 60 * ((r - g) / chroma + 4) }
        if hue < 0 { hue += 360 }
        switch hue {
        case ..<15, 345...:
            return light < 0.3 ? ColorName(ru: "бордовый", en: "burgundy") : ColorName(ru: "красный", en: "red")
        case 15..<45:
            if light > 0.72 { return ColorName(ru: "бежевый", en: "beige") }
            if light < 0.42 { return ColorName(ru: "коричневый", en: "brown") }
            return saturation > 0.6 && light > 0.5 ? ColorName(ru: "оранжевый", en: "orange") : ColorName(ru: "терракотовый", en: "terracotta")
        case 45..<70:
            if light > 0.75 { return ColorName(ru: "бежевый", en: "beige") }
            return saturation > 0.5 ? ColorName(ru: "желтый", en: "yellow") : ColorName(ru: "горчичный", en: "mustard")
        case 70..<165:
            return saturation < 0.3 ? ColorName(ru: "оливковый", en: "olive green") : ColorName(ru: "зеленый", en: "green")
        case 165..<200:
            return ColorName(ru: "бирюзовый", en: "teal")
        case 200..<255:
            return light > 0.65 ? ColorName(ru: "голубой", en: "light blue") : ColorName(ru: "синий", en: "blue")
        case 255..<290:
            return ColorName(ru: "фиолетовый", en: "purple")
        default:
            return ColorName(ru: "розовый", en: "pink")
        }
    }

    /// Короткое английское описание для фото товара (`FurniturePhotos`): рендеры рисуют этот товар.
    static func english(for item: DesignFurniture) -> String {
        let n = item.name.lowercased().replacingOccurrences(of: "ё", with: "е")
        let named: [(String, String)] = [
            ("диван", "sofa"), ("кресл", "armchair"), ("стул", "chair"), ("пуф", "pouf"), ("матрас", "mattress"), ("кроват", "bed"),
            ("комод", "chest of drawers"), ("раковин", "washbasin with vanity unit"), ("люстр", "chandelier"), ("торшер", "floor lamp"),
            ("светильник", "lamp"), ("ламп", "lamp"), ("тумб", "cabinet"), ("стеллаж", "shelving unit"), ("шкаф", "wardrobe"),
            ("письменн", "desk"), ("стол", "table"), ("кухн", "kitchen units"), ("холодильник", "refrigerator"), ("зеркал", "mirror"),
            ("ковер", "rug"), ("унитаз", "toilet"), ("ванна", "bathtub"), ("душ", "shower enclosure"), ("растен", "potted plant"),
        ]
        let kinds: [String: String] = [
            "sofa": "sofa", "chair": "chair", "table": "table", "desk": "desk", "storage": "cabinet", "bed": "bed", "tv": "TV stand",
            "decor": "rug", "kitchen": "kitchen units", "appliance": "appliance", "washer": "washing machine", "plant": "potted plant",
            "stairs": "staircase", "toilet": "toilet", "sink": "washbasin", "shower": "shower enclosure", "bathtub": "bathtub",
            "mirror": "mirror", "towel": "heated towel rail", "boiler": "water heater", "accessory": "bathroom accessory",
            "pendant": "pendant lamp", "sconce": "wall sconce", "floorlamp": "floor lamp", "hiddenlight": "LED strip light",
        ]
        let noun = named.first { n.contains($0.0) }?.1 ?? kinds[category(item)] ?? "piece of furniture"
        var parts: [String] = []
        if let colour = item.color.flatMap({ colorName(hex: $0) })?.en { parts.append(colour) }
        if let material = item.material.flatMap({ FurnitureMaterialNames.english[$0] }) { parts.append(material) }
        parts.append(noun)
        return parts.joined(separator: " ")
    }

    // MARK: Ссылки

    private static let queryAllowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")

    /// Запрос для адреса: пробелы схлопнуты, всё кроме латиницы, цифр и «-._~» закодировано (кириллица, «+», «&»).
    static func encoded(_ text: String) -> String? {
        let clean = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !clean.isEmpty else { return nil }
        return clean.addingPercentEncoding(withAllowedCharacters: queryAllowed)
    }

    /// Поиск товара на сайте магазина (на iPhone откроется приложение магазина, если оно стоит).
    static func searchURL(store: Store, query: String) -> URL? {
        guard let text = encoded(query) else { return nil }
        return URL(string: store.search + text)
    }

    /// Магазин по ссылке на товар.
    static func store(for url: URL) -> Store? {
        guard let host = url.host?.lowercased() else { return nil }
        return stores.first { store in store.hosts.contains { host == $0 || host.hasSuffix("." + $0) } }
    }

    /// Первая ссылка в тексте («Поделиться» в приложении магазина даёт название и ссылку вместе); без «https://» —
    /// только для сайтов магазинов из списка.
    static func firstURL(in text: String) -> URL? {
        let edges = CharacterSet(charactersIn: "<>()[]«»\"'.,;:!?")
        for raw in text.split(whereSeparator: { $0.isWhitespace }) {
            let word = String(raw).trimmingCharacters(in: edges)
            let lower = word.lowercased()
            var candidate: String?
            if lower.hasPrefix("https://") || lower.hasPrefix("http://") {
                candidate = word
            } else if stores.contains(where: { store in store.hosts.contains { lower.hasPrefix($0 + "/") || lower.hasPrefix("www." + $0 + "/") } }) {
                candidate = "https://" + word
            }
            guard let link = candidate else { continue }
            let url = URL(string: link) ?? link.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed).flatMap { URL(string: $0) }
            if let url, url.host != nil { return url }
        }
        return nil
    }

    /// Название товара из текста «Поделиться»: первая строка без ссылок и без «Посмотрите, что я нашёл…:».
    static func title(fromShared text: String) -> String? {
        for line in text.components(separatedBy: .newlines) {
            let kept = line.split(whereSeparator: { $0.isWhitespace }).filter { firstURL(in: String($0)) == nil }
            var clean = kept.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " -—–:|"))
            if let colon = clean.range(of: ": ") {
                let lead = clean[..<colon.lowerBound].lowercased()
                if ["посмотр", "нашел", "нашёл", "нашла", "смотри"].contains(where: { lead.contains($0) }) {
                    clean = String(clean[colon.upperBound...]).trimmingCharacters(in: .whitespaces)
                }
            }
            if !clean.isEmpty { return String(clean.prefix(120)) }
        }
        return nil
    }

    // MARK: Магазины рядом

    struct Nearby: Hashable {
        /// Запрос для карт (MapKit, Яндекс Карты, 2ГИС).
        let query: String
        /// Подпись кнопки (по‑русски; `.tr` — в экранах).
        let title: String
    }

    /// Какие магазины искать на карте для этого предмета.
    static func nearby(for item: DesignFurniture) -> Nearby {
        switch category(item) {
        case "toilet", "sink", "shower", "bathtub", "towel", "boiler", "accessory":
            return Nearby(query: "магазин сантехники", title: "Магазины сантехники рядом")
        case "pendant", "sconce", "floorlamp", "hiddenlight":
            return Nearby(query: "магазин светильников", title: "Магазины света рядом")
        case "kitchen":
            return Nearby(query: "кухни на заказ", title: "Кухонные салоны рядом")
        case "appliance", "washer":
            return Nearby(query: "магазин бытовой техники", title: "Магазины техники рядом")
        default:
            return Nearby(query: "мебельный магазин", title: "Мебельные магазины рядом")
        }
    }

    struct MapLink: Identifiable, Hashable {
        let id: String
        /// Подпись (по‑русски; `.tr` — в экранах).
        let title: String
        let url: URL
    }

    /// Поиск на картах вокруг пользователя: сайт или приложение Яндекс Карт и 2ГИС.
    static func mapLinks(query: String) -> [MapLink] {
        guard let text = encoded(query) else { return [] }
        var out: [MapLink] = []
        if let url = URL(string: "https://yandex.ru/maps/?text=" + text) { out.append(MapLink(id: "yandex", title: "Открыть в Яндекс Картах", url: url)) }
        if let url = URL(string: "https://2gis.ru/search/" + text) { out.append(MapLink(id: "2gis", title: "Открыть в 2ГИС", url: url)) }
        return out
    }
}

// MARK: - Поместится ли товар

/// Где стоит предмет: план комнаты и вся её мебель.
struct FurnitureFitContext {
    var plan: FloorPlan
    var furniture: [DesignFurniture]
    var index: Int
}

/// Товар на месте предмета: что получится и что помешает.
struct FurnitureFit {
    /// Предмет с размерами товара на том же месте (спиной к той же стене).
    var item: DesignFurniture
    /// Новые замечания расстановки (выходит за стену, заходит на соседний предмет, мешает двери, нет прохода…).
    var problems: [LayoutIssue]
    /// Товар больше самой комнаты.
    var biggerThanRoom: Bool
    /// На сколько товар больше предмета в плане, метры (минус — меньше).
    var widthChange: Double
    var depthChange: Double

    var fits: Bool { problems.isEmpty && !biggerThanRoom }
}

extension FurnitureShop {
    /// Товар ширины × глубины (× высоты) на месте предмета: те же правила, что у проверки расстановки
    /// (стены, колонны, соседние предметы, двери, место перед шкафом и техникой ≥ 0,6–0,9 м, проходы 0,7 м).
    /// Предмет у стены растёт или уменьшается вперёд — спина остаётся у стены.
    static func fit(widthCm: Double, depthCm: Double, heightCm: Double?, context: FurnitureFitContext) -> FurnitureFit? {
        guard context.furniture.indices.contains(context.index), widthCm.isFinite, depthCm.isFinite, widthCm >= 1, depthCm >= 1 else { return nil }
        let original = context.furniture[context.index]
        var item = original
        item.width = min(8, widthCm / 100)
        item.depth = min(8, depthCm / 100)
        if let heightCm, heightCm.isFinite, heightCm >= 1 { item.height = min(6, heightCm / 100) }
        let front = original.front
        let back = PlanPoint(x: original.x, y: original.y) - front * (original.depth / 2)
        if original.wall != nil || !context.plan.contains(back - front * 0.12) {
            let center = back + front * (item.depth / 2)
            item.x = center.x
            item.y = center.y
        }
        var after = context.furniture
        after[context.index] = item
        let before = Set(LayoutCheck.issues(plan: context.plan, furniture: context.furniture).map(\.message))
        var problems: [LayoutIssue] = []
        for issue in LayoutCheck.issues(plan: context.plan, furniture: after) where !before.contains(issue.message) && !problems.contains(where: { $0.message == issue.message }) {
            problems.append(issue)
        }
        let b = context.plan.bounds
        let side = max(b.maxX - b.minX, b.maxY - b.minY)
        let bigger = item.blocksFloor && max(item.width, item.depth) > side + 0.01
        return FurnitureFit(item: item, problems: problems, biggerThanRoom: bigger,
                            widthChange: item.width - original.width, depthChange: item.depth - original.depth)
    }
}

// MARK: - Список к покупке

/// Комната для «Мебели к покупке»: её мебель с выбранными товарами и план (для проверки «поместится ли»).
struct FurnitureShopRoom: Identifiable {
    var id: UUID
    var name: String
    /// Тип комнаты (`RoomKind` raw value) — уточняет запрос.
    var kind: String?
    var plan: FloorPlan?
    var furniture: [DesignFurniture]
}
