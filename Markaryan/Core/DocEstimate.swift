import Foundation
import UIKit
import PDFKit
import UserNotifications

// MARK: - «Смета по документам»: models of the server's answer

struct DocPrice: Codable, Hashable {
    var low: Double = 0
    var typical: Double = 0
    var high: Double = 0
    var example: String? = nil
    var sources: [MarketEstimateSource]? = nil
    var missing: Bool? = nil
    /// No reliable market offer: the price auditor's expert price.
    var estimated: Bool? = nil
    /// Searched again after the price auditor found a problem.
    var rechecked: Bool? = nil
    var note: String? = nil
    /// Цену вписал человек (`SmetaWorkspace.ownPrices`): точная, может быть и ноль — «уже куплено».
    var own: Bool? = nil
    var hasPrice: Bool { missing != true && (typical > 0 || own == true) }
    /// Чья это цена — пометка в файлах; рыночная — без пометки.
    var fileNote: String { own == true ? "цена заказчика" : (estimated == true ? "экспертная цена" : "") }
}

struct DocResource: Codable, Hashable, Identifiable {
    var id: String { name + "|" + unit }
    var name: String
    var unit: String
    var norm: Double? = nil
    var waste: Double? = nil
    var quantity: Double
    var price: DocPrice? = nil
    var sum: Double? = nil
    /// Норма расхода и чья цена — графа «Основание» в файлах; нормы нет — не пишем «норма 0».
    var fileNote: String {
        let used = (norm ?? 0) > 0 ? "норма \(CalculationEngine.format(norm ?? 0))" + ((waste ?? 0) > 0 ? ", отходы \(CalculationEngine.format(waste ?? 0)) %" : "")
            : (waste ?? 0) > 0 ? "с запасом \(CalculationEngine.format(waste ?? 0)) %" : ""
        return [used, price?.fileNote ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// Лист, где написана строка сметы: документ и номер листа в нём, с единицы.
struct DocSheetRef: Codable, Hashable {
    var doc: String
    var sheet: Int
}

struct DocWork: Codable, Hashable, Identifiable {
    var id: String
    var section: String
    var name: String
    var unit: String
    var quantity: Double
    var basis: String? = nil
    var confidence: String? = nil
    var added: Bool? = nil
    var price: DocPrice? = nil
    var materials: [DocResource] = []
    var machines: [DocResource] = []
    var laborSum: Double? = nil
    var sum: Double? = nil
    /// На каких листах прочитали объём; прежний сервер и сметы по размерам — nil.
    var sheets: [DocSheetRef]? = nil
    /// Код работы в «Прайсе работ» — у сметы комнат: по нему срок в предложении тот же, что в «Сколько займёт».
    var code: String? = nil
}

struct DocRange: Codable, Hashable { var low: Double = 0; var typical: Double = 0; var high: Double = 0 }

struct DocSection: Codable, Hashable, Identifiable {
    var id: String { title }
    var title: String
    var works: DocRange
    var materials: DocRange
    var machines: DocRange
    var items: [DocWork]
    var total: Double { works.typical + materials.typical + machines.typical }
}

struct DocTotals: Codable, Hashable {
    var works: Double = 0
    var materials: Double = 0
    var machines: Double = 0
    var delivery: Double = 0
    var contingency: Double = 0
    var subtotal: Double = 0
    var vat: Double = 0
    var total: Double = 0
}

struct DocPurchase: Codable, Hashable, Identifiable {
    var id: String { key }
    var key: String
    var name: String
    var unit: String
    var quantity: Double
    var price: DocPrice? = nil
}

struct DocIssue: Codable, Hashable { var severity: String; var text: String }

struct DocEstimateResult: Codable, Hashable {
    struct Totals: Codable, Hashable { var typical: DocTotals; var low: DocTotals; var high: DocTotals }
    struct Options: Codable, Hashable {
        var vat: Bool = false; var vatPct: Double = 22; var deliveryPct: Double = 4; var contingencyPct: Double = 5
        /// «lines» — техника по реальной аренде и доставка рейсами (по умолчанию); «percent» — доставка процентом от материалов. Старые сметы — nil (процент).
        var deliveryMode: String? = nil
        var deliveryAsPercent: Bool { deliveryMode != "lines" }
        /// Налоговый режим исполнителя (`TaxMode`, значение сервера: none, vat_on_top, vat_included, usn5, usn7; в приложении ещё npd).
        /// Старые сметы — nil: тогда режим по флагу `vat`.
        var taxMode: String? = nil
    }
    struct Audit: Codable, Hashable { var verdict: String = ""; var issues: [DocIssue] = []; var added: Int = 0; var pricesChecked: Int? = nil; var pricesFixed: Int? = nil }
    struct ObjectInfo: Codable, Hashable { var name: String? = nil; var type: String? = nil; var area: Double? = nil; var floors: Double? = nil; var summary: String? = nil }
    struct Source: Codable, Hashable { var name: String; var kind: String; var pages: Int }

    var title: String
    var city: String
    var createdAt: String
    var object: ObjectInfo? = nil
    var sections: [DocSection]
    var materials: [DocPurchase] = []
    var machines: [DocPurchase] = []
    var totals: Totals
    var options: Options? = nil
    var assumptions: [String]? = nil
    var discrepancies: [String]? = nil
    var audit: Audit? = nil
    var sources: [Source]? = nil
    var unpriced: Int? = nil
    /// Откуда цены: nil — рыночные предложения города (сервер); "guide" — ориентир по средним ценам (смета дизайна из студии).
    var priceSource: String? = nil
    /// Смета дома, навеса и забора: чьи цены, сколько из них настоящие и когда их обновляли.
    var prices: PriceFacts? = nil

    /// Сервер присылает только у смет по размерам; любое поле может не прийти, а сама смета обязана открыться.
    struct PriceFacts: Codable, Hashable {
        var city: String? = nil
        var updatedAt: String? = nil
        var real: Int? = nil
        var total: Int? = nil
        /// Быстрый расчёт на телефоне: поправка работ на город (1 — Москва), с которой посчитано.
        var labor: Double? = nil

        init(city: String? = nil, updatedAt: String? = nil, real: Int? = nil, total: Int? = nil, labor: Double? = nil) {
            self.city = city
            self.updatedAt = updatedAt
            self.real = real
            self.total = total
            self.labor = labor
        }

        init(from decoder: Decoder) throws {
            guard let c = try? decoder.container(keyedBy: CodingKeys.self) else { return }
            city = try? c.decode(String.self, forKey: .city)
            updatedAt = try? c.decode(String.self, forKey: .updatedAt)
            real = try? c.decode(Int.self, forKey: .real)
            total = try? c.decode(Int.self, forKey: .total)
            labor = try? c.decode(Double.self, forKey: .labor)
        }
    }
}

// MARK: - Налоги: режим исполнителя и что из него следует для итога

/// Налоговый режим исполнителя. НДС «сверху» (22 %, УСН 5 % / 7 %) считает сервер — он уже в итоге сметы;
/// «в том числе» итог не меняет, а самозанятый и «без НДС» отличаются только формулировкой в КП.
enum TaxMode: String, Codable, CaseIterable, Identifiable {
    case noVAT = "none"
    case selfEmployed = "npd"
    case usn5
    case usn7
    case vatOnTop = "vat_on_top"
    case vatIncluded = "vat_included"

    var id: String { rawValue }

    /// Подпись (ключ каталога строк: в экранах — `.tr`).
    var title: String {
        switch self {
        case .noVAT: "Без НДС"
        case .selfEmployed: "Самозанятый (НПД), без НДС"
        case .usn5: "УСН с НДС 5 %"
        case .usn7: "УСН с НДС 7 %"
        case .vatOnTop: "НДС 22 % сверху"
        case .vatIncluded: "НДС 22 % в том числе"
        }
    }

    /// Ставка НДС, %; 0 — без НДС.
    var rate: Double {
        switch self {
        case .noVAT, .selfEmployed: 0
        case .usn5: 5
        case .usn7: 7
        case .vatOnTop, .vatIncluded: 22
        }
    }

    /// НДС начисляется сверху: сумма НДС уже в итоге сметы.
    var addsOnTop: Bool { self == .vatOnTop || self == .usn5 || self == .usn7 }
    /// В итоге есть НДС — сверху или «в том числе».
    var hasVAT: Bool { addsOnTop || self == .vatIncluded }
    /// Значение для сервера (none, npd, vat_on_top, vat_included, usn5, usn7); старый сервер читает только `vat`.
    var serverValue: String { rawValue }

    /// Строка «Налоги» в условиях КП, когда человек не вписал своё основание.
    var defaultBasis: String {
        switch self {
        case .noVAT: "НДС не облагается."
        case .selfEmployed: "Исполнитель применяет налог на профессиональный доход (самозанятый), НДС не облагается. Чек формируется в приложении «Мой налог»."
        case .usn5: "Исполнитель применяет УСН; НДС по ставке 5 % начислен сверху стоимости."
        case .usn7: "Исполнитель применяет УСН; НДС по ставке 7 % начислен сверху стоимости."
        case .vatOnTop: "НДС 22 % начислен сверху стоимости."
        case .vatIncluded: "Цены включают НДС 22 %."
        }
    }

    /// Разбор значения сервера или сохранённого: «vat_on_top», «vatOnTop», «VAT-included», «usn5»…
    init?(parsing raw: String?) {
        guard let raw else { return nil }
        switch raw.lowercased().filter({ $0.isLetter || $0.isNumber }) {
        case "none", "novat", "free", "exempt": self = .noVAT
        case "npd", "selfemployed": self = .selfEmployed
        case "usn5", "usnvat5", "vat5": self = .usn5
        case "usn7", "usnvat7", "vat7": self = .usn7
        case "vatontop", "vatontop22", "ontop", "vat", "vat22": self = .vatOnTop
        case "vatincluded", "vatincluded22", "included": self = .vatIncluded
        default: return nil
        }
    }

    /// Режим сметы: по `taxMode`, у старых смет — по флагу `vat`.
    static func of(_ options: DocEstimateResult.Options?) -> TaxMode {
        if let mode = TaxMode(parsing: options?.taxMode) { return mode }
        return options?.vat == true ? .vatOnTop : .noVAT
    }

    /// Что выбрал человек и что ответил сервер. Старый сервер не знает `taxMode`: тогда «самозанятый» и «в том числе»
    /// (итог без НДС сверху) сохраняем как выбрано; если сервер вернул «без НДС» вместо «самозанятого» — возвращаем «самозанятого».
    static func reconciled(_ options: DocEstimateResult.Options?, chosen: String?) -> DocEstimateResult.Options? {
        guard var options, let chosen = TaxMode(parsing: chosen) else { return options }
        let server = TaxMode.of(options)
        if options.taxMode == nil {
            if !server.addsOnTop && !chosen.addsOnTop { options.taxMode = chosen.rawValue }
        } else if server == .noVAT && chosen == .selfEmployed {
            options.taxMode = chosen.rawValue
        }
        return options
    }

    /// Какой режим печатать в КП: итог с НДС сверху поменять нельзя (НДС уже посчитан); итог без НДС сверху
    /// можно подписать «без НДС», «самозанятый» или «в том числе НДС» — сумма та же.
    static func printable(_ choice: TaxMode?, for r: DocEstimateResult) -> TaxMode {
        let base = r.tax
        guard let choice, !base.addsOnTop, !choice.addsOnTop else { return base }
        return choice
    }

    /// Варианты подписи налога в КП для этой сметы.
    static func printChoices(for r: DocEstimateResult) -> [TaxMode] {
        r.tax.addsOnTop ? [r.tax] : [.noVAT, .selfEmployed, .vatIncluded]
    }
}

extension DocEstimateResult {
    /// Режим, по которому посчитан итог. «Сверху», но сервер НДС не начислил (старый сервер, УСН) — честно «без НДС».
    var tax: TaxMode {
        let mode = TaxMode.of(options)
        if mode.addsOnTop && totals.typical.vat <= 0.5 { return .noVAT }
        return mode
    }

    /// НДС сверху, уже в итоге (0 — НДС не начислялся).
    var vatOnTop: Double { tax.addsOnTop ? totals.typical.vat : 0 }

    /// Ставка в подписях: НДС сверху — как посчитал сервер, иначе — ставка режима.
    func taxRate(_ mode: TaxMode) -> Double { mode == .vatOnTop ? (options?.vatPct ?? 22) : mode.rate }

    /// «В т.ч. НДС»: выделяется из итога, итог не меняется.
    func includedVAT(_ mode: TaxMode) -> Double {
        mode == .vatIncluded ? totals.typical.total * mode.rate / (100 + mode.rate) : 0
    }

    /// Цены — ориентир по средним ценам, а не предложения рынка города.
    var isGuidePrices: Bool { priceSource == "guide" }

    /// НДС 22 % сверху: в итогах материалы без НДС розницы (сервер делит на 1,22), в разделах — по рознице.
    var materialsNetOfVAT: Bool {
        tax == .vatOnTop && abs(sections.reduce(0) { $0 + $1.materials.typical } - totals.typical.materials) > 1
    }

    /// Подпись доставки в итогах: процентом — с процентом; рейсами — просто «Доставка…» (pri-b0).
    var deliveryLabel: String {
        (options?.deliveryAsPercent ?? true)
            ? "Доставка и разгрузка материалов (\(CalculationEngine.format(options?.deliveryPct ?? 4)) %)"
            : "Доставка и разгрузка материалов"
    }
}

struct DocJobStatus: Decodable {
    var id: String
    var status: String
    var stage: String?
    var stageTitle: String?
    var progress: Double?
    var error: String?
    var result: DocEstimateResult?
    /// Оценка перед запуском (статус «quoted»): позиции, листы и цена.
    var quote: DocEstimateQuote?
    /// Что сервер увидел в файлах и как понял задание — до оплаты.
    var brief: DocBrief?
}

/// «Вижу в файле…», «Сделаю так…» — ответ до расчёта: человек проверяет его и поправляет голосом.
struct DocBrief: Decodable, Hashable {
    var seen = ""
    var plan: [String] = []
    /// Что из задания этим расчётом не сделать.
    var cannot: [String] = []
    /// Не больше двух уточнений.
    var questions: [String] = []
    /// Готовые ответы — по порядку вопросов.
    var answers: [[String]] = []

    private enum CodingKeys: String, CodingKey { case seen, plan, cannot, questions, answers }

    init(seen: String = "", plan: [String] = [], cannot: [String] = [], questions: [String] = [], answers: [[String]] = []) {
        self.answers = answers
        self.seen = seen
        self.plan = plan
        self.cannot = cannot
        self.questions = questions
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seen = (try? c.decode(String.self, forKey: .seen)) ?? ""
        plan = (try? c.decode([String].self, forKey: .plan)) ?? []
        cannot = (try? c.decode([String].self, forKey: .cannot)) ?? []
        questions = (try? c.decode([String].self, forKey: .questions)) ?? []
        answers = (try? c.decode([[String]].self, forKey: .answers)) ?? []
    }

    /// Одной речью — для Ники: «Вижу смету на кухню и санузел. Посчитаю только материалы. Кухню не считаю.»
    var spoken: String {
        let all = [seen] + plan + cannot
        return all.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            .map { ".!?…".contains($0.last ?? ".") ? $0 : $0 + "." }.joined(separator: " ")
    }
}

/// «Считаем позиции…»: что нашлось в документах и сколько стоит смета — до списания. Цена — по числу позиций, а не
/// по листам: титул, содержание и общие данные без объёмов не читаются и не оплачиваются. Поля необязательны: сервер
/// может прислать не все.
struct DocEstimateQuote: Decodable, Hashable {
    var positions: Int = 0
    var pages: Int = 0
    var usefulPages: Int = 0
    var skippedPages: Int = 0
    /// «Около N кредитов»: итог — по факту, лишнее вернётся.
    var credits: Int = 0
    /// «Не больше M»: дороже сервер не спишет.
    var maxCredits: Int = 0
    var minutes: Int = 0
    /// Смету покрывает пакет: доплата кредитами сверх него (0 — целиком из пакета); nil — пакета нет.
    var packCredits: Int? = nil
    var resume: Bool = false

    private enum CodingKeys: String, CodingKey { case positions, pages, usefulPages, skippedPages, credits, max, minutes, pack, resume }
    private struct Pack: Decodable { var credits: Int? }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func int(_ key: CodingKeys) -> Int {
            if let v = try? c.decode(Int.self, forKey: key) { return v }
            if let v = try? c.decode(Double.self, forKey: key), v.isFinite { return Int(v.rounded()) }
            return 0
        }
        positions = int(.positions); pages = int(.pages); usefulPages = int(.usefulPages); skippedPages = int(.skippedPages)
        credits = int(.credits); maxCredits = max(int(.max), credits); minutes = int(.minutes)
        if let pack = try? c.decode(Pack.self, forKey: .pack) { packCredits = pack.credits ?? 0 }
        resume = (try? c.decode(Bool.self, forKey: .resume)) ?? false
    }

    /// На сколько кредитов человек соглашается кнопкой «Сделать смету»: «Из пакета» — 0, из пакета с доплатой — доплата, иначе «около N».
    /// Итог по факту сервер держит сам — «не больше M».
    var agreed: Int { packCredits ?? credits }

    /// Пока человек смотрел на цену, она стала другой (пакет потратила соседняя смета): на экране — новая, спрашиваем ещё раз.
    mutating func reprice(_ price: Int) {
        packCredits = nil
        credits = price
        maxCredits = max(maxCredits, price)
    }
}

/// What the person attaches: a PDF (pages rendered to pictures + its text layer), photos of sheets or a text file.
enum DocKind: String, CaseIterable, Identifiable, Codable {
    case ar, kr, tz, smeta, other
    var id: String { rawValue }
    var title: String {
        switch self {
        case .ar: "АР — архитектура"
        case .kr: "КР — конструктив"
        case .tz: "ТЗ"
        case .smeta: "Смета / ВОР на проверку"
        case .other: "Другое (ОВ, ВК, ЭОМ…)"
        }
    }
    var short: String {
        switch self {
        case .ar: "АР"
        case .kr: "КР"
        case .tz: "ТЗ"
        case .smeta: "Смета"
        case .other: "Другое"
        }
    }
    /// Что это, простыми словами: приложение само разложило файлы.
    var plain: String {
        switch self {
        case .ar: "Чертежи"
        case .kr: "Конструкции"
        case .tz: "Задание"
        case .smeta: "Смета"
        case .other: "Документ"
        }
    }
    /// A guess from the file name: «АР», «КЖ», «ТЗ», «смета»…
    static func guess(_ name: String) -> DocKind {
        let n = name.lowercased()
        if n.contains("смет") || n.contains("вор") || n.contains("ведомост") { return .smeta }
        if n.contains("тз") || n.contains("задани") { return .tz }
        if n.contains("кж") || n.contains("кр") || n.contains("км") || n.contains("конструк") || n.contains("фундам") { return .kr }
        if n.contains("ар") || n.contains("архит") || n.contains("план") || n.contains("фасад") { return .ar }
        return .other
    }
}

extension DocEstimateResult.Source {
    /// «Проект (АР, 12 л.)»; у таблицы и текста листов нет.
    var label: String { "\(name) (\(DocKind(rawValue: kind)?.short ?? kind)\(pages > 0 ? ", \(pages) л." : ""))" }
}

struct DocPage { var image: Data; var text: String }

struct DocAttachment: Identifiable {
    var id = UUID()
    var name: String
    var kind: DocKind
    var pages: [DocPage] = []
    var text: String = ""
    /// Excel workbook (.xlsx) as is: the server reads every sheet.
    var xlsx: Data? = nil
    var preview: UIImage? = nil
    /// Содержимое словами — для Ники и подписи «строк с числами»; на сервер отдельно не уходит, в черновик не пишется.
    var words = ""
    /// Строк с числами и длиннее ли файл предела: считаем один раз, подпись файла рисуется на каждую букву задания.
    var rows = 0
    var isCut = false
    /// Сколько листов PDF не взяли.
    var left = 0
    var summary: String {
        if let xlsx {
            return "таблица Excel".tr + " · " + (rows > 0 ? String(format: "строк с числами: %lld".tr, rows) : ByteCountFormatter.string(fromByteCount: Int64(xlsx.count), countStyle: .file))
        }
        if pages.isEmpty { return String(format: "текст · %lld зн.".tr, text.count) }
        guard AppLanguage.isRussian else { return String(format: "Листов: %lld".tr, pages.count) }
        let n = pages.count % 100, last = pages.count % 10
        return "\(pages.count) " + (last == 1 && n != 11 ? "лист" : (2...4).contains(last) && !(12...14).contains(n) ? "листа" : "листов")
    }

    /// Внутри ничего не прочиталось: пустой, повреждён или закрыт паролем.
    var isBlank: Bool { pages.isEmpty && !words.contains { !$0.isWhitespace } }

    /// Взяли не всё: сколько и что делать; nil — файл прочитан целиком.
    var notice: String? {
        if left > 0 { return String(format: "Взяли листов: %lld из %lld, больше за раз не прочитать. Остальные посчитайте отдельной сметой.".tr, pages.count, pages.count + left) }
        guard isCut else { return nil }
        return String(format: "Файл длинный, взяли строк: %lld. Разделите его на части и загрузите каждую.".tr, words.split(separator: "\n").count)
    }

    /// Сколько берёт сервер за одну смету: файлов, листов и байт — запрос до 40 МБ, а картинки в нём на треть тяжелее.
    static let maxDocs = 100, maxPages = 100, maxBytes = 26 << 20
    var weight: Int { pages.reduce(0) { $0 + $1.image.count } + (xlsx?.count ?? 0) }

    /// PDF: every page as a JPEG (long side ~2000 px — dimensions stay readable) plus the text of the page.
    static func fromPDF(_ url: URL, kind: DocKind? = nil, pageBudget: Int, byteBudget: Int = maxBytes) -> DocAttachment? {
        guard let document = PDFDocument(url: url), !document.isLocked else { return nil }
        let name = url.deletingPathExtension().lastPathComponent
        var item = DocAttachment(name: name, kind: kind ?? DocKind.guess(name))
        for index in 0..<min(document.pageCount, max(0, pageBudget)) where item.weight < byteBudget {
            guard let page = document.page(at: index) else { continue }
            // Лист за листом: картинка страницы освобождается сразу после JPEG, а не копится до конца документа.
            autoreleasepool {
                let bounds = page.bounds(for: .mediaBox)
                let scale = min(2000 / max(bounds.width, bounds.height), 3)
                let image = page.thumbnail(of: CGSize(width: bounds.width * scale, height: bounds.height * scale), for: .mediaBox)
                if index == 0 { item.preview = page.thumbnail(of: CGSize(width: 160, height: 160), for: .mediaBox) }
                if let jpeg = image.jpegData(compressionQuality: 0.6) { item.pages.append(DocPage(image: jpeg, text: page.string ?? "")) }
            }
        }
        item.left = document.pageCount - item.pages.count
        return item.pages.isEmpty ? nil : item
    }

    static func fromImage(_ image: UIImage, name: String, kind: DocKind) -> DocAttachment? {
        let longSide = max(image.size.width, image.size.height)
        let scale = min(1, 2200 / max(longSide, 1))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        // Масштаб 1: лист 2200 px — это 2200 px, а не ×3 экрана (иначе ~130 МБ на одно фото).
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        guard let jpeg = resized.jpegData(compressionQuality: 0.65) else { return nil }
        return DocAttachment(name: name, kind: kind, pages: [DocPage(image: jpeg, text: "")], preview: resized)
    }

    /// Прочитать содержимое и по нему же решить, что это за документ: человеку не нужно выбирать вид самому. Не на главном потоке.
    func read(sorts: Bool = true) -> DocAttachment {
        var doc = self
        // У фото слова уже есть — их прочитал iPhone.
        if words.isEmpty { doc.words = xlsx.flatMap { try? SheetText.xlsx($0) } ?? (text.isEmpty ? pages.map(\.text).joined(separator: "\n") : text) }
        doc.rows = SheetText.rows(doc.words)
        doc.isCut = pages.isEmpty && SheetText.isCut(doc.words)
        if doc.preview == nil, !doc.words.isEmpty { doc.preview = SheetPages.render(doc.words, title: name, limit: 1).first }
        guard sorts else { return doc }
        let found = DocReading.classify(name: name, text: doc.words)
        if found.confidence == .high || found.confidence == .medium, let kind = DocKind(rawValue: found.type.serverKind) { doc.kind = kind }
        return doc
    }

    var payload: [String: Any] {
        var item: [String: Any] = ["name": name, "kind": kind.rawValue, "text": text,
                                   "pages": pages.map { ["image": $0.image.base64EncodedString(), "text": $0.text] }]
        if let xlsx { item["xlsx"] = xlsx.base64EncodedString() }
        return item
    }
}

extension DocAttachment {
    /// Документ для черновика (`DocDraft`); сами листы и таблица — `file(имя)`.
    var draft: DocDraft.Doc { DocDraft.Doc(id: id, name: name, kind: kind.rawValue, text: text, pages: pages.map(\.text), hasTable: xlsx != nil, left: left > 0 ? left : nil) }

    func file(_ name: String) -> Data? {
        let doc = draft
        if doc.hasTable, name == doc.table { return xlsx }
        return pages.indices.first { doc.page($0) == name }.map { pages[$0].image }
    }

    /// Документ из черновика; какой‑то лист не прочитался — nil.
    init?(_ doc: DocDraft.Doc, folder: URL) {
        var pages: [DocPage] = []
        for (index, text) in doc.pages.enumerated() {
            guard let image = DocDraftStore.data(doc.page(index), in: folder) else { return nil }
            pages.append(DocPage(image: image, text: text))
        }
        let table = doc.hasTable ? DocDraftStore.data(doc.table, in: folder) : nil
        guard !doc.hasTable || table != nil else { return nil }
        let preview = pages.isEmpty ? nil : ReelImages.downsample(folder.appendingPathComponent(doc.page(0)), maxPixel: 320).map { UIImage(cgImage: $0) }
        self.init(id: doc.id, name: doc.name, kind: DocKind(rawValue: doc.kind) ?? .other, pages: pages, text: doc.text, xlsx: table, preview: preview, left: doc.left ?? 0)
    }
}

extension [DocAttachment] {
    var weight: Int { reduce(0) { $0 + $1.weight } }
    /// Больше за одну смету не прочитать.
    var isFull: Bool { count >= DocAttachment.maxDocs || reduce(0) { $0 + $1.pages.count } >= DocAttachment.maxPages || weight >= DocAttachment.maxBytes }
}

// MARK: - Jobs: created on the server, followed while the app is open, long-polled in the background

@MainActor
final class DocEstimateCenter: ObservableObject {
    static let shared = DocEstimateCenter()

    struct Running: Codable, Identifiable, Hashable {
        var id: String
        var title: String
        var startedAt: Date
        var stage: String = "queued"
        var stageTitle: String = "В очереди"
        var progress: Double = 0
        var error: String? = nil
        /// Налоговый режим, который выбрал человек (`TaxMode.rawValue`): сверяем с ответом сервера.
        var taxMode: String? = nil
        /// Готова, но на iPhone не поместилась: ждёт на сервере, спросим ещё раз.
        var isWaiting: Bool? = nil
    }

    typealias Saved = SavedEstimate

    /// «Запустить» отправлен, а ответа нет (обрыв связи): сервер мог уже списать и запустить смету. Номер задания
    /// помним, пока не узнаем, что с ним, — смета не теряется, а повтор «Запустить» с тем же номером сервер не списывает.
    struct PendingStart: Codable, Hashable {
        var id: String
        var title: String
        var options: DocEstimateResult.Options
        var sentAt: Date
    }

    @Published private(set) var running: [Running] = []
    @Published private(set) var saved: [Saved] = []
    private var followers: [String: Task<Void, Never>] = [:]
    private var pendingStarts: [PendingStart] = []
    private var recovering = false
    /// «Запустить», ответ на который ещё идёт: их не проверяем, чтобы не забыть номер раньше ответа.
    private var starting: Set<String> = []

    private static let runningKey = "doc-estimate-running"
    private static let pendingKey = "doc-estimate-pending-start"
    private static var folder: URL {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("doc-estimates", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    init() {
        running = StoreFiles.list(Running.self, defaultsKey: Self.runningKey)
        pendingStarts = StoreFiles.list(PendingStart.self, defaultsKey: Self.pendingKey)
        saved = StoreFiles.list(Saved.self, at: Self.folder.appendingPathComponent("index.json"))
        restoreLost()
    }

    /// Посчитанная смета лежит на диске, а в списке её нет (список не прочитался или на него не хватило места): она оплачена —
    /// возвращаем строку. Удалённые сюда не попадают: их файл уходит вместе со строкой.
    private func restoreLost() {
        let known = Set(saved.map(\.id) + ["index"])
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: Self.folder.path)) ?? []).filter { $0.hasSuffix(".json") }
        let lost = names.map { String($0.dropLast(5)) }.filter { !known.contains($0) }.compactMap { id -> Saved? in
            guard let result = result(id) else { return nil }
            let file = Self.folder.appendingPathComponent(id + ".json")
            let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            return Saved(id: id, title: result.title, city: result.city, total: result.totals.typical.total, date: date)
        }
        if !lost.isEmpty { saved = (saved + lost).sorted { $0.date > $1.date } }
    }

    func resumeAll() {
        // Загруженные документы ждут, пока смета не готова или не убрана (и та, что не посчиталась, — для «Повторить»).
        // У готовых — листы для «Откуда эта цифра», у последних десяти: дальше место важнее.
        let shown = saved.filter { $0.own == nil }.prefix(10).map(\.id)
        let waiting = Set(running.map(\.id) + pendingStarts.map(\.id) + shown)
        DocDraftStore.queue.async { DocDraftStore.prune(base: UserDataPaths.base, jobs: waiting) }
        for job in running where job.isWaiting == true && !stayed(job.id) { askAgain(job.id) }
        for job in running where job.error == nil && !stayed(job.id) {
            showTask(job)
            follow(job.id)
        }
        recoverStarts()
    }

    /// Готовой смете не хватило места: место освободили — забираем её с сервера, второй раз она не считается и не оплачивается.
    func askAgain(_ id: String) {
        guard let index = running.firstIndex(where: { $0.id == id }) else { return }
        running[index].error = nil
        running[index].isWaiting = nil
        persist()
        follow(id)
    }

    /// Приложение перезапускали, а смета считается на сервере: снова на плашке задач и в «Что сейчас происходит».
    private func showTask(_ job: Running) {
        TaskCenter.shared.resume("smeta-\(job.id)", kind: "smeta", title: job.title == "Смета" ? "Смета".tr : job.title,
                                 symbol: "doc.text.magnifyingglass", stage: Self.stageText(job.stage, server: job.stageTitle),
                                 steps: Self.liveSteps, startedAt: job.startedAt, progress: job.progress, step: Self.liveStep(job.stage))
        TaskCenter.shared.setRemaining("smeta-\(job.id)", LiveProgress.remainingText(LiveProgress.remaining(startedAt: job.startedAt, progress: job.progress, fallback: 480)))
    }

    /// Приложение закрывали, а ответ сервера о смете привезла iOS. Ещё считает — следим дальше, иначе о готовой никто не
    /// скажет; готова — сразу на своё место: уведомление и плашка ведут прямо к ней.
    func landed(_ data: Data) {
        guard let status = try? JSONDecoder().decode(DocJobStatus.self, from: data), let job = running.first(where: { $0.id == status.id }) else { return }
        if status.status == "running" { resumeAll(); return }
        showTask(job)
        apply(status)
    }

    /// iPhone разбудил приложение: спросить о сметах, которые считаются, — ответ могли отложить, а смета уже готова.
    func catchUp() async {
        guard let base = AIServerConfig.marketURL else { return }
        for job in running where job.error == nil {
            guard !Task.isCancelled,
                  let answer = try? await URLSession.shared.data(for: Self.request(base, "v1/ai/smeta/\(job.id)", timeout: 10)),
                  let status = try? Self.decode(answer.0, answer.1) else { continue }
            if status.status == "running" { apply(status) } else if running.contains(where: { $0.id == job.id && $0.error == nil }) {
                showTask(job)
                apply(status)
            }
        }
    }

    /// Ответ на «Запустить» потерялся: спрашиваем сервер по номеру. Смета считается или готова — следим за ней;
    /// не запущена — забываем (ничего не списано); сервер её не знает — тоже забываем; нет связи — спросим в следующий раз.
    private func recoverStarts() {
        guard !recovering, !pendingStarts.isEmpty, let base = AIServerConfig.marketURL else { return }
        let list = pendingStarts.filter { !starting.contains($0.id) }
        guard !list.isEmpty else { return }
        recovering = true
        Task { [weak self] in
            for item in list {
                do {
                    let (data, response) = try await URLSession.shared.data(for: Self.request(base, "v1/ai/smeta/\(item.id)", timeout: 20))
                    let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                    if code == 404 || code == 410 {
                        // Из аккаунта вышли — номер подождёт до входа: смета могла начаться.
                        if await LoginCenter.shared.trustsGone(), !LoginCenter.shared.stayed(item.sentAt) { self?.forgetStart(item.id) }
                        continue
                    }
                    let status = try Self.decode(data, response)
                    self?.forgetStart(item.id)
                    if status.status != "quote" && status.status != "quoted" {
                        self?.begin(item.id, title: item.title, options: item.options)
                    }
                } catch {
                    // Нет связи или сервер недоступен — номер остаётся, спросим при следующем открытии.
                }
            }
            self?.recovering = false
        }
    }

    private func rememberStart(_ id: String, title: String, options: DocEstimateResult.Options) {
        pendingStarts.removeAll { $0.id == id }
        pendingStarts.append(PendingStart(id: id, title: title, options: options, sentAt: Date()))
        persistPending()
    }

    private func forgetStart(_ id: String) {
        guard pendingStarts.contains(where: { $0.id == id }) else { return }
        pendingStarts.removeAll { $0.id == id }
        persistPending()
    }

    private func persistPending() {
        if let data = try? JSONEncoder().encode(pendingStarts) { UserDefaults.standard.set(data, forKey: Self.pendingKey) }
    }

    /// Есть ли готовая смета — без чтения и разбора JSON (для списков, которые проверяют это на каждой перерисовке).
    func hasResult(_ id: String) -> Bool {
        saved.contains { $0.id == id } || FileManager.default.fileExists(atPath: Self.folder.appendingPathComponent("\(id).json").path)
    }

    func result(_ id: String) -> DocEstimateResult? {
        guard let data = try? Data(contentsOf: Self.folder.appendingPathComponent("\(id).json")) else { return nil }
        return try? JSONDecoder().decode(DocEstimateResult.self, from: data)
    }

    /// Удалить смету из списка с «Отменить»: результат, её настройки (закупка, договор, поставки), место в списке и в объекте
    /// вернутся как были. Время вышло — оплаченный результат уходит в «Оплаченные».
    func deleteWithUndo(_ id: String) {
        let done = saved.firstIndex { $0.id == id }.map { (index: $0, item: saved[$0]) }
        let job = running.firstIndex { $0.id == id }.map { (index: $0, item: running[$0]) }
        guard done != nil || job != nil else { return }
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let settings = SmetaWorkspaceStore.url(id: id, folder: SmetaWorkspaceStore.folder(documents: documents))
        let target = DeletionTarget(kind: .docEstimate, key: id, title: done?.item.title ?? job?.item.title ?? "Смета")
        let files = UndoTrash.put(target, extra: [settings])
        saved.removeAll { $0.id == id }
        running.removeAll { $0.id == id }
        persist()
        // Плашка «Смета готова · Открыть смету» и строка в файлах объекта вели бы в пустоту, а её ошибка больше никому не нужна.
        TaskCenter.shared.dismiss("smeta-\(id)")
        HelperCenter.shared.worked("smeta-\(id)")
        let link = ObjectLinks.shared.take(.docEstimate, id: id)
        UndoCenter.shared.deleted(.estimate, note: done != nil && target.paid ? DeletedRecord.keptPaid : nil, files: [files], gone: {
            // Загруженные документы и черновик предложения — когда вернуть смету уже нельзя.
            Self.dropDraft(id)
            ProposalDraftStore.clear(id)
        }) { [self] in
            ObjectLinks.shared.putBack(link)
            if let done { saved.putBack(done.item, at: done.index) }
            if let job {
                running.putBack(job.item, at: job.index)
                if job.item.error == nil { follow(id) }
            }
            persist()
        }
    }

    /// Сохранённая смета, как её видит человек: со своими строками и ценами, без убранного, в выбранном налоге. Читает файл —
    /// при каждой перерисовке не звать.
    func chosen(_ id: String) -> ScopedEstimate? { result(id).map { $0.chosen(Self.workspace(id)) } }

    /// Правки сметы: из открытого экрана, иначе — с диска.
    private static func workspace(_ id: String) -> SmetaWorkspace { SmetaWorkspaceModel.current(id: id) }

    /// Удалить смету: готовый (оплаченный) результат уходит в «Оплаченные», из списков — сразу.
    func delete(_ id: String) {
        let title = saved.first { $0.id == id }?.title ?? running.first { $0.id == id }?.title ?? "Смета"
        DataDeletion.remove(.docEstimate, key: id, title: title)
        saved.removeAll { $0.id == id }
        running.removeAll { $0.id == id }
        Self.dropDraft(id)
        try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent("\(id).json"))
        // Настройки сметы (закупка, договор, поставки) — сразу вместе с ней, не ждём prune при следующем открытии сметы.
        // Сюда же приходит удаление объекта целиком (DataDeletionCenter.purge) и из списка (DataDeletionCenter.delete).
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        SmetaWorkspaceStore.remove(id: id, folder: SmetaWorkspaceStore.folder(documents: documents))
        ProposalDraftStore.clear(id)
        // И из объекта: иначе в «Документах» осталась бы строка, за которой сметы нет.
        ObjectLinks.shared.unlink(.docEstimate, id: id)
        persist()
    }

