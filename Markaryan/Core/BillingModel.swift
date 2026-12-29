import Foundation

// MARK: - Баланс и прайс: ответ сервера (GET /v1/billing/me) и чистые расчёты по нему
// Только Foundation — проверяют Tests/Credits, в том числе на ответах прежних серверов: новые поля необязательны.
// Покупки и состояние экрана — BillingCenter (Core/Billing.swift), цены функций — Core/AIPrices.swift.

struct BillingMe: Decodable {
    struct Plan: Decodable { var id: String; var until: String }
    struct Autopay: Decodable { var on: Bool; var title: String? }
    struct Item: Decodable, Identifiable {
        var id: String; var title: String; var titleEn: String?; var plan: String?; var credits: Int; var rub: Double; var usd: Double
        var apple: String?; var days: Int?
        /// Пакет функций: сколько единиц каждой функции даёт (nil — обычные кредиты или подписка).
        var grants: [String: Int]?
        var includes: String?
        /// Состав пакета для карточки: по‑русски — как прислал сервер; на других языках — перевод из каталога,
        /// а если сервер сменил текст и перевода ещё нет — nil (тогда карточка берёт описание из App Store).
        var includesShown: String? {
            guard let includes, !includes.isEmpty else { return nil }
            if AppLanguage.isRussian { return includes }
            let translated = includes.tr
            return translated != includes ? translated : nil
        }
    }
    var enabled: Bool
    var code: String
    var credits: Int
    var plan: Plan?
    var autopay: Autopay?
    var prices: [String: Int]
    var helperFreePerDay: Int?
    /// Бесплатно в день (помощник и другие недорогие функции).
    var freePerDay: [String: Int]?
    /// Сколько бесплатных уже ушло сегодня, по видам (nil — сервер старше: не присылает).
    var freeUsed: [String: Int]?
    var products: [Item]
    var payUrl: String?
    /// Остатки купленных пакетов: вид функции → единиц.
    var packs: [String: Int]?
    /// Пробный период подписки: сколько кредитов на пробу (полный пакет — после первой оплаты).
    struct Trial: Decodable { var days: Int; var credits: Int }
    var trial: Trial?
    /// Цена по размеру задачи (сервер с 04.12): кадр — по движку и разрешению (4K у панорамы 360° дороже), концепция — по
    /// модели, цены рынка — по позициям без готовой цены, фото‑3D — по числу фото. Вышло дешевле оценки — сервер
    /// возвращает разницу сам.
    struct Pricing: Decodable {
        struct GPU: Decodable { var rubPerMin: Double; var photo3dBaseMin: Double; var photo3dMinPerImage: Double; var walkRubPerFrame: Double; var walkRubPerTask: Double }
        var version: Int
        var defaultEngine: String?
        var frames: [String: [String: Int]]
        /// Точная (дробная) цена кадра: многокадровая задача считается целиком, без округления каждого кадра.
        var framesExact: [String: [String: Double]]?
        var defaultModel: String?
        var json: [String: Int]?
        var vision: Int?
        /// Чтение снимка своей моделью: инструмент → цена за одно, два, три, четыре фото.
        var photoTools: [String: [Int]]?
        /// Инструменты без снимка со своей моделью (постройка словами).
        var tools: [String: Int]?
        var chat: Int?
        var priceEstimate25: Int?
        /// Цена поиска цен по числу позиций: место в списке — сколько позиций (0…40).
        var priceEstimateBy: [Int]?
        var gpu: GPU?
        var netRubPerCredit: Double?
        /// Перерисовки после проверки геометрии — за счёт сервера (с 09.12): цена задачи — только её кадры.
        var redrawsFree: Bool?
        /// Смета по документам — по числу позиций, а не по листам (сервер с 09.12): «от» — короткий перечень работ;
        /// перед запуском сервер считает позиции и показывает цену (`smetaQuote`).
        var smetaFrom: Int?
        var smetaQuote: Bool?
        /// Сервер (с 26.12) слышит задание человека к смете и до оплаты отвечает, что увидел в файле и как понял.
        var smetaWish: Bool?
    }
    var pricing: Pricing?
    /// Вопросы Нике на сегодня (сервер с 22.12: голос ответа — внутри вопроса); nil — сервер старше, смотрите `questions`.
    var question: NikaQuestions?
    /// Подарок новичку: сколько в нём кредитов и ждёт ли он ещё (придёт в другой день).
    var welcomeCredits: Int?
    var welcomePending: Bool?
    /// Кредиты уже тратили или покупали: остаток, равный подарку, — уже не подарок. nil — сервер старше.
    var welcomeUsed: Bool?
}

// MARK: Цены по прайсу

