import SwiftUI
import UIKit

// MARK: - Реквизиты исполнителя (шапка коммерческого предложения)

/// The person's own company for the header of a commercial proposal. Empty — the proposal goes out under «СтройПлан 3D».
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
    /// Читаем с диска один раз: лист предложения рисуется на каждую букву.
    @Published private(set) var logo: UIImage?

    private init() {
        profile = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(ProposalProfile.self, from: $0) } ?? ProposalProfile()
        logo = profile.hasLogo ? UIImage(contentsOfFile: Self.logoURL.path) : nil
    }

    private func save() {
        if let data = try? JSONEncoder().encode(profile) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    private static var logoURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("proposal-logo.png")
    }

    /// Logo for the header: kept at most 600 px on the long side (sharp in print, light in the PDF).
    func setLogo(_ image: UIImage?) {
        guard let image else {
            try? FileManager.default.removeItem(at: Self.logoURL)
            profile.hasLogo = false
            logo = nil
            return
        }
        let scale = min(1, 600 / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = false
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        if let data = resized.pngData(), (try? data.write(to: Self.logoURL, options: .atomic)) != nil {
            profile.hasLogo = true
            logo = resized
        }
    }
}

/// What is asked for one proposal right before it is made.
struct ProposalDetails: Codable, Equatable {
    var number: String
    var client = ""
    var address = ""
    var term = ""
    /// Телефон и почта заказчика — в строке «Заказчик».
    var clientPhone = ""
    var clientEmail = ""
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
    /// На странице по ссылке — три цены на выбор: материалы попроще, обычные и лучшие.
    var threePrices = false
    /// Смета комнат — вместе с мебелью из дизайна, отдельным разделом.
    var furniture = false

    /// Следующий номер по порядку: «КП-2026-0007» (счётчик на iPhone, свой на каждый год).
    static func defaultNumber(for r: DocEstimateResult, date: Date = Date()) -> String {
        ProposalNumbering.peek(date)
    }

    var customer: ProposalCustomer {
        get { ProposalCustomer(name: client, phone: clientPhone, email: clientEmail, address: address) }
        set { client = newValue.name; clientPhone = newValue.phone; clientEmail = newValue.email; address = newValue.address }
    }

    /// Чистый лист: график платежей и налог — из реквизитов, заказчик — из прошлого предложения по этой смете.
    static func clean(for r: DocEstimateResult, profile: ProposalProfile, customer: ProposalCustomer?) -> ProposalDetails {
        var details = ProposalDetails(number: "")
        details.paymentStages = profile.paymentStages
        // Смета посчитана «без НДС» без уточнений — подпись налога из реквизитов («самозанятый», «в т.ч. НДС»), если она подходит к итогу.
        if r.tax == .noVAT, profile.taxMode != .noVAT, TaxMode.printChoices(for: r).contains(profile.taxMode) { details.taxMode = profile.taxMode }
        if let customer { details.customer = customer }
        return details
    }
}

extension ProposalDetails {
    // Every field is optional when reading: a later version may add fields without losing what was saved.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        self.init(number: v(.number, ""), client: v(.client, ""), address: v(.address, ""), term: v(.term, ""), clientPhone: v(.clientPhone, ""),
                  clientEmail: v(.clientEmail, ""), detailed: v(.detailed, true), includeNotes: v(.includeNotes, true), taxMode: v(.taxMode, nil),
                  paymentStages: v(.paymentStages, []), schedule: v(.schedule, nil), threePrices: v(.threePrices, false), furniture: v(.furniture, false))
    }
}

// MARK: - Номер КП по порядку

/// Номера КП по порядку за год: «КП-2026-0001», «КП-2026-0002»… Счётчик хранится на iPhone и сдвигается,
/// только когда КП с этим номером действительно сформировано.
enum ProposalNumbering {
    private static func key(_ year: Int) -> String { "proposal.counter.\(year)" }

    static func year(_ date: Date) -> Int { Calendar(identifier: .gregorian).component(.year, from: date) }

    static func format(year: Int, sequence: Int) -> String { "КП-\(year)-" + String(format: "%04d", max(sequence, 0)) }

    /// Последний выданный номер за год (0 — ещё не было).
    static func last(year: Int) -> Int { max(UserDefaults.standard.integer(forKey: key(year)), 0) }

    /// Следующий номер — без сдвига счётчика.
    static func peek(_ date: Date = Date()) -> String {
        let y = year(date)
        return format(year: y, sequence: last(year: y) + 1)
    }

    /// Порядковый номер из «КП-2026-0007» этого года; nil — номер в другом виде.
    static func sequence(of number: String, year: Int) -> Int? {
        let prefix = "КП-\(year)-"
        let clean = number.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.hasPrefix(prefix) else { return nil }
        return Int(clean.dropFirst(prefix.count))
    }

    /// КП сформировано: номер «КП-год-NNNN» не меньше следующего сдвигает счётчик; свой номер в другом виде — не трогает.
    static func commit(_ number: String, date: Date = Date()) {
        let y = year(date)
        guard let n = sequence(of: number, year: y), n > last(year: y) else { return }
        UserDefaults.standard.set(n, forKey: key(y))
    }
}

// MARK: - Заказчики и выданные КП

/// Заказчик КП — запоминается, чтобы в следующий раз не вводить заново.
struct ProposalCustomer: Codable, Hashable {
    var name = ""
    var phone = ""
    var email = ""
    var address = ""

    init(name: String = "", phone: String = "", email: String = "", address: String = "") {
        self.name = name; self.phone = phone; self.email = email; self.address = address
    }

    // Every field is optional when reading: a later version may add fields without losing what was saved.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        phone = (try? c.decodeIfPresent(String.self, forKey: .phone)) ?? ""
        email = (try? c.decodeIfPresent(String.self, forKey: .email)) ?? ""
        address = (try? c.decodeIfPresent(String.self, forKey: .address)) ?? ""
    }

    var isEmpty: Bool { [name, phone, email, address].allSatisfy { $0.trimmed.isEmpty } }

    /// «Иванов И. И. · +7 900 … · ул. Ленина, 1» — для списка.
    var summary: String { [name, phone, email, address].map(\.trimmed).filter { !$0.isEmpty }.joined(separator: " · ") }
}

/// Выданное КП: номер, дата, смета, заказчик и итог.
struct ProposalRecord: Codable, Hashable, Identifiable {
    var id = UUID()
    var number = ""
    var date = Date()
    var estimateTitle = ""
    var customer = ProposalCustomer()
    var total: Double = 0
    /// Копия выданного PDF (имя файла в Application Support/Proposals) — отправить ещё раз из «Выданных КП».
    var pdfFile: String? = nil
    /// Рядом — таблица и то, чем предложение можно изменить (`ProposalDraft` вместе со сметой). У старых записей их нет.
    var tableFile: String? = nil
    var draftFile: String? = nil
    /// Из какой сметы (`ProposalDraftStore`): по названию смету не отличить — у двух квартир оно одинаковое.
    var source: String? = nil
    /// Что ответил заказчик; nil — пока молчит.
    var answer: Answer? = nil
    /// Страница предложения, если его отправили ссылкой, и что на ней сделал заказчик.
    var link: ProposalLink? = nil
    /// Подписи пальцем: чья есть и от какого числа.
    var signs: ProposalSigns? = nil

    enum Answer: String, Codable { case accepted, declined }

    /// Чем кончилось: ответил, ждём или пора напомнить.
    enum Stage: Equatable {
        case accepted, declined
        /// Отправлено только что: дней прошло 0…4.
        case waiting(Int)
        /// Молчит пять дней и больше.
        case silent(Int)
    }
    static let patience = 5

    func stage(now: Date = Date(), calendar: Calendar = .current) -> Stage {
        switch answer {
        case .accepted: return .accepted
        case .declined: return .declined
        case nil:
            let days = max(0, calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0)
            return days >= Self.patience ? .silent(days) : .waiting(days)
        }
    }

    /// Кому напомнить первым: дольше всех молчит из тех, у кого есть имя или телефон; старше двух месяцев — уже не ждём.
    static func toRemind(_ records: [ProposalRecord], now: Date = Date()) -> (record: ProposalRecord, days: Int)? {
        records.compactMap { record -> (record: ProposalRecord, days: Int)? in
            guard case .silent(let days) = record.stage(now: now), days <= 60, !record.customer.name.trimmed.isEmpty || !record.customer.phone.trimmed.isEmpty else { return nil }
            return (record, days)
        }
        .max { $0.days < $1.days }
    }

