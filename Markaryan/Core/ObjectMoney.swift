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

    private struct Tolerant<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
    }

    var isEmpty: Bool { receipts.isEmpty && spends.isEmpty }

    /// Сколько всего на чеках (возвраты — с минусом): число на плитке «Чеки».
    var receiptsTotal: Double { receipts.reduce(0) { $0 + $1.total } }

    /// Такой чек (ФН, ФД и ФП те же) уже есть: второй раз его не записываем.
    func duplicate(of qr: FiscalQR) -> ReceiptRecord? {
        guard !qr.fd.isEmpty else { return nil }
        return receipts.first { $0.fn == qr.fn && $0.fd == qr.fd && $0.fp == qr.fp }
    }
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

    init(id: UUID = UUID(), itemID: String, amount: Double, date: Date? = Date(), what: String = "", payee: String = "",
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
        self.init(id: receipt.id, itemID: itemID, amount: receipt.total, date: receipt.date ?? receipt.createdAt, what: receipt.what,
                  payee: receipt.storeName, receiptID: receipt.id, source: .receipt, createdAt: receipt.createdAt)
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
    }

    private enum CodingKeys: String, CodingKey {
        case id, itemID, amount, date, what, payee, receiptID, stageID, groupID, source, createdAt
    }

    /// Номер покупки: общий у разложенной по статьям, свой у одиночной записи.
    var purchaseID: UUID { groupID ?? id }
}

/// Строка чека: что, сколько и почём. Есть, когда чек прочитал ИИ: в QR‑коде товаров нет.
struct ReceiptLine: Codable, Equatable {
    var name: String
    /// Сколько штук или упаковок; nil — не разобрали.
    var count: Double?
    var sum: Double

    /// Почём одна.
    var each: Double? { count.flatMap { $0 > 0 && sum > 0 ? sum / $0 : nil } }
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
    /// Товары с ценами — по ним «Сравнить магазины» помнит, где и почём уже брали.
    var lines: [ReceiptLine]?

    init(id: UUID = UUID(), photoID: UUID?, total: Double, date: Date?, storeName: String = "", what: String = "",
         fn: String = "", fd: String = "", fp: String = "", budgetItemID: String? = nil, stageID: UUID? = nil, lines: [ReceiptLine]? = nil) {
        self.id = id; self.photoID = photoID; self.total = total; self.date = date; self.storeName = storeName; self.what = what
        self.fn = fn; self.fd = fd; self.fp = fp; self.budgetItemID = budgetItemID; self.stageID = stageID; self.lines = lines
    }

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
        lines = (try? c.decodeIfPresent([ReceiptLine].self, forKey: .lines)) ?? nil
    }

    private enum CodingKeys: String, CodingKey {
        case id, photoID, total, date, storeName, what, fn, fd, fp, budgetItemID, stageID, createdAt, lines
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
