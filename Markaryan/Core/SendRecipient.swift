import Foundation

// MARK: - «Отправить»: кому
// Первый вопрос листа. От ответа зависит всё остальное: какие файлы отмечены сразу, какие листы чертежей уйдут и есть ли
// в файлах деньги. Мастерам — без цен и бюджета, всегда: отправленное не вернёшь. Нужно с ценами — выбирают «Себе» и
// отправляют сами. Чистая логика без экрана, проверяется тестами на Linux (Tests/SendKit).

/// Что получатель видит про деньги.
enum SendMoney: String {
    /// Цены, бюджет и траты — только хозяину файлов.
    case all
    /// Цены готовой сметы — заказчику. Бюджет и траты ему не уходят: у мастера это его собственные расходы.
    case prices
    /// Только платежи по договору — подрядчику, который его подписал.
    case payments
    /// Ни цен, ни бюджета, ни платежей — мастерам, дизайнеру, проектировщику.
    case none
}

/// Кому отправляем.
enum SendRecipient: String, CaseIterable, Identifiable, Codable, Hashable {
    case master, electrician, plumber, designer, client, me
    case contractor, tiler, heating, furniture, architect, approval

    var id: String { rawValue }

    /// Видны сразу; остальные — под «Ещё».
    static let main: [SendRecipient] = [.master, .electrician, .plumber, .designer, .client, .me]
    static let more: [SendRecipient] = [.tiler, .heating, .furniture, .contractor, .architect, .approval]
    /// Тот же вопрос в «Чертежах»: сначала — себе, полный комплект. Подрядчику — те же листы, что мастеру.
    static let sheets: [SendRecipient] = [.me, .master, .electrician, .plumber, .tiler]
    static let sheetsMore: [SendRecipient] = [.heating, .furniture, .designer, .client, .architect, .approval]

    /// «Мастеру», «Электрику» (ключ каталога строк).
    var name: String {
        switch self {
        case .me: return "Себе"
        case .master: return "Мастеру"
        case .electrician: return "Электрику"
        case .plumber: return "Сантехнику"
        case .designer: return "Дизайнеру"
        case .client: return "Заказчику"
        case .contractor: return "Подрядчику по договору"
        case .tiler: return "Плиточнику"
        case .heating: return "Мастеру по отоплению"
        case .furniture: return "Мебельщику"
        case .architect: return "Архитектору"
        case .approval: return "Для согласования"
        }
    }

    /// Надпись главной кнопки (ключ каталога строк).
    var button: String {
        switch self {
        case .me: return "Сохранить себе"
        case .master: return "Отправить мастеру"
        case .electrician: return "Отправить электрику"
        case .plumber: return "Отправить сантехнику"
        case .designer: return "Отправить дизайнеру"
        case .client: return "Отправить заказчику"
        case .contractor: return "Отправить подрядчику"
        case .tiler: return "Отправить плиточнику"
        case .heating: return "Отправить мастеру по отоплению"
        case .furniture: return "Отправить мебельщику"
        case .architect: return "Отправить архитектору"
        case .approval: return "Отправить чертежи"
        }
    }

    var symbol: String {
        switch self {
        case .me: return "arrow.down.doc"
        case .master: return "wrench.and.screwdriver.fill"
        case .electrician: return "bolt.fill"
        case .plumber: return "drop.fill"
        case .designer: return "paintpalette.fill"
        case .client: return "person.fill"
        case .contractor: return "person.2.fill"
        case .tiler: return "square.grid.3x3.fill"
        case .heating: return "flame.fill"
        case .furniture: return "sofa.fill"
        case .architect: return "building.2.fill"
        case .approval: return "checkmark.seal"
        }
    }

    var money: SendMoney {
        switch self {
        case .me: return .all
        case .client: return .prices
        case .contractor: return .payments
        case .master, .electrician, .plumber, .designer, .tiler, .heating, .furniture, .architect, .approval: return .none
        }
    }

    /// Какие листы чертежей уйдут: каждому мастеру — только его.
    var drawings: DrawingAudience {
        switch self {
        case .me, .designer: return .full
        case .master, .contractor: return .foreman
        case .electrician: return .electrician
        case .plumber: return .plumber
        case .client: return .client
        case .tiler: return .tiler
        case .heating: return .hvac
        case .furniture: return .furniture
        case .architect: return .cad
        case .approval: return .permit
        }
    }

