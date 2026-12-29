import Foundation

// MARK: - Щиток на фото: где какой автомат и какой поднять
//
// На фото читаются надписи корпусов («C16», «В25») — по ним находятся автоматы и их места. Чья это линия, на корпусе не написано: имена
// подсказывает схема щитка или наклейки рядом, а верные ставит человек — один раз. Чистый Foundation (Tests/Engineering).

struct PanelShot: Codable, Equatable {
    struct Mark: Codable, Equatable, Identifiable {
        var id = UUID()
        /// Середина автомата и его размер в долях фото, y — вниз.
        var x: Double
        var y: Double
        var width: Double
        var height: Double
        /// Номинал с корпуса, А; nil — не прочитался или отметили пальцем.
        var rating: Int?
        /// Что он выключает — словами человека. Пусто — ещё не подписан.
        var name = ""
        /// Имя подставило приложение: человек его ещё не подтвердил.
        var guessed = false
    }

    /// Имя файла снимка в папке щитков.
    var picture: String
    var takenAt = Date()
    var marks: [Mark] = []

    // MARK: Надписи с корпусов

    /// Прочитанный кусок текста и его рамка в долях фото (y — вниз).
    struct Word: Equatable {
        var text: String
        var x: Double
        var y: Double
        var width: Double
        var height: Double
        var midX: Double { x + width / 2 }
        var midY: Double { y + height / 2 }
    }

    static let ratings: Set<Int> = [6, 10, 13, 16, 20, 25, 32, 40, 50, 63, 80, 100]

    /// Номинал из надписи: «C16», «С 25» русскими буквами, «B10». Просто «16» без буквы — не номинал: числа на щитке есть и другие.
    static func rating(_ text: String) -> Int? {
        let latin = text.uppercased().map { c -> Character in ["С": "C", "В": "B", "О": "0", "O": "0"][c] ?? c }
        // Пробел отделяет номинал от марки: «ABB C32», а внутри самого номинала его пропускаем — «С 25».
        let chars = Array(latin)
        for i in chars.indices where "BCD".contains(chars[i]) {
            guard i == 0 || !chars[i - 1].isLetter && !chars[i - 1].isNumber else { continue }
            var digits = ""
            var j = i + 1
            while j < chars.count, chars[j] == " " { j += 1 }
            while j < chars.count, chars[j].isNumber, digits.count < 3 { digits.append(chars[j]); j += 1 }
            if j < chars.count, chars[j].isLetter && chars[j] != "A" && chars[j] != "А" { continue }
            if let value = Int(digits), ratings.contains(value) { return value }
        }
        return nil
    }

    /// Автоматы по надписям: каждая «C16» — свой корпус. Ширина корпуса — по шагу между соседями.
    static func marks(_ words: [Word]) -> [Mark] {
        var found: [Mark] = []
        for word in words.sorted(by: { $0.width * $0.height > $1.width * $1.height }) {
            guard let value = rating(word.text) else { continue }
            // Один корпус читается дважды — крупно и мелко.
            guard !found.contains(where: { abs($0.x - word.midX) < max(word.width, $0.width) * 0.8 && abs($0.y - word.midY) < max(word.height, $0.height) * 2.5 }) else { continue }
            found.append(Mark(x: word.midX, y: word.midY, width: word.width, height: word.height, rating: value))
        }
        let rows = rows(found)
        var out: [Mark] = []
        for row in rows {
            let steps = zip(row, row.dropFirst()).map { $1.x - $0.x }.filter { $0 > 0.004 }.sorted()
            let step = steps.isEmpty ? max(0.06, (row.first?.width ?? 0.05) * 1.6) : steps[steps.count / 2]
            out += row.map { mark in
                var mark = mark
                mark.width = min(0.3, step * 0.94)
                mark.height = min(0.5, max(step * 2.2, mark.height * 3))
                return mark
            }
        }
        return out
    }

    // MARK: Ряды и слова

