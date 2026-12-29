import Foundation

// MARK: - Сохнет, рано: сколько ждать после стяжки, клея и краски и что в это время начинать нельзя
// Сроки — обычные для нормальных условий (+20 °C, без сквозняка); точный пишет производитель на мешке, поэтому число дней человек
// правит сам (`WorkItem.dryDays`), а «рано» — совет, который можно снять, проверив влажность. Проверка — Tests/Works.

enum Drying {
    /// Что сохнет.
    struct Rule: Equatable {
        /// Русский ключ в именительном падеже: «стяжка», «клей под плиткой».
        let what: String
        let days: Int
        /// Начало слов работ, которым рано.
        fileprivate let blocks: [String]
    }

    /// Работа сделана, но сохнет.
    struct Wait: Equatable, Identifiable {
        let work: WorkItem
        let what: String
        /// Первый день, когда можно дальше.
        let until: Date
        /// Сколько дней ждать; сегодня последний день — 1.
        let left: Int
        /// Доля прошедшего, 0…1.
        let share: Double
        var id: UUID { work.id }
    }

    private static let floorNext = ["паркет", "ламинат", "линолеум", "кварцвинил", "ковр", "плитк", "керамогранит", "настил", "пол", "мебел", "кухн", "двер", "плинтус",
                                    "parquet", "laminate", "vinyl", "tile", "tiling", "floor", "furniture", "kitchen", "door", "skirting", "tarima", "laminado", "azulej", "suelo", "mueble", "cocina", "puerta", "地板", "瓷砖", "贴砖", "家具", "橱柜", "门"]
    private static let wallNext = ["краск", "покраск", "окраск", "обо", "шпакл", "шпатл", "грунт", "плитк", "декоратив", "панел",
                                   "paint", "wallpaper", "putty", "primer", "tile", "tiling", "panel", "pint", "papel", "masilla", "imprima", "azulej", "油漆", "刷漆", "壁纸", "腻子", "瓷砖", "贴砖"]
    private static let after = ["мебел", "кухн", "сантех", "унитаз", "душ", "ванн", "раковин", "стекл", "плинтус", "затирк", "двер",
                                "furniture", "kitchen", "plumb", "toilet", "shower", "sink", "skirting", "grout", "mueble", "cocina", "sanitari", "ducha", "lechada", "rejunt", "家具", "橱柜", "卫浴", "填缝"]

