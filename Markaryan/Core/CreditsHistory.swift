import Foundation

// MARK: - «История кредитов»: на что ушли кредиты, что за них получено, что ещё идёт и где был возврат.
// Только Foundation: разбор ответа сервера (GET /v1/billing/history), статусы, фильтры, дни, итоги и поиск результата на
// устройстве (Tests/CreditsHistory). Экран — Views/CreditsHistoryView.swift.

/// Операция из истории: списание за функцию (с доплатой и возвратами) или пополнение (покупка, подарок, поддержка).
struct CreditOperation: Decodable, Identifiable, Hashable {
    struct Units: Decodable, Hashable {
        var pages: Int?
        var textChars: Int?
        var items: Int?
        var frames: Int?
        var images: Int?
        var resolution: String?
    }

    var id: String
    /// Время списания (ISO 8601, UTC).
    var at: String
    /// spend — списание за функцию, topup — пополнение или возврат покупки.
    var type: String
    /// Вид функции (imageEdit, smeta, walk, helper…) или пополнения (purchase, welcome, trial, monthly, support, dev, revoke, prorate).
    var kind: String
    /// Название от сервера (русское) — запасное, приложение показывает своё по виду.
    var title: String
    /// Списано (списание) или начислено (пополнение; у возврата покупки — со знаком минус).
    var credits: Int
    var refunded: Int
    var net: Int
    /// done, running, failed, refunded, partly_refunded.
    var status: String
    /// Ссылка на результат: ключ задачи приложения («live360:…», «walk:…», «house:…»), номер сметы или задания.
    var ref: String?
    /// Что за кадр: live360, walk, house.
    var subject: String?
    var units: Units?
    /// Оплачено единицами пакета: вид → сколько.
    var pack: [String: Int]?
    /// Бесплатная квота дня.
    var free: Bool?
    /// Помощник одной строкой за день: сколько вопросов.
    var count: Int?
    /// Покупка: товар.
    var product: String?
    /// Что за работа ИИ (`AIWork.rawValue`) — слово с кнопки; nil — сервер старше или работа без своего слова.
    var feature: String? = nil
    /// Для какой комнаты — записано на этом iPhone при запуске (`CreditHistory.marked`), сервер этого не знает.
    var place: AIPlace? = nil

    /// Работа ИИ этой строки: по слову сервера, иначе по ключу задачи и виду (nil — пополнение или незнакомый вид).
    var work: AIWork? {
        guard isSpend else { return nil }
        if let feature, let named = AIWork(rawValue: feature) { return named }
        return AIWork(requestKey: ref) ?? AIWork(requestKey: subject) ?? AIWork(kind: kind)
    }

    var isSpend: Bool { type == "spend" }
    var date: Date { CreditHistory.date(at) ?? .distantPast }
    var state: CreditStatus { CreditStatus(rawValue: status) ?? .done }
    var paidByPack: Bool { !(pack ?? [:]).isEmpty }
    var isFree: Bool { free == true }
}

/// Страница истории.
struct CreditHistoryPage: Decodable {
    struct Month: Decodable, Hashable {
        var from: String?
        var spent: Int
        var returned: Int
        var added: Int?
    }
    var operations: [CreditOperation]
    /// Время последней строки — для следующей страницы (`before`); nil — больше нет.
    var next: String?
    /// Только на первой странице: итоги месяца и баланс.
    var month: Month?
    var balance: Int?
}

enum CreditStatus: String {
    case done, running, failed, refunded
    case partlyRefunded = "partly_refunded"
}

/// Фильтр‑чипы: Все / В работе / Возвраты / Покупки.
enum CreditFilter: String, CaseIterable, Identifiable {
    /// «ИИ» — журнал «Что делал ИИ» (AIActionLog): действия помощника на этом iPhone, без операций с кредитами.
    case all, ai, running, refunds, purchases
    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "Все"
        case .ai: return "ИИ"
        case .running: return "В работе"
        case .refunds: return "Возвраты"
        case .purchases: return "Покупки"
        }
    }

    func matches(_ op: CreditOperation) -> Bool {
        switch self {
        case .all: return true
        case .ai: return false
        case .running: return op.isSpend && op.state == .running
        case .refunds: return op.refunded > 0 || op.state == .failed || op.state == .partlyRefunded || op.state == .refunded
        case .purchases: return !op.isSpend
        }
    }

    /// Показывать ли строки журнала «Что делал ИИ».
    var showsAIActions: Bool { self == .all || self == .ai }
}

