import Foundation

// «Стройка без обмана»: тендер по точной смете — предложения подрядчиков, выбор, рейтинг по замерам приёмки.

struct TenderLine: Codable, Hashable {
    var i: Int
    var name: String
    var unit: String
    var quantity: Double
    var market: Double?
}

struct TenderRating: Codable, Hashable {
    var objects: Int
    var checks: Int
    var ok: Int
    var share: Double?
    var defects: Int
}

struct TenderBid: Codable, Identifiable, Hashable {
    var id: String
    var contractorId: String
    var name: String
    var company: String?
    var phone: String
    var prices: [Double?]
    var total: Double
    var missing: Int
    var days: Int?
    var warrantyMonths: Int?
    var start: String?
    var comment: String?
    var at: String
    var rating: TenderRating?
    var contractorUrl: String?
}

struct Tender: Codable, Identifiable, Hashable {
    var id: String
    var url: String
    var title: String
    var city: String?
    var createdAt: String
    var closed: Bool?
    var winner: String?
    var lines: [TenderLine]
    var bids: [TenderBid]

    /// Рынок по строкам, где цена рынка известна (для сравнения).
    var marketTotal: Double? {
        let known = lines.filter { ($0.market ?? 0) > 0 }
        guard known.count >= max(1, lines.count / 2) else { return nil }
        return known.reduce(0) { $0 + ($1.market ?? 0) * $1.quantity }
    }
    var winnerBid: TenderBid? { bids.first { $0.id == winner } }
    /// Медиана предложений по строке — «обычная цена» среди подрядчиков.
    func medianPrice(_ line: Int) -> Double? {
        let p = bids.compactMap { $0.prices.indices.contains(line) ? $0.prices[line] : nil }.sorted()
        guard !p.isEmpty else { return nil }
        return p.count % 2 == 1 ? p[p.count / 2] : (p[p.count / 2 - 1] + p[p.count / 2]) / 2
    }
}

struct TenderLineDraft {
    var name: String
    var unit: String
    var quantity: Double
    var market: Double? = nil
}

@MainActor final class TenderCenter: ObservableObject {
    static let shared = TenderCenter()
    @Published private(set) var tenders: [Tender] = []
    @Published var error: String?

    private func request(_ path: String, method: String = "GET", body: [String: Any]? = nil) async throws -> Data {
        guard let base = AIServerConfig.marketURL else { throw TenderError.text("Нет связи с сервером.") }
        var r = URLRequest(url: base.appendingPathComponent(path))
        r.httpMethod = method
        r.timeoutInterval = 30
        r.setValue(AIServerConfig.installID, forHTTPHeaderField: "X-Install-ID")
        if !AIServerConfig.appToken.isEmpty { r.setValue(AIServerConfig.appToken, forHTTPHeaderField: "X-App-Token") }
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let body { r.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let (data, response) = try await URLSession.shared.data(for: r)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            throw TenderError.text(message ?? "Сервер не ответил.")
        }
        return data
    }

    func refresh() async {
        guard let data = try? await request("v1/tenders") else { return }
        struct List: Decodable { var tenders: [Tender] }
        if let list = try? JSONDecoder().decode(List.self, from: data) { tenders = list.tenders }
    }

    /// Новый тендер; объект, в котором работает человек, запоминается — для приёмки и рейтинга.
    func create(title: String, about: String, city: String, lines: [TenderLineDraft], object: UUID?) async -> Tender? {
        let body: [String: Any] = ["title": title, "about": about, "city": city,
                                   "lines": lines.prefix(80).map { l -> [String: Any] in
                                       var d: [String: Any] = ["name": l.name, "unit": l.unit, "quantity": (l.quantity * 100).rounded() / 100]
                                       if let m = l.market, m > 0 { d["market"] = m }
                                       return d
                                   }]
        do {
            let data = try await request("v1/tenders", method: "POST", body: body)
            guard let id = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["id"] as? String else { return nil }
            if let object { UserDefaults.standard.set(object.uuidString, forKey: "tenderObject.\(id)") }
            await refresh()
            error = nil
            return tenders.first { $0.id == id }
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    func choose(_ tender: Tender, bid: TenderBid) async -> Bool {
        do {
            _ = try await request("v1/tenders/\(tender.id)/choose", method: "POST", body: ["bidId": bid.id])
            await refresh()
            return true
        } catch { self.error = error.localizedDescription; return false }
    }

    func review(_ tender: Tender, checks: Int, ok: Int, defects: Int) async -> TenderRating? {
        do {
            let data = try await request("v1/tenders/\(tender.id)/review", method: "POST", body: ["checks": checks, "ok": ok, "defects": defects])
            struct Answer: Decodable { var rating: TenderRating? }
            await refresh()
            return try? JSONDecoder().decode(Answer.self, from: data).rating
        } catch { self.error = error.localizedDescription; return nil }
    }

    func object(of tender: Tender) -> UUID? { UserDefaults.standard.string(forKey: "tenderObject.\(tender.id)").flatMap(UUID.init(uuidString:)) }
}

enum TenderError: LocalizedError {
    case text(String)
    var errorDescription: String? { if case .text(let t) = self { return t }; return nil }
}