    /// Смета без документов (дом, навес, ангар, забор, быстрый расчёт ремонта): сервер её не хранит — сохраняем сами в «Мои сметы».
    /// Те же ответы ещё раз — та же запись: цены и дата новые, выбор «что надо, что не надо» и свои цены остаются. `key` — ответы, от
    /// которых зависит сумма (`counted`); nil — все. `object` — в какой объект её сразу положить; nil — только в «Мои сметы».
    /// `house` — номер обмера дома. `previous` — из какой сметы нажали «изменить»: свои цены и выбор переходят в новую.
    /// Не записалась на диск — nil: «Сохранено» не писать.
    @discardableResult
    func keep(_ result: DocEstimateResult, _ kind: OwnEstimate, answers: String, key: String? = nil, object: UUID? = nil,
              house: String? = nil, from previous: String? = nil) -> String? {
        let id = kind.id(answers: key ?? answers, object: object)
        let before = self.result(id)
        guard let data = try? JSONEncoder().encode(result),
              (try? data.write(to: Self.folder.appendingPathComponent("\(id).json"), options: .atomic)) != nil else { return nil }
        // Комнат стало больше — номера строк другие: выбор человека идёт за своей строкой, а не остаётся на чужом номере. Правим
        // модель, а не файл: если смета сейчас открыта, её запись вернула бы старые номера.
        let edits = SmetaWorkspaceModel.shared(id: id)
        if let before, edits.workspace.follow(from: before, to: result) { edits.flush() }
        if let previous, previous != id, !edits.workspace.changesEstimate, let old = self.result(previous) {
            edits.workspace = Self.workspace(previous).carried(from: old, to: result)
            edits.flush()
        }
        // Сумма — с тем, что человек уже добавил и убрал в этой смете.
        let total = result.chosen(edits.workspace).result.totals.typical.total
        // Смету дома изменили — она всё так же этого дома, и новая сумма встаёт на его страницу.
        let house = house ?? saved.first { $0.id == id }?.house ?? previous.flatMap { old in saved.first { $0.id == old }?.house }
        saved = Saved.adding(Saved(id: id, title: result.title, city: result.city, total: total, date: Date(), answers: answers, house: house), to: saved)
        persist()
        if let object {
            ObjectLinks.shared.link(.docEstimate, id: id, to: object, title: result.title, subtitle: CalculationEngine.money(total))
        } else {
            // Лежит в объекте, куда её положили руками, — сумма в его списке тоже новая.
            ObjectLinks.shared.setSubtitle(.docEstimate, id: id, CalculationEngine.money(total))
        }
        return id
    }

