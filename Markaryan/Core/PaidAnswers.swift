import Foundation

// MARK: - Оплаченный ответ ИИ не теряется
//
// Дизайн комнаты, план по фото, чек, цены материалов идут минуту‑две, и iPhone может закрыть приложение раньше, чем сервер
// ответит. Раньше готовый ответ в этом случае выбрасывался. Теперь каждый такой запрос записан на диске «билетом»:
//   • запрос ушёл — билет ждёт ответа;
//   • ответ пришёл, а показать некому — он лежит рядом с билетом, пока его не разложат по местам (Core/PaidDelivery.swift);
//   • ответ отдали экрану — через несколько секунд, когда экран успел его сохранить, билета больше нет.
// Тот же запрос ещё раз (те же снимки и слова) получает лежащий ответ сразу и бесплатно. Связь оборвалась — запрос уходит
// с прежним ключом: сервер помнит ответ по ключу полчаса и второй раз не списывает. «Ещё вариант» — новый запрос: прошлый
// ответ уже отдан. Только Foundation (Tests/PaidAnswers).

/// Для кого запрос: объект, комната и слова запуска. Ставит тот, кто запускает: `ServerAIClient.owned(…)`; не поставил —
/// запишется открытый объект.
struct PaidOwner: Codable, Equatable, Sendable {
    var object: UUID?
    var plan: UUID?
    /// То, без чего ответ не разложить (у дизайна — назначение комнаты).
    var note: String?
}

/// Билет: запрос, ответ на который оплачен.
struct PaidTicket: Codable, Identifiable, Equatable, Sendable {
    enum State: String, Codable, Sendable {
        /// Запрос в пути.
        case waiting
        /// Связь оборвалась: сервер мог успеть ответить.
        case unclear
        /// Ответ на диске, его ещё никто не показал.
        case answered
        /// Ответ только что отдали экрану. Приложение закроют раньше, чем экран его сохранит, — разложим при запуске сами.
        case handed
    }

    /// Ключ запроса (`requestKey`): по нему сервер отдаёт тот же ответ второй раз.
    var id: String
    /// Адрес на сервере: «v1/ai/json».
    var path: String
    /// Инструмент запроса: «design_proposal»; nil — работу видно по адресу.
    var tool: String?
    var owner: PaidOwner
    /// Метка содержания: у того же запроса та же.
    var mark: String
    var sentAt: Date
    /// Когда этот ключ ушёл впервые: сервер помнит ответ полчаса с первого раза, повторы срок не продлевают. nil — как `sentAt`.
    var firstAt: Date?
    var answeredAt: Date?
    var state: State
    /// Какой запуск приложения отправил запрос.
    var launch: String
    /// Человеку уже сказали: ответ ждёт или не дошёл. Второй раз не повторяем.
    var told = false
    /// Сервер отказал, а экрана, чтобы это показать, уже не было: его слова, на языке приложения.
    var refusal: String?
    /// Отказал из‑за баланса: в сообщении — «Пополнить», на каком бы языке ни были слова.
    var needsTopUp = false

    var work: AIWait? { AIWait(path: path, tool: tool) }

    init(id: String, path: String, tool: String?, owner: PaidOwner, mark: String, sentAt: Date, state: State = .waiting, launch: String) {
        self.id = id; self.path = path; self.tool = tool; self.owner = owner; self.mark = mark
        self.sentAt = sentAt; self.state = state; self.launch = launch
    }

    // Билет другой версии: незнакомое состояние — «неясно», остальное — с запасными значениями.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        path = try c.decode(String.self, forKey: .path)
        tool = (try? c.decodeIfPresent(String.self, forKey: .tool)) ?? nil
        owner = (try? c.decodeIfPresent(PaidOwner.self, forKey: .owner)) ?? PaidOwner()
        mark = (try? c.decodeIfPresent(String.self, forKey: .mark)) ?? ""
        sentAt = (try? c.decodeIfPresent(Date.self, forKey: .sentAt)) ?? .distantPast
        firstAt = (try? c.decodeIfPresent(Date.self, forKey: .firstAt)) ?? nil
        answeredAt = (try? c.decodeIfPresent(Date.self, forKey: .answeredAt)) ?? nil
        state = (try? c.decode(State.self, forKey: .state)) ?? .unclear
        launch = (try? c.decodeIfPresent(String.self, forKey: .launch)) ?? ""
        told = (try? c.decodeIfPresent(Bool.self, forKey: .told)) ?? false
        refusal = (try? c.decodeIfPresent(String.self, forKey: .refusal)) ?? nil
        needsTopUp = (try? c.decodeIfPresent(Bool.self, forKey: .needsTopUp)) ?? false
    }

    private enum CodingKeys: String, CodingKey {
        case id, path, tool, owner, mark, sentAt, firstAt, answeredAt, state, launch, told, refusal, needsTopUp
    }

    /// Сервер ещё помнит ответ по ключу: повтор с ним отдаст готовое без оплаты. Спрашивать и когда обещаем, и когда нажали:
    /// сообщение с «Повторить» могло провисеть час.
    func canAskAgain(now: Date = Date()) -> Bool { now.timeIntervalSince(firstAt ?? sentAt) < PaidAnswers.repeatWindow }
}