/// Строка истории: операция с кредитами (сервер) или действие ИИ (журнал на устройстве).
enum CreditHistoryRow: Identifiable {
    case operation(CreditOperation)
    case action(AIActionEntry)

    var id: String {
        switch self {
        case .operation(let op): return "op-" + op.id
        case .action(let entry): return "ai-" + entry.id.uuidString
        }
    }

    var date: Date {
        switch self {
        case .operation(let op): return op.date
        case .action(let entry): return entry.at
        }
    }
}

/// Куда ведёт «Открыть»: файл рядом по времени, сохранённая смета, комната, список чеков или замечаний — или некуда.
enum CreditResultTarget: Equatable {
    /// Раздел «Моих файлов» (renders, walks, videos, photos) и сколько после списания файл мог появиться.
    case file(section: String, window: TimeInterval)
    case smeta(id: String)
    case helper
    /// Комната: какая — записано на этом iPhone при запуске (`op.place`), нет записи — список комнат.
    case room
    case receipts
    case estimates
    case quotes
    case remarks
    /// Выписка на участок — в «Участке».
    case parcel
    case none
}

/// Кандидат на результат: файл на устройстве.
struct CreditLocalFile: Hashable {
    var id: String
    var section: String
    var date: Date
}

enum CreditHistory {
    // MARK: Даты

    private static let precise: ISO8601DateFormatter = {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return format
    }()
    private static let plain = ISO8601DateFormatter()

    static func date(_ iso: String) -> Date? { precise.date(from: iso) ?? plain.date(from: iso) }

    // MARK: Вид функции: название, значок, цвет плитки

    /// Русский ключ названия (экран переводит `.tr`).
    static func title(_ op: CreditOperation) -> String {
        if !op.isSpend {
            switch op.kind {
            case "purchase": return op.title.isEmpty ? "Покупка" : op.title
            case "welcome": return "Подарок за установку"
            case "trial": return "Пробный период"
            case "monthly": return "Кредиты подписки за месяц"
            case "support": return "Компенсация от поддержки"
            case "dev": return "Подарок разработчикам"
            case "revoke": return "Возврат покупки"
            case "prorate": return "Возврат части подписки"
            default: return op.title
            }
        }
        // Своё название задачи (смета «Квартира на Ленина») — как есть.
        if op.kind == "smeta", !op.title.isEmpty, op.title != "Смета по документам" { return op.title }
        // То же слово, что на кнопке и в списке цен.
        if let work = op.work { return work.title }
        switch op.kind {
        case "chat": return "Вопрос ИИ"
        case "vision": return "Разбор фото"
        case "houseRoof": return "Крыша по фото"
        case "photo3d": return "Предмет в 3D"
        case "enhance": return "Улучшение до 4K"
        case "finish": return "Примерить отделку"
        case "cadExport": return "Файл для программ"
        case "cadTruss": return "Раскрой для цеха"
        default: return op.title.isEmpty ? "Функция ИИ" : op.title
        }
    }

    /// SF Symbol плитки.
    static func symbol(_ op: CreditOperation) -> String {
        if !op.isSpend {
            switch op.kind {
            case "purchase": return op.product?.hasPrefix("pack_") == true ? "shippingbox.fill" : "creditcard.fill"
            case "welcome", "trial", "dev": return "gift.fill"
            case "monthly": return "crown.fill"
            case "support": return "bubble.left.and.bubble.right.fill"
            case "joined": return "person.crop.circle.badge.plus"
            case "moved": return "iphone.gen3"
            default: return "arrow.uturn.backward.circle.fill"
            }
        }
        if let work = op.work { return work.symbol }
        switch op.kind {
        case "vision": return "camera.viewfinder"
        case "houseRoof": return "house.lodge.fill"
        case "photo3d": return "cube.transparent.fill"
        case "enhance": return "wand.and.stars"
        case "finish": return "paintbrush.fill"
        case "cadExport": return "doc.badge.gearshape.fill"
        case "cadTruss": return "scissors"
        default: return "sparkles"
        }
    }

