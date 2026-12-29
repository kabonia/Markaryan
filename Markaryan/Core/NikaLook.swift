import Foundation

// MARK: - «Как в спальне», «покажи фото труб», «что решили по затирке»
// Просьбы к тому, что объект уже помнит: отделка другой комнаты, снимки, записи. Здесь — только понять слова на телефоне, без сети;
// с сетью то же самое приходит инструментами `global.like`, `global.photo`, `global.recall`. Проверка — Tests/NikaDeed.

enum NikaLook {
    static func deed(_ raw: String, rooms: [String], current: String?) -> NikaDeed? {
        like(raw, rooms: rooms, current: current) ?? photo(raw) ?? recall(raw)
    }

    // MARK: Как в другой комнате

    /// «Покрась как в спальне», «сделай в гостиной пол как на кухне», “paint it like the bedroom”.
    private static func like(_ raw: String, rooms: [String], current: String?) -> NikaDeed? {
        guard !raw.contains("?"), !rooms.isEmpty else { return nil }
        let text = fold(raw)
        for mark in [" так же, как в ", " так же как в ", " такую же, как в ", " такие же, как в ", " такой же, как в ", " так же, как на ", " как в ", " как на ", " like in the ", " like the ", " as in the ", " same as the ", " como en el ", " como en la ", " como la ", " como el "] {
            guard let at = (" " + text).range(of: mark) else { continue }
            let line = " " + text, head = String(line[..<at.lowerBound]), tail = String(line[at.upperBound...])
            let words = tokens(head)
            guard words.contains(where: { word in verbs.contains { word.hasPrefix($0) } }), let from = room(tail, rooms) else { return nil }
            let target = words.contains(where: { ["здесь", "тут", "here", "aquí", "aqui"].contains($0) }) ? current : room(head, rooms) ?? current
            guard target != from else { return nil }
            return .like(from, room: target, surfaces: surfaces(head))
        }
        // «浴室做得和卧室一样»: образец — прямо перед «一样».
        guard let same = raw.range(of: "一样") else { return nil }
        let head = String(raw[..<same.lowerBound])
        guard let from = rooms.filter({ head.hasSuffix($0) }).max(by: { $0.count < $1.count }) else { return nil }
        let rest = head.dropLast(from.count), target = rooms.first { $0 != from && rest.contains($0) } ?? current
        return target == from ? nil : .like(from, room: target, surfaces: surfaces(raw))
    }
    private static let verbs = ["сдела", "покрас", "перекрас", "крас", "отдела", "постел", "полож", "покле", "повтор", "хочу", "пусть", "давай", "make", "paint", "do", "finish", "haz", "pinta", "pon"]

    /// Что повторить: назвали стены — только стены; ничего — всё.
    static func surfaces(_ text: String) -> [AssistantSurface] {
        let words = tokens(fold(text))
        func has(_ list: [String]) -> Bool { words.contains { word in list.contains { word.hasPrefix($0) } } }
        var out: [AssistantSurface] = []
        if has(["стен", "покрас", "перекрас", "крас", "обои", "покле", "wall", "paint", "pared", "pinta"]) || text.contains("墙") { out.append(.walls) }
        if words.contains(where: { ["пол", "полы", "пола"].contains($0) }) || has(["постел", "ламинат", "паркет", "floor", "suelo"]) || text.contains("地板") { out.append(.floor) }
        if has(["потол", "ceiling", "techo"]) || text.contains("天花板") { out.append(.ceiling) }
        return out
    }

    /// Комната, все слова имени которой названы: «в гостиной», «на кухне»; «спальня родителей» важнее «спальни».
    static func room(_ text: String, _ rooms: [String]) -> String? {
        let said = tokens(fold(text))
        return rooms.sorted { $0.count > $1.count }.first { room in
            let own = tokens(fold(room))
            return !own.isEmpty && own.allSatisfy { word in said.contains { same($0, word) } }
        }
    }

    private static func same(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard a.count > 3, b.count > 3 else { return false }
        return a.prefix(max(3, min(a.count, b.count) - 2)) == b.prefix(max(3, min(a.count, b.count) - 2)) && abs(a.count - b.count) <= 3
    }

    // MARK: Фото

    /// «Найди фото труб в гостиной», «покажи снимки до штукатурки», “find the photo of the pipes”. «Покажи фото» — это раздел.
    private static func photo(_ raw: String) -> NikaDeed? {
        // Иероглифы пишут слитно: «显示抹灰前的管道照片». «看看这张照片» — посмотреть на снимок, а не найти.
        if raw.contains("照片") {
            let rest = ["显示", "看", "找", "一下", "给我", "帮我", "请", "所有", "的", "和", "照片"].reduce(raw) { $0.replacingOccurrences(of: $1, with: "") }
            guard ["显示", "看", "找"].contains(where: raw.contains), rest.filter(\.isLetter).count >= 2, !["这", "文件", "相册"].contains(where: rest.contains) else { return nil }
            return .photo(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let words = tokens(fold(raw))
        guard words.count >= 3, words.count <= 14 else { return nil }
        let look = ["найди", "найдите", "покажи", "покажите", "отыщи", "поищи", "find", "show", "busca", "muestra"]
        let nouns = ["фото", "фотк", "фотограф", "снимк", "снимок", "photo", "picture", "foto"]
        guard let verb = words.firstIndex(where: look.contains), let noun = words.firstIndex(where: { word in nouns.contains { word.hasPrefix($0) } }), noun > verb, noun - verb <= 3 else { return nil }
        // «Покажи фото и файлы», «найди фото в галерее» — раздел и чужое место.
        let rest = words[(noun + 1)...].filter { !["и", "в", "на", "of", "the", "de", "la", "мне", "все"].contains($0) }
        guard !rest.isEmpty, !rest.contains(where: { word in ["файл", "галере", "объект", "отчет", "акт", "file", "gallery"].contains { word.hasPrefix($0) } }) else { return nil }
        return .photo(raw.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // MARK: Что решили

    /// «Что мы решили по затирке?», «кто обещал привезти двери?» — ищем в дневнике, задачах и замечаниях.
    private static func recall(_ raw: String) -> NikaDeed? {
        if ["怎么定的", "定了什么", "决定了什么", "怎么说好", "谁答应"].contains(where: raw.contains) { return .recall(raw.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let words = tokens(fold(raw))
        guard words.count >= 3, words.count <= 16 else { return nil }
        let decided = ["решили", "договорились", "договаривались", "обещал", "обещала", "обещали", "decide", "decided", "agreed", "promised", "acordamos", "decidimos", "quedamos", "prometió", "prometio"]
        guard words.contains(where: decided.contains), ["что", "кто", "когда", "как", "на", "о", "what", "who", "when", "did", "qué", "que", "quién", "напомни"].contains(words[0]) || raw.contains("?") else { return nil }
        return .recall(raw.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func fold(_ text: String) -> String { text.lowercased().replacingOccurrences(of: "ё", with: "е") }
    private static func tokens(_ text: String) -> [String] { text.split { !$0.isLetter && !$0.isNumber }.map(String.init) }
}
