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
    /// Специальности, которые подрядчик отметил на странице тендера (коды Trade); у старых предложений нет.
    var trades: [String]?
}

struct Tender: Codable, Identifiable, Hashable {
    var id: String
    var url: String
    var title: String
    var city: String?
    var createdAt: String
    var closed: Bool?
    var winner: String?
    /// Когда выбран подрядчик (если сервер присылает); иначе — дата, запомненная в телефоне при выборе.
    var chosenAt: String?
    /// С какого момента сервер примет приёмку — новые серверы присылают сами, со своим сроком ожидания.
    var reviewFrom: String?
    var lines: [TenderLine]
    var bids: [TenderBid]

    /// Рынок по строкам, где цена рынка известна (для сравнения).
    var marketTotal: Double? {
        let known = lines.filter { ($0.market ?? 0) > 0 }
        guard known.count >= max(1, lines.count / 2) else { return nil }
        return known.reduce(0) { $0 + ($1.market ?? 0) * $1.quantity }
    }
    /// Насколько предложение выше (+) или ниже (−) рынка, %: только по строкам, где есть и цена подрядчика, и рынок.
    /// Таких меньше половины — не сравниваем.
    func percentToMarket(_ bid: TenderBid) -> Int? {
        var own = 0.0, market = 0.0, known = 0
        for (position, line) in lines.enumerated() {
            guard let base = line.market, base > 0, let asked = self.price(bid, at: position), asked > 0 else { continue }
            own += asked * line.quantity
            market += base * line.quantity
            known += 1
        }
        guard known >= max(1, lines.count / 2), market > 0 else { return nil }
        let percent = (own / market - 1) * 100
        return percent.isFinite ? Int(min(max(percent, -100), 9_999)) : nil
    }
    /// Самое дешёвое среди предложений с ценой по каждой строке (неполное дешевле лишь потому, что в нём не всё).
    var bestBid: TenderBid? {
        let full = bids.filter { $0.missing == 0 }
        return full.count > 1 ? full.min { $0.total < $1.total } : nil
    }
    var winnerBid: TenderBid? { bids.first { $0.id == winner } }

    /// Цена подрядчика по строке. Сервер хранит цены по порядку строк тендера, поэтому читаем по позиции строки
    /// (`position` — индекс в `lines`), а не по её номеру `i`: у старых тендеров номера могли идти с пропусками.
    func price(_ bid: TenderBid, at position: Int) -> Double? {
        guard bid.prices.indices.contains(position) else { return nil }
        return bid.prices[position]
    }

    /// Медиана предложений по строке (позиция в `lines`) — «обычная цена» среди подрядчиков.
    func medianPrice(at position: Int) -> Double? {
        let p = bids.compactMap { price($0, at: position) }.sorted()
        guard !p.isEmpty else { return nil }
        return p.count % 2 == 1 ? p[p.count / 2] : (p[p.count / 2 - 1] + p[p.count / 2]) / 2
    }
}

/// Подрядчик из каталога «Проверено замерами»: сам согласился на показ, рейтинг — по замерам приёмки, не по отзывам.
struct VerifiedContractor: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var company: String?
    var phone: String
    var trades: [String]?
    var rating: TenderRating
    var contractorUrl: String?
    var listedAt: String?
}

/// Новый тендер: сколько строк ушло из скольких (больше 80 сервер не берёт).
struct TenderCreation {
    var id: String
    var tender: Tender?
    var sent: Int
    var total: Int
}

/// Чтение одного тендера: найден, нет на сервере (удалён, другое устройство) или нет связи.
enum TenderLoadResult { case found, missing, failed }

struct TenderLineDraft {
    var name: String
    var unit: String
    var quantity: Double
    var market: Double? = nil
}

@MainActor final class TenderCenter: ObservableObject {
    static let shared = TenderCenter()
    /// Больше строк сервер в тендер не берёт.
    static let maxLines = 80
    @Published private(set) var tenders: [Tender] = []
    /// Ошибка последнего действия на экране тендера (выбор, итог приёмки, обновление). Успешное обновление её снимает.
    @Published var error: String?
    /// Каталог «Проверено замерами» за этот запуск: город|специальность → подрядчики.
    private var directoryCache: [String: [VerifiedContractor]] = [:]

    private func request(_ path: String, method: String = "GET", body: [String: Any]? = nil, query: [URLQueryItem] = [], renewed: Bool = false) async throws -> Data {
        guard let base = AIServerConfig.marketURL else { throw TenderError.text("Нет связи с сервером.") }
        var r = AIServerConfig.request(base, path, method: method, timeout: 30)
        if !query.isEmpty, let url = r.url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            parts.queryItems = query
            r.url = parts.url
        }
        if let body { r.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let (data, response) = try await URLSession.shared.data(for: r)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        // Тендер и приёмка — только подлинному приложению: сессия App Attest истекла — обновляем и повторяем один раз.
        if status == 401, !renewed, ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["attest"] as? Bool == true,
           await AppIntegrity.renew() {
            return try await request(path, method: method, body: body, query: query, renewed: true)
        }
        guard status == 200 else {
            let message = AIErrorText.server(data, status: status, fallback: "Сервер не ответил.")
            throw status == 404 ? TenderError.notFound(message) : TenderError.text(message)
        }
        return data
    }

