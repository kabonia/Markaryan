import Foundation

// MARK: - «Договор с мастером»: кто, что делает, сколько и когда платить, сроки и условия
//
// Хранится в объекте (ObjectWorks.contracts): уходит второму участнику и в копию объекта, правки двух человек сливаются
// по одной записи (WorksSync.swift). Паспортов и телефона мастера в записи НЕТ — они только на этом iPhone
// (ContractPapers, WorkContractFiles.swift). Здесь — сама запись, заполнение из данных объекта и проверки; текст документа —
// WorkContractText.swift, бумага — Views/WorkContractPDF.swift, экраны — Views/WorkContractViews.swift, данные открытого
// объекта — AppStore+Contracts.swift. Только Foundation: проверяется тестами (Tests/WorkContract).

struct WorkContract: Codable, Identifiable, Equatable {
    /// Черновик → отправлен мастеру → подписан.
    enum State: String, Codable, CaseIterable { case draft, sent, signed }

    /// Шаги заполнения по порядку. Остановились на середине — назавтра черновик откроется на том же шаге.
    enum Step: String, Codable, CaseIterable, Identifiable {
        case master, works, money, dates, terms

        var id: String { rawValue }
        var number: Int { (Self.allCases.firstIndex(of: self) ?? 0) + 1 }
        var next: Step? { Self.allCases.dropFirst(number).first }
        var previous: Step? { number > 1 ? Self.allCases[number - 2] : nil }
    }

    /// Сторона договора.
    struct Party: Codable, Equatable {
        /// Кто это по документам.
        enum Kind: String, Codable, CaseIterable { case person, selfEmployed, entrepreneur, company }

        var kind: Kind = .person
        var name = ""
        /// ИНН — по желанию.
        var taxID = ""

        init(kind: Kind = .person, name: String = "", taxID: String = "") { self.kind = kind; self.name = name; self.taxID = taxID }
    }

    /// Работа по договору.
    struct Work: Codable, Identifiable, Equatable {
        var id = UUID()
        var title: String
        /// Где: «Санузел, кухня».
        var place = ""
        var quantity: Double?
        var unit = ""
        /// Этап ремонта или раздел сметы (русский ключ) — по ним делятся платежи «по этапам».
        var stage = ""
        /// Цена, о которой договорились за эту работу; nil — только в общей сумме.
        var price: Double?
        /// Сколько работа и материалы стоят по смете, ₽: отсюда цена договора, пока её не вписали сами. В документ не идут.
        var labor: Double = 0
        var material: Double = 0
        /// Строка сметы, графика или предложения; пусто — вписали сами.
        var source = ""

        init(id: UUID = UUID(), title: String, place: String = "", quantity: Double? = nil, unit: String = "", stage: String = "",
             price: Double? = nil, labor: Double = 0, material: Double = 0, source: String = "") {
            self.id = id; self.title = title; self.place = place; self.quantity = quantity; self.unit = unit; self.stage = stage
            self.price = price; self.labor = labor; self.material = material; self.source = source
        }
    }

    /// Платёж: доля цены. Номера те же, что у этапов раздела «Платежи», — по ним договор и раздел узнают друг друга.
    struct Payment: Codable, Identifiable, Equatable {
        var id = UUID()
        var title: String
        /// Когда платить: «до начала работ».
        var condition = ""
        var percent: Double
        var due: Date?
        /// Деньги вперёд, до работ.
        var isUpfront: Bool {
            let text = (title + " " + condition).lowercased()
            return ["аванс", "предоплат", "до начала"].contains { text.contains($0) }
        }

        init(id: UUID = UUID(), title: String, condition: String = "", percent: Double, due: Date? = nil) {
            self.id = id; self.title = title; self.condition = condition; self.percent = percent; self.due = due
        }
    }

    /// Чьи материалы: покупает хозяин · входят в цену · покупает мастер, хозяин платит по чекам.
    enum Materials: String, Codable, CaseIterable { case owner, included, receipts }
    /// Кто вывозит мусор.
    enum Waste: String, Codable, CaseIterable { case master, owner }
    /// Как поделены платежи; `existing` — как в разделе «Платежи», `own` — поправили сами.
    enum Plan: String, Codable, CaseIterable { case existing, thirds, stages, after, own }
    /// Откуда список работ.
    enum Origin: String, Codable, CaseIterable, Identifiable {
        case offer, documents, rooms, schedule, own
        var id: String { rawValue }
    }
    /// Откуда сумма и даты; пока не `own`, они пересчитываются сами.
    enum Basis: String, Codable { case works, offer, payments, schedule, own }

    /// Подписанная бумага: один PDF из фото или файла. Сам файл — только на том iPhone, где его приложили.
    struct SignedCopy: Codable, Equatable {
        var id = UUID()
        var pages = 1
        var addedAt = Date()
        var file: String { id.uuidString + ".pdf" }

        init(id: UUID = UUID(), pages: Int, addedAt: Date = Date()) { self.id = id; self.pages = pages; self.addedAt = addedAt }
    }

    var id = UUID()
    var number = 1
    /// День договора — в шапке документа.
    var date = Date()
    var createdAt = Date()
    var state: State = .draft
    /// Когда состояние поменяли: при слиянии двух телефонов побеждает более позднее.
    var stateAt = Date()
    var sentAt: Date?
    var signedAt: Date?
    /// На каком шаге остановились; nil — документ собран.
    var step: Step? = .master

    /// Заказчик — хозяин.
    var owner = Party()
    var ownerPhone = ""
    /// Подрядчик — мастер.
    var master = Party()
    /// Участник команды объекта; nil — вписали имя и в команду не добавляли.
    var masterID: UUID?
    var address = ""
    /// Город для шапки: «г. Москва».
    var city = ""

    var works: [Work] = []
    var worksFrom: Origin = .own
    /// Список работ меняли сами: выбор другого мастера его уже не пересоберёт.
    var worksTouched = false

    /// Цена договора, ₽ — целыми рублями.
    var price: Double = 0
    var priceFrom: Basis = .works
    /// Показать в документе цену каждой работы.
    var showsPrices = false
    var plan: Plan = .thirds
    var payments: [Payment] = []
    /// Платежи, которые уже поставлены в раздел «Платежи».
    var posted: [UUID] = []

    var start: Date?
    var finish: Date?
    var datesFrom: Basis = .works

    var materials: Materials = .owner
    var waste: Waste = .master
    var warrantyMonths = 24
    /// За сколько дней мастер исправляет замечания.
    var fixDays = 7
    /// Неустойка за день просрочки, % цены; 0 — без неустойки.
    var penaltyPercent = 0.5
    /// Предел неустойки, % цены.
    var penaltyCap = 10.0
    /// «Ещё договорились» — своими словами.
    var extra = ""

    var signedCopy: SignedCopy?

    /// Уже после подписи договорились о новом сроке: в самом документе прежний, следим по этому.
    var extended: Date?
    /// Сколько решили удержать за опоздание, ₽.
    var held: Double?

