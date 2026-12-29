import Foundation

// MARK: - Найти фото словами: «трубы в гостиной до штукатурки», «плитка со сколом», «чек на краску»
// Подписывать снимки не нужно: ищем по тому, что телефон сам увидел на фото (`labels`, `text` — считает PhotoSight), и по тому, что
// объект и так знает, — комната, стена, день, скрытые ли это работы и какая работа шла в тот день. Слова — на четырёх языках.
// Чистый Foundation; проверка — Tests/PhotoFinder.

enum PhotoFinder {
    /// Снимок глазами поиска.
    struct Card: Equatable, Sendable {
        var id: UUID
        var caption = ""
        var room = ""
        var wall = ""
        var hidden = false
        var date: Date
        /// Что телефон узнал на снимке: «pipe», «kitchen_sink».
        var labels: [String] = []
        /// Надписи на снимке.
        var text = ""
    }

    /// Работа графика: по ней понятно, что снимали в эти дни и что было «до штукатурки».
    struct Job: Equatable, Sendable {
        var title: String
        var place = ""
        var start: Date
        var end: Date
    }

    // MARK: О чём просят

    struct Wish: Equatable, Sendable {
        /// Основы слов, по которым ищем.
        var stems: [String] = []
        /// Что это по смыслу: трубы, провода, плитка…
        var topics: [String] = []
        var room: String?
        var before: Date?
        var after: Date?
        /// «Последние фото кухни» — слов о предмете нет.
        var isPlain: Bool { stems.isEmpty && topics.isEmpty }
        var isEmpty: Bool { isPlain && room == nil && before == nil && after == nil }
    }

    /// Тема: как её называют, что о ней говорит распознавание снимков (кусок названия) и скрытая ли это работа.
    private struct Topic { var id: String; var words: [String]; var labels: [String]; var hidden = false }
    private static let topics: [Topic] = [
        Topic(id: "pipes", words: ["труб", "отоплен", "водопровод", "канализ", "стояк", "вывод", "pipe", "plumb", "tuber", "canería", "管"], labels: ["pipe", "plumb", "hose"], hidden: true),
        Topic(id: "wires", words: ["провод", "кабел", "электр", "штроб", "щиток", "щитк", "проводк", "подрозетн", "wire", "wiring", "cable", "electric", "eléctric", "电", "线"], labels: ["wire", "cable", "circuit", "electr"], hidden: true),
        Topic(id: "inside", words: ["внутри стен", "скрыт", "гидроизол", "утепл", "армир", "маяк", "hidden", "insulat", "waterproof", "rebar", "aislam", "impermeab", "隐蔽", "防水"], labels: ["insulation"], hidden: true),
        Topic(id: "tile", words: ["плитк", "кафел", "затирк", "tile", "grout", "azulej", "baldos", "瓷砖"], labels: ["tile", "mosaic"]),
        Topic(id: "floor", words: ["пол", "ламинат", "паркет", "линолеум", "стяжк", "floor", "laminate", "parquet", "screed", "suelo", "地板"], labels: ["floor", "parquet", "hardwood", "laminate"]),
        Topic(id: "wall", words: ["стен", "обои", "обоев", "штукатур", "краск", "wall", "paint", "plaster", "pared", "pintura", "墙", "漆"], labels: ["wall", "wallpaper", "paint", "plaster"]),
        Topic(id: "ceiling", words: ["потолок", "потолк", "ceiling", "techo", "天花板"], labels: ["ceiling"]),
        Topic(id: "window", words: ["окн", "подокон", "window", "ventana", "窗"], labels: ["window"]),
        Topic(id: "door", words: ["двер", "door", "puerta", "门"], labels: ["door"]),
        Topic(id: "bath", words: ["ванн", "душ", "bathtub", "shower", "bañera", "ducha", "浴"], labels: ["bathtub", "shower", "bathroom"]),
        Topic(id: "toilet", words: ["унитаз", "туалет", "инсталляц", "toilet", "inodoro", "马桶"], labels: ["toilet"]),
        Topic(id: "sink", words: ["раковин", "мойк", "смесител", "кран", "sink", "faucet", "tap", "lavabo", "grifo", "水槽", "龙头"], labels: ["sink", "faucet"]),
        Topic(id: "kitchen", words: ["гарнитур", "столешн", "плита", "духов", "холодильник", "countertop", "oven", "fridge", "encimera", "horno", "橱柜"], labels: ["kitchen", "oven", "stove", "refrigerator", "countertop"]),
        Topic(id: "radiator", words: ["батаре", "радиатор", "radiator", "radiador", "暖气"], labels: ["radiator", "heater"]),
        Topic(id: "furniture", words: ["мебел", "диван", "кроват", "шкаф", "стол", "стул", "furniture", "sofa", "bed", "table", "mueble", "家具"], labels: ["furniture", "sofa", "couch", "bed", "table", "chair", "wardrobe", "cabinet"]),
        Topic(id: "light", words: ["светил", "люстр", "ламп", "light", "lamp", "chandelier", "lámpara", "灯"], labels: ["lamp", "light", "chandelier"]),
        Topic(id: "stairs", words: ["лестниц", "ступен", "stairs", "escalera", "楼梯"], labels: ["stair"]),
        Topic(id: "brick", words: ["кирпич", "кладк", "brick", "ladrillo", "砖"], labels: ["brick", "masonry"]),
        Topic(id: "paper", words: ["чек", "накладн", "документ", "паспорт", "наклейк", "этикет", "receipt", "label", "document", "recibo", "etiqueta", "小票", "标签"], labels: ["document", "receipt", "text", "label"]),
        Topic(id: "defect", words: ["скол", "трещин", "царапин", "дефект", "протеч", "chip", "crack", "scratch", "leak", "grieta", "desconch", "裂", "缺口"], labels: ["crack"]),
    ]