    init(number: String, date: Date = Date(), estimateTitle: String, customer: ProposalCustomer, total: Double, pdfFile: String? = nil) {
        self.number = number; self.date = date; self.estimateTitle = estimateTitle; self.customer = customer; self.total = total
        self.pdfFile = pdfFile
    }

    /// Для тестов — своя папка.
    nonisolated(unsafe) static var baseOverride: URL?

    static var folder: URL {
        let base = baseOverride ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("Proposals", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    var fileNames: [String] { [pdfFile, tableFile, draftFile, signs?.maker?.file, signs?.client?.file].compactMap { $0 } }
    /// Всё, что лежит на диске у этого предложения.
    var files: [URL] { fileNames.compactMap(Self.existing) }
    /// PDF этого КП, если копия на месте.
    var pdfURL: URL? { pdfFile.flatMap(Self.existing) }
    var tableURL: URL? { tableFile.flatMap(Self.existing) }
    var draftURL: URL? { draftFile.flatMap(Self.existing) }

    private static func existing(_ name: String) -> URL? {
        let url = folder.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Сохранить копию PDF (из временной папки, которую iOS чистит); имя — номер КП.
    static func keepPDF(_ source: URL, number: String) -> String? {
        let name = fileName(number, "pdf")
        return (try? FileManager.default.copyItem(at: source, to: folder.appendingPathComponent(name))) == nil ? nil : name
    }

    /// То же для таблицы и черновика.
    static func keep(_ data: Data, number: String, ext: String) -> String? {
        let name = fileName(number, ext)
        return (try? data.write(to: folder.appendingPathComponent(name), options: .atomic)) == nil ? nil : name
    }

    private static func fileName(_ number: String, _ ext: String) -> String {
        let safe = String(number.map { "/\\:*?\"<>|".contains($0) ? "-" : $0 }.prefix(60))
        return "\(safe.isEmpty ? "КП" : safe) \(UUID().uuidString.prefix(6)).\(ext)"
    }

    // Every field is optional when reading: a later version may add fields without losing what was saved.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        number = (try? c.decodeIfPresent(String.self, forKey: .number)) ?? ""
        date = (try? c.decodeIfPresent(Date.self, forKey: .date)) ?? Date()
        estimateTitle = (try? c.decodeIfPresent(String.self, forKey: .estimateTitle)) ?? ""
        customer = (try? c.decodeIfPresent(ProposalCustomer.self, forKey: .customer)) ?? ProposalCustomer()
        total = (try? c.decodeIfPresent(Double.self, forKey: .total)) ?? 0
        pdfFile = try? c.decodeIfPresent(String.self, forKey: .pdfFile)
        tableFile = try? c.decodeIfPresent(String.self, forKey: .tableFile)
        draftFile = try? c.decodeIfPresent(String.self, forKey: .draftFile)
        source = try? c.decodeIfPresent(String.self, forKey: .source)
        answer = try? c.decodeIfPresent(Answer.self, forKey: .answer)
        link = try? c.decodeIfPresent(ProposalLink.self, forKey: .link)
        signs = try? c.decodeIfPresent(ProposalSigns.self, forKey: .signs)
    }
}

extension ProposalRecord {
    /// Заказчик последнего предложения по этой смете. Своя запись — по номеру сметы, старая — по названию.
    static func customer(in records: [ProposalRecord], title: String, source: String?) -> ProposalCustomer? {
        let filled = records.filter { !$0.customer.isEmpty }
        if let source, let own = filled.first(where: { $0.source == source }) { return own.customer }
        return filled.first { $0.estimateTitle == title && ($0.source == nil || source == nil) }?.customer
    }
}

/// Журнал выданных КП и заказчиков. Хранится только на этом iPhone.
final class ProposalHistoryStore: ObservableObject {
    static let shared = ProposalHistoryStore()
    private static let key = "proposal.history.v1"
    private static let limit = 200

    @Published private(set) var records: [ProposalRecord] { didSet { save() } }

    private init() {
        records = StoreFiles.list(ProposalRecord.self, defaultsKey: Self.key)
    }

    private func save() {
        if let data = try? JSONEncoder().encode(records) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    /// Заказчики из прошлых КП, свежие первыми, без повторов.
    var recentCustomers: [ProposalCustomer] {
        var seen = Set<String>()
        var out: [ProposalCustomer] = []
        for record in records where !record.customer.isEmpty {
            let id = (record.customer.name.trimmed + "|" + record.customer.phone.trimmed).lowercased()
            if seen.insert(id).inserted { out.append(record.customer) }
            if out.count >= 10 { break }
        }
        return out
    }

    /// Заказчик последнего КП по этой смете — для повторного КП. Старые записи помнят только её название.
    func customer(forEstimate title: String, source: String? = nil) -> ProposalCustomer? {
        ProposalRecord.customer(in: records, title: title, source: source)
    }

    /// Такой номер уже выдан: новое предложение под ним заменило бы прежнее.
    func isIssued(_ number: String) -> Bool {
        if records.contains(where: { $0.number == number }) { return true }
        let year = ProposalNumbering.year(Date())
        guard let sequence = ProposalNumbering.sequence(of: number, year: year) else { return false }
        return sequence <= ProposalNumbering.last(year: year)
    }

    /// Заказчик ответил — или передумали отмечать.
    func answered(_ id: UUID, _ answer: ProposalRecord.Answer?) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        records[index].answer = answer
    }

    /// Поправить запись: пришло новое по ссылке или поставили подпись.
    func change(_ id: UUID, _ edit: (inout ProposalRecord) -> Void) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        var next = records[index]
        edit(&next)
        guard next != records[index] else { return }
        let old = records
        records[index] = next
        ProposalRecord.sweep(old, kept: records)
    }

    /// Предложение выдано: номер занят, PDF, таблица и то, чем его можно изменить, — в «Выданных».
    @discardableResult
    func issue(_ form: inout ProposalForm, pdf: URL? = nil, table: URL? = nil, date: Date = Date()) -> ProposalRecord {
        let record = ProposalRecord.issued(form, pdf: pdf, table: table, before: records, date: date)
        ProposalNumbering.commit(record.number, date: date)
        add(record)
        form.issued()
        return record
    }

    /// КП сформировано: запись с тем же номером заменяется, новая — первой.
    func add(_ record: ProposalRecord) {
        let list = ProposalRecord.adding(record, to: records, limit: Self.limit)
        ProposalRecord.sweep(records, kept: list)
        records = list
    }

    /// Убрать из журнала с «Отменить»: запись вернётся на место. PDF, таблица и черновик до срока лежат как лежали — у копии
    /// предложения они общие с прежним; вышло время — стираем те, что больше никому не нужны.
    @MainActor func remove(atOffsets offsets: IndexSet) {
        let gone = offsets.filter(records.indices.contains).map { (index: $0, record: records[$0]) }
        guard !gone.isEmpty else { return }
        records = records.enumerated().filter { !offsets.contains($0.offset) }.map(\.element)
        UndoCenter.shared.deleted(.proposal, gone: { [self] in ProposalRecord.sweep(gone.map(\.record), kept: records) }) { [self] in
            var list = records
            for item in gone { list.putBack(item.record, at: item.index) }
            records = list
        }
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
    /// Когда платить; nil — по условию этапа, без даты.
    var due: Date? = nil
    /// Кому: имя (и участник команды объекта, если выбран оттуда).
    var payee: String = ""
    var payeeID: UUID? = nil
    /// Напомнить уведомлением накануне и в день оплаты.
    var remind: Bool = false
    /// Сколько процентов суммы этапа оставить до исправления замечаний (0 — платить целиком).
    var hold: Double = 0
    /// Неустойка за опоздание, ₽: уменьшает платёж насовсем, а `hold` отдают после исправления. nil — не удерживали.
    var penalty: Double? = nil
    /// Сколько оставляли до того, как заплатили часть и остальное ушло на потом; nil — платили целиком.
    var agreedHold: Double? = nil
    /// Акты приёмки к этому платежу (`RoomAcceptanceAct.id`) — только те, что выбрал человек; nil — ещё не выбирали.
    var actIDs: [UUID]? = nil
    /// За какие статьи расходов платим (`ProjectBudgetItem.id`); nil — ещё не спрашивали, деньги идут своей статьёй.
    var itemIDs: [String]? = nil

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
        due = (try? c.decodeIfPresent(Date.self, forKey: .due)) ?? nil
        payee = (try? c.decodeIfPresent(String.self, forKey: .payee)) ?? ""
        payeeID = (try? c.decodeIfPresent(UUID.self, forKey: .payeeID)) ?? nil
        remind = (try? c.decodeIfPresent(Bool.self, forKey: .remind)) ?? false
        hold = (try? c.decodeIfPresent(Double.self, forKey: .hold)) ?? 0
        penalty = (try? c.decodeIfPresent(Double.self, forKey: .penalty)) ?? nil
        agreedHold = (try? c.decodeIfPresent(Double.self, forKey: .agreedHold)) ?? nil
        actIDs = (try? c.decodeIfPresent([UUID].self, forKey: .actIDs)) ?? nil
        itemIDs = (try? c.decodeIfPresent([String].self, forKey: .itemIDs)) ?? nil
    }

    /// Сколько отдать за этап: сумма по договору без неустойки.
    func owed(_ amount: Double) -> Double { max(0, amount - (penalty ?? 0)) }

    /// Заплатили `amount` из `full`: остальное — вместе с прежним «оставить» — к оплате позже.
    mutating func keepRest(of full: Double, paying amount: Double) {
        guard full > 0, amount < full - 0.5 else { return }
        agreedHold = agreedHold ?? hold
        hold = (full - max(0, amount)) / full * 100
    }

    /// Отметку оплаты сняли: «остальное позже» больше нет, оставляем столько, сколько договорились.
    mutating func forgetRest() {
        hold = agreedHold ?? hold
        agreedHold = nil
    }

    static func sum(_ stages: [PaymentStage]) -> Double { stages.reduce(0) { $0 + $1.percent } }
    /// Этапы в сумме дают 100 %.
    static func isComplete(_ stages: [PaymentStage]) -> Bool { !stages.isEmpty && abs(sum(stages) - 100) < 0.05 }

    /// Суммы этапов до копейки; при 100 % последний этап забирает остаток — этапы сходятся с итогом точно.
    /// `rubles` — целыми рублями: там, где копейки не пишут, а сумма этапов всё равно должна сойтись с ценой.
    static func amounts(_ stages: [PaymentStage], total: Double, rubles: Bool = false) -> [Double] {
        guard !stages.isEmpty else { return [] }
        let unit: Double = rubles ? 1 : 100
        var out = stages.map { (total * $0.percent / 100 * unit).rounded() / unit }
        if isComplete(stages) { out[out.count - 1] = ((total - out.dropLast().reduce(0, +)) * unit).rounded() / unit }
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
struct ProposalSchedule: Codable, Hashable {
    struct Stage: Codable, Hashable, Identifiable {
        var id = UUID()
        var title: String
        var days: Int
        /// Стоимость работ этапа: из неё дни при смене бригады.
        var labor: Double = 0
        /// Человеко-дни по выработке — у сметы комнат: из них дни точнее, чем из цены.
        var crewDays: Double? = nil
        /// Сколько после этапа сохнет, календарных дней.
        var wait: Int? = nil
        /// Идёт вместе с предыдущим: электрик и сантехник работают одновременно.
        var alongside: Bool? = nil
        /// Делает один специалист, сколько бы людей ни было в бригаде.
        var solo: Bool? = nil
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

    /// Этапы, которые идут одновременно, — вместе; без дней — не в графике.
    private var groups: [[Stage]] {
        var out: [[Stage]] = [], attached = false
        for stage in stages {
            guard stage.days > 0 else { attached = false; continue }
            if stage.alongside == true, attached { out[out.count - 1].append(stage) } else { out.append([stage]) }
            attached = true
        }
        return out
    }

    /// Рабочих дней от начала до конца — вместе с высыханием.
    var workDays: Int {
        let spans = spans()
        guard var day = spans.first?.from, let end = spans.map(\.to).max() else { return 0 }
        var count = 1
        while day < end {
            day = Self.calendar.date(byAdding: .day, value: 1, to: day) ?? end
            if Self.isWorkday(day, saturdays: saturdays) { count += 1 }
        }
        return count
    }
    var workDaysLate: Int { Int((Double(workDays) * WorkSchedule.slack).rounded(.up)) }

    /// Этапы с датами: каждый начинается в следующий рабочий день после предыдущего.
    func spans() -> [Span] {
        let calendar = Self.calendar
        var day = Self.nextWorkday(from: calendar.startOfDay(for: start), saturdays: saturdays)
        var out: [Span] = []
        for group in groups {
            let from = day
            var last = day
            for stage in group {
                var to = from
                for _ in 1..<max(stage.days, 1) {
                    to = Self.nextWorkday(from: calendar.date(byAdding: .day, value: 1, to: to) ?? to, saturdays: saturdays)
                }
                out.append(Span(title: stage.title, days: stage.days, from: from, to: to))
                last = max(last, to)
            }
            let wait = group.compactMap(\.wait).max() ?? 0
            day = Self.nextWorkday(from: calendar.date(byAdding: .day, value: 1 + max(0, wait), to: last) ?? last, saturdays: saturdays)
        }
        return out
    }

    var end: Date { spans().map(\.to).max() ?? start }

    /// Дни по стоимости работ: работа ÷ (бригада × день мастера), не меньше дня.
    static func days(labor: Double, crew: Int, dayRate: Double) -> Int {
        guard labor > 0.5, dayRate > 0 else { return 0 }
        return max(1, Int((labor / (Double(max(crew, 1)) * dayRate)).rounded(.up)))
    }

    /// Пересчитать дни этапов под бригаду (после смены числа людей).
    mutating func recount() {
        for index in stages.indices {
            if let crewDays = stages[index].crewDays {
                stages[index].days = max(1, Int((crewDays / Double(stages[index].solo == true ? 1 : max(crew, 1)) - 1e-9).rounded(.up)))
                continue
            }
            guard stages[index].labor > 0.5 else { continue }
            stages[index].days = Self.days(labor: stages[index].labor, crew: crew, dayRate: dayRate)
        }
    }

    /// Смета комнат — теми же этапами, что «Сколько займёт»; остальные — по разделам. `dayRate` — день мастера в городе сметы (по умолчанию — московский ориентир).
    static func suggested(for r: DocEstimateResult, start: Date = Date(), crew: Int = 3, dayRate: Double = ProposalSchedule.moscowDayRate) -> ProposalSchedule {
        let first = calendar.date(byAdding: .day, value: 7, to: calendar.startOfDay(for: start)) ?? start
        if let rooms = r.roomsEstimate {
            let plan = WorkSchedule.make(rooms, crewSize: crew).stages
            let stages = plan.enumerated().map { index, item in
                Stage(title: item.stage.title, days: item.days, labor: rooms.lines.filter { $0.workStage == item.stage }.reduce(0) { $0 + $1.labor }, crewDays: item.crewDays,
                      wait: item.waitDays > 0 ? item.waitDays : nil, alongside: index > 0 && plan[index - 1].start == item.start ? true : nil,
                      solo: item.stage == .electrical || item.stage == .plumbing ? true : nil)
            }
            return ProposalSchedule(start: first, crew: crew, stages: stages, dayRate: dayRate)
        }
        let stages = r.sections.filter { $0.works.typical > 0.5 && DocEstimateResult.isCrewSection($0.title) }.map { section in
            Stage(title: section.title, days: days(labor: section.works.typical, crew: crew, dayRate: dayRate), labor: section.works.typical)
        }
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

// Every field is optional when reading: a later version may add fields without losing what was saved.
extension ProposalSchedule {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        self.init(start: v(.start, Date()), crew: v(.crew, 3), saturdays: v(.saturdays, false), stages: v(.stages, []), dayRate: v(.dayRate, Self.moscowDayRate))
    }
}

extension ProposalSchedule.Stage {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback }
        self.init(id: v(.id, UUID()), title: v(.title, ""), days: v(.days, 0), labor: v(.labor, 0), crewDays: v(.crewDays, nil), wait: v(.wait, nil),
                  alongside: v(.alongside, nil), solo: v(.solo, nil))
    }
}

// MARK: - Сумма прописью

enum RussianAmount {
    /// «Один миллион двести тысяч рублей 00 копеек». Прописью — до 999 триллионов; дальше рубли цифрами.
    /// Отрицательная сумма — «Минус …»; не число или бесконечность — «—».
    static func words(_ value: Double) -> String {
        guard value.isFinite else { return "—" }
        let negative = value < -0.004
        let amount = abs(value)
        let rublesText: String
        let rublesForm: Int
        let kop: Int
        if amount < 1e15 {
            let kopecks = Int64((amount * 100).rounded())
            let rubles = kopecks / 100
            kop = Int(kopecks % 100)
            rublesText = rubles == 0 ? "ноль" : spell(rubles)
            rublesForm = Int(rubles % 100)
        } else {
            // Больше 999 триллионов — цифрами с разрядами; копейки на таких суммах не точны.
            let digits = String(format: "%.0f", amount.rounded(.down))
            rublesText = grouped(digits)
            rublesForm = Int(String(digits.suffix(2))) ?? 0
            kop = 0
        }
        var text = (negative ? "минус " : "") + rublesText
        text = text.prefix(1).uppercased() + text.dropFirst()
        return "\(text) \(plural(rublesForm, "рубль", "рубля", "рублей")) \(String(format: "%02d", kop)) \(plural(kop, "копейка", "копейки", "копеек"))"
    }

    static func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let n100 = abs(n) % 100, n10 = abs(n) % 10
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

    /// Три разряда (0…999) словами; вне диапазона — цифрами, без выхода за массивы.
    private static func triad(_ n: Int, feminine: Bool) -> [String] {
        guard (0..<1000).contains(n) else { return [String(n)] }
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

    /// 0 < n < 10¹⁵: триллионы, миллиарды, миллионы, тысячи, единицы.
    private static func spell(_ n: Int64) -> String {
        let scales: [(Int64, String, String, String, Bool)] = [
            (1_000_000_000_000, "триллион", "триллиона", "триллионов", false),
            (1_000_000_000, "миллиард", "миллиарда", "миллиардов", false),
            (1_000_000, "миллион", "миллиона", "миллионов", false),
            (1_000, "тысяча", "тысячи", "тысяч", true),
        ]
        var parts: [String] = []
        for (scale, one, few, many, feminine) in scales {
            let group = Int((n / scale) % 1000)
            if group > 0 { parts += triad(group, feminine: feminine) + [plural(group, one, few, many)] }
        }
        let u = Int(n % 1000)
        if u > 0 { parts += triad(u, feminine: false) }
        return parts.joined(separator: " ")
    }

    /// «1234567» → «1 234 567» (неразрывные пробелы).
    private static func grouped(_ digits: String) -> String {
        var out = ""
        for (index, ch) in digits.enumerated() {
            if index > 0 && (digits.count - index) % 3 == 0 { out.append("\u{00A0}") }
            out.append(ch)
        }
        return out
    }
}

// MARK: - Правка сметы перед КП: позиции, наценка, свои цены, налоговый режим

/// Правки сметы для одного КП. Исходная смета не меняется: КП собирается из `applied(to:)`.
/// Наценка — на все цены, кроме цен, которые человек ввёл сам (они уже окончательные).
/// Режим с НДС сверху (22 %, УСН 5 % / 7 %) пересчитывает итог; «без НДС», «самозанятый», «в т.ч. НДС» — нет.
struct ProposalEdits: Equatable {
    struct Item: Codable, Hashable {
        var name: String? = nil
        var quantity: Double? = nil
        /// Своя цена работы за единицу, ₽.
        var price: Double? = nil
        var isEmpty: Bool { name == nil && quantity == nil && price == nil }
    }

    /// Наценка, % (−90…1000).
    var markup: Double = 0
    /// Налоговый режим расчёта; nil — как посчитана смета.
    var taxMode: TaxMode? = nil
    /// Правки позиций: ключ — «раздел-позиция» (индексы в исходной смете).
    var items: [String: Item] = [:]

    static func key(section: Int, item: Int) -> String { "\(section)-\(item)" }

    var markupFactor: Double {
        guard markup.isFinite else { return 1 }
        return 1 + min(max(markup, -90), 1000) / 100
    }

    var editedCount: Int { items.count }

    /// Правка позиции; пустая правка убирается.
    mutating func update(_ key: String, _ change: (inout Item) -> Void) {
        var item = items[key] ?? Item()
        change(&item)
        items[key] = item.isEmpty ? nil : item
    }

    /// Меняет ли выбранный режим итог (НДС сверху появляется, пропадает или меняет ставку).
    func changesTax(of base: DocEstimateResult) -> Bool {
        guard let taxMode else { return false }
        let old = base.tax
        return taxMode != old && (taxMode.addsOnTop || old.addsOnTop)
    }

    /// Смета с правками и пересчитанными итогами. Без правок — исходная смета как есть (итоги до копейки).
    func applied(to base: DocEstimateResult) -> DocEstimateResult {
        let k = markupFactor
        let marked = abs(k - 1) > 1e-9
        guard marked || !items.isEmpty || changesTax(of: base) else { return base }

        func clean(_ x: Double) -> Double { x.isFinite ? max(x, 0) : 0 }
        func scaledPrice(_ price: DocPrice?, _ f: Double) -> DocPrice? {
            guard var p = price else { return nil }
            p.low *= f; p.typical *= f; p.high *= f
            return p
        }
        func scaledList(_ list: [DocResource], quantity q: Double, money f: Double) -> [DocResource] {
            list.map { item -> DocResource in
                var m = item
                m.quantity *= q
                m.sum = m.sum.map { $0 * q * f }
                m.price = scaledPrice(m.price, f)
                return m
            }
        }
        func sum(_ list: [DocResource]) -> Double { list.reduce(0) { $0 + ($1.sum ?? 0) } }

        var r = base
        var dW = 0.0, dM = 0.0, dK = 0.0, dD = 0.0
        // «Техника и доставка»: сумма строки лежит в `laborSum`, а в итогах аренда — «Машины», рейсы — «Доставка».
        let kinds = Dictionary(base.scopeItems.map { ($0.key, $0.kind) }, uniquingKeysWith: { first, _ in first })
        for s in r.sections.indices {
            var section = r.sections[s]
            var sW = 0.0, sM = 0.0, sK = 0.0, sD = 0.0
            for i in section.items.indices {
                var w = section.items[i]
                let kind = kinds[DocEstimateResult.scopeKey(w)] ?? .work
                let oldW = w.laborSum ?? 0, oldM = sum(w.materials), oldK = sum(w.machines)
                let edit = items[Self.key(section: s, item: i)]
                var ratio = 1.0
                if let edit {
                    if let name = edit.name?.trimmed, !name.isEmpty { w.name = name }
                    if let q = edit.quantity {
                        let qty = clean(q)
                        if w.quantity > 0 {
                            ratio = qty / w.quantity
                            w.laborSum = w.laborSum.map { $0 * ratio }
                        } else if w.price?.hasPrice == true {
                            w.laborSum = (w.price?.typical ?? 0) * qty
                        }
                        w.quantity = qty
                    }
                }
                let ownPrice = edit?.price.map { clean($0) }
                if let ownPrice {
                    w.price = DocPrice(low: ownPrice, typical: ownPrice, high: ownPrice)
                    w.laborSum = ownPrice * w.quantity
                } else if marked {
                    w.price = scaledPrice(w.price, k)
                    w.laborSum = w.laborSum.map { $0 * k }
                }
                w.materials = scaledList(w.materials, quantity: ratio, money: k)
                w.machines = scaledList(w.machines, quantity: ratio, money: k)
                let newW = w.laborSum ?? 0, newM = sum(w.materials), newK = sum(w.machines)
                w.sum = newW + newM + newK
                switch kind {
                case .work: sW += newW - oldW
                case .rental: sK += newW - oldW
                case .delivery: sD += newW - oldW
                }
                sM += newM - oldM; sK += newK - oldK
                section.items[i] = w
            }
            func shifted(_ range: DocRange, _ d: Double) -> DocRange {
                DocRange(low: max(range.low + d, 0), typical: max(range.typical + d, 0), high: max(range.high + d, 0))
            }
            section.works = shifted(section.works, sW)
            section.materials = shifted(section.materials, sM)
            section.machines = shifted(section.machines, sK + sD)
            r.sections[s] = section
            dW += sW; dM += sM; dK += sK; dD += sD
        }

        // Итоги: исходные итоги + изменения разделов; доставка процентом и резерв — в той же доле; НДС — по режиму.
        let t0 = base.totals.typical
        let oldTax = base.tax
        let newTax = taxMode ?? oldTax
        let rate = newTax == .vatOnTop ? (oldTax == .vatOnTop ? base.taxRate(.vatOnTop) : TaxMode.vatOnTop.rate) : newTax.rate
        let baseSectionsM = base.sections.reduce(0) { $0 + $1.materials.typical }
        let grossM0 = base.materialsNetOfVAT ? baseSectionsM : t0.materials
        let grossM = max(grossM0 + dM, 0)
        let materials: Double
        if changesTax(of: base) {
            // НДС 22 % сверху: материалы в итогах без НДС розницы, как считает сервер.
            materials = newTax == .vatOnTop ? grossM / (1 + rate / 100) : grossM
        } else {
            materials = max(t0.materials + (base.materialsNetOfVAT ? dM / (1 + base.taxRate(.vatOnTop) / 100) : dM), 0)
        }
        let works = max(t0.works + dW, 0)
        let machines = max(t0.machines + dK, 0)
        // Доставка процентом — от тех же материалов, что в итогах: с НДС сверху они без НДС розницы.
        let was = base.materialsNetOfVAT ? 1 + base.taxRate(.vatOnTop) / 100 : 1
        let will = changesTax(of: base) ? (newTax == .vatOnTop ? 1 + rate / 100 : 1) : was
        let delivery = max(((base.options?.deliveryAsPercent ?? true) && grossM0 > 0.5 ? t0.delivery * grossM / grossM0 * was / will : t0.delivery) + dD, 0)
        let parts0 = t0.works + t0.materials + t0.machines + t0.delivery
        let parts = works + materials + machines + delivery
        let contingency = parts0 > 0.5 ? t0.contingency * parts / parts0 : t0.contingency
        let subtotal0 = t0.subtotal > 0.5 ? t0.subtotal : t0.total - t0.vat
        let subtotal = max(subtotal0 + (parts + contingency) - (parts0 + t0.contingency), 0)
        let vat: Double
        if !newTax.addsOnTop {
            vat = 0
        } else if !changesTax(of: base) && subtotal0 > 0.5 && t0.vat > 0.5 {
            vat = t0.vat * subtotal / subtotal0
        } else {
            vat = subtotal * rate / 100
        }
        func kop(_ x: Double) -> Double { (x * 100).rounded() / 100 }
        let t = DocTotals(works: kop(works), materials: kop(materials), machines: kop(machines), delivery: kop(delivery),
                          contingency: kop(contingency), subtotal: kop(subtotal), vat: kop(vat), total: kop(subtotal) + kop(vat))
        r.totals = .init(typical: t, low: t, high: t)
        if let taxMode {
            var options = base.options ?? DocEstimateResult.Options()
            options.taxMode = taxMode.rawValue
            options.vat = taxMode.addsOnTop
            if taxMode == .vatOnTop { options.vatPct = rate }
            r.options = options
        }
        r.unpriced = nil
        r.assumptions = base.assumptions?.compactMap { Self.optionNote($0, factor: changesTax(of: base) ? nil : k) }
        return r
    }

    /// Строка примечаний об опции («что надо, что не надо»): её цена — с той же наценкой, что и КП. Сменили налог
    /// только в КП — цена опции по нему не пересчитана, старую не печатаем (`factor` nil).
    static func optionNote(_ note: String, factor: Double?) -> String? {
        let all = note.hasPrefix("Все опции вместе добавят к итогу ")
        guard all || note.hasPrefix("Опция ("), let range = note.range(of: "добав(?:ит|ят) к итогу .*$", options: .regularExpression) else { return note }
        let digits = note[range].filter { ("0"..."9").contains($0) }
        guard let factor, let amount = Double(digits) else { return all ? nil : note.replacingCharacters(in: range, with: "цена — отдельно, по запросу.") }
        return note.replacingCharacters(in: range, with: (all ? "добавят" : "добавит") + " к итогу " + CalculationEngine.money(amount * factor) + ".")
    }
}

extension DocEstimateResult {
    /// Позиции без цены: работа без цены и без сумм, материал или техника без цены и суммы. В итог они не входят.
    var proposalUnpricedCount: Int {
        func unpriced(_ m: DocResource) -> Bool { m.price?.hasPrice != true && (m.sum ?? 0) <= 0.005 }
        var n = 0
        for section in sections {
            for w in section.items {
                let noLabor = w.price?.hasPrice != true && (w.laborSum ?? 0) <= 0.005
                if w.price?.missing == true || (noLabor && w.materials.allSatisfy(unpriced) && w.machines.allSatisfy(unpriced)) { n += 1 }
                n += w.materials.filter(unpriced).count + w.machines.filter(unpriced).count
            }
        }
        return n
    }
}

// MARK: - Таблица КП для Excel

/// CSV КП: «;» между ячейками, всё в кавычках, BOM, CRLF. Ячейка, которая начинается с «=», «+», «-», «@», табуляции
/// или перевода строки, получает апостроф впереди — Excel не примет её за формулу (числа вида «-12,50» остаются числами).
enum ProposalCSV {
    private static let formulaStarts: Set<Unicode.Scalar> = ["=", "+", "-", "@", "\t", "\r", "\n"]

    static func cell(_ text: String) -> String {
        var value = text
        let isNumber = text.range(of: "^-?[0-9]+([,.][0-9]+)?$", options: .regularExpression) != nil
        // Первый знак после пробелов: « =1+1» Excel тоже может принять за формулу.
        let first = text.unicodeScalars.first(where: { $0 != " " && $0 != "\u{00A0}" })
        if !isNumber, let first, formulaStarts.contains(first) {
            value = "'" + value
        }
        value = value.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static func line(_ cells: [String]) -> String { cells.map { cell($0) }.joined(separator: ";") }

    /// Текст таблицы: позиции (без цены — «—»), внизу итоги.
    static func text(_ r: DocEstimateResult, details: ProposalDetails) -> String {
        func n(_ x: Double) -> String { CSVTable.number(x) }
        func price(_ p: DocPrice?) -> String { p?.hasPrice == true ? n(p?.typical ?? 0) : "—" }
        func amount(_ x: Double?, _ p: DocPrice?) -> String { (x ?? 0) > 0.005 || p?.hasPrice == true ? n(x ?? 0) : "—" }
        var rows: [[String]] = [["Коммерческое предложение № \(details.number)", r.title]]
        let customer = [details.client, details.clientPhone, details.clientEmail, details.address].map(\.trimmed).filter { !$0.isEmpty }
        if !customer.isEmpty { rows.append(["Заказчик", customer.joined(separator: ", ")]) }
        rows.append([])
        rows.append(["№", "Раздел", "Тип", "Наименование", "Ед.", "Кол-во", "Цена за ед., ₽", "Сумма, ₽"])
        for section in r.sections {
            for w in section.items {
                rows.append([w.id, section.title, "Работа", w.name, w.unit, n(w.quantity), price(w.price), amount(w.laborSum, w.price)])
                for m in w.materials {
                    rows.append(["", section.title, "Материал", m.name, m.unit, n(m.quantity), price(m.price), amount(m.sum, m.price)])
                }
                for m in w.machines {
                    rows.append(["", section.title, "Техника", m.name, m.unit, n(m.quantity), price(m.price), amount(m.sum, m.price)])
                }
            }
        }
        rows.append([])
        for (label, value) in DocEstimateExport.totalLines(r) { rows.append(["", "", "", label, "", "", "", n(value)]) }
        let unpriced = r.proposalUnpricedCount
        if unpriced > 0 { rows.append(["", "", "", "Позиций без цены: \(unpriced) — цена не указана, уточняется; в итог не входят", "", "", "", ""]) }
        let width = rows.map(\.count).max() ?? 0
        return rows.map { line($0 + Array(repeating: "", count: max(0, width - $0.count))) }.joined(separator: "\r\n")
    }

    /// Файл «<номер> — <смета>.csv» во временной папке; nil — не удалось сохранить.
    static func make(_ r: DocEstimateResult, details: ProposalDetails) -> URL? {
        let name = CSVTable.fileName("\(details.number) — \(String(r.title.prefix(40)))")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name + ".csv")
        let data = Data([0xEF, 0xBB, 0xBF]) + Data(text(r, details: details).utf8)
        guard (try? data.write(to: url, options: .atomic)) != nil else { return nil }
        return url
    }
}

// MARK: - PDF: коммерческое предложение + Приложение № 1 (смета)

enum CommercialProposalPDF {
    /// `signs` — подписи пальцем: ложатся на свои строки вместе с датой и именем.
    static func make(_ r: DocEstimateResult, profile: ProposalProfile, logo: UIImage?, details: ProposalDetails, date: Date = Date(), signs: ProposalPaperSigns? = nil) -> URL? {
        // Two passes: the first counts the pages, so the footer can say «стр. 2 из 5».
        let first = render(r, profile: profile, logo: logo, details: details, date: date, signs: signs, totalPages: 0)
        let data = render(r, profile: profile, logo: logo, details: details, date: date, signs: signs, totalPages: first.pages).data
        let name = "\(details.number) — \(String(r.title.prefix(40)))".replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).pdf")
        guard (try? data.write(to: url, options: .atomic)) != nil else { return nil }
        return url
    }

    private static func render(_ r: DocEstimateResult, profile: ProposalProfile, logo: UIImage?, details: ProposalDetails, date: Date, signs: ProposalPaperSigns?, totalPages: Int) -> (data: Data, pages: Int) {
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextTitle as String: "Коммерческое предложение \(details.number)",
            kCGPDFContextAuthor as String: profile.isFilled ? profile.company : Brand.name,
            kCGPDFContextCreator as String: Brand.name,
        ]
        let renderer = UIGraphicsPDFRenderer(bounds: ProposalLayout.page, format: format)
        var pages = 0
        let data = renderer.pdfData { context in
            let layout = ProposalLayout(context: context, result: r, profile: profile, logo: logo, details: details, date: date, signs: signs, totalPages: totalPages)
            layout.draw()
            pages = layout.pageNumber
        }
        return (data, pages)
    }
}

/// Подписи для бумаги: рисунок PNG на прозрачном фоне, кто и когда.
struct ProposalPaperSigns: Sendable {
    struct Sign: Sendable {
        var png: Data
        var name: String
        var at: Date
    }
    var maker: Sign?
    var client: Sign?
}

private final class ProposalLayout {
    static let page = CGRect(x: 0, y: 0, width: 595.28, height: 841.89) // A4
    private let margin: CGFloat = 42
    private var width: CGFloat { Self.page.width - margin * 2 }
    private var bottom: CGFloat { Self.page.height - margin - 22 }

    // «Площадка» на белой бумаге: графит, жёлтые линии и жёлтая подложка итога.
    private let ink = Brand.markInk
    private let muted = UIColor(red: 0.333, green: 0.345, blue: 0.365, alpha: 1)
    private let signal = Brand.markFill
    private let signalTint = UIColor(red: 1, green: 0.941, blue: 0.722, alpha: 1)
    private let rowTint = UIColor(red: 0.937, green: 0.933, blue: 0.918, alpha: 1)
    private let totalTint = UIColor(red: 0.965, green: 0.961, blue: 0.949, alpha: 1)
    private let hairline = UIColor(white: 0, alpha: 0.10)

    private let context: UIGraphicsPDFRendererContext
    private let r: DocEstimateResult
    private let profile: ProposalProfile
    private let logo: UIImage?
    private let details: ProposalDetails
    private let date: Date
    private let signs: ProposalPaperSigns?
    private let totalPages: Int
    /// Налог в этом КП: как посчитан итог или подпись, выбранная при выгрузке (если итог без НДС сверху).
    private let tax: TaxMode

    private(set) var pageNumber = 0
    private var y: CGFloat = 0
    /// Drawn again at the top of a new page while a table is running.
    private var repeatHeader: (() -> Void)?

    init(context: UIGraphicsPDFRendererContext, result: DocEstimateResult, profile: ProposalProfile, logo: UIImage?, details: ProposalDetails, date: Date, signs: ProposalPaperSigns?, totalPages: Int) {
        self.signs = signs
        self.context = context; self.r = result; self.profile = profile; self.logo = logo
        self.details = details; self.date = date; self.totalPages = totalPages
        self.tax = TaxMode.printable(details.taxMode, for: result)
    }

    // MARK: Data

    private var companyName: String { profile.isFilled ? profile.company.trimmed : Brand.name }
    /// Кто выполняет работы: компания из реквизитов; не заполнены — прочерк, а не имя приложения.
    private var contractorName: String { profile.isFilled ? profile.company.trimmed : "—" }
    /// «г. Воронеж»; город для цен не выбран — пусто.
    private var cityName: String { r.city.trimmed.isEmpty ? "" : "г. \(r.city.trimmed)" }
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
    /// «Иванов И. И., тел. +7 …, ivanov@mail.ru»; пусто — строка для подписи от руки.
    private var customerLine: String {
        let name = details.client.trimmed
        let contacts = [details.clientPhone.trimmed.isEmpty ? "" : "тел. \(details.clientPhone.trimmed)", details.clientEmail.trimmed].filter { !$0.isEmpty }
        if name.isEmpty && contacts.isEmpty { return "________________________________" }
        return ([name.isEmpty ? "________________" : name] + contacts).joined(separator: ", ")
    }
    /// Позиции без цены: в таблице «—», в итог не входят.
    private var unpricedCount: Int { r.proposalUnpricedCount }
    private var unpricedNote: String {
        "Цена не указана — уточняется: позиций без цены — \(unpricedCount), в таблице они отмечены «—» и в итоговую стоимость не входят."
    }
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
    /// Цена за единицу; нет цены — «—», а не «0,00».
    private func unitPrice(_ p: DocPrice?, mark: String) -> String { p?.hasPrice == true ? money(p?.typical ?? 0) + mark : "—" }
    /// Сумма строки; нет ни цены, ни суммы — «—».
    private func amount(_ x: Double?, _ p: DocPrice?) -> String { (x ?? 0) > 0.005 || p?.hasPrice == true ? money(x ?? 0) : "—" }
    private func rub(_ x: Double) -> String { money(x) + "\u{00A0}₽" }

    // MARK: Text

    /// Заголовки и итоги — самый плотный шрифт системы, как в приложении.
    private func bold(_ size: CGFloat) -> UIFont { .systemFont(ofSize: size, weight: .heavy) }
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
    /// A small quiet heading; `keep` — room for what follows it, so the heading never stays alone at the bottom of a page.
    private func eyebrow(_ s: String, keep: CGFloat = 60) {
        ensure(14 + keep)
        text(s.uppercased(), x: margin, y: y, w: width, attrs(sans(8, .bold), muted, kern: 1.4))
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
        line(margin, margin + 14, width, signal, 0.6)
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
        ty += text(companyName, x: textX, y: ty, w: w, attrs(bold(17), ink)) + 3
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
        line(margin, y, width, signal, 1.2)
        line(margin, y + 2.6, width, signal, 0.4)
        y += 24
    }

    private func titleBlock() {
        y += text("КОММЕРЧЕСКОЕ ПРЕДЛОЖЕНИЕ", x: margin, y: y, w: width, attrs(bold(21), ink, kern: 0.8)) + 4
        y += text("№ \(details.number) от \(dateText)", x: margin, y: y, w: width, attrs(sans(10), muted)) + 18
    }

    private func parties() {
        var rows: [(String, String)] = [
            ("Заказчик", customerLine),
            ("Объект", r.title),
            ("Адрес объекта", details.address.trimmed.isEmpty ? (cityName.isEmpty ? "—" : cityName) : details.address.trimmed),
            ("Исполнитель", contractorName),
        ]
        if !details.term.trimmed.isEmpty {
            rows.append(("Срок выполнения работ", details.term.trimmed))
        } else if let schedule = details.schedule, schedule.workDays > 0 {
            rows.append(("Срок выполнения работ", "от \(schedule.workDays) до \(schedule.workDaysLate) раб. дн., начало \(Self.shortDate(schedule.spans().first?.from ?? schedule.start))"))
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
            : "Стоимость рассчитана по рыночным ценам на работы, материалы и технику\(cityName.isEmpty ? "" : " в \(cityName)") на дату предложения; "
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
        signalTint.setFill(); path.fill()
        signal.withAlphaComponent(0.55).setStroke(); path.lineWidth = 0.6; path.stroke()
        var yy = y + 14
        text("СТОИМОСТЬ РАБОТ", x: margin + 18, y: yy, w: inner, attrs(sans(8, .bold), muted, kern: 1.4))
        yy += 20
        for (label, value) in rows {
            text(label, x: margin + 18, y: yy, w: inner - 150, attrs(sans(9.5), ink))
            text(rub(value), x: margin + 18 + inner - 150, y: yy, w: 150, attrs(sans(9.5, .semibold), ink, .right))
            yy += 17
        }
        line(margin + 18, yy + 3, inner, signal.withAlphaComponent(0.5), 0.6)
        yy += 12
        text(vat ? "ИТОГО, включая НДС" : "ИТОГО", x: margin + 18, y: yy + 4, w: inner - 200, attrs(bold(13), ink))
        text(rub(totals.total), x: margin + 18 + inner - 220, y: yy, w: 220, attrs(bold(19), ink, .right))
        yy += 30
        text(words, x: margin + 18, y: yy, w: inner, attrs(sans(8.5), muted))
        y += h + 22
        if unpricedCount > 0 {
            let a = attrs(sans(8.5, .semibold), muted)
            let noteH = height(unpricedNote, a, width)
            ensure(noteH + 12)
            y += text(unpricedNote, x: margin, y: y, w: width, a) + 16
        }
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
                        money(r.sections.reduce(0) { $0 + $1.machines.typical }), money(r.sections.reduce(0) { $0 + $1.total })], font: sans(8.5, .bold), color: ink, fill: totalTint)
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
        let source = guide ? "по ориентировочным ценам, уточняются после замера" : "по рыночным ценам\(cityName.isEmpty ? "" : " \(cityName)")"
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
        guard let first = spans.first else { return }
        eyebrow("Сроки выполнения", keep: 70)
        let cols: [(String, CGFloat, NSTextAlignment)] = [("№", 24, .left), ("Этап", width - 24 - 64 - 78 - 78, .left), ("Раб. дней", 64, .right), ("Начало", 78, .right), ("Окончание", 78, .right)]
        let head = { [self] in tableHeader(cols) }
        head()
        repeatHeader = head
        for (i, span) in spans.enumerated() {
            tableRow(cols, ["\(i + 1)", span.title, "\(span.days)", Self.shortDate(span.from), Self.shortDate(span.to)], font: sans(8.5), color: ink)
        }
        tableRow(cols, ["", "Всего", "\(schedule.workDays)", Self.shortDate(first.from), Self.shortDate(schedule.end)], font: sans(8.5, .bold), color: ink, fill: totalTint)
        repeatHeader = nil
        y += 6
        let days = schedule.saturdays ? "пн–сб" : "пн–пт"
        let note = "Сроки ориентировочные: от \(schedule.workDays) до \(schedule.workDaysLate) рабочих дней вместе с высыханием, если задержатся материалы; рабочие дни \(days), без праздничных дней; бригада — \(schedule.crew) чел. Уточняются после замера и согласования поставки материалов."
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
        tableRow(cols, ["", "Итого", "\(CalculationEngine.format(PaymentStage.sum(stages))) %", money(amounts.reduce(0, +))], font: sans(8.5, .bold), color: ink, fill: totalTint)
        repeatHeader = nil
        y += 18
    }

    private func signatures() {
        ensure(signs == nil ? 118 : 136)
        let colW = (width - 30) / 2
        let top = y
        @discardableResult func block(_ x: CGFloat, _ title: String, _ lines: [String]) -> CGFloat {
            var yy = top
            yy += text(title.uppercased(), x: x, y: yy, w: colW, attrs(sans(8, .bold), muted, kern: 1.4)) + 6
            for l in lines { yy += text(l, x: x, y: yy, w: colW, attrs(sans(9), ink)) + 8 }
            return yy
        }
        let signer = profile.signerName.trimmed.isEmpty ? "________________" : profile.signerName.trimmed
        let position = profile.isFilled ? (profile.signerPosition.trimmed.isEmpty ? "Руководитель" : profile.signerPosition.trimmed) : "Исполнитель"
        let company = profile.isFilled ? contractorName : "________________"
        if let sign = signs?.maker {
            let under = block(margin, "Исполнитель", [company, position])
            signed(sign, x: margin, top: under, w: colW)
        } else {
            block(margin, "Исполнитель", [company, position, "______________ / \(signer) /", "М.П."])
        }
        if let sign = signs?.client {
            let under = block(margin + colW + 30, "Заказчик", ["С ценой, сроками и условиями согласен(на)"])
            signed(sign, x: margin + colW + 30, top: under, w: colW)
        } else {
            block(margin + colW + 30, "Заказчик", ["С предложением ознакомлен(а)", "", "______________ / ________________ /", "«____» ______________ 20___ г."])
        }
        y = top + (signs == nil ? 118 : 136)
    }

    /// Подпись пальцем над чертой, ниже — кто и когда.
    private func signed(_ sign: ProposalPaperSigns.Sign, x: CGFloat, top: CGFloat, w: CGFloat) {
        let box = CGRect(x: x, y: top, width: min(w, 150), height: 34)
        if let image = UIImage(data: sign.png), image.size.width > 0, image.size.height > 0 {
            let k = min(box.width / image.size.width, box.height / image.size.height)
            let size = CGSize(width: image.size.width * k, height: image.size.height * k)
            image.draw(in: CGRect(x: box.minX, y: box.maxY - size.height, width: size.width, height: size.height))
        }
        ink.withAlphaComponent(0.6).setFill()
        context.fill(CGRect(x: box.minX, y: box.maxY + 1, width: box.width, height: 0.6))
        let when = sign.at.formatted(.dateTime.day().month(.wide).year().hour().minute().locale(Locale(identifier: "ru_RU")))
        text([sign.name, when].filter { !$0.isEmpty }.joined(separator: " · "), x: x, y: box.maxY + 5, w: w, attrs(sans(8.5), ink))
    }

    // MARK: Приложение № 1

    private func appendix() {
        newPage()
        text("ПРИЛОЖЕНИЕ № 1", x: margin, y: y, w: width, attrs(sans(8, .bold), muted, kern: 1.4))
        y += 13
        y += text("к коммерческому предложению № \(details.number) от \(dateText)", x: margin, y: y, w: width, attrs(sans(8.5), muted)) + 8
        y += text("Смета: \(r.title)", x: margin, y: y, w: width, attrs(bold(16), ink)) + 4
        var meta = cityName
        if let s = r.sources, !s.isEmpty { meta += (meta.isEmpty ? "По документам: " : " · по документам: ") + s.map(\.label).joined(separator: ", ") }
        y += text(meta, x: margin, y: y, w: width, attrs(sans(8), muted)) + 14

        let cols: [(String, CGFloat, NSTextAlignment)] = [("№", 30, .left), ("Наименование работ и материалов", width - 30 - 40 - 54 - 74 - 86, .left), ("Ед.", 40, .center), ("Кол-во", 54, .right), ("Цена, ₽", 74, .right), ("Сумма, ₽", 86, .right)]
        let head = { [self] in tableHeader(cols) }
        head()
        repeatHeader = head
        for (i, s) in r.sections.enumerated() {
            ensure(40)
            tableRow(cols, ["\(i + 1)", s.title.uppercased(), "", "", "", ""], font: sans(8.5, .bold), color: ink, fill: rowTint)
            for w in s.items {
                let star = w.price?.estimated == true ? "*" : ""
                let price = w.price?.hasPrice == true ? money(w.price?.typical ?? 0) + star : "—"
                let labor = (w.laborSum ?? 0) > 0.005 ? money(w.laborSum ?? 0) : "—"
                tableRow(cols, [w.id, w.name, w.unit, CalculationEngine.format(w.quantity), price, labor], font: sans(8.5), color: ink)
                if details.detailed {
                    for m in w.materials {
                        let mStar = m.price?.estimated == true ? "*" : ""
                        tableRow(cols, ["", "— \(m.name)", m.unit, CalculationEngine.format(m.quantity), unitPrice(m.price, mark: mStar), amount(m.sum, m.price)], font: sans(7.5), color: muted)
                    }
                    for m in w.machines {
                        tableRow(cols, ["", "— техника: \(m.name)", m.unit, CalculationEngine.format(m.quantity), unitPrice(m.price, mark: ""), amount(m.sum, m.price)], font: sans(7.5), color: muted)
                    }
                }
            }
            if !details.detailed && s.materials.typical > 0.5 {
                tableRow(cols, ["", "Материалы по разделу", "", "", "", money(s.materials.typical)], font: sans(8.5), color: ink)
            }
            if !details.detailed && s.machines.typical > 0.5 && s.title != "Техника и доставка" {
                tableRow(cols, ["", "Техника по разделу", "", "", "", money(s.machines.typical)], font: sans(8.5), color: ink)
            }
            tableRow(cols, ["", "Итого по разделу «\(s.title)»", "", "", "", money(s.total)], font: sans(8.5, .bold), color: ink, fill: totalTint)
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
            if last { line(x0, y + 1, labelW + valueW, signal, 0.8); y += 6 }
            text(row.0, x: x0, y: y, w: labelW - 10, attrs(last ? bold(12) : sans(9), ink))
            text(rub(row.1), x: x0 + labelW, y: y, w: valueW, attrs(last ? bold(13) : sans(9, .semibold), ink, .right))
            y += last ? 20 : 15
        }
        y += text("\(RussianAmount.words(totals.total))\(vatWords).", x: x0, y: y, w: labelW + valueW, attrs(sans(8), muted)) + 18

        // Notes.
        // The estimator's assumptions, without the inner kitchen of the AI («агент», «ВОР», «чтение»): the client reads this.
        var notes = details.includeNotes ? r.clientNotes.filter { n in
            !n.trimmed.isEmpty && n.range(of: "(?<![а-яё])(?:агент|вор(?![а-яё]))|чтени", options: [.regularExpression, .caseInsensitive]) == nil
        } : []
        if anyEstimated { notes.append("* — цена экспертной оценки: конкретное предложение со ссылкой на дату расчёта не найдено.") }
        if unpricedCount > 0 { notes.append(unpricedNote) }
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
        rowTint.setFill()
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
    /// `spread` — с «от и до» по каждой строке, как в «Сколько стоит ремонт» (заказчику в КП разброс не нужен).
    func proposal(title: String, city: String, rooms: [(plan: FloorPlan, proposal: DesignProposal?)], spread: Bool = false) -> DocEstimateResult {
        func labor(_ line: Line) -> MoneyRange { spread ? line.laborRange : MoneyRange(exact: line.labor) }
        func stuff(_ line: Line) -> MoneyRange { MoneyRange(exact: line.furniture) + (spread ? line.materialRange : MoneyRange(exact: line.material)) }
        func price(_ total: MoneyRange, _ quantity: Double) -> DocPrice? {
            guard total.typical > 0.005, quantity > 0.0001 else { return nil }
            return DocPrice(low: total.low / quantity, typical: total.typical / quantity, high: total.high / quantity)
        }
        func range(_ x: MoneyRange) -> DocRange { DocRange(low: x.low, typical: x.typical, high: x.high) }
        let verbs: [String: String] = ["Полы": "Устройство покрытия пола", "Стены": "Отделка стен", "Потолок": "Отделка потолка", "Плинтус": "Монтаж плинтуса"]
        var order: [String] = []
        var byGroup: [String: [Line]] = [:]
        for line in lines where line.total > 0.5 {
            let group = line.furniture > 0.5 && line.labor <= 0.5 && line.material <= 0.5 ? "Мебель" : line.group
            if byGroup[group] == nil { order.append(group) }
            byGroup[group, default: []].append(line)
        }
        // По ходу ремонта, как в студии, а не по порядку комнат: иначе сантехника санузла встаёт после плинтуса спальни. Мебель — последним разделом.
        let known = Self.groupOrder.filter { $0 != "Мебель" }
        order = known.filter(order.contains) + order.filter { !known.contains($0) && $0 != "Мебель" } + order.filter { $0 == "Мебель" }
        var sections: [DocSection] = []
        for (sIndex, group) in order.enumerated() {
            let groupLines = byGroup[group] ?? []
            let works = groupLines.reduce(MoneyRange.zero) { $0 + labor($1) }
            let materials = groupLines.reduce(MoneyRange.zero) { $0 + stuff($1) }
            var items: [DocWork] = []
            if group == "Мебель" {
                let resources = groupLines.map { l in
                    DocResource(name: l.room.isEmpty ? l.title : "\(l.title) (\(l.room))", unit: l.unit, quantity: l.quantity,
                                price: price(stuff(l), l.quantity), sum: l.material + l.furniture)
                }
                items.append(DocWork(id: "\(sIndex + 1).1", section: group, name: "Мебель и предметы интерьера — поставка", unit: "компл.", quantity: 1,
                                     price: price(works, 1), materials: resources, laborSum: works.typical, sum: works.typical + materials.typical))
            } else {
                for (wIndex, l) in groupLines.enumerated() {
                    let place = l.room.isEmpty ? "" : " (\(l.room))"
                    let name = verbs[group].map { "\($0)\(place): \(l.title)" } ?? "\(l.title)\(place)"
                    // Материала — сколько купить, вместе с запасом: цена за единицу тогда настоящая, как в магазине.
                    let goods = l.material + l.furniture, need = l.quantity * l.spare
                    let resources = goods > 0.5 ? [DocResource(name: l.title, unit: l.unit, waste: l.spare > 1 ? ((l.spare - 1) * 1000).rounded() / 10 : nil, quantity: need,
                                                               price: price(stuff(l), need), sum: goods)] : []
                    items.append(DocWork(id: "\(sIndex + 1).\(wIndex + 1)", section: group, name: name, unit: l.unit, quantity: l.quantity, basis: l.ownHands > 0 ? StudioEstimate.Line.handsNote : nil,
                                         price: price(labor(l), l.quantity), materials: resources, laborSum: l.labor, sum: l.total, code: l.code))
                }
            }
            sections.append(DocSection(title: group, works: range(works), materials: range(materials), machines: DocRange(), items: items))
        }
        func totals(_ band: KeyPath<DocRange, Double>) -> DocTotals {
            let worksSum = sections.reduce(0) { $0 + $1.works[keyPath: band] }
            let materialsSum = sections.reduce(0) { $0 + $1.materials[keyPath: band] }
            let total = worksSum + materialsSum
            return DocTotals(works: worksSum, materials: materialsSum, machines: 0, delivery: 0, contingency: 0, subtotal: total, vat: 0, total: total)
        }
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
                                 sections: sections, totals: .init(typical: totals(\.typical), low: totals(\.low), high: totals(\.high)),
                                 options: .init(vat: false, vatPct: 22, deliveryPct: 0, contingencyPct: 0, deliveryMode: "lines"),
                                 assumptions: assumptions, priceSource: "guide")
    }
}

extension DocEstimateResult {
    /// Примечания для заказчика.
    var clientNotes: [String] { (assumptions ?? []).filter { !$0.hasPrefix(StudioEstimate.privateNote) } }