    /// Правила по порядку: более точное — раньше.
    private static let rules: [(stems: [String], rule: Rule)] = [
        (["бетоноконтакт", "бетонконтакт"], Rule(what: "грунт", days: 1, blocks: wallNext + floorNext)),
        (["гидроизол", "waterproof", "impermeabiliz", "防水"], Rule(what: "гидроизоляция", days: 1, blocks: floorNext + ["стяжк", "наливн", "screed", "solera", "找平"])),
        (["наливн", "самовыравн", "ровнител", "self-level", "self level", "leveling", "autonivel", "自流平"], Rule(what: "наливной пол", days: 5, blocks: floorNext)),
        (["полусух"], Rule(what: "стяжка", days: 10, blocks: floorNext)),
        (["стяжк", "screed", "solera", "找平"], Rule(what: "стяжка", days: 28, blocks: floorNext)),
        (["цементн штукатур", "штукатурка цемент", "цементная штукатур"], Rule(what: "штукатурка", days: 10, blocks: wallNext)),
        (["штукатур", "plaster", "enluc", "yeso", "抹灰"], Rule(what: "штукатурка", days: 6, blocks: wallNext)),
        (["шпакл", "шпатл", "putty", "masilla", "腻子"], Rule(what: "шпаклёвка", days: 1, blocks: wallNext)),
        (["грунт", "primer", "imprima", "底漆"], Rule(what: "грунт", days: 1, blocks: wallNext + floorNext)),
        (["затирк", "grout", "lechada", "rejunt", "填缝"], Rule(what: "затирка", days: 1, blocks: after)),
        (["плитк", "керамогранит", "мозаик", "tile", "tiling", "azulej", "alicat", "瓷砖", "贴砖"], Rule(what: "клей под плиткой", days: 1, blocks: after)),
        (["лак", "varnish", "barniz", "清漆"], Rule(what: "лак", days: 2, blocks: after)),
        (["краск", "покраск", "окраск", "покрас", "paint", "pintur", "pintar", "油漆", "刷漆"], Rule(what: "краска", days: 1, blocks: after + ["обо", "wallpaper", "papel", "壁纸"])),
        (["обо", "wallpaper", "papel pintado", "壁纸"], Rule(what: "клей под обоями", days: 1, blocks: after)),
        (["бетон", "фундамент", "concrete", "foundation", "hormig", "cimiento", "混凝土", "地基"], Rule(what: "бетон", days: 28, blocks: ["кладк", "стен", "перекрыт", "кровл", "каркас", "стяжк", "wall", "roof", "frame", "muro", "tejado", "墙", "屋顶"])),
    ]
    private static let removal = ["демонтаж", "разборк", "снят", "сбив", "отбив", "вскрыт", "армировани", "штроб", "резк", "сверлен", "опалубк", "разметк", "вывоз", "разработк",
                                  "засыпк", "отсыпк", "выемк", "планировк", "уплотнен", "доставк", "закупк", "покупк", "заказ", "выбор", "замер", "приемк", "проверк",
                                  "removal", "demoli", "demolic", "cutting", "drilling", "delivery", "purchase", "corte", "taladr", "encofrad", "entrega", "compra", "拆", "切割", "钻孔", "采购", "配送"]
    /// Сухая работа по готовому: сама не сохнет, а начинать её на сыром рано. «Шлифовка и лак паркета» — сохнет.
    private static let sanding = ["шлифов", "циклев", "sanding", "lijad", "打磨"]
    private static let coating = ["лак", "краск", "покраск", "окраск", "покрас", "varnish", "paint", "barniz", "pintur", "pintar", "清漆", "油漆", "刷漆"]
    /// «Подготовка под покраску», «ламинат на стяжку», «заливка в опалубку»: слово после — не то, что сохнет.
    private static let links: Set<String> = ["под", "на", "в", "во", "under", "on", "in", "for", "bajo", "sobre", "en", "para"]
    /// Комнаты, которые звучат как определение: «в ванной плитка».
    private static let rooms = ["ванн", "гостин", "детск", "кладов", "душев", "столов"]

    /// Этим сырой пол и стены не мешают, даже если в названии есть «кухня» или «дверь».
    private static let aside = ["электр", "проводк", "розет", "труб", "вентил", "вытяжк", "потол", "electric", "wiring", "ceiling", "eléctric", "techo", "电"]

    /// Слово работы начинается с этого корня: «пол» — «Пол в гостиной», но не «Наполнение».
    private static func has(_ title: String, _ stems: [String]) -> Bool {
        let text = plain(title), words = split(text)
        return stems.contains { stem in
            if stem.contains(" ") || stem.unicodeScalars.contains(where: { (0x3400...0x9FFF).contains($0.value) }) { return text.contains(stem) }
            // Короткие русские корни — только целым словом с окончанием: «пол», «пола», «полы», но не «полка»; «лак», «обои», «обоев».
            if ["пол", "лак", "обо", "душ"].contains(stem) { return words.contains { $0.hasPrefix(stem) && ending($0, stem) } }
            return words.contains { $0.hasPrefix(stem) }
        }
    }

    private static func plain(_ title: String) -> String { title.lowercased().replacingOccurrences(of: "ё", with: "е") }
    private static func split(_ text: String) -> [String] { text.split { !$0.isLetter && $0 != "-" }.map(String.init) }

    /// Название без того, подо что или на чём работают. Перед словом бывает определение: «под цементную стяжку», «on the screed».
    private static func own(_ title: String) -> String {
        var out: [String] = [], skips = false
        for word in split(plain(title)) {
            if links.contains(word) { skips = true; continue }
            guard skips else { out.append(word); continue }
            skips = ["the", "a", "el", "la", "los", "las"].contains(word)
                || ["ую", "ий", "ый", "ой", "ое", "ые", "ых"].contains { word.hasSuffix($0) } && !rooms.contains { word.hasPrefix($0) }
        }
        return out.joined(separator: " ")
    }

