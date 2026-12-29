import Foundation

// MARK: - Цена функции до запуска: одно место на всё приложение
// Что платное и как называется — AIWork.swift, прайс сервера — BillingModel.swift. Здесь — цена работы словами («4 кредита»,
// «от 18 кредитов», «из пакета», «бесплатно»), блок «перед запуском ИИ» (`AIGate`: хватает ли, сколько останется, что на
// главной кнопке) и сумма в деньгах по цене App Store этого человека. Экраны сами цен и формулировок не заводят.
// Только Foundation — Tests/Credits.

enum AIPrice: Equatable, Sendable {
    /// Насколько точна цена до запуска.
    enum Precision: Equatable, Sendable {
        case exact
        /// Точную покажем перед запуском: «от N».
        case from
        /// Больше не спишется: «до N».
        case upTo
    }

    /// Прайс ещё не пришёл.
    case loading
    /// Прайс не загрузился: сервер не ответил.
    case failed
    case free
    /// Из купленного пакета, кредиты не тратятся; `after` — сколько единиц в нём останется.
    case pack(after: Int)
    case credits(Int, Precision)
    /// Зависит от длины или размера — покажет экран перед запуском.
    case atLaunch

    static func credits(_ n: Int) -> AIPrice { .credits(n, .exact) }

    /// Сколько кредитов нужно (nil — кредиты не тратятся или цены ещё нет).
    var credits: Int? { if case .credits(let n, _) = self { return n } else { return nil } }

    /// «4 кредита», «от 18 кредитов», «до 7 кредитов», «из пакета», «бесплатно» — для плиток, строк и кнопок.
    var text: String {
        switch self {
        case .loading: return "цена загружается…".tr
        case .failed: return "цена не загрузилась".tr
        case .free: return "бесплатно".tr
        case .pack: return "из пакета".tr
        case .atLaunch: return "цену покажем до запуска".tr
        case .credits(let n, .exact): return CreditsText.count(n)
        case .credits(let n, .from): return CreditsText.from(n)
        case .credits(let n, .upTo): return CreditsText.upTo(n)
        }
    }

    /// С деньгами — для главной кнопки и блока цены: «7 кредитов ≈ 83 ₽». `rate` nil — без денег.
    func text(rate: CreditRate?) -> String {
        guard let n = credits, let rate else { return text }
        return text + " " + rate.about(n)
    }
}

// MARK: - Цена работы

extension BillingMe {
    /// Цена работы по прайсу сервера. `items` — сколько позиций уйдёт на поиск цен (у счёта штук — снимков, у дизайна по фото — картинок), `frames` — картинок в задаче (места 360°,
    /// кадры ролика): без них — обычная задача.
    func price(_ work: AIWork, items: Int? = nil, frames: Int? = nil) -> AIPrice {
        guard enabled else { return .free }
        switch work.cost {
        case .question:
            guard let q = questions, q.price > 0 else { return .free }
            return q.left > 0 ? .free : .credits(q.price)
        case .atLaunch:
            guard let frames else { return .atLaunch }
            return framePrice(frames)
        case .frames(let usual):
            // Одно место 360° — наименьшая задача: мест может быть больше.
            return framePrice(frames ?? usual, least: frames == nil && usual > 1)
        case .kinds(let kinds):
            return kindsPrice(kinds, items: items, shots: [.photoCount, .planPhoto, .photoDesign].contains(work) ? max(1, items ?? 1) : 1, tool: work.tool, photos: work.photos)
        }
    }

    /// Цена одной картинки из запуска в `count`: каждая — свой запрос. Пакета хватает на все — кредиты не нужны; не хватает — у каждой
    /// свой потолок в кредитах: какие уйдут из пакета, решает сервер.
    func price(_ work: AIWork, each count: Int) -> AIPrice {
        let whole = price(work, items: count, frames: count)
        guard case .credits = whole else { return whole }
        var bare = self
        bare.packs = nil
        return bare.price(work, items: 1, frames: 1)
    }

    /// `least` — «от N»: сколько обычно выходит за самую маленькую задачу.
    private func framePrice(_ frames: Int, least: Bool = false) -> AIPrice {
        guard frames > 0 else { return .free }
        // Картинки из пакета тратятся раньше кредитов, по одной: чего в нём не хватило — кредитами.
        let left = packLeft("imageEdit")
        if left >= frames { return .pack(after: left - frames) }
        guard let price = framesCredits(frames - left), price.top > 0 else { return .free }
        if least { return .credits(price.approx ?? price.top, .from) }
        return .credits(price.top, price.approx != nil ? .upTo : .exact)
    }

