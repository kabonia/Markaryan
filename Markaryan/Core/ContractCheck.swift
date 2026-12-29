import Foundation

// MARK: - «Проверить чужой договор»: опасные места и чем их заменить
// Текст прочитал сам iPhone (распознавание на устройстве), сюда приходит строками. Ищем то, на чём хозяева теряют деньги: большой
// аванс, цена «может измениться», срока или гарантии нет. Это подсказка по словам договора, а не заключение юриста: чего не нашли — о
// том молчим, непохожий на договор текст так и называем. Правила — для договоров по‑русски. Проверка — Tests/WorkContract.

struct ContractCheck: Equatable {
    enum Risk: String, CaseIterable, Equatable {
        case advance, advanceLost, priceMoves, noDeadline, deadlineMoves, noWarranty, shortWarranty, extraPaid, silentAccept, noBlame, ownerPenalty, noPenalty, noActs

        /// Русские ключи: что не так, чем грозит, что написать вместо.
        var title: String {
            switch self {
            case .advance: return "Большой аванс"
            case .advanceLost: return "Аванс не вернут"
            case .priceMoves: return "Цена может вырасти"
            case .noDeadline: return "Срок не указан"
            case .deadlineMoves: return "Срок меняет мастер"
            case .noWarranty: return "Гарантии нет"
            case .shortWarranty: return "Короткая гарантия"
            case .extraPaid: return "Лишние работы за ваш счёт"
            case .silentAccept: return "Промолчали — значит приняли"
            case .noBlame: return "Мастер ни за что не отвечает"
            case .ownerPenalty: return "Штрафуют только вас"
            case .noPenalty: return "За опоздание мастер не платит"
            case .noActs: return "Приёмки по актам нет"
            }
        }

        var why: String {
            switch self {
            case .advance: return "Обычно берут 10–30 %. Отдадите больше — деньги трудно вернуть, если мастер пропадёт."
            case .advanceLost: return "Передумаете — деньги за несделанное останутся у мастера. По закону вы платите только за сделанное."
            case .priceMoves: return "Посреди ремонта попросят доплатить, и отказаться будет сложно."
            case .noDeadline: return "Не с чего спросить: опоздания как будто нет."
            case .deadlineMoves: return "Мастер сможет переносить срок сколько захочет."
            case .noWarranty: return "Отвалится плитка — доказывать придётся через суд."
            case .shortWarranty: return "Стяжка и плитка показывают брак через несколько месяцев. Обычно дают год или два."
            case .extraPaid: return "Сделают то, о чём не просили, и пришлют счёт."
            case .silentAccept: return "Не успели приехать — работа считается принятой, даже с браком."
            case .noBlame: return "Испортят или зальют соседей — платить будете вы."
            case .ownerPenalty: return "Вы платите за каждый день задержки, а мастер за своё опоздание — ничего."
            case .noPenalty: return "Опоздание ему ничего не стоит."
            case .noActs: return "Нечем подтвердить, что сделано и что нет."
            }
        }

        var fix: String {
            switch self {
            case .advance: return "Аванс — не более 30 % цены договора. Остальное Заказчик оплачивает по этапам, после подписания акта."
            case .advanceLost: return "При отказе Заказчика от договора Подрядчик возвращает неотработанный аванс в течение 10 дней."
            case .priceMoves: return "Цена договора твёрдая. Изменить её можно только письменным соглашением сторон."
            case .noDeadline: return "Работы начинаются ____________ и заканчиваются ____________. Новый срок действует только с письменного согласия Заказчика."
            case .deadlineMoves: return "Изменить срок можно только письменным соглашением сторон."
            case .noWarranty, .shortWarranty: return "Гарантия на работы — 24 месяца со дня подписания итогового акта. Недостатки Подрядчик исправляет бесплатно в течение 7 дней."
            case .extraPaid: return "Дополнительные работы и их цену стороны согласовывают письменно заранее. Работы без согласия Заказчика не оплачиваются."
            case .silentAccept: return "Работы считаются принятыми только после подписания акта обеими сторонами."
            case .noBlame: return "Подрядчик возмещает ущерб, который он или его помощники причинили Заказчику и третьим лицам."
            case .ownerPenalty, .noPenalty: return "За каждый день просрочки Подрядчик платит Заказчику 0,5 % цены договора, но не больше 10 % цены."
            case .noActs: return "Работы принимают по актам: по этапам и в конце. Замечания записывают в акт, Подрядчик исправляет их бесплатно."
            }
        }

        /// Самое дорогое — первым.
        var weight: Int { Self.allCases.firstIndex(of: self) ?? 99 }
        /// Красным — то, на чём теряют деньги; остальное — «лучше добавить».
        var isDanger: Bool { ![.noPenalty, .noActs, .shortWarranty].contains(self) }
    }