    /// Имя палитры плитки (IconPalette.rawValue: blue, orange, violet, green, pink, teal, amber, slate).
    static func palette(_ op: CreditOperation) -> String {
        if !op.isSpend {
            switch op.kind {
            case "revoke", "prorate": return "slate"
            case "welcome", "trial", "monthly", "dev": return "amber"
            default: return "green"
            }
        }
        switch op.work {
        case .render, .picture, .photoDesign, .facade: return "violet"
        case .smeta, .quoteCheck, .materialPrices, .receipt, .photoCount: return "blue"
        case .roomDesign, .ownMaterial, .similar: return "pink"
        case .question, .photoQuestion, .photo360: return "teal"
        case .walkVideo, .defects, .fixCheck: return "orange"
        case .house360, .houseOutside, .planPhoto, .roomSize, .scanDetails, .parcel, .yardBuild: return "green"
        case nil: break
        }
        switch op.kind {
        case "enhance": return "violet"
        case "finish": return "pink"
        case "chat": return "teal"
        case "photo3d": return "orange"
        case "houseRoof": return "green"
        default: return "slate"
        }
    }

    // MARK: Куда ведёт «Открыть»

    static func target(_ op: CreditOperation) -> CreditResultTarget {
        guard op.isSpend, op.state != .failed else { return .none }
        if op.subject != nil { return .file(section: "walks", window: 20 * 60) }
        switch op.work {
        case .planPhoto, .roomDesign, .scanDetails: return .room
        case .receipt: return .receipts
        case .quoteCheck: return .quotes
        case .materialPrices: return .estimates
        case .defects, .fixCheck: return .remarks
        case .parcel: return .parcel
        case .question, .photoQuestion: return .helper
        // Постройка стоит в живой студии, а не в комнате.
        case .yardBuild: return .none
        default: break
        }
        switch op.kind {
        case "imageEdit", "image": return .file(section: "renders", window: 20 * 60)
        case "walk": return .file(section: "videos", window: 60 * 60)
        case "enhance": return .file(section: "photos", window: 30 * 60)
        case "smeta": return op.ref.map { .smeta(id: $0) } ?? .estimates
        case "chat": return .helper
        case "json": return .room
        default: return .none
        }
    }

    /// Файл, который появился после списания (не раньше чем за минуту до него и не позже окна), — самый близкий по времени.
    /// `taken` — уже отданные другим операциям (два кадра подряд не ведут на один файл).
    static func match(_ op: CreditOperation, in files: [CreditLocalFile], taken: Set<String> = []) -> CreditLocalFile? {
        guard case .file(let section, let window) = target(op) else { return nil }
        let start = op.date
        return files
            .filter { $0.section == section && !taken.contains($0.id) }
            .filter { $0.date.timeIntervalSince(start) >= -60 && $0.date.timeIntervalSince(start) <= window }
            .min { abs($0.date.timeIntervalSince(start)) < abs($1.date.timeIntervalSince(start)) }
    }

    /// Все операции → свой файл каждой (от старых к новым: файл достаётся операции, после которой он появился первым).
    static func matchAll(_ ops: [CreditOperation], files: [CreditLocalFile]) -> [String: CreditLocalFile] {
        var taken = Set<String>(), result: [String: CreditLocalFile] = [:]
        for op in ops.sorted(by: { $0.at < $1.at }) {
            guard let file = match(op, in: files, taken: taken) else { continue }
            taken.insert(file.id)
            result[op.id] = file
        }
        return result
    }

    // MARK: Списки

    /// Следующая страница: без повторов, новые первыми.
    static func merge(_ old: [CreditOperation], _ page: [CreditOperation]) -> [CreditOperation] {
        var seen = Set(old.map(\.id))
        var out = old
        for op in page where !seen.contains(op.id) { seen.insert(op.id); out.append(op) }
        return out.sorted { $0.at > $1.at }
    }

    /// По дням (новые первыми), внутри дня — новые первыми.
    static func byDay(_ ops: [CreditOperation], calendar: Calendar = .current) -> [(day: Date, operations: [CreditOperation])] {
        let groups = Dictionary(grouping: ops) { calendar.startOfDay(for: $0.date) }
        return groups.keys.sorted(by: >).map { day in (day, groups[day]!.sorted { $0.at > $1.at }) }
    }

