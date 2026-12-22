import Foundation

// MARK: - Траты объекта: «дата · сумма · на что · кому · чек» внутри статей расходов
//
// Раньше у статьи были только две суммы (план и факт): «+» и голос просто прибавляли к факту, и на вопрос «на что ушли
// 480 тысяч» приложение не отвечало. Теперь каждая трата — запись в «Деньгах» объекта (`ObjectMoney.spends`).
// Главной суммой статьи остаётся `actual`: её читают виджет, Siri, выгрузка и соавторы на старой версии. Всё, что в
// `actual` не разложено по записям (внесено до появления списка или на старой версии), показывается строкой «Внесено
// раньше одной суммой» — старые деньги не теряются и не задваиваются.
// Только Foundation: проверяется на Linux (Tests/Money). Действия над объектом — ObjectPurchase+App.swift.

/// Трата: сколько, когда, на что, кому и каким чеком подтверждена.
struct SpendRecord: Codable, Identifiable, Equatable {
    /// Откуда запись.
    enum Source: String, Codable { case manual, receipt, shopping, payment, voice }

    var id: UUID
    /// Статья расходов (`ProjectBudgetItem.id`).
    var itemID: String
    /// Сумма, ₽; возврат — с минусом.
    var amount: Double
    var date: Date
    /// На что: «плитка в ванную».
    var what: String
    /// Кому: магазин или мастер.
    var payee: String
    /// Чек этой траты (`ReceiptRecord.id`).
    var receiptID: UUID?
    /// Платёж по договору (`PaymentStage.id`), частью которого стала трата.
    var stageID: UUID?
    /// Одна покупка, разложенная по нескольким статьям: у её записей общий номер.
    var groupID: UUID?
    var source: Source
    var createdAt: Date

    init(id: UUID = UUID(), itemID: String, amount: Double, date: Date = Date(), what: String = "", payee: String = "",
         receiptID: UUID? = nil, stageID: UUID? = nil, groupID: UUID? = nil, source: Source = .manual, createdAt: Date = Date()) {
        self.id = id
        self.itemID = itemID
        self.amount = amount
        self.date = date
        self.what = what
        self.payee = payee
        self.receiptID = receiptID
        self.stageID = stageID
        self.groupID = groupID
        self.source = source
        self.createdAt = createdAt
    }

    /// Чек, записанный до появления списка трат: в статье он виден такой же строкой.
    init(oldReceipt receipt: ReceiptRecord, itemID: String) {
        self.init(id: receipt.id, itemID: itemID, amount: receipt.total, date: receipt.date ?? receipt.createdAt, payee: receipt.storeName,
                  receiptID: receipt.id, source: .receipt, createdAt: receipt.createdAt)
    }

    // Поле за полем: новая версия добавит поля — старая прочитает то, что знает; одна испорченная трата не роняет список.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        itemID = (try? c.decode(String.self, forKey: .itemID)) ?? ""
        amount = (try? c.decode(Double.self, forKey: .amount)) ?? 0
        date = (try? c.decodeIfPresent(Date.self, forKey: .date)) ?? Date()
        what = (try? c.decodeIfPresent(String.self, forKey: .what)) ?? ""
        payee = (try? c.decodeIfPresent(String.self, forKey: .payee)) ?? ""
        receiptID = (try? c.decodeIfPresent(UUID.self, forKey: .receiptID)) ?? nil
        stageID = (try? c.decodeIfPresent(UUID.self, forKey: .stageID)) ?? nil
        groupID = (try? c.decodeIfPresent(UUID.self, forKey: .groupID)) ?? nil
        source = (try? c.decodeIfPresent(Source.self, forKey: .source)) ?? .manual
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? date
    }

    private enum CodingKeys: String, CodingKey {
        case id, itemID, amount, date, what, payee, receiptID, stageID, groupID, source, createdAt
    }

    /// Номер покупки: общий у разложенной по статьям, свой у одиночной записи.
    var purchaseID: UUID { groupID ?? id }
}

/// Строка списка трат статьи.
struct SpendLine: Identifiable, Equatable {
    enum Origin: Equatable {
        /// Запись списка трат.
        case record
        /// Чек, записанный раньше: его сумма уже в статье, записи ещё нет.
        case oldReceipt
        /// Внесено раньше одной суммой — без даты и «на что».
        case rest
    }