final class PaidAnswers: @unchecked Sendable {
    static let shared = PaidAnswers()

    /// Сервер хранит ответ полчаса после того, как он готов; запас — на часы и дорогу.
    static let repeatWindow: TimeInterval = 28 * 60
    /// Ответ, который так и не показали, ждёт месяц; запрос без ответа — три дня.
    static let keepAnswered: TimeInterval = 30 * 86_400
    static let keepWaiting: TimeInterval = 3 * 86_400
    /// Цены стареют раньше: сервер сам считает их свежими неделю — старые за новые не выдаём.
    static let keepPrices: TimeInterval = 7 * 86_400
    static let limit = 40

    /// Этот запуск приложения: билеты прошлых запусков ждать уже некому.
    let launch: String
    private let root: URL
    private let lock = NSLock()
    private var loaded: [String: PaidTicket]?
    /// Ключ, который знает экран, → с которым запрос ушёл на самом деле (у повтора — прежний).
    private var sentAs: [String: String] = [:]

    init(root: URL? = nil, launch: String = UUID().uuidString) {
        self.root = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PaidAnswers", isDirectory: true)
        self.launch = launch
    }

    // MARK: Отправка

    struct Sending {
        /// Номер билета — с ним ответ найдёт своё место и после перезапуска.
        var ticket: String
        /// Тело запроса на диске: его отправляет фоновая загрузка iOS.
        var file: URL
        /// Ответ уже лежит у нас: запрос не нужен.
        var answer: Data?
    }

    /// Перед отправкой: билет и тело запроса — на диск. nil — запрос без ключа (бесплатный, опрос) или диск полон: хранить нечего.
    func open(path: String, body: Data, owner: PaidOwner, now: Date = Date()) -> Sending? {
        guard var json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let key = json["requestKey"] as? String, !key.isEmpty else { return nil }
        let mark = Self.mark(json)
        lock.lock(); defer { lock.unlock() }
        var all = read(now: now)
        // Тот же запрос, ответ на который ещё не показали: отдать готовый или спросить сервер прежним ключом.
        let same = all.values.filter { $0.path == path && $0.state != .handed && ($0.id == key || $0.mark == mark) }.max { $0.sentAt < $1.sentAt }
        if let same, same.state == .answered, !expired(same, now: now), let answer = try? Data(contentsOf: answerURL(same.id)) {
            sentAs[key] = same.id
            return Sending(ticket: same.id, file: bodyURL(same.id), answer: answer)
        }
        var ticket = PaidTicket(id: key, path: path, tool: json["name"] as? String, owner: owner, mark: mark, sentAt: now, launch: launch)
        var changed = false
        // Бесплатный второй заход ссылается на ключ первого (`parentKey`), а тот мог уйти с прежним.
        if let parent = json["parentKey"] as? String, let sent = sentAs[parent], sent != parent {
            json["parentKey"] = sent
            changed = true
        }
        // Прежний ключ не хуже нового и когда сервер его забыл: посчитает как новый запрос. Обещать «без второй оплаты» — только
        // полчаса с первого раза.
        if let same, now.timeIntervalSince(same.sentAt) < Self.repeatWindow {
            if same.canAskAgain(now: now) { ticket.firstAt = same.firstAt ?? same.sentAt }
            if same.id != key {
                ticket.id = same.id
                json["requestKey"] = same.id
                changed = true
            }
        }
        guard let data = changed ? try? JSONSerialization.data(withJSONObject: json) : body, write(ticket),
              (try? data.write(to: bodyURL(ticket.id), options: .atomic)) != nil else {
            try? FileManager.default.removeItem(at: folder(ticket.id))
            return nil
        }
        all[ticket.id] = ticket
        loaded = all
        sentAs[key] = ticket.id
        return Sending(ticket: ticket.id, file: bodyURL(ticket.id), answer: nil)
    }

    /// С каким ключом запрос ушёл на самом деле: по нему сервер возвращает кредиты и узнаёт второй заход.
    func sentKey(_ key: String) -> String {
        lock.lock(); defer { lock.unlock() }
        return sentAs[key] ?? key
    }

    // MARK: Ответ

