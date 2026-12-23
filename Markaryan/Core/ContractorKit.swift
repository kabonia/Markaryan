import Foundation

/// Для кого комплект объекта и ссылка. Владельцу — всё, с бюджетом (как раньше). Подрядчику — размеры, материалы,
/// этапы, график, задачи, замечания и платежи по договору, без бюджета, план/факта, смет и их итогов. Мастеру — то же, но
/// ни одной суммы. Одному исполнителю — только его работы, задачи и замечания, без денег. Заказчику — размеры, материалы,
/// этапы и его платежи: без графика, задач и замечаний с именами мастеров, без бюджета и смет.
enum KitAudience: Equatable {
    case owner
    case client
    /// Подрядчик по договору: все задачи и платежи по договору.
    case contractor
    /// Мастер, дизайнер, архитектор — кому отправляют из «Отправить»: всё для работы, а про деньги — ничего.
    case master
    /// Один мастер (имя из задач, графика и замечаний): только своё, без платежей по договору.
    case assignee(String)

    var forOwner: Bool { self == .owner }

    /// Надпись на обложке комплекта: заказчику и дизайнеру не пишем «для подрядчика».
    var cover: String {
        switch self {
        case .owner, .client, .master, .assignee: return "КОМПЛЕКТ ОБЪЕКТА"
        case .contractor: return "КОМПЛЕКТ ДЛЯ ПОДРЯДЧИКА"
        }
    }

    /// Начало имени файла: «Объект — Квартира на Лесной.pdf». Файл без цен так и назван: рядом может лежать свой, с ценами.
    var filePrefix: String {
        switch self {
        case .owner, .client: return "Объект"
        case .master, .assignee: return "Объект без цен"
        case .contractor: return "Подрядчику"
        }
    }
}

/// Текст комплекта объекта без UIKit: данные приходят готовыми строками и числами, деньги форматирует экран.
enum ContractorKit {
    struct Job: Equatable {
        var title: String
        var assignee: String
        var due: String?
        var status: String
    }
    struct Payment: Equatable {
        var title: String
        var condition: String
        var amount: Double
        var paid: Double
    }
    struct BudgetLine: Equatable {
        var title: String
        var planned: Double
        var actual: Double
    }
    /// Работа графика или замечание с мастером: готовая строка без цен.
    struct Assigned: Equatable {
        var text: String
        var assignee: String
    }
    /// Раздел ссылок объекта (сканы, сметы, расчёты). `ownerOnly` — со сметными суммами, подрядчику не уходит.
    struct LinkGroup: Equatable {
        var title: String
        var lines: [String]
        var ownerOnly: Bool
    }
    struct Input {
        var name: String
        var address = ""
        var rooms: [String] = []
        var materials: [String] = []
        var links: [LinkGroup] = []
        var stages: [(title: String, done: Bool)] = []
        var works: [Assigned] = []
        var tasks: [Job] = []
        var remarks: [Assigned] = []
        var payments: [Payment] = []
        var budget: [BudgetLine] = []
        var budgetTotal: Double = 0
        var preparedBy = ""
    }

    /// Исполнители из задач: без пустых и повторов (регистр и пробелы не важны), по алфавиту.
    static func recipients(_ assignees: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for raw in assignees {
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, seen.insert(name.lowercased()).inserted else { continue }
            out.append(name)
        }
        return out.sorted { $0.localizedCompare($1) == .orderedAscending }
    }

    static func same(_ a: String, _ b: String) -> Bool {
        a.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == b.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func text(_ input: Input, audience: KitAudience, money: (Double) -> String) -> String {
        var out = [input.name.uppercased()]
        if !input.address.isEmpty { out.append(input.address) }
        if !input.rooms.isEmpty { out += ["", "КОМНАТЫ"] + input.rooms }
        if !input.materials.isEmpty { out += ["", "МАТЕРИАЛЫ"] + input.materials }
        for group in input.links where !group.lines.isEmpty && (audience.forOwner || !group.ownerOnly) {
            out += ["", group.title.uppercased()] + group.lines
        }
        if audience.forOwner {
            // Владельцу — как раньше: бюджет с планом, фактом и итогом.
            let budget = input.budget.filter { $0.planned > 0 }
            if !budget.isEmpty {
                out += ["", "БЮДЖЕТ"] + budget.map { "\($0.title): план \(money($0.planned))" + ($0.actual > 0 ? ", факт \(money($0.actual))" : "") }
                out.append("Итого план: \(money(input.budgetTotal))")
            }
        } else {
            if !input.stages.isEmpty {
                out += ["", "ЭТАПЫ"] + input.stages.map { ($0.done ? "✓ " : "• ") + $0.title }
            }
            func own(_ list: [Assigned]) -> [String] {
                // Кто из мастеров что делает и что исправляет — не заказчику.
                if audience == .client { return [] }
                guard case .assignee(let name) = audience else {
                    return list.map { "• " + $0.text + ($0.assignee.trimmingCharacters(in: .whitespaces).isEmpty ? "" : ", \($0.assignee)") }
                }
                return list.filter { same($0.assignee, name) }.map { "• " + $0.text }
            }
            let works = own(input.works)
            if !works.isEmpty { out += ["", "ГРАФИК"] + works }
            let tasks: [Job]
            switch audience {
            case .assignee(let name): tasks = input.tasks.filter { same($0.assignee, name) }
            case .client: tasks = []
            case .owner, .contractor, .master: tasks = input.tasks
            }
            if !tasks.isEmpty {
                out += ["", "ЗАДАЧИ"] + tasks.map { t in
                    var line = "• \(t.title) — \(t.status)"
                    if !t.assignee.trimmingCharacters(in: .whitespaces).isEmpty, audience == .contractor || audience == .master { line += ", \(t.assignee)" }
                    if let due = t.due { line += ", до \(due)" }
                    return line
                }
            }
            let remarks = own(input.remarks)
            if !remarks.isEmpty { out += ["", "ЗАМЕЧАНИЯ"] + remarks }
            // Платежи по договору — тем, кто его подписал: подрядчику и заказчику; мастеру и исполнителю — не их деньги.
            if audience == .contractor || audience == .client, !input.payments.isEmpty {
                out += ["", "ПЛАТЕЖИ ПО ДОГОВОРУ"] + input.payments.map { p in
                    var line = "• \(p.title): \(money(p.amount))"
                    if !p.condition.isEmpty { line += " — \(p.condition)" }
                    if p.paid > 0 { line += p.paid >= p.amount - 0.5 ? " (оплачено)" : " (оплачено \(money(p.paid)))" }
                    return line
                }
            }
        }
        if !input.preparedBy.isEmpty { out += ["", "Подготовил: \(input.preparedBy)"] }
        return out.joined(separator: "\n")
    }
}
