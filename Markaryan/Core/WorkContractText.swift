import Foundation

// MARK: - Текст договора: один на экран, на бумагу и в файл мастеру
//
// Для русского языка — договор подряда по смыслу главы 37 ГК РФ: предмет и сроки (ст. 702, 708), твёрдая цена (709), порядок
// оплаты (711, 735), материалы (704, 713), ход работ и предупреждения (715, 716, 719), приёмка по акту и скрытые недостатки
// (720), исправление недостатков или их цена (723), гарантия (722, 724), отказ от договора (717, 715, 719, 731). Переводы —
// простое соглашение о ремонте: российского закона в них нет. Каждый пункт — одна мысль обычными словами.
// Только Foundation: проверяется тестами (Tests/WorkContract).

/// Числа и даты договора на языке приложения.
struct ContractFormat {
    /// Код языка: «ru», «en», «es», «zh-Hans».
    var language: String
    /// «480 000 ₽».
    var money: (Double) -> String
    /// «0,5», «18,4».
    var number: (Double) -> String
    /// «12 января 2027 года» — в тексте.
    var day: (Date) -> String
    /// «12.01.2027» — в таблице платежей.
    var short: (Date) -> String
    /// Название приложения: акты подписывают в нём.
    var app: String

    var isRussian: Bool { language.hasPrefix("ru") }

    /// «480 000 ₽ (четыреста восемьдесят тысяч рублей 00 копеек)».
    func full(_ value: Double) -> String {
        guard let words = AmountWords.text(value, language: language) else { return money(value) }
        return language.hasPrefix("zh") ? money(value) + "（" + words + "）" : money(value) + " (" + words + ")"
    }

    /// «7 дней», «3 дня»: по‑русски три формы, в других языках две.
    func days(_ n: Int) -> String { String(format: form(n, "%lld день", "%lld дня", "%lld дней").tr, n) }
    /// «в течение» чего: «7 дней», «3 дней», «21 дня».
    func within(_ n: Int) -> String { String(format: form(n, isRussian ? "%lld дня" : "%lld день", "%lld дней", "%lld дней").tr, n) }
    func months(_ n: Int) -> String { String(format: form(n, "%lld месяц", "%lld месяца", "%lld месяцев").tr, n) }
    private func form(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        isRussian ? AmountWords.plural(n, one, few, many) : (n == 1 ? one : many)
    }

    /// Единица после числа: «47 точек», «3 рейса», «18,4 м²».
    func unit(_ unit: String, _ quantity: Double) -> String {
        let forms = ["точка": ("точки", "точек"), "мешок": ("мешка", "мешков"), "рейс": ("рейса", "рейсов")]
        guard let (few, many) = forms[unit] else { return unit.tr }
        // Дробное — «4,5 точки».
        guard quantity == quantity.rounded(), quantity < 1e9 else { return (isRussian ? few : many).tr }
        return form(Int(quantity), unit, few, many).tr
    }

    /// Чтобы строка не рвалась посреди «кв. 12», «7 дней» и «с лентой»: неразрывные пробелы после числа, сокращения и
    /// однобуквенного слова.
    static func typeset(_ text: String) -> String {
        var out = text
        for pattern in ["(?<=[0-9]) (?=\\p{L})", "(?<=(?:^|[^\\p{L}])(?:кв|ул|пр|пер|корп|стр|СП|г|д|№)\\.?) (?=[\\p{L}0-9])", "(?<=(?:^|[^\\p{L}0-9])[А-Яа-яЁё]) (?=\\S)"] {
            out = out.replacingOccurrences(of: pattern, with: "\u{00A0}", options: .regularExpression)
        }
        return out
    }
}

/// Собранный документ: шапка, пункты, таблицы и подписи — без вида. Рисуют его экран и PDF.
struct ContractDocument: Equatable {
    struct Column: Equatable {
        enum Size: Equatable { case number, wide, medium, narrow }
        var title: String
        var size: Size
        var isRight = false
    }

