import Foundation

// MARK: - «Хватит ли денег до конца», «Платить за сделанное» и слова «кому отдал»
//
// Прогноз — не гадание: берём план статей и то, как вы уже тратили. Закрытые статьи вышли дороже плана — значит, и остальные,
// скорее всего, тоже. Данных мало — так и говорим. Только Foundation: проверяется Tests/Money.

struct MoneyForecast: Equatable {
    enum Verdict: Equatable {
        /// Сравнивать не с чем: нет бюджета или плана.
        case unknown
        /// Хватает до конца, останется столько.
        case fits(Double)
        /// Не хватит столько.
        case short(Double)
    }

    let verdict: Verdict
    /// Сколько выйдет всего.
    let total: Double
    /// Во сколько раз закрытые статьи вышли дороже плана; 1 — ровно или судить рано.
    let pace: Double
    /// Когда при нынешнем темпе кончатся деньги; nil — темпа ещё не видно или хватает.
    let runsOut: Date?
    /// На что не хватит: статьи без трат, которые покупают последними.
    let atRisk: [String]
    /// Бюджет уже потрачен: дня, когда кончатся деньги, впереди нет.
    var isSpent = false

    /// Темп считаем за последние шесть недель и не раньше, чем набралось две недели трат.
    static let window: TimeInterval = 42 * 86_400
    static let least: TimeInterval = 14 * 86_400

    static func make(_ ledger: MoneyLedger, cap: Double, now: Date = Date(), calendar: Calendar = .current) -> MoneyForecast {
        let items = ledger.items.filter(\.included)
        let planned = items.reduce(0) { $0 + $1.planned }, spent = items.reduce(0) { $0 + $1.actual }
        guard cap > 0, planned > 0 else { return MoneyForecast(verdict: .unknown, total: spent, pace: 1, runsOut: nil, atRisk: []) }
        // Закрытой считаем статью, где потрачено не меньше девяти десятых плана.
        let done = items.filter { $0.planned > 0 && $0.actual >= $0.planned * 0.9 }
        let donePlan = done.reduce(0) { $0 + $1.planned }
        let ratio = donePlan > 0 ? done.reduce(0) { $0 + $1.actual } / donePlan : 1
        // Одна статья — ещё не правило: ждём двух и хотя бы шестой части плана.
        let pace = done.count >= 2 && donePlan * 6 >= planned ? min(max(ratio, 1), 1.5) : 1
        let rest = items.reduce(0) { sum, item in done.contains { $0.id == item.id } ? sum : sum + max(0, item.planned - item.actual) * pace }
        // Платёж по договору своей статьёй — это работы из плана, а не траты сверх него.
        let apart = items.filter { $0.planned == 0 && $0.id.hasPrefix(SpendBook.paymentPrefix) }.reduce(0) { $0 + $1.actual }
        let total = spent + max(0, rest - apart)
        let spare = cap - total
        guard spare < -max(1_000, cap * 0.005) else {
            return MoneyForecast(verdict: .fits(max(0, spare)), total: total, pace: pace, runsOut: nil, atRisk: [])
        }
        var gap = -spare, risk: [String] = []
        for item in items.reversed() where gap > 0 && item.actual < SpendBook.noise && item.planned > 0 {
            risk.append(item.title)
            gap -= item.planned * pace
        }
        return MoneyForecast(verdict: .short(-spare), total: total, pace: pace, runsOut: runsOut(ledger, left: cap - spent, now: now), atRisk: risk, isSpent: spent >= cap)
    }

    private static func runsOut(_ ledger: MoneyLedger, left: Double, now: Date) -> Date? {
        let dated = ledger.money.spends.filter { spend in spend.date.map { $0 <= now && now.timeIntervalSince($0) <= window } ?? false }
        guard left > 0, let first = dated.compactMap(\.date).min(), now.timeIntervalSince(first) >= least else { return nil }
        let perSecond = dated.reduce(0) { $0 + $1.amount } / now.timeIntervalSince(first)
        guard perSecond > 0 else { return nil }
        let date = now.addingTimeInterval(left / perSecond)
        return date.timeIntervalSince(now) < 2 * 365 * 86_400 ? date : nil
    }

    /// Когда предупредить уведомлением: за месяц до того, как деньги кончатся, — а если меньше месяца или уже кончились, в ближайшие 11:00.
    func notice(now: Date = Date(), calendar: Calendar = .current) -> Date? {
        guard case .short = verdict else { return nil }
        let next = calendar.nextDate(after: now, matching: DateComponents(hour: 11, minute: 0, second: 0), matchingPolicy: .nextTime)
        guard let runsOut else { return isSpent ? next : nil }
        let early = calendar.date(byAdding: .month, value: -1, to: runsOut).flatMap { calendar.date(bySettingHour: 11, minute: 0, second: 0, of: $0) }
        guard let early, early > now else { return next }
        return early
    }