    private static func ending(_ word: String, _ stem: String) -> Bool {
        let rest = String(word.dropFirst(stem.count))
        switch stem {
        case "обо": return ["и", "ев", "ями", "ям"].contains(rest)
        case "душ": return rest.count <= 1 || rest.hasPrefix("ев")
        default: return ["", "а", "у", "е", "ы", "ов", "ом"].contains(rest)
        }
    }

    /// Сохнет ли эта работа и сколько. Срок человека важнее обычного; 0 — «уже сухо».
    static func rule(_ item: WorkItem) -> Rule? {
        let title = own(item.title)
        guard item.kind == .work, !has(title, removal), !has(title, sanding) || has(title, coating), let found = rules.first(where: { has(title, $0.stems) })?.rule else { return nil }
        guard let own = item.dryDays else { return found }
        return own > 0 ? Rule(what: found.what, days: own, blocks: found.blocks) : nil
    }

    /// Обычный срок для подсказки у счётчика дней: и когда человек поставил 0.
    static func usual(_ item: WorkItem) -> Int? {
        var plain = item
        plain.dryDays = nil
        return rule(plain)?.days
    }

    /// Первый день, когда по этой работе можно дальше: сделали сегодня, сохнет день — завтра. Не готова — nil.
    static func ready(_ item: WorkItem, calendar: Calendar = .current) -> Date? {
        guard item.status == .done, let rule = rule(item) else { return nil }
        return calendar.date(byAdding: .day, value: rule.days, to: calendar.startOfDay(for: item.doneAt ?? item.end))
    }

    /// Что сохнет сейчас; дольше всех — первым.
    static func now(_ items: [WorkItem], now: Date = Date(), calendar: Calendar = .current) -> [Wait] {
        items.compactMap { wait($0, now: now, calendar: calendar) }.sorted { ($0.until, $0.work.start) > ($1.until, $1.work.start) }
    }

    static func wait(_ item: WorkItem, now: Date = Date(), calendar: Calendar = .current) -> Wait? {
        let today = calendar.startOfDay(for: now)
        guard let rule = rule(item), let until = ready(item, calendar: calendar), until > today else { return nil }
        let left = calendar.dateComponents([.day], from: today, to: until).day ?? 0
        return Wait(work: item, what: rule.what, until: until, left: left, share: min(max(1 - Double(left) / Double(max(1, rule.days)), 0), 1))
    }

    /// Мешает ли сохнущее начать другую работу: то же место (или оно не названо) и работа по сырому.
    static func blocks(_ dry: WorkItem, _ next: WorkItem) -> Bool {
        guard dry.id != next.id, next.kind == .work, next.status == .waiting, let rule = rule(dry), has(next.title, rule.blocks), !has(next.title, removal + aside) else { return false }
        return dry.place.isEmpty || next.place.isEmpty || ObjectWorks.samePlace(dry.place, next.place)
    }

    /// Почему эту работу начинать рано; nil — можно. Самое долгое — оно и держит.
    static func early(_ next: WorkItem, in items: [WorkItem], now: Date = Date(), calendar: Calendar = .current) -> Wait? {
        Self.now(items, now: now, calendar: calendar).first { blocks($0.work, next) }
    }

    /// Работу закончили: всё, что стоит на сыром, — не раньше сухого, остальное едет следом. Возвращает график и на сколько
    /// дней сдвинулась ближайшая из них; 0 — ждать и так хватает.
    static func settle(_ items: [WorkItem], after id: UUID, now: Date = Date(), calendar: Calendar = .current) -> (items: [WorkItem], days: Int) {
        guard let dry = items.first(where: { $0.id == id }), let until = ready(dry, calendar: calendar) else { return (items, 0) }
        var out = items, moved = 0
        // По порядку: сдвинули первую — следующие уже позже и второй раз не едут.
        for next in items.filter({ blocks(dry, $0) }).sorted(by: { $0.start < $1.start }) {
            guard let live = out.first(where: { $0.id == next.id }) else { continue }
            let gap = calendar.dateComponents([.day], from: calendar.startOfDay(for: live.start), to: until).day ?? 0
            guard gap > 0 else { continue }
            out = ScheduleShift.move(out, id: live.id, days: gap, today: now, calendar: calendar).items
            moved = max(moved, gap)
        }
        return (out, moved)
    }
}
