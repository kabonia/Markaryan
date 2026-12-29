import Foundation

// MARK: - Смета мастера против моей: одно и то же дело пишут по‑разному («Укладка керамогранита на пол» и «Плитка, пол»), поэтому
// строки сходятся по предмету, месту и единице, а не по названию. Видно, где у мастера больше объём или дороже цена, чего он не
// посчитал и что добавил от себя. Рынок здесь не нужен и ничего не стоит: цены города — в QuoteCheck.swift. Только Foundation
// (Tests/SavedResults).

/// Строка моей сметы — со всеми моими правками.
struct OwnLine: Hashable {
    var name: String
    /// work или material.
    var kind: String
    var unit: String
    var quantity: Double
    /// За единицу; 0 — цены в моей смете нет.
    var price: Double
    var total: Double { quantity * price }
}

struct QuoteComparison: Equatable {
    /// Сколько это у одной из сторон. `quantity` и `price` — nil, когда единицы разные или цены нет: сравнивать можно только сумму.
    struct Side: Hashable {
        var quantity: Double?
        var price: Double?
        var total: Double
    }
    /// Одно дело в обеих сметах.
    struct Row: Identifiable, Hashable {
        var id: Int
        /// Как назвал мастер.
        var title: String
        /// Как это названо у меня.
        var ownTitle: String
        var kind: String
        /// Общая единица; пусто — единицы разные.
        var unit: String
        var theirs: Side
        var mine: Side

        /// На сколько процентов у мастера больше объём; nil — не сравнить.
        var morePercent: Int? { Self.percent(theirs.quantity, mine.quantity) }
        /// На сколько процентов у него дороже единица; nil — не сравнить.
        var dearerPercent: Int? { Self.percent(theirs.price, mine.price) }

        /// На сколько у мастера дороже; с минусом — дешевле.
        var gap: Double { theirs.total - mine.total }
        /// Разница видна: больше трёх процентов. Меньше — округление и обрезки.
        var differs: Bool { abs(gap) > max(theirs.total, mine.total) * 0.03 }

        private static func percent(_ a: Double?, _ b: Double?) -> Int? {
            guard let a, let b, b > 0, a >= 0 else { return nil }
            return Int(min(9_999, ((a / b - 1) * 100).rounded()))
        }
    }

    /// Есть в обеих сметах, самые дорогие первыми.
    var rows: [Row] = []
    /// Чего мастер не посчитал. Материалов у него нет вовсе — их не перечисляем: см. `ownMaterials`.
    var missing: [OwnLine] = []
    /// Чего нет в моей смете.
    var extra: [QuoteLine] = []
    /// Скидка мастера, с минусом.
    var discount: Double = 0
    /// Мастер посчитал только работы: на столько материалов в моей смете. nil — материалы у него есть (или их нет и у меня).
    var ownMaterials: Double?

    /// Суммы того, что есть в обеих сметах.
    var theirSum: Double { rows.reduce(0) { $0 + $1.theirs.total } }
    var mySum: Double { rows.reduce(0) { $0 + $1.mine.total } }
    /// Строка, на которой разница в деньгах больше всего.
    var biggest: Row? { rows.filter(\.differs).max { abs($0.gap) < abs($1.gap) } }

    /// На сколько дороже у мастера то, что есть в обеих сметах; с минусом — дешевле.
    var difference: Double { rows.reduce(0) { $0 + $1.theirs.total - $1.mine.total } }
    /// Заметная разница: меньше — это округление и обрезки.
    static let muchMore = 10, muchDearer = 15

    init() {}