    /// Мои тендеры. Успех снимает старую ошибку (она не висит под каждой кнопкой тендера).
    @discardableResult
    func refresh() async -> Bool {
        do {
            let data = try await request("v1/tenders")
            struct List: Decodable { var tenders: [Tender] }
            let list = try JSONDecoder().decode(List.self, from: data)
            // Тендер, открытый по одному (старше 30 последних), не пропадает из памяти при обновлении списка.
            let extra = tenders.filter { old in !list.tenders.contains { $0.id == old.id } && loadedSingly.contains(old.id) }
            tenders = list.tenders + extra
            error = nil
            refreshedAt = Date()
            UserDefaults.standard.set(!tenders.isEmpty, forKey: Self.usedKey)
            return true
        } catch {
            return false
        }
    }

    /// Когда список последний раз пришёл с сервера.
    private var refreshedAt: Date?
    private static let usedKey = "tender.used"

    /// Открыли «Работы» или «Дом»: узнать, не прислали ли мастера цены. Не чаще раза в пять минут; у кого запросов цен
    /// нет, сервер один раз так и ответил — больше не спрашиваем.
    func refreshIfNeeded() async {
        if let used = UserDefaults.standard.object(forKey: Self.usedKey) as? Bool, !used { return }
        if let refreshedAt, Date().timeIntervalSince(refreshedAt) < 300 { return }
        await refresh()
    }

    /// Цены мастеров для «Ждёт вас»: запросы этого объекта и, если `loose`, те, что ни к какому объекту не привязаны.
    func offers(for object: UUID?, loose: Bool = true) -> [WaitingSource.Offers] {
        tenders.filter { tender in
            guard tender.closed != true || tender.winner != nil else { return false }
            guard let own = self.object(of: tender) else { return loose }
            return own == object
        }.map { tender in
            WaitingSource.Offers(id: tender.id, title: tender.title, count: tender.bids.count,
                                 seen: UserDefaults.standard.integer(forKey: "tenderSeen.\(tender.id)"), chosen: tender.winner != nil)
        }
    }

    /// Гарантия мастера, которого выбрали для этого объекта, в месяцах; nil — не выбирали или гарантию он не назвал.
    func warrantyMonths(for object: UUID?) -> Int? {
        tenders.filter { self.object(of: $0) == object }.compactMap { $0.winnerBid?.warrantyMonths }.filter { $0 > 0 }.max()
    }

    /// Человек открыл цены мастеров: в «Ждёт вас» они уходят вниз, пока не придут новые.
    func markSeen(_ tender: Tender) {
        guard UserDefaults.standard.integer(forKey: "tenderSeen.\(tender.id)") != tender.bids.count else { return }
        UserDefaults.standard.set(tender.bids.count, forKey: "tenderSeen.\(tender.id)")
        objectWillChange.send()
    }

    /// Тендеры, прочитанные по одному (`load`), — их нет в коротком списке последних.
    private var loadedSingly: Set<String> = []

    /// Один тендер с сервера: для экрана тендера — один короткий запрос вместо всего списка.
    func load(_ id: String) async -> TenderLoadResult {
        do {
            let data = try await request("v1/tenders/\(id)")
            let tender = try JSONDecoder().decode(Tender.self, from: data)
            if let index = tenders.firstIndex(where: { $0.id == id }) { tenders[index] = tender } else { tenders.insert(tender, at: 0) }
            loadedSingly.insert(id)
            error = nil
            return .found
        } catch TenderError.notFound(_) {
            tenders.removeAll { $0.id == id }
            return .missing
        } catch {
            self.error = error.localizedDescription
            return .failed
        }
    }

    /// Строки, которые уйдут в тендер: объём округлён до сотых, нулевые и безымянные — прочь (иначе сервер их отбросит).
    static func sendable(_ lines: [TenderLineDraft]) -> [TenderLineDraft] {
        lines.compactMap { line in
            var l = line
            l.name = l.name.trimmingCharacters(in: .whitespacesAndNewlines)
            l.quantity = l.quantity.isFinite ? (l.quantity * 100).rounded() / 100 : 0
            return l.quantity > 0 && !l.name.isEmpty ? l : nil
        }
    }

