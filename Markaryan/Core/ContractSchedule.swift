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
    /// Демонтаж, разборка, отбивка: такие работы не сохнут.
    private static let removal = "демонтаж|разборк|снятие|сбивк|отбивк|срубк|вскрыт"
    private static func match(_ n: String) -> SmetaStage? {
        // Порядок важен: мусор и доставка — раньше всего; явная отделка (плитка, обои, покраска) — раньше сантехники
        // («плитка в ванной» — отделка); черновые — раньше инженерии («гидроизоляция в санузле»); электрика, окна и двери,
        // потолок и облицовка — раньше сантехники («розетки в ванной», «дверь в ванную»): «ванна» и «душ» там — только приборы,
        // «в душевой» — помещение (кроме трапа, поддона и кабины). Потолок — только как предмет работы: «по потолку», «под потолком»,
        // «в потолке», «до потолка», «под потолок» — место («трубы канализации под потолком» — сантехника, «шкаф до потолка» — мебель).
        // «Провод» — с начала слова: «водопровод», «трубопровод» — сантехника, не электрика.
        let rules: [(SmetaStage, String)] = [
            (.demolition, removal),
            (.logistics, "мусор|вывоз|погрузк|подъ[её]м материал|доставк|уборк|клининг|контейнер"),
            (.finish, "плитк|керамогранит|мозаик|ламинат|паркет|линолеум|кварцвинил|обо[иея]|окраск|покраск|шпакл|шпатл|затирк"),
            (.rough, "штукатур|стяжк|наливн|гидроизол|перегородк|^кладк|кирпичн\\S* кладк|блочн\\S* кладк|выравниван|маяк|утеплен|звукоизол|гкл|гипсокартон|каркас"),
            (.electrical, "электр|кабел|(^|[^а-я])провод|розет|выключател|светильник|(^|[^а-я])щит|автомат|(^|[^а-я])узо([^а-я]|$)|штроб|подрозетник|освещен"),
            (.windowsDoors, "окн|окон([^а-я]|$)|оконн|подоконник|откос|двер|наличник|доборн"),
            (.finish, "(?<!до )(?<!под )потол(?!к(у|ом|е|ам|ами|ах)([^а-я]|$))|облицов|плинтус"),
            (.plumbing, "сантех|водопровод|водоснабж|хвс|гвс|канализац|трубопровод|полипропилен|металлопласт|смесител|унитаз|ванн[аыеу]?([^а-я]|$)|раковин|инсталляц|бойлер|водонагрев|счетчик[а-я]* вод|коллектор|радиатор|отоплен|полотенцесуш|(^|[^а-я])душ(?!ев)|(^|[^а-я])(?<!в )душев|душев[а-я]* (кабин|поддон|трап)|(трап|поддон)[а-я]* в душев"),
            (.furniture, "мебел|кухн|шкаф|техник|гардероб"),
            (.finish, "грунт|декоратив|молдинг")
        ]
        return rules.first { SmetaMatch.has(n, $0.1) }?.0
    }

    /// Ожидание высыхания после работы, календарных дней (как WorkSchedule.dryingDays). Демонтаж не сохнет: «Демонтаж стяжки» — 0.
    static func dryingDays(name: String) -> Int {
        let n = SmetaMatch.normalize(name)
        if SmetaMatch.has(n, removal) { return 0 }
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

    /// Обещанная дата: указанная или «заказали + срок поставки»; nil — не заказано и даты нет.
    func promised(calendar: Calendar = Calendar(identifier: .gregorian)) -> Date? {
        if let eta { return calendar.startOfDay(for: eta) }
        guard status != .planned, let orderedOn else { return nil }
        let from = calendar.startOfDay(for: orderedOn)
        return calendar.date(byAdding: .day, value: max(0, leadDays), to: from) ?? from
    }

    /// Когда поставка будет на объекте: привезли — не позже сегодня, не привезли — не раньше сегодня.
    func expected(today: Date, calendar: Calendar = Calendar(identifier: .gregorian)) -> Date {
        let now = calendar.startOfDay(for: today)
        // Привезли — уже на объекте: этап не ждёт обещанной даты.
        if status == .delivered { return min(eta.map { calendar.startOfDay(for: $0) } ?? now, now) }
        // Не привезли — раньше сегодня не приедет, даже если обещанная дата прошла.
        let date = promised(calendar: calendar) ?? calendar.date(byAdding: .day, value: max(0, leadDays), to: now) ?? now
        return max(date, now)
    }

    /// Поставки по закупке: оборудование и чистовые материалы, самые дорогие первыми.
    static func suggest(from lines: [SupplyLine], limit: Int = 8) -> [Delivery] {
        lines.filter { $0.category != .rough && $0.sum > 0 }
            .sorted { $0.sum > $1.sum }
            .prefix(limit)
            .map { line in
                Delivery(id: line.input.key, name: line.input.name, party: line.party == .client ? .client : .contractor,
                         stage: Delivery.stage(forSupply: line.input.name), leadDays: line.category == .equipment ? 14 : 10)
            }
    }

    /// Этап, который ждёт поставку: смесители, унитазы, раковины, розетки, светильники ставят на отделке, а не на разводке.
    /// Инсталляция, бойлер, водонагреватель, коллектор, радиатор и сама ванна («Ванна со смесителем») — к разводке;
    /// «Смеситель для ванны» — смеситель; «ванная» — комната, не ванна («Набор для ванной комнаты: смеситель…» — к отделке).
    static func stage(forSupply name: String) -> SmetaStage {
        let stage = SmetaStage.of(name: name)
        guard stage == .plumbing || stage == .electrical else { return stage }
        let n = SmetaMatch.normalize(name)
        guard let fixture = n.range(of: "смесител|унитаз|раковин|мойк|полотенцесуш|душев(ая|ой) (кабин|стойк|систем)|розетк|выключател|рамк|светильник|люстр|(^|[^а-я])бра([^а-я]|$)",
                                    options: [.regularExpression, .caseInsensitive]),
              !SmetaMatch.has(n, "инсталляц|бойлер|водонагрев|коллектор|радиатор") else { return stage }
        if let bath = n.range(of: "ванн[аыеу]?([^а-я]|$)", options: [.regularExpression, .caseInsensitive]),
           bath.lowerBound < fixture.lowerBound { return stage }
        return .finish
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
    /// Доставка, вывоз, подъём и аренда техники — не дни бригады (как log.* в WorkSchedule); уборка — работа.
    static func load(_ works: [ScheduleWork], dayRate: Double) -> [SmetaStage: (days: Double, wait: Int)] {
        var out: [SmetaStage: (days: Double, wait: Int)] = [:]
        for w in works {
            let stage = SmetaStage.of(name: w.name, section: w.section)
            var item = out[stage] ?? (days: 0, wait: 0)
            if stage != .logistics || SmetaMatch.has(SmetaMatch.normalize(w.name), "уборк|клининг") {
                item.days += max(0, w.sum) / max(1, dayRate)
            }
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
            let c = calendar.dateComponents([.weekday, .month, .day], from: date)   // 1 — воскресенье, 7 — суббота
            if c.weekday == 1 || (c.weekday == 7 && !terms.workSaturdays) { return false }
            // Нерабочие праздники РФ (ст. 112 ТК РФ), как в ProposalSchedule.isHoliday: 1–8 января, 23 февраля, 8 марта, 1 и 9 мая, 12 июня, 4 ноября.
            switch (c.month ?? 0, c.day ?? 0) {
            case (1, 1...8), (2, 23), (3, 8), (5, 1), (5, 9), (6, 12), (11, 4): return false
            default: return true
            }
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

    /// `number` — проценты и дни в текстах: экран передаёт формат своего языка.
    static func analyze(works: [ScheduleWork], terms: ContractTerms, deliveries: [Delivery], estimateTotal: Double,
                        dayOverrides: [SmetaStage: Int] = [:], today: Date,
                        date: (Date) -> String, money: (Double) -> String, number: (Double) -> String = ContractSchedule.format,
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
                                            text: SmetaText("«%@» придёт %@, а этап «%@» по плану с %@ — опоздание %@ дн.", d.name, date(arrives), d.stage.title, date(need), number(Double(late))),
                                            hint: partyHint, deliveryID: d.id))
            } else if d.status == .planned && d.eta == nil {
                let orderBy = calendar.date(byAdding: .day, value: -(d.leadDays + 1), to: need) ?? need
                let left = days(todayStart, orderBy)
                if left <= 7 {
                    issues.append(ScheduleIssue(severity: .warning, text: SmetaText("Заказать «%@» до %@ — иначе не успеет к этапу «%@»", d.name, date(orderBy), d.stage.title),
                                                hint: d.party == .client ? SmetaText("Напомните заказчику письменно и сохраните сообщение.") : nil, deliveryID: d.id))
                }
            }
            // Обещанная дата прошла, а поставки нет: график ждёт её не раньше сегодняшнего дня.
            if let promised = d.promised(calendar: calendar), promised < todayStart {
                issues.append(ScheduleIssue(severity: .warning, text: SmetaText("«%@»: обещали к %@, но ещё не привезли", d.name, date(promised)),
                                            hint: SmetaText("Уточните новую дату и укажите её в поставке. Пока график считает, что привезут не раньше сегодняшнего дня."),
                                            deliveryID: d.id))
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
                                            text: SmetaText("Даже без задержек поставок работы заканчиваются %@ — позже срока договора (%@) на %@ дн.", date(ideal.end), date(deadline), number(Double(idealLate))),
                                            hint: SmetaText("Добавьте людей в бригаду, включите субботы или согласуйте другой срок до подписания.")))
            } else if all == 0 {
                let slack = days(expected.end, deadline)
                if slack < 7 {
                    issues.append(ScheduleIssue(severity: .warning, text: SmetaText("Запас до срока договора — %@ дн.", number(Double(slack))),
                                                hint: SmetaText("Любая задержка поставки или приёмки сдвинет окончание за срок.")))
                }
            }
            if all > 0 {
                let worst = penalty(days: all, base: base, terms: terms)
                // Предел — в той же фразе: экран переводит её целиком.
                let rate = number(terms.penaltyPctPerDay)
                let text = terms.penaltyCapPct > 0
                    ? SmetaText("Риск неустойки: до %@ — %@ дн. × %@% в день, предел %@%", money(worst), number(Double(all)), rate, number(terms.penaltyCapPct))
                    : SmetaText("Риск неустойки: до %@ — %@ дн. × %@% в день, без предела", money(worst), number(Double(all)), rate)
                issues.append(ScheduleIssue(severity: .critical, text: text,
                                            hint: clientDays > 0
                                                ? SmetaText("Из них %@ дн. — из-за поставок заказчика: по договору риск сдвига на заказчика при письменном уведомлении. Справочно, не юридическая консультация.", number(Double(clientDays)))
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