    /// По месяцам, новые первыми: «декабрь — 214 000 ₽, больше всего „Отделка“». Для Ники: «сколько я потратил в декабре».
    static func months(_ ledger: MoneyLedger, calendar: Calendar = .current) -> [(month: Date, sum: Double, most: String)] {
        var sums: [Date: [String: Double]] = [:]
        for spend in ledger.money.spends {
            guard let date = spend.date, let month = calendar.dateInterval(of: .month, for: date)?.start else { continue }
            sums[month, default: [:]][ledger.item(spend.itemID)?.title ?? "", default: 0] += spend.amount
        }
        return sums.map { month, parts in
            (month, parts.values.reduce(0, +), parts.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? "")
        }.sorted { $0.0 > $1.0 }
    }
}

// MARK: - «Платить за сделанное»

/// Сколько честно заплатить человеку сейчас: по его работам и задачам, а не на глаз.
struct FairPay: Equatable {
    /// Дело человека: сколько в нём сделано (0…1) и сколько оно весит (дни работы; у задачи — один).
    struct Job: Equatable {
        var share: Double
        var weight: Double
        init(share: Double, weight: Double = 1) { self.share = min(max(share, 0), 1); self.weight = max(weight, 0.1) }
    }

    /// Сделано, 0…1.
    let share: Double
    /// Дел всего и закончено.
    let jobs: Int
    let done: Int
    /// За всё вместе по договору и сколько уже отдали.
    let full: Double
    let paid: Double
    /// Заплатить сейчас; 0 — уже заплатили за сделанное или больше.
    let due: Double

    /// `lines` — платежи этого человека, `hold` — сколько процентов оставляем до исправления. nil — судить не по чему.
    static func make(_ jobs: [Job], lines: [PaymentLine]) -> FairPay? {
        let full = lines.reduce(0) { $0 + $1.full }, weight = jobs.reduce(0) { $0 + $1.weight }
        guard full > 0, weight > 0, jobs.contains(where: { $0.share > 0 }) else { return nil }
        let share = jobs.reduce(0) { $0 + $1.share * $1.weight } / weight
        let paid = lines.reduce(0) { $0 + $1.paid }, held = lines.filter { !$0.isPaid }.reduce(0) { $0 + $1.held }
        let due = max(0, min(full * share, full - held) - paid)
        return FairPay(share: share, jobs: jobs.count, done: jobs.filter { $0.share >= 0.999 }.count, full: full, paid: paid, due: (due / 100).rounded(.down) * 100)
    }
}

// MARK: - «Отдал Артёму двадцать тысяч за плитку»

enum SpendPhrase {
    /// Кому и за что: имя ищем среди людей объекта («Артёму» — Артём), «за что» — после «за» или «на».
    static func read(_ phrase: String, people: [String]) -> (who: String?, what: String) {
        let words = phrase.split { $0 == " " || $0 == "," || $0 == "." || $0 == "!" }.map(String.init)
        let plain = words.map(normal)
        let who = people.filter { person in
            // «Артём, плиточник», «Сергей Петров»: узнаём по имени, а не по фамилии однофамильца.
            guard let name = person.split(whereSeparator: { $0 == " " || $0 == "," }).first.map({ stem(normal(String($0))) }), name.count >= 3 else { return false }
            return plain.contains { word in word.hasPrefix(name) && word.count - name.count <= 3 }
        }
        var what = ""
        if let at = plain.indices.last(where: { ["за", "на", "for"].contains(plain[$0]) }), at + 1 < words.count {
            let tail = words[(at + 1)...].filter { word in !word.contains(where: \.isNumber) && !["рублей", "рубля", "руб", "тысяч", "тысячи", "тыс", "₽"].contains(normal(word)) }
            what = tail.joined(separator: " ")
        }
        return (who.count == 1 ? who[0] : nil, what)
    }

    /// Часть просьбы, где говорят о деньгах: «отдал Артёму 20 тысяч и напомни Сергею про плитку» — без второй половины. Пусто — таких частей
    /// несколько: чьё имя к какой сумме, не угадываем.
    static func clause(_ phrase: String) -> String {
        let marked = phrase.replacingOccurrences(of: #"[;.!?]\s|\s(и|а также|потом|and|then|y|luego)\s"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        let parts = marked.components(separatedBy: "\n")
        guard parts.count > 1 else { return phrase }
        let paid = ["отдал", "заплат", "оплат", "потрат", "купил", "перевел", "paid", "spent", "gave", "bought", "pagu", "gast", "compr"]
        let own = parts.filter { part in part.split(separator: " ").contains { word in paid.contains { normal(String(word)).hasPrefix($0) } } }
        return own.count == 1 ? own[0] : ""
    }

    private static func normal(_ word: String) -> String { word.lowercased().replacingOccurrences(of: "ё", with: "е") }

    /// «артем» — «артем», «сергей» — «серге», «лена» — «лен»: падеж меняет конец имени.
    private static func stem(_ name: String) -> String {
        guard name.count > 3, let last = name.last, "аяйьео".contains(last) else { return name }
        return String(name.dropLast())
    }
}