    let id: String
    let origin: Origin
    let record: SpendRecord
}

/// Одна покупка целиком: запись или несколько записей с общим номером.
struct SpendPurchase: Identifiable, Equatable {
    let id: UUID
    let records: [SpendRecord]

    var total: Double { records.reduce(0) { $0 + $1.amount } }
    var date: Date { records.map(\.date).max() ?? Date() }
    var what: String { records.first { !$0.what.isEmpty }?.what ?? "" }
}

/// Счёт по списку трат: строки статьи, остаток «одной суммой», деление по статьям, поиск той же покупки.
enum SpendBook {
    /// Мельче полрубля — округление, а не деньги.
    static let noise = 0.5

    static func rounded(_ value: Double) -> Double { (value * 100).rounded() / 100 }

    /// Траты статьи, новые первыми: записи, чеки прежних версий и в конце — внесённое раньше одной суммой.
    static func lines(itemID: String, actual: Double, money: ObjectMoney) -> [SpendLine] {
        let linked = Set(money.spends.compactMap(\.receiptID))
        var out = money.spends.filter { $0.itemID == itemID }.map { SpendLine(id: $0.id.uuidString, origin: .record, record: $0) }
        out += money.receipts.filter { $0.budgetItemID == itemID && !linked.contains($0.id) }
            .map { SpendLine(id: $0.id.uuidString, origin: .oldReceipt, record: SpendRecord(oldReceipt: $0, itemID: itemID)) }
        out.sort { a, b in a.record.date != b.record.date ? a.record.date > b.record.date : a.record.createdAt > b.record.createdAt }
        let left = rounded(actual - out.reduce(0) { $0 + $1.record.amount })
        if abs(left) >= noise {
            out.append(SpendLine(id: "rest-" + itemID, origin: .rest, record: SpendRecord(itemID: itemID, amount: left, date: .distantPast)))
        }
        return out
    }

    /// Разделить сумму по весам целыми рублями; копейки и остаток — последней доле. Все веса нулевые — поровну.
    static func split(_ total: Double, weights: [Double]) -> [Double] {
        guard !weights.isEmpty else { return [] }
        let clean = weights.map { $0.isFinite && $0 > 0 ? $0 : 0 }
        let sum = clean.reduce(0, +)
        let shares = sum > 0 ? clean.map { $0 / sum } : clean.map { _ in 1 / Double(clean.count) }
        var out = shares.map { (total * $0).rounded(.towardZero) }
        guard let last = shares.lastIndex(where: { $0 > 0 }) else { return out }
        out[last] = rounded(total - out.enumerated().reduce(0) { $1.offset == last ? $0 : $0 + $1.element })
        return out
    }

    /// Покупки из записей, новые первыми.
    static func purchases(_ spends: [SpendRecord]) -> [SpendPurchase] {
        var order: [UUID] = []
        var groups: [UUID: [SpendRecord]] = [:]
        for spend in spends {
            if groups[spend.purchaseID] == nil { order.append(spend.purchaseID) }
            groups[spend.purchaseID, default: []].append(spend)
        }
        return order.map { SpendPurchase(id: $0, records: groups[$0] ?? []) }.sorted { $0.date > $1.date }
    }

    /// Похоже, эту покупку уже записали без чека: рядом по дню и по сумме. Из списка покупок сумма плановая — расходится
    /// сильнее; вписанная руками — почти точная. Чек к такой покупке прикладывают, а не прибавляют второй раз.
    static func twin(total: Double, date: Date, in spends: [SpendRecord], calendar: Calendar = .current) -> SpendPurchase? {
        guard total > 0 else { return nil }
        let candidates = purchases(spends).filter { purchase in
            guard purchase.total > 0, purchase.records.allSatisfy({ $0.receiptID == nil }) else { return false }
            let days = abs(calendar.dateComponents([.day], from: calendar.startOfDay(for: purchase.date), to: calendar.startOfDay(for: date)).day ?? 99)
            let planned = purchase.records.contains { $0.source == .shopping }
            return days <= 3 && abs(purchase.total - total) <= max(20, total * (planned ? 0.35 : 0.03))
        }
        return candidates.min { abs($0.total - total) < abs($1.total - total) }
    }