    /// Sends everything to the server and starts following the job (old way: the price — by sheets, charged at once).
    func start(title: String, city: String, text: String, docs: [DocAttachment], options: DocEstimateResult.Options) async throws -> String {
        guard let base = AIServerConfig.marketURL else { throw DocEstimateError.noServer }
        let status = try await Self.send(base, "v1/ai/smeta", body: Self.body(title: title, city: city, text: text, docs: docs, options: options), timeout: 180)
        return begin(status.id, title: title, options: options)
    }

    /// Ответ «Считаем позиции…»: оценка (ничего не списано) или — старый сервер, который оценок не знает, — уже запущенная смета.
    enum QuoteAnswer {
        case quoted(id: String, quote: DocEstimateQuote, brief: DocBrief?)
        case started(id: String)
    }

    /// «Считаем позиции…»: документы уходят на сервер, он сортирует листы (где объёмы, где титул и общие данные) и
    /// считает позиции — бесплатно; цена — по позициям. Документы ждут «Запустить» на сервере, второй раз их не шлём.
    /// `wish` — задание человека. `from` — прежняя оценка этих же документов: поменяли только слова — файлы второй раз не шлём.
    func quote(title: String, city: String, text: String, wish: String = "", docs: [DocAttachment], options: DocEstimateResult.Options, from previous: String? = nil) async throws -> QuoteAnswer {
        guard let base = AIServerConfig.marketURL else { throw DocEstimateError.noServer }
        let hears = BillingCenter.shared.me?.smetaHearsWish == true
        // Прежний сервер отдельного задания не знает: дописываем к списку работ — так он хотя бы прочитает его как пожелание.
        let told = hears || wish.isEmpty ? text : [text, "Пожелания: " + wish].filter { !$0.isEmpty }.joined(separator: "\n")
        var body = Self.body(title: title, city: city, text: told, docs: docs, options: options)
        body["quote"] = true
        if hears {
            body["brief"] = true
            body["wish"] = wish
        }
        var status: DocJobStatus
        if hears, let previous {
            var short = body
            short["docs"] = nil
            short["text"] = nil
            short["from"] = previous
            do { status = try await Self.send(base, "v1/ai/smeta", body: short, timeout: 60) } catch let error as DocEstimateError where error.docsGone {
                status = try await Self.send(base, "v1/ai/smeta", body: body, timeout: 180)
            }
        } else {
            status = try await Self.send(base, "v1/ai/smeta", body: body, timeout: 180)
        }
        // Старый сервер не знает оценок и сразу запустил смету — дальше как раньше.
        if status.status == "running" { return .started(id: begin(status.id, title: title, options: options)) }
        let deadline = Date().addingTimeInterval(240)
        var lost: URLError?
        while status.status == "quote", Date() < deadline {
            try await Task.sleep(for: .milliseconds(1500))
            // Связь пропала на минуту — сервер считает дальше: спрашиваем снова, а не шлём все листы заново.
            do {
                let (data, response) = try await URLSession.shared.data(for: Self.request(base, "v1/ai/smeta/\(status.id)", timeout: 20))
                lost = nil
                if let code = (response as? HTTPURLResponse)?.statusCode, code >= 500 { continue }
                status = try Self.decode(data, response)
            } catch let error as URLError where error.code != .cancelled { lost = error }
        }
        if let lost { throw lost }
        if status.status == "quoted", let quote = status.quote { return .quoted(id: status.id, quote: quote, brief: status.brief) }
        if status.status == "running" { return .started(id: begin(status.id, title: title, options: options)) }
        throw DocEstimateError.server(AIErrorText.localized(status.error ?? "Не удалось посчитать позиции. Попробуйте ещё раз.", status: 500))
    }