extension BillingMe {
    /// Цена функции в кредитах (nil — бесплатно или оплата выключена). С ценой по размеру задачи — для обычной задачи:
    /// кадр 2K движком сервера, концепция моделью сервера, разбор одного фото, 25 позиций без готовой цены.
    func credits(for kind: String) -> Int? {
        guard enabled else { return nil }
        if let p = pricing {
            switch kind {
            case "imageEdit", "image": if let id = p.defaultEngine, let c = p.frames[id]?["2K"] { return c }
            case "json": if let m = p.defaultModel, let c = p.json?[m] { return c }
            case "vision": if let c = p.vision { return c }
            case "chat": if let c = p.chat { return c }
            case "priceEstimate25": if let c = p.priceEstimate25 { return c }
            case "smeta": if let c = p.smetaFrom { return c }
            case "smetaPage": if p.smetaQuote == true { return nil }
            default: break
            }
        }
        guard let price = prices[kind], price > 0 else { return nil }
        return price
    }

    /// Цена инструмента, у которого на сервере своя модель; nil — сервер старше: цена по виду (`credits(for:)`).
    func toolCredits(_ tool: String, photos: Int = 1) -> Int? {
        guard enabled, let pricing else { return nil }
        if let list = pricing.photoTools?[tool], !list.isEmpty { return list[min(max(photos, 1), list.count) - 1] }
        return pricing.tools?[tool]
    }

    /// Больше позиций за один запрос цен сервер не ищет.
    static let priceItemsLimit = 40
    /// «До N» за поиск цен по `items` позициям — столько сервер спишет самое большее.
    func priceEstimateCredits(items: Int) -> Int? {
        guard let base = credits(for: "priceEstimate25") else { return nil }
        let n = min(max(items, 1), Self.priceItemsLimit)
        guard sizeBased else { return base * ((n + 24) / 25) }
        if let by = pricing?.priceEstimateBy, by.indices.contains(n) { return by[n] }
        // Сервер ещё не прислал список: цена 25 позиций по числу поисков (пачками по 5 и треть — повторно), вверх.
        func searches(_ k: Int) -> Int {
            let fresh = (k + 4) / 5
            let again = (k * 3 + 9) / 10
            return fresh + again
        }
        let full = searches(25)
        return (base * searches(n) + full - 1) / full
    }

    /// Цена считается по размеру задачи и сверяется по факту (сервер с 04.12).
    var sizeBased: Bool { pricing != nil }

    /// Смета по документам — по числу позиций: перед запуском сервер считает позиции и показывает цену.
    var smetaByContent: Bool { pricing?.smetaQuote == true }
    var smetaHearsWish: Bool { pricing?.smetaWish == true }

    /// Точная цена кадра (дробная) — для задач из многих кадров (6 граней точки 360°, кадры видеоролика).
    func frameCreditsExact(resolution: String = "2K", engine: String? = nil) -> Double? {
        guard enabled, let p = pricing, let id = engine ?? p.defaultEngine else { return nil }
        return p.framesExact?[id]?[resolution]
    }

    /// Кадр в этом разрешении (4K — панорама 360°) движком, который рисует на сервере первым.
    func frameCredits(resolution: String = "2K", engine: String? = nil) -> Int? {
        guard enabled else { return nil }
        if let p = pricing, let id = engine ?? p.defaultEngine, let c = p.frames[id]?[resolution] { return c }
        return credits(for: "imageEdit")
    }

    /// Запас на перерисовки — четверть кадров задачи, вверх, не меньше одной: сервер, который берёт за перерисовку как за
    /// кадр, может списать и её — тогда она и в цене, и в работе (`GeometryLockedRender`), и нигде больше.
    static func retryBudget(frames: Int) -> Int { max(1, Int((Double(max(1, frames)) * 0.25).rounded(.up))) }

    /// Наибольшая цена задачи из `frames` кадров и ожидаемая по точной цене кадра (nil — отдельной нет). nil — без оплаты.
    func framesCredits(_ frames: Int, resolution: String = "2K", engine: String? = nil) -> (top: Int, approx: Int?)? {
        guard let frame = frameCredits(resolution: resolution, engine: engine) else { return nil }
        guard frames > 0 else { return (0, nil) }
        // Перерисовки после проверки геометрии сервер делает за свой счёт (`redrawsFree`): цена — только кадры.
        let count = pricing?.redrawsFree == true ? frames : frames + Self.retryBudget(frames: frames)
        let top = count * frame
        guard let exact = frameCreditsExact(resolution: resolution, engine: engine), exact > 0 else { return (top, nil) }
        let approx = max(1, Int((Double(count) * exact - 1e-6).rounded(.up)))
        return (top, approx < top ? approx : nil)
    }

    /// Оценка до запуска, итог — по факту (ИИ: модель думает столько, сколько нужно; цены рынка: готовые цены бесплатны).
    func isEstimate(_ kind: String) -> Bool { sizeBased && ["json", "vision", "chat", "priceEstimate25", "smeta", "smetaPage"].contains(kind) }