    init(number: Int = 1, date: Date = Date()) {
        self.number = number; self.date = date; createdAt = date; stateAt = date
    }
}

// MARK: - Чтение без потерь

private struct ContractKept<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

private extension KeyedDecodingContainer {
    /// Нет поля, испорчено или незнакомое значение из новой версии — запасное.
    func field<T: Decodable>(_ key: Key, _ fallback: T) -> T { ((try? decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback }
    func maybe<T: Decodable>(_ key: Key) -> T? { (try? decodeIfPresent(T.self, forKey: key)) ?? nil }
    /// Список поштучно: испорченная строка — пропуск.
    func rows<T: Decodable>(_ key: Key) -> [T] {
        ((try? decodeIfPresent([ContractKept<T>].self, forKey: key)) ?? nil)?.compactMap(\.value) ?? []
    }
}

extension WorkContract {
    private enum CodingKeys: String, CodingKey {
        case id, number, date, createdAt, state, stateAt, sentAt, signedAt, step
        case owner, ownerPhone, master, masterID, address, city
        case works, worksFrom, worksTouched, price, priceFrom, showsPrices, plan, payments, posted
        case start, finish, datesFrom, materials, waste, warrantyMonths, fixDays, penaltyPercent, penaltyCap, extra, signedCopy, extended, held
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let day: Date = c.field(.date, Date())
        self.init(number: c.field(.number, 1), date: day)
        id = c.field(.id, UUID())
        createdAt = c.field(.createdAt, day)
        state = c.field(.state, .draft)
        stateAt = c.field(.stateAt, createdAt)
        sentAt = c.maybe(.sentAt)
        signedAt = c.maybe(.signedAt)
        step = c.maybe(.step)
        owner = c.field(.owner, Party())
        ownerPhone = c.field(.ownerPhone, "")
        master = c.field(.master, Party())
        masterID = c.maybe(.masterID)
        address = c.field(.address, "")
        city = c.field(.city, "")
        works = c.rows(.works)
        worksFrom = c.field(.worksFrom, .own)
        worksTouched = c.field(.worksTouched, false)
        price = c.field(.price, 0)
        priceFrom = c.field(.priceFrom, .own)
        showsPrices = c.field(.showsPrices, false)
        plan = c.field(.plan, .own)
        payments = c.rows(.payments)
        posted = c.field(.posted, [])
        start = c.maybe(.start)
        finish = c.maybe(.finish)
        datesFrom = c.field(.datesFrom, .own)
        materials = c.field(.materials, .owner)
        waste = c.field(.waste, .master)
        warrantyMonths = c.field(.warrantyMonths, 24)
        fixDays = c.field(.fixDays, 7)
        penaltyPercent = c.field(.penaltyPercent, 0.5)
        penaltyCap = c.field(.penaltyCap, 10)
        extra = c.field(.extra, "")
        signedCopy = c.maybe(.signedCopy)
        extended = c.maybe(.extended)
        held = c.maybe(.held)
    }
}

extension WorkContract.Party {
    private enum CodingKeys: String, CodingKey { case kind, name, taxID }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(kind: c.field(.kind, .person), name: c.field(.name, ""), taxID: c.field(.taxID, ""))
    }
}

extension WorkContract.Work {
    private enum CodingKeys: String, CodingKey { case id, title, place, quantity, unit, stage, price, labor, material, source }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: c.field(.id, UUID()), title: try c.decode(String.self, forKey: .title), place: c.field(.place, ""), quantity: c.maybe(.quantity),
                  unit: c.field(.unit, ""), stage: c.field(.stage, ""), price: c.maybe(.price), labor: c.field(.labor, 0),
                  material: c.field(.material, 0), source: c.field(.source, ""))
    }
}

extension WorkContract.Payment {
    private enum CodingKeys: String, CodingKey { case id, title, condition, percent, due }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: c.field(.id, UUID()), title: c.field(.title, ""), condition: c.field(.condition, ""), percent: try c.decode(Double.self, forKey: .percent), due: c.maybe(.due))
    }
}

extension WorkContract.SignedCopy {
    private enum CodingKeys: String, CodingKey { case id, pages, addedAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(UUID.self, forKey: .id), pages: c.field(.pages, 1), addedAt: c.field(.addedAt, Date()))
    }
}

// MARK: - Черновик → отправлен → подписан

extension WorkContract {
    var isSigned: Bool { state == .signed }

    /// Файл ушёл мастеру. Подписанный отправляют ещё раз — он остаётся подписанным.
    mutating func markSent(at now: Date = Date()) {
        sentAt = now
        // Отправили — значит, собран: дальше открывается документ, а не шаг, на котором когда-то остановились.
        step = nil
        guard state != .signed else { return }
        state = .sent
        stateAt = now
    }

    /// Подписали на бумаге. `copy` nil — копию приложат позже.
    mutating func markSigned(on day: Date, copy: SignedCopy?, now: Date = Date()) {
        state = .signed
        stateAt = now
        signedAt = day
        step = nil
        if let copy { signedCopy = copy }
    }

    /// Отметили по ошибке: договор снова можно править. Копию убирают отдельно.
    mutating func unmarkSigned(at now: Date = Date()) {
        guard state == .signed else { return }
        state = sentAt == nil ? .draft : .sent
        stateAt = now
        signedAt = nil
    }

    /// После правки: у мастера на руках прежний текст — отправленный договор снова черновик.
    mutating func noteEdit(from old: WorkContract, at now: Date = Date()) {
        guard state == .sent, old.state == .sent, !sameText(as: old) else { return }
        state = .draft
        stateAt = now
    }

    /// Черновик заполнили неделю назад, а отправляют сегодня — в шапке сегодняшний день. У отправленного и подписанного
    /// день уже не меняется: он стоит в файле, который у мастера.
    mutating func freshenDate(_ now: Date = Date(), calendar: Calendar = .current) {
        guard state == .draft, !calendar.isDate(date, inSameDayAs: now) else { return }
        date = now
    }

    /// Черновик, который уже отправляли: мастеру нужен новый файл.
    var needsResending: Bool { state == .draft && sentAt != nil }

    /// Тот же документ: служебное (состояние, шаг, откуда взялись числа, поставлены ли платежи) не считается.
    func sameText(as other: WorkContract) -> Bool {
        func bare(_ contract: WorkContract) -> WorkContract {
            var c = contract
            c.createdAt = .distantPast; c.state = .draft; c.stateAt = .distantPast; c.sentAt = nil; c.signedAt = nil; c.step = nil
            c.masterID = nil; c.worksFrom = .own; c.worksTouched = false; c.priceFrom = .own; c.plan = .own; c.posted = []; c.datesFrom = .own
            c.signedCopy = nil; c.extended = nil; c.held = nil
            for index in c.works.indices { c.works[index].labor = 0; c.works[index].material = 0; c.works[index].stage = ""; c.works[index].source = "" }
            return c
        }
        return bare(self) == bare(other)
    }