    init(quote lines: [QuoteLine], mine: [OwnLine]) {
        discount = lines.filter { $0.total < 0 }.reduce(0) { $0 + $1.total }
        let theirs = lines.filter { $0.total >= 0 && $0.quantity > 0 }, mine = mine.filter { $0.quantity > 0 }
        let theirTopics = theirs.map { Topic($0.name) }, myTopics = mine.map { Topic($0.name) }
        /// Насколько это одно и то же дело, 0…1,4; меньше половины — разные.
        func likeness(_ t: Int, _ m: Int) -> Double {
            guard theirs[t].kind == mine[m].kind else { return 0 }
            let base = theirTopics[t].likeness(myTopics[m])
            guard base >= 0.5 else { return 0 }
            return base + (Self.unit(theirs[t].unit) == Self.unit(mine[m].unit) ? 0.1 : 0)
        }
        // Мастер бьёт одно дело по комнатам, а у меня оно одной строкой, — и наоборот: собираем обе стороны.
        var groups: [Int: (theirs: [Int], mine: [Int])] = [:], home: [Int: Int] = [:]
        for t in theirs.indices {
            guard let best = mine.indices.map({ (m: $0, like: likeness(t, $0)) }).filter({ $0.like > 0 }).max(by: { $0.like < $1.like }) else { continue }
            groups[best.m, default: ([], [best.m])].theirs.append(t)
            home[t] = best.m
        }
        for m in mine.indices where groups[m] == nil {
            guard let best = home.keys.sorted().map({ (t: $0, like: likeness($0, m)) }).filter({ $0.like > 0 }).max(by: { $0.like < $1.like }),
                  let group = home[best.t] else { continue }
            groups[group]?.mine.append(m)
        }
        rows = groups.values.map { group -> Row in
            let a: [QuoteLine] = group.theirs.sorted().map { theirs[$0] }, b: [OwnLine] = group.mine.sorted().map { mine[$0] }
            let units = Set(a.map { Self.unit($0.unit) }).union(b.map { Self.unit($0.unit) })
            let same = units.count == 1 && units.first != ""
            let left = Self.side(a.map { ($0.quantity, $0.total) }, same), right = Self.side(b.map { ($0.quantity, $0.total) }, same)
            return Row(id: group.theirs.min() ?? 0, title: a[0].name, ownTitle: b[0].name, kind: a[0].kind, unit: same ? a[0].unit : "",
                       theirs: left, mine: right)
        }
        rows.sort { a, b in
            let x = max(a.theirs.total, a.mine.total), y = max(b.theirs.total, b.mine.total)
            return x != y ? x > y : a.id < b.id
        }
        let met = Set(groups.values.flatMap(\.mine))
        missing = mine.indices.filter { !met.contains($0) }.map { mine[$0] }
        extra = theirs.indices.filter { home[$0] == nil }.map { theirs[$0] }.sorted { $0.total > $1.total }
        if !theirs.contains(where: { $0.kind != "work" }), mine.contains(where: { $0.kind != "work" }) {
            ownMaterials = missing.filter { $0.kind != "work" }.reduce(0) { $0 + $1.total }
            missing.removeAll { $0.kind != "work" }
        }
        missing.sort { $0.total > $1.total }
    }

    private static func side(_ lines: [(quantity: Double, total: Double)], _ sameUnit: Bool) -> Side {
        let quantity = lines.reduce(0) { $0 + $1.quantity }, total = lines.reduce(0) { $0 + $1.total }
        return Side(quantity: sameUnit ? quantity : nil, price: sameUnit && quantity > 0 && total > 0 ? total / quantity : nil, total: total)
    }

    /// «кв. м», «м2» и «м²» — одно и то же.
    static func unit(_ text: String) -> String {
        let plain = text.lowercased().filter { !" .\u{00A0}".contains($0) }
        switch plain {
        case "м2", "м²", "квм", "квметр", "m2", "m²": return "м²"
        case "м3", "м³", "кубм", "куб", "m3", "m³": return "м³"
        case "м", "мп", "пм", "погм", "м/п", "п/м", "пог", "m": return "м"
        case "шт", "штук", "штука", "ед", "точка", "точек", "точки", "pcs": return "шт"
        case "компл", "комплект", "к-т", "кт": return "компл"
        default: return plain
        }
    }