    /// Сколько обычно выходит за столько картинок сверх пакета — для «≈ N, не больше M»; nil — отдельной оценки нет.
    func framesApprox(_ frames: Int) -> Int? { framesCredits(max(0, frames - packLeft("imageEdit")))?.approx }

    /// `shots` — сколько одинаковых запросов: снимки счёта штук, листы плана и картинки дизайна по фото оплачиваются поштучно.
    private func kindsPrice(_ kinds: [String], items: Int?, shots: Int = 1, tool: String? = nil, photos: Int = 1) -> AIPrice {
        var total = 0
        var precision = AIPrice.Precision.exact
        var after: [Int] = []
        for kind in kinds {
            // Цены материалов продаются позициями, остальное — штуками. Сколько их, ещё неизвестно: сами по себе — обычные 25,
            // после разбора документа — хотя бы одна («от N»).
            let prices = kind == "priceEstimate25"
            let need = prices ? min(max(items ?? (kinds.count > 1 ? 1 : 25), 1), Self.priceItemsLimit) : shots
            let left = packLeft(kind)
            if left >= need { after.append(left - need); continue }
            guard let credits = prices ? priceEstimateCredits(items: need) : (tool.flatMap { toolCredits($0, photos: photos) } ?? credits(for: kind)).map({ $0 * shots }) else { continue }
            // Готовые цены бесплатны: больше показанного не спишется, меньше — может.
            total += left > 0 ? Int((Double(credits * (need - left)) / Double(need)).rounded(.up)) : credits
            if prices { precision = kinds.count > 1 && items == nil ? .from : .upTo }
            if kind == "smeta", smetaByContent { precision = .from }
        }
        if total > 0 { return .credits(total, precision) }
        return after.min().map { .pack(after: $0) } ?? .free
    }
}

// MARK: - Перед запуском ИИ

/// Блок «перед запуском ИИ»: цена, хватает ли и сколько останется, что написано на главной кнопке и что она делает.
struct AIGate: Equatable, Sendable {
    enum Action: Equatable, Sendable {
        /// Запустить.
        case run
        /// Не хватает кредитов: вместо запуска — «Пополнить», потом вернуться к этому же делу.
        case topUp(missing: Int)
        /// Прайс не загрузился — спросить ещё раз.
        case retry
        /// Подождать: нет сети или цена ещё идёт.
        case wait
    }

    let price: AIPrice
    /// Остаток кредитов (nil — не загрузился или оплата выключена).
    let balance: Int?
    var online = true

    var action: Action {
        guard online else { return .wait }
        switch price {
        case .loading: return .wait
        case .failed: return .retry
        case .free, .pack, .atLaunch: return .run
        case .credits(let need, let precision):
            // Баланс ещё не пришёл, а цена есть: пусть решит сервер — без кредитов он не запустит и не спишет.
            guard let balance else { return .run }
            if balance >= need { return .run }
            // «До N» — верхняя граница: с меньшим остатком может и хватить.
            if precision == .upTo, balance > 0 { return .run }
            return .topUp(missing: need - balance)
        }
    }

    /// Кнопка нажимается (в `wait` — серая, причина — `note`).
    var enabled: Bool { action != .wait }

    /// Подпись главной кнопки: «Сделать · 4 кредита», «Пополнить», «Повторить». `verb` — русский ключ («Сделать»,
    /// «Посчитать», «Сделать ещё раз»).
    func button(_ verb: String = "Сделать") -> String {
        switch action {
        case .topUp: return "Пополнить".tr
        case .retry: return "Повторить".tr
        case .wait, .run:
            switch price {
            case .loading, .failed, .atLaunch, .free: return verb.tr
            case .pack, .credits: return verb.tr + " · " + price.text
            }
        }
    }

    /// Одна строка под ценой: сколько останется, чего не хватает или почему подождать. nil — добавить нечего.
    var note: String? {
        guard online else { return "Нет интернета — запустите, когда связь вернётся".tr }
        switch price {
        case .loading: return "Цена загружается…".tr
        case .failed: return "Цена не загрузилась: сервер не ответил".tr
        case .free: return nil
        case .atLaunch: return "Точную цену покажем до запуска".tr
        case .pack(let after): return after > 0 ? String(format: "Кредиты не тратятся, в пакете останется %lld".tr, after) : "Кредиты не тратятся — это последнее из пакета".tr
        case .credits(let need, let precision):
            guard let balance else { return "Баланс загружается…".tr }
            let have = CreditsText.count(balance)
            if balance >= need {
                switch precision {
                case .exact: return String(format: "У вас %@ — останется %lld".tr, have, balance - need)
                case .from: return String(format: "У вас %@. Точную цену покажем до запуска".tr, have)
                case .upTo: return String(format: "У вас %@ — останется не меньше %lld".tr, have, balance - need)
                }
            }
            if precision == .upTo, balance > 0 { return String(format: "У вас %@ — может не хватить".tr, have) }
            if balance <= 0 { return String(format: "Кредитов нет, нужно %@".tr, CreditsText.count(need)) }
            return String(format: "У вас %@, не хватает %lld".tr, have, need - balance)
        }
    }

