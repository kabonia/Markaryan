import Foundation

// MARK: - «Деньги» объекта: список трат и чеки с фото и данными QR (сумма, дата, ФН, ФД, ФП).
// Хранится в объекте (ProjectWorkspace.money): уходит соавторам и в резервную копию. Только Foundation.
// Счёт по списку — ObjectPurchase.swift, правки — MoneyLedger.swift, для экранов — MoneyLedger+App.swift.

struct ObjectMoney: Codable, Equatable {
    var receipts: [ReceiptRecord] = []
    /// Список трат: дата, сумма, на что, кому и чек.
    var spends: [SpendRecord] = []

    init(receipts: [ReceiptRecord] = [], spends: [SpendRecord] = []) {
        self.receipts = receipts
        self.spends = spends
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Поштучно: одна испорченная запись не уносит весь список.
        receipts = ((try? c.decodeIfPresent([Tolerant<ReceiptRecord>].self, forKey: .receipts)) ?? nil)?.compactMap(\.value) ?? []
        spends = ((try? c.decodeIfPresent([Tolerant<SpendRecord>].self, forKey: .spends)) ?? nil)?.compactMap(\.value) ?? []
    }

    private enum CodingKeys: String, CodingKey { case receipts, spends }

    var isEmpty: Bool { receipts.isEmpty && spends.isEmpty }

    /// Сколько всего на чеках (возвраты — с минусом): число на плитке «Чеки».
    var receiptsTotal: Double { receipts.reduce(0) { $0 + $1.total } }

    /// Такой чек (ФН, ФД и ФП те же) уже есть: второй раз его не записываем.
    func duplicate(of qr: FiscalQR) -> ReceiptRecord? {
        guard !qr.fd.isEmpty else { return nil }
        return receipts.first { $0.fn == qr.fn && $0.fd == qr.fd && $0.fp == qr.fp }
    }
}

/// Запись списка, которая может не прочитаться: остальные остаются.
private struct Tolerant<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}

/// Трата: сколько, когда, на что, кому и каким чеком подтверждена.
struct SpendRecord: Codable, Identifiable, Equatable {
    /// Откуда запись.
    enum Source: String, Codable { case manual, receipt, shopping, payment, voice }

    var id: UUID
    /// Статья расходов (`ProjectBudgetItem.id`).
    var itemID: String
    /// Сумма, ₽; возврат — с минусом.
    var amount: Double
    /// nil — дата неизвестна (внесено раньше одной суммой).
    var date: Date?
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
    /// Сколько из суммы взято из внесённого раньше: эти деньги в статье уже были, второй раз их не прибавляем. Двое могут
    /// разобрать одну старую сумму одновременно — итог всё равно сойдётся (SpendMerge).
    var carried: Double
    /// Кто заплатил: имя; пусто — «вы». По нему — «Кто сколько внёс».
    var payer = ""

    init(id: UUID = UUID(), itemID: String, amount: Double, date: Date? = Date(), what: String = "", payee: String = "",
         receiptID: UUID? = nil, stageID: UUID? = nil, groupID: UUID? = nil, source: Source = .manual, createdAt: Date = Date(),
         carried: Double = 0) {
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
        self.carried = carried
    }

    /// Чек, записанный до появления списка трат: в статье он виден такой же строкой, а его сумма в ней уже есть.
    init(oldReceipt receipt: ReceiptRecord, itemID: String) {
        self.init(id: receipt.id, itemID: itemID, amount: receipt.total, date: receipt.date ?? receipt.createdAt, what: receipt.what,
                  payee: receipt.storeName, receiptID: receipt.id, source: .receipt, createdAt: receipt.createdAt, carried: receipt.total)
    }