    // MARK: Словами

    /// Вывод одной строкой.
    func headline(_ text: ResultText) -> String {
        guard !rows.isEmpty else { return text.tr("Общих строк со своей сметой не нашли") }
        let mine = rows.reduce(0) { $0 + $1.mine.total }
        guard mine > 0 else { return text.tr("В вашей смете нет цен — сравнить можно только объёмы") }
        if abs(difference) < mine * 0.03 { return text.tr("Почти как в вашей смете") }
        return String(format: text.tr(difference > 0 ? "Дороже вашей сметы на %@" : "Дешевле вашей сметы на %@"), text.money(abs(difference)))
    }

    /// «Отправить мастеру вопросы»: чего нет, где больше объём и дороже цена, зачем лишнее. nil — спрашивать не о чем.
    func questions(_ text: ResultText) -> String? {
        let tr = text.tr
        func amount(_ value: Double, _ unit: String) -> String { CalculationEngine.format(value) + (unit.isEmpty ? "" : " " + unit) }
        func each(_ value: Double, _ unit: String) -> String { text.money(value) + (unit.isEmpty ? "" : "/" + unit) }
        var out: [String] = []
        func section(_ title: String, _ lines: [String]) { if !lines.isEmpty { out += ["", tr(title)] + lines.map { "• " + $0 } } }
        section("Этого нет в вашей смете. Входит в цену?", missing.map { $0.name + ", " + amount($0.quantity, $0.unit) })
        if ownMaterials != nil { out += ["", tr("Материалов в вашей смете нет. Кто их покупает?")] }
        section("Объём больше, чем по моим размерам", rows.filter { ($0.morePercent ?? 0) > Self.muchMore }.map { row -> String in
            let his = amount(row.theirs.quantity ?? 0, row.unit), my = amount(row.mine.quantity ?? 0, row.unit)
            return row.title + ": " + String(format: tr("%@, по моим размерам %@"), his, my)
        })
        section("Дороже, чем в моей смете", rows.filter { ($0.dearerPercent ?? 0) > Self.muchDearer }.map { row -> String in
            let his = each(row.theirs.price ?? 0, row.unit), my = each(row.mine.price ?? 0, row.unit)
            return row.title + ": " + String(format: tr("%@, в моей смете %@"), his, my)
        })
        section("Этого нет в моей смете. Зачем это нужно?", extra.map { line -> String in
            line.total > 0 ? line.name + ", " + text.money(line.total) : line.name
        })
        return out.isEmpty ? nil : tr("Вопросы по смете") + "\n" + out.joined(separator: "\n")
    }
}

/// О чём строка сметы: дело (штукатурка), предмет (плитка), место (стена) — одним именем, как бы их ни написали.
private struct Topic {
    /// Что делают: этим строки отличаются друг от друга, даже если предмет один («Грунтовка под плитку» — не плитка).
    var deeds: Set<String> = []
    var things: Set<String> = []
    var places: Set<String> = []
    var removes = false
    /// Остальные слова — началами.
    var rest: [String] = []

    init(_ name: String) {
        let words = name.lowercased().replacingOccurrences(of: "ё", with: "е").split { !$0.isLetter }.map(String.init)
        for (index, word) in words.enumerated() where word.count > 1 && !Self.empty.contains(word) {
            // «Шпаклёвка под покраску» — это шпаклёвка, а не покраска.
            if index > 0, words[index - 1] == "под" { continue }
            if Self.removing.contains(where: word.hasPrefix) { removes = true; continue }
            if Self.general.contains(where: word.hasPrefix) { continue }
            if let place = Self.place(word) { places.insert(place); continue }
            if let deed = Self.find(word, Self.deeds) { deeds.insert(deed); continue }
            if let thing = Self.find(word, Self.things) { things.insert(thing); continue }
            rest.append(String(word.prefix(max(4, word.count - 3))))
        }
        // «Тёплый пол» — предмет, а не место, где его кладут.
        if things.contains("тёплый пол") { places.remove("пол") }
        // «Автоматические выключатели» — в щит, а не на стену.
        if things.contains("автомат") { things.remove("выключатель") }
    }

