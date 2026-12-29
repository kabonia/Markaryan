import Foundation

// MARK: - Что продаётся на «Кредитах»: наборы, пакет сметы, подписка — словами
// Разбор товаров App Store и сервера на полки: наборы кредитов в ряд, «Смета по проекту» — отдельно (кредитов в ней нет),
// подписка — только если её продают. Здесь же — что купит набор, какой выбран заранее, подпись кнопки, итог покупки и
// подарок новичку. Без StoreKit и экрана — Tests/Credits. Покупает BillingCenter.

/// Товар App Store, как его видит эта логика (`Product` → `StorePrice` в Billing.swift).
struct StorePrice: Equatable, Sendable {
    var id: String
    var name: String
    var note: String
    var price: Decimal
    /// Цена строкой App Store: «1 190,00 ₽», у подписки — с периодом: «990 ₽ / месяц».
    var shown: String
    var style: Decimal.FormatStyle.Currency
    var subscription = false
}

/// Одно предложение.
struct CreditOffer: Identifiable, Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// Набор кредитов.
        case credits(Int)
        /// «Смета по проекту»: одна смета до `positions` позиций и цены материалов на `prices` позиций, кредитов нет.
        case estimate(positions: Int, prices: Int)
        /// Другой пакет функций: состав — словами сервера.
        case bundle
        /// Подписка: столько кредитов каждый месяц.
        case subscription(credits: Int)
    }

    /// Номер товара в App Store.
    let id: String
    let kind: Kind
    let price: Decimal
    let shown: String
    let style: Decimal.FormatStyle.Currency
    /// Название и состав, как их дал App Store или сервер (уже переведены).
    let name: String
    let includes: String?

    var credits: Int? { if case .credits(let n) = kind { return n } else { return nil } }

    /// «100 кредитов», «Смета по проекту».
    var title: String {
        switch kind {
        case .credits(let n): return CreditsText.count(n)
        case .estimate: return "Смета по проекту".tr
        case .bundle, .subscription: return name
        }
    }

    /// Подпись под пакетом: что внутри и что кредиты не нужны; у набора и подписки — nil (там «на что хватит», `CreditBuys`).
    var detail: String? {
        switch kind {
        case .credits, .subscription: return nil
        case .bundle: return includes ?? name
        case .estimate(let positions, let prices):
            let smeta = String(format: "1 смета по документам до %lld позиций".tr, positions)
            let found = prices > 0 ? smeta + " " + String(format: "и цены материалов на %lld позиций".tr, prices) : smeta
            return found + ". " + "Кредиты не нужны.".tr
        }
    }

    /// Главная кнопка: что покупают и за сколько — «Купить 100 кредитов · 1 190 ₽».
    var buy: String {
        let what: String
        switch kind {
        case .credits(let n): what = String(format: "Купить %@".tr, CreditsText.count(n))
        case .estimate: what = "Купить смету по проекту".tr
        case .bundle: what = String(format: "Купить «%@»".tr, name)
        case .subscription: what = "Оформить подписку".tr
        }
        return what + " · " + shown
    }

    /// Мелко под кнопкой: разовая это покупка или она повторяется.
    var terms: String {
        if case .subscription = kind {
            return "Подписка продлевается автоматически, пока её не отменят в настройках Apple ID не позднее чем за 24 часа до конца периода.".tr
        }
        return "Разовая покупка. Сама не продлевается.".tr
    }

    /// «11,90 ₽ за кредит» — только у наборов.
    var each: String? {
        guard let credits, let text = CreditRate.each(price: price, credits: credits, style: style) else { return nil }
        return String(format: "%@ за кредит".tr, text)
    }
}

/// Полки экрана «Кредиты».
struct CreditShelf: Equatable, Sendable {
    /// Наборы кредитов — от меньшего к большему.
    var packs: [CreditOffer] = []
    /// «Смета по проекту» — отдельной строкой под наборами.
    var estimate: CreditOffer?
    /// Другие пакеты функций, если их продают.
    var bundles: [CreditOffer] = []
    var subscriptions: [CreditOffer] = []

