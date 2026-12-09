import SwiftUI
import UIKit

// MARK: - Реквизиты исполнителя (шапка коммерческого предложения)

/// The person's own company for the header of a commercial proposal. Empty — the proposal goes out under «СметаПро».
/// Stored only on this iPhone. The layout of the document does not change, only the data in it.
struct ProposalProfile: Codable, Equatable {
    var company = ""          // ООО «Ромашка» / ИП Иванов Иван Иванович
    var inn = ""
    var kpp = ""
    var ogrn = ""             // ОГРН / ОГРНИП
    var address = ""
    var phone = ""
    var email = ""
    var website = ""
    var signerName = ""       // Иванов И. И.
    var signerPosition = "Генеральный директор"
    var bankName = ""
    var account = ""          // р/с
    var corrAccount = ""      // к/с
    var bik = ""
    var paymentTerms = "Аванс 30 % — до начала работ, далее — поэтапно по актам выполненных работ."
    var warranty = "Гарантия на выполненные работы — 24 месяца с даты подписания акта."
    var validityDays = 14
    var hasLogo = false
    /// Налоговый режим исполнителя — по умолчанию для новых смет и строка «Налоги» в КП.
    var taxMode: TaxMode = .noVAT
    /// Основание «без НДС» своими словами (пусто — «НДС не облагается.»).
    var taxNote = ""
    /// График платежей по умолчанию; пусто — в КП идёт текст «Порядок оплаты».
    var paymentStages: [PaymentStage] = []

    var isFilled: Bool { !company.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    init() {}

    // Every field is optional when reading: a later version may add fields without losing what was saved.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ProposalProfile.blank
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        company = v(.company, d.company); inn = v(.inn, d.inn); kpp = v(.kpp, d.kpp); ogrn = v(.ogrn, d.ogrn)
        address = v(.address, d.address); phone = v(.phone, d.phone); email = v(.email, d.email); website = v(.website, d.website)
        signerName = v(.signerName, d.signerName); signerPosition = v(.signerPosition, d.signerPosition)
        bankName = v(.bankName, d.bankName); account = v(.account, d.account); corrAccount = v(.corrAccount, d.corrAccount); bik = v(.bik, d.bik)
        paymentTerms = v(.paymentTerms, d.paymentTerms); warranty = v(.warranty, d.warranty)
        validityDays = v(.validityDays, d.validityDays); hasLogo = v(.hasLogo, d.hasLogo)
        taxMode = v(.taxMode, d.taxMode); taxNote = v(.taxNote, d.taxNote); paymentStages = v(.paymentStages, d.paymentStages)
    }

    private static let blank = ProposalProfile()
}

final class ProposalProfileStore: ObservableObject {
    static let shared = ProposalProfileStore()
    private static let key = "proposal.profile.v1"

    @Published var profile: ProposalProfile { didSet { save() } }

    private init() {
        profile = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(ProposalProfile.self, from: $0) } ?? ProposalProfile()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(profile) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    private static var logoURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("proposal-logo.png")
    }

    var logo: UIImage? { profile.hasLogo ? UIImage(contentsOfFile: Self.logoURL.path) : nil }

    /// Logo for the header: kept at most 600 px on the long side (sharp in print, light in the PDF).
    func setLogo(_ image: UIImage?) {
        guard let image else {
            try? FileManager.default.removeItem(at: Self.logoURL)
            profile.hasLogo = false
            return
        }
        let scale = min(1, 600 / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        if let data = resized.pngData(), (try? data.write(to: Self.logoURL, options: .atomic)) != nil {
            profile.hasLogo = true
            objectWillChange.send()
        }
    }
}

/// What is asked for one proposal right before it is made.
struct ProposalDetails {
    var number: String
    var client = ""
    var address = ""
    var term = ""
    /// Works with their materials line by line; off — materials as one sum per section.
    var detailed = true
    /// The estimator's assumptions in «Примечания».
    var includeNotes = true
    /// Подпись налога в КП, если итог без НДС сверху («самозанятый», «в т.ч. НДС»); nil — как посчитана смета.
    var taxMode: TaxMode? = nil
    /// График платежей этого КП; пусто — текст «Порядок оплаты» из реквизитов.
    var paymentStages: [PaymentStage] = []
    /// Раздел «Сроки выполнения»; nil — без графика.
    var schedule: ProposalSchedule? = nil

    static func defaultNumber(for r: DocEstimateResult, date: Date = Date()) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "ru_RU"); f.dateFormat = "yyMMdd"
        let tail = (r.title + r.createdAt).unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 997 }
        return "КП-\(f.string(from: date))-\(String(format: "%03d", tail))"
    }
}

// MARK: - Этапы оплаты

/// Этап оплаты: доля от итога и условие («до начала работ», «после приёмки по акту»). Гарантийное удержание —
/// последний этап, его платят через срок после итогового акта.
struct PaymentStage: Codable, Hashable, Identifiable {
    var id = UUID()
    var title: String
    var condition = ""
    var percent: Double
    var isRetention = false

    init(id: UUID = UUID(), title: String, condition: String = "", percent: Double, isRetention: Bool = false) {
        self.id = id; self.title = title; self.condition = condition; self.percent = percent; self.isRetention = isRetention
    }

    // Every field is optional when reading: a later version may add fields without losing what was saved.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        condition = (try? c.decodeIfPresent(String.self, forKey: .condition)) ?? ""
        percent = (try? c.decodeIfPresent(Double.self, forKey: .percent)) ?? 0
        isRetention = (try? c.decodeIfPresent(Bool.self, forKey: .isRetention)) ?? false
    }

    static func sum(_ stages: [PaymentStage]) -> Double { stages.reduce(0) { $0 + $1.percent } }
    /// Этапы в сумме дают 100 %.
    static func isComplete(_ stages: [PaymentStage]) -> Bool { !stages.isEmpty && abs(sum(stages) - 100) < 0.05 }

    /// Суммы этапов до копейки; при 100 % последний этап забирает остаток — этапы сходятся с итогом точно.
    static func amounts(_ stages: [PaymentStage], total: Double) -> [Double] {
        guard !stages.isEmpty else { return [] }
        var out = stages.map { (total * $0.percent).rounded() / 100 }
        if isComplete(stages) { out[out.count - 1] = ((total - out.dropLast().reduce(0, +)) * 100).rounded() / 100 }
        return out
    }

    /// Гарантийное удержание: `percent` % из последнего обычного этапа, выплата через `days` дней после итогового акта.
    static func addingRetention(_ stages: [PaymentStage], percent: Double = 5, days: Int = 30) -> [PaymentStage] {
        guard !stages.contains(where: \.isRetention), let last = stages.lastIndex(where: { !$0.isRetention }), stages[last].percent > percent else { return stages }
        var out = stages
        out[last].percent -= percent
        out.append(PaymentStage(title: "Гарантийное удержание", condition: "через \(days) дн. после подписания итогового акта, если нет замечаний", percent: percent, isRetention: true))
        return out
    }

    /// Убирает удержание и возвращает его долю последнему обычному этапу.
    static func removingRetention(_ stages: [PaymentStage]) -> [PaymentStage] {
        let held = stages.filter(\.isRetention).reduce(0) { $0 + $1.percent }
        var out = stages.filter { !$0.isRetention }
        if held > 0, !out.isEmpty { out[out.count - 1].percent += held }
        return out
    }
}