    /// «Плиточный клей, затирка и ещё 3» — на что ушла покупка из списка.
    static func what(_ names: [String], limit: Int = 2, more: (Int) -> String) -> String {
        let clean = names.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let shown = clean.prefix(limit).joined(separator: ", ")
        return clean.count > limit ? shown + " " + more(clean.count - limit) : shown
    }
}

// MARK: - С чем сравниваем потраченное

/// Слова одни на всё приложение: «Бюджет» — сколько готовы потратить, «Смета» — сколько должно стоить, «Потрачено» —
/// сколько ушло. Полоса сравнивает траты с бюджетом хозяина, а пока он не назван — со сметой.
struct MoneyGauge: Equatable {
    var spent: Double
    /// «Мой бюджет»; 0 — не указан.
    var limit: Double
    /// Смета — сумма планов по статьям; 0 — не посчитана.
    var planned: Double
    /// Сколько по графику платежей должно быть заплачено к сегодняшнему дню; nil — графика с датами нет.
    var schedule: Double? = nil
    /// Сумма договора и сколько по нему уже заплачено.
    var contract: Double = 0
    var paid: Double = 0

    enum Verdict: Equatable {
        /// Ни бюджета, ни сметы: сравнивать не с чем.
        case unknown
        case over(Double)
        /// Смета дороже бюджета — ещё не потратили, но не хватит.
        case estimateOver(Double)
        case ahead
        case fits
    }

    static func cap(limit: Double, planned: Double) -> Double { limit > 0 ? limit : max(0, planned) }

    var cap: Double { Self.cap(limit: limit, planned: planned) }
    var capIsLimit: Bool { limit > 0 }
    var left: Double { cap - spent }
    /// Доля полосы 0…1.
    var share: Double { cap > 0 ? min(max(spent / cap, 0), 1) : 0 }

    /// Где на полосе отметка «к сегодняшнему дню по графику», 0…1.
    var scheduleShare: Double? {
        guard let schedule, schedule > 0, cap > 0 else { return nil }
        return min(schedule / cap, 1)
    }

    /// Тратим быстрее графика. График — это платежи по договору: если материалы в него не входят, сравниваем с графиком
    /// только заплаченное по договору, иначе купленная плитка выглядела бы нарушением графика.
    var isAhead: Bool {
        guard let schedule, schedule > 0 else { return false }
        let whole = cap <= 0 || contract >= cap * 0.75
        return (whole ? spent : paid) > schedule * 1.05
    }

    var verdict: Verdict {
        guard cap > 0 else { return .unknown }
        if spent > cap + SpendBook.noise { return .over(spent - cap) }
        if limit > 0, planned > limit + SpendBook.noise { return .estimateOver(planned - limit) }
        return isAhead ? .ahead : .fits
    }
}

// MARK: - В какую статью записать покупку

/// Статья расходов для покупки — из статей этого объекта: у квартиры электрика идёт в «Электрику», у дома — в «Инженерию».
/// Раньше покупка по электрике в квартире заводила новую «Инженерию», а в «Электрике» так и стояло «0 из …».
enum PurchaseArticle {
    private enum Keys {
        static let delivery = ["доставк", "вывоз", "грузчик", "экскаватор", "манипулятор", "автокран", "разгрузк", "самосвал"]
        static let demolition = ["демонтаж", "снос", "слом"]
        static let ventilation = ["вентиляц", "кондиционер", "сплит", "воздуховод", "вытяжк"]
        static let furniture = ["мебел", "диван", "кроват", "шкаф", "=стол", "столешниц", "=стул", "стулья", "кухн", "холодильник", "духов",
                                "стиральн", "посудомо", "телевизор", "матрас"]
        static let windows = ["=окно", "=окна", "оконн", "стеклопакет", "подоконн", "=отлив", "отливы", "москит", "откос"]
        static let doors = ["двер", "межкомнатн", "наличник"]
    }