    /// Про деньги — строкой под выбором (ключ каталога строк).
    func moneyNote(_ context: SendContext) -> String {
        switch money {
        case .all: return context.docEstimate ? "С ценами — только для вас" : "С бюджетом и тратами — только для вас"
        case .prices: return context.docEstimate ? "С ценами сметы, без вашего бюджета и трат" : "Без вашего бюджета и трат"
        case .payments: return "Без бюджета и цен — только платежи по договору"
        case .none: return "Без цен и бюджета. Нужно с ценами — выберите «Себе»"
        }
    }

    /// Чей это комплект объекта: заказчику — без бюджета, с его платежами; подрядчику — платежи по договору; мастерам,
    /// дизайнеру и архитектору — ни одной суммы.
    var kit: KitAudience {
        switch money {
        case .all: return .owner
        case .prices: return .client
        case .payments: return .contractor
        case .none: return .master
        }
    }

    /// Кому идут листы с проводкой и трубами: они расчётные, об этом — строка в сообщении.
    var getsNetworks: Bool { !drawings.sections.isDisjoint(with: [.electric, .water, .heating]) }

    init(_ who: EngAdvice.Who) {
        switch who {
        case .you: self = .me
        case .electrician: self = .electrician
        case .plumber: self = .plumber
        case .heating: self = .heating
        }
    }

    /// Человек из «Команды» → кто он для отправки. `trades` — специальности из книги контактов; нет их — смотрим, как
    /// человека записали («Сергей сантехник», роль «Электрик»), потом заметку. Прорабу нужны все листы, что бы ни было в
    /// заметке. Не поняли — «Мастеру»: без цен и бюджета.
    static func of(name: String = "", role: String, trades: [Trade] = [], note: String? = nil) -> SendRecipient {
        let words = CraftText.normalized(role)
        let known = ContactRole(rawValue: role)
        if words.contains("заказчик") { return .client }
        if words.contains("архитект") || words.contains("проектировщик") { return .architect }
        if known == .designer || words.contains("дизайн") { return .designer }
        if known == .management || words.contains("тсж") || words.contains("управля") { return .approval }
        if words.contains("подрядчик") { return .contractor }
        if known == .foreman || words.contains("прораб") || words.contains("бригадир") { return .master }
        let label = known == nil ? Trade.match(role) : nil
        switch trades.first ?? Trade.match(name) ?? label ?? note.flatMap(Trade.match) {
        case .electrician: return .electrician
        case .plumber: return .plumber
        case .heating: return .heating
        case .tiler: return .tiler
        case .furniture: return .furniture
        default: return .master
        }
    }
}

/// Человек, которому отправляем: из «Команды» или из задач объекта.
struct SendPerson: Identifiable, Hashable {
    let name: String
    let recipient: SendRecipient
    /// Задачи записаны на него: в комплекте — только они. Прораб и подрядчик ведут весь объект и видят все.
    let ownTasks: Bool

    var id: String { name.lowercased() }
    var kit: KitAudience { ownTasks ? .assignee(name) : recipient.kit }

    /// Запись из «Команды»: `trades` — специальности из книги контактов.
    struct Member {
        var name: String
        var role: String
        var trades: [Trade] = []
        var note: String? = nil
    }

    /// Все, кому можно отправить поимённо: сначала команда, потом те, кто есть только в задачах. Без повторов.
    static func list(team: [Member], assignees: [String]) -> [SendPerson] {
        let busy = ContractorKit.recipients(assignees)
        func has(_ name: String) -> Bool { busy.contains { ContractorKit.same($0, name) } }
        var out: [SendPerson] = []
        for member in team {
            let name = member.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !out.contains(where: { ContractorKit.same($0.name, name) }) else { continue }
            let recipient = SendRecipient.of(name: name, role: member.role, trades: member.trades, note: member.note)
            let words = CraftText.normalized(member.role)
            let leads = ContactRole(rawValue: member.role) == .foreman || words.contains("прораб") || words.contains("бригадир")
            out.append(SendPerson(name: name, recipient: recipient, ownTasks: recipient.money == .none && !leads && has(name)))
        }
        for name in busy where !out.contains(where: { ContractorKit.same($0.name, name) }) {
            out.append(SendPerson(name: name, recipient: SendRecipient.of(name: name, role: ""), ownTasks: true))
        }
        return out
    }
}