/// Шаблоны графика платежей. Аванс — не больше 30 %: больше заказчика настораживает.
enum PaymentPlan: String, CaseIterable, Identifiable {
    case fourStages, bySections, biweeklyActs, materialsByReceipts

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fourStages: "30 / 25 / 25 / 20 — по этапам ремонта"
        case .bySections: "Аванс 30 % и оплата по разделам сметы"
        case .biweeklyActs: "Аванс 30 %, далее по актам раз в 2 недели"
        case .materialsByReceipts: "Материалы по чекам, работа — 4 этапа"
        }
    }

    /// Шаблон нужен со сметой (разделы и доля материалов из неё).
    var needsEstimate: Bool { self == .bySections }

    /// Этапы шаблона. `result` — для разделов и доли материалов; без сметы — средняя доля материалов 45 %.
    func stages(for result: DocEstimateResult?) -> [PaymentStage] {
        switch self {
        case .fourStages:
            return [PaymentStage(title: "Аванс на материалы", condition: "до начала работ — на закупку черновых материалов", percent: 30),
                    PaymentStage(title: "После черновых работ", condition: "после демонтажа, черновой электрики и сантехники — по акту", percent: 25),
                    PaymentStage(title: "После плитки и стяжки", condition: "после штукатурки, стяжки и плитки — по акту", percent: 25),
                    PaymentStage(title: "После приёмки и акта", condition: "после чистовой отделки и подписания итогового акта", percent: 20)]
        case .biweeklyActs:
            return [PaymentStage(title: "Аванс", condition: "до начала работ — на закупку материалов", percent: 30),
                    PaymentStage(title: "Оплата по актам", condition: "каждые 2 недели — за фактически выполненные работы по акту", percent: 70)]
        case .materialsByReceipts:
            var share = 45.0
            if let t = result?.totals.typical, t.total > 0 {
                share = ((t.materials + t.machines + t.delivery) / t.total * 100).rounded()
            }
            share = min(max(share, 10), 80)
            let work = 100 - share
            let perStage = (work / 4).rounded(.down)
            var out = [PaymentStage(title: "Материалы — по чекам", condition: "по мере закупки, по чекам и накладным", percent: share)]
            for index in 1...4 {
                let last = index == 4
                let condition = last ? "после приёмки и подписания итогового акта" : "после приёмки \(index)-го этапа по акту"
                let percent = last ? work - perStage * 3 : perStage
                out.append(PaymentStage(title: "Работы — \(index)-й этап", condition: condition, percent: percent))
            }
            return out
        case .bySections:
            guard let result else { return PaymentPlan.fourStages.stages(for: nil) }
            let sections = result.sections.filter { $0.total > 0.5 }
            let sum = sections.reduce(0) { $0 + $1.total }
            guard sum > 0 else { return PaymentPlan.fourStages.stages(for: nil) }
            // Не больше четырёх этапов после аванса: соседние разделы складываются, пока этап не наберёт четверть суммы.
            var groups: [[DocSection]] = []
            var current: [DocSection] = []
            var acc = 0.0
            for (index, section) in sections.enumerated() {
                current.append(section); acc += section.total
                let left = sections.count - index - 1
                if groups.count < 3 && (acc >= sum / 4 * 0.9 || left == 0) || left == 0 {
                    groups.append(current); current = []; acc = 0
                }
            }
            // 70 % на этапы целыми процентами: доли по сумме разделов, остаток — самым большим дробным частям.
            let raw = groups.map { group in 70 * group.reduce(0) { $0 + $1.total } / sum }
            var shares = raw.map { $0.rounded(.down) }
            var rest = 70 - shares.reduce(0, +)
            for index in raw.indices.sorted(by: { raw[$0] - shares[$0] > raw[$1] - shares[$1] }) where rest > 0.5 {
                shares[index] += 1; rest -= 1
            }
            var out = [PaymentStage(title: "Аванс", condition: "до начала работ — на закупку материалов", percent: 30)]
            for (group, share) in zip(groups, shares) where share > 0 {
                let titles = group.map { "«\($0.title)»" }.joined(separator: ", ")
                out.append(PaymentStage(title: group.count == 1 ? "Раздел \(titles)" : "Разделы \(titles)", condition: "после выполнения и подписания акта", percent: share))
            }
            return out
        }
    }
}

// MARK: - Сроки выполнения

/// График работ для КП: этапы по разделам сметы один за другим, рабочие дни пн–пт (по желанию и суббота),
/// без нерабочих праздничных дней (переносы выходных не учитываются). Дни — ориентир по стоимости работ раздела
/// и дню мастера; человек правит их сам.
struct ProposalSchedule: Hashable {
    struct Stage: Hashable, Identifiable {
        var id = UUID()
        var title: String
        var days: Int
        /// Стоимость работ этапа: из неё дни при смене бригады.
        var labor: Double = 0
    }

    struct Span: Hashable {
        var title: String
        var days: Int
        var from: Date
        var to: Date
    }

    var start: Date
    var crew = 3
    var saturdays = false
    var stages: [Stage]
    /// День одного мастера, ₽ (ориентир 2026: в Москве 4 000–7 000 ₽).
    var dayRate = ProposalSchedule.moscowDayRate

    static let moscowDayRate = 5_500.0

    var workDays: Int { stages.reduce(0) { $0 + max(0, $1.days) } }

    /// Этапы с датами: каждый начинается в следующий рабочий день после предыдущего.
    func spans() -> [Span] {
        let calendar = Self.calendar
        var day = Self.nextWorkday(from: calendar.startOfDay(for: start), saturdays: saturdays)
        var out: [Span] = []
        for stage in stages where stage.days > 0 {
            let from = day
            var to = day
            for _ in 1..<max(stage.days, 1) {
                to = Self.nextWorkday(from: calendar.date(byAdding: .day, value: 1, to: to) ?? to, saturdays: saturdays)
            }
            out.append(Span(title: stage.title, days: stage.days, from: from, to: to))
            day = Self.nextWorkday(from: calendar.date(byAdding: .day, value: 1, to: to) ?? to, saturdays: saturdays)
        }
        return out
    }

    var end: Date { spans().last?.to ?? start }

    /// Дни по стоимости работ: работа ÷ (бригада × день мастера), не меньше дня.
    static func days(labor: Double, crew: Int, dayRate: Double) -> Int {
        guard labor > 0.5, dayRate > 0 else { return 0 }
        return max(1, Int((labor / (Double(max(crew, 1)) * dayRate)).rounded(.up)))
    }

    /// Пересчитать дни этапов под бригаду (после смены числа людей).
    mutating func recount() {
        for index in stages.indices where stages[index].labor > 0.5 {
            stages[index].days = Self.days(labor: stages[index].labor, crew: crew, dayRate: dayRate)
        }
    }