    struct Table: Equatable {
        enum Kind: Equatable { case works, payments }
        var kind: Kind
        var columns: [Column]
        var rows: [[String]]
        /// Последняя строка с итогом; nil — без итога.
        var total: [String]?
    }

    enum Block: Equatable {
        /// Пункт с номером: «2.1».
        case clause(number: String, text: String)
        case table(Table)
    }

    struct Section: Equatable, Identifiable {
        var number: Int
        var title: String
        var blocks: [Block]
        /// Где этот раздел правят; nil — слова общие для всех договоров.
        var step: WorkContract.Step?
        /// Те же пункты обычными словами: номер пункта → что вы обещаете. Свои строки человека пересказывать незачем.
        var plain: [String: String] = [:]
        var id: Int { number }
    }

    /// Сторона в конце документа: кто, как связаться и место для подписи.
    struct Party: Equatable {
        /// «Заказчик».
        var role: String
        var name: String
        /// «Телефон» — «+7 918 123‑45‑67».
        var lines: [String]
    }

    var title: String
    var subtitle: String
    /// «г. Москва»; пусто — не знаем.
    var place: String
    var date: String
    var preamble: String
    var sections: [Section]
    var parties: [Party]
    var signature: String
    var signDate: String
    /// «Это образец. Перед подписанием покажите юристу».
    var warning: String
    /// «Подготовлено в приложении «СтройПлан 3D»» — внизу последней страницы.
    var maker: String

    /// Пустое место, которое вписывают от руки.
    static let blank = "____________________"
}

extension WorkContract {
    /// Предупреждение: на экране и в конце документа.
    static let warning = "Это образец. Перед подписанием покажите юристу"

    /// «Договор № 1».
    var title: String { String(format: "Договор № %lld".tr, number) }

    /// «Плитка, затирка и ещё 4» — в списке договоров.
    var brief: String {
        let names = works.map { $0.title.trNumbers }
        guard names.count > 2 else { return names.joined(separator: ", ") }
        return names.prefix(2).joined(separator: ", ") + " " + String(format: "и ещё %lld".tr, names.count - 2)
    }

    /// Договор простыми словами: пять вопросов, на которые в самом документе ответ искать долго.
    struct Plain: Identifiable, Equatable {
        /// Русские ключи.
        let question: String
        let answer: String
        var id: String { question }
    }

    func plain(_ format: ContractFormat) -> [Plain] {
        var out: [Plain] = []
        if !works.isEmpty {
            let names = works.map { $0.title.trNumbers }
            let shown = names.prefix(3).joined(separator: ", ") + (names.count > 3 ? " " + String(format: "и ещё %lld".tr, names.count - 3) : "")
            out.append(Plain(question: "Что делаем", answer: shown))
        }
        if price > 0 {
            let whose: String
            switch materials {
            case .owner: whose = "Это за работу, материалы покупаете вы.".tr
            case .included: whose = "Материалы уже в этой цене.".tr
            case .receipts: whose = "Это за работу, материалы — отдельно, по чекам.".tr
            }
            out.append(Plain(question: "Сколько стоит", answer: format.money(price) + ". " + whose))
        }
        if let start, let finish {
            var words = format.day(start) + " — " + format.day(finish) + "."
            if penaltyPercent > 0, price > 0 { words += " " + String(format: "Опоздает — минус %@ за каждый день.".tr, format.money(penaltyPerDay)) }
            out.append(Plain(question: "Когда", answer: words))
        }
        if price > 0, !payments.isEmpty {
            let parts = zip(payments, amounts).map { payment, amount in
                format.money(amount) + (payment.condition.isEmpty ? "" : " " + payment.condition.tr)
            }
            out.append(Plain(question: "Как платим", answer: parts.joined(separator: "; ") + "."))
        }
        if warrantyMonths > 0 {
            out.append(Plain(question: "Если сломается", answer: String(format: "Переделает бесплатно: гарантия %1$@, на исправление — %2$@.".tr, format.months(warrantyMonths), format.days(fixDays))))
        }
        return out.map { Plain(question: $0.question, answer: ContractFormat.typeset($0.answer)) }
    }