    /// Слова, по которым не ищут: просьба, предлоги, «фото».
    private static let quiet: Set<String> = [
        "покажи", "покажите", "найди", "найдите", "открой", "где", "была", "были", "было", "есть", "фото", "фотку", "фотографию", "фотографии", "снимок", "снимки", "снимка", "картинку", "мне", "нам", "все", "всё", "это",
        "этот", "эта", "какой", "какая", "какие", "то", "со", "на", "по", "из", "от", "до", "после", "перед", "во", "и", "или", "для", "под", "над", "при", "без", "там", "тут", "у", "нас", "меня", "что", "когда", "как", "мы",
        "show", "find", "the", "photo", "photos", "picture", "pictures", "of", "in", "with", "where", "was", "were", "is", "my", "me", "a", "an", "before", "after", "and", "for", "from",
        "foto", "fotos", "muestra", "busca", "de", "del", "la", "el", "las", "los", "en", "con", "dónde", "donde", "antes", "después", "una", "un", "stage", "стадии", "этапе",
    ]

    /// - Parameters:
    ///   - rooms: имена комнат объекта; `jobs` — работы графика: «до штукатурки» — до их начала.
    static func wish(_ said: String, rooms: [String], jobs: [Job] = [], now: Date = Date(), calendar: Calendar = .current) -> Wish {
        let text = " " + fold(said) + " "
        var wish = Wish(), used = Set<String>()
        // Комната: самое длинное имя, чьи слова названы.
        let named = rooms.filter { !$0.isEmpty }.sorted { $0.count > $1.count }.first { room in
            let own = words(fold(room))
            return !own.isEmpty && own.allSatisfy { word in words(text).contains { same($0, word) } }
        }
        if let named {
            wish.room = named
            for word in words(text) where words(fold(named)).contains(where: { same(word, $0) }) { used.insert(word) }
        }
        // «До штукатурки», «после стяжки» — по графику; работы нет — слова просто не ищем: они о времени, а не о снимке.
        let list = words(text)
        for (index, word) in list.enumerated() where ["до", "перед", "before", "antes", "после", "after", "despues", "después"].contains(word) {
            guard let next = list[(index + 1)...].first(where: { !["de", "la", "el", "the", "того", "как"].contains($0) }), topic(next) != nil || next.count > 4 else { continue }
            let earlier = ["до", "перед", "before", "antes"].contains(word)
            let job = jobs.filter { job in
                let there = words(fold(job.title)).contains { same(next, $0) }
                guard there, let room = wish.room, !job.place.isEmpty else { return there }
                return words(fold(job.place)).contains { place in words(fold(room)).contains { same(place, $0) } }
            }.min { $0.start < $1.start }
            if let job { if earlier { wish.before = calendar.startOfDay(for: job.start) } else { wish.after = calendar.startOfDay(for: job.end) } }
            // День известен — слово своё дело сделало; нет — ищем снимки, где его ещё не видно, не умеем: не ищем по нему вовсе.
            used.insert(next)
        }
        if let day = day(text, now: now, calendar: calendar) {
            wish.after = day.from
            wish.before = day.to
            used.formUnion(day.words)
        }
        for word in list where !quiet.contains(word) && !used.contains(word) && (word.count > 2 || Self.isChinese(word)) {
            if let topic = topic(word) { if !wish.topics.contains(topic.id) { wish.topics.append(topic.id) } }
            wish.stems.append(stem(word))
        }
        if text.contains("внутри стен"), !wish.topics.contains("inside") { wish.topics.append("inside") }
        return wish
    }