    // Поле за полем: новая версия добавит поля — эта прочитает то, что знает, и не потеряет запись.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        itemID = (try? c.decode(String.self, forKey: .itemID)) ?? ""
        amount = (try? c.decode(Double.self, forKey: .amount)) ?? 0
        date = (try? c.decodeIfPresent(Date.self, forKey: .date)) ?? nil
        what = (try? c.decodeIfPresent(String.self, forKey: .what)) ?? ""
        payee = (try? c.decodeIfPresent(String.self, forKey: .payee)) ?? ""
        receiptID = (try? c.decodeIfPresent(UUID.self, forKey: .receiptID)) ?? nil
        stageID = (try? c.decodeIfPresent(UUID.self, forKey: .stageID)) ?? nil
        groupID = (try? c.decodeIfPresent(UUID.self, forKey: .groupID)) ?? nil
        source = (try? c.decodeIfPresent(Source.self, forKey: .source)) ?? .manual
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? date ?? Date()
        carried = (try? c.decodeIfPresent(Double.self, forKey: .carried)) ?? 0
        payer = (try? c.decodeIfPresent(String.self, forKey: .payer)) ?? ""
    }

    private enum CodingKeys: String, CodingKey {
        case id, itemID, amount, date, what, payee, receiptID, stageID, groupID, source, createdAt, carried, payer
    }

    /// Номер покупки: общий у разложенной по статьям, свой у одиночной записи.
    var purchaseID: UUID { groupID ?? id }
}

/// Строка чека: что, сколько и на какую сумму. Есть, когда чек прочитал ИИ: в QR‑коде товаров нет.
struct ReceiptItem: Codable, Equatable {
    var name: String
    var sum: Double
    /// nil — количество не разобрали: почём одна штука, не узнать.
    var count: Double?
    /// «шт», «кг», «м» — как напечатано; пусто — не сказано.
    var unit: String
    /// Для какой комнаты куплено; nil — на весь объект или не сказано.
    var roomID: UUID?

    init(name: String, sum: Double, count: Double? = nil, unit: String = "", roomID: UUID? = nil) {
        self.name = name
        self.sum = sum
        self.count = count
        self.unit = unit
        self.roomID = roomID
    }