    /// О чём договор, двумя словами: «плитка на стены», «электрика», «отделка, электрика и ещё 1».
    var subject: String {
        var names: [String] = []
        for work in works {
            // Одна работа — её название; много — этапы ремонта.
            let name = (works.count == 1 || work.stage.isEmpty ? work.title : work.stage).trNumbers.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty, !names.contains(name) { names.append(name) }
        }
        func small(_ text: String) -> String {
            // «ГКЛ» и «ОК‑1» — не трогаем: маленькой делаем только обычную первую букву.
            let second = text.dropFirst().first
            return second?.isUppercase == true || second?.isLetter == false ? text : text.prefix(1).lowercased() + text.dropFirst()
        }
        let shown = names.prefix(2).map(small).joined(separator: ", ")
        return names.count > 2 ? shown + " " + String(format: "и ещё %lld".tr, names.count - 2) : shown
    }

    /// Строка в «Документах» и поиске: «Договор № 1 — Олег Петров, плитка на стены».
    var documentTitle: String {
        let who = [master.name.trimmingCharacters(in: .whitespacesAndNewlines), subject].filter { !$0.isEmpty }.joined(separator: ", ")
        return who.isEmpty ? title : title + " — " + who
    }

    /// Что с договором: «подписан 12 дек.», «ждёт подписи», «черновик, шаг 2 из 5».
    func stateNote(day: (Date) -> String) -> String {
        switch state {
        case .signed: return signedAt.map { String(format: "подписан %@".tr, day($0)) } ?? "подписан".tr
        case .sent: return "ждёт подписи".tr
        case .draft:
            if needsResending { return "поправлен, отправьте заново".tr }
            guard let step else { return "готов к отправке".tr }
            return "черновик".tr + ", " + String(format: "шаг %lld из %lld".tr, step.number, Step.allCases.count)
        }
    }

    /// Пояснение той же строки: «подписан 12 дек. · 180 000 ₽».
    func documentNote(money: (Double) -> String, day: (Date) -> String) -> String {
        price > 0 ? stateNote(day: day) + " · " + money(price) : stateNote(day: day)
    }
}

extension WorkContract.State {
    /// Русские ключи.
    var title: String {
        switch self {
        case .draft: return "Черновик"
        case .sent: return "Отправлен"
        case .signed: return "Подписан"
        }
    }
}

extension WorkContract.Party.Kind {
    var title: String {
        switch self {
        case .person: return "Частное лицо"
        case .selfEmployed: return "Самозанятый"
        case .entrepreneur: return "ИП"
        case .company: return "Фирма"
        }
    }
}

extension WorkContract.Party {
    /// Как сторона называется в документе: «ИП Петров Олег Николаевич», «Петров Олег, самозанятый». Пусто — nil.
    var legalName: String? {
        let clean = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !clean.isEmpty else { return nil }
        switch kind {
        case .person, .company: return clean
        case .selfEmployed: return String(format: "%@, самозанятый".tr, clean)
        case .entrepreneur:
            // «ИП» уже написали сами — второй раз не ставим.
            let first = clean.split(separator: " ").first.map { $0.lowercased() } ?? ""
            return first == "ип" || first == "индивидуальный" ? clean : String(format: "ИП %@".tr, clean)
        }
    }
}