    /// «Вчера», «в марте», «на прошлой неделе».
    private static func day(_ text: String, now: Date, calendar: Calendar) -> (from: Date, to: Date, words: Set<String>)? {
        let today = calendar.startOfDay(for: now)
        func span(_ from: Int, _ to: Int, _ words: Set<String>) -> (Date, Date, Set<String>)? {
            guard let a = calendar.date(byAdding: .day, value: from, to: today), let b = calendar.date(byAdding: .day, value: to, to: today) else { return nil }
            return (a, b, words)
        }
        let there = Set(words(text))
        if !there.isDisjoint(with: ["вчера", "вчерашние", "yesterday", "ayer", "昨天"]) { return span(-1, 0, ["вчера", "вчерашние", "yesterday", "ayer", "昨天"]) }
        if !there.isDisjoint(with: ["сегодня", "сегодняшние", "today", "hoy", "今天"]) { return span(0, 1, ["сегодня", "сегодняшние", "today", "hoy", "今天"]) }
        // Прошлая неделя — календарная: от её начала до начала этой.
        for said in [["прошлой", "неделе"], ["прошлую", "неделю"], ["last", "week"], ["semana", "pasada"], ["上周"]] where there.isSuperset(of: said) {
            guard let week = calendar.dateInterval(of: .weekOfYear, for: now), let from = calendar.date(byAdding: .day, value: -7, to: week.start) else { continue }
            return (from, week.start, Set(said))
        }
        let months = [["январ", "january", "enero"], ["феврал", "february", "febrero"], ["март", "march", "marzo"], ["апрел", "april", "abril"], ["май", "мая", "мае", "may", "mayo"], ["июн", "june", "junio"],
                      ["июл", "july", "julio"], ["август", "august", "agosto"], ["сентябр", "september", "septiembre"], ["октябр", "october", "octubre"], ["ноябр", "november", "noviembre"], ["декабр", "december", "diciembre"]]
        for word in there {
            guard let month = months.firstIndex(where: { list in list.contains { $0.count > 3 ? word.hasPrefix($0) : word == $0 } }) else { continue }
            var parts = calendar.dateComponents([.year], from: now)
            parts.month = month + 1
            parts.day = 1
            guard var start = calendar.date(from: parts) else { continue }
            if start > now { start = calendar.date(byAdding: .year, value: -1, to: start) ?? start }
            return (start, calendar.date(byAdding: .month, value: 1, to: start) ?? now, [word])
        }
        return nil
    }

    // MARK: Найти