    /// Этапы по разделам сметы. `dayRate` — день мастера в городе сметы (по умолчанию — московский ориентир).
    static func suggested(for r: DocEstimateResult, start: Date = Date(), crew: Int = 3, dayRate: Double = ProposalSchedule.moscowDayRate) -> ProposalSchedule {
        let stages = r.sections.filter { $0.works.typical > 0.5 && $0.title != "Техника и доставка" }.map { section in
            Stage(title: section.title, days: days(labor: section.works.typical, crew: crew, dayRate: dayRate), labor: section.works.typical)
        }
        let first = calendar.date(byAdding: .day, value: 7, to: calendar.startOfDay(for: start)) ?? start
        return ProposalSchedule(start: first, crew: crew, stages: stages, dayRate: dayRate)
    }

    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.locale = Locale(identifier: "ru_RU")
        c.timeZone = .current
        return c
    }

    /// Нерабочие праздники РФ (ст. 112 ТК РФ): 1–8 января, 23 февраля, 8 марта, 1 и 9 мая, 12 июня, 4 ноября.
    static func isHoliday(_ date: Date) -> Bool {
        let c = calendar.dateComponents([.month, .day], from: date)
        guard let month = c.month, let day = c.day else { return false }
        switch month {
        case 1: return day <= 8
        case 2: return day == 23
        case 3: return day == 8
        case 5: return day == 1 || day == 9
        case 6: return day == 12
        case 11: return day == 4
        default: return false
        }
    }

    static func isWorkday(_ date: Date, saturdays: Bool) -> Bool {
        let weekday = calendar.component(.weekday, from: date) // 1 — воскресенье, 7 — суббота
        if weekday == 1 || (weekday == 7 && !saturdays) { return false }
        return !isHoliday(date)
    }

    static func nextWorkday(from date: Date, saturdays: Bool) -> Date {
        var day = date
        var steps = 0
        while !isWorkday(day, saturdays: saturdays) && steps < 40 {
            day = calendar.date(byAdding: .day, value: 1, to: day) ?? day
            steps += 1
        }
        return day
    }
}

// MARK: - Сумма прописью

enum RussianAmount {
    /// «Один миллион двести тысяч рублей 00 копеек».
    static func words(_ value: Double) -> String {
        let kopecks = Int((max(value, 0) * 100).rounded())
        let rubles = kopecks / 100, kop = kopecks % 100
        var text = rubles == 0 ? "ноль" : spell(rubles)
        text = text.prefix(1).uppercased() + text.dropFirst()
        return "\(text) \(plural(rubles, "рубль", "рубля", "рублей")) \(String(format: "%02d", kop)) \(plural(kop, "копейка", "копейки", "копеек"))"
    }

    static func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let n100 = n % 100, n10 = n % 10
        if (11...14).contains(n100) { return many }
        if n10 == 1 { return one }
        if (2...4).contains(n10) { return few }
        return many
    }

    private static let unitsM = ["", "один", "два", "три", "четыре", "пять", "шесть", "семь", "восемь", "девять"]
    private static let unitsF = ["", "одна", "две", "три", "четыре", "пять", "шесть", "семь", "восемь", "девять"]
    private static let teens = ["десять", "одиннадцать", "двенадцать", "тринадцать", "четырнадцать", "пятнадцать", "шестнадцать", "семнадцать", "восемнадцать", "девятнадцать"]
    private static let tens = ["", "", "двадцать", "тридцать", "сорок", "пятьдесят", "шестьдесят", "семьдесят", "восемьдесят", "девяносто"]
    private static let hundreds = ["", "сто", "двести", "триста", "четыреста", "пятьсот", "шестьсот", "семьсот", "восемьсот", "девятьсот"]

    private static func triad(_ n: Int, feminine: Bool) -> [String] {
        var out: [String] = []
        let h = n / 100, t = (n / 10) % 10, u = n % 10
        if h > 0 { out.append(hundreds[h]) }
        if t == 1 {
            out.append(teens[u])
        } else {
            if t > 1 { out.append(tens[t]) }
            if u > 0 { out.append(feminine ? unitsF[u] : unitsM[u]) }
        }
        return out
    }

    private static func spell(_ n: Int) -> String {
        var parts: [String] = []
        let b = n / 1_000_000_000, m = (n / 1_000_000) % 1000, th = (n / 1000) % 1000, u = n % 1000
        if b > 0 { parts += triad(b, feminine: false) + [plural(b, "миллиард", "миллиарда", "миллиардов")] }
        if m > 0 { parts += triad(m, feminine: false) + [plural(m, "миллион", "миллиона", "миллионов")] }
        if th > 0 { parts += triad(th, feminine: true) + [plural(th, "тысяча", "тысячи", "тысяч")] }
        if u > 0 { parts += triad(u, feminine: false) }
        return parts.joined(separator: " ")
    }
}

// MARK: - PDF: коммерческое предложение + Приложение № 1 (смета)

enum CommercialProposalPDF {
    static func make(_ r: DocEstimateResult, profile: ProposalProfile, logo: UIImage?, details: ProposalDetails, date: Date = Date()) -> URL? {
        // Two passes: the first counts the pages, so the footer can say «стр. 2 из 5».
        let first = render(r, profile: profile, logo: logo, details: details, date: date, totalPages: 0)
        let data = render(r, profile: profile, logo: logo, details: details, date: date, totalPages: first.pages).data
        let name = "\(details.number) — \(String(r.title.prefix(40)))".replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).pdf")
        guard (try? data.write(to: url, options: .atomic)) != nil else { return nil }
        return url
    }

    private static func render(_ r: DocEstimateResult, profile: ProposalProfile, logo: UIImage?, details: ProposalDetails, date: Date, totalPages: Int) -> (data: Data, pages: Int) {
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextTitle as String: "Коммерческое предложение \(details.number)",
            kCGPDFContextAuthor as String: profile.isFilled ? profile.company : Brand.name,
            kCGPDFContextCreator as String: Brand.name,
        ]
        let renderer = UIGraphicsPDFRenderer(bounds: ProposalLayout.page, format: format)
        var pages = 0
        let data = renderer.pdfData { context in
            let layout = ProposalLayout(context: context, result: r, profile: profile, logo: logo, details: details, date: date, totalPages: totalPages)
            layout.draw()
            pages = layout.pageNumber
        }
        return (data, pages)
    }
}

private final class ProposalLayout {
    static let page = CGRect(x: 0, y: 0, width: 595.28, height: 841.89) // A4
    private let margin: CGFloat = 42
    private var width: CGFloat { Self.page.width - margin * 2 }
    private var bottom: CGFloat { Self.page.height - margin - 22 }

    // «Изумруд с золотом» — the app's palette on white paper.
    private let ink = UIColor(red: 0.086, green: 0.141, blue: 0.122, alpha: 1)
    private let emerald = UIColor(red: 0.059, green: 0.420, blue: 0.333, alpha: 1)
    private let gold = UIColor(red: 0.580, green: 0.435, blue: 0.157, alpha: 1)
    private let muted = UIColor(red: 0.400, green: 0.392, blue: 0.361, alpha: 1)
    private let goldTint = UIColor(red: 0.965, green: 0.925, blue: 0.835, alpha: 1)
    private let emeraldTint = UIColor(red: 0.867, green: 0.929, blue: 0.898, alpha: 1)
    private let ivory = UIColor(red: 0.972, green: 0.964, blue: 0.945, alpha: 1)
    private let hairline = UIColor(white: 0, alpha: 0.10)