    /// Читает и свой файл, и ответ ИИ: числа могут прийти текстом, лишнее не мешает.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func number(_ key: CodingKeys) -> Double? {
            let value = (try? c.decode(Double.self, forKey: key))
                ?? (try? c.decode(String.self, forKey: key)).flatMap { Double($0.replacingOccurrences(of: ",", with: ".").filter { $0.isNumber || $0 == "." || $0 == "-" }) }
            return value.flatMap { $0.isFinite && abs($0) < SpendBook.limit ? $0 : nil }
        }
        name = ((try? c.decode(String.self, forKey: .name)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        sum = number(.sum) ?? 0
        count = number(.count).flatMap { $0 > 0 ? $0 : nil }
        unit = ((try? c.decode(String.self, forKey: .unit)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        roomID = (try? c.decodeIfPresent(UUID.self, forKey: .roomID)) ?? nil
    }

    private enum CodingKeys: String, CodingKey { case name, sum, count, unit, roomID }

    /// Похоже на покупку для себя: еда, напитки, бытовое. Только подсказка — в ремонт или нет, отмечает человек.
    var looksPersonal: Bool {
        let words = name.lowercased().replacingOccurrences(of: "ё", with: "е").split { !$0.isLetter }.map(String.init)
        // «Затирка шоколад», «краска молочная» — это цвета.
        guard !words.contains(where: { word in Self.building.contains { word.hasPrefix($0) } }) else { return false }
        return words.contains { word in Self.personal.contains(word) || Self.personalStems.contains { word.hasPrefix($0) } }
    }
    private static let personal: Set<String> = ["чай", "сок", "хлеб", "сыр", "пиво", "кофе", "торт", "мыло", "квас"]
    private static let building = ["затирк", "краск", "эмал", "колер", "плитк", "ламинат", "керам", "обои", "герметик", "грунт", "клей", "лак", "панел", "паркет", "плинтус", "смес"]
    private static let personalStems = ["шоколад", "конфет", "печень", "молок", "йогурт", "чипс", "сигарет", "энергетик", "жевательн", "морожен", "колбас", "бутерброд", "сэндвич",
                                        "лимонад", "минеральн", "шампун", "сникерс", "батончик", "зубн"]

    /// Сколько из чека не идёт в ремонт.
    static func skippedSum(_ items: [ReceiptItem], _ skipped: Set<Int>) -> Double { skipped.filter(items.indices.contains).reduce(0) { $0 + items[$1].sum } }

    /// Почём одна.
    var each: Double? { count.flatMap { $0 > 0 && sum > 0 ? sum / $0 : nil } }
}

/// Что ИИ прочитал на фото чека: всё, кроме суммы, может не прочитаться.
struct ReceiptReading: Decodable, Equatable {
    var store: String
    var date: Date?
    var total: Double
    var items: [ReceiptItem]
    /// Статья, которую предлагает ИИ, — подсказка: выбирает человек.
    var category: String?
    /// Остальные чеки того же снимка: их разложили на столе и сняли один раз.
    var more: [ReceiptReading] = []
    /// На сколько рублей итог больше своих строк (меньше — с минусом); nil — сошлось или сверять нечего.
    var mismatch: Double?
    /// Номера покупок, которые второе чтение увидело иначе.
    var differs: [Int] = []

    /// Прочитано на самом iPhone.
    init(total: Double, store: String = "", date: Date? = nil, items: [ReceiptItem] = [], category: String? = nil) {
        self.total = total; self.store = store; self.date = date; self.items = items; self.category = category
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String { ((try? c.decode(String.self, forKey: key)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        total = (try? c.decode(Double.self, forKey: .total)) ?? Double(text(.total).replacingOccurrences(of: ",", with: ".").filter { $0.isNumber || $0 == "." }) ?? 0
        store = text(.store)
        date = Self.day(text(.date))
        let read = ((try? c.decodeIfPresent([Tolerant<ReceiptItem>].self, forKey: .items)) ?? nil)?.map(\.value) ?? []
        // Строки без названия выброшены: номера `differs` — по строкам ответа.
        let kept = read.indices.filter { read[$0]?.name.isEmpty == false }
        items = kept.compactMap { read[$0] }
        mismatch = (try? c.decode(Double.self, forKey: .mismatch)).flatMap { abs($0) >= 1 ? $0 : nil }
        differs = ((try? c.decode([Int].self, forKey: .differs)) ?? []).compactMap { kept.firstIndex(of: $0) }
        category = text(.category).isEmpty ? nil : text(.category)
        more = ((try? c.decodeIfPresent([Tolerant<ReceiptReading>].self, forKey: .more)) ?? nil)?.compactMap(\.value).filter(\.isReadable) ?? []
    }

    private enum CodingKeys: String, CodingKey { case store, date, total, items, category, more, mismatch, differs }

    /// Итог нашли: без него записывать нечего.
    var isReadable: Bool { total.isFinite && total > 0 && total < SpendBook.limit }

    /// «ДД.ММ.ГГГГ» с чека; будущее и старше десяти лет — опечатка чтения, а не дата.
    static func day(_ text: String, now: Date = Date()) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.isLenient = false
        formatter.dateFormat = "dd.MM.yyyy"
        guard let date = formatter.date(from: String(text.trimmingCharacters(in: .whitespaces).prefix(10))), date <= now,
              date > now.addingTimeInterval(-10 * 365 * 86_400) else { return nil }
        return date
    }
}

/// Чек объекта: фото, сумма, когда, где и что куплено, фискальные данные из QR и в какую статью ушёл.
struct ReceiptRecord: Codable, Identifiable, Equatable {
    var id = UUID()
    /// Фото чека — id фото объекта (ProjectPhoto).
    var photoID: UUID?
    /// Сумма чека, ₽; возврат — с минусом.
    var total: Double
    var date: Date?
    /// «Магазин или что купили» — по этой строке чек находят в списке через месяц (в QR названия магазина нет).
    var storeName: String = ""
    /// Что купили: названия с чека или из списка закупки.
    var what: String = ""
    /// Фискальный накопитель, номер документа и фискальный признак (из QR чека).
    var fn: String = ""
    var fd: String = ""
    var fp: String = ""
    /// Статья расходов, куда записана трата; nil — чек только хранится, в «Потрачено» его суммы нет.
    var budgetItemID: String?
    /// К какому платежу по договору приложен (`PaymentStage.id`) — «квитанция».
    var stageID: UUID?
    var createdAt = Date()
    /// Сумма чека живёт в списке трат: записи нет — значит, и в «Потрачено» её нет, а `budgetItemID` — только подпись статьи.
    /// nil — чек прежней версии: его сумма уже в статье, записи у неё нет.
    var listed: Bool?
    /// Покупки с ценами — чтобы через месяц вспомнить, почём брали клей, и сравнить магазины. Пусто — читали только QR.
    var items: [ReceiptItem] = []

    init(id: UUID = UUID(), photoID: UUID?, total: Double, date: Date?, storeName: String = "", what: String = "",
         fn: String = "", fd: String = "", fp: String = "", budgetItemID: String? = nil, stageID: UUID? = nil, items: [ReceiptItem] = []) {
        self.id = id; self.photoID = photoID; self.total = total; self.date = date; self.storeName = storeName; self.what = what
        self.fn = fn; self.fd = fd; self.fp = fp; self.budgetItemID = budgetItemID; self.stageID = stageID; self.items = items
    }

    /// Номер бумажного чека по его QR: двое сняли один и тот же чек — запись останется одна. nil — кода не было.
    var fiscalID: UUID? { fd.isEmpty ? nil : SpendBook.number("receipt", fn, fd, fp) }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        photoID = try? c.decodeIfPresent(UUID.self, forKey: .photoID)
        total = (try? c.decodeIfPresent(Double.self, forKey: .total)) ?? 0
        date = try? c.decodeIfPresent(Date.self, forKey: .date)
        storeName = (try? c.decodeIfPresent(String.self, forKey: .storeName)) ?? ""
        what = (try? c.decodeIfPresent(String.self, forKey: .what)) ?? ""
        fn = (try? c.decodeIfPresent(String.self, forKey: .fn)) ?? ""
        fd = (try? c.decodeIfPresent(String.self, forKey: .fd)) ?? ""
        fp = (try? c.decodeIfPresent(String.self, forKey: .fp)) ?? ""
        budgetItemID = try? c.decodeIfPresent(String.self, forKey: .budgetItemID)
        stageID = try? c.decodeIfPresent(UUID.self, forKey: .stageID)
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? Date()
        listed = (try? c.decodeIfPresent(Bool.self, forKey: .listed)) ?? nil
        items = ((try? c.decodeIfPresent([Tolerant<ReceiptItem>].self, forKey: .items)) ?? nil)?.compactMap(\.value) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(photoID, forKey: .photoID)
        try c.encode(total, forKey: .total)
        try c.encodeIfPresent(date, forKey: .date)
        try c.encode(storeName, forKey: .storeName)
        try c.encode(what, forKey: .what)
        try c.encode(fn, forKey: .fn)
        try c.encode(fd, forKey: .fd)
        try c.encode(fp, forKey: .fp)
        try c.encodeIfPresent(budgetItemID, forKey: .budgetItemID)
        try c.encodeIfPresent(stageID, forKey: .stageID)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encodeIfPresent(listed, forKey: .listed)
        // Пустой список не пишем: чеков без строк — большинство.
        if !items.isEmpty { try c.encode(items, forKey: .items) }
    }

    /// Поиск по чекам: магазин, что куплено, любая строка чека или сумма.
    func matches(_ query: String) -> Bool {
        func plain(_ text: String) -> String { text.lowercased().replacingOccurrences(of: "ё", with: "е") }
        let text = plain(([storeName, what, String(format: "%.0f", total)] + items.map(\.name)).joined(separator: " "))
        return plain(query).split(whereSeparator: \.isWhitespace).allSatisfy { text.contains($0) }
    }

    private enum CodingKeys: String, CodingKey {
        case id, photoID, total, date, storeName, what, fn, fd, fp, budgetItemID, stageID, createdAt, listed, items
    }
}

/// QR кассового чека (54‑ФЗ): «t=20231214T1840&s=1234.50&fn=9999078900004312&i=12345&fp=1234567890&n=1».
struct FiscalQR: Equatable {
    var date: Date?
    var sum: Double
    var fn: String
    var fd: String
    var fp: String
    /// 1 — приход, 2 — возврат прихода.
    var kind: Int?

    static func parse(_ text: String) -> FiscalQR? {
        var fields: [String: String] = [:]
        for pair in text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            fields[parts[0].lowercased()] = parts[1]
        }
        guard let rawSum = fields["s"], let sum = Double(rawSum.replacingOccurrences(of: ",", with: ".")), sum > 0, sum.isFinite, sum < 1e12, // «s=inf», «s=1e30» из чужого QR — не сумма
              let fn = fields["fn"], !fn.isEmpty else { return nil }
        return FiscalQR(date: fields["t"].flatMap(date), sum: sum, fn: fn, fd: fields["i"] ?? "", fp: fields["fp"] ?? "",
                        kind: fields["n"].flatMap { Int($0) })
    }

    /// «20231214T1840» или «20231214T184015».
    static func date(_ raw: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        for format in ["yyyyMMdd'T'HHmmss", "yyyyMMdd'T'HHmm", "yyyyMMdd"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: raw) { return date }
        }
        return nil
    }
}
