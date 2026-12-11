import Foundation

// MARK: - ГПР против договора и поставок: график по смете, даты поставок, конфликты и риск неустойки.
// Чистый Foundation (Tests/Smeta). Этапы совпадают с WorkStage по rawValue — экран собирает WorkSchedule для готовых компонентов.
// Юридические подсказки — справочно, не юридическая консультация.

/// Этап работ; rawValue совпадает с `WorkStage`.
enum SmetaStage: String, Codable, CaseIterable, Identifiable {
    case demolition, electrical, plumbing, rough, finish, custom, windowsDoors, furniture, logistics
    var id: String { rawValue }
    var title: String {
        switch self {
        case .demolition: return "Демонтаж"
        case .rough: return "Черновые работы"
        case .electrical: return "Электрика"
        case .plumbing: return "Сантехника"
        case .windowsDoors: return "Двери и окна"
        case .finish: return "Отделка"
        case .furniture: return "Мебель и техника"
        case .logistics: return "Доставка и вывоз мусора"
        case .custom: return "Свои работы"
        }
    }
    /// Порядок как в WorkSchedule.make: демонтаж → электрика ∥ сантехника → черновые → отделка → окна и двери → уборка.
    static let groups: [[SmetaStage]] = [[.demolition], [.electrical, .plumbing], [.rough], [.finish, .custom], [.windowsDoors, .furniture], [.logistics]]

    /// Этап по названию работы (и разделу, если по названию не понятно).
    static func of(name: String, section: String = "") -> SmetaStage {
        let n = SmetaMatch.normalize(name)
        if let s = match(n) { return s }
        return match(SmetaMatch.normalize(section)) ?? .finish
    }
    private static func match(_ n: String) -> SmetaStage? {
        // Порядок важен: мусор и доставка — раньше всего; явная отделка (плитка, обои, покраска) — раньше сантехники
        // («плитка в ванной» — отделка); черновые — раньше инженерии («гидроизоляция в санузле»); «водопровод» — сантехника, не электрика.
        let rules: [(SmetaStage, String)] = [
            (.demolition, "демонтаж|разборк|снятие|сбивк|вскрыт"),
            (.logistics, "мусор|вывоз|погрузк|подъ[её]м материал|доставк|уборк|контейнер"),
            (.finish, "плитк|керамогранит|мозаик|ламинат|паркет|линолеум|кварцвинил|обо[иея]|окраск|покраск|шпакл|шпатл|затирк"),
            (.rough, "штукатур|стяжк|наливн|гидроизол|перегородк|^кладк|кирпичн\\S* кладк|блочн\\S* кладк|выравниван|маяк|утеплен|звукоизол|гкл|гипсокартон|каркас"),
            (.plumbing, "сантех|водопровод|канализац|трубопровод|полипропилен|металлопласт|смесител|унитаз|ванн|раковин|инсталляц|бойлер|водонагрев|счетчик[а-я]* вод|коллектор|радиатор|отоплен|полотенцесуш|душ"),
            (.electrical, "электр|кабел|провод|розетк|выключател|светильник|(^|[^а-я])щит|автомат|(^|[^а-я])узо([^а-я]|$)|штроб|подрозетник|освещен"),
            (.windowsDoors, "окн|подоконник|откос|двер|наличник|доборн"),
            (.furniture, "мебел|кухн|шкаф|техник|гардероб"),
            (.finish, "плинтус|потол|облицов|грунт|декоратив|молдинг")
        ]
        return rules.first { SmetaMatch.has(n, $0.1) }?.0
    }

    /// Ожидание высыхания после работы, календарных дней (как WorkSchedule.dryingDays).
    static func dryingDays(name: String) -> Int {
        let n = SmetaMatch.normalize(name)
        if SmetaMatch.has(n, "наливн|самовыравн") { return 5 }
        if SmetaMatch.has(n, "стяжк") { return SmetaMatch.has(n, "полусух") ? 10 : (SmetaMatch.has(n, "цпс|цементн|мокр|песчан") ? 28 : 10) }
        if SmetaMatch.has(n, "штукатур") { return SmetaMatch.has(n, "цемент") ? 10 : 6 }
        if SmetaMatch.has(n, "гидроизол") { return 1 }
        return 0
    }
}

struct ScheduleWork: Hashable {
    var name: String
    var section: String = ""
    /// Стоимость работы, ₽ (без материалов).
    var sum: Double
}