extension ContractDocument {
    /// `masterPhone` — телефон мастера: из личного к договору или из команды объекта.
    static func make(_ contract: WorkContract, papers: ContractPapers = ContractPapers(), masterPhone: String = "", format: ContractFormat) -> ContractDocument {
        let owner = contract.owner.legalName ?? blank, master = contract.master.legalName ?? blank
        let city = contract.city.trimmingCharacters(in: .whitespacesAndNewlines)
        var sections: [Section] = []
        func add(_ title: String, _ step: WorkContract.Step?, _ blocks: [Block]) {
            let number = sections.count + 1
            // Номера пунктов — только у текста: таблица стоит внутри своего пункта.
            var clause = 0
            let numbered = blocks.map { block -> Block in
                switch block {
                case .clause(_, let text):
                    clause += 1
                    return .clause(number: "\(number).\(clause)", text: ContractFormat.typeset(text))
                case .table(var table):
                    table.rows = table.rows.map { $0.map(ContractFormat.typeset) }
                    return .table(table)
                }
            }
            var section = Section(number: number, title: title.tr, blocks: numbered, step: step)
            for index in 1...max(1, clause) where clause > 0 {
                if let text = ContractPlain.words(section: number, clause: index, contract, format) { section.plain["\(number).\(index)"] = ContractFormat.typeset(text) }
            }
            sections.append(section)
        }
        func say(_ text: String) -> Block { .clause(number: "", text: text) }

        add("Предмет договора", .works, subject(contract, format, say: say))
        add("Цена и оплата", .money, money(contract, format, say: say))
        add("Сроки", .dates, dates(contract, format, say: say))
        add("Материалы и порядок на объекте", .terms, site(contract, format, say: say))
        add("Приёмка работ", .terms, acceptance(contract, format, say: say))
        add("Гарантия", .terms, warranty(contract, format, say: say))
        add("Ответственность", .terms, liability(contract, format, say: say))
        add("Расторжение договора", nil, ending(format, say: say))
        add("Прочие условия", .terms, other(contract, say: say))

        let stop = format.language.hasPrefix("zh") ? "。" : "."
        return ContractDocument(
            title: String(format: "Договор подряда № %lld".tr, contract.number),
            subtitle: "на ремонтные и строительные работы".tr,
            // Название города приложение знает только по‑русски.
            place: city.isEmpty || !format.isRussian ? "" : "г. " + city,
            date: format.day(contract.date),
            preamble: ContractFormat.typeset(String(format: "%@ (далее — Заказчик) и %@ (далее — Подрядчик) договорились о следующем.".tr, owner, master)),
            sections: sections,
            parties: [party("Заказчик", contract.owner, phone: contract.ownerPhone, passport: papers.owner),
                      party("Подрядчик", contract.master, phone: masterPhone, passport: papers.master)],
            signature: "Подпись".tr, signDate: "Дата".tr, warning: WorkContract.warning.tr + stop,
            maker: String(format: "Подготовлено в приложении «%@»".tr, format.app))
    }

    // MARK: Разделы

    private static func subject(_ contract: WorkContract, _ format: ContractFormat, say: (String) -> Block) -> [Block] {
        // Точку после адреса ставит сам пункт.
        let address = contract.address.trimmingCharacters(in: CharacterSet(charactersIn: " .,;\n\t"))
        return [say(String(format: "Подрядчик по заданию Заказчика выполняет работы из таблицы ниже и сдаёт их результат, а Заказчик принимает его и оплачивает. Адрес: %@.".tr,
                           address.isEmpty ? blank : address)),
                .table(worksTable(contract, format)),
                say("Подрядчик работает сам или с помощниками и отвечает за них как за себя.".tr),
                say("Дополнительные работы и их цену согласовывают письменно заранее. Работы без согласия Заказчика не оплачиваются.".tr),
                say("Качество работ соответствует договору и строительным нормам, для отделки — СП 71.13330.2017.".tr)]
    }