    struct Finding: Equatable, Identifiable {
        let risk: Risk
        /// Номер пункта в `clauses`; nil — такого пункта в договоре нет.
        let clause: Int?
        /// Число из договора: «70 %», «3 мес.» — что нашли.
        var value = ""
        var id: String { risk.rawValue }
    }

    /// Договор по пунктам, как прочитали.
    private(set) var clauses: [String] = []
    private(set) var findings: [Finding] = []
    /// Похоже на договор подряда: слов хватает и стороны названы.
    private(set) var isContract = false

    var dangers: [Finding] { findings.filter(\.risk.isDanger) }
    func risks(of clause: Int) -> [Finding] { findings.filter { $0.clause == clause } }

    init(_ lines: [String]) {
        clauses = Self.split(lines)
        let plain = clauses.map(Self.plain), all = plain.joined(separator: " ")
        isContract = all.count > 200 && Self.has(all, "договор|подряд") && Self.has(all, "заказчик|подрядчик|исполнитель")
        guard isContract else { return }
        func first(_ pattern: String, not other: String? = nil) -> Int? { plain.firstIndex { text in
            guard Self.has(text, pattern) else { return false }
            guard let other else { return true }
            return !Self.has(text, other)
        } }
        func add(_ risk: Risk, _ clause: Int?, _ value: String = "") { if !findings.contains(where: { $0.risk == risk }) { findings.append(Finding(risk: risk, clause: clause, value: value)) } }

        // Аванс: самый большой процент у слов «аванс», «предоплата», «до начала работ»; доля остатка в том же пункте не считается.
        var worst: (share: Int, clause: Int)?
        for (index, text) in plain.enumerated() {
            for share in Self.advances(text) where share <= 100 && share > (worst?.share ?? 0) { worst = (share, index) }
        }
        if let worst, worst.share > 30 { add(.advance, worst.clause, "\(worst.share) %") }
        if worst == nil, let index = first("(полная|100 ?%|стопроцентн)[^.]{0,30}(оплат|предоплат)", not: "после|по окончании|по факту|по завершени") { add(.advance, index, "100 %") }
        if let index = first("(аванс|предоплат|уплаченн)[^.]{0,80}(не возвраща|не подлеж[^.]{0,12} возврат|невозвратн|остается у (подрядчик|исполнител))") { add(.advanceLost, index) }

        if let index = first("(цена|стоимость|смет)[^.]{0,80}(может (быть )?(измен|увелич|пересм)|ориентировочн|приблизительн|предварительн)|(подрядчик|исполнитель)[^.]{0,40}вправе[^.]{0,40}(изменить|увеличить|пересмотреть)[^.]{0,30}(цен|стоимост|смет)|(цен|стоимост)[^.]{0,60}в одностороннем порядке",
                             not: "(только|лишь)[^.]{0,40}письменн|(только|лишь|по|путем|на основании|письменн|дополнительн)[^.]{0,40}соглашени|не может быть (измен|увелич)") { add(.priceMoves, index) }

        // Срок: дата или число дней рядом со словами о сроке.
        let term = first("(срок|окончани|заверш|выполн(ить|я[её]т)|сдать|не позднее)[^.]{0,120}(\\d{1,2}[./]\\d{1,2}[./]\\d{2,4}|\\d{1,3}[^.]{0,20}(рабочих|календарных|дн|недел|месяц)|\\d{1,2} (янв|фев|мар|апр|ма|июн|июл|авг|сен|окт|ноя|дек))", not: "гаранти|оплат[^.]{0,40}\\d|аванс")
        if term == nil { add(.noDeadline, first("срок[^.]{0,30}(работ|выполнен)", not: "гаранти")) }
        if let index = first("(подрядчик|исполнитель)[^.]{0,60}вправе[^.]{0,60}(продлить|перенести|изменить)[^.]{0,20}срок|срок[^.]{0,60}(может быть (изменен|продлен|перенесен)|в одностороннем порядке)", not: "письменн|по соглашению") { add(.deadlineMoves, index) }

        if let index = first("гаранти[^.]{0,60}(не предоставля|не распростран|отсутству|не дает)", not: "если|износ|неправильн") { add(.noWarranty, index) }
        else if first("гаранти") == nil { add(.noWarranty, nil) }
        else if let short = plain.enumerated().compactMap({ index, text in Self.warranty(text).map { (months: $0, clause: index) } }).min(by: { $0.months < $1.months }), short.months < 12 {
            add(.shortWarranty, short.clause, String(short.months))
        }

        if let index = first("дополнительн[^.]{0,40}работ[^.]{0,120}(оплачива|подлеж[^.]{0,10} оплат|за счет заказчик)", not: "письменн|согласован|согласовыва|с согласия|по соглашению|не оплачива") { add(.extraPaid, index) }
        // «Приняты после подписания акта» — нормально; плохо, когда приняты, потому что промолчали.
        let silence = "(\\bне ?(подпис|направ|заяв|представ|предостав|предъяв|верн|сообщ|яви|уведом|получ|поступ)|отсутств|молчан|уклон|по истечени)", taken = "(?<!не )счита[а-я]*[^.]{0,40}(принят|подписан)"
        if let index = first(silence + "[^.]{0,200}" + taken + "|" + taken + "[^.]{0,60}(если|при)[^.]{0,80}" + silence, not: "только|обеими сторонами") { add(.silentAccept, index) }
        if let index = first("(подрядчик|исполнитель)[^.]{0,40}не нес[^.]{0,6} (никакой )?ответственност", not: "если|по вине заказчик|непреодолим|форс") { add(.noBlame, index) }

        let pay = "(неустойк|пен[яиюе]|штраф)"
        let master = first("(подрядчик|исполнитель)[^.]{0,60}(уплачива|выплачива|плат|возмеща)[^.]{0,80}" + pay + "|" + pay + "[^.]{0,80}(с подрядчик|с исполнител)|просрочк[^.]{0,60}(подрядчик|исполнител)|(виновн[а-я]* сторон|сторон[а-я]*,? (нарушивш|допустивш|просрочивш))[^.]{0,80}(уплачива|выплачива|плат)")
        let owner = first("заказчик[^.]{0,60}(уплачива|выплачива|плат|обязан)[^.]{0,80}" + pay + "|" + pay + "[^.]{0,80}с заказчик|просрочк[^.]{0,20}оплат")
        if master == nil { if let owner { add(.ownerPenalty, owner) } else { add(.noPenalty, nil) } }
        if !Self.has(all, "\\bакт") { add(.noActs, nil) }

        findings.sort { ($0.risk.isDanger ? 0 : 1, $0.risk.weight) < ($1.risk.isDanger ? 0 : 1, $1.risk.weight) }
    }

