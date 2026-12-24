import Foundation

// MARK: - Задача одной строкой, как говорят: «Завтра купить затирку», «Олегу в пятницу в 10 забрать ключи»
// Срок находит `NikaWhen`, человека — `NikaPeople` среди команды объекта. Остальное — название. Проверка — Tests/NikaDeed.

struct TaskPhrase: Equatable {
    var title: String
    /// nil — срок не назвали.
    var due: Date?
    /// Назвали и час.
    var timed = false
    /// Номер человека в списке; nil — никому или таких двое.
    var person: Int?

    init(_ text: String, people: [String], now: Date = Date(), calendar: Calendar = .current) {
        let whole = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let hit = NikaWhen.find(in: whole, now: now, calendar: calendar)
        var rest = hit?.rest ?? whole
        if let hit, !rest.isEmpty {
            due = hit.when.due(calendar)
            timed = hit.when.minutes != nil
        } else {
            rest = whole
        }
        if let (index, left) = Self.person(rest, people) {
            person = index
            rest = left
        }
        title = rest.prefix(1).uppercased() + rest.dropFirst()
    }

    /// Имя первым словом: «Олегу забрать ключи», «Олег, забрать ключи». «Олег приедет в пять» — это про Олега, а не ему.
    private static func person(_ text: String, _ people: [String]) -> (Int, String)? {
        let end = text.firstIndex { !$0.isLetter && $0 != "-" } ?? text.endIndex
        let word = String(text[..<end]), left = text[end...].trimmingCharacters(in: CharacterSet(charactersIn: " ,:—–-"))
        guard word.count >= 3, !left.isEmpty else { return nil }
        let found = NikaPeople.find(word, in: people)
        guard found.count == 1, let index = found.first else { return nil }
        let addressed = end < text.endIndex && ",:—–".contains(text[end]) || text[end...].hasPrefix(" — ") || text[end...].hasPrefix(" - ")
        // Дательный падеж: слово не совпадает с именем, как оно записано.
        func plain(_ value: String) -> String { value.lowercased().replacingOccurrences(of: "ё", with: "е") }
        let named = people[index].split { !$0.isLetter }.contains { plain(String($0)) == plain(word) } || plain(NikaPeople.title(word)) == plain(word)
        return addressed || !named ? (index, left) : nil
    }
}