    private static func worksTable(_ contract: WorkContract, _ format: ContractFormat) -> Table {
        let works = contract.works, prices = contract.workPrices
        // Пустых колонок не печатаем: у работ «своими словами» часто нет ни места, ни объёма.
        let hasPlaces = works.contains { !$0.place.isEmpty }, hasVolume = works.contains { $0.quantity != nil }
        var columns = [Column(title: "№".tr, size: .number), Column(title: "Наименование".tr, size: .wide)]
        if hasPlaces { columns.append(Column(title: "Где".tr, size: .medium)) }
        if hasVolume { columns.append(Column(title: "Сколько".tr, size: .narrow, isRight: true)) }
        if prices != nil { columns.append(Column(title: "Цена".tr, size: .narrow, isRight: true)) }
        let rows = works.enumerated().map { index, work -> [String] in
            var row = ["\(index + 1)", work.title.trNumbers]
            if hasPlaces { row.append(work.place.isEmpty ? "—" : work.place) }
            if hasVolume { row.append(volume(work, format)) }
            if let prices { row.append(format.money(prices[index])) }
            return row
        }
        var total: [String]?
        if let prices {
            total = Array(repeating: "", count: columns.count)
            total?[1] = "Итого".tr
            total?[columns.count - 1] = format.money(prices.reduce(0, +))
        }
        return Table(kind: .works, columns: columns, rows: rows, total: total)
    }

    /// «18,4 м²»; объёма нет — прочерк.
    static func volume(_ work: WorkContract.Work, _ format: ContractFormat) -> String {
        guard let quantity = work.quantity, quantity > 0 else { return "—" }
        let value = format.number((quantity * 10).rounded() / 10)
        return work.unit.isEmpty ? value : value + "\u{00A0}" + format.unit(work.unit, quantity)
    }