    /// Что отправить мастеру: чего просим и на что заменить.
    func letter(tr: (String) -> String) -> String {
        var out = [tr("Здравствуйте! Прочитал договор. Перед подписанием прошу поправить:")]
        for (index, finding) in findings.enumerated() { out.append("\(index + 1). " + tr(finding.risk.title) + ". " + tr("Предлагаю так:") + " «" + tr(finding.risk.fix) + "»") }
        return out.joined(separator: "\n")
    }

    // MARK: Текст

    /// Строки с фото — в пункты: новый начинается с номера или с красной строки после точки.
    static func split(_ lines: [String]) -> [String] {
        var out: [String] = []
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let starts = line.range(of: "^(\\d{1,2}([.]\\d{1,2}){0,2}[.)]?\\s+\\S|[-•–—]\\s)", options: .regularExpression) != nil
            let ended = out.last.map { $0.count > 60 && [".", ";", ":"].contains(String($0.suffix(1))) } ?? true
            if starts || ended { out.append(line) }
            // Перенос по слогам: «неус‑» + «тойка».
            else if let last = out.last, last.hasSuffix("-") || last.hasSuffix("‑"), line.first?.isLowercase == true { out[out.count - 1] = String(last.dropLast()) + line }
            else { out[out.count - 1] += " " + line }
        }
        return out
    }

    static func plain(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "ё", with: "е").replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "ООО", with: "ооо")
    }

    private static func has(_ text: String, _ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }

    /// Что поймали скобки каждого совпадения; не участвовала — пусто.
    private static func groups(_ text: String, _ pattern: String) -> [[String]] {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        let line = text as NSString
        return expression.matches(in: text, range: NSRange(location: 0, length: line.length)).map { match in
            (1..<match.numberOfRanges).map { match.range(at: $0).location == NSNotFound ? "" : line.substring(with: match.range(at: $0)) }
        }
    }

    /// «6», «24 (двадцать четыре)».
    private static let number = "(\\d{1,3})(?:[.,]\\d+)?\\s*(?:\\([а-я ]{3,40}\\)\\s*)?"

    /// Проценты именно аванса: «аванс 30 %», «70 (семьдесят) процентов до начала работ», «аванс 100 000 руб., что составляет 70 %».
    private static func advances(_ text: String) -> [Int] {
        let word = "(?:аванс|предоплат|до начала (?:работ|выполнения))", share = number + "(?:%|процент)", own = "(?:руб\\.|[^.;,%])", gap = own + "{0,40}?"
        return (groups(text, word + "(?:" + own + "{0,80}, что состав[а-я]*)?" + gap + share) + groups(text, share + gap + word)).compactMap { $0.first.flatMap { Int($0) } }
    }

    /// Гарантия в месяцах: «6 месяцев», «1 год», «24 (двадцать четыре) месяца»; не названа — nil. «Гарантийный ремонт за 5 дней» — не срок.
    private static func warranty(_ text: String) -> Int? {
        groups(text, "гаранти(?:(?!р)|ру[а-я]* (?:качеств|результат|сохранн|работ))[а-я]*[^.]{0,80}?" + number + "(месяц|год|лет)")
            .compactMap { found in Int(found[0]).map { found[1] == "месяц" ? $0 : $0 * 12 } }.min()
    }
}