    /// Не хватает кредитов — сколько (для «Кредитов»: «Не хватает 3 кредитов» и нужного набора).
    var missing: Int? { if case .topUp(let n) = action { return n } else { return nil } }
}

// MARK: - Сервер просит согласия на цену

/// Сервер не списал: столько кредитов человек ещё не разрешал (`ask_pay`, server/src/billing.js). Для вопросов Нике —
/// бесплатные кончились; для остального — цена выше показанной (`AILaunch.maxCredits`). Спросить и повторить с тем же ключом.
struct AIPayNeeded: LocalizedError, Equatable, Sendable {
    let price: Int
    let balance: Int

    /// Ответ сервера с отказом; nil — это другая ошибка.
    init?(_ data: Data, status: Int) {
        guard status == 402, let body = AIPaymentRefusal(data), body.code == "ask_pay", let price = body.price else { return nil }
        self.price = price
        balance = body.balance ?? 0
    }

    init(price: Int, balance: Int) {
        self.price = price
        self.balance = balance
    }

    var errorDescription: String? { String(format: "Это стоит %@. Ничего не списано.".tr, CreditsText.count(price)) }
}

/// Тело отказа 402: причина, цена и остаток (прежний сервер присылает только текст).
struct AIPaymentRefusal: Decodable, Equatable, Sendable {
    var code: String?
    var price: Int?
    var balance: Int?

    init?(_ data: Data) {
        guard let value = try? JSONDecoder().decode(AIPaymentRefusal.self, from: data) else { return nil }
        self = value
    }

    /// «Не хватает 3 кредитов: нужно 7, на балансе 4» — на языке приложения; nil — чисел нет, остаётся текст сервера.
    var shortage: String? {
        guard code == "no_credits", let price, let balance, price > balance else { return nil }
        return String(format: "Не хватает кредитов: нужно %lld, на балансе %lld.".tr, price, balance)
    }
}

// MARK: - Кредиты в деньгах

/// Сколько стоит один кредит в деньгах — по самому маленькому набору в App Store этого человека: та же валюта и та же цена,
/// что он увидит в «Кредитах».
struct CreditRate: Equatable, Sendable {
    let perCredit: Decimal
    let style: Decimal.FormatStyle.Currency

    /// - Parameters:
    ///   - price: цена набора в App Store. - credits: сколько в нём кредитов.
    init?(price: Decimal, credits: Int, style: Decimal.FormatStyle.Currency) {
        guard credits > 0, price > 0 else { return nil }
        perCredit = price / Decimal(credits)
        self.style = style
    }

    /// Пока магазин не ответил: цена набора с сервера — только там, где валюта точно эта (рубли — в российском App Store,
    /// доллары — в американском). В других странах без ответа магазина денег не показываем.
    static func fallback(country: String?, items: [BillingMe.Item], locale: Locale = .current) -> CreditRate? {
        guard let smallest = items.filter({ $0.credits > 0 && $0.plan == nil }).min(by: { $0.credits < $1.credits }) else { return nil }
        switch country {
        case "RUS": return CreditRate(price: Decimal(smallest.rub), credits: smallest.credits, style: .currency(code: "RUB").locale(locale))
        case "USA": return CreditRate(price: Decimal(smallest.usd), credits: smallest.credits, style: .currency(code: "USD").locale(locale))
        default: return nil
        }
    }

    /// «48 ₽», «$0.60»: у «крупных» денег — без копеек, у мелких — с сотыми.
    func text(_ credits: Int) -> String {
        let sum = perCredit * Decimal(credits)
        let digits = perCredit >= 1 || sum >= 20 ? 0 : 2
        return sum.formatted(style.precision(.fractionLength(digits)))
    }

    /// «≈ 48 ₽».
    func about(_ credits: Int) -> String { "≈ " + text(credits) }

    /// Цена одного кредита в наборе — с сотыми: «11,90 ₽».
    static func each(price: Decimal, credits: Int, style: Decimal.FormatStyle.Currency) -> String? {
        guard credits > 0 else { return nil }
        return (price / Decimal(credits)).formatted(style.precision(.fractionLength(2)))
    }
}