    /// Названия статей по смыслу покупки, по порядку предпочтения: квартира, помещение, дом.
    static func candidates(for name: String, stage: ShoppingStage) -> [String] {
        func has(_ keys: [String]) -> Bool { ShoppingClassifier.matches(name, keys) }
        if has(Keys.delivery) { return ["Доставка и вывоз мусора", "Доставка и техника"] }
        if has(Keys.demolition) { return ["Демонтаж", "Подготовка", "Черновые работы"] }
        if has(Keys.ventilation) { return ["Вентиляция и кондиционирование", "Мебель и техника", "Инженерия"] }
        if stage == .electrical { return ["Электрика", "Электрика и слаботочка", "Инженерия"] }
        if stage == .plumbing { return ["Сантехника", "Инженерия"] }
        if has(Keys.windows) {
            return ShoppingClassifier.matches(name, ShoppingClassifier.Keys.walls) ? ["Двери и окна", "Коробка", "Отделка"] : ["Двери и окна", "Отделка"]
        }
        if has(Keys.doors) { return ["Двери и окна", "Отделка"] }
        if ShoppingClassifier.matches(name, ShoppingClassifier.Keys.walls) { return ["Коробка", "Черновые работы"] }
        if ShoppingClassifier.matches(name, ShoppingClassifier.Keys.foundation) { return ["Фундамент", "Черновые работы"] }
        if ShoppingClassifier.matches(name, ShoppingClassifier.Keys.roof) { return ["Кровля", "Черновые работы"] }
        if ShoppingClassifier.matches(name, ShoppingClassifier.Keys.facade) { return ["Фасад", "Отделка"] }
        if has(Keys.furniture) { return ["Мебель и техника", "Вывеска и оборудование", "Отделка"] }
        if stage == .rough { return ["Черновые работы", "Отделка"] }
        return ["Отделка", "Черновые работы"]
    }

    /// Название статьи для покупки. `titles` — статьи объекта по порядку; пусто — первая подходящая по смыслу.
    static func title(for name: String, stage: ShoppingStage? = nil, in titles: [String]) -> String {
        if let own = ownTitle(for: name, in: titles) { return own }
        let wanted = candidates(for: name, stage: stage ?? ShoppingClassifier.stage(for: name))
        let known = Dictionary(titles.map { (ShoppingClassifier.normalized($0), $0) }, uniquingKeysWith: { first, _ in first })
        for title in wanted { if let found = known[ShoppingClassifier.normalized(title)] { return found } }
        return wanted[0]
    }

    /// Готовые статьи всех типов объекта (`ProjectKind.budgetTitles`): для них работают `candidates`, а не совпадение слов —
    /// «коробка распаечная» не «Коробка» дома.
    private static let builtIn: Set<String> = [
        "Подготовка", "Фундамент", "Коробка", "Кровля", "Инженерия", "Фасад", "Отделка", "Доставка и техника", "Демонтаж", "Черновые работы",
        "Электрика", "Сантехника", "Двери и окна", "Мебель и техника", "Доставка и вывоз мусора", "Электрика и слаботочка",
        "Вентиляция и кондиционирование", "Вывеска и оборудование"
    ]

    /// Своя статья названа словом из покупки: «Кухня» — «фасады для кухни», «Плитка» — «плитка в ванную». Слова короче
    /// четырёх букв и общие («работы», «материалы») не считаем.
    private static func ownTitle(for name: String, in titles: [String]) -> String? {
        let common: Set<String> = ["работы", "работа", "материалы", "оплата", "договору", "смета", "смете", "прочее"]
        let words = ShoppingClassifier.normalized(name).split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return titles.first { title in
            guard !builtIn.contains(title) else { return false }
            let stems = ShoppingClassifier.normalized(title).split { !$0.isLetter && !$0.isNumber }.map(String.init)
                .filter { $0.count >= 4 && !common.contains($0) }
                .map { String($0.prefix(max(4, $0.count - ($0.count > 6 ? 2 : 1)))) }
            return stems.contains { stem in words.contains { $0.hasPrefix(stem) } }
        }
    }
}

// MARK: - Совместный доступ: слияние трат и сумм статей

/// Двое записали траты одновременно: раньше у статьи побеждала более поздняя сумма и чужая трата пропадала. Теперь списки
/// складываются по записям, а сумма статьи считается заново: неразложенный остаток плюс все траты.
struct SpendMerge {
    var localSpends: [SpendRecord]
    var remoteSpends: [SpendRecord]
    /// Отметки «когда меняли» у каждой стороны и общие «надгробия» (`ProjectWorkspace.stamps`, `deletedIDs`).
    var localStamps: [String: Date]
    var remoteStamps: [String: Date]
    var deleted: [String: Date]
    /// Приставка ключа траты в отметках: «spend:».
    var prefix: String

    private func key(_ spend: SpendRecord) -> String { prefix + spend.id.uuidString }

