import Foundation

// MARK: - «Утро за 30 секунд»: что сегодня, сколько платить, что решить вам
// Собирается из того, что уже записано в объекте, без ИИ и кредитов. Каждая страница — одна мысль, её же Ника говорит вслух.
// Проверка — Tests/Room.

struct MorningBrief: Equatable, Sendable {
    struct Work: Equatable, Sendable { var title: String; var place = ""; var start: Date; var end: Date; var done = false; var object: UUID? }
    struct Payment: Equatable, Sendable { var title: String; var amount: Double; var due: Date?; var object: UUID? }
    struct Weather: Equatable, Sendable { var low: Int; var high: Int; var advice: String? }

    /// Что показать под словами.
    enum Kind: String, Sendable { case day, works, money, waiting }

    struct Slide: Equatable, Identifiable, Sendable {
        var kind: Kind
        /// Уже переведено.
        var kicker: String
        var text: String
        /// О каком объекте речь, когда их несколько.
        var object: UUID?
        var id: String { kind.rawValue }
        var spoken: String { text }
    }

    var now = Date()
    var weather: Weather?
    var works: [Work] = []
    var payments: [Payment] = []
    /// Осталось в бюджете; nil — бюджет не задан или скрыт.
    var left: Double?
    /// Что ждёт решения, по важности, и объект первого.
    var waiting: [String] = []
    var waitingObject: UUID?
    /// Задачи со сроком сегодня: в 9:00 — с часом.
    var tasks: [String] = []
    var calendar = Calendar.current

    /// За сколько дней вперёд говорим о платежах.
    static let soon = 3

    /// `tr` — перевод, `money` — сумма, `date` — «четверг, 24 декабря», `day` — «27 дек.».
    func slides(tr: (String) -> String, money: (Double) -> String, date: (Date) -> String, day: (Date) -> String) -> [Slide] {
        [dayPage(tr, date), worksPage(tr, day), moneyPage(tr, money, day), waitingPage(tr)]
    }

    private var today: Date { calendar.startOfDay(for: now) }

    /// «Доброе утро», а после полудня — «Добрый день»: открыть можно когда угодно.
    var greeting: String {
        switch calendar.component(.hour, from: now) {
        case 4..<12: return "Доброе утро"
        case 12..<18: return "Добрый день"
        default: return "Добрый вечер"
        }
    }

    private func dayPage(_ tr: (String) -> String, _ date: (Date) -> String) -> Slide {
        var parts = [Self.capital(date(now)) + "."]
        if let weather {
            parts.append(String(format: tr("От %@ до %@."), Self.degrees(weather.low), Self.degrees(weather.high)))
            if let advice = weather.advice { parts.append(tr(advice)) }
        }
        return Slide(kind: .day, kicker: tr(greeting), text: parts.joined(separator: " "))
    }

    /// Работы, которые идут сегодня; их нет — ближайшая.
    private func worksPage(_ tr: (String) -> String, _ day: (Date) -> String) -> Slide {
        func name(_ work: Work) -> String { work.place.isEmpty ? work.title : work.title + " — " + work.place }
        let open = works.filter { !$0.done }
        let going = open.filter { calendar.startOfDay(for: $0.start) <= today && calendar.startOfDay(for: $0.end) >= today }.sorted { $0.end < $1.end }
        var text: String
        if going.isEmpty {
            text = tr("Работ по графику сегодня нет.")
            if let next = open.filter({ calendar.startOfDay(for: $0.start) > today }).min(by: { $0.start < $1.start }) {
                text += " " + String(format: tr("Следующая — %@: %@."), day(next.start), name(next))
            }
        } else {
            text = going.prefix(2).map(name).joined(separator: "; ") + "."
            if going.count > 2 { text += " " + String(format: tr("И ещё работ: %lld."), going.count - 2) }
            if let last = going.first, calendar.isDate(last.end, inSameDayAs: now) { text += " " + String(format: tr("Сегодня заканчиваем: %@."), last.title) }
        }
        let next = open.filter { calendar.startOfDay(for: $0.start) > today }.min { $0.start < $1.start }
        return Slide(kind: .works, kicker: tr("Сегодня на объекте"), text: text, object: (going.first ?? next)?.object)
    }

