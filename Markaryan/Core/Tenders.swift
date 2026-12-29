import Foundation
import UIKit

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
    /// Когда хозяин закрыл запрос: новых цен не будет, полученные остались.
    var stoppedAt: String?
    /// Сколько картинок (план, фото) мастер видит на странице; прежний сервер их не показывает — nil.
    var pictures: Int?
    /// Объект, из которого собирали цены: на другом телефоне аккаунта своей записи о нём нет.
    var object: String?
    var lines: [TenderLine]
    var bids: [TenderBid]

    /// Чей запрос: своя запись телефона важнее серверной, номер «Без объекта» — ничей.
    func home(known: String?, loose: UUID) -> UUID? {
        (known ?? object).flatMap(UUID.init(uuidString:)).flatMap { $0 == loose ? nil : $0 }
    }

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

    /// Специальности мастера: что он отметил сам, иначе — по строкам запроса (две самые частые).
    func trades(of bid: TenderBid) -> [Trade] {
        let declared = (bid.trades ?? []).compactMap(Trade.init(rawValue:))
        if !declared.isEmpty { return declared }
        var counts: [Trade: Int] = [:]
        for line in lines { counts[Trade.classify(line.name), default: 0] += 1 }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.rawValue < $1.key.rawValue }.prefix(2).map(\.key)
    }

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
    /// Когда свободен («2027-01-12») и цена «от» — как написал сам мастер; прежний сервер не присылает.
    var freeFrom: String?
    var priceFrom: Double?
    var priceUnit: String?
    /// Работы, которые заказчики приняли и согласились показать: сам мастер фото сюда не добавляет.
    var works: [ContractorWork]?
}

/// Принятая работа из каталога: было, стало, сколько длилась и сколько стоила.
struct ContractorWork: Codable, Hashable {
    var title: String
    var city: String?
    var days: Int?
    var price: Double?
    var checks: Int?
    var ok: Int?
    var at: String?
    var before: String?
    var after: String?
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

@MainActor final class TenderCenter: ObservableObject {
    static let shared = TenderCenter()
    /// Больше строк сервер в тендер не берёт.
    static let maxLines = TenderDraft.maxLines
    /// Запросы цен. До ответа сервера и без сети — последний ответ с диска: «без связи, данные от 14:20» (`refreshedAt`).
    @Published private(set) var tenders: [Tender] = []
    /// Когда список последний раз пришёл с сервера; nil — ещё ни разу.
    @Published private(set) var refreshedAt: Date?
    /// Последнее обновление не удалось: на экране — прошлый ответ.
    @Published private(set) var isOffline = false
    /// Ошибка последнего действия на экране тендера (выбор, итог приёмки, обновление). Успешное обновление её снимает.
    @Published var error: String?
    /// Каталог «Проверено замерами» за этот запуск: город|специальность → подрядчики.
    private var directoryCache: [String: [VerifiedContractor]] = [:]

    private init() {
        guard let data = StoreFiles.read(Self.cacheKey), let saved = try? JSONDecoder().decode(TenderCache<Tender>.self, from: data) else { return }
        (tenders, refreshedAt) = (saved.tenders, saved.at)
    }

    private static let cacheKey = "tenders"

    #if DEBUG
    /// Для снимков экрана: запрос с ценами без сервера.
    func show(_ demo: Tender) { tenders = [demo] }
    #endif
    /// Столько последних запросов сервер присылает списком.
    private static let listSize = 30