    /// 0…1,3: от половины — одно и то же дело.
    func likeness(_ other: Topic) -> Double {
        guard removes == other.removes else { return 0 }
        guard places.isEmpty || other.places.isEmpty || !places.isDisjoint(with: other.places) else { return 0 }
        let words = Self.common(rest, other.rest)
        var base: Double
        if !deeds.isEmpty || !other.deeds.isEmpty {
            base = Self.share(deeds, other.deeds)
            // «Затирка швов плитки» и «Затирка брусчатки» — разное.
            if !things.isEmpty, !other.things.isEmpty, things.isDisjoint(with: other.things) { base -= 0.4 }
        } else if !things.isEmpty, !other.things.isEmpty {
            base = Self.share(things, other.things)
        } else if things.isEmpty, other.things.isEmpty {
            base = Self.common(rest + places.sorted(), other.rest + other.places.sorted())
            if base < 0.6 { return 0 }
        } else {
            // Предмет назван только в одной строке: «Монтаж инсталляции» и «Инсталляция для унитаза».
            base = words >= 0.6 ? 0.6 : 0
        }
        guard base > 0 else { return 0 }
        if !places.isEmpty, places == other.places { base += 0.1 }
        return base + 0.15 * words
    }

    private static func share(_ a: Set<String>, _ b: Set<String>) -> Double {
        let all = a.union(b).count
        return all == 0 ? 0 : Double(a.intersection(b).count) / Double(all)
    }

