import Foundation

// MARK: - «Один запрос всем»: кому отправили и кто ответил
// Отметки — только на этом iPhone. Ответ узнаём по номеру: мастер вписывает его в предложение. Чистый Foundation (Tests/TenderHonest).

struct TenderAsk: Codable, Equatable {
    struct Person: Codable, Equatable, Identifiable {
        /// «+7XXXXXXXXXX».
        var phone: String
        var name: String
        var sentAt: Date
        var id: String { phone }
    }

    var people: [Person] = []

    /// Столько мастеров за раз: больше — и сравнивать трудно, и мастерам неинтересно.
    static let most = 5

    init(people: [Person] = []) { self.people = people }

    private enum CodingKeys: String, CodingKey { case people }
    init(from decoder: Decoder) throws { people = (try? decoder.container(keyedBy: CodingKeys.self).decode([Person].self, forKey: .people)) ?? [] }

    mutating func sent(_ phone: String, name: String, at date: Date = Date()) {
        if let index = people.firstIndex(where: { $0.phone == phone }) { people[index].sentAt = date } else { people.append(Person(phone: phone, name: name, sentAt: date)) }
    }

    func isSent(_ phone: String) -> Bool { people.contains { $0.phone == phone } }

    /// «Ответили 2 из 5». Прислал цену тот, кому ссылку передали из рук в руки, — он тоже в счёте.
    func answered(_ phones: [String]) -> (done: Int, of: Int) {
        let all = Set(phones)
        return (all.count, all.union(people.map(\.phone)).count)
    }

    // MARK: Кого предложить

    struct Candidate: Equatable, Identifiable {
        var phone: String
        var name: String
        /// Коды специальностей.
        var trades: Set<String> = []
        /// Моя оценка, 1–5.
        var rating: Int? = nil
        var lastAt: Date? = nil
        /// Из каталога «Проверено замерами».
        var isVerified = false
        var id: String { phone }

        func fits(_ need: Set<String>) -> Bool { trades.contains("general") || !trades.isDisjoint(with: need) }
    }

    /// Свои по делу, потом с хорошей оценкой, потом те, с кем говорили недавно. Один номер — один человек.
    static func ranked(_ list: [Candidate], trades: Set<String>) -> [Candidate] {
        var seen = Set<String>()
        return list.filter { seen.insert($0.phone).inserted }.enumerated().sorted { a, b in
            let x = a.element, y = b.element
            if x.fits(trades) != y.fits(trades) { return x.fits(trades) }
            if (x.rating ?? 3) != (y.rating ?? 3) { return (x.rating ?? 3) > (y.rating ?? 3) }
            if x.isVerified != y.isVerified { return !x.isVerified }
            let when = (x.lastAt ?? .distantPast, y.lastAt ?? .distantPast)
            return when.0 != when.1 ? when.0 > when.1 : a.offset < b.offset
        }.map(\.element)
    }

    /// Кого отметить сразу: по делу и не с плохой оценкой.
    static func picked(_ list: [Candidate], trades: Set<String>) -> [String] {
        Array(list.filter { $0.fits(trades) && ($0.rating ?? 3) >= 3 }.prefix(most).map(\.phone))
    }
}