    private let context: UIGraphicsPDFRendererContext
    private let r: DocEstimateResult
    private let profile: ProposalProfile
    private let logo: UIImage?
    private let details: ProposalDetails
    private let date: Date
    private let totalPages: Int
    /// Налог в этом КП: как посчитан итог или подпись, выбранная при выгрузке (если итог без НДС сверху).
    private let tax: TaxMode

    private(set) var pageNumber = 0
    private var y: CGFloat = 0
    /// Drawn again at the top of a new page while a table is running.
    private var repeatHeader: (() -> Void)?

    init(context: UIGraphicsPDFRendererContext, result: DocEstimateResult, profile: ProposalProfile, logo: UIImage?, details: ProposalDetails, date: Date, totalPages: Int) {
        self.context = context; self.r = result; self.profile = profile; self.logo = logo
        self.details = details; self.date = date; self.totalPages = totalPages
        self.tax = TaxMode.printable(details.taxMode, for: result)
    }

    // MARK: Data

    private var companyName: String { profile.isFilled ? profile.company.trimmed : Brand.name }
    private var totals: DocTotals { r.totals.typical }
    /// НДС в итоге — сверху или «в том числе».
    private var vat: Bool { tax.hasVAT }
    private var vatRate: String { CalculationEngine.format(r.taxRate(tax)) }
    /// «, в том числе НДС 22 % — 12 345,67 ₽» / «, без НДС» — к сумме прописью.
    private var vatWords: String {
        if tax.addsOnTop { return ", в том числе НДС \(vatRate) % — \(rub(totals.vat))" }
        if tax == .vatIncluded { return ", в том числе НДС \(vatRate) % — \(rub(r.includedVAT(tax)))" }
        return ", без НДС"
    }
    /// Материалы в итогах без НДС розницы (НДС 22 % сверху): в разделах — по рознице.
    private var materialsNetOfVAT: Bool {
        tax == .vatOnTop && abs(r.sections.reduce(0) { $0 + $1.materials.typical } - totals.materials) > 1
    }
    private var guide: Bool { r.isGuidePrices }
    private var dateText: String { Self.longDate(date) }
    private var anyEstimated: Bool {
        r.sections.contains { s in s.items.contains { $0.price?.estimated == true || $0.materials.contains { $0.price?.estimated == true } } }
    }