    /// Доля общих слов: одно может быть началом другого — окончания разные.
    private static func common(_ a: [String], _ b: [String]) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var left = b, met = 0
        for word in a {
            guard let index = left.firstIndex(where: { $0.hasPrefix(word) || word.hasPrefix($0) }) else { continue }
            left.remove(at: index)
            met += 1
        }
        return 2 * Double(met) / Double(a.count + b.count)
    }

    /// Самое длинное подходящее начало: «теплоизоляция» — не «тёплый пол».
    private static func find(_ word: String, _ table: [String: String]) -> String? {
        for length in stride(from: min(word.count, 9), through: 3, by: -1) {
            if let name = table[String(word.prefix(length))] { return name }
        }
        return nil
    }

    private static func place(_ word: String) -> String? {
        if ["пол", "пола", "полу", "полы", "полов", "полам", "полом"].contains(word) || word.hasPrefix("напольн") { return "пол" }
        if word.hasPrefix("стен") || word.hasPrefix("настен") { return "стена" }
        if word.hasPrefix("потол") { return "потолок" }
        if word.hasPrefix("откос") { return "откос" }
        if word.hasPrefix("фасад") { return "фасад" }
        if word.hasPrefix("кровл") || word.hasPrefix("крыш") { return "кровля" }
        return nil
    }

    private static let removing = ["демонт", "снят", "разбор", "удалени", "сбив", "отбив", "слом"]
    private static let empty: Set<String> = ["на", "по", "под", "из", "для", "до", "от", "за", "со", "при", "или", "не", "над", "без", "мм", "см", "кг", "шт", "кв",
                                             "ванной", "ванная", "ванную", "ванных", "the", "of", "and", "for", "to"]
    /// Есть почти в каждой строке — ничего не говорят о деле.
    private static let general = ["монтаж", "установк", "устройств", "укладк", "облицов", "обшив", "настил", "нанесен", "выполнен", "поклейк", "оклей", "отделк",
                                  "работ", "материал", "включ", "стоимост", "комплекс", "кухн", "спальн", "гостин", "коридор", "прихож", "санузл", "санузел", "комнат",
                                  "маяк", "слой", "слоя", "слоев", "окончат"]
    private static let deeds: [String: String] = [
        "штукатур": "штукатурка", "оштукатур": "штукатурка", "шпакл": "шпаклёвка", "шпатл": "шпаклёвка", "зашпакл": "шпаклёвка", "грунт": "грунтовка",
        "загрунт": "грунтовка", "огрунт": "грунтовка", "праймер": "грунтовка", "окрас": "покраска", "покрас": "покраска", "краск": "покраска", "маляр": "покраска",
        "затир": "затирка", "расшив": "затирка", "гидроизол": "гидроизоляция", "стяжк": "стяжка", "наливн": "наливной пол", "самонивел": "наливной пол",
        "штроб": "штробление", "теплоизол": "утепление", "утепл": "утепление", "минват": "утепление", "шумоизол": "шумоизоляция", "звукоизол": "шумоизоляция",
        "армир": "армирование", "сверл": "отверстия", "отверст": "отверстия", "резк": "резка", "запил": "резка", "вывоз": "вывоз", "мусор": "вывоз",
        "уборк": "уборка", "подъем": "доставка", "занос": "доставка", "разгруз": "доставка", "достав": "доставка", "подготов": "подготовка", "разводк": "разводка"
    ]
    private static let things: [String: String] = [
        "плит": "плитка", "керамогр": "плитка", "кафел": "плитка", "мозаик": "мозаика", "обои": "обои", "обое": "обои", "обоя": "обои", "ламинат": "ламинат", "паркет": "паркет", "кварцвин": "кварцвинил",
        "кварц": "кварцвинил", "кварцев": "песок", "песк": "песок", "песок": "песок", "линолеум": "линолеум", "ковролин": "ковролин", "плинтус": "плинтус", "порог": "порог", "порож": "порог", "гкл": "гипсокартон",
        "гипсокарт": "гипсокартон", "гипрок": "гипсокартон", "перегород": "перегородка", "натяжн": "натяжной", "двер": "дверь", "входн": "входная", "межкомн": "межкомнатная", "окн": "окно", "окон": "окно",
        "стеклопак": "окно", "подоконн": "подоконник", "розет": "розетка", "выключ": "выключатель", "подрозет": "подрозетник", "светильн": "светильник",
        "люстр": "светильник", "спот": "светильник", "кабел": "кабель", "провод": "кабель", "щит": "щит", "автомат": "автомат", "труб": "труба", "радиатор": "радиатор",
        "батаре": "радиатор", "унитаз": "унитаз", "ванна": "ванна", "ванны": "ванна", "ванну": "ванна", "раковин": "раковина", "умывальн": "раковина",
        "смесит": "смеситель", "душев": "душ", "поддон": "душ", "полотенц": "полотенцесушитель", "бойлер": "водонагреватель", "водонагр": "водонагреватель",
        "вентил": "вентиляция", "кондиц": "кондиционер", "тепл": "тёплый пол", "кирпич": "кирпич", "газобет": "газобетон", "газобл": "газобетон", "пенобл": "газобетон"
    ]
}

#if canImport(UIKit)
extension DocEstimateResult {
    /// Строки сметы объекта (со всеми правками — `DocEstimateCenter.chosenResult`) для сравнения со сметой мастера (`QuoteComparison`):
    /// работы — по цене работы и без тех, что человек делает сам, материалы — общим списком.
    var ownLines: [OwnLine] {
        let works = forMasters.sections.flatMap(\.items).map { OwnLine(name: $0.name, kind: "work", unit: $0.unit, quantity: $0.quantity, price: $0.price?.typical ?? 0) }
        return works + materials.map { OwnLine(name: $0.name, kind: "material", unit: $0.unit, quantity: $0.quantity, price: $0.price?.typical ?? 0) }
    }
}
#endif