    /// Новый тендер; объект, в котором работает человек, запоминается — для приёмки и рейтинга. Ошибка — у вызывающего,
    /// а не общая: неудачный запуск не красит красным другие экраны.
    /// `city` — город объекта (без адреса); nil — не выбран: подрядчики видят тендер без города.
    func create(title: String, about: String, city: String?, lines: [TenderLineDraft], object: UUID?) async throws -> TenderCreation {
        let ready = Self.sendable(lines)
        guard !ready.isEmpty else { throw TenderError.text("В смете нет строк с объёмами.") }
        let sent = Array(ready.prefix(Self.maxLines))
        let body: [String: Any] = ["title": title, "about": about, "city": city ?? "",
                                   "lines": sent.map { l -> [String: Any] in
                                       var d: [String: Any] = ["name": l.name, "unit": l.unit, "quantity": l.quantity]
                                       if let m = l.market, m > 0, m.isFinite { d["market"] = m }
                                       return d
                                   }]
        let data = try await request("v1/tenders", method: "POST", body: body)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard let id = json?["id"] as? String else { throw TenderError.text("Сервер не ответил.") }
        UserDefaults.standard.set(true, forKey: Self.usedKey)
        if let object { UserDefaults.standard.set(object.uuidString, forKey: "tenderObject.\(id)") }
        if ready.count > sent.count { UserDefaults.standard.set(ready.count, forKey: "tenderReceived.\(id)") }
        await refresh()
        return TenderCreation(id: id, tender: tenders.first { $0.id == id }, sent: sent.count, total: ready.count)
    }

    /// Сколько строк было в смете, если в тендер ушли не все (nil — ушли все).
    func linesInEstimate(of tender: Tender) -> Int? {
        let total = UserDefaults.standard.integer(forKey: "tenderReceived.\(tender.id)")
        return total > tender.lines.count ? total : nil
    }

    func choose(_ tender: Tender, bid: TenderBid) async -> Bool {
        error = nil
        do {
            _ = try await request("v1/tenders/\(tender.id)/choose", method: "POST", body: ["bidId": bid.id])
            UserDefaults.standard.set(Date(), forKey: "tenderChosen.\(tender.id)")
            _ = await load(tender.id)
            return true
        } catch { self.error = error.localizedDescription; return false }
    }

    /// `items` — проверки числами (kind, deviationMm, toleranceMm) или «defect»: по ним сервер сам считает «в норме»,
    /// и только такая приёмка идёт в открытый каталог. Пусто — как раньше, одними итогами.
    /// `publish` — заказчик согласился показать итог на странице подрядчика; без него приёмка идёт только в рейтинг.
    func review(_ tender: Tender, checks: Int, ok: Int, defects: Int, items: [[String: Any]] = [], publish: Bool = false) async -> TenderRating? {
        error = nil
        do {
            var body: [String: Any] = ["checks": checks, "ok": ok, "defects": defects]
            if !items.isEmpty { body["items"] = items }
            if publish { body["publish"] = true }
            let data = try await request("v1/tenders/\(tender.id)/review", method: "POST", body: body)
            struct Answer: Decodable { var rating: TenderRating? }
            _ = await load(tender.id)
            return try? JSONDecoder().decode(Answer.self, from: data).rating
        } catch { self.error = error.localizedDescription; return nil }
    }

    /// Сколько ждёт сервер после выбора подрядчика, если не прислал срок сам (`reviewFrom`): 7 суток.
    static let reviewDays = 7

    /// С какого момента можно отправить приёмку: срок от сервера, иначе дата выбора подрядчика (сервер или телефон)
    /// + 7 × 24 ч — сервер считает часами, а не календарными днями; nil — не знаем.
    func reviewOpens(_ tender: Tender) -> Date? {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func date(_ text: String?) -> Date? { text.flatMap { iso.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) } }
        if let from = date(tender.reviewFrom) { return from }
        let local = UserDefaults.standard.object(forKey: "tenderChosen.\(tender.id)") as? Date
        guard let chosen = date(tender.chosenAt) ?? local else { return nil }
        return chosen.addingTimeInterval(TimeInterval(Self.reviewDays) * 86_400)
    }

    func object(of tender: Tender) -> UUID? { UserDefaults.standard.string(forKey: "tenderObject.\(tender.id)").flatMap(UUID.init(uuidString:)) }

    /// Каталог «Проверено замерами»: подрядчики города, которые сами согласились на показ и прошли приёмку по замерам.
    /// `trade` — код Trade («electrician»), nil — все. Нет связи — пусто (секция просто не показывается).
    func directory(city: String, trade: String? = nil) async -> [VerifiedContractor] {
        let place = city.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !place.isEmpty else { return [] }
        let key = place.lowercased() + "|" + (trade ?? "")
        if let cached = directoryCache[key] { return cached }
        var query = [URLQueryItem(name: "city", value: place)]
        if let trade, !trade.isEmpty { query.append(URLQueryItem(name: "trade", value: trade)) }
        struct Answer: Decodable { var contractors: [VerifiedContractor] }
        guard let data = try? await request("v1/contractors", query: query),
              let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return [] }
        directoryCache[key] = answer.contractors
        return answer.contractors
    }
}

enum TenderError: LocalizedError {
    case text(String)
    case notFound(String)
    var errorDescription: String? {
        switch self {
        case .text(let t), .notFound(let t): return t
        }
    }
}