    /// Ответ пришёл, а ждать его некому: сохранить.
    @discardableResult
    func keep(_ id: String, answer: Data, now: Date = Date()) -> PaidTicket? { save(id, answer, .answered, now: now) }

    /// Ответ пришёл, и его ждёт экран: сохранить на случай, если приложение закроют раньше, чем экран сохранит результат.
    /// Через несколько секунд — `settled`.
    func hand(_ id: String, answer: Data, now: Date = Date()) { save(id, answer, .handed, now: now) }

    /// Экран успел сохранить своё — билет не нужен. Без номера — все отданные (приложение засыпает, данные уже на диске).
    func settled(_ id: String? = nil, now: Date = Date()) {
        lock.lock()
        let done = read(now: now).values.filter { $0.state == .handed && $0.launch == launch && (id == nil || $0.id == id) }.map(\.id)
        lock.unlock()
        done.forEach { close($0, now: now) }
    }

    /// Экран получил ответ только что и, может быть, ещё не сохранил.
    var holdsHanded: Bool {
        lock.lock(); defer { lock.unlock() }
        return read(now: Date()).values.contains { $0.state == .handed && $0.launch == launch }
    }

    @discardableResult
    private func save(_ id: String, _ answer: Data, _ state: PaidTicket.State, now: Date) -> PaidTicket? {
        guard ticket(id, now: now) != nil, (try? answer.write(to: answerURL(id), options: .atomic)) != nil else { return nil }
        return edit(id, now: now) { [launch] in
            $0.state = state
            $0.answeredAt = now
            // Лежавший с прошлого раза ответ отдаёт уже этот запуск — он за ним и уберёт.
            if state == .handed { $0.launch = launch }
        }
    }

    /// Связь оборвалась: был ли ответ, неизвестно — повтор пойдёт с тем же ключом. `told` — запрос ждал экран, и об ошибке
    /// он сказал сам: при следующем запуске не повторяем.
    func lostLine(_ id: String, told: Bool = false, now: Date = Date()) {
        edit(id, now: now) {
            if $0.state == .waiting { $0.state = .unclear }
            if told { $0.told = true }
        }
    }

    /// Сервер отказал, а показать это некому: запрос остаётся на диске, чтобы сказать и дать повторить. `topUp` — не хватило
    /// кредитов.
    func refused(_ id: String, words: String, topUp: Bool = false, now: Date = Date()) {
        edit(id, now: now) {
            $0.state = .unclear
            $0.refusal = words
            $0.needsTopUp = topUp
        }
    }

    /// Отказал сам сервер: ответа не будет, а кредиты он вернул. Ошибка на полпути (502, 504 без его слов) — не отказ:
    /// ответ мог успеть, и повтор пойдёт с прежним ключом.
    static func isRefusal(status: Int, body: Data) -> Bool {
        if (400..<500).contains(status), status != 408 { return true }
        return ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["error"] is String
    }

    /// Не хватило кредитов — «Пополнить» поможет. Тем же 402 сервер отвечает, когда цена выше согласованной (`ask_pay`): ничего
    /// не списано, а баланс ни при чём.
    static func isShort(status: Int, body: Data) -> Bool {
        status == 402 && ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["code"] as? String != "ask_pay"
    }

    /// Человеку сказали, что ответ ждёт или не дошёл.
    func told(_ id: String, now: Date = Date()) { edit(id, now: now) { $0.told = true } }

    @discardableResult
    private func edit(_ id: String, now: Date, _ change: (inout PaidTicket) -> Void) -> PaidTicket? {
        lock.lock(); defer { lock.unlock() }
        var all = read(now: now)
        guard let old = all[id] else { return nil }
        var ticket = old
        change(&ticket)
        guard ticket != old else { return ticket }
        guard write(ticket) else { return nil }
        all[id] = ticket
        loaded = all
        return ticket
    }

    /// Ответ разложили по местам, либо сервер отказал (тогда он вернул кредиты) — билет больше не нужен.
    func close(_ id: String, now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        var all = read(now: now)
        all[id] = nil
        loaded = all
        try? FileManager.default.removeItem(at: folder(id))
    }

    // MARK: Что лежит

    func ticket(_ id: String, now: Date = Date()) -> PaidTicket? {
        lock.lock(); defer { lock.unlock() }
        return read(now: now)[id]
    }

    func answer(_ id: String) -> Data? { try? Data(contentsOf: answerURL(id)) }