    /// «Сделать копию»: те же условия, новый номер и день; отметок, подписей и связи с «Платежами» у копии нет.
    func copy(number: Int, now: Date = Date()) -> WorkContract {
        var out = self
        out.id = UUID()
        out.number = number
        out.date = now
        out.createdAt = now
        out.state = .draft
        out.stateAt = now
        out.sentAt = nil
        out.signedAt = nil
        out.posted = []
        out.signedCopy = nil
        out.extended = nil
        out.held = nil
        for index in out.works.indices { out.works[index].id = UUID() }
        for index in out.payments.indices { out.payments[index].id = UUID() }
        return out
    }
}

// MARK: - Цена и платежи

extension WorkContract {
    /// Сколько стоит работа: цена, о которой договорились, иначе — по смете; с материалами, если они входят в цену.
    static func cost(_ work: Work, materials: Materials) -> Double {
        if let price = work.price, price > 0 { return price }
        return work.labor + (materials == .included ? work.material : 0)
    }

    static func sum(_ works: [Work], materials: Materials) -> Double { works.reduce(0) { $0 + cost($1, materials: materials) } }

    /// Работы, о цене которых не знает ни смета, ни вы: в сумму по смете они не вошли.
    var unpriced: [Work] { works.filter { Self.cost($0, materials: materials) <= 0 } }

    /// Круглая сумма для договора: 412 380 → 412 000, 18 640 → 18 500, 4 320 → 4 300.
    static func roundSum(_ value: Double) -> Double {
        guard value > 0, value.isFinite else { return 0 }
        let step: Double = value >= 100_000 ? 1000 : (value >= 10_000 ? 500 : 100)
        let rounded = (value / step).rounded() * step
        return max(step, rounded)
    }

    /// Работы или материалы поменялись: сумма по смете — следом. Свою, из предложения и из «Платежей» не трогаем.
    mutating func recount() {
        guard priceFrom == .works else { return }
        // Мастер назвал цену каждой работы — складываем как есть, оценку по смете округляем.
        let hasPrices = !works.isEmpty && works.allSatisfy { ($0.price ?? 0) > 0 }
        let total = Self.sum(works, materials: materials)
        price = hasPrices ? total.rounded() : Self.roundSum(total)
    }

    /// Список работ поменяли: следом — сумма по смете и платежи «по этапам».
    mutating func worksChanged() {
        // Из предложения мастера убрали работу — сумма теперь по его же ценам строк.
        if priceFrom == .offer, worksTouched, !works.isEmpty, works.allSatisfy({ ($0.price ?? 0) > 0 }) { priceFrom = .works }
        recount()
        if plan == .stages { apply(.stages) }
    }

    /// Отметить работу из списка или снять её. Порядок — как в списке (`order` — номера его строк), свои работы — в конце.
    mutating func setWork(_ option: ContractOption, on: Bool, order: [String]) { setWorks([option], on: on, order: order) }

    mutating func setWorks(_ options: [ContractOption], on: Bool, order: [String]) {
        worksTouched = true
        let keys = Set(options.map(\.key)), present = Set(works.map(\.source))
        if on {
            let place = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
            let own = works.filter { $0.source.isEmpty }
            let listed = works.filter { !$0.source.isEmpty } + options.filter { !present.contains($0.key) }.map(\.work)
            works = listed.sorted { place[$0.source] ?? order.count < place[$1.source] ?? order.count } + own
        } else {
            works.removeAll { keys.contains($0.source) }
        }
        worksChanged()
    }

    /// Записать работу: своя новая — в конец, поправленная — на место.
    mutating func keepWork(_ work: Work) {
        worksTouched = true
        if let index = works.firstIndex(where: { $0.id == work.id }) { works[index] = work } else { works.append(work) }
        worksChanged()
    }

    mutating func removeWork(_ id: UUID) {
        worksTouched = true
        works.removeAll { $0.id == id }
        worksChanged()
    }

    /// Сколько выбранные работы стоят по смете; nil — сметы на них нет.
    var estimate: Double? {
        let total = works.reduce(0) { $0 + $1.labor + (materials == .included ? $1.material : 0) }
        return total >= 1 ? total : nil
    }

    /// Суммы платежей, ₽: последний забирает остаток — платежи сходятся с ценой. Цена целая — и платежи без копеек.
    static func amounts(_ payments: [Payment], price: Double) -> [Double] {
        guard !payments.isEmpty else { return [] }
        let unit: Double = price == price.rounded() ? 1 : 100
        func whole(_ value: Double) -> Double { (value * unit).rounded() / unit }
        var out = payments.map { whole(price * $0.percent / 100) }
        let others = out.dropLast().reduce(0, +)
        if isComplete(payments) { out[out.count - 1] = whole(price - others) }
        return out
    }

    var amounts: [Double] { Self.amounts(payments, price: price) }

    /// Доли в сумме — 100 %.
    static func isComplete(_ payments: [Payment]) -> Bool {
        let total = payments.reduce(0.0) { $0 + $1.percent }
        return !payments.isEmpty && abs(total - 100) < 0.05
    }

    /// Поправили сумму платежа: доля считается сама, последний платёж забирает остаток — сойдётся всегда.
    mutating func setAmount(_ amount: Double, of id: UUID) {
        guard price > 0, let index = payments.firstIndex(where: { $0.id == id }), index < payments.count - 1 else { return }
        payments[index].percent = max(0, amount) / price * 100
        plan = .own
        balance()
    }

    private mutating func balance() {
        guard !payments.isEmpty else { return }
        let others = payments.dropLast().reduce(0.0) { $0 + $1.percent }
        payments[payments.count - 1].percent = 100 - others
    }

    /// Ещё один платёж — перед последним, половиной от него.
    mutating func addPayment(title: String, condition: String) {
        plan = .own
        guard let last = payments.last else { payments = [Payment(title: title, condition: condition, percent: 100, due: finish)]; return }
        let half = max(0, (last.percent / 2).rounded())
        payments.insert(Payment(title: title, condition: condition, percent: half), at: payments.count - 1)
        balance()
    }

    /// Убрать платёж: его доля уходит последнему. Единственный не убирается.
    mutating func removePayment(_ id: UUID) {
        guard payments.count > 1 else { return }
        payments.removeAll { $0.id == id }
        plan = .own
        balance()
    }

    /// Разделить цену заново. Номера платежей по порядку остаются — раздел «Платежи» узнаёт в них свои.
    mutating func apply(_ plan: Plan, existing: [Payment] = []) {
        self.plan = plan
        guard plan != .own else { return }
        var next = plan == .existing ? existing : Self.planned(plan, works: works, materials: materials)
        if plan != .existing { for index in next.indices where index < payments.count { next[index].id = payments[index].id } }
        payments = next
        redate()
    }

