import Foundation

// MARK: - «Смета сама следит за ценами»
// Сервер раз в неделю собирает цены города по одному списку материалов. Приложение помнит, почём материал из сметы был, когда
// смету считали, и говорит, когда он заметно подешевел. Это средняя цена города, а не ценник магазина, — так на экране и написано.
// Чистый Foundation (Tests/PriceWatch); сеть и уведомление — PriceWatch+App.swift.

/// Что нужно купить по смете: код материала из списка сервера и сколько.
struct WatchedMaterial: Codable, Equatable, Identifiable {
    var code: String
    /// Русский ключ: «Ламинат».
    var title: String
    var unit: String
    var quantity: Double
    var id: String { code }
}

/// Цена материала в городе — ответ сервера. Только настоящие предложения: ориентир сервер не присылает.
struct WatchPrice: Codable, Equatable {
    var code: String
    var name: String
    var unit: String
    var typical: Double
    var low: Double?
}

struct WatchPrices: Codable, Equatable {
    var city: String?
    var updatedAt: String?
    var items: [WatchPrice]
}

/// Материал подешевел: на сколько и что это даёт на весь объём.
struct PriceDrop: Codable, Equatable, Identifiable {
    var code: String
    var title: String
    var percent: Int
    var was: Double
    var now: Double
    var unit: String
    var saves: Double
    var id: String { code }
}

/// Память слежения: чьи цены, почём было и о чём уже сказали.
struct PriceWatch: Codable, Equatable {
    struct Mark: Codable, Equatable {
        var price: Double
        var at: Date
    }

    var on = true
    var city = ""
    /// Точка города: нет своих цен — сервер возьмёт ближайшие.
    var lat: Double?
    var lon: Double?
    var needs: [WatchedMaterial] = []
    /// Точка отсчёта: цена, когда материал попал в смету, — или та, о которой уже сказали.
    var marks: [String: Mark] = [:]
    /// Последняя цена города.
    var latest: [String: Double] = [:]
    /// Что подешевело — на экране, пока человек не посмотрел или цена не вернулась.
    var drops: [PriceDrop] = []
    /// Когда последний раз спрашивали и какого дня цены.
    var askedAt: Date?
    var updatedAt: String?

    init() {}