    /// Тело запроса: снимки для экрана, повтор с тем же ключом.
    func body(_ id: String) -> [String: Any]? {
        guard let data = try? Data(contentsOf: bodyURL(id)) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// Снимки из запроса, по порядку: экран показывает результат вместе с тем фото, по которому он сделан.
    func images(_ id: String) -> [Data] {
        let messages = body(id)?["messages"] as? [[String: Any]] ?? []
        return messages.compactMap { ($0["image"] as? String).flatMap { Data(base64Encoded: $0) } }
    }

    /// Ответы, которые ждут показа, старые сверху. `tool` и `object` — только этого экрана и объекта.
    func ready(tool: String? = nil, object: UUID? = nil, now: Date = Date()) -> [PaidTicket] {
        list(now: now) { ($0.state == .answered || ($0.state == .handed && $0.launch != launch))
            && (tool == nil || $0.tool == tool) && (object == nil || $0.owner.object == object) }
    }

    /// Запросы прошлых запусков, которые так и не ответили и о которых ещё не сказали. `alive` — те, чью загрузку iOS ещё
    /// ведёт: их ждём.
    func lost(alive: Set<String>, now: Date = Date()) -> [PaidTicket] {
        list(now: now) { ($0.state == .unclear || $0.state == .waiting && !alive.contains($0.id)) && $0.launch != launch && !$0.told }
    }

    /// Запросы прошлых запусков, которые ещё в пути.
    func travelling(_ alive: Set<String>, now: Date = Date()) -> [PaidTicket] {
        list(now: now) { $0.state == .waiting && $0.launch != launch && alive.contains($0.id) }
    }

    private func list(now: Date, _ fits: (PaidTicket) -> Bool) -> [PaidTicket] {
        lock.lock(); defer { lock.unlock() }
        return read(now: now).values.filter(fits).sorted { $0.sentAt < $1.sentAt }
    }

    // MARK: Метка содержания

    /// Одинакова у одинаковых запросов во всех запусках приложения. Ключи и согласованная цена — не содержание.
    static func mark(_ json: [String: Any]) -> String {
        var content = json
        for key in ["requestKey", "parentKey", "maxCredits"] { content[key] = nil }
        let data = (try? JSONSerialization.data(withJSONObject: content, options: [.sortedKeys])) ?? Data()
        return hash(data, seed: 14_695_981_039_346_656_037) + hash(data, seed: 1_099_511_628_211)
    }

    private static func hash(_ data: Data, seed: UInt64) -> String {
        var value = seed
        for byte in data { value = (value ^ UInt64(byte)) &* 1_099_511_628_211 }
        return String(value, radix: 36)
    }

    // MARK: Диск: PaidAnswers/<метка ключа>/ticket.json, body.json, answer.json

    private func folder(_ id: String) -> URL {
        root.appendingPathComponent(Self.hash(Data(id.utf8), seed: 14_695_981_039_346_656_037), isDirectory: true)
    }
    private func bodyURL(_ id: String) -> URL { folder(id).appendingPathComponent("body.json") }
    private func answerURL(_ id: String) -> URL { folder(id).appendingPathComponent("answer.json") }

    private func write(_ ticket: PaidTicket) -> Bool {
        let folder = folder(ticket.id)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(ticket) else { return false }
        return (try? data.write(to: folder.appendingPathComponent("ticket.json"), options: .atomic)) != nil
    }

    /// Все билеты; первый раз — с диска, заодно убирая просроченное и чужой мусор. Вызывать под замком.
    private func read(now: Date) -> [String: PaidTicket] {
        if let loaded { return loaded }
        let files = FileManager.default
        var all: [String: PaidTicket] = [:], isClosed = false
        for name in (try? files.contentsOfDirectory(atPath: root.path)) ?? [] {
            let folder = root.appendingPathComponent(name, isDirectory: true), note = folder.appendingPathComponent("ticket.json")
            let data = try? Data(contentsOf: note)
            // Билет есть, а прочитать его нельзя: iPhone включили и ещё не разблокировали. Это не мусор — за ответ заплачено.
            if data == nil, files.fileExists(atPath: note.path) { isClosed = true; continue }
            guard let data, let ticket = try? JSONDecoder().decode(PaidTicket.self, from: data), !expired(ticket, now: now) else {
                try? files.removeItem(at: folder)
                continue
            }
            all[ticket.id] = ticket
        }
        for old in all.values.sorted(by: { $0.sentAt < $1.sentAt }).prefix(max(0, all.count - Self.limit)) {
            all[old.id] = nil
            try? files.removeItem(at: folder(old.id))
        }
        // Закрытое прочитаем при следующем обращении.
        if !isClosed { loaded = all }
        return all
    }

    private func expired(_ ticket: PaidTicket, now: Date) -> Bool {
        guard ticket.state == .answered || ticket.state == .handed else { return now.timeIntervalSince(ticket.sentAt) > Self.keepWaiting }
        let keep = ticket.path == "v1/ai/price-estimate" ? Self.keepPrices : Self.keepAnswered
        return now.timeIntervalSince(ticket.answeredAt ?? ticket.sentAt) > keep
    }
}