    /// Под каким ключом сервер хранит остаток пакета: цены материалов продаются позициями.
    static func packKey(_ kind: String) -> String {
        switch kind {
        case "priceEstimate25": return "priceEstimateItem"
        // Картинка по словам — такой же кадр из пакета, как правка фото.
        case "image": return "imageEdit"
        default: return kind
        }
    }
    /// Сколько единиц купленного пакета осталось на эту функцию (0 — пакета нет или оплата выключена).
    func packLeft(_ kind: String) -> Int { enabled ? max(0, packs?[Self.packKey(kind)] ?? 0) : 0 }

    /// Вопросы Нике сегодня: от нового сервера — как есть, от прежнего — по его полям (голос там считался отдельно).
    /// nil — оплата выключена: вопросы ничего не стоят.
    var questions: NikaQuestions? {
        guard enabled else { return nil }
        if var question {
            question.balance = credits // после рендера остаток уже другой, а счёт вопросов — прежний
            return question
        }
        let free = freePerDay?["helper"] ?? helperFreePerDay ?? NikaQuestions.usualFree
        let used = min(free, max(0, freeUsed?["helper"] ?? 0))
        return NikaQuestions(free: free, used: used, left: free - used, price: max(1, prices["assistant"] ?? prices["helper"] ?? 1),
                             voice: false, balance: credits)
    }
}

/// «1 кредит», «3 кредита», «5 кредитов» — русские формы по числу; на других языках — «%lld кредитов» из каталога.
enum CreditsText {
    /// Русское множественное: 1 кредит, 2 кредита, 5 кредитов, 11 кредитов, 21 кредит.
    static func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let hundred = abs(n) % 100, ten = hundred % 10
        if (11...14).contains(hundred) { return many }
        return ten == 1 ? one : (2...4).contains(ten) ? few : many
    }

    static func count(_ n: Int) -> String {
        if AppLanguage.isRussian { return "\(n) " + plural(n, "кредит", "кредита", "кредитов") }
        return n == 1 ? "1 " + "кредит".tr : String(format: "%lld кредитов".tr, n)
    }

    /// «от 1 кредита», «от 18 кредитов».
    static func from(_ n: Int) -> String {
        if AppLanguage.isRussian { return "от " + genitive(n) }
        return String(format: (n == 1 ? "от %lld кредита" : "от %lld кредитов").tr, n)
    }

    /// «до 1 кредита», «до 7 кредитов» — больше не спишется.
    static func upTo(_ n: Int) -> String {
        if AppLanguage.isRussian { return "до " + genitive(n) }
        return String(format: (n == 1 ? "до %lld кредита" : "до %lld кредитов").tr, n)
    }

    /// «Не хватает 3 кредитов» — строкой сверху на «Кредитах».
    static func missing(_ n: Int) -> String {
        if AppLanguage.isRussian { return "Не хватает " + genitive(n) }
        return String(format: (n == 1 ? "Не хватает %lld кредита" : "Не хватает %lld кредитов").tr, n)
    }

    private static func genitive(_ n: Int) -> String { "\(n) " + plural(n, "кредита", "кредитов", "кредитов") }

    /// Цена многокадровой задачи: «≈ 30 кредитов, не больше 36» — обычно спишется около N, больше M не спишется никогда.
    static func estimate(approx: Int?, max top: Int) -> String {
        guard let approx, approx < top else { return count(top) }
        return String(format: "≈ %@, не больше %lld".tr, count(approx), top)
    }

    /// Рядом со значком кредитов слово лишнее: «4 кредита» → «4», «от 18 кредитов» → «от 18», «−7 кредитов» → «−7». Узнаёт только
    /// то, что написали функции выше, на любом языке; прочее — nil, и текст остаётся словами.
    static func short(_ text: String) -> String? {
        guard let first = text.firstIndex(where: \.isNumber), let n = Int(text[first...].prefix(while: \.isNumber)) else { return nil }
        if text == from(n) { return AppLanguage.isRussian ? "от \(n)" : String(format: "от %lld".tr, n) }
        if text == upTo(n) { return AppLanguage.isRussian ? "до \(n)" : String(format: "до %lld".tr, n) }
        for sign in ["", "≈ ", "−", "+"] where text == sign + count(n) { return sign + "\(n)" }
        return nil
    }

    /// Кнопка «Сделать · 4 кредита» → «Сделать», «4» и слова для VoiceOver. nil — цены на кнопке нет.
    static func priced(_ title: String) -> (title: String, price: String, words: String)? {
        guard let dot = title.range(of: " · ", options: .backwards) else { return nil }
        let words = String(title[dot.upperBound...])
        return short(words).map { (String(title[..<dot.lowerBound]), $0, words) }
    }

    /// Только слово под числом баланса: «кредит», «кредита», «кредитов».
    static func word(_ n: Int) -> String {
        if AppLanguage.isRussian { return plural(n, "кредит", "кредита", "кредитов") }
        return (n == 1 ? "кредит" : "кредитов").tr
    }
}