struct ContractTerms: Codable, Equatable {
    var start: Date
    /// Срок окончания работ по договору.
    var deadline: Date?
    /// Неустойка, % от базы за день просрочки.
    var penaltyPctPerDay: Double = 0.1
    /// Предел неустойки, % от базы; 0 — без предела.
    var penaltyCapPct: Double = 10
    /// База неустойки, ₽; nil — итог сметы.
    var penaltyBase: Double?
    var workSaturdays: Bool = false
    var crewSize: Int = 2
    /// День мастера, ₽: из стоимости работ получаются бригадо-дни.
    var dayRate: Double = 5_500

    init(start: Date, deadline: Date? = nil) { self.start = start; self.deadline = deadline }
}

struct Delivery: Codable, Identifiable, Equatable {
    enum Status: String, Codable, CaseIterable {
        case planned, ordered, delivered
        var title: String {
            switch self { case .planned: return "не заказано"; case .ordered: return "заказано"; case .delivered: return "привезли" }
        }
    }
    var id: String
    var name: String
    var party: SupplyParty
    var stage: SmetaStage
    /// Срок поставки после заказа, календарных дней.
    var leadDays: Int
    var orderedOn: Date?
    /// Обещанная или фактическая дата; nil — считаем от заказа (или от сегодня) плюс срок поставки.
    var eta: Date?
    var status: Status = .planned

    func expected(today: Date, calendar: Calendar = Calendar(identifier: .gregorian)) -> Date {
        if let eta { return calendar.startOfDay(for: eta) }
        if status == .delivered { return calendar.startOfDay(for: today) }
        let from = calendar.startOfDay(for: orderedOn ?? today)
        return calendar.date(byAdding: .day, value: max(0, leadDays), to: from) ?? from
    }

    /// Поставки по закупке: оборудование и чистовые материалы, самые дорогие первыми.
    static func suggest(from lines: [SupplyLine], limit: Int = 8) -> [Delivery] {
        lines.filter { $0.category != .rough && $0.sum > 0 }
            .sorted { $0.sum > $1.sum }
            .prefix(limit)
            .map { line in
                Delivery(id: line.input.key, name: line.input.name, party: line.party == .client ? .client : .contractor,
                         stage: SmetaStage.of(name: line.input.name), leadDays: line.category == .equipment ? 14 : 10)
            }
    }
}

struct ScheduleStage: Identifiable, Equatable {
    var stage: SmetaStage
    var crewDays: Double
    var days: Int
    var waitDays: Int
    var start: Date
    var end: Date
    /// Поставки, из-за которых этап начался позже.
    var waitingFor: [String] = []
    var id: String { stage.rawValue }
}

struct SmetaSchedule: Equatable {
    var stages: [ScheduleStage]
    var start: Date
    var end: Date
    var crewDays: Double
    var crewSize: Int
    var dayRate: Double
    func stage(_ s: SmetaStage) -> ScheduleStage? { stages.first { $0.stage == s } }
}

struct ScheduleIssue: Identifiable, Hashable {
    var severity: EstimateCheck.Severity
    var text: SmetaText
    var hint: SmetaText?
    var deliveryID: String?
    var id: String { (deliveryID ?? "") + text.format + text.args.joined(separator: "|") }
}

struct ContractRisk: Equatable {
    /// Без задержек поставок.
    var ideal: SmetaSchedule
    /// С поставками подрядчика (и нерешёнными).
    var contractorOnly: SmetaSchedule
    /// Со всеми поставками — ожидаемый график.
    var expected: SmetaSchedule
    /// Календарных дней просрочки ожидаемого графика (0 — в срок; nil — срок не задан).
    var overdueDays: Int?
    /// Сколько из них — из-за поставок заказчика.
    var clientDays: Int
    var contractorDays: Int
    /// Неустойка за весь ожидаемый срок просрочки (если сдвиг из-за заказчика не оформлен) и только за дни подрядчика.
    var penaltyWorst: Double
    var penaltyContractor: Double
    var penaltyBase: Double
    var issues: [ScheduleIssue]
}

enum ContractSchedule {
    /// Работы → бригадо-дни по этапам: стоимость работ ÷ день мастера; ожидание — по самой долгой сушке этапа.
    static func load(_ works: [ScheduleWork], dayRate: Double) -> [SmetaStage: (days: Double, wait: Int)] {
        var out: [SmetaStage: (days: Double, wait: Int)] = [:]
        for w in works {
            let stage = SmetaStage.of(name: w.name, section: w.section)
            var item = out[stage] ?? (days: 0, wait: 0)
            item.days += max(0, w.sum) / max(1, dayRate)
            item.wait = max(item.wait, SmetaStage.dryingDays(name: w.name))
            out[stage] = item
        }
        return out
    }