    /// Список — на экран и на диск.
    private func keep(_ list: [Tender], at date: Date? = nil) {
        let hidden = self.hidden
        tenders = list.filter { !hidden.contains($0.id) }
        if let date { refreshedAt = date }
        guard let at = refreshedAt, let data = try? JSONEncoder().encode(TenderCache(at: at, tenders: tenders)) else { return }
        StoreFiles.write(data, key: Self.cacheKey)
    }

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
            // В списке — только последние 30. Более старый запрос, открытый по одному или сохранённый раньше, не пропадает;
            // список короче — значит, полный, и того, чего в нём нет, на сервере больше нет.
            let extra = tenders.filter { old in
                !list.tenders.contains { $0.id == old.id } && (loadedSingly.contains(old.id) || list.tenders.count >= Self.listSize)
            }
            keep(list.tenders + extra, at: Date())
            error = nil
            isOffline = false
            fresh = true
            UserDefaults.standard.set(!tenders.isEmpty, forKey: Self.usedKey)
            return true
        } catch {
            isOffline = true
            return false
        }
    }

    /// Список уже приходил в этом запуске: данные с диска новыми не считаются.
    private var fresh = false
    private static let usedKey = "tender.used"

    /// Открыли «Работы» или «Дом»: узнать, не прислали ли мастера цены. Не чаще раза в пять минут; у кого запросов цен
    /// нет, сервер один раз так и ответил — больше не спрашиваем.
    func refreshIfNeeded() async {
        if let used = UserDefaults.standard.object(forKey: Self.usedKey) as? Bool, !used { return }
        if fresh, let refreshedAt, Date().timeIntervalSince(refreshedAt) < 300 { return }
        await refresh()
    }

    /// Вошли в аккаунт или вышли: запросы цен у сервера другие — спросить заново.
    func changedPerson() {
        UserDefaults.standard.removeObject(forKey: Self.usedKey)
        fresh = false
        loadedSingly = []
        Task { await refresh() }
    }

    /// Цены мастеров для «Ждёт вас»: запросы этого объекта и, если `loose`, те, что ни к какому объекту не привязаны.
    func offers(for object: UUID?, loose: Bool = true) -> [WaitingSource.Offers] {
        tenders.filter { tender in
            guard tender.stoppedAt == nil, tender.closed != true || tender.winner != nil else { return false }
            guard let own = self.object(of: tender) else { return loose }
            return own == object
        }.map { tender in
            WaitingSource.Offers(id: tender.id, title: tender.title, count: tender.bids.count,
                                 seen: tender.bids.count - news(tender), chosen: tender.winner != nil)
        }
    }

    /// Сколько цен пришло или поменялось с тех пор, как человек их смотрел: «Новые цены: 3».
    func news(_ tender: Tender) -> Int {
        tender.bids.count - TenderNews.seen(tender.bids.map(\.at), upTo: UserDefaults.standard.string(forKey: "tenderSeen.\(tender.id)"))
    }

    /// Присланные цены — для общей таблицы с названными по телефону (`PriceBoard.groups`).
    func priceRows(for object: UUID?) -> [MasterPrice] {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return tenders.filter { self.object(of: $0) == object }.flatMap { tender in
            tender.bids.filter { $0.total > 0 && $0.total.isFinite }.map { bid in
                MasterPrice(source: .offer(tender: tender.id, bid: bid.id), name: bid.name, phone: bid.phone, amount: bid.total, scope: tender.title,
                         days: bid.days, date: iso.date(from: bid.at), trades: tender.trades(of: bid))
            }
        }
    }

    /// Гарантия мастера, которого выбрали для этого объекта, в месяцах; nil — не выбирали или гарантию он не назвал.
    func warrantyMonths(for object: UUID?) -> Int? {
        tenders.filter { self.object(of: $0) == object }.compactMap { $0.winnerBid?.warrantyMonths }.filter { $0 > 0 }.max()
    }

    /// Человек открыл цены мастеров: в «Ждёт вас» они уходят вниз, пока не придут новые.
    func markSeen(_ tender: Tender) {
        guard news(tender) > 0, let mark = TenderNews.mark(tender.bids.map(\.at)) else { return }
        UserDefaults.standard.set(mark, forKey: "tenderSeen.\(tender.id)")
        NewsCenter.read(ResultAddress(.priceRequest, id: tender.id))
        objectWillChange.send()
    }

    /// Тендеры, прочитанные по одному (`load`), — их нет в коротком списке последних.
    private var loadedSingly: Set<String> = []

    /// Один тендер с сервера: для экрана тендера — один короткий запрос вместо всего списка.
    func load(_ id: String) async -> TenderLoadResult {
        do {
            let data = try await request("v1/tenders/\(id)")
            let tender = try JSONDecoder().decode(Tender.self, from: data)
            loadedSingly.insert(id)
            var list = tenders
            if let index = list.firstIndex(where: { $0.id == id }) { list[index] = tender } else { list.insert(tender, at: 0) }
            keep(list)
            error = nil
            isOffline = false
            return .found
        } catch TenderError.notFound(_) {
            keep(tenders.filter { $0.id != id })
            isOffline = false
            return .missing
        } catch {
            self.error = error.localizedDescription
            return .failed
        }
    }

    /// Строки, которые уйдут в тендер (`TenderDraft.sendable`).
    static func sendable(_ lines: [TenderLineDraft]) -> [TenderLineDraft] { TenderDraft.sendable(lines) }

    /// Отправить запрос, который человек проверил («Что увидят мастера»).
    func create(_ draft: TenderDraft, object: UUID?) async throws -> TenderCreation {
        try await create(title: draft.title, about: draft.about, city: draft.city, lines: draft.sent + draft.left, object: object)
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

    // MARK: План и фото

    /// Больше картинок сервер к запросу не берёт.
    static let maxPictures = 6
    /// Картинки, которые ещё не на странице мастера: их приложим к сообщению.
    private static func pictureFolder(_ id: String) -> URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("tender-pictures/\(id)", isDirectory: true) }

    func waitingPictures(_ id: String) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: Self.pictureFolder(id), includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "jpg" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Положить план и фото на страницу мастера. Не вышло (нет связи, прежний сервер) — они остаются здесь и уйдут вместе с сообщением.
    func attach(_ pictures: [Data], to id: String) async {
        let folder = Self.pictureFolder(id)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (index, data) in pictures.prefix(Self.maxPictures).enumerated() { try? data.write(to: folder.appendingPathComponent("\(index + 1).jpg"), options: .atomic) }
        await sendWaitingPictures(id)
    }

    /// Повторить то, что в прошлый раз не ушло.
    func sendWaitingPictures(_ id: String) async {
        let files = waitingPictures(id)
        guard !files.isEmpty, let base = AIServerConfig.marketURL else { return }
        var isPlaced = false
        for file in files {
            guard let data = try? Data(contentsOf: file), let number = Int(file.deletingPathExtension().lastPathComponent) else { continue }
            var request = AIServerConfig.request(base, "v1/tenders/\(id)/pictures/\(number)", method: "PUT", timeout: 60)
            request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
            request.httpBody = data
            guard let (_, response) = try? await URLSession.shared.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else { break }
            try? FileManager.default.removeItem(at: file)
            isPlaced = true
        }
        if isPlaced, !Task.isCancelled { _ = await load(id) }
    }

    // MARK: Кому отправили

    func ask(_ tender: Tender) -> TenderAsk {
        UserDefaults.standard.data(forKey: "tenderAsk.\(tender.id)").flatMap { try? JSONDecoder().decode(TenderAsk.self, from: $0) } ?? TenderAsk()
    }

    func noteSent(_ tender: Tender, phone: String, name: String) {
        var ask = ask(tender)
        ask.sent(phone, name: name)
        if let data = try? JSONEncoder().encode(ask) { UserDefaults.standard.set(data, forKey: "tenderAsk.\(tender.id)") }
        objectWillChange.send()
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

    /// Снять выбор: мастера снова могут прислать цены. false — не вышло (`error`): после отправленной приёмки выбор не снять.
    func cancelChoice(_ tender: Tender) async -> Bool {
        error = nil
        do {
            _ = try await request("v1/tenders/\(tender.id)/choose", method: "POST", body: ["bidId": ""])
            UserDefaults.standard.removeObject(forKey: "tenderChosen.\(tender.id)")
            _ = await load(tender.id)
            return true
        } catch { self.error = error.localizedDescription; return false }
    }

    /// Закрыть запрос: новых цен по ссылке не пришлют. false — не вышло (`error`); прежний сервер закрывать не умеет.
    func close(_ tender: Tender) async -> Bool {
        error = nil
        do {
            _ = try await request("v1/tenders/\(tender.id)/close", method: "POST", body: [:])
            _ = await load(tender.id)
            return true
        } catch TenderError.notFound(_) {
            self.error = "Закрыть запрос пока нельзя. Его можно скрыть."
            return false
        } catch { self.error = error.localizedDescription; return false }
    }

    /// Чем кончилось удаление запроса.
    enum Removal {
        /// Удалён на сервере: ссылка у мастеров больше не работает.
        case deleted
        /// Сервер удалять не умеет: запрос скрыт на этом iPhone, а по ссылке цену ещё могут прислать.
        case hidden
        case failed
    }

    /// Удалить запрос вместе с присланными ценами.
    func remove(_ tender: Tender) async -> Removal {
        error = nil
        let path = "v1/tenders/\(tender.id)"
        do {
            // 404 отвечает и сервер, у которого этого запроса уже нет, и прежний, который удалять не умеет: спрашиваем, жив ли он.
            var alive = false
            if try await isMissing(path, method: "DELETE") { alive = try await !isMissing(path) }
            if alive { hidden.insert(tender.id) } else { Self.keys(tender.id).forEach(UserDefaults.standard.removeObject(forKey:)) }
            try? FileManager.default.removeItem(at: Self.pictureFolder(tender.id))
            loadedSingly.remove(tender.id)
            keep(tenders.filter { $0.id != tender.id })
            return alive ? .hidden : .deleted
        } catch {
            self.error = error.localizedDescription
            return .failed
        }
    }

    /// Сервер ответил «не найдено»; другая ошибка — как есть.
    private func isMissing(_ path: String, method: String = "GET") async throws -> Bool {
        do {
            _ = try await request(path, method: method)
            return false
        } catch TenderError.notFound(_) { return true }
    }

    /// Запросы, скрытые на этом iPhone.
    private var hidden: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "tenderHidden") ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: "tenderHidden") }
    }

    private static func keys(_ id: String) -> [String] {
        ["tenderSeen", "tenderAsk", "tenderObject", "tenderChosen", "tenderReceived", "tenderReviewed"].map { "\($0).\(id)" }
    }

    /// Кому уже отправили итог приёмки: выбрать другого мастера после этого можно, но рейтинг останется у прежнего.
    func reviewedBid(of tender: Tender) -> TenderBid? {
        let id = UserDefaults.standard.string(forKey: "tenderReviewed.\(tender.id)")
        return tender.bids.first { $0.id == id }
    }

    /// `items` — проверки числами (kind, deviationMm, toleranceMm) или «defect»: по ним сервер сам считает «в норме»,
    /// и только такая приёмка идёт в открытый каталог. Пусто — как раньше, одними итогами.
    /// `publish` — заказчик согласился показать итог на странице подрядчика; без него приёмка идёт только в рейтинг.
    func review(_ tender: Tender, checks: Int, ok: Int, defects: Int, items: [[String: Any]] = [], publish: Bool = false, work: ShownWork? = nil) async -> TenderRating? {
        error = nil
        do {
            var body: [String: Any] = ["checks": checks, "ok": ok, "defects": defects]
            if !items.isEmpty { body["items"] = items }
            if publish { body["publish"] = true }
            if publish, let work { body["work"] = work.json }
            let data = try await request("v1/tenders/\(tender.id)/review", method: "POST", body: body)
            if publish, let work { await sendPhotos(of: work, tender: tender.id) }
            struct Answer: Decodable { var rating: TenderRating? }
            if let winner = tender.winner { UserDefaults.standard.set(winner, forKey: "tenderReviewed.\(tender.id)") }
            _ = await load(tender.id)
            return try? JSONDecoder().decode(Answer.self, from: data).rating
        } catch { self.error = error.localizedDescription; return nil }
    }

    /// «Было» и «стало» принятой работы — в карточку мастера. Не ушли — приёмка всё равно записана.
    private func sendPhotos(of work: ShownWork, tender id: String) async {
        for (side, url) in [("before", work.before), ("after", work.after)] {
            guard let url, let base = AIServerConfig.baseURL else { continue }
            let data = await Task.detached(priority: .utility) { UIImage(contentsOfFile: url.path).flatMap { ServerAIClient.jpeg($0, maxSide: 1400, quality: 0.75) } }.value
            guard let data, data.count <= 1_500_000 else { continue }
            var ask = AIServerConfig.request(base, "v1/tenders/\(id)/work/\(side)", method: "PUT", contentType: "image/jpeg")
            ask.httpBody = data
            _ = try? await URLSession.shared.data(for: ask)
        }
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

    func object(of tender: Tender) -> UUID? {
        tender.home(known: UserDefaults.standard.string(forKey: "tenderObject.\(tender.id)"), loose: AppStore.looseWorkID)
    }

    /// То же по номеру запроса — где самого запроса под рукой нет.
    func object(ofRequest id: String) -> UUID? {
        if let tender = tenders.first(where: { $0.id == id }) { return object(of: tender) }
        return UserDefaults.standard.string(forKey: "tenderObject.\(id)").flatMap(UUID.init(uuidString:))
    }

    func place(_ tender: Tender, in object: UUID) { UserDefaults.standard.set(object.uuidString, forKey: "tenderObject.\(tender.id)") }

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