    private static func money(_ contract: WorkContract, _ format: ContractFormat, say: (String) -> Block) -> [Block] {
        let price = String(format: "Цена договора — %@. Цена твёрдая: изменить её можно только письменным соглашением.".tr, format.full(contract.price))
        let scope: String
        switch contract.materials {
        case .owner: scope = "В цену входит работа. Материалы Заказчик покупает сам.".tr
        case .included: scope = "В цену входят работа и материалы.".tr
        case .receipts: scope = "В цену входит работа. Материалы Заказчик оплачивает отдельно, по чекам.".tr
        }
        let rows = zip(contract.payments, contract.amounts).enumerated().map { index, item -> [String] in
            let (payment, amount) = item
            let when = [payment.condition.tr, payment.due.map(format.short) ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
            let percent = (payment.percent * 10).rounded() / 10
            let share = format.number(percent) + "\u{00A0}%"
            return ["\(index + 1)", payment.title.tr, when.isEmpty ? "—" : when, share, format.money(amount)]
        }
        let table = Table(kind: .payments, columns: [Column(title: "№".tr, size: .number), Column(title: "Платёж".tr, size: .medium), Column(title: "Когда".tr, size: .wide),
                                                     Column(title: "Доля".tr, size: .number, isRight: true), Column(title: "Сумма".tr, size: .narrow, isRight: true)],
                          rows: rows, total: nil)
        return [say(price), say(scope), say("Порядок оплаты — в таблице.".tr), .table(table),
                say("О каждом платеже Подрядчик даёт чек или расписку. Налоги со своего дохода он платит сам.".tr)]
    }

    private static func dates(_ contract: WorkContract, _ format: ContractFormat, say: (String) -> Block) -> [Block] {
        let start = contract.start.map(format.day) ?? blank, finish = contract.finish.map(format.day) ?? blank
        return [say(String(format: "Начало работ — %@. Окончание — %@.".tr, start, finish)),
                say("Если Заказчик задержал платёж, материалы или доступ на объект, срок сдвигается на столько же дней.".tr),
                say("О любой другой задержке Подрядчик предупреждает сразу. Новый срок действует, если Заказчик согласился письменно.".tr)]
    }

    private static func site(_ contract: WorkContract, _ format: ContractFormat, say: (String) -> Block) -> [Block] {
        let materials: String
        switch contract.materials {
        case .owner:
            materials = String(format: "Материалы покупает Заказчик. Подрядчик заранее, за %@, говорит, что и сколько нужно, проверяет материал до начала работы, расходует его экономно и возвращает остатки.".tr, format.days(3))
        case .included:
            materials = "Материалы покупает Подрядчик. Он отвечает за их качество и по просьбе Заказчика показывает чеки и сертификаты.".tr
        case .receipts:
            materials = String(format: "Материалы покупает Подрядчик по списку, который согласовал с Заказчиком, и отдаёт чеки. Заказчик оплачивает их в течение %@. Остатки принадлежат Заказчику.".tr, format.within(3))
        }
        let waste = contract.waste == .master
            ? "Подрядчик каждый день убирает за собой и сам вывозит строительный мусор. Вывоз входит в цену.".tr
            : "Подрядчик каждый день убирает за собой и складывает строительный мусор в мешки. Вывозит его Заказчик.".tr
        return [say(materials), say(waste),
                say("Подрядчик соблюдает правила дома и часы тишины и возмещает ущерб, который он или его помощники причинили Заказчику и соседям.".tr),
                say("Заказчик может в любое время проверить ход и качество работ, не мешая Подрядчику.".tr)]
    }

    private static func acceptance(_ contract: WorkContract, _ format: ContractFormat, say: (String) -> Block) -> [Block] {
        [say(String(format: "Работы принимают по актам: по этапам и в конце. Акт подписывают на бумаге или на экране телефона в приложении «%@» — стороны признают такую подпись.".tr, format.app)),
         say(String(format: "До того как закрыть трубы, проводку, утепление и гидроизоляцию, Подрядчик заранее, за %@, зовёт Заказчика их осмотреть и сфотографировать.".tr, format.days(1))),
         say(String(format: "Заказчик осматривает работы в течение %@ после сообщения о готовности. Замечания записывают в акт.".tr, format.within(3))),
         say(String(format: "Подрядчик исправляет замечания бесплатно в течение %@. Не исправил — Заказчик вправе уменьшить цену или поручить исправление другим и взыскать расходы с Подрядчика.".tr, format.within(contract.fixDays)))]
    }

    private static func warranty(_ contract: WorkContract, _ format: ContractFormat, say: (String) -> Block) -> [Block] {
        [say(String(format: "Гарантия на работы — %@ со дня подписания итогового акта. Недостатки, которые нашли за это время, Подрядчик исправляет бесплатно в течение %@.".tr,
                    format.months(contract.warrantyMonths), format.within(contract.fixDays))),
         say("Гарантия не действует, если причина — обычный износ, неправильное использование или чужой ремонт.".tr)]
    }

    private static func liability(_ contract: WorkContract, _ format: ContractFormat, say: (String) -> Block) -> [Block] {
        var out: [Block] = []
        if contract.penaltyPercent > 0, contract.price > 0 {
            // Знак процента — внутри подстановки: в переводах он стоит по‑разному.
            func percent(_ value: Double) -> String { format.number(value) + "\u{00A0}%" }
            out.append(say(String(format: "За каждый день просрочки Подрядчик платит Заказчику неустойку: %@ цены договора, то есть %@ в день, но не больше %@ цены — %@. Заказчик вправе вычесть её из платежа.".tr,
                                  percent(contract.penaltyPercent), format.money(contract.penaltyPerDay), percent(contract.penaltyCap), format.money(contract.penaltyLimit))))
        } else {
            out.append(say("За просрочку и другие нарушения стороны отвечают по закону.".tr))
        }
        out.append(say("Договор не уменьшает прав Заказчика, которые ему даёт закон, в том числе закон о защите прав потребителей.".tr))
        return out
    }

    private static func ending(_ format: ContractFormat, say: (String) -> Block) -> [Block] {
        [say("Заказчик вправе отказаться от договора в любое время до сдачи работ. Тогда он оплачивает то, что сделано, и материалы, купленные с его согласия.".tr),
         say("Если Подрядчик не начал работу вовремя или явно не успевает к сроку, Заказчик вправе отказаться от договора и потребовать возместить убытки.".tr),
         say(String(format: "Если Заказчик не платит или не даёт работать, Подрядчик вправе остановить работы, а через %@ после письменного напоминания — отказаться от договора.".tr, format.days(10))),
         say(String(format: "При расторжении стороны составляют акт о сделанном и рассчитываются в течение %@. Подрядчик возвращает неотработанный аванс, ключи и материалы Заказчика.".tr, format.within(10)))]
    }

    private static func other(_ contract: WorkContract, say: (String) -> Block) -> [Block] {
        // Своё — первым: ради этого раздел и открывают. Каждая строка — отдельный пункт.
        let own = contract.extra.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return own.map(say) + [
            say("Сообщения с телефонов, указанных в договоре, — СМС и в мессенджерах — стороны считают письменными.".tr),
            say("Спор сначала решают между собой, срок ответа на письменную претензию — 10 дней. Не договорились — спор решает суд.".tr),
            say("Данные друг друга стороны используют только для этого договора.".tr),
            say("Договор действует со дня подписания до полного исполнения. Составлен в двух экземплярах, по одному каждой стороне.".tr),
            say("Во всём остальном стороны руководствуются главой 37 Гражданского кодекса РФ о подряде.".tr)]
    }

    // MARK: Стороны

    private static func party(_ role: String, _ party: WorkContract.Party, phone: String, passport: ContractPapers.Passport) -> Party {
        func clean(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        var lines = [String(format: "Телефон: %@".tr, clean(phone).isEmpty ? blank : clean(phone))]
        if !clean(party.taxID).isEmpty { lines.append(String(format: "ИНН: %@".tr, clean(party.taxID))) }
        if !passport.isEmpty {
            let paper = [clean(passport.number), clean(passport.issued)].filter { !$0.isEmpty }.joined(separator: ", ")
            if !paper.isEmpty { lines.append(String(format: "Паспорт: %@".tr, paper)) }
            if !clean(passport.address).isEmpty { lines.append(String(format: "Адрес регистрации: %@".tr, clean(passport.address))) }
        }
        return Party(role: role.tr, name: party.legalName ?? blank, lines: lines.map(ContractFormat.typeset))
    }
}

// MARK: - Каждый пункт обычными словами

/// Что значит пункт для хозяина — одной‑двумя фразами. Порядок пунктов — как в `ContractDocument.make`: поменяли там — поменяйте здесь
/// (тест сверяет, что у каждого общего пункта есть слова).
enum ContractPlain {
    static func words(section: Int, clause: Int, _ contract: WorkContract, _ format: ContractFormat) -> String? {
        switch section {
        case 1: return pick(clause, ["Мастер делает только то, что в списке. Вы принимаете и платите.",
                                     "Приведёт помощников — за их работу отвечает сам.",
                                     "Сделал лишнее без вашего согласия — платить за это не нужно.",
                                     "Делать нужно ровно и по нормам: их и проверяют на приёмке."])
        case 2: return money(clause, contract, format)
        case 3: return pick(clause, ["По этим дням видно, опоздал мастер или нет.",
                                     "Задержали деньги или материалы вы — срок сдвигается, мастер не виноват.",
                                     "«Не успеваю» — ещё не новый срок. Новый — только с вашим письменным «да»."])
        case 4: return site(clause, contract)
        case 5:
            if clause == 3 { return String(format: "Мастер сказал «готово» — у вас есть %@, чтобы прийти и проверить.".tr, format.days(3)) }
            if clause == 4 { return String(format: "Нашли недоделку — исправит бесплатно за %@. Не исправил — можно заплатить меньше.".tr, format.days(contract.fixDays)) }
            return pick(clause, ["Подпись пальцем на телефоне — настоящая подпись.", "Трубы и провода вы увидите до того, как их закроют. Фото останутся у вас."])
        case 6: return clause == 1 ? String(format: "Отвалится плитка или треснет шов в эти %@ — переделает бесплатно.".tr, format.months(contract.warrantyMonths))
            : pick(clause, ["", "Сломали сами или чинил кто‑то другой — гарантии нет."])
        case 7:
            guard clause == 1 else { return pick(clause, ["", "Что‑то забыли записать — закон всё равно вас защищает."]) }
            guard contract.penaltyPercent > 0, contract.price > 0 else { return "Сумма за опоздание не названа: получить её будет сложнее.".tr }
            return String(format: "Опоздал на день — минус %1$@ из оплаты. Больше %2$@ удержать нельзя.".tr, format.money(contract.penaltyPerDay), format.money(contract.penaltyLimit))
        case 8: return pick(clause, ["Передумали — расстаться можно в любой день. Платите только за сделанное.",
                                     "Не пришёл вовремя или явно не успевает — можно взять другого.",
                                     "Не платите дольше 10 дней после напоминания — мастер может уйти.",
                                     "Расстались — посчитали сделанное. Лишний аванс, ключи и материалы возвращаются вам."])
        case 9:
            let own = contract.extra.split(whereSeparator: \.isNewline).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
            return pick(clause - own, ["Договорились в переписке — это считается.", "Сначала пробуете решить миром, потом суд.",
                                       "Паспорт и телефон друг друга никому не показываете.", "Работает со дня подписи. По одному экземпляру каждому.",
                                       "О чём не написали, решает закон о подряде."])
        default: return nil
        }
    }

    private static func pick(_ clause: Int, _ words: [String]) -> String? {
        guard words.indices.contains(clause - 1), !words[clause - 1].isEmpty else { return nil }
        return words[clause - 1].tr
    }

    private static func money(_ clause: Int, _ contract: WorkContract, _ format: ContractFormat) -> String? {
        switch clause {
        case 1: return "Посреди ремонта цена не вырастет: только если вы оба это подпишете.".tr
        case 2:
            switch contract.materials {
            case .owner: return "Платите за работу. Плитку, клей и краску покупаете сами.".tr
            case .included: return "Материалы уже в этой цене: отдельно за них не платите.".tr
            case .receipts: return "За материалы платите отдельно и только по чекам.".tr
            }
        case 3:
            guard let first = contract.payments.first else { return "Платите после приёмки, а не вперёд.".tr }
            guard contract.payments.count > 1 else { return (first.isUpfront ? "Всю сумму отдаёте вперёд." : "Платите после приёмки, а не вперёд.").tr }
            let sum = format.money(contract.amounts.first ?? 0) + " (" + format.number(first.percent.rounded()) + "\u{00A0}%)"
            if first.isUpfront { return String(format: "Вперёд отдаёте %@, остальное — когда сделано.".tr, sum) }
            if first.condition.isEmpty { return String(format: "Первый платёж — %@, остальное — по мере работ.".tr, sum) }
            return String(format: "Первый платёж — %1$@, %2$@. Остальное — по мере работ.".tr, sum, first.condition.tr)
        case 4: return "Берите чек или расписку: так видно, что вы заплатили.".tr
        default: return nil
        }
    }

    private static func site(_ clause: Int, _ contract: WorkContract) -> String? {
        switch clause {
        case 1:
            switch contract.materials {
            case .owner: return "Мастер заранее говорит, что купить. Остатки — ваши.".tr
            case .included: return "Материалы покупает мастер и отвечает, если они плохие. Чеки можно попросить.".tr
            case .receipts: return "Мастер покупает по вашему списку и отдаёт чеки. Остатки — ваши.".tr
            }
        case 2: return (contract.waste == .master ? "Мусор мастер вывозит сам, за это доплачивать не нужно." : "Мусор мастер складывает в мешки, вывозите вы.").tr
        case 3: return "Залил соседей или поцарапал лифт — платит мастер.".tr
        case 4: return "Приехать и посмотреть можно в любой день.".tr
        default: return nil
        }
    }
}