    var isEmpty: Bool { packs.isEmpty && estimate == nil && bundles.isEmpty && subscriptions.isEmpty }
    var all: [CreditOffer] { packs + (estimate.map { [$0] } ?? []) + bundles + subscriptions }

    /// Что в товаре, если сервер сейчас не ответил: наборы и пакет узнаём по номеру App Store и называем так же.
    private static let known: [String: CreditOffer.Kind] = [
        "smetapro.v2.credits.100": .credits(100), "smetapro.v2.credits.500": .credits(500), "smetapro.v2.credits.1500": .credits(1500),
        "smetapro.v2.pack.smeta": .estimate(positions: 420, prices: 40),
    ]

    /// - Parameters:
    ///   - items: товары сервера (состав). - store: что ответил App Store (цены).
    init(items: [BillingMe.Item] = [], store: [StorePrice] = []) {
        for product in store {
            let item = items.first { $0.apple == product.id }
            guard let kind = Self.kind(item, product) else { continue }
            let offer = CreditOffer(id: product.id, kind: kind, price: product.price, shown: product.shown, style: product.style,
                                    name: product.name, includes: item?.includesShown ?? (product.note.isEmpty ? nil : product.note))
            switch kind {
            case .credits: packs.append(offer)
            case .estimate: if estimate == nil { estimate = offer } else { bundles.append(offer) }
            case .bundle: bundles.append(offer)
            case .subscription: subscriptions.append(offer)
            }
        }
        packs.sort { ($0.credits ?? 0) < ($1.credits ?? 0) }
        bundles.sort { $0.price < $1.price }
        subscriptions.sort { $0.price < $1.price }
    }

    private static func kind(_ item: BillingMe.Item?, _ product: StorePrice) -> CreditOffer.Kind? {
        if product.subscription { return .subscription(credits: item?.credits ?? 0) }
        guard let item else { return known[product.id] ?? .bundle }
        if let grants = item.grants, !grants.isEmpty {
            // Одна смета и больше ничего, кроме листов и цен к ней, — пакет сметы: 100 позиций и по 40 за каждый лист.
            let onlySmeta = Set(grants.filter { $0.value > 0 }.keys).isSubset(of: ["smeta", "smetaPage", "priceEstimateItem"])
            guard onlySmeta, grants["smeta"] == 1 else { return .bundle }
            return .estimate(positions: 100 + 40 * (grants["smetaPage"] ?? 0), prices: grants["priceEstimateItem"] ?? 0)
        }
        return item.credits > 0 ? .credits(item.credits) : .bundle
    }

    /// Что выбрать заранее: самый маленький набор, а если известно, сколько не хватает, — самый маленький, которого хватит.
    /// Не хватает кредитов, а наборов магазин не дал — заранее ничего: пакет сметы нехватку не закроет.
    func suggested(missing: Int? = nil) -> CreditOffer? {
        guard let missing, missing > 0 else { return packs.first ?? estimate ?? all.first }
        return packs.first { ($0.credits ?? 0) >= missing } ?? packs.last ?? subscriptions.first
    }

    /// Метка «Выгоднее» — у набора с самым дешёвым кредитом, если наборов несколько и он правда дешевле остальных.
    var best: CreditOffer? {
        let priced = packs.compactMap { offer in offer.credits.map { (offer, offer.price / Decimal($0)) } }.sorted { $0.1 < $1.1 }
        guard priced.count > 1, priced[0].1 < priced[1].1 else { return nil }
        return priced[0].0
    }

    /// Кредит в деньгах — по самому маленькому набору этого магазина.
    var rate: CreditRate? {
        packs.first.flatMap { offer in offer.credits.flatMap { CreditRate(price: offer.price, credits: $0, style: offer.style) } }
    }
}

// MARK: - Остатки пакетов

/// Что осталось в купленных пакетах — словами: один вид единиц покрывает несколько работ.
struct PackUnit: Identifiable, Equatable, Sendable {
    let id: String
    /// Русский ключ.
    let title: String
    let symbol: String
    let left: Int

