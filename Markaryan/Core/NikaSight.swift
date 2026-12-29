import Foundation

// MARK: - Что видит Ника
// С каждой просьбой ей уходит: что человек загрузил на этом экране (файлы — с содержимым), какая функция ждёт запуска и с
// каким заданием, что на экране написано. Здесь — только слова и пределы, без экрана и камеры; проверяется тестами (Tests/NikaSight).

enum NikaSight {
    /// Загруженное: файл или фото.
    struct Item: Equatable, Sendable {
        var name: String
        var isPhoto: Bool
        /// Что это, коротко: «таблица Excel, строк 84», «3 листа».
        var note = ""
        /// Содержимое словами: текст файла или надписи на фото.
        var text = ""
    }

    /// Функция на экране, которую ещё не запустили.
    struct Task: Equatable, Sendable {
        var title: String
        /// «4 кредита», «бесплатно»; nil — цену ещё не знаем.
        var price: String?
        var wish = ""
        /// Почему начать нельзя.
        var blocked: String?
        var running = false
    }

    /// Сколько знаков уходит на сервер (LIMITS.sight в assistant.js) и сколько из них — надписям экрана.
    static let limit = 9_000, screenLimit = 2_400

    static func report(items: [Item], task: Task?, screen: [String], limit: Int = limit) -> String {
        var parts: [String] = []
        if let task { parts.append(line(task)) }
        let words = screen.isEmpty ? "" : clip("На экране написано: " + screen.joined(separator: " · "), screenLimit)
        if !items.isEmpty {
            // Свежее — первым и подробнее: о нём, скорее всего, и речь.
            var left = max(600, limit - words.count - parts.reduce(0) { $0 + $1.count + 2 } - 40)
            var list: [String] = []
            for (index, item) in items.enumerated() {
                let share = index == items.count - 1 ? left : left * 2 / 3
                let text = describe(item, number: index + 1, limit: share)
                list.append(text)
                left -= text.count + 1
                if left < 200 { break }
            }
            if list.count < items.count { list.append("И ещё: " + items.dropFirst(list.count).map(\.name).joined(separator: ", ")) }
            parts.append("Человек загрузил:\n" + list.joined(separator: "\n"))
        }
        if !words.isEmpty { parts.append(words) }
        return clip(parts.joined(separator: "\n\n"), limit)
    }

    private static func line(_ task: Task) -> String {
        var text = "Функция на экране: «\(task.title)», " + (task.running ? "сейчас работает." : "ещё не запущена.")
        if let price = task.price { text += " Цена: \(price)." }
        text += task.wish.isEmpty ? " Задания пока нет." : " Задание: «\(clip(task.wish, 1_500))»."
        if let blocked = task.blocked, !task.running { text += " Начать пока нельзя: \(blocked)." }
        return text
    }

    private static func describe(_ item: Item, number: Int, limit: Int) -> String {
        let head = "\(number)) " + (item.isPhoto ? "Фото" : "Файл") + " «\(item.name)»" + (item.note.isEmpty ? "" : ", " + item.note) + "."
        let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return clip(head, limit) }
        let room = limit - head.count - 40
        guard room > 80 else { return clip(head, limit) }
        let whole = text.count <= room
        let body = whole ? text : String(text.prefix(room))
        return head + (item.isPhoto ? " Надписи на фото:\n" : whole ? " Содержимое:\n" : " Начало содержимого:\n") + body
    }

    private static func clip(_ text: String, _ limit: Int) -> String { text.count > limit ? String(text.prefix(max(0, limit - 1))) + "…" : text }

    /// Надписи с экрана по порядку: без часов и заряда сверху, без повторов и обрывков в один знак.
    static func tidy(_ lines: [String]) -> [String] {
        var seen: Set<String> = [], out: [String] = []
        for raw in lines {
            let line = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard line.count > 1 || line.first?.isNumber == true else { continue }
            if out.count < 2, line.range(of: #"^\d{1,2}[:.]\d{2}( ?[AP]M)?$"#, options: .regularExpression) != nil { continue }
            guard seen.insert(line.lowercased()).inserted else { continue }
            out.append(line)
        }
        return out
    }

    /// Человек объекта: на сервер вместо имени уходит роль.
    struct Person: Equatable, Sendable {
        var name: String
        var role: String
    }

    /// Надписи без личного: строки с телефоном, почтой и адресом объекта не уходят, люди названы ролью.
    static func covered(_ lines: [String], people: [Person], address: String = "") -> [String] {
        let place = fold(address)
        var known: [String: (rest: Set<String>, role: String)] = [:]
        for person in people {
            let parts = person.name.split { !$0.isLetter }.map { fold(String($0)) }
            guard let first = parts.first, first.count > 2 else { continue }
            known[first] = ((known[first]?.rest ?? []).union(parts.dropFirst()), person.role)
        }
        return lines.compactMap { line in
            let text = fold(line)
            // Адрес на экране переносится: на строке может быть и его часть.
            if place.count > 4, text.contains(place) || text.count > 4 && place.contains(text) { return nil }
            if text.contains("@") { return nil }
            if let phone = text.range(of: #"\d[\d ()\-‑]{8,}\d"#, options: .regularExpression), text[phone].filter(\.isNumber).count > 9 { return nil }
            var out: [String] = [], tail: Set<String> = []
            for word in line.split(separator: " ") {
                let bare = fold(word.trimmingCharacters(in: CharacterSet.letters.inverted))
                // Фамилия вслед за именем — тот же человек.
                if tail.contains(bare) { continue }
                tail = known[bare]?.rest ?? []
                out.append(known[bare]?.role ?? String(word))
            }
            return out.joined(separator: " ")
        }
    }

    private static func fold(_ text: String) -> String { text.lowercased().replacingOccurrences(of: "ё", with: "е") }

    /// Просят посмотреть: вместе с просьбой уходит и картинка — загруженное фото или сам экран.
    static func asksToLook(_ phrase: String) -> Bool {
        let text = " " + fold(phrase) + " "
        return ["види", "видно", "посмотр", "глян", "взгляни", "экран", "фото", "картин", "снимк", "на рисунк", "что это", "что тут", "что здесь", "это что",
                " see ", "look", "screen", "photo", "picture", "image", "what is this", "what's this",
                " ves ", "mira", "pantalla", "foto", "imagen", "que es esto", "qué es esto",
                "看", "屏幕", "照片", "图片", "这是什么"].contains { text.contains($0) }
    }

    /// Дописать к заданию: предложения через точку, повтор — один раз.
    static func adding(_ more: String, to wish: String) -> String {
        let old = wish.trimmingCharacters(in: .whitespacesAndNewlines), new = more.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !old.isEmpty else { return new }
        guard !new.isEmpty, !old.lowercased().contains(new.lowercased()) else { return old }
        let ended = old.last.map { ".!?…。".contains($0) } ?? false
        return old + (ended ? " " : ". ") + new.prefix(1).uppercased() + new.dropFirst()
    }

    /// Предел задания — столько же берёт сервер.
    static let wishLimit = 1_500

    /// Задание в просьбе к ИИ. Подсказка не для глаз — всегда по‑русски, как и остальные.
    static func instruction(_ wish: String) -> String {
        let clean = wish.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "" }
        return "\n\nЗАДАНИЕ ЧЕЛОВЕКА — он сказал его до начала работы, учти обязательно (формат ответа не меняй): «\(clean.prefix(wishLimit))»"
    }
}
