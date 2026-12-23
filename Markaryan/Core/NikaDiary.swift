import Foundation

// MARK: - Дневник Ники: что случилось с её видом и с экраном под ней
// Последние 50 переходов — только в памяти: время, событие без слов человека, вид до и после, место до и через полторы секунды.
// Место сменилось, а дверь (NikaDoor) его не трогала, — строка «экран ушёл сам»: так видно случай, который иначе не повторить.
// Уходит только вместе с письмом «Написать нам». Проверка — Tests/NikaStage.

@MainActor final class NikaDiary {
    static let shared = NikaDiary()

    struct Entry: Equatable {
        var at: TimeInterval
        var event: String
        var from: NikaStage.Size
        var to: NikaStage.Size
        var place: String
        /// Место через полторы секунды; nil — ещё не смотрели.
        var after: String?
        /// Экран меняла дверь — по просьбе.
        var asked = false
        /// Экран сменился, а просьбы открыть не было.
        var slipped: Bool { !asked && after != nil && after != place }
    }

    static let limit = 50
    static let lookAgain: TimeInterval = 1.5
    private(set) var entries: [Entry] = []
    private var doorAt: TimeInterval = -.infinity

    /// Записать событие, если от него что‑то могло измениться. `place` — ключ верхнего места сейчас.
    func note(_ event: NikaStage.Event, from: NikaStage, to: NikaStage, at now: TimeInterval, place: @escaping @MainActor () -> String) {
        guard from.size != to.size || Self.matters(event) else { return }
        let entry = Entry(at: now, event: Self.name(event), from: from.size, to: to.size, place: place())
        entries.append(entry)
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.lookAgain))
            self?.look(entry.at, place())
        }
    }

    /// Прошло полторы секунды: где человек теперь.
    func look(_ at: TimeInterval, _ place: String) {
        guard let index = entries.lastIndex(where: { $0.at == at }) else { return }
        entries[index].after = place
        entries[index].asked = doorAt >= at - 1 && doorAt <= at + Self.lookAgain
    }

    /// Дверь меняет экран — по просьбе открыть, «назад» или «закрой смету».
    func door(at now: TimeInterval = Date().timeIntervalSinceReferenceDate) { doorAt = now }

    /// Для письма в поддержку: без слов человека и без данных объекта.
    var text: String {
        entries.map { entry in
            var line = Self.clock(entry.at) + " " + entry.event + ": \(entry.from) → \(entry.to), " + entry.place
            if let after = entry.after, after != entry.place { line += " → " + after }
            return entry.slipped ? line + " — экран ушёл сам" : line
        }.joined(separator: "\n")
    }

    /// К письму о Нике — или если экран при ней ушёл сам: последние строки, сколько влезет. О другом — пусто.
    func letter(about text: String, feature: String?, limit: Int = 700) -> String {
        let words = text.lowercased()
        let about = feature == "helper" || ["ник", "помощни", "голос", "nika", "assistant", "voice"].contains { words.contains($0) }
        guard !entries.isEmpty, about || entries.contains(where: \.slipped) else { return "" }
        var lines: [Substring] = [], total = 0
        for line in self.text.split(separator: "\n").reversed() {
            total += line.count + 1
            if total > limit { break }
            lines.append(line)
        }
        return "\n\n" + lines.reversed().joined(separator: "\n")
    }

    private static func clock(_ at: TimeInterval) -> String {
        let seconds = Int(at.rounded(.down)) % 86_400
        return String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }

    private static func matters(_ event: NikaStage.Event) -> Bool {
        switch event {
        case .fold, .close, .wish, .opening, .siri, .away, .back: return true
        default: return false
        }
    }

    /// Имя события без сказанного: «opening», «wish back», «away phone».
    static func name(_ event: NikaStage.Event) -> String {
        let whole = String(describing: event)
        let head = String(whole.prefix { $0 != "(" })
        switch event {
        case .wish(let wish): return head + " " + String(String(describing: wish).prefix { $0 != "(" })
        case .away(let why), .back(let why): return head + " " + String(describing: why)
        case .did(let did, _, _, _, _): return head + " " + String(describing: did)
        default: return head
        }
    }
}