    private static let kinds: [(key: String, title: String, symbol: String)] = [
        ("smeta", "Смета по документам", "doc.text.fill"),
        ("smetaPage", "Листы к большой смете", "doc.on.doc.fill"),
        ("priceEstimateItem", "Цены материалов, позиций", "tag.fill"),
        ("json", "Дизайн комнаты или план по фото", "paintpalette.fill"),
        ("imageEdit", "Рендер или дизайн по фото", "photo.fill"),
        ("vision", "Разбор фото: чек, размеры, штуки", "camera.viewfinder"),
        ("houseScan", "Дом снаружи", "house.lodge.fill"),
        ("material", "Свой материал", "square.grid.3x3.fill"),
        ("helper", "Вопросы Нике", "bubble.left.fill"),
        ("chat", "Вопросы ИИ", "sparkles"),
    ]

    /// Непустые остатки в постоянном порядке; незнакомый вид (сервер новее) не прячем.
    static func list(_ packs: [String: Int]) -> [PackUnit] {
        let known = kinds.compactMap { kind in
            packs[kind.key].flatMap { $0 > 0 ? PackUnit(id: kind.key, title: kind.title, symbol: kind.symbol, left: $0) : nil }
        }
        let names = Set(kinds.map(\.key))
        let other = packs.filter { $0.value > 0 && !names.contains($0.key) }.sorted { $0.key < $1.key }
            .map { PackUnit(id: $0.key, title: "Другие функции ИИ", symbol: "shippingbox.fill", left: $0.value) }
        return known + other
    }
}

// MARK: - На что хватит

/// «Хватит на 25 дизайнов по фото или 14 планов по фото» — под набором, балансом и подарком.
enum CreditBuys {
    /// Работы, по которым меряем: простые, с ними сталкиваются первыми.
    static let measures: [AIWork] = [.photoDesign, .planPhoto]

    /// - Parameter credits: сколько кредитов есть. - Returns: nil — прайса нет или не хватит ни на что.
    static func line(_ credits: Int, me: BillingMe?) -> String? {
        guard let me, me.enabled else { return nil }
        let parts = measures.compactMap { work -> String? in
            guard let price = me.listCredits(work), price > 0, credits / price > 0 else { return nil }
            return count(work, credits / price)
        }
        guard let first = parts.first else { return nil }
        guard parts.count > 1 else { return String(format: "Хватит на %@".tr, first) }
        return String(format: "Хватит на %@ или %@".tr, first, parts[1])
    }

    /// «25 дизайнов по фото», «1 план по фото».
    static func count(_ work: AIWork, _ n: Int) -> String {
        let forms: (String, String, String)
        switch work {
        case .photoDesign: forms = ("%lld дизайн по фото", "%lld дизайна по фото", "%lld дизайнов по фото")
        case .planPhoto: forms = ("%lld план по фото", "%lld плана по фото", "%lld планов по фото")
        default: forms = ("%lld рендер", "%lld рендера", "%lld рендеров")
        }
        // На других языках — две формы: для одного и для нескольких.
        let key = AppLanguage.isRussian ? CreditsText.plural(n, forms.0, forms.1, forms.2) : (n == 1 ? forms.0 : forms.2)
        return String(format: key.tr, n)
    }
}

extension BillingMe {
    /// Цена работы за кредиты без учёта пакетов — «на что хватит» считается по ней.
    func listCredits(_ work: AIWork) -> Int? {
        switch work.cost {
        case .frames(let n): return framesCredits(n)?.top
        case .kinds(let kinds): return kinds.count == 1 ? credits(for: kinds[0]) : nil
        case .atLaunch, .question: return nil
        }
    }
}

// MARK: - «Сколько мне нужно»

/// Человек отмечает, что хочет сделать, — выходит, сколько нужно кредитов и хватит ли своих.
struct CreditPlan: Equatable {
    struct Line: Equatable, Identifiable {
        let work: AIWork
        let price: Int
        var count = 0
        /// Цена — «от N»: точную покажут до запуска.
        var least = false
        var id: AIWork { work }
    }