    /// Работы сметы комнат обратно строками сметы — для срока; nil — смета не по комнатам.
    var roomsEstimate: StudioEstimate? {
        let works = sections.flatMap { section in section.items.map { (group: section.title, item: $0) } }
        guard works.contains(where: { $0.item.code != nil }) else { return nil }
        return StudioEstimate(lines: works.map { group, item in
            let stage = group == WorkStage.custom.group ? .custom : item.code.flatMap(WorksPriceBook.rate)?.stage
            return StudioEstimate.Line(id: item.id, roomID: StudioEstimate.objectRoomID, room: "", group: group, title: item.name, quantity: item.quantity, unit: item.unit,
                                       material: 0, labor: item.laborSum ?? 0, furniture: 0, code: item.code, stage: stage)
        })
    }
}

extension DocWork {
    /// Человек делает эту работу сам: в сумме только материалы.
    var byHand: Bool { basis == StudioEstimate.Line.handsNote }
}

extension DocEstimateResult {
    /// Смета для мастеров: без работ, которые человек делает сам.
    var forMasters: DocEstimateResult {
        var copy = self
        copy.sections = sections.compactMap { section in
            var section = section
            section.items.removeAll(where: \.byHand)
            return section.items.isEmpty ? nil : section
        }
        return copy
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