    static func shortDate(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "ru_RU"); f.dateFormat = "dd.MM.yyyy"
        return f.string(from: d)
    }

    private static func longDate(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "ru_RU"); f.dateFormat = "d MMMM yyyy 'г.'"
        return f.string(from: d)
    }

    private static let moneyFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "ru_RU"); f.numberStyle = .decimal
        f.minimumFractionDigits = 2; f.maximumFractionDigits = 2
        f.groupingSeparator = "\u{00A0}"; f.decimalSeparator = ","
        return f
    }()
    private func money(_ x: Double) -> String { Self.moneyFormatter.string(from: NSNumber(value: x)) ?? String(format: "%.2f", x) }
    private func rub(_ x: Double) -> String { money(x) + "\u{00A0}₽" }

    // MARK: Text

    private func serif(_ size: CGFloat, _ weight: UIFont.Weight = .bold) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        guard let d = base.fontDescriptor.withDesign(.serif) else { return base }
        return UIFont(descriptor: d, size: size)
    }
    private func sans(_ size: CGFloat, _ weight: UIFont.Weight = .regular) -> UIFont { .systemFont(ofSize: size, weight: weight) }

    private func attrs(_ font: UIFont, _ color: UIColor, _ align: NSTextAlignment = .left, kern: CGFloat = 0) -> [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle(); p.alignment = align; p.lineBreakMode = .byWordWrapping; p.lineSpacing = 1.5
        var a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: p]
        if kern != 0 { a[.kern] = kern }
        return a
    }
    private func height(_ s: String, _ a: [NSAttributedString.Key: Any], _ w: CGFloat) -> CGFloat {
        ceil((s as NSString).boundingRect(with: CGSize(width: w, height: 2000), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: a, context: nil).height)
    }
    @discardableResult
    private func text(_ s: String, x: CGFloat, y top: CGFloat, w: CGFloat, _ a: [NSAttributedString.Key: Any]) -> CGFloat {
        let h = height(s, a, w)
        (s as NSString).draw(with: CGRect(x: x, y: top, width: w, height: h + 2), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: a, context: nil)
        return h
    }
    private func line(_ x: CGFloat, _ yy: CGFloat, _ w: CGFloat, _ color: UIColor, _ thickness: CGFloat = 0.5) {
        color.setFill(); UIRectFill(CGRect(x: x, y: yy, width: w, height: thickness))
    }
    /// A small gold heading; `keep` — room for what follows it, so the heading never stays alone at the bottom of a page.
    private func eyebrow(_ s: String, keep: CGFloat = 60) {
        ensure(14 + keep)
        text(s.uppercased(), x: margin, y: y, w: width, attrs(sans(8, .bold), gold, kern: 1.4))
        y += 14
    }

    // MARK: Pages

    private func newPage() {
        context.beginPage()
        pageNumber += 1
        footer()
        if pageNumber > 1 {
            runningHeader()
            y = margin + 28
        } else {
            y = margin
        }
    }

    private func ensure(_ h: CGFloat) {
        if y + h > bottom {
            newPage()
            repeatHeader?()
        }
    }

    private func footer() {
        let yy = Self.page.height - margin + 2
        line(margin, yy - 6, width, hairline)
        let left: String
        if profile.isFilled {
            left = [companyName, profile.phone.trimmed, profile.email.trimmed].filter { !$0.isEmpty }.joined(separator: " · ")
        } else {
            left = "Подготовлено в приложении \(Brand.name)"
        }
        text(left, x: margin, y: yy, w: width - 90, attrs(sans(7), muted))
        let pages = totalPages > 0 ? "Стр. \(pageNumber) из \(totalPages)" : "Стр. \(pageNumber)"
        text(pages, x: margin + width - 90, y: yy, w: 90, attrs(sans(7), muted, .right))
    }

    private func runningHeader() {
        let rightText = "Коммерческое предложение № \(details.number) от \(dateText)"
        let rightW = min(ceil((rightText as NSString).size(withAttributes: attrs(sans(7.5), muted)).width) + 4, width * 0.68)
        text(companyName, x: margin, y: margin, w: width - rightW - 12, attrs(sans(7.5, .semibold), muted))
        text(rightText, x: margin + width - rightW, y: margin, w: rightW, attrs(sans(7.5), muted, .right))
        line(margin, margin + 14, width, gold, 0.6)
    }

    // MARK: Document

    func draw() {
        newPage()
        letterhead()
        titleBlock()
        parties()
        intro()
        costBox()
        compositionTable()
        scheduleSection()
        conditions()
        paymentsTable()
        signatures()
        appendix()
    }

    private func letterhead() {
        let mark: UIImage? = profile.isFilled ? logo : UIImage(named: "BrandMark")
        var textX = margin
        let box = CGRect(x: margin, y: y, width: 58, height: 58)
        if let mark {
            let s = min(box.width / mark.size.width, box.height / mark.size.height)
            let rect = CGRect(x: box.minX, y: box.minY + (box.height - mark.size.height * s) / 2, width: mark.size.width * s, height: mark.size.height * s)
            if profile.isFilled {
                mark.draw(in: rect)
            } else if let g = UIGraphicsGetCurrentContext() {
                g.saveGState(); UIBezierPath(roundedRect: rect, cornerRadius: 12).addClip(); mark.draw(in: rect); g.restoreGState()
            }
            textX = margin + 72
        }
        let w = margin + width - textX
        var ty = y + 2
        ty += text(companyName, x: textX, y: ty, w: w, attrs(serif(17), ink)) + 3
        var lines: [String] = []
        if profile.isFilled {
            let legal = [profile.inn.trimmed.isEmpty ? "" : "ИНН \(profile.inn.trimmed)",
                         profile.kpp.trimmed.isEmpty ? "" : "КПП \(profile.kpp.trimmed)",
                         profile.ogrn.trimmed.isEmpty ? "" : (profile.ogrn.trimmed.count > 13 ? "ОГРНИП \(profile.ogrn.trimmed)" : "ОГРН \(profile.ogrn.trimmed)")]
                .filter { !$0.isEmpty }.joined(separator: " · ")
            lines = [legal, profile.address.trimmed,
                     [profile.phone.trimmed, profile.email.trimmed, profile.website.trimmed].filter { !$0.isEmpty }.joined(separator: " · ")]
        } else {
            lines = [Brand.tagline]
        }
        for l in lines where !l.isEmpty { ty += text(l, x: textX, y: ty, w: w, attrs(sans(8), muted)) + 1 }
        y = max(y + 58, ty) + 12
        line(margin, y, width, gold, 1.2)
        line(margin, y + 2.6, width, gold, 0.4)
        y += 24
    }

    private func titleBlock() {
        y += text("КОММЕРЧЕСКОЕ ПРЕДЛОЖЕНИЕ", x: margin, y: y, w: width, attrs(serif(21), emerald, kern: 0.8)) + 4
        y += text("№ \(details.number) от \(dateText)", x: margin, y: y, w: width, attrs(sans(10), muted)) + 18
    }

    private func parties() {
        var rows: [(String, String)] = [
            ("Заказчик", details.client.trimmed.isEmpty ? "________________________________" : details.client.trimmed),
            ("Объект", r.title),
            ("Адрес объекта", details.address.trimmed.isEmpty ? "г. \(r.city)" : details.address.trimmed),
            ("Исполнитель", companyName),
        ]
        if !details.term.trimmed.isEmpty {
            rows.append(("Срок выполнения работ", details.term.trimmed))
        } else if let schedule = details.schedule, schedule.workDays > 0 {
            rows.append(("Срок выполнения работ", "\(schedule.workDays) раб. дн.: \(Self.shortDate(schedule.spans().first?.from ?? schedule.start)) — \(Self.shortDate(schedule.end))"))
        }
        let keyW: CGFloat = 132
        for (key, value) in rows {
            let h = max(height(value, attrs(sans(10, .semibold), ink), width - keyW), 13) + 7
            ensure(h)
            text(key, x: margin, y: y + 1, w: keyW - 8, attrs(sans(9), muted))
            text(value, x: margin + keyW, y: y, w: width - keyW, attrs(sans(10, .semibold), ink))
            y += h
            line(margin, y - 3, width, hairline)
        }
        y += 12
    }

    private func intro() {
        let basis = guide
            ? "Стоимость рассчитана по ориентировочным ценам на работы и материалы и уточняется после замера; "
            : "Стоимость рассчитана по рыночным ценам на работы, материалы и технику в г. \(r.city) на дату предложения; "
        let s = "Благодарим за интерес к сотрудничеству. Предлагаем выполнить работы по объекту «\(r.title)» на условиях, изложенных ниже. "
            + basis + "подробная смета с объёмами и ценами приведена в Приложении № 1."
        let a = attrs(sans(10), ink)
        ensure(height(s, a, width) + 16)
        y += text(s, x: margin, y: y, w: width, a) + 16
    }

    private func costRows() -> [(String, Double)] {
        let t = totals
        var rows: [(String, Double)] = [("Работы", t.works), (materialsNetOfVAT ? "Материалы (без НДС розницы)" : "Материалы", t.materials)]
        if t.machines > 0.5 { rows.append(("Техника и механизмы", t.machines)) }
        if t.delivery > 0.5 {
            let percent = r.options?.deliveryAsPercent ?? true
            rows.append((percent ? "Доставка материалов (\(CalculationEngine.format(r.options?.deliveryPct ?? 4)) % от стоимости)" : "Доставка материалов", t.delivery))
        }
        if t.contingency > 0.5 { rows.append(("Непредвиденные расходы (\(CalculationEngine.format(r.options?.contingencyPct ?? 5)) %)", t.contingency)) }
        if tax.addsOnTop {
            rows.append(("Итого без НДС", t.subtotal > 0.5 ? t.subtotal : t.total - t.vat))
            rows.append(("НДС \(vatRate) %", t.vat))
        }
        return rows
    }

    private func costBox() {
        let rows = costRows()
        let inner = width - 36
        let words = "Сумма прописью: \(RussianAmount.words(totals.total))\(vatWords)."
        let wordsH = height(words, attrs(sans(8.5), muted), inner)
        let h = 34 + CGFloat(rows.count) * 17 + 12 + 30 + wordsH + 14
        ensure(h + 16)
        let rect = CGRect(x: margin, y: y, width: width, height: h)
        let path = UIBezierPath(roundedRect: rect, cornerRadius: 10)
        goldTint.setFill(); path.fill()
        gold.withAlphaComponent(0.55).setStroke(); path.lineWidth = 0.6; path.stroke()
        var yy = y + 14
        text("СТОИМОСТЬ РАБОТ", x: margin + 18, y: yy, w: inner, attrs(sans(8, .bold), gold, kern: 1.4))
        yy += 20
        for (label, value) in rows {
            text(label, x: margin + 18, y: yy, w: inner - 150, attrs(sans(9.5), ink))
            text(rub(value), x: margin + 18 + inner - 150, y: yy, w: 150, attrs(sans(9.5, .semibold), ink, .right))
            yy += 17
        }
        line(margin + 18, yy + 3, inner, gold.withAlphaComponent(0.5), 0.6)
        yy += 12
        text(vat ? "ИТОГО, включая НДС" : "ИТОГО", x: margin + 18, y: yy + 4, w: inner - 200, attrs(serif(13), ink))
        text(rub(totals.total), x: margin + 18 + inner - 220, y: yy, w: 220, attrs(serif(19), emerald, .right))
        yy += 30
        text(words, x: margin + 18, y: yy, w: inner, attrs(sans(8.5), muted))
        y += h + 22
    }

    private func compositionTable() {
        eyebrow("Состав работ по разделам")
        let cols: [(String, CGFloat, NSTextAlignment)] = [("№", 24, .left), ("Раздел", width - 24 - 76 * 3 - 86, .left), ("Работы", 76, .right), ("Материалы", 76, .right), ("Техника", 76, .right), ("Всего, ₽", 86, .right)]
        let head = { [self] in tableHeader(cols) }
        head()
        repeatHeader = head
        for (i, s) in r.sections.enumerated() {
            tableRow(cols, ["\(i + 1)", s.title, money(s.works.typical), money(s.materials.typical), money(s.machines.typical), money(s.total)], font: sans(8.5), color: ink)
        }
        tableRow(cols, ["", "Итого по разделам", money(r.sections.reduce(0) { $0 + $1.works.typical }), money(r.sections.reduce(0) { $0 + $1.materials.typical }),
                        money(r.sections.reduce(0) { $0 + $1.machines.typical }), money(r.sections.reduce(0) { $0 + $1.total })], font: sans(8.5, .bold), color: ink, fill: ivory)
        repeatHeader = nil
        y += 6
        // Что начисляется сверху разделов: доставка процентом (рейсами она уже в разделе «Техника и доставка»),
        // непредвиденные расходы и НДС сверху.
        var extras: [String] = []
        if (r.options?.deliveryAsPercent ?? true) && totals.delivery > 0.5 { extras.append("доставка") }
        if totals.contingency > 0.5 { extras.append("непредвиденные расходы") }
        if tax.addsOnTop { extras.append("НДС") }
        var notes: [String] = []
        if !extras.isEmpty {
            let list: String = extras.count == 1 ? extras[0] : extras.dropLast().joined(separator: ", ") + " и " + (extras.last ?? "")
            let capitalized: String = list.prefix(1).uppercased() + list.dropFirst()
            let verb = extras.count == 1 && extras[0] != "непредвиденные расходы" ? "начисляется" : "начисляются"
            notes.append("\(capitalized) \(verb) сверху — см. «Стоимость работ».")
        }
        if materialsNetOfVAT { notes.append("Материалы в разделах — по розничным ценам с НДС; в стоимости — без него, чтобы НДС не начислялся дважды.") }
        if !notes.isEmpty { y += text(notes.joined(separator: " "), x: margin, y: y, w: width, attrs(sans(7.5), muted)) }
        y += 18
    }

    private func conditions() {
        eyebrow("Условия")
        let validUntil = Calendar.current.date(byAdding: .day, value: max(profile.validityDays, 1), to: date) ?? date
        var rows: [(String, String)] = [("Срок действия предложения", "\(max(profile.validityDays, 1)) дн. — до \(Self.longDate(validUntil))")]
        if !details.paymentStages.isEmpty {
            rows.append(("Порядок оплаты", "по графику платежей ниже; каждый этап — после подписания акта, если в графике не сказано иное."))
        } else if !profile.paymentTerms.trimmed.isEmpty {
            rows.append(("Порядок оплаты", profile.paymentTerms.trimmed))
        }
        if !profile.warranty.trimmed.isEmpty { rows.append(("Гарантия", profile.warranty.trimmed)) }
        let vatText = vat ? ", включая НДС \(vatRate) %" : ", без НДС"
        let source = guide ? "по ориентировочным ценам, уточняются после замера" : "по рыночным ценам г. \(r.city)"
        rows.append(("Цены", "в рублях\(vatText); материалы — с учётом норм расхода и отходов, \(source). Окончательная стоимость фиксируется в договоре."))
        if profile.isFilled || tax != .noVAT {
            let note = profile.taxNote.trimmed
            rows.append(("Налоги", !tax.hasVAT && !note.isEmpty ? note : tax.defaultBasis))
        }
        if !profile.account.trimmed.isEmpty {
            let bank = ["р/с \(profile.account.trimmed)", profile.bankName.trimmed.isEmpty ? "" : "в \(profile.bankName.trimmed)",
                        profile.bik.trimmed.isEmpty ? "" : "БИК \(profile.bik.trimmed)", profile.corrAccount.trimmed.isEmpty ? "" : "к/с \(profile.corrAccount.trimmed)"]
                .filter { !$0.isEmpty }.joined(separator: ", ")
            rows.append(("Банковские реквизиты", bank))
        }
        let keyW: CGFloat = 150
        for (key, value) in rows {
            let a = attrs(sans(9), ink)
            let h = max(height(value, a, width - keyW), 12) + 7
            ensure(h)
            text(key, x: margin, y: y, w: keyW - 10, attrs(sans(9, .semibold), ink))
            text(value, x: margin + keyW, y: y, w: width - keyW, a)
            y += h
        }
        y += 18
    }

    /// «Сроки выполнения»: этапы с рабочими днями и датами.
    private func scheduleSection() {
        guard let schedule = details.schedule else { return }
        let spans = schedule.spans()
        guard let first = spans.first, let last = spans.last else { return }
        eyebrow("Сроки выполнения", keep: 70)
        let cols: [(String, CGFloat, NSTextAlignment)] = [("№", 24, .left), ("Этап", width - 24 - 64 - 78 - 78, .left), ("Раб. дней", 64, .right), ("Начало", 78, .right), ("Окончание", 78, .right)]
        let head = { [self] in tableHeader(cols) }
        head()
        repeatHeader = head
        for (i, span) in spans.enumerated() {
            tableRow(cols, ["\(i + 1)", span.title, "\(span.days)", Self.shortDate(span.from), Self.shortDate(span.to)], font: sans(8.5), color: ink)
        }
        tableRow(cols, ["", "Всего", "\(schedule.workDays)", Self.shortDate(first.from), Self.shortDate(last.to)], font: sans(8.5, .bold), color: ink, fill: ivory)
        repeatHeader = nil
        y += 6
        let days = schedule.saturdays ? "пн–сб" : "пн–пт"
        let note = "Сроки ориентировочные: рабочие дни \(days), без праздничных дней; бригада — \(schedule.crew) чел. Уточняются после замера и согласования поставки материалов."
        y += text(note, x: margin, y: y, w: width, attrs(sans(7.5), muted)) + 18
    }

    /// «График платежей»: этап и условие, доля, сумма и сумма прописью; этапы сходятся с итогом до копейки.
    private func paymentsTable() {
        let stages = details.paymentStages
        guard !stages.isEmpty else { return }
        let amounts = PaymentStage.amounts(stages, total: totals.total)
        eyebrow("График платежей", keep: 70)
        let cols: [(String, CGFloat, NSTextAlignment)] = [("№", 24, .left), ("Этап и условие оплаты", width - 24 - 50 - 110, .left), ("%", 50, .right), ("Сумма, ₽", 110, .right)]
        let head = { [self] in tableHeader(cols) }
        head()
        repeatHeader = head
        let titleA = attrs(sans(9, .semibold), ink), noteA = attrs(sans(8), muted), wordsA = attrs(sans(7.5), muted)
        let w = cols[1].1 - 8
        for (i, stage) in stages.enumerated() {
            let condition = stage.condition.trimmed
            let words = RussianAmount.words(amounts[i])
            let h = height(stage.title, titleA, w) + (condition.isEmpty ? 0 : height(condition, noteA, w) + 1) + height(words, wordsA, w) + 10
            ensure(h)
            var x = margin
            text("\(i + 1)", x: x + 4, y: y + 3.5, w: cols[0].1 - 8, attrs(sans(9), ink))
            x += cols[0].1
            var ty = y + 3.5
            ty += text(stage.title, x: x + 4, y: ty, w: w, titleA) + 1
            if !condition.isEmpty { ty += text(condition, x: x + 4, y: ty, w: w, noteA) + 1 }
            text(words, x: x + 4, y: ty, w: w, wordsA)
            x += cols[1].1
            text("\(CalculationEngine.format(stage.percent)) %", x: x + 4, y: y + 3.5, w: cols[2].1 - 8, attrs(sans(9), ink, .right))
            x += cols[2].1
            text(money(amounts[i]), x: x + 4, y: y + 3.5, w: cols[3].1 - 8, attrs(sans(9, .semibold), ink, .right))
            y += h
            line(margin, y, width, hairline)
            y += 0.5
        }
        tableRow(cols, ["", "Итого", "\(CalculationEngine.format(PaymentStage.sum(stages))) %", money(amounts.reduce(0, +))], font: sans(8.5, .bold), color: ink, fill: ivory)
        repeatHeader = nil
        y += 18
    }

    private func signatures() {
        ensure(118)
        let colW = (width - 30) / 2
        let top = y
        func block(_ x: CGFloat, _ title: String, _ lines: [String]) {
            var yy = top
            yy += text(title.uppercased(), x: x, y: yy, w: colW, attrs(sans(8, .bold), gold, kern: 1.4)) + 6
            for l in lines { yy += text(l, x: x, y: yy, w: colW, attrs(sans(9), ink)) + 8 }
        }
        let signer = profile.signerName.trimmed.isEmpty ? "________________" : profile.signerName.trimmed
        let position = profile.isFilled ? (profile.signerPosition.trimmed.isEmpty ? "Руководитель" : profile.signerPosition.trimmed) : "Исполнитель"
        block(margin, "Исполнитель", [companyName, position, "______________ / \(signer) /", "М.П."])
        block(margin + colW + 30, "Заказчик", ["С предложением ознакомлен(а)", "", "______________ / ________________ /", "«____» ______________ 20___ г."])
        y = top + 118
    }

    // MARK: Приложение № 1

    private func appendix() {
        newPage()
        text("ПРИЛОЖЕНИЕ № 1", x: margin, y: y, w: width, attrs(sans(8, .bold), gold, kern: 1.4))
        y += 13
        y += text("к коммерческому предложению № \(details.number) от \(dateText)", x: margin, y: y, w: width, attrs(sans(8.5), muted)) + 8
        y += text("Смета: \(r.title)", x: margin, y: y, w: width, attrs(serif(16), ink)) + 4
        var meta = "г. \(r.city)"
        if let s = r.sources, !s.isEmpty { meta += " · по документам: " + s.map { "\($0.name) (\($0.kind.uppercased()), \($0.pages) л.)" }.joined(separator: ", ") }
        y += text(meta, x: margin, y: y, w: width, attrs(sans(8), muted)) + 14

        let cols: [(String, CGFloat, NSTextAlignment)] = [("№", 30, .left), ("Наименование работ и материалов", width - 30 - 40 - 54 - 74 - 86, .left), ("Ед.", 40, .center), ("Кол-во", 54, .right), ("Цена, ₽", 74, .right), ("Сумма, ₽", 86, .right)]
        let head = { [self] in tableHeader(cols) }
        head()
        repeatHeader = head
        for (i, s) in r.sections.enumerated() {
            ensure(40)
            tableRow(cols, ["\(i + 1)", s.title.uppercased(), "", "", "", ""], font: sans(8.5, .bold), color: emerald, fill: emeraldTint.withAlphaComponent(0.45))
            for w in s.items {
                let star = w.price?.estimated == true ? "*" : ""
                let price = w.price?.hasPrice == true ? money(w.price?.typical ?? 0) + star : "—"
                let labor = (w.laborSum ?? 0) > 0.005 ? money(w.laborSum ?? 0) : "—"
                tableRow(cols, [w.id, w.name, w.unit, CalculationEngine.format(w.quantity), price, labor], font: sans(8.5), color: ink)
                if details.detailed {
                    for m in w.materials {
                        let mStar = m.price?.estimated == true ? "*" : ""
                        tableRow(cols, ["", "— \(m.name)", m.unit, CalculationEngine.format(m.quantity), money(m.price?.typical ?? 0) + mStar, money(m.sum ?? 0)], font: sans(7.5), color: muted)
                    }
                    for m in w.machines {
                        tableRow(cols, ["", "— техника: \(m.name)", m.unit, CalculationEngine.format(m.quantity), money(m.price?.typical ?? 0), money(m.sum ?? 0)], font: sans(7.5), color: muted)
                    }
                }
            }
            if !details.detailed && s.materials.typical > 0.5 {
                tableRow(cols, ["", "Материалы по разделу", "", "", "", money(s.materials.typical)], font: sans(8.5), color: ink)
            }
            if !details.detailed && s.machines.typical > 0.5 && s.title != "Техника и доставка" {
                tableRow(cols, ["", "Техника по разделу", "", "", "", money(s.machines.typical)], font: sans(8.5), color: ink)
            }
            tableRow(cols, ["", "Итого по разделу «\(s.title)»", "", "", "", money(s.total)], font: sans(8.5, .bold), color: ink, fill: ivory)
        }
        repeatHeader = nil
        y += 14

        // Totals again, under the table.
        let rows = costRows() + [(vat ? "ИТОГО, включая НДС" : "ИТОГО", totals.total)]
        ensure(CGFloat(rows.count) * 16 + 40)
        let labelW: CGFloat = 300, valueW: CGFloat = 130
        let x0 = margin + width - labelW - valueW
        for (i, row) in rows.enumerated() {
            let last = i == rows.count - 1
            if last { line(x0, y + 1, labelW + valueW, gold, 0.8); y += 6 }
            text(row.0, x: x0, y: y, w: labelW - 10, attrs(last ? serif(12) : sans(9), ink))
            text(rub(row.1), x: x0 + labelW, y: y, w: valueW, attrs(last ? serif(13) : sans(9, .semibold), last ? emerald : ink, .right))
            y += last ? 20 : 15
        }
        y += text("\(RussianAmount.words(totals.total))\(vatWords).", x: x0, y: y, w: labelW + valueW, attrs(sans(8), muted)) + 18

        // Notes.
        // The estimator's assumptions, without the inner kitchen of the AI («агент», «ВОР», «чтение»): the client reads this.
        var notes = details.includeNotes ? (r.assumptions ?? []).filter { n in
            !n.trimmed.isEmpty && n.range(of: "агент|ВОР|чтени", options: [.regularExpression, .caseInsensitive]) == nil
        } : []
        if anyEstimated { notes.append("* — цена экспертной оценки: конкретное предложение со ссылкой на дату расчёта не найдено.") }
        notes.append(guide
            ? "Расчёт выполнен по ориентировочным ценам (средние цены по крупным городам, 2026) и уточняется после замера. Документ является коммерческим предложением и не заменяет проектно‑сметную документацию по Градостроительному кодексу РФ."
            : "Расчёт выполнен по рыночным ценам на дату предложения. Документ является коммерческим предложением и не заменяет проектно‑сметную документацию по Градостроительному кодексу РФ.")
        eyebrow("Примечания")
        for n in notes {
            let s = "•  \(n)"
            let a = attrs(sans(8), muted)
            let h = height(s, a, width) + 4
            ensure(h)
            y += text(s, x: margin, y: y, w: width, a) + 4
        }
    }

    // MARK: Tables

    private func tableHeader(_ cols: [(String, CGFloat, NSTextAlignment)]) {
        ensure(22)
        emeraldTint.setFill()
        UIRectFill(CGRect(x: margin, y: y, width: width, height: 20))
        var x = margin
        for c in cols {
            text(c.0, x: x + 4, y: y + 5, w: c.1 - 8, attrs(sans(7.5, .semibold), ink, c.2))
            x += c.1
        }
        y += 22
    }

    private func tableRow(_ cols: [(String, CGFloat, NSTextAlignment)], _ values: [String], font: UIFont, color: UIColor, fill: UIColor? = nil) {
        let h = zip(values, cols).map { v, c in height(v, attrs(font, color, c.2), c.1 - 8) }.max().map { max($0, 10) + 7 } ?? 17
        ensure(h)
        if let fill { fill.setFill(); UIRectFill(CGRect(x: margin, y: y, width: width, height: h)) }
        var x = margin
        for (v, c) in zip(values, cols) {
            text(v, x: x + 4, y: y + 3.5, w: c.1 - 8, attrs(font, color, c.2))
            x += c.1
        }
        y += h
        line(margin, y, width, hairline)
        y += 0.5
    }
}