    /// График: группы этапов по порядку; этап не начинается раньше поставки нужного ему (на следующий рабочий день).
    static func make(load: [SmetaStage: (days: Double, wait: Int)], terms: ContractTerms, deliveries: [Delivery] = [],
                     dayOverrides: [SmetaStage: Int] = [:], today: Date,
                     calendar: Calendar = Calendar(identifier: .gregorian)) -> SmetaSchedule {
        let crew = max(1, terms.crewSize)
        func isWorkday(_ date: Date) -> Bool {
            let weekday = calendar.component(.weekday, from: date)
            return weekday != 1 && (terms.workSaturdays || weekday != 7)
        }
        func firstWorkday(from date: Date) -> Date {
            var d = calendar.startOfDay(for: date)
            for _ in 0..<14 where !isWorkday(d) { d = calendar.date(byAdding: .day, value: 1, to: d) ?? d }
            return d
        }
        func lastWorkday(from date: Date, count: Int) -> Date {
            var d = firstWorkday(from: date)
            var left = max(1, count) - 1
            while left > 0 {
                d = calendar.date(byAdding: .day, value: 1, to: d) ?? d
                if isWorkday(d) { left -= 1 }
            }
            return d
        }
        func plus(_ date: Date, _ days: Int) -> Date { calendar.date(byAdding: .day, value: days, to: date) ?? date }

        var stages: [ScheduleStage] = []
        var cursor = firstWorkday(from: terms.start)
        for group in SmetaStage.groups {
            let begin = cursor
            var last: Date?
            var wait = 0
            for stage in group {
                let item = load[stage] ?? (days: 0, wait: 0)
                let workers = stage == .electrical || stage == .plumbing ? 1 : crew
                let days: Int
                if let fixed = dayOverrides[stage], fixed > 0 { days = fixed }
                else if item.days > 0.01 { days = max(1, Int((item.days / Double(workers) - 1e-9).rounded(.up))) }
                else { continue }
                var start = begin
                var waiting: [String] = []
                for d in deliveries where d.stage == stage {
                    let ready = firstWorkday(from: plus(d.expected(today: today, calendar: calendar), 1))
                    if ready > start { start = ready; waiting = [d.id] } else if ready == start, !waiting.isEmpty { waiting.append(d.id) }
                }
                let end = lastWorkday(from: start, count: days)
                stages.append(ScheduleStage(stage: stage, crewDays: item.days, days: days, waitDays: item.wait, start: start, end: end, waitingFor: waiting))
                last = max(last ?? end, end)
                wait = max(wait, item.wait)
            }
            if let last { cursor = firstWorkday(from: plus(last, 1 + wait)) }
        }
        let startDay = stages.first?.start ?? firstWorkday(from: terms.start)
        return SmetaSchedule(stages: stages, start: startDay, end: stages.map(\.end).max() ?? startDay,
                             crewDays: stages.reduce(0) { $0 + $1.crewDays }, crewSize: crew, dayRate: terms.dayRate)
    }

    static func penalty(days: Int, base: Double, terms: ContractTerms) -> Double {
        guard days > 0, base > 0 else { return 0 }
        let raw = base * terms.penaltyPctPerDay / 100 * Double(days)
        return terms.penaltyCapPct > 0 ? min(raw, base * terms.penaltyCapPct / 100) : raw
    }