    /// Простые варианты платежей: 30 / 40 / 30, по этапам, после работы.
    static func planned(_ plan: Plan, works: [Work], materials: Materials = .owner) -> [Payment] {
        switch plan {
        case .thirds:
            return [Payment(title: "Аванс", condition: "до начала работ", percent: 30),
                    Payment(title: "Половина работ", condition: "когда половина работ принята по акту", percent: 40),
                    Payment(title: "После приёмки", condition: "после итогового акта", percent: 30)]
        case .stages:
            let groups = stageGroups(works, materials: materials)
            let shares = Self.shares(of: 60, weights: groups.map(\.weight))
            return [Payment(title: "Аванс", condition: "до начала работ", percent: 20)]
                + zip(groups, shares).map { Payment(title: $0.title, condition: "когда эти работы приняты по акту", percent: $1) }
                + [Payment(title: "После приёмки", condition: "после итогового акта", percent: 20)]
        case .after:
            return [Payment(title: "После приёмки", condition: "после итогового акта", percent: 100)]
        case .existing, .own:
            return []
        }
    }

    /// Этапы работ для платежей: не больше трёх, соседние мелкие — вместе. Этап не назван — каждая работа сама по себе.
    private static func stageGroups(_ works: [Work], materials: Materials) -> [(title: String, weight: Double)] {
        var order: [String] = [], weights: [String: Double] = [:]
        for work in works {
            let name = work.stage.isEmpty ? work.title : work.stage
            if weights[name] == nil { order.append(name) }
            weights[name, default: 0] += cost(work, materials: materials)
        }
        guard !order.isEmpty else { return [("Работы сделаны", 1)] }
        let total = weights.values.reduce(0, +)
        // Нет цен — этапы считаем равными.
        func weight(_ name: String) -> Double { total > 0 ? weights[name] ?? 0 : 1 }
        let limit = min(3, order.count), target = (total > 0 ? total : Double(order.count)) / Double(limit)
        var groups: [(names: [String], weight: Double)] = []
        for (index, name) in order.enumerated() {
            let left = order.count - index, part = weight(name)
            // К соседу — если так его доля ближе к равной; на последнюю группу приходится всё, что осталось.
            if var last = groups.last, left + groups.count > limit, groups.count == limit || abs(last.weight + part - target) <= abs(last.weight - target) {
                last.names.append(name)
                last.weight += part
                groups[groups.count - 1] = last
            } else {
                groups.append(([name], part))
            }
        }
        return groups.map { group in
            // Один этап — русским ключом, как в «Платежах»; составное название — уже на языке приложения.
            let names = group.names
            if names.count == 1 { return (names[0], group.weight) }
            let first = names[0].trNumbers
            if names.count == 2 { return ([first, names[1].trNumbers].joined(separator: ", "), group.weight) }
            let rest = String(format: "и ещё %lld".tr, names.count - 1)
            return ([first, rest].joined(separator: " "), group.weight)
        }
    }

    /// `total` целыми процентами по весам: остаток — самым большим дробным частям, каждому — не меньше 5 %.
    static func shares(of total: Int, weights: [Double]) -> [Double] {
        guard !weights.isEmpty else { return [] }
        let sum = weights.reduce(0, +), all = Double(total), equal = all / Double(weights.count)
        let raw = weights.map { weight -> Double in sum > 0 ? all * weight / sum : equal }
        var out = raw.map { max(5, Int($0)) }
        let tails = raw.map { value -> Double in value - value.rounded(.down) }
        let order = raw.indices.sorted { tails[$0] > tails[$1] }
        var rest = total - out.reduce(0, +), turn = 0
        while rest > 0 { out[order[turn % order.count]] += 1; rest -= 1; turn += 1 }
        while rest < 0, let top = out.indices.max(by: { out[$0] < out[$1] }), out[top] > 1 { out[top] -= 1; rest += 1 }
        return out.map(Double.init)
    }

    /// Даты платежей по срокам работ: первый — к началу, последний — к концу, остальные — между ними поровну.
    /// Свои даты и даты из «Платежей» остаются.
    mutating func redate(calendar: Calendar = .current) {
        guard plan != .own, plan != .existing, let start, let finish, !payments.isEmpty else { return }
        let days = max(0, calendar.dateComponents([.day], from: start, to: finish).day ?? 0)
        for index in payments.indices {
            let part = payments.count == 1 ? 1 : Double(index) / Double(payments.count - 1)
            payments[index].due = calendar.date(byAdding: .day, value: Int((Double(days) * part).rounded()), to: start)
        }
    }

    /// Передвинули срок: платежи, стоявшие ровно на начале и конце, едут вместе с ним, остальные свои даты — на месте.
    mutating func setDates(start: Date?, finish: Date?, calendar: Calendar = .current) {
        let before = (self.start, self.finish)
        self.start = start
        self.finish = finish
        if plan != .own && plan != .existing { redate(calendar: calendar); return }
        func same(_ a: Date?, _ b: Date?) -> Bool { a.flatMap { a in b.map { calendar.isDate(a, inSameDayAs: $0) } } ?? false }
        for index in payments.indices {
            if same(payments[index].due, before.0), let start { payments[index].due = start }
            else if same(payments[index].due, before.1), let finish { payments[index].due = finish }
        }
    }

    // MARK: Цена каждой работы

    /// Можно ли показать цену каждой работы: известно, как делить общую.
    var canShowPrices: Bool { !works.isEmpty && unpriced.isEmpty }

    /// Цена каждой работы в документе, ₽ — в сумме ровно цена договора. nil — цены по работам не показываем.
    var workPrices: [Double]? {
        guard showsPrices, canShowPrices, price > 0 else { return nil }
        let own = works.map { $0.price ?? 0 }
        if own.allSatisfy({ $0 > 0 }), abs(own.reduce(0, +) - price) < 0.5 { return own }
        // Договорились не о той сумме, что по смете: делим её так же, как стоят работы.
        let weights = works.map { Self.cost($0, materials: materials) }
        let sum = weights.reduce(0, +)
        // Ровными сотнями (у небольших сумм — рублями); остаток — у самой дорогой работы.
        let step: Double = price >= 100_000 ? 100 : 1
        var out = weights.map { weight -> Double in
            let share = price * weight / sum
            return max(step, (share / step).rounded() * step)
        }
        if let top = out.indices.max(by: { out[$0] < out[$1] }) { out[top] += price - out.reduce(0, +) }
        return out
    }

    // MARK: Неустойка

    /// Сколько стоит день просрочки и предел, ₽.
    var penaltyPerDay: Double { (price * penaltyPercent / 100).rounded() }
    var penaltyLimit: Double { (price * penaltyCap / 100).rounded() }
}

// MARK: - Чего не хватает

