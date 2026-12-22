import Foundation

// MARK: - «Деньги» объекта: список трат и чеки с фото и данными QR (сумма, дата, ФН, ФД, ФП).
// Хранится в объекте (ProjectWorkspace.money): уходит соавторам и в резервную копию. Только Foundation.

struct ObjectMoney: Codable, Equatable {
    var receipts: [ReceiptRecord] = []
    /// Список трат: дата, сумма, на что, кому и чек (ObjectPurchase.swift).
    var spends: [SpendRecord] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        receipts = (try? c.decodeIfPresent([ReceiptRecord].self, forKey: .receipts)) ?? []
        spends = (try? c.decodeIfPresent([SpendRecord].self, forKey: .spends)) ?? []
    }

    private enum CodingKeys: String, CodingKey { case receipts, spends }

    var isEmpty: Bool { receipts.isEmpty && spends.isEmpty }
}

/// Чек объекта: фото, сумма, когда, где куплено, фискальные данные из QR и в какую статью ушёл.
struct ReceiptRecord: Codable, Identifiable, Equatable {
    var id = UUID()
    /// Фото чека — id фото объекта (ProjectPhoto).
    var photoID: UUID?
    var total: Double
    var date: Date?
    /// Магазин или что купили — по этой строке чек находят в списке через месяц (в QR названия магазина нет).
    var storeName: String = ""
    /// Фискальный накопитель, номер документа и фискальный признак (из QR чека).
    var fn: String = ""
    var fd: String = ""
    var fp: String = ""
    /// Статья расходов, куда записана трата; nil — чек только хранится, в «Потрачено» его суммы нет.
    var budgetItemID: String?
    var createdAt = Date()

    init(photoID: UUID?, total: Double, date: Date?, storeName: String = "", fn: String = "", fd: String = "", fp: String = "",
         budgetItemID: String? = nil) {
        self.photoID = photoID; self.total = total; self.date = date; self.storeName = storeName
        self.fn = fn; self.fd = fd; self.fp = fp; self.budgetItemID = budgetItemID
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        photoID = try? c.decodeIfPresent(UUID.self, forKey: .photoID)
        total = (try? c.decodeIfPresent(Double.self, forKey: .total)) ?? 0
        date = try? c.decodeIfPresent(Date.self, forKey: .date)
        storeName = (try? c.decodeIfPresent(String.self, forKey: .storeName)) ?? ""
        fn = (try? c.decodeIfPresent(String.self, forKey: .fn)) ?? ""
        fd = (try? c.decodeIfPresent(String.self, forKey: .fd)) ?? ""
        fp = (try? c.decodeIfPresent(String.self, forKey: .fp)) ?? ""
        budgetItemID = try? c.decodeIfPresent(String.self, forKey: .budgetItemID)
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? Date()
    }

    private enum CodingKeys: String, CodingKey { case id, photoID, total, date, storeName, fn, fd, fp, budgetItemID, createdAt }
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