    static func analyze(works: [ScheduleWork], terms: ContractTerms, deliveries: [Delivery], estimateTotal: Double,
                        dayOverrides: [SmetaStage: Int] = [:], today: Date,
                        date: (Date) -> String, money: (Double) -> String,
                        calendar: Calendar = Calendar(identifier: .gregorian)) -> ContractRisk {
        let stageLoad = Self.load(works, dayRate: terms.dayRate)
        let ideal = make(load: stageLoad, terms: terms, dayOverrides: dayOverrides, today: today, calendar: calendar)
        let own = deliveries.filter { $0.party != .client }
        let contractorOnly = make(load: stageLoad, terms: terms, deliveries: own, dayOverrides: dayOverrides, today: today, calendar: calendar)
        let expected = make(load: stageLoad, terms: terms, deliveries: deliveries, dayOverrides: dayOverrides, today: today, calendar: calendar)
        func days(_ a: Date, _ b: Date) -> Int {
            calendar.dateComponents([.day], from: calendar.startOfDay(for: a), to: calendar.startOfDay(for: b)).day ?? 0
        }
        let base = terms.penaltyBase ?? estimateTotal
        var issues: [ScheduleIssue] = []
        let todayStart = calendar.startOfDay(for: today)

        // Поставки.
        for d in deliveries where d.status != .delivered {
            guard let need = ideal.stage(d.stage)?.start else { continue }
            let arrives = d.expected(today: today, calendar: calendar)
            let late = days(need, arrives) + 1   // нужно привезти накануне начала этапа
            let partyHint = d.party == .client
                ? SmetaText("Поставка заказчика. По договору риск сдвига на заказчика, если вы письменно предупредили его заранее (справочно: ст. 716 и 719 ГК РФ, не юридическая консультация).")
                : SmetaText("Поставка подрядчика: по договору риск сдвига на подрядчика. Закажите раньше или найдите замену.")
            if late > 0 {
                let shifts = expected.stage(d.stage)?.waitingFor.contains(d.id) ?? false
                issues.append(ScheduleIssue(severity: shifts ? .critical : .warning,
                                            text: SmetaText("«%@» придёт %@, а этап «%@» по плану с %@ — опоздание %@ дн.", d.name, date(arrives), d.stage.title, date(need), String(late)),
                                            hint: partyHint, deliveryID: d.id))
            } else if d.status == .planned && d.eta == nil {
                let orderBy = calendar.date(byAdding: .day, value: -(d.leadDays + 1), to: need) ?? need
                let left = days(todayStart, orderBy)
                if left <= 7 {
                    issues.append(ScheduleIssue(severity: .warning, text: SmetaText("Заказать «%@» до %@ — иначе не успеет к этапу «%@»", d.name, date(orderBy), d.stage.title),
                                                hint: d.party == .client ? SmetaText("Напомните заказчику письменно и сохраните сообщение.") : nil, deliveryID: d.id))
                }
            }
        }

        var overdue: Int?
        var clientDays = 0, contractorDays = 0
        if let deadline = terms.deadline {
            let all = max(0, days(deadline, expected.end))
            contractorDays = max(0, days(deadline, contractorOnly.end))
            clientDays = max(0, all - contractorDays)
            overdue = all
            let idealLate = days(deadline, ideal.end)
            if idealLate > 0 {
                issues.append(ScheduleIssue(severity: .critical,
                                            text: SmetaText("Даже без задержек поставок работы заканчиваются %@ — позже срока договора (%@) на %@ дн.", date(ideal.end), date(deadline), String(idealLate)),
                                            hint: SmetaText("Добавьте людей в бригаду, включите субботы или согласуйте другой срок до подписания.")))
            } else if all == 0 {
                let slack = days(expected.end, deadline)
                if slack < 7 {
                    issues.append(ScheduleIssue(severity: .warning, text: SmetaText("Запас до срока договора — %@ дн.", String(slack)),
                                                hint: SmetaText("Любая задержка поставки или приёмки сдвинет окончание за срок.")))
                }
            }
            if all > 0 {
                let worst = penalty(days: all, base: base, terms: terms)
                let cap = terms.penaltyCapPct > 0 ? SmetaText("предел %@%", format(terms.penaltyCapPct)).render() : "без предела"
                issues.append(ScheduleIssue(severity: .critical,
                                            text: SmetaText("Риск неустойки: до %@ — %@ дн. × %@% в день, %@", money(worst), String(all), format(terms.penaltyPctPerDay), cap),
                                            hint: clientDays > 0
                                                ? SmetaText("Из них %@ дн. — из-за поставок заказчика: по договору риск сдвига на заказчика при письменном уведомлении. Справочно, не юридическая консультация.", String(clientDays))
                                                : SmetaText("По договору риск сдвига на подрядчика: сдвиги лучше оформить допсоглашением заранее.")))
            }
        } else {
            issues.append(ScheduleIssue(severity: .info, text: SmetaText("Не указан срок окончания по договору — неустойку не посчитать"), hint: nil))
        }
        if !deliveries.contains(where: { $0.party == .client }) {
            issues.append(ScheduleIssue(severity: .info, text: SmetaText("Нет поставок заказчика"),
                                        hint: SmetaText("Если заказчик покупает плитку, сантехнику или двери — добавьте их даты: так видно, кто сдвигает срок.")))
        }
        let rank: [EstimateCheck.Severity: Int] = [.critical: 0, .warning: 1, .info: 2]
        issues = issues.enumerated().sorted { (rank[$0.element.severity] ?? 3, $0.offset) < (rank[$1.element.severity] ?? 3, $1.offset) }.map(\.element)
        return ContractRisk(ideal: ideal, contractorOnly: contractorOnly, expected: expected, overdueDays: overdue,
                            clientDays: clientDays, contractorDays: contractorDays,
                            penaltyWorst: penalty(days: overdue ?? 0, base: base, terms: terms),
                            penaltyContractor: penalty(days: contractorDays, base: base, terms: terms),
                            penaltyBase: base, issues: issues)
    }

    /// 0.1 → «0,1»; 10 → «10».
    static func format(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        if rounded == rounded.rounded() { return String(Int(rounded)) }
        return String(rounded).replacingOccurrences(of: ".", with: ",")
    }
}