    /// Объединённый список: у каждой записи — более поздняя правка, удалённое не возвращается.
    func merged() -> [SpendRecord] {
        var mine: [UUID: SpendRecord] = [:]
        for spend in localSpends { mine[spend.id] = spend }
        var seen = Set<UUID>()
        var out: [SpendRecord] = []
        func alive(_ key: String) -> Bool {
            guard let buried = deleted[key] else { return true }
            return max(localStamps[key] ?? .distantPast, remoteStamps[key] ?? .distantPast) > buried
        }
        for spend in remoteSpends where seen.insert(spend.id).inserted && alive(key(spend)) {
            let k = key(spend)
            if let own = mine[spend.id], (localStamps[k] ?? .distantPast) > (remoteStamps[k] ?? .distantPast) { out.append(own) } else { out.append(spend) }
        }
        for spend in localSpends where seen.insert(spend.id).inserted && alive(key(spend)) { out.append(spend) }
        return out
    }

    /// Сумма статьи без её трат. `includes` — какие траты в эту сумму входили: соавтор на старой версии не хранит список,
    /// но отметку траты видел — значит, сумма статьи у него уже с ней.
    private func rest(_ actual: Double?, itemID: String, spends: [SpendRecord], others: [SpendRecord], stamps: [String: Date]) -> Double? {
        guard let actual else { return nil }
        let own = Set(spends.map(\.id))
        let known = spends + others.filter { !own.contains($0.id) && stamps[key($0)] != nil }
        return SpendBook.rounded(actual - known.filter { $0.itemID == itemID }.reduce(0) { $0 + $1.amount })
    }

    /// Факт статьи после слияния. `localIsNewer` — чья правка статьи позже; nil — отметок нет, берём большую (как раньше).
    func actual(itemID: String, local: Double?, remote: Double?, localIsNewer: Bool?, merged: [SpendRecord]) -> Double {
        let mine = rest(local, itemID: itemID, spends: localSpends, others: remoteSpends, stamps: localStamps)
        let theirs = rest(remote, itemID: itemID, spends: remoteSpends, others: localSpends, stamps: remoteStamps)
        let base: Double
        switch (mine, theirs) {
        case let (l?, r?): base = localIsNewer.map { $0 ? l : r } ?? max(l, r)
        case let (l?, nil): base = l
        case let (nil, r?): base = r
        default: base = 0
        }
        return max(0, SpendBook.rounded(base + merged.filter { $0.itemID == itemID }.reduce(0) { $0 + $1.amount }))
    }

    /// Чеки двух участников. У каждого чека своя отметка; у записанных на старой версии её нет — для них, как раньше, решает
    /// более поздняя правка всего списка (`book`): удалённый там чек не возвращается.
    static func receipts(local: [ReceiptRecord], remote: [ReceiptRecord], localStamps: [String: Date], remoteStamps: [String: Date],
                         deleted: [String: Date], prefix: String, book: String) -> [ReceiptRecord] {
        func stamp(_ stamps: [String: Date], _ id: UUID) -> Date? { stamps[prefix + id.uuidString] }
        let bookLocal = localStamps[book] ?? .distantPast, bookRemote = remoteStamps[book] ?? .distantPast
        func keep(_ id: UUID, winner: Bool) -> Bool {
            let dates = [stamp(localStamps, id), stamp(remoteStamps, id)].compactMap { $0 }
            if let buried = deleted[prefix + id.uuidString] { return (dates.max() ?? .distantPast) > buried }
            return !dates.isEmpty || winner
        }
        var mine: [UUID: ReceiptRecord] = [:]
        for receipt in local { mine[receipt.id] = receipt }
        let theirs = Set(remote.map(\.id))
        var seen = Set<UUID>()
        var out: [ReceiptRecord] = []
        for receipt in remote where seen.insert(receipt.id).inserted {
            guard keep(receipt.id, winner: mine[receipt.id] != nil || bookRemote >= bookLocal) else { continue }
            let l = stamp(localStamps, receipt.id) ?? bookLocal, r = stamp(remoteStamps, receipt.id) ?? bookRemote
            if let own = mine[receipt.id], l > r { out.append(own) } else { out.append(receipt) }
        }
        for receipt in local where !theirs.contains(receipt.id) && seen.insert(receipt.id).inserted {
            if keep(receipt.id, winner: bookLocal >= bookRemote) { out.append(receipt) }
        }
        return out
    }
}