    /// Ряды сверху вниз, в ряду — слева направо. Щиток снимают чуть наискось: сосед ниже на треть корпуса — тот же ряд.
    static func rows(_ marks: [Mark]) -> [[Mark]] {
        var rows: [[Mark]] = []
        for mark in marks.sorted(by: { $0.y < $1.y }) {
            let reach = max(0.03, mark.height * 0.6)
            if let index = rows.firstIndex(where: { row in
                guard let near = row.min(by: { abs($0.x - mark.x) < abs($1.x - mark.x) }) else { return false }
                return abs(near.y - mark.y) < max(reach, near.height * 0.6)
            }) { rows[index].append(mark) } else { rows.append([mark]) }
        }
        return rows.map { $0.sorted { $0.x < $1.x } }.sorted { a, b in
            a.reduce(0) { $0 + $1.y } / Double(a.count) < b.reduce(0) { $0 + $1.y } / Double(b.count)
        }
    }

    /// Который слева (с единицы) и какой ряд из скольких.
    struct Spot: Equatable {
        var place: Int
        var row: Int
        var rows: Int
        /// Автоматов в ряду.
        var count: Int
    }

    func spot(_ id: UUID) -> Spot? {
        let rows = Self.rows(marks)
        for (index, row) in rows.enumerated() {
            if let at = row.firstIndex(where: { $0.id == id }) { return Spot(place: at + 1, row: index + 1, rows: rows.count, count: row.count) }
        }
        return nil
    }

    // MARK: Имена

    /// Подписи рядом с автоматом: наклейка в той же колонке, без номиналов и марок.
    static func captions(_ words: [Word], for marks: [Mark]) -> [UUID: String] {
        var out: [UUID: String] = [:]
        for word in words {
            let text = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard rating(text) == nil, text.count >= 3, text.count <= 24, text.filter(\.isLetter).count >= 3, isCaption(text) else { continue }
            let near = marks.filter { abs($0.x - word.midX) < $0.width * 0.6 && abs($0.y - word.midY) < $0.height * 1.2 }
            guard let mark = near.min(by: { abs($0.y - word.midY) < abs($1.y - word.midY) }), out[mark.id] == nil else { continue }
            out[mark.id] = text.prefix(1).uppercased() + text.dropFirst().lowercased()
        }
        return out
    }

    /// Похоже на подпись хозяина, а не на марку завода: есть знакомое слово.
    private static func isCaption(_ text: String) -> Bool {
        let t = text.lowercased()
        let known = ["кух", "свет", "розет", "ванн", "туал", "спал", "гост", "зал", "дет", "корид", "прих", "плит", "дух", "стир", "посуд", "бойл", "водонаг", "конд", "балк", "тепл", "тёпл",
                     "kitch", "light", "sock", "bath", "bed", "living", "hall", "oven", "hob", "wash", "dish", "boil", "cocina", "luz", "baño", "sala", "厨", "灯", "插座", "卫"]
        return known.contains { t.contains($0) }
    }

    /// Имена от схемы: порядок аппаратов тот же и номиналы сходятся хотя бы у двух третей. Не сошлось — пусто: чужой щиток не угадываем.
    static func names(_ marks: [Mark], ratings scheme: [(rating: Int, name: String)]) -> [UUID: String] {
        let list = rows(marks).flatMap { $0 }
        guard list.count == scheme.count, list.count >= 3 else { return [:] }
        let known = zip(list, scheme).filter { $0.0.rating != nil }
        let same = known.filter { $0.0.rating == $0.1.rating }.count
        guard !known.isEmpty, Double(same) / Double(known.count) >= 0.66 else { return [:] }
        return Dictionary(zip(list, scheme).map { ($0.id, $1.name) }, uniquingKeysWith: { a, _ in a })
    }

    /// Щиток сняли заново, а автоматов столько же: подписи остаются на своих местах — по рядам, слева направо. Номинал на месте
    /// другой — имя под вопросом.
    static func named(_ marks: [Mark], like old: [Mark]) -> [Mark] {
        let now = rows(marks).flatMap { $0 }, before = rows(old).flatMap { $0 }
        guard now.count == before.count else { return marks }
        let was = Dictionary(zip(now, before).map { ($0.id, $1) }, uniquingKeysWith: { a, _ in a })
        return marks.map { mark in
            guard let same = was[mark.id], !same.name.isEmpty else { return mark }
            var mark = mark
            mark.name = same.name
            mark.guessed = same.guessed || (mark.rating != nil && same.rating != nil && mark.rating != same.rating)
            return mark
        }
    }

    /// Подписанные линии — из них выбирают «что не работает».
    var named: [Mark] { Self.rows(marks).flatMap { $0 }.filter { !$0.name.isEmpty } }
}
