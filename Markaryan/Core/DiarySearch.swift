import Foundation

// MARK: - Дневник: поиск по словам и дни
// «Кто обещал дверь?» находит «Рустем привезёт двери 28‑го»: вопросительные слова и предлоги не ищем, остальное — по основе слова.

enum DiarySearch {
    /// Слова, по которым не ищут.
    private static let quiet: Set<String> = ["кто", "что", "где", "когда", "куда", "как", "какой", "какая", "какие", "какую", "сколько", "почему", "зачем", "или", "ли", "мы", "вы", "я", "он", "она",
                                             "они", "был", "была", "было", "были", "это", "этот", "про", "для", "под", "над", "при", "без", "обещал", "обещала", "обещали", "решили", "договорились",
                                             "сказал", "сказала", "who", "what", "when", "where", "how", "did", "the", "and", "for", "about", "promised", "said", "we", "was"]

    /// Основы слов запроса; пусто — искать нечего.
    static func stems(_ text: String) -> [String] { words(text).filter { !quiet.contains($0) }.map(stem) }

    private static func words(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "ё", with: "е").split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count > 1 || !letter($0) }
    }

    /// Одна буква русского или латинского письма — не слово; цифра и иероглиф — слово.
    private static func letter(_ word: String) -> Bool {
        word.unicodeScalars.allSatisfy { ($0.isASCII && !(48...57).contains($0.value)) || (0x400...0x4FF).contains($0.value) }
    }

    /// «Двери», «дверь», «дверью» — «двер»; короткое слово и число — целиком.
    private static func stem(_ word: String) -> String {
        guard word.count > 4, !word.allSatisfy(\.isNumber) else { return word }
        return String(word.prefix(max(4, word.count - 2)))
    }

    /// Где нашлись все слова; таких нет — где нашлось больше всего. Порядок прежний: новые сверху.
    static func find(_ query: String, in entries: [DiaryEntry]) -> [DiaryEntry] {
        let wanted = stems(query)
        guard !wanted.isEmpty else {
            let plain = query.trimmingCharacters(in: .whitespacesAndNewlines)
            // Одни вопросы («кто?») ничего не ищут; просто пусто — всё.
            return plain.isEmpty ? entries : words(plain).isEmpty ? [] : entries
        }
        let scored = entries.map { entry -> (entry: DiaryEntry, hits: Int) in
            let there = words(entry.text)
            return (entry, wanted.filter { stem in there.contains { $0.hasPrefix(stem) } }.count)
        }
        let best = scored.map(\.hits).max() ?? 0
        return best == 0 ? [] : scored.filter { $0.hits == best }.map(\.entry)
    }

    struct Day: Identifiable, Equatable {
        let date: Date
        let entries: [DiaryEntry]
        var id: Date { date }
    }

    /// По дням, новые сверху; внутри дня — как записаны.
    static func days(_ entries: [DiaryEntry], calendar: Calendar = .current) -> [Day] {
        Dictionary(grouping: entries) { calendar.startOfDay(for: $0.date) }
            .map { Day(date: $0.key, entries: $0.value.sorted { $0.date > $1.date }) }
            .sorted { $0.date > $1.date }
    }
}
