import Foundation

// MARK: - «Сказал, разошлось»: одна фраза — каждому своя задача
// «Артём завтра плитка, а Самвел пусть привезёт клей» — две задачи. Делим там, где назвали другого человека команды; день, если его у
// второго не назвали, — тот же. Одного человека или никого — это обычная задача одной строкой (TaskPhrase). Проверка — Tests/NikaDeed.

extension TaskPhrase {
    /// Меньше двух — делить нечего.
    static func split(_ text: String, people: [String], now: Date = Date(), calendar: Calendar = .current) -> [TaskPhrase] {
        guard people.count > 1 else { return [] }
        let words = tokens(text)
        // Где назвали человека: в начале, после запятой, точки или «а», «и» — а не «встретить Олега».
        var cuts: [(at: String.Index, end: String.Index, person: Int)] = []
        for (index, word) in words.enumerated() {
            let clean = String(text[word]).trimmingCharacters(in: CharacterSet(charactersIn: ",.;:!—–-"))
            guard clean.count >= 3, clean.first?.isUppercase == true || NikaPeople.isName(clean) else { continue }
            let found = NikaPeople.find(clean, in: people)
            guard found.count == 1, let person = found.first else { continue }
            let before = index == 0 ? nil : String(text[words[index - 1]])
            let opens = before.map { [",", ".", ";", "!"].contains(String($0.suffix(1))) || joints.contains(plain($0)) } ?? true
            // «Олег и Самвел…» — двое на одно дело: второе имя сразу за первым.
            guard opens, cuts.last.map({ $0.person != person }) ?? true else { continue }
            cuts.append((word.lowerBound, word.upperBound, person))
        }
        guard cuts.count > 1, cuts[0].at == words.first?.lowerBound || words.first.map({ joints.contains(plain(String(text[$0]))) }) == true else { return [] }
        var out: [TaskPhrase] = [], day: Date?
        for (index, cut) in cuts.enumerated() {
            let end = index + 1 < cuts.count ? cuts[index + 1].at : text.endIndex
            var rest = trimmed(String(text[cut.end..<end]))
            // Сняли «а», «и» перед следующим именем и «пусть», «надо» перед делом.
            rest = drop(rest, tail: joints)
            rest = drop(rest, head: helpers)
            guard !rest.isEmpty else { return [] }
            var phrase = TaskPhrase(rest, people: [], now: now, calendar: calendar)
            phrase.title = drop(phrase.title, head: helpers)
            phrase.title = phrase.title.prefix(1).uppercased() + phrase.title.dropFirst()
            guard !phrase.title.isEmpty else { return [] }
            phrase.person = cut.person
            // День — общий, а час у каждого свой: «Артёму в девять» не значит, что и Самвелу.
            if phrase.due == nil { phrase.due = day } else { day = phrase.due.map { calendar.startOfDay(for: $0) } }
            out.append(phrase)
        }
        return out
    }

    /// То же делами Ники: у каждого своя задача. Вопрос («Артём придёт завтра, а Самвел?») — не поручение.
    static func deeds(_ text: String, people: [String], now: Date = Date(), calendar: Calendar = .current) -> [NikaDeed] {
        guard !text.contains(where: { "?？".contains($0) }) else { return [] }
        return split(text, people: people, now: now, calendar: calendar).compactMap { phrase in
            guard let person = phrase.person else { return nil }
            let when = phrase.due.map { due -> NikaWhen in
                let clock = calendar.dateComponents([.hour, .minute], from: due)
                return NikaWhen(day: calendar.startOfDay(for: due), minutes: phrase.timed ? (clock.hour ?? 0) * 60 + (clock.minute ?? 0) : nil)
            }
            return .task(phrase.title, when: when, who: people[person])
        }
    }

    private static let joints: Set<String> = ["а", "и", "ещё", "еще", "потом", "также", "and", "then", "y", "luego"]
    private static let helpers: Set<String> = ["пусть", "надо", "нужно", "должен", "должна", "чтобы", "чтоб", "to", "should", "must", "needs", "que", "debe"]

    private static func plain(_ word: String) -> String { word.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ",.;:!—–- ")) }
    private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:!—–-\n")) }

    private static func drop(_ text: String, head: Set<String>) -> String {
        var words = text.split(separator: " ").map(String.init)
        while let first = words.first, head.contains(plain(first)) { words.removeFirst() }
        return trimmed(words.joined(separator: " "))
    }

    private static func drop(_ text: String, tail: Set<String>) -> String {
        var words = text.split(separator: " ").map(String.init)
        while let last = words.last, tail.contains(plain(last)) { words.removeLast() }
        return trimmed(words.joined(separator: " "))
    }

    private static func tokens(_ text: String) -> [Range<String.Index>] {
        var out: [Range<String.Index>] = [], start: String.Index?
        var index = text.startIndex
        while index < text.endIndex {
            if text[index].isWhitespace { if let from = start { out.append(from..<index); start = nil } } else if start == nil { start = index }
            index = text.index(after: index)
        }
        if let from = start { out.append(from..<text.endIndex) }
        return out
    }
}