    // Поле за полем: новая версия добавит поля — прежняя запись откроется.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        on = (try? c.decode(Bool.self, forKey: .on)) ?? true
        city = (try? c.decode(String.self, forKey: .city)) ?? ""
        lat = (try? c.decodeIfPresent(Double.self, forKey: .lat)) ?? nil
        lon = (try? c.decodeIfPresent(Double.self, forKey: .lon)) ?? nil
        needs = (try? c.decode([WatchedMaterial].self, forKey: .needs)) ?? []
        marks = (try? c.decode([String: Mark].self, forKey: .marks)) ?? [:]
        latest = (try? c.decode([String: Double].self, forKey: .latest)) ?? [:]
        drops = (try? c.decode([PriceDrop].self, forKey: .drops)) ?? []
        askedAt = (try? c.decodeIfPresent(Date.self, forKey: .askedAt)) ?? nil
        updatedAt = (try? c.decodeIfPresent(String.self, forKey: .updatedAt)) ?? nil
    }

    /// Дешевле на столько и больше — новость; меньше — обычное колебание. И сбережение должно чего‑то стоить.
    static let share = 0.07
    static let least = 1_000.0
    /// Цены обновляются раз в неделю: чаще двух раз в день спрашивать незачем.
    static let pause: TimeInterval = 12 * 3_600

    func isDue(now: Date) -> Bool { on && !needs.isEmpty && !city.isEmpty && askedAt.map { now.timeIntervalSince($0) >= Self.pause } ?? true }

    /// Смета или город поменялись: за чем следить дальше. Город другой — прежние цены сравнивать не с чем.
    mutating func follow(_ list: [WatchedMaterial], city next: String) {
        if next != city {
            city = next
            marks = [:]
            latest = [:]
            drops = []
            askedAt = nil
        }
        // Появился новый материал — его цену узнаём сразу, а не через полдня.
        if list.contains(where: { item in marks[item.code] == nil && !needs.contains { $0.code == item.code } }) { askedAt = nil }
        needs = list
        let codes = Set(list.map(\.code))
        drops = drops.filter { codes.contains($0.code) }
    }

    /// Пришли цены города. Возвращает то, о чём стоит сказать: подешевело с прошлой отметки.
    mutating func take(_ prices: WatchPrices, now: Date) -> [PriceDrop] {
        askedAt = now
        updatedAt = prices.updatedAt
        var fresh: [PriceDrop] = []
        let byCode = Dictionary(prices.items.map { ($0.code, $0) }, uniquingKeysWith: { first, _ in first })
        for need in needs {
            guard let price = byCode[need.code], price.typical.isFinite, price.typical > 0 else { continue }
            latest[need.code] = price.typical
            guard let mark = marks[need.code] else { marks[need.code] = Mark(price: price.typical, at: now); continue }
            let saves = (mark.price - price.typical) * need.quantity
            guard mark.price > 0, price.typical <= mark.price * (1 - Self.share), saves >= Self.least else {
                // Цена вернулась — прежняя новость больше не верна.
                if let old = drops.first(where: { $0.code == need.code }), price.typical > old.now * 1.03 { drops.removeAll { $0.code == need.code } }
                continue
            }
            let drop = PriceDrop(code: need.code, title: need.title, percent: Int(((1 - price.typical / mark.price) * 100).rounded()), was: mark.price, now: price.typical,
                                 unit: need.unit, saves: saves)
            drops.removeAll { $0.code == need.code }
            drops.append(drop)
            fresh.append(drop)
            marks[need.code] = Mark(price: price.typical, at: now)
        }
        drops.sort { $0.saves > $1.saves }
        return fresh.sorted { $0.saves > $1.saves }
    }

    // MARK: Что купить по смете

    /// Работа из сметы комнат → материал сервера: код, название, единица и сколько его на единицу работы.
    private static let works: [(work: String, code: String, title: String, unit: String, norm: Double)] = [
        ("finish.laminate", "laminate", "Ламинат", "м²", 1.1), ("finish.tile.floor", "tile", "Плитка", "м²", 1.1), ("finish.tile.wall", "tile", "Плитка", "м²", 1.1),
        ("rough.plaster.gypsum", "gypsum", "Гипсовая штукатурка", "мешок", 0.45), ("rough.plaster.machine", "gypsum", "Гипсовая штукатурка", "мешок", 0.45),
        ("rough.screed.semidry", "screed_mix", "Пескобетон", "мешок", 2.5), ("rough.screed.wet", "screed_mix", "Пескобетон", "мешок", 2.5),
        ("finish.paint", "paint_set", "Краска и шпаклёвка", "м²", 1), ("finish.ceiling.paint", "paint_set", "Краска и шпаклёвка", "м²", 1),
        ("rough.partition.gkl", "gkl", "Гипсокартон", "м²", 2), ("rough.gkl.sheathing", "gkl", "Гипсокартон", "м²", 1), ("rough.ceiling.gkl", "gkl", "Гипсокартон", "м²", 1),
    ]

    static func needs(_ estimate: StudioEstimate) -> [WatchedMaterial] {
        merged(estimate.lines.compactMap { line in
            guard let code = line.code, line.quantity > 0, let item = works.first(where: { $0.work == code }) else { return nil }
            return WatchedMaterial(code: item.code, title: item.title, unit: item.unit, quantity: line.quantity * item.norm)
        })
    }

    /// Материалы сметы дома и навеса уже с кодами сервера; у сметы по документам — узнаём по названию и единице.
    static func needs(materials: [(key: String, name: String, unit: String, quantity: Double)]) -> [WatchedMaterial] {
        merged(materials.compactMap { item in
            guard item.quantity > 0 else { return nil }
            if let known = catalog[item.key] { return WatchedMaterial(code: item.key, title: known, unit: item.unit, quantity: item.quantity) }
            return code(name: item.name, unit: item.unit).map { WatchedMaterial(code: $0, title: catalog[$0] ?? item.name, unit: item.unit, quantity: item.quantity) }
        })
    }

    /// За чем вообще следим: то, что покупают заметными суммами. Русские ключи.
    static let catalog: [String: String] = [
        "laminate": "Ламинат", "tile": "Плитка", "gypsum": "Гипсовая штукатурка", "screed_mix": "Пескобетон", "paint_set": "Краска и шпаклёвка", "gkl": "Гипсокартон",
        "door_int": "Межкомнатные двери", "door_ext": "Входная дверь", "window": "Окна", "concrete": "Бетон", "rebar": "Арматура", "gasblock": "Газобетон",
        "foamblock": "Пеноблок", "brick": "Кирпич", "ceramic": "Керамоблок", "arbolit": "Арболит", "timber": "Брус", "lumber": "Доска", "log": "Бревно", "osb": "Плита OSB",
        "wool": "Минеральная вата", "xps": "Пенополистирол", "metaltile": "Металлочерепица", "softroof": "Гибкая черепица", "profroof": "Профнастил", "profwall": "Профнастил",
        "facing_brick": "Облицовочный кирпич", "siding": "Сайдинг", "picket": "Штакетник", "mesh3d": "Сетка для забора", "gate_swing": "Ворота", "radiator": "Радиаторы",
        "pipe_light": "Профильная труба", "pipe_heavy": "Профильная труба", "polycarb": "Поликарбонат", "sip_panel": "СИП‑панели", "facade_plaster": "Фасадная штукатурка",
    ]

    /// Код по названию из чужой сметы — только когда совпала и единица: цена за мешок с ценой за тонну не сравнивается.
    static func code(name: String, unit: String) -> String? {
        let n = name.lowercased().replacingOccurrences(of: "ё", with: "е"), u = unit.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let square = ["м2", "м²", "кв.м", "кв м"].contains(u), cube = ["м3", "м³", "куб.м"].contains(u)
        func has(_ parts: String...) -> Bool { parts.contains { n.contains($0) } }
        if square {
            if has("ламинат") { return "laminate" }
            if has("металлочерепиц") { return "metaltile" }
            if has("гибк") && has("черепиц") { return "softroof" }
            if has("керамогранит", "плитка керам", "керамическ") && !has("клей", "черепиц", "затирк") { return "tile" }
            if has("гипсокартон", "гкл") { return "gkl" }
            if has("osb", "осб", "осп") { return "osb" }
            if has("сайдинг") && !has("металло") { return "siding" }
        }
        if cube {
            if has("газобетон", "газоблок") && !has("клей") { return "gasblock" }
            if has("бетон") && !has("керамзит", "газо", "пено", "поли", "песко") { return "concrete" }
            if has("брус") { return "timber" }
            if has("доска") { return "lumber" }
        }
        if ["т", "тн", "тонн"].contains(u), has("арматур") { return "rebar" }
        if ["мешок", "меш", "мешков"].contains(u) {
            if has("штукатур") && has("гипс") { return "gypsum" }
            if has("пескобетон") { return "screed_mix" }
        }
        return nil
    }

    static func merged(_ list: [WatchedMaterial]) -> [WatchedMaterial] {
        var out: [WatchedMaterial] = []
        for item in list {
            if let index = out.firstIndex(where: { $0.code == item.code }) { out[index].quantity += item.quantity } else { out.append(item) }
        }
        return out
    }
}