    /// Снимки по просьбе: лучшие первыми, одинаково подходящие — новые сверху. Пусто — ничего похожего.
    static func find(_ wish: Wish, in cards: [Card], jobs: [Job] = [], calendar: Calendar = .current) -> [UUID] {
        guard !wish.isEmpty else { return [] }
        let room = wish.room.map { words(fold($0)) } ?? []
        let hits = cards.compactMap { card -> (id: UUID, score: Int, date: Date)? in
            if let before = wish.before, card.date >= before { return nil }
            if let after = wish.after, card.date < after { return nil }
            let caption = words(fold(card.caption)), seen = words(fold(card.text))
            if !room.isEmpty {
                let there = words(fold(card.room))
                // Комната не указана у снимка, но названа в подписи — тоже она.
                guard room.allSatisfy({ word in there.contains { same(word, $0) } || caption.contains { same(word, $0) } }) else { return nil }
            }
            guard !wish.isPlain else { return (card.id, 1, card.date) }
            var score = 0
            for stem in wish.stems {
                if caption.contains(where: { $0.hasPrefix(stem) }) { score += 6 }
                if seen.contains(where: { $0.hasPrefix(stem) }) { score += 4 }
            }
            let day = calendar.startOfDay(for: card.date)
            let running = jobs.filter { calendar.startOfDay(for: $0.start) <= day && day <= calendar.startOfDay(for: $0.end) }
            for topic in topics where wish.topics.contains(topic.id) {
                if caption.contains(where: { word in topic.words.contains { word.hasPrefix($0) || word.contains($0) && isChinese($0) } }) { score += 5 }
                if card.labels.contains(where: { label in topic.labels.contains { label.lowercased().contains($0) } }) { score += 4 }
                if topic.hidden, card.hidden { score += 3 }
                if running.contains(where: { job in words(fold(job.title)).contains { word in topic.words.contains { word.hasPrefix($0) } } }) { score += 2 }
            }
            return score > 0 ? (card.id, score, card.date) : nil
        }
        // Видно точно (подпись, надпись, сам снимок) — предположения «в эти дни клали плитку» ниже и только если точного нет.
        let best = hits.map(\.score).max() ?? 0
        let floor = best >= 4 ? 4 : 1
        return hits.filter { $0.score >= floor }.sorted { ($0.score, $0.date) > ($1.score, $1.date) }.map(\.id)
    }

    // MARK: Спросить Нику: лист пронумерованных снимков

    /// Номера из её ответа: «3, 7» — третий и седьмой снимок листа; «нет», «0» — ни одного.
    static func numbers(_ answer: String, count: Int) -> [Int] {
        var out: [Int] = []
        for part in answer.split(whereSeparator: { !$0.isNumber }) {
            guard let value = Int(part), (1...max(1, count)).contains(value), !out.contains(value - 1) else { continue }
            out.append(value - 1)
        }
        return out
    }

    // MARK: Слова

    private static func topic(_ word: String) -> Topic? {
        topics.first { topic in topic.words.contains { key in key.count <= 3 && !isChinese(key) ? word.hasPrefix(key) && word.count <= key.count + 3 : isChinese(key) ? word.contains(key) : word.hasPrefix(key) } }
    }
    private static func fold(_ text: String) -> String { text.lowercased().replacingOccurrences(of: "ё", with: "е") }
    private static func words(_ text: String) -> [String] { text.split { !$0.isLetter && !$0.isNumber }.map(String.init) }
    private static func isChinese(_ text: String) -> Bool { text.unicodeScalars.contains { (0x3400...0x9FFF).contains($0.value) } }

    /// «Гостиной» — «гостиная», «кухне» — «кухня»: одна основа.
    private static func same(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard a.count > 3, b.count > 3 else { return isChinese(a) && a.contains(b) }
        let head = max(3, min(a.count, b.count) - 2)
        return a.prefix(head) == b.prefix(head) && abs(a.count - b.count) <= 3
    }

    private static func stem(_ word: String) -> String { word.count > 4 ? String(word.prefix(max(4, word.count - 2))) : word }
}