    /// «Запустить»: сервер списывает оценку (итог — по факту, не больше потолка) и считает смету по уже отсортированным листам.
    /// Номер задания запоминаем до запроса: если ответ потеряется, смета найдётся по номеру (`recoverStarts`), а повтор
    /// «Запустить» с тем же номером сервер второй раз не списывает — он просто вернёт состояние уже запущенной сметы.
    /// `agreed` — цена с экрана (`DocEstimateQuote.agreed`): дороже сервер не спишет, а спросит — `AIPayNeeded`, ничего не списано.
    func confirm(_ id: String, title: String, options: DocEstimateResult.Options, hasDocs: Bool = true, agreed: Int) async throws {
        guard let base = AIServerConfig.marketURL else { throw DocEstimateError.noServer }
        // Запуск отдаёт ИИ то, что ушло при оценке: документы или только описание. Согласие могли отозвать после расчёта цены.
        guard await AIConsent.require(hasDocs ? .document : .text) else { throw AIConsentDeclined() }
        rememberStart(id, title: title, options: options)
        starting.insert(id)
        defer { starting.remove(id) }
        var request = Self.request(base, "v1/ai/smeta/\(id)/start", timeout: 60)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["maxCredits": agreed])
        // Обрыв связи — ошибка уходит наверх, номер остаётся в памяти.
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        // Сервер отказал (не хватает кредитов, оценка устарела, не найдена) — смета не запущена, номер не нужен.
        // 5xx — ответ мог потеряться по дороге: номер помним, повтор безопасен.
        if (400...499).contains(code) { forgetStart(id) }
        // Как обрыв связи: экран оставляет оценку, повтор «Запустить» — с тем же номером.
        if code >= 500 { throw URLError(.badServerResponse) }
        if let need = AIPayNeeded(data, status: code) { throw need }
        let status = try Self.decode(data, response)
        forgetStart(id)
        if status.status == "failed" { throw DocEstimateError.server(AIErrorText.localized(status.error ?? "Не удалось посчитать смету. Попробуйте ещё раз.", status: 500)) }
        begin(status.id, title: title, options: options)
    }

    private static func body(title: String, city: String, text: String, docs: [DocAttachment], options: DocEstimateResult.Options) -> [String: Any] {
        [
            "title": title, "city": city, "text": text, "docs": docs.map(\.payload),
            "options": ["vat": options.vat, "deliveryPct": options.deliveryPct, "contingencyPct": options.contingencyPct, "deliveryMode": options.deliveryMode ?? "lines",
                        "taxMode": TaxMode.of(options).serverValue],
        ]
    }

    private static func send(_ base: URL, _ path: String, body: [String: Any], timeout: TimeInterval) async throws -> DocJobStatus {
        guard await AIConsent.require(forPath: path, body: body) else { throw AIConsentDeclined() }
        var request = Self.request(base, path, timeout: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        return try Self.decode(data, response)
    }

    /// Листы этой сметы, пока они есть на iPhone: имя документа и картинки по порядку. Читать не на главном потоке.
    nonisolated static func sheets(_ id: String) -> [(doc: String, files: [URL])] {
        let folder = DocDraftStore.folder(id, base: UserDataPaths.base)
        guard let draft = DocDraftStore.load(folder) else { return [] }
        return draft.docs.map { doc in (doc.name, doc.pages.indices.map { folder.appendingPathComponent(doc.page($0)) }) }.filter { !$0.files.isEmpty }
    }

    /// Смету убрали: загруженные документы больше не нужны.
    private static func dropDraft(_ id: String) {
        DocDraftStore.queue.async { DocDraftStore.clear(DocDraftStore.folder(id, base: UserDataPaths.base)) }
    }

    /// Смета пошла: в список «Считается», живой прогресс, уведомление в конце.
    @discardableResult
    private func begin(_ id: String, title: String, options: DocEstimateResult.Options) -> String {
        // Документы этой сметы — под её номер: не посчитается — «Повторить» начнёт с них, а анкета снова пустая. Это уже повтор —
        // прежняя неудачная попытка из списка уходит: её документы теперь здесь, и «Повторить» у неё открыл бы пустую анкету.
        DocDraftStore.queue.async {
            guard let last = DocDraftStore.launched(id, base: UserDataPaths.base), last != DocDraftStore.new else { return }
            Task { @MainActor in DocEstimateCenter.shared.replaced(last) }
        }
        guard !running.contains(where: { $0.id == id }) else { follow(id); return id }
        running.insert(Running(id: id, title: title.isEmpty ? "Смета" : title, startedAt: Date(), taxMode: TaxMode.of(options).rawValue), at: 0)
        DataLedger.record(.docEstimate, key: id)
        persist()
        // Dynamic Island и экран блокировки: шаги сметы, «живая» рулетка до расчётного окончания.
        LiveProgress.shared.start("smeta-\(id)", kind: "smeta", title: title.isEmpty ? "Смета".tr : title, symbol: "doc.text.magnifyingglass",
                                  stage: "В очереди".tr, steps: Self.liveSteps, expected: 600)
        BackgroundAI.askForNotificationsOnce()
        follow(id)
        return id
    }

    /// Неудачная попытка, документы которой ушли в новую смету. `folder` — имя папки её черновика.
    private func replaced(_ folder: String) {
        let gone = running.filter { $0.error != nil && DocDraftStore.name($0.id) == folder }
        guard !gone.isEmpty else { return }
        for job in gone { DataLedger.forget(.docEstimate, key: job.id) }
        running.removeAll { job in gone.contains { $0.id == job.id } }
        persist()
    }

    func follow(_ id: String) {
        guard followers[id] == nil, let base = AIServerConfig.marketURL else { return }
        followers[id] = Task { [weak self] in
            // Progress for the screen while the app is open…
            let progress = Task { [weak self] in
                while !Task.isCancelled {
                    if UIApplication.shared.applicationState == .active,
                       let answer = try? await URLSession.shared.data(for: Self.request(base, "v1/ai/smeta/\(id)", timeout: 20)),
                       let status = try? Self.decode(answer.0, answer.1) {
                        await self?.apply(status)
                        if status.status != "running" { return }
                    }
                    try? await Task.sleep(for: .seconds(4))
                }
            }
            // …and the end through the background session: iOS keeps the request while the app is minimised.
            // Пока смета считается — следим (сервер отвечает раз в ~4 мин). Сбои связи и сервера — с паузой 5 с → 1 мин;
            // после 30 мин сбоев подряд перестаём, но без ошибки: смета остаётся в «Считается», и слежение продолжится,
            // когда приложение снова откроют (`resumeAll`).
            var failingSince: Date? = nil
            var pause: Double = 5
            while !Task.isCancelled {
                var wait = Self.request(base, "v1/ai/smeta/\(id)/wait", timeout: 900)
                wait.httpMethod = "POST"
                wait.setValue("application/json", forHTTPHeaderField: "Content-Type")
                // Один запрос до конца: новый из свёрнутого приложения iOS отложила бы. Прежний сервер ответит через 4 минуты.
                wait.httpBody = Data(#"{"until":"end"}"#.utf8)
                do {
                    let (data, response) = try await BackgroundAI.shared.send(wait, title: "Смета по документам")
                    // Сервер не знает эту смету (удалена, устарела) — дальше ждать нечего.
                    let code = WaitAnswer.status(data, http: response.statusCode)
                    if code == 404 || code == 410 {
                        if await LoginCenter.shared.trustsGone(), await self?.stayed(id) != true { await self?.fail(id, AIErrorText.server(data, status: code)) }
                        break
                    }
                    let status = try Self.decode(data, response)
                    failingSince = nil; pause = 5
                    await self?.apply(status)
                    if status.status != "running" { break }
                } catch {
                    let since = failingSince ?? Date()
                    failingSince = since
                    if Date().timeIntervalSince(since) > 30 * 60 { break }
                    try? await Task.sleep(for: .seconds(pause))
                    pause = min(pause * 2, 60)
                }
            }
            progress.cancel()
            await MainActor.run { self?.followers[id] = nil }
        }
    }

    private func apply(_ status: DocJobStatus) {
        guard let index = running.firstIndex(where: { $0.id == status.id }), running[index].isWaiting != true else { return }
        if status.status == "done", var result = status.result {
            result.options = TaxMode.reconciled(result.options, chosen: running[index].taxMode)
            do { try JSONEncoder().encode(result).write(to: Self.folder.appendingPathComponent("\(status.id).json"), options: .atomic) } catch {
                // Смета оплачена и лежит на сервере: строку не убираем, пока она не записалась.
                running[index].error = "Смета готова, но на iPhone нет места. Освободите место и откройте её ещё раз."
                running[index].isWaiting = true
                tellFailed(status.id, running[index].error?.tr ?? "")
                persist()
                return
            }
            let job = running.remove(at: index)
            saved = Saved.adding(Saved(id: status.id, title: job.title, city: result.city, total: result.totals.typical.total, date: Date()), to: saved)
            // Сразу в объекте, для которого её запускали: плитка «Смета» покажет её, даже если саму смету ещё не открывали.
            if let object = DataLedger.project(of: .docEstimate, key: status.id), object != AppStore.looseWorkID, ObjectLinks.shared.object(of: .docEstimate, id: status.id) == nil {
                ObjectLinks.shared.link(.docEstimate, id: status.id, to: object, title: job.title, subtitle: CalculationEngine.money(result.totals.typical.total))
            }
            Haptics.success()
            LiveProgress.shared.finish("smeta-\(status.id)", stage: "Смета готова".tr, action: "Открыть смету".tr)
        } else if status.status == "failed" {
            running[index].error = AIErrorText.localized(status.error ?? "Не удалось посчитать смету. Попробуйте ещё раз.", status: 500)
            tellFailed(status.id, running[index].error ?? "")
        } else {
            running[index].stage = status.stage ?? running[index].stage
            running[index].stageTitle = status.stageTitle ?? running[index].stageTitle
            running[index].progress = status.progress ?? running[index].progress
            let job = running[index]
            LiveProgress.shared.update("smeta-\(job.id)", stage: Self.stageText(job.stage, server: job.stageTitle), progress: job.progress, step: Self.liveStep(job.stage),
                                       remaining: LiveProgress.remaining(startedAt: job.startedAt, progress: job.progress, fallback: 480))
        }
        persist()
    }

    /// Этап на языке приложения: по‑русски — подробная строка сервера («Рыночные цены в г. Сочи: …»),
    /// на других языках — название этапа из каталога (сервер пишет по‑русски).
    nonisolated static func stageText(_ stage: String, server title: String) -> String {
        if AppLanguage.isRussian { return title }
        return (stageTitles[stage] ?? title).tr
    }

    nonisolated static let stageTitles: [String: String] = [
        "queued": "В очереди", "resume": "Продолжаем расчёт", "triage": "Считаем позиции в документах", "read": "Чтение листов с объёмами",
        "merge": "Сводная ведомость объёмов", "norms": "Нормы расхода и техника", "logistics": "Аренда техники и доставка",
        "prices": "Рыночные цены", "audit": "Проверка аудитором", "additions": "Техника, доставка и работы аудитора",
        "verify": "Ценовой аудитор: крупные и сомнительные цены", "done": "Готово",
        "account": "Смета — в аккаунте. Войдите, и она придёт сюда"
    ]

    /// Шаги сметы в Dynamic Island.
    static var liveSteps: [String] { ["Чтение", "Объёмы", "Нормы", "Цены", "Проверка", "Аудит цен"].map(\.tr) }
    static func liveStep(_ stage: String) -> Int {
        switch stage {
        case "merge": return 1
        case "norms", "logistics": return 2
        case "prices": return 3
        case "audit", "additions": return 4
        case "verify": return 5
        default: return 0
        }
    }

    /// Не вышло: причина — в сообщении поверх экрана и на плашке. Номер задачи — чтобы новый запуск или удаление его убрали.
    private func tellFailed(_ id: String, _ message: String) {
        HelperCenter.shared.failed(DocEstimateError.server(message), action: "Смета по документам", task: "smeta-\(id)")
        LiveProgress.shared.finish("smeta-\(id)", stage: message, failed: true)
    }

    /// Из аккаунта вышли, а смета в нём: не ошибка — придёт, когда войдут снова (`resumeAll`).
    private func stayed(_ id: String) -> Bool {
        guard let index = running.firstIndex(where: { $0.id == id }), LoginCenter.shared.stayed(running[index].startedAt) else { return false }
        guard running[index].stage != "account" else { return true }
        running[index].stage = "account"
        running[index].stageTitle = "Смета — в аккаунте. Войдите, и она придёт сюда"
        persist()
        LiveProgress.shared.cancel("smeta-\(id)")
        return true
    }

    private func fail(_ id: String, _ message: String) {
        // Смету уже убрали из списка — и говорить о ней нечего.
        guard let index = running.firstIndex(where: { $0.id == id }) else { return }
        running[index].error = message
        persist()
        tellFailed(id, message)
    }

    /// Итог сметы после выбора «что надо, что не надо»: списки смет показывают ту же сумму, что и экран сметы.
    func setTotal(_ id: String, _ total: Double) {
        guard let index = saved.firstIndex(where: { $0.id == id }), abs(saved[index].total - total) > 0.5 else { return }
        saved[index].total = total
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(running) { UserDefaults.standard.set(data, forKey: Self.runningKey) }
        if let data = try? JSONEncoder().encode(saved) { try? data.write(to: Self.folder.appendingPathComponent("index.json"), options: .atomic) }
    }

    nonisolated private static func request(_ base: URL, _ path: String, timeout: TimeInterval) -> URLRequest {
        AIServerConfig.request(base, path, timeout: timeout, contentType: nil, accept: "application/json")
    }

    nonisolated private static func decode(_ data: Data, _ response: URLResponse) throws -> DocJobStatus {
        let code = WaitAnswer.status(data, http: (response as? HTTPURLResponse)?.statusCode ?? 0)
        guard (200...299).contains(code) else {
            let text = AIErrorText.server(data, status: code)
            throw code == 402 ? DocEstimateError.credits(text) : code == 410 ? DocEstimateError.gone(text) : DocEstimateError.server(text)
        }
        return try JSONDecoder().decode(DocJobStatus.self, from: data)
    }
}

enum DocEstimateError: LocalizedError {
    case noServer
    case server(String)
    /// 402 — не хватает кредитов: ничего не списано, рядом с ошибкой — «Пополнить».
    case credits(String)
    /// 410 — оценка или её документы на сервере уже удалены: отправить их ещё раз.
    case gone(String)
    var errorDescription: String? {
        switch self {
        case .noServer: "Смета по документам считается на сервере приложения — он не подключён в этой сборке."
        case .server(let message), .credits(let message), .gone(let message): message
        }
    }

    var needsTopUp: Bool { if case .credits = self { return true } else { return false } }
    var docsGone: Bool { if case .gone = self { return true } else { return false } }
}

// MARK: - Таблица для Excel: один писатель на всё приложение

/// CSV, который сразу открывается в Excel, Numbers и Google Таблицах: «;» между ячейками, кавычки, BOM (кириллица
/// без «кракозябр»), строки через CRLF, файл во временной папке. Числа — через `number` (запятая в дробях).
enum CSVTable {
    /// Пишет таблицу и возвращает файл «<name>.csv» (nil — не удалось сохранить).
    static func write(name: String, header: [String], rows: [[String]]) -> URL? {
        let width = max(header.count, rows.map(\.count).max() ?? 0)
        let lines = ([header] + rows).map { row in line(row + Array(repeating: "", count: max(0, width - row.count))) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName(name) + ".csv")
        let data = Data([0xEF, 0xBB, 0xBF]) + Data(lines.joined(separator: "\r\n").utf8)
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    /// Число для таблицы: «1234,50» — русский Excel читает его как число.
    static func number(_ value: Double, digits: Int = 2) -> String {
        guard value.isFinite else { return "" }
        return String(format: "%.\(max(0, min(digits, 6)))f", value).replacingOccurrences(of: ".", with: ",")
    }

    /// Ячейка в кавычках; текст, начинающийся с =, +, -, @, табуляции или перевода строки (в том числе после пробелов),
    /// не становится формулой Excel. Обычные числа («-12,50») остаются числами.
    static func cell(_ text: String) -> String { ProposalCSV.cell(text) }

    static func line(_ cells: [String]) -> String { cells.map { cell($0) }.joined(separator: ";") }

    /// Имя файла без запрещённых знаков, не длиннее 80.
    static func fileName(_ name: String) -> String {
        let banned = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let clean = String(name.unicodeScalars.map { banned.contains($0) ? "-" : Character($0) }).trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? "Таблица" : String(clean.prefix(80))
    }
}

// MARK: - Export: PDF (as an estimator hands it over), a table for Excel and the scope of works without prices

enum DocEstimateExport {
    /// Таблица: каждая работа, её материалы и техника — отдельными строками с типом; внизу итоги.
    static func csv(_ r: DocEstimateResult) -> URL? {
        func n(_ x: Double) -> String { CSVTable.number(x) }
        var rows: [[String]] = []
        for section in r.sections {
            for w in section.items {
                let basis = [w.basis ?? "", w.price?.fileNote ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                rows.append([w.id, section.title, "Работа", w.name, w.unit, n(w.quantity), n(w.price?.typical ?? 0), n(w.laborSum ?? 0), basis])
                for m in w.materials {
                    rows.append(["", section.title, "Материал", m.name, m.unit, n(m.quantity), n(m.price?.typical ?? 0), n(m.sum ?? 0), m.fileNote])
                }
                for m in w.machines {
                    rows.append(["", section.title, "Техника", m.name, m.unit, n(m.quantity), n(m.price?.typical ?? 0), n(m.sum ?? 0), ""])
                }
            }
        }
        rows.append([])
        for line in totalLines(r) { rows.append(["", "", "", line.0, "", "", "", n(line.1), ""]) }
        return CSVTable.write(name: "Смета-\(safe(r.title))",
                              header: ["№", "Раздел", "Тип", "Наименование", "Ед.", "Кол-во", "Цена за ед., ₽", "Сумма, ₽", "Обоснование"], rows: rows)
    }

    /// Итоги сметы строками — одинаково в таблице и в PDF: доставка с процентом только в режиме процента,
    /// НДС по налоговому режиму; «в т.ч. НДС» — после итога.
    static func totalLines(_ r: DocEstimateResult) -> [(String, Double)] {
        let t = r.totals.typical
        let tax = r.tax
        var lines: [(String, Double)] = [("Работы", t.works), (r.materialsNetOfVAT ? "Материалы (без НДС розницы)" : "Материалы", t.materials)]
        if t.machines > 0.5 { lines.append(("Машины и механизмы", t.machines)) }
        if t.delivery > 0.5 { lines.append((r.deliveryLabel, t.delivery)) }
        if t.contingency > 0.5 { lines.append(("Непредвиденные расходы (\(CalculationEngine.format(r.options?.contingencyPct ?? 5)) %)", t.contingency)) }
        // Цена без НДС и с НДС — рядом: заказчик на общей системе сравнивает по цене без НДС.
        if tax.addsOnTop {
            lines.append(("Итого без НДС", t.subtotal))
            lines.append(("НДС \(CalculationEngine.format(r.taxRate(tax))) %", t.vat))
        }
        lines.append(("ВСЕГО ПО СМЕТЕ", t.total))
        if tax == .vatIncluded {
            lines.append(("в т.ч. НДС \(CalculationEngine.format(r.taxRate(tax))) %", r.includedVAT(tax)))
            lines.append(("Итого без НДС", t.total - r.includedVAT(tax)))
        }
        return lines
    }

    /// Книга Excel (.xlsx) с формулами: «Сводка», «Смета», «Опции», «Примечания»; цены без НДС и с НДС.
    /// Опции и «не вошло» — по выбору человека (`ScopedEstimate`).
    static func xlsx(_ scoped: ScopedEstimate) -> URL? {
        XLSXWriter.write(EstimateWorkbook.sheets(scoped.workbookInput(brand: Brand.name)), name: "Смета-\(safe(scoped.result.title))")
    }

    /// Объём работ текстом, без цен: разделы → работы → объём. Мастер называет свою цену, не подстраиваясь под рынок.
    static func scopeText(_ whole: DocEstimateResult) -> String {
        let r = whole.forMasters
        var head: [String] = []
        if !r.city.trimmingCharacters(in: .whitespaces).isEmpty { head.append("г. \(r.city)") }
        if let area = r.object?.area, area > 0 { head.append("\(CalculationEngine.format(area)) м²") }
        var out = ["ОБЪЁМ РАБОТ — «\(r.title)»"]
        if !head.isEmpty { out.append(head.joined(separator: ", ")) }
        for (index, section) in r.sections.enumerated() {
            out += ["", "\(index + 1). \(section.title)"]
            for w in section.items {
                out.append("• \(w.name) — \(CalculationEngine.format(w.quantity)) \(w.unit)")
            }
        }
        out += ["", "Цены не указаны специально: назовите, пожалуйста, вашу стоимость работ (и материалов, если закупаете вы)."]
        return out.joined(separator: "\n")
    }

    /// A4 альбом. `showPrices: false` — «Объём работ без цен»: те же строки и объёмы, пустые графы для цены мастера,
    /// без итогов, без замечаний аудитора о ценах и без работ, которые человек делает сам.
    static func pdf(_ whole: DocEstimateResult, showPrices: Bool = true) -> URL? {
        let r = showPrices ? whole : whole.forMasters
        let page = CGRect(x: 0, y: 0, width: 842, height: 595) // A4 landscape
        let margin: CGFloat = 32
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(showPrices ? "Смета" : "Объём работ")-\(safe(r.title)).pdf")
        let columns: [(String, CGFloat, NSTextAlignment)] = [("№", 40, .left), ("Наименование работ и материалов", 330, .left), ("Ед.", 50, .center), ("Кол-во", 70, .right),
                                                              (showPrices ? "Цена, ₽" : "Ваша цена, ₽", 90, .right), ("Сумма, ₽", 100, .right), ("Основание", 98, .left)]
        // Вид «Площадка»: графит на белом, шапка таблицы — на светлой жёлтой полосе.
        let ink = Brand.markInk
        let accent = Brand.markInk
        let muted = UIColor(red: 0.333, green: 0.345, blue: 0.365, alpha: 1)
        func attrs(_ size: CGFloat, _ weight: UIFont.Weight = .regular, _ color: UIColor = ink, _ align: NSTextAlignment = .left) -> [NSAttributedString.Key: Any] {
            let p = NSMutableParagraphStyle(); p.alignment = align; p.lineBreakMode = .byWordWrapping
            return [.font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: p]
        }
        func money(_ x: Double) -> String { showPrices ? CalculationEngine.format(x.rounded()) : "" }
        func each(_ price: DocPrice?) -> String { showPrices ? CalculationEngine.unitPrice(price?.typical ?? 0) : "" }
        let date = String(r.createdAt.prefix(10))
        // Быстрый расчёт без выбранного города: цены средние по Москве — так и пишем.
        let city = r.city.trimmingCharacters(in: .whitespacesAndNewlines)
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        do {
            try renderer.writePDF(to: url) { context in
                var y: CGFloat = 0
                var pageNumber = 0
                func newPage() {
                    context.beginPage(); pageNumber += 1; y = margin
                    ("\(Brand.name) · \(showPrices ? "Смета" : "Объём работ") «\(r.title)»\(city.isEmpty ? "" : " · " + city)" as NSString).draw(at: CGPoint(x: margin, y: page.height - 22), withAttributes: attrs(7, .regular, muted))
                    ("стр. \(pageNumber)" as NSString).draw(at: CGPoint(x: page.width - margin - 30, y: page.height - 22), withAttributes: attrs(7, .regular, muted))
                }
                func ensure(_ h: CGFloat) { if y + h > page.height - margin - 14 { newPage(); header() } }
                func header() {
                    var x = margin
                    Brand.markFill.withAlphaComponent(0.28).setFill()
                    UIRectFill(CGRect(x: margin, y: y, width: page.width - margin * 2, height: 18))
                    for c in columns { (c.0 as NSString).draw(in: CGRect(x: x + 3, y: y + 4, width: c.1 - 6, height: 12), withAttributes: attrs(7, .semibold, ink, c.2)); x += c.1 }
                    y += 20
                }
                func row(_ values: [String], size: CGFloat = 7.5, weight: UIFont.Weight = .regular, color: UIColor = ink) {
                    let heights = zip(values, columns).map { v, c in (v as NSString).boundingRect(with: CGSize(width: c.1 - 6, height: 400), options: .usesLineFragmentOrigin, attributes: attrs(size, weight), context: nil).height }
                    let h = (heights.max() ?? 10) + 5
                    ensure(h)
                    var x = margin
                    for (v, c) in zip(values, columns) { (v as NSString).draw(in: CGRect(x: x + 3, y: y + 2, width: c.1 - 6, height: h), withAttributes: attrs(size, weight, color, c.2)); x += c.1 }
                    UIColor(white: 0, alpha: 0.06).setFill(); UIRectFill(CGRect(x: margin, y: y + h, width: page.width - margin * 2, height: 0.5))
                    y += h + 1
                }
                func paragraph(_ text: String, size: CGFloat = 8, color: UIColor = ink) {
                    let h = (text as NSString).boundingRect(with: CGSize(width: page.width - margin * 2, height: 400), options: .usesLineFragmentOrigin, attributes: attrs(size), context: nil).height + 4
                    ensure(h); (text as NSString).draw(in: CGRect(x: margin, y: y, width: page.width - margin * 2, height: h), withAttributes: attrs(size, .regular, color)); y += h
                }
                newPage()
                let kicker = !showPrices ? "ВЕДОМОСТЬ ОБЪЁМОВ РАБОТ — ДЛЯ РАСЧЁТА ВАШЕЙ ЦЕНЫ"
                    : r.isGuidePrices ? "СМЕТНЫЙ РАСЧЁТ ПО ОРИЕНТИРОВОЧНЫМ ЦЕНАМ" : "ЛОКАЛЬНЫЙ СМЕТНЫЙ РАСЧЁТ ПО РЫНОЧНЫМ ЦЕНАМ"
                (kicker as NSString).draw(at: CGPoint(x: margin, y: y), withAttributes: attrs(9, .bold, accent)); y += 16
                (r.title as NSString).draw(at: CGPoint(x: margin, y: y), withAttributes: attrs(18, .bold)); y += 26
                let place = city.isEmpty ? (showPrices ? "Город не выбран, цены по Москве · " : "") : "Город: \(city) · "
                var meta = place + "Дата: \(date)"
                if let area = r.object?.area, area > 0 { meta += " · Площадь: \(CalculationEngine.format(area)) м²" }
                if let s = r.sources, !s.isEmpty { meta += " · Документы: " + s.map(\.label).joined(separator: ", ") }
                paragraph(meta, color: muted); y += 8
                let t = r.totals.typical
                if showPrices {
                    let range = abs(r.totals.high.total - r.totals.low.total) > 1
                        ? "   ·   рынок: \(CalculationEngine.money(r.totals.low.total)) – \(CalculationEngine.money(r.totals.high.total))" : ""
                    ("ИТОГО: \(CalculationEngine.money(t.total))\(range)" as NSString).draw(at: CGPoint(x: margin, y: y), withAttributes: attrs(12, .bold, accent)); y += 24
                } else {
                    paragraph("Впишите вашу цену за единицу и сумму по каждой строке — так предложения разных мастеров легко сравнить. Если материалы закупаете вы, укажите их отдельно.", size: 9, color: muted)
                    y += 8
                }
                header()
                for (index, section) in r.sections.enumerated() {
                    ensure(30)
                    row(["\(index + 1)", section.title.uppercased(), "", "", "", money(section.total), ""], size: 8, weight: .bold, color: accent)
                    for w in section.items {
                        // В ведомости без цен — без обоснования, где названа сумма.
                        let basis = showPrices || (w.basis ?? "").range(of: "₽|руб", options: [.regularExpression, .caseInsensitive]) == nil ? (w.basis ?? "") : ""
                        let note = [basis, showPrices ? w.price?.fileNote ?? "" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
                        let price = showPrices ? (w.price?.hasPrice == true ? each(w.price) : "—") : ""
                        row([w.id, (w.added == true ? "[доб. проверкой] " : "") + w.name, w.unit, CalculationEngine.format(w.quantity), price, money(w.laborSum ?? 0), note], weight: .semibold)
                        for m in w.materials { row(["", "   " + m.name, m.unit, CalculationEngine.format(m.quantity), each(m.price), money(m.sum ?? 0), m.fileNote], size: 7, color: muted) }
                        for m in w.machines { row(["", "   ⚙ " + m.name, m.unit, CalculationEngine.format(m.quantity), each(m.price), money(m.sum ?? 0), ""], size: 7, color: muted) }
                    }
                }
                if showPrices {
                    let lines = totalLines(r)
                    ensure(CGFloat(lines.count) * 14 + 30)
                    y += 8
                    let totalIndex = lines.firstIndex { $0.0 == "ВСЕГО ПО СМЕТЕ" } ?? lines.count - 1
                    for (i, line) in lines.enumerated() {
                        let last = i == totalIndex
                        (line.0 as NSString).draw(at: CGPoint(x: page.width - margin - 420, y: y), withAttributes: attrs(last ? 11 : 9, last ? .bold : .regular))
                        (CalculationEngine.money(line.1) as NSString).draw(in: CGRect(x: page.width - margin - 160, y: y, width: 160, height: 16), withAttributes: attrs(last ? 11 : 9, last ? .bold : .semibold, last ? accent : ink, .right))
                        y += last ? 18 : 14
                    }
                    if let audit = r.audit, !audit.verdict.isEmpty || !audit.issues.isEmpty {
                        ensure(60); y += 10
                        ("ЗАКЛЮЧЕНИЕ ПРОВЕРКИ" as NSString).draw(at: CGPoint(x: margin, y: y), withAttributes: attrs(9, .bold, accent)); y += 14
                        for text in [audit.verdict] + audit.issues.map({ "• " + $0.text }) where !text.isEmpty { paragraph(text) }
                    }
                }
                // Допущения; в объёме для мастера — без строк о ценах.
                let assumptions = (r.assumptions ?? []).filter { a in
                    showPrices || a.range(of: "₽|цен", options: [.regularExpression, .caseInsensitive]) == nil
                }
                if !assumptions.isEmpty {
                    ensure(40); y += 8
                    ("ДОПУЩЕНИЯ" as NSString).draw(at: CGPoint(x: margin, y: y), withAttributes: attrs(9, .bold, accent)); y += 14
                    for text in assumptions { paragraph("• " + text, color: muted) }
                }
                ensure(30); y += 10
                let footer: String
                if !showPrices {
                    footer = "Цены не указаны намеренно: назовите свою за единицу каждой работы. Объёмы — из сметы «\(r.title)» на \(date). Ведомость не заменяет проектно‑сметную документацию по ГрК РФ."
                } else if r.isGuidePrices {
                    footer = "Цены — ориентир на \(date): средние цены по крупным городам, уточняются после замера. Расчёт не является офертой и не заменяет проектно‑сметную документацию по ГрК РФ."
                } else {
                    let volumes = r.prices?.total != nil
                        ? "Объёмы посчитаны по размерам, которые вы указали."
                        : "Объёмы снял с документов ИИ: спорные листы перечитал другой ИИ, общий список проверен ещё раз."
                    footer = "Цены — рыночные предложения магазинов, маркетплейсов и подрядчиков\(city.isEmpty ? "" : " г. \(city)") на \(date) (ссылки — в приложении). \(volumes) Смета не заменяет проектно‑сметную документацию по ГрК РФ."
                }
                (footer as NSString).draw(in: CGRect(x: margin, y: y, width: page.width - margin * 2, height: 40), withAttributes: attrs(7, .regular, muted))
            }
            return url
        } catch { return nil }
    }

    private static func safe(_ s: String) -> String { String(s.prefix(40)).replacingOccurrences(of: "/", with: "-") }
}