    private func moneyPage(_ tr: (String) -> String, _ money: (Double) -> String, _ day: (Date) -> String) -> Slide {
        let edge = calendar.date(byAdding: .day, value: Self.soon, to: today) ?? today
        let near = payments.filter { payment in payment.due.map { calendar.startOfDay(for: $0) <= edge } ?? false }.sorted { ($0.due ?? now) < ($1.due ?? now) }
        var parts: [String] = []
        if let first = near.first, let due = first.due {
            let sum = near.reduce(0) { $0 + $1.amount }
            if calendar.startOfDay(for: due) < today {
                parts.append(String(format: tr("Срок прошёл: %@, %@."), first.title, money(first.amount)))
            } else if calendar.isDate(due, inSameDayAs: now) {
                parts.append(String(format: tr("Сегодня платить: %@, %@."), first.title, money(first.amount)))
            } else {
                parts.append(String(format: tr("%@ платить: %@, %@."), Self.capital(day(due)), first.title, money(first.amount)))
            }
            if near.count > 1 { parts.append(String(format: tr(calendar.startOfDay(for: due) < today ? "Всего к оплате — %@." : "Всего за три дня — %@."), money(sum))) }
        } else {
            parts.append(tr("Платежей в ближайшие дни нет."))
        }
        if let left {
            parts.append(String(format: tr(left >= 0 ? "Осталось %@." : "Потратили сверх бюджета %@."), money(abs(left))))
        }
        return Slide(kind: .money, kicker: tr("Деньги"), text: parts.joined(separator: " "), object: near.first?.object)
    }

    private func waitingPage(_ tr: (String) -> String) -> Slide {
        guard let first = waiting.first else { return Slide(kind: .waiting, kicker: tr("Решить вам"), text: tr("Вас никто не ждёт. Хорошего дня!")) }
        let text = waiting.count == 1 ? first + "." : String(format: tr("Дел: %lld. Первое — %@."), waiting.count, first)
        return Slide(kind: .waiting, kicker: tr("Решить вам"), text: text, object: waitingObject)
    }

    // MARK: Одна фраза на закрытом экране

    /// «Доброе утро! Дел сегодня: 2» · «Плитка — ванная. Платить: Аванс, 40 000 ₽. Решить: цвет затирки». Только записанное в
    /// объекте; ничего нет — так и говорим.
    func call(tr: (String) -> String, money: (Double) -> String) -> (title: String, text: String) {
        let all = todays(tr: tr, money: money)
        let title = all.isEmpty ? tr("Доброе утро! Сегодня свободно") : String(format: tr("Доброе утро! Дел сегодня: %lld"), all.count)
        var parts = Array(all.prefix(waiting.isEmpty ? 3 : 2))
        if let first = waiting.first(where: { item in !all.contains { $0.contains(item) } }) { parts.append(String(format: tr("Решить: %@"), first)) }
        guard !parts.isEmpty else { return (title, tr("Нажмите: Ника расскажет, что дальше.")) }
        return (title, parts.joined(separator: ". ") + ".")
    }

    /// Дела на сегодня: задачи с часом, платежи, работы.
    func todays(tr: (String) -> String, money: (Double) -> String) -> [String] {
        func name(_ work: Work) -> String { work.place.isEmpty ? work.title : work.title + " — " + work.place }
        let going = works.filter { !$0.done && calendar.startOfDay(for: $0.start) <= today && calendar.startOfDay(for: $0.end) >= today }.sorted { $0.start > $1.start }.map(name)
        let due = payments.filter { payment in payment.due.map { calendar.startOfDay(for: $0) <= today } ?? false }.map { String(format: tr("Платить: %@, %@"), $0.title, money($0.amount)) }
        return tasks + due + going
    }

    static func degrees(_ value: Int) -> String { value > 0 ? "+\(value)°" : value < 0 ? "−\(-value)°" : "0°" }

    private static func capital(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }
}