    /// Дела, с которыми сталкиваются чаще всего; у каких цены нет или она нулевая — в список не попадают.
    static let works: [AIWork] = [.photoDesign, .roomDesign, .render, .planPhoto, .scanDetails, .smeta, .houseOutside, .facade]
    static let limit = 20

    var lines: [Line]
    /// Единицы купленных пакетов: ими платят раньше кредитов.
    var packs: [String: Int] = [:]

    init(price: (AIWork) -> Int?) {
        lines = Self.works.compactMap { work in price(work).flatMap { $0 > 0 ? Line(work: work, price: $0) : nil } }
    }

    init(_ me: BillingMe) {
        self.init { me.listCredits($0) }
        for index in lines.indices {
            let work = lines[index].work
            lines[index].least = work == .smeta && me.smetaByContent
            if let unit = work.packUnit { packs[unit] = me.packLeft(unit) }
        }
    }

    var isEmpty: Bool { lines.allSatisfy { $0.count == 0 } }
    /// Среди отмеченного есть цена «от N».
    var least: Bool { lines.contains { $0.least && $0.count > 0 } }
    func left(_ work: AIWork) -> Int { work.packUnit.flatMap { packs[$0] } ?? 0 }

    /// Кредитов сверх того, что оплатят пакеты.
    var total: Int {
        var packs = packs
        return lines.reduce(0) { sum, line in
            let unit = line.work.packUnit ?? "", packed = min(line.count, packs[unit] ?? 0)
            packs[unit, default: 0] -= packed
            return sum + line.price * (line.count - packed)
        }
    }

    /// Сколько не хватит; хватает — ноль.
    func missing(_ have: Int) -> Int { max(0, total - have) }

    /// Какая часть своих кредитов уйдёт, 0…1.
    func share(_ have: Int) -> Double { total == 0 ? 0 : (have > 0 ? min(1, Double(total) / Double(have)) : 1) }

    mutating func add(_ by: Int, to work: AIWork) {
        guard let index = lines.firstIndex(where: { $0.work == work }) else { return }
        lines[index].count = min(max(lines[index].count + by, 0), Self.limit)
    }
}

extension AIWork {
    /// Единица купленного пакета, которой можно заплатить за эту работу; nil — только кредитами.
    var packUnit: String? {
        switch cost {
        case .frames: return "imageEdit"
        case .kinds(let kinds): return kinds.count == 1 ? BillingMe.packKey(kinds[0]) : nil
        case .atLaunch, .question: return nil
        }
    }
}

// MARK: - Подарок новичку и слово «кредит»

enum CreditGift {
    /// Подарок в кредитах, если сервер числа не прислал.
    static let usual = 10

    /// Что сказать новичку: подарок уже на балансе и не тронут — на что его хватит; ещё не пришёл — когда ждать.
    /// nil — кредиты уже тратили или покупали, говорить о подарке поздно.
    static func line(_ me: BillingMe?) -> String? {
        guard let me, me.enabled else { return nil }
        let gift = me.welcomeCredits ?? usual
        guard gift > 0 else { return nil }
        if me.welcomePending == true {
            guard me.credits <= 0 else { return nil }
            return String(format: "Подарок — %@ — придёт в ближайшие дни".tr, CreditsText.count(gift))
        }
        guard me.credits == gift, me.welcomeUsed != true, me.plan == nil, (me.packs ?? [:]).values.allSatisfy({ $0 <= 0 }) else { return nil }
        let start = String(format: "В подарок %@".tr, CreditsText.count(gift))
        guard let price = me.listCredits(.photoDesign), price > 0, gift / price > 0 else { return start }
        return start + " — " + String(format: "хватит на %@".tr, CreditBuys.count(.photoDesign, gift / price))
    }

    /// Что такое кредит — одной фразой, рядом с первой ценой и на «Кредитах».
    static var meaning: String { "Кредит — не заём: это монета, которой платят только за работу ИИ.".tr }
    /// То же с деньгами: «1 кредит ≈ 12 ₽».
    static func meaning(rate: CreditRate?) -> String {
        guard let rate else { return meaning }
        return meaning + " " + String(format: "1 кредит %@.".tr, rate.about(1))
    }
}