// MARK: - КП из сметы дизайна (студия)

extension StudioEstimate {
    /// Смета дизайна в виде «сметы»: коммерческое предложение с реквизитами, суммой прописью и Приложением № 1 прямо из студии.
    /// Раздел — вид работ (полы, стены, потолок, плинтус, окна, двери…), строка — комната; мебель — материалами раздела «Мебель».
    /// Цены — ориентир (`priceSource = "guide"`), диапазона нет: низ = обычная = верх; доставки, резерва и НДС нет.
    func proposal(title: String, city: String, rooms: [(plan: FloorPlan, proposal: DesignProposal?)]) -> DocEstimateResult {
        func price(_ total: Double, _ quantity: Double) -> DocPrice? {
            guard total > 0.005, quantity > 0.0001 else { return nil }
            let unit = total / quantity
            return DocPrice(low: unit, typical: unit, high: unit)
        }
        func range(_ x: Double) -> DocRange { DocRange(low: x, typical: x, high: x) }
        let verbs: [String: String] = ["Полы": "Устройство покрытия пола", "Стены": "Отделка стен", "Потолок": "Отделка потолка", "Плинтус": "Монтаж плинтуса"]
        var order: [String] = []
        var byGroup: [String: [Line]] = [:]
        for line in lines where line.total > 0.5 {
            let group = line.furniture > 0.5 && line.labor <= 0.5 && line.material <= 0.5 ? "Мебель" : line.group
            if byGroup[group] == nil { order.append(group) }
            byGroup[group, default: []].append(line)
        }
        // Мебель — последним разделом.
        if let index = order.firstIndex(of: "Мебель") { order.append(order.remove(at: index)) }
        var sections: [DocSection] = []
        for (sIndex, group) in order.enumerated() {
            let groupLines = byGroup[group] ?? []
            let works = groupLines.reduce(0) { $0 + $1.labor }
            let materials = groupLines.reduce(0) { $0 + $1.material + $1.furniture }
            var items: [DocWork] = []
            if group == "Мебель" {
                let resources = groupLines.map { l in
                    DocResource(name: l.room.isEmpty ? l.title : "\(l.title) (\(l.room))", unit: l.unit, quantity: l.quantity,
                                price: price(l.material + l.furniture, l.quantity), sum: l.material + l.furniture)
                }
                items.append(DocWork(id: "\(sIndex + 1).1", section: group, name: "Мебель и предметы интерьера — поставка", unit: "компл.", quantity: 1,
                                     price: price(works, 1), materials: resources, laborSum: works, sum: works + materials))
            } else {
                for (wIndex, l) in groupLines.enumerated() {
                    let place = l.room.isEmpty ? "" : " (\(l.room))"
                    let name = verbs[group].map { "\($0)\(place): \(l.title)" } ?? "\(l.title)\(place)"
                    let stuff = l.material + l.furniture
                    let resources = stuff > 0.5 ? [DocResource(name: l.title, unit: l.unit, quantity: l.quantity, price: price(stuff, l.quantity), sum: stuff)] : []
                    items.append(DocWork(id: "\(sIndex + 1).\(wIndex + 1)", section: group, name: name, unit: l.unit, quantity: l.quantity,
                                         price: price(l.labor, l.quantity), materials: resources, laborSum: l.labor, sum: l.total))
                }
            }
            sections.append(DocSection(title: group, works: range(works), materials: range(materials), machines: range(0), items: items))
        }
        let worksSum = sections.reduce(0) { $0 + $1.works.typical }
        let materialsSum = sections.reduce(0) { $0 + $1.materials.typical }
        let total = worksSum + materialsSum
        let t = DocTotals(works: worksSum, materials: materialsSum, machines: 0, delivery: 0, contingency: 0, subtotal: total, vat: 0, total: total)
        let priced = Set(lines.map(\.roomID))
        let used = rooms.filter { priced.contains($0.plan.id) }
        let area = used.reduce(0) { $0 + $1.plan.netFloorArea }
        let names = used.map { "\($0.plan.name) \(CalculationEngine.format(($0.plan.netFloorArea * 10).rounded() / 10)) м²" }
        var assumptions = ["Цены — ориентир по крупным городам на 2026 год, уточняются после замера.",
                           "Размеры помещений, окон и дверей — по плану в приложении; размеры со скана iPhone — с точностью около ±3 см."]
        if !names.isEmpty { assumptions.append("Помещения: " + names.joined(separator: ", ") + ".") }
        // Мебель с выбранным товаром («Я выбрал товар») — по цене товара, не ориентир (`StudioPriceBook.chosenPrice`).
        if lines.contains(where: { $0.group == "Мебель" && $0.source == .user }) {
            assumptions.append("Мебель, для которой выбран товар, — по цене этого товара в магазине на дату выбора; остальная мебель — ориентир.")
        }
        assumptions.append("Доставка, подъём материалов и вывоз мусора не включены, если их нет отдельными строками.")
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return DocEstimateResult(title: title, city: city, createdAt: f.string(from: Date()),
                                 object: .init(name: title, type: "Ремонт и отделка", area: area > 0 ? (area * 10).rounded() / 10 : nil, summary: nil),
                                 sections: sections, totals: .init(typical: t, low: t, high: t),
                                 options: .init(vat: false, vatPct: 22, deliveryPct: 0, contingencyPct: 0, deliveryMode: "lines"),
                                 assumptions: assumptions, priceSource: "guide")
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