    /// Операции и действия ИИ по дням, новые сверху. `loadedUntil` — дата самой старой загруженной операции, если сервер
    /// отдал не всё: действия ИИ старше неё ждут, пока догрузятся операции, чтобы не встать не в свой день.
    static func timeline(_ ops: [CreditOperation], actions: [AIActionEntry], filter: CreditFilter, loadedUntil: Date? = nil,
                         calendar: Calendar = .current) -> [(day: Date, rows: [CreditHistoryRow])] {
        var rows = ops.filter { filter.matches($0) }.map(CreditHistoryRow.operation)
        if filter.showsAIActions {
            let cutoff = filter == .ai ? nil : loadedUntil
            rows += actions.filter { cutoff == nil || $0.at >= cutoff! }.map(CreditHistoryRow.action)
        }
        // Время строки разбираем из текста один раз, а не на каждое сравнение.
        let groups = Dictionary(grouping: rows.map { (row: $0, date: $0.date) }) { calendar.startOfDay(for: $0.date) }
        return groups.keys.sorted(by: >).map { day in
            (day, groups[day]!.sorted { $0.date != $1.date ? $0.date > $1.date : $0.row.id < $1.row.id }.map(\.row))
        }
    }

    /// Итоги месяца по загруженным строкам (если сервер не прислал свои): потрачено и возвращено с начала месяца.
    static func monthTotals(_ ops: [CreditOperation], now: Date = Date(), calendar: Calendar = .current) -> (spent: Int, returned: Int) {
        guard let start = calendar.dateInterval(of: .month, for: now)?.start else { return (0, 0) }
        let month = ops.filter { $0.isSpend && $0.date >= start }
        return (month.reduce(0) { $0 + $1.net }, month.reduce(0) { $0 + $1.refunded })
    }

    /// Подписи итогов: «потрачено в декабре», «вернули в декабре» — русские ключи (экран переводит `.tr`).
    /// - Parameter from: начало месяца от сервера (ISO, UTC); nil — текущий месяц.
    static func monthCaptions(from: String? = nil, now: Date = Date()) -> (spent: String, returned: String) {
        // Начало месяца сервер считает по UTC: западнее это ещё прошлый месяц — берём середину.
        let day = from.flatMap(date).map { $0.addingTimeInterval(14 * 86_400) } ?? now
        let month = months[Calendar(identifier: .gregorian).component(.month, from: day) - 1]
        return ("потрачено в " + month, "вернули в " + month)
    }

    private static let months = ["январе", "феврале", "марте", "апреле", "мае", "июне", "июле", "августе", "сентябре", "октябре", "ноябре", "декабре"]

    /// Строки сервера с тем, что записано на этом iPhone при запуске: слово с кнопки (сервер старше его не знает) и комната.
    /// Кадры одной задачи идут ключами «…:a1», «…:a2» — ищем и по началу ключа. Вопросы Нике — строка за целый день: ни комнаты,
    /// ни чужого названия у неё нет.
    static func marked(_ ops: [CreditOperation], launches: [AILaunchEntry]) -> [CreditOperation] {
        guard !launches.isEmpty else { return ops }
        let byKey = Dictionary(launches.map { ($0.key, $0) }, uniquingKeysWith: { _, last in last })
        return ops.map { op in
            guard op.isSpend, op.work != .question, op.kind != "tts", let ref = op.ref, let entry = byKey[ref] ?? launches.last(where: { ref.hasPrefix($0.key + ":") }) else { return op }
            var marked = op
            if marked.feature == nil { marked.feature = entry.work }
            marked.place = entry.place
            return marked
        }
    }

    // MARK: Подпись суммы и статуса

    enum Amount: Equatable {
        /// «−N кредитов».
        case spent(Int)
        /// «+N кредитов».
        case added(Int)
        /// «из пакета» (и, может быть, ещё N кредитов сверх пакета).
        case pack(extra: Int)
        case free(count: Int?)
    }

    static func amount(_ op: CreditOperation) -> Amount {
        if !op.isSpend { return .added(op.credits) }
        if op.paidByPack { return .pack(extra: op.net) }
        if op.isFree && op.credits == 0 { return .free(count: op.count) }
        return .spent(op.credits)
    }

    enum Badge: Equatable {
        case done
        case running
        /// Не завершено — вернули N (0 — вернули единицу пакета или бесплатную попытку).
        case failed(returned: Int)
        case partly(returned: Int)
        /// Готово, вышло дешевле оценки — вернули разницу.
        case cheaper(returned: Int)
        case purchaseRefunded
    }

    static func badge(_ op: CreditOperation) -> Badge {
        switch op.state {
        case .running: return .running
        case .failed: return .failed(returned: op.refunded)
        case .partlyRefunded: return .partly(returned: op.refunded)
        case .refunded: return .purchaseRefunded
        case .done: return op.refunded > 0 ? .cheaper(returned: op.refunded) : .done
        }
    }
}