// MARK: - Итог покупки

/// Чем кончилась покупка или восстановление — крупной карточкой: что случилось и что делать дальше.
enum PurchaseOutcome: Equatable, Sendable {
    /// Кредиты уже на балансе.
    case credits(Int)
    /// Пакет или подписка — уже ваши.
    case ready(String)
    /// Оплата прошла, сервер не ответил: покупка дойдёт сама.
    case onItsWay
    /// Оплата прошла, а сервер покупку не принял: сама она не дойдёт, решает оператор.
    case refused
    /// Ждёт подтверждения («Попросить купить», банк).
    case waiting
    case testLimit
    case otherAccount
    case notVerified
    /// App Store не провёл оплату.
    case failed
    case restored
    case nothingToRestore
    case storeUnavailable
    case serverUnavailable

    enum Tone: Equatable, Sendable { case success, info, problem }

    var tone: Tone {
        switch self {
        case .credits, .ready, .restored: return .success
        case .onItsWay, .waiting, .testLimit, .nothingToRestore: return .info
        case .otherAccount, .refused, .notVerified, .failed, .storeUnavailable, .serverUnavailable: return .problem
        }
    }

    /// Деньги ушли или уже идут — вместо «Купить» только «Вернуться» и «Закрыть».
    var paid: Bool {
        switch self {
        case .credits, .ready, .onItsWay, .refused, .waiting: return true
        default: return false
        }
    }

    /// Кредитов ещё нет, а деньги ушли или вот‑вот уйдут: карточка ждёт, пока её закроют, — чтобы не заплатили второй раз.
    var stays: Bool { [.onItsWay, .refused, .waiting].contains(self) }

    /// С чем пишут оператору: тема обращения и начало письма.
    var letter: (topic: String, text: String) {
        switch self {
        case .nothingToRestore: return ("payment", "«Восстановить покупки» ничего не нашло.".tr)
        case .failed: return ("payment", title)
        default: return ("paid", title)
        }
    }

    /// Крупно.
    var title: String {
        switch self {
        case .credits(let n): return "+" + CreditsText.count(n)
        case .ready(let name): return name
        case .onItsWay: return "Оплата прошла, кредиты придут сами".tr
        case .refused: return "Оплата прошла, а кредиты не пришли".tr
        case .waiting: return "Покупка ждёт подтверждения".tr
        case .testLimit: return "Это тестовая покупка".tr
        case .otherAccount: return "Покупка — на другом аккаунте".tr
        case .notVerified: return "Покупка не прошла проверку Apple".tr
        case .failed: return "App Store не провёл оплату".tr
        case .restored: return "Покупки восстановлены".tr
        case .nothingToRestore: return "Восстанавливать нечего".tr
        case .storeUnavailable: return "App Store не ответил".tr
        case .serverUnavailable: return "Нет связи с сервером".tr
        }
    }

    /// Мелко: что дальше. `russia` — российский App Store: там отказ чаще всего из‑за карты; `signedIn` — покупки в аккаунте, а не на этом iPhone.
    func detail(russia: Bool = false, signedIn: Bool = false) -> String {
        switch self {
        case .credits: return "Уже на балансе.".tr
        case .ready: return "Уже можно пользоваться.".tr
        case .onItsWay: return "Второй раз платить не нужно: покупка дойдёт, как только появится связь.".tr
        case .refused: return "Второй раз платить не нужно. Напишите оператору — проверим покупку и начислим.".tr
        case .waiting: return "Как только её одобрят, кредиты придут сами.".tr
        case .testLimit: return "Деньги не списаны. Лимит тестовых покупок на сегодня исчерпан.".tr
        case .otherAccount: return "Например, на старом iPhone. Напишите оператору — перенесём.".tr
        case .notVerified: return "Деньги не списаны или вернутся. Попробуйте ещё раз или напишите оператору.".tr
        case .failed: return russia ? PaymentNote.russia : "Деньги не списаны. Проверьте способ оплаты в Apple ID и попробуйте ещё раз.".tr
        case .restored: return "Всё, что вы покупали, снова здесь.".tr
        case .nothingToRestore:
            return (signedIn ? "Всё купленное — уже на балансе вашего аккаунта. Чего‑то нет — напишите оператору."
                : "Купленное на этом iPhone уже на балансе. Покупали на другом — войдите в аккаунт там и здесь, баланс станет общим.").tr
        case .storeUnavailable: return "Проверьте интернет и попробуйте ещё раз.".tr
        case .serverUnavailable: return "Попробуйте восстановить ещё раз, когда появится связь.".tr
        }
    }