extension WorkContract {
    /// Почему с этого шага дальше нельзя — готовой фразой; nil — всё есть.
    func problem(in step: Step, money: (Double) -> String) -> String? {
        switch step {
        case .master:
            return master.name.filter(\.isLetter).count >= 2 ? nil : "Выберите мастера или впишите его имя".tr
        case .works:
            return works.contains { !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ? nil : "Отметьте хотя бы одну работу или впишите свою".tr
        case .money:
            guard price > 0 else { return "Укажите сумму договора".tr }
            guard !payments.isEmpty else { return "Выберите, как платить".tr }
            let amounts = amounts, rest = price - amounts.reduce(0, +)
            if let last = payments.last, last.percent < 0 { return String(format: "Платежи больше суммы договора на %@".tr, money(-last.percent * price / 100)) }
            if rest > 1 { return String(format: "Осталось распределить %@".tr, money(rest)) }
            if rest < -1 { return String(format: "Платежи больше суммы договора на %@".tr, money(-rest)) }
            if let empty = zip(payments, amounts).first(where: { $0.1 < 1 }) { return String(format: "Укажите сумму платежа «%@»".tr, empty.0.title.tr) }
            return nil
        case .dates:
            guard let start, let finish else { return "Укажите начало и окончание работ".tr }
            return Calendar.current.startOfDay(for: finish) < Calendar.current.startOfDay(for: start) ? "Окончание раньше начала — проверьте даты".tr : nil
        case .terms:
            return nil
        }
    }

    /// Первый шаг, где чего‑то не хватает; nil — документ можно отправлять.
    func missing(money: (Double) -> String) -> (step: Step, text: String)? {
        for step in Step.allCases {
            if let text = problem(in: step, money: money) { return (step, text) }
        }
        return nil
    }

    /// Пустые места документа: в нём останутся линейки, их можно вписать и от руки.
    enum Gap: String, CaseIterable { case ownerName, ownerPhone, masterPhone, address }

    func gaps(masterPhone: String) -> [Gap] {
        func empty(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return Gap.allCases.filter { gap in
            switch gap {
            case .ownerName: return empty(owner.name)
            case .ownerPhone: return empty(ownerPhone)
            case .masterPhone: return empty(masterPhone)
            case .address: return empty(address)
            }
        }
    }
}

// MARK: - Заполнение из данных объекта

/// Работа, которую можно взять в договор: строка сметы, графика или предложения мастера.
struct ContractOption: Identifiable, Equatable {
    /// Номер строки у источника: по нему видно, что работа уже в договоре.
    var key: String
    var title: String
    var place = ""
    var quantity: Double?
    var unit = ""
    /// Русский ключ этапа или раздел сметы.
    var stage = ""
    var price: Double?
    var labor: Double = 0
    var material: Double = 0
    /// Входит в смету объекта, как она посчитана; false — обычно забывают: предложим без галочки.
    var counted = true
    /// Специальность (`Trade.rawValue`): плиточнику отмечаются его работы.
    var trade = ""
    /// Из графика: кто делает и когда.
    var assigneeID: UUID?
    var start: Date?
    var end: Date?

    var id: String { key }

    var work: WorkContract.Work {
        WorkContract.Work(title: title, place: place, quantity: quantity, unit: unit, stage: stage, price: price, labor: labor, material: material, source: key)
    }

    /// Одна и та же работа в разных комнатах — одной строкой: объём складывается, места — через запятую.
    /// `rooms` — сколько комнат в объекте: работа во всех — «Все комнаты».
    static func merged(_ rows: [ContractOption], rooms: Int) -> [ContractOption] {
        var order: [String] = [], groups: [String: [ContractOption]] = [:]
        for row in rows {
            let key = [row.stage, row.title, row.unit].joined(separator: "|")
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(row)
        }
        return order.compactMap { key in
            guard let list = groups[key], var out = list.first else { return nil }
            out.key = key
            out.quantity = list.contains { $0.quantity == nil } ? nil : list.reduce(0) { $0 + ($1.quantity ?? 0) }
            out.labor = list.reduce(0) { $0 + $1.labor }
            out.material = list.reduce(0) { $0 + $1.material }
            out.counted = list.contains(where: \.counted)
            var places: [String] = []
            for name in list.map(\.place) where !name.isEmpty && !places.contains(name) { places.append(name) }
            out.place = places.count > 2 && places.count >= rooms ? "Все комнаты".tr : places.joined(separator: ", ")
            return out
        }
    }

    /// Что отметить сразу: по графику — работы этого мастера; знаем специальность — его работы; иначе — всё, что в смете.
    static func suggested(_ options: [ContractOption], member: UUID?, trades: Set<String>) -> [ContractOption] {
        if let member {
            let own = options.filter { $0.assigneeID == member }
            if !own.isEmpty { return own }
        }
        let known = trades.isEmpty ? [] : options.filter { trades.contains($0.trade) }
        let pool = known.isEmpty ? options : known
        let counted = pool.filter(\.counted)
        return counted.isEmpty ? pool : counted
    }
}

/// Предложение мастера, которое выбрали в «Сравнить цены мастеров».
struct ContractOffer: Equatable {
    var name = ""
    /// Фирма или ИП, если мастер их назвал: договор — с ними.
    var company = ""
    var phone = ""
    var total: Double = 0
    var days: Int?
    var warrantyMonths: Int?
    /// Строки с его ценами.
    var works: [ContractOption] = []

    /// Кто сторона договора по этому предложению.
    var party: WorkContract.Party {
        guard !company.isEmpty else { return .init(name: name) }
        let first = company.split(separator: " ").first.map { $0.lowercased() } ?? ""
        return .init(kind: first == "ип" || first == "индивидуальный" ? .entrepreneur : .company, name: company)
    }
}

/// С кем договор: участник команды, контакт или вписанный человек.
struct ContractMaster: Equatable {
    /// Участник команды объекта.
    var id: UUID?
    var name = ""
    /// Специальности (`Trade.rawValue`).
    var trades: Set<String> = []
}

/// Что объект уже знает для договора.
struct ContractSources: Equatable {
    var address = ""
    var city = ""
    var owner = WorkContract.Party()
    var ownerPhone = ""
    var options: [WorkContract.Origin: [ContractOption]] = [:]
    var offer: ContractOffer?
    /// Этапы раздела «Платежи», которые не относятся к другим договорам, и их сумма.
    var payments: [WorkContract.Payment] = []
    var paymentsTotal: Double = 0
    /// Эти этапы назначены мастеру; false — получателя не написали: это деньги за весь ремонт.
    var paymentsAreHis = false
    /// Для срока без графика: день одного мастера, ₽, и сколько людей.
    var dayRate: Double = 5_500
    var crew = 2

    /// Откуда брать работы: где они есть, по порядку важности.
    var origins: [WorkContract.Origin] { WorkContract.Origin.allCases.filter { !(options[$0] ?? []).isEmpty } }
}

extension WorkContract {
    /// Новый договор — уже заполненный разумным. Мастер выбран (`master`) — сразу с его работами, ценой и сроками.
    static func draft(number: Int, master: ContractMaster?, from sources: ContractSources, now: Date = Date(), calendar: Calendar = .current,
                      dayOff: (Date) -> Bool = WorkContract.weekend) -> WorkContract {
        var out = WorkContract(number: number, date: now)
        out.address = sources.address
        out.city = sources.city
        out.owner = sources.owner
        out.ownerPhone = sources.ownerPhone
        if let offer = sources.offer { out.warrantyMonths = offer.warrantyMonths.map { max(1, $0) } ?? out.warrantyMonths }
        if let master {
            out.master.name = master.name
            out.masterID = master.id
            out.fill(for: master, from: sources, now: now, calendar: calendar, dayOff: dayOff)
        }
        return out
    }

    static func weekend(_ day: Date) -> Bool { Calendar.current.isDateInWeekend(day) }

    /// Работы, цена, платежи и сроки для выбранного мастера. То, что человек уже поправил сам, остаётся.
    mutating func fill(for master: ContractMaster, from sources: ContractSources, now: Date = Date(), calendar: Calendar = .current,
                       dayOff: (Date) -> Bool = WorkContract.weekend) {
        if !worksTouched {
            // Сначала то, что поручено этому мастеру в графике, иначе — главная смета объекта.
            let assigned = master.id.map { id in (sources.options[.schedule] ?? []).contains { $0.assigneeID == id } } ?? false
            let origin = sources.offer != nil && sources.options[.offer] != nil ? Origin.offer : (assigned ? .schedule : sources.origins.first ?? .own)
            take(origin, from: sources, master: master)
        }
        if let offer = sources.offer, offer.total > 0, priceFrom == .works {
            price = offer.total.rounded()
            priceFrom = .offer
        } else if !sources.payments.isEmpty, sources.paymentsTotal > 0, priceFrom == .works, plan != .own, ownsPayments(sources) {
            price = sources.paymentsTotal
            priceFrom = .payments
            apply(.existing, existing: sources.payments)
        } else {
            recount()
        }
        if datesFrom != .own { suggestDates(from: sources, master: master, now: now, calendar: calendar, dayOff: dayOff) }
        if payments.isEmpty { suggestPlan(calendar: calendar) } else if plan == .stages { apply(.stages) }
    }

    /// Работа на день‑два — платить частями незачем.
    private mutating func suggestPlan(calendar: Calendar) {
        let days = start.flatMap { start in finish.map { calendar.dateComponents([.day], from: start, to: $0).day ?? 0 } } ?? 30
        apply((price > 0 && price <= 30_000) || days <= 2 ? .after : .thirds)
    }

    /// «Платежи» — про этот договор: назначены мастеру, или он делает всё, что есть в смете. Плиточнику весь ремонт не платят.
    func ownsPayments(_ sources: ContractSources) -> Bool {
        sources.paymentsAreHis || (sources.options[worksFrom] ?? []).filter(\.counted).allSatisfy { option in works.contains { $0.source == option.key } }
    }

    /// Цена — по смете этих работ. Общие «Платежи» остаются за всем ремонтом: у договора будут свои.
    mutating func takeEstimate(from sources: ContractSources, calendar: Calendar = .current) {
        if plan == .existing, !ownsPayments(sources) { (payments, plan) = ([], .thirds) }
        priceFrom = .works
        recount()
        if payments.isEmpty { suggestPlan(calendar: calendar) }
    }

    /// Мастера сменили: то, что подставили под прежнего сами, подберётся заново; поправленное руками остаётся.
    mutating func forgetMaster() {
        if !worksTouched {
            works = []
            worksFrom = .own
        }
        if priceFrom != .own {
            price = 0
            priceFrom = .works
        }
        if plan == .existing {
            payments = []
            plan = .thirds
        }
        if datesFrom != .own {
            start = nil
            finish = nil
            datesFrom = .works
        }
    }

    /// Взять работы из этого источника: отмечаются те, что подходят мастеру.
    mutating func take(_ origin: Origin, from sources: ContractSources, master: ContractMaster) {
        worksFrom = origin
        let own = works.filter { $0.source.isEmpty }
        works = ContractOption.suggested(sources.options[origin] ?? [], member: master.id, trades: master.trades).map(\.work) + own
        worksChanged()
    }

    /// Сроки: по графику (его работы или этапы этих работ), по предложению мастера, а без них — по стоимости работ.
    mutating func suggestDates(from sources: ContractSources, master: ContractMaster, now: Date = Date(), calendar: Calendar = .current,
                               dayOff: (Date) -> Bool = WorkContract.weekend) {
        let today = calendar.startOfDay(for: now)
        let plan = sources.options[.schedule] ?? []
        let mine = plan.filter { $0.assigneeID != nil && $0.assigneeID == master.id }
        let taken = Set(works.map(\.source)), stages = Set(works.map(\.stage).filter { !$0.isEmpty })
        let chosen = plan.filter { taken.contains($0.key) }
        let related = !mine.isEmpty ? mine : (!chosen.isEmpty ? chosen : plan.filter { stages.contains($0.stage) || stages.contains($0.title) })
        if let first = related.compactMap(\.start).min(), let last = related.compactMap(\.end).max(), calendar.startOfDay(for: last) >= today {
            // Часть работ графика уже идёт: договор — с сегодняшнего дня.
            setDates(start: max(calendar.startOfDay(for: first), today), finish: calendar.startOfDay(for: last), calendar: calendar)
            datesFrom = .schedule
            return
        }
        let begin = Self.firstMonday(after: today, calendar: calendar, dayOff: dayOff)
        if let days = sources.offer?.days, days > 0 {
            setDates(start: begin, finish: calendar.date(byAdding: .day, value: days - 1, to: begin), calendar: calendar)
            datesFrom = .offer
            return
        }
        let labor = works.reduce(0) { $0 + $1.labor }
        let cost = labor > 0 ? labor : (materials == .included ? price / 2 : price)
        let days = Self.workdays(cost, crew: sources.crew, dayRate: sources.dayRate)
        setDates(start: begin, finish: Self.finish(from: begin, workdays: days, calendar: calendar, dayOff: dayOff), calendar: calendar)
        datesFrom = .works
    }

    /// Сколько рабочих дней займут работы такой стоимости; суммы нет — две недели.
    static func workdays(_ cost: Double, crew: Int, dayRate: Double) -> Int {
        guard cost > 0, dayRate > 0 else { return 10 }
        return min(250, max(1, Int((cost / (dayRate * Double(max(1, crew)))).rounded(.up))))
    }

    /// Начать с ближайшего понедельника, до которого есть хотя бы два дня на сборы; понедельник нерабочий — со следующего рабочего дня.
    static func firstMonday(after day: Date, calendar: Calendar = .current, dayOff: (Date) -> Bool = WorkContract.weekend) -> Date {
        var date = calendar.date(byAdding: .day, value: 2, to: calendar.startOfDay(for: day)) ?? day
        for _ in 0..<7 where calendar.component(.weekday, from: date) != 2 { date = calendar.date(byAdding: .day, value: 1, to: date) ?? date }
        for _ in 0..<30 where dayOff(date) { date = calendar.date(byAdding: .day, value: 1, to: date) ?? date }
        return date
    }

    /// Последний из `workdays` рабочих дней, считая первый.
    static func finish(from start: Date, workdays: Int, calendar: Calendar = .current, dayOff: (Date) -> Bool = WorkContract.weekend) -> Date {
        var date = start, left = max(1, workdays) - 1
        // Год вперёд — с запасом: у «всегда выходной» цикл не должен крутиться вечно.
        for _ in 0..<730 where left > 0 {
            date = calendar.date(byAdding: .day, value: 1, to: date) ?? date
            if !dayOff(date) { left -= 1 }
        }
        return date
    }

    /// Рабочих дней между началом и окончанием, включая оба.
    func workdays(calendar: Calendar = .current, dayOff: (Date) -> Bool = WorkContract.weekend) -> Int {
        guard let start, let finish else { return 0 }
        var date = calendar.startOfDay(for: start), count = 0
        let last = calendar.startOfDay(for: finish)
        for _ in 0..<1500 where date <= last {
            if !dayOff(date) { count += 1 }
            date = calendar.date(byAdding: .day, value: 1, to: date) ?? last.addingTimeInterval(1)
        }
        return count
    }
}

// MARK: - Образец

extension WorkContract {
    /// Заполненный договор с вымышленными людьми: показать, что получится, пока своего ещё нет.
    static func sample(now: Date = Date(), calendar: Calendar = .current, dayOff: (Date) -> Bool = WorkContract.weekend) -> WorkContract {
        var out = WorkContract(number: 1, date: now)
        out.owner = Party(name: "Иванова Елена Сергеевна".tr)
        out.ownerPhone = "+7 900 000-00-01"
        out.master = Party(kind: .selfEmployed, name: "Петров Олег Николаевич".tr)
        out.address = "ул. Лесная, д. 5, кв. 12".tr
        let bath = "Санузел".tr, kitchen = "Кухня".tr, all = "Все комнаты".tr
        out.works = [
            Work(title: "Демонтаж плитки", place: bath, quantity: 24.6, unit: "м²", stage: "Демонтаж", labor: 11_100),
            Work(title: "Гипсовая штукатурка по маякам до 20 мм", place: all, quantity: 96.4, unit: "м²", stage: "Черновые работы", labor: 91_600),
            Work(title: "Полусухая стяжка до 60 мм", place: all, quantity: 54.2, unit: "м²", stage: "Черновые работы", labor: 51_500),
            Work(title: "Электроточка под ключ", place: all, quantity: 47, unit: "точка", stage: "Электрика", labor: 103_400),
            Work(title: "Вывод воды или канализации", place: bath + ", " + kitchen, quantity: 15, unit: "точка", stage: "Сантехника", labor: 30_000),
            Work(title: "Плитка на стены", place: bath, quantity: 21.4, unit: "м²", stage: "Отделка", labor: 51_400),
            Work(title: "Покраска стен в 2 слоя", place: all, quantity: 88.9, unit: "м²", stage: "Отделка", labor: 40_000),
        ]
        out.worksFrom = .rooms
        out.recount()
        let start = firstMonday(after: now, calendar: calendar, dayOff: dayOff)
        out.setDates(start: start, finish: finish(from: start, workdays: 31, calendar: calendar, dayOff: dayOff), calendar: calendar)
        out.apply(.stages)
        out.showsPrices = true
        out.step = nil
        return out
    }
}

// MARK: - Связь с разделом «Платежи»

/// Строка раздела «Платежи», как её видит договор.
struct ContractPayRow: Equatable {
    var id: UUID
    var title: String
    var condition: String
    var amount: Double
    var due: Date?
    var isPaid = false
}

enum ContractPayments {
    /// Каким станет раздел: чужие платежи на месте, платежи договора — как в договоре, лишние неоплаченные уходят.
    /// Оплаченное не пропадает, даже если такого платежа в договоре больше нет.
    static func rows(current: [ContractPayRow], contract: WorkContract) -> [ContractPayRow] {
        let next = zip(contract.payments, contract.amounts).map { payment, amount in
            ContractPayRow(id: payment.id, title: payment.title, condition: payment.condition, amount: amount, due: payment.due,
                           isPaid: current.first { $0.id == payment.id }?.isPaid ?? false)
        }
        let own = Set(contract.posted).union(contract.payments.map(\.id))
        let place = current.firstIndex { own.contains($0.id) }
        var out = current.filter { !own.contains($0.id) }
        let kept = current.filter { row in own.contains(row.id) && row.isPaid && !next.contains { $0.id == row.id } }
        // На прежнем месте: сколько чужих стояло раньше первого своего.
        let before = place.map { index in current.prefix(index).filter { !own.contains($0.id) }.count } ?? out.count
        out.insert(contentsOf: kept + next, at: before)
        return out
    }

    /// Доли строк от общей суммы — раздел хранит проценты. Сумма этапа из процента получается та же, до копейки.
    static func percents(_ rows: [ContractPayRow]) -> (total: Double, shares: [Double]) {
        let total = (rows.reduce(0) { $0 + $1.amount } * 100).rounded() / 100
        return (total, rows.map { total > 0 ? $0.amount / total * 100 : 0 })
    }

    enum Match: Equatable {
        /// Платежей договора в разделе нет.
        case none
        /// Стоят, но суммы, даты или названия другие.
        case differs
        case same
    }

    static func match(_ contract: WorkContract, current: [ContractPayRow], calendar: Calendar = .current) -> Match {
        let own = Set(contract.posted).union(contract.payments.map(\.id))
        let here = current.filter { own.contains($0.id) }
        guard !here.isEmpty else { return .none }
        func day(_ date: Date?) -> Date? { date.map { calendar.startOfDay(for: $0) } }
        let wanted = Array(zip(contract.payments, contract.amounts))
        let same = here.count == wanted.count && zip(here, wanted).allSatisfy { row, want in
            row.id == want.0.id && abs(row.amount - want.1) < 1 && day(row.due) == day(want.0.due) && row.title == want.0.title
        }
        return same ? .same : .differs
    }

    /// Платежи договора — такими, какие они сейчас в разделе (их поправили там). nil — в разделе их нет.
    static func taken(by contract: WorkContract, from current: [ContractPayRow]) -> (price: Double, payments: [WorkContract.Payment])? {
        let own = Set(contract.posted).union(contract.payments.map(\.id))
        return payments(current.filter { own.contains($0.id) })
    }

    /// Этапы раздела — платежами договора: доли считаются от их суммы.
    static func payments(_ rows: [ContractPayRow]) -> (price: Double, payments: [WorkContract.Payment])? {
        let split = percents(rows)
        guard !rows.isEmpty, split.total > 0 else { return nil }
        return (split.total, zip(rows, split.shares).map { row, share in
            WorkContract.Payment(id: row.id, title: row.title, condition: row.condition, percent: share, due: row.due)
        })
    }
}

// MARK: - Из проверенной сметы мастера

/// Смета мастера и то, что в ней забыли, — для договора.
struct ContractQuote: Equatable {
    struct Line: Equatable {
        var title: String
        var isWork: Bool
        var quantity: Double
        var unit: String
        /// ₽ за строку; у скидки — с минусом.
        var sum: Double
    }
    /// Кто прислал; пусто — не знаем.
    var contractor = ""
    var lines: [Line] = []
    /// Сколько написано в смете внизу, ₽.
    var total = 0.0
    /// Забытые работы: название и примерная цена; nil — цену договорятся сами.
    var forgotten: [(title: String, sum: Double?)] = []

    static func == (a: ContractQuote, b: ContractQuote) -> Bool {
        a.contractor == b.contractor && a.lines == b.lines && a.total == b.total && a.forgotten.map(\.title) == b.forgotten.map(\.title) && a.forgotten.map(\.sum) == b.forgotten.map(\.sum)
    }

    /// По этому номеру строка договора узнаёт, что её уже внесли.
    static func key(_ title: String) -> String { "forgotten-" + title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
}

extension WorkContract {
    /// Работы и цена — из сметы мастера, материалы в ней — значит, входят в цену. Забытое дописывает `add`.
    mutating func take(_ quote: ContractQuote) {
        master.name = quote.contractor
        let hasGoods = quote.lines.contains { !$0.isWork && $0.sum > 0 }, hasDiscount = quote.lines.contains { $0.sum < 0 }
        materials = hasGoods ? .included : .owner
        // Скидка и материалы по работам не раскладываются: тогда цена общая, а не по строкам.
        let isWhole = hasGoods || hasDiscount
        works = quote.lines.filter { $0.isWork && $0.sum > 0 }.map {
            Work(title: $0.title, quantity: $0.quantity > 0 ? $0.quantity : nil, unit: $0.unit, price: isWhole ? nil : $0.sum.rounded(), labor: $0.sum.rounded())
        }
        worksFrom = .own
        worksTouched = true
        priceFrom = isWhole ? .own : .works
        if isWhole { price = quote.total.rounded() }
        worksChanged()
    }

    /// Дописать забытые работы; уже внесённые второй раз не встают. Сумма: по работам — вырастет сама, из сметы мастера целиком
    /// (`grows`) — добавим; ту, о которой договорились сами, не трогаем.
    mutating func add(_ forgotten: [(title: String, sum: Double?)], grows: Bool = false) {
        let priced = !works.isEmpty && works.allSatisfy { ($0.price ?? 0) > 0 }
        for item in forgotten {
            let key = ContractQuote.key(item.title), sum = (item.sum ?? 0).rounded()
            guard !works.contains(where: { $0.source == key }) else { continue }
            if grows, priceFrom == .own { price += sum }
            keepWork(Work(title: item.title, price: priced && sum > 0 ? sum : nil, labor: sum, source: key))
        }
    }
}

// MARK: - Договоры объекта

extension ObjectWorks {
    /// Черновик, в который дописывают забытое: с этим мастером, иначе — самый свежий, где мастера ещё не выбрали.
    func draft(for contractor: String) -> WorkContract? {
        let name = contractor.trimmingCharacters(in: .whitespacesAndNewlines)
        let drafts = contracts.filter { $0.state == .draft }.sorted { $0.createdAt > $1.createdAt }
        if !name.isEmpty, let own = drafts.first(where: { $0.master.name.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(name) == .orderedSame }) { return own }
        return drafts.first { $0.master.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (name.isEmpty || $0.works.isEmpty) }
    }

    var nextContractNumber: Int { (contracts.map(\.number).max() ?? 0) + 1 }

    func contract(_ id: UUID) -> WorkContract? { contracts.first { $0.id == id } }

    /// Договор с этим мастером — свежий первым; для карточки человека в «Команде».
    func contracts(with member: UUID) -> [WorkContract] {
        contracts.filter { $0.masterID == member }.sorted { $0.createdAt > $1.createdAt }
    }

    /// Записать договор: новый — в конец. Отправленный после правки снова черновик.
    mutating func keepContract(_ contract: WorkContract, now: Date = Date()) {
        guard let index = contracts.firstIndex(where: { $0.id == contract.id }) else { contracts.append(contract); return }
        var next = contract
        next.noteEdit(from: contracts[index], at: now)
        contracts[index] = next
    }
}

// MARK: - Срок по договору: подошёл, а работа не готова

extension WorkContract {
    /// Срок, о котором договорились последним.
    var deadline: Date? { extended ?? finish }

    /// Как дела со сроком подписанного договора.
    struct Watch: Equatable {
        /// Дней до срока; меньше нуля — срок вышел.
        var left: Int
        /// Сколько готово, 0…1; nil — работ этого мастера в графике нет, спросим человека.
        var progress: Double?
        /// Неустойка на сегодня по договору, ₽: только за полные дни после срока и не больше предела.
        var penalty: Double
        /// Неустойка дошла до предела — больше не растёт.
        var capped: Bool
        var isOver: Bool { left < 0 }
    }

    /// Работы этого мастера в графике: по ним видно, сколько готово.
    func scheduled(in works: ObjectWorks) -> [WorkItem] {
        let name = master.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return works.schedule.filter { item in
            guard item.kind == .work else { return false }
            if let masterID, let other = item.assigneeID { return masterID == other }
            return !name.isEmpty && item.assignee.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == name
        }
    }

    /// nil — следить не за чем: не подписан, срока нет, всё сделано или до срока ещё далеко (больше `ahead` дней).
    func watch(_ works: ObjectWorks, now: Date = Date(), ahead: Int = 3, calendar: Calendar = .current) -> Watch? {
        guard state == .signed, let deadline else { return nil }
        let left = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: deadline)).day ?? 0
        guard left <= ahead else { return nil }
        let own = scheduled(in: works)
        if !own.isEmpty, own.allSatisfy({ $0.status == .done || works.handover($0.id)?.waits == true }) { return nil }
        let share = own.isEmpty ? nil : own.reduce(0) { $0 + ($1.status == .done ? 1 : min(max($1.progress, 0), 1)) } / Double(own.count)
        let raw = Double(max(0, -left)) * penaltyPerDay, limit = penaltyLimit
        let capped = limit > 0 && raw >= limit
        return Watch(left: left, progress: share, penalty: capped ? limit : raw, capped: capped)
    }

    /// Продлить: новый срок считается от сегодняшнего дня, если прежний уже вышел.
    mutating func extend(by days: Int, now: Date = Date(), calendar: Calendar = .current) {
        guard let deadline else { return }
        let from = max(calendar.startOfDay(for: deadline), calendar.startOfDay(for: now))
        extended = calendar.date(byAdding: .day, value: days, to: from)
        held = nil
    }
}