    /// Вопрос решает человек: рядом с итогом — «Написать оператору».
    var needsOperator: Bool { [.otherAccount, .refused, .notVerified, .failed, .nothingToRestore].contains(self) }
}

extension PurchaseOutcome {
    /// Итог «Восстановить покупки»; отменили вход в Apple ID — говорить не о чем.
    init?(_ result: RestoreResult) {
        switch result {
        case .restored: self = .restored
        case .nothingToRestore: self = .nothingToRestore
        case .cancelled: return nil
        case .appStoreFailed: self = .storeUnavailable
        case .serverUnavailable: self = .serverUnavailable
        case .otherAccount: self = .otherAccount
        case .refused: self = .refused
        }
    }
}

/// Как платить в российском App Store: карты он не принимает, только деньги на балансе Apple ID.
enum PaymentNote {
    static var russia: String { "Оплата — с баланса Apple ID: карты российских банков App Store не принимает.".tr }
}

// MARK: - Баланс на экране

/// Остаток словами: пока грузится, не загрузился — с «Повторить», а не «—» и не «0».
enum CreditBalance: Equatable, Sendable {
    case loading
    case failed
    /// Оплата выключена: всё бесплатно.
    case free
    case ready(Int)

    init(me: BillingMe?, failed: Bool) {
        if let me { self = me.enabled ? .ready(me.credits) : .free } else { self = failed ? .failed : .loading }
    }

    /// Под числом или вместо него.
    var text: String {
        switch self {
        case .loading: return "Баланс загружается…".tr
        case .failed: return "Баланс не загрузился".tr
        case .free: return "Сейчас всё бесплатно".tr
        case .ready(let n): return CreditsText.count(n)
        }
    }
}

/// Последний известный остаток: пока сервер молчит, на экране прежнее число с пометкой «нет связи», а не черта и не «0».
enum LastBalance {
    static let key = "credits.last"

    static func save(_ credits: Int, defaults: UserDefaults = .standard) {
        guard read(defaults) != credits else { return }
        defaults.set(credits, forKey: key)
    }
    static func forget(_ defaults: UserDefaults = .standard) { defaults.removeObject(forKey: key) }
    static func read(_ defaults: UserDefaults = .standard) -> Int? { defaults.object(forKey: key) as? Int }
}

extension BillingMe.Plan {
    /// «Про до 12 января» — строкой под остатком; сервер прислал непонятную дату — без неё.
    func line(locale: Locale = .current, now: Date = Date()) -> String {
        let name = (id == "business" ? "Бизнес" : "Про").tr
        guard let day = Self.day(until) else { return name }
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: now)
        var style = Date.FormatStyle(locale: locale, calendar: calendar).day().month(.wide)
        if !sameYear { style = style.year() }
        return String(format: "%@ до %@".tr, name, day.formatted(style))
    }

    /// Первые десять знаков — «2027-01-12», остальное (время, пояс) для подписи не нужно.
    static func day(_ text: String) -> Date? {
        let numbers = text.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard numbers.count == 3 else { return nil }
        var parts = DateComponents()
        parts.year = numbers[0]
        parts.month = numbers[1]
        parts.day = numbers[2]
        parts.hour = 12
        return Calendar(identifier: .gregorian).date(from: parts)
    }
}
