import Foundation

// MARK: - Адрес результата: куда ведёт «Открыть» на плашке готового и касание уведомления
//
// Не раздел, где готовое надо искать, а сам результат: эта смета, эта картинка, этот платёж. Адрес переживает перезапуск:
// лежит в списке готового (ReadyShelf), в уведомлении и в ссылке smetapro://result/<место>?id=…&part=…&object=….
// Если открывать нечего (удалили, другая версия) — раздел и честная подпись «К списку смет». Адрес задачи выводится
// из её номера, поэтому экранам, которые запускают ИИ, ничего сообщать не нужно. Только Foundation (Tests/ResultAddress);
// открывает ResultOpener (Core/ResultOpener.swift).

struct ResultAddress: Codable, Hashable, Sendable {
    enum Place: String, Codable, CaseIterable, Sendable {
        /// Смета по документам: id — номер.
        case estimate
        /// Картинка или видео в «Моих файлах»: id — «раздел/файл».
        case file
        /// Сохранённое — проверка сметы, счёт, размеры, цены, 3D‑модель: id — номер вещи в «Моих файлах» (`FileEntry.id`).
        case saved
        /// Последний рендер варианта дизайна: id — вариант.
        case render
        /// Комната с примеренной отделкой: id — комната.
        case roomLook
        /// Картинки и PDF варианта дизайна: id — вариант.
        case presentation
        /// «Дизайн по фото» со всеми вариантами: id — запись.
        case photoDesign
        /// Вариант дизайна в комнате: id — комната, part — вариант.
        case design
        /// Видеоролик прогулки: id — ключ прогулки.
        case film
        /// Прогулка с фото 360°: id — ключ облика комнат.
        case walk
        /// Дом снаружи: id — ключ, part — «360» или «photos».
        case house
        /// Прочитанный план по фото: object — чей.
        case planImage
        /// Сохранённый ответ ИИ, который ещё не показали: id — номер ответа.
        case answer
        /// Платёж: id — этап, object — объект.
        case payment
        /// Задача объекта: id.
        case task
        /// Закупка объекта: object.
        case shopping
        /// «Сравнить магазины»: цены на закупку объекта object.
        case shops
        /// Мои макеты дома: id — номер обмера, nil — весь список.
        case houseScans
        /// Обращение в поддержку, где ответил оператор: id.
        case ticket
        /// «Работы» объекта object — что сделал или спросил мастер: работа графика, замечание, отчёт, акт; id — номер записи.
        case work, remark, report, act
        /// Запрос цен, где мастер назвал свою: id.
        case priceRequest
        /// Фото и файлы объекта: object.
        case photos
        /// Что сейчас происходит с задачей (не получилось — причина и «Повторить»): id — номер задачи.
        case process
        /// Экран без своей вещи — куда ведёт совет: id — имя из `ResultAddress.screens`, part — комната, object — объект.
        case screen
        /// Честный раздел, когда самого результата нет: id — вид задачи (smeta, render, walk).
        case section
    }

    var place: Place
    var id: String?
    var part: String?
    var object: UUID?

    init(_ place: Place, id: String? = nil, part: String? = nil, object: UUID? = nil) {
        self.place = place
        self.id = id
        self.part = part
        self.object = object
    }

    /// Кнопка на плашке и на карточке процесса, русский ключ: что это за результат, сказано рядом — кнопка короткая.
    var button: String {
        switch place {
        case .film: return "Смотреть"
        case .design, .planImage, .ticket, .work, .remark, .report, .act, .priceRequest, .photos: return "Открыть"
        default: return title
        }
    }

    /// То же полностью — для озвучивания экрана: «Открыть дизайн».
    var title: String {
        switch place {
        case .estimate: return "Открыть смету"
        case .file, .render, .roomLook, .presentation, .photoDesign, .house: return "Смотреть"
        case .design: return "Открыть дизайн"
        case .film: return "Смотреть ролик"
        case .walk: return "Гулять"
        case .planImage: return "Открыть план"
        case .answer, .saved, .work, .remark, .report, .act, .priceRequest, .photos, .shops, .screen: return "Открыть"
        case .payment: return "Открыть платёж"
        case .task: return "Открыть задачу"
        case .shopping: return "Открыть закупку"
        case .houseScans: return id == nil ? "Открыть макеты" : "Открыть дом"
        case .ticket: return "Открыть обращение"
        case .process: return "Что случилось"
        case .section: return id == "smeta" ? "К списку смет" : "К рендерам"
        }
    }

    /// Экран с этим адресом показывает и `other`: тот же результат; комната без варианта (`part` nil) — любой свой вариант.
    func covers(_ other: ResultAddress?) -> Bool {
        guard let other else { return false }
        // У «Фото и файлов» и закупки номера нет — различает объект: чужие здесь не видны.
        if let object, let theirs = other.object, object != theirs, id == nil { return false }
        return self == other || (place == other.place && id == other.id && part == nil)
    }

    // MARK: Из номера задачи

    /// Номер задачи (`LiveProgress.start`) → её результат. nil — по номеру не узнать: рендер студии ложится в «Мои файлы»,
    /// его адрес сообщает конвейер рендера (`TaskCenter.attach`).
    static func of(task id: String) -> ResultAddress? {
        func rest(_ prefix: String) -> String? {
            guard id.hasPrefix(prefix), id.count > prefix.count else { return nil }
            return String(id.dropFirst(prefix.count))
        }
        if let key = rest("smeta-") { return ResultAddress(.estimate, id: key) }
        if let key = rest("roomdesign-") { return uuid(key).map { ResultAddress(.design, id: $0) } }
        if let key = rest("render-materials-") { return uuid(key).map { ResultAddress(.roomLook, id: $0) } }
        if id.hasPrefix("render-studio") { return nil }
        if let key = rest("render-") { return uuid(key).map { ResultAddress(.render, id: $0) } }
        if let key = rest("design-pres-") { return uuid(key).map { ResultAddress(.presentation, id: $0) } }
        if let key = rest("photodesign-") { return uuid(key).map { ResultAddress(.photoDesign, id: $0) } }
        if let key = rest("walk-") { return ResultAddress(.film, id: key) }
        if let key = rest("live360-") ?? rest("street360-") { return ResultAddress(.walk, id: key) }
        if let key = rest("house360-") { return ResultAddress(.house, id: key, part: "360") }
        if let key = rest("housephotos-") { return ResultAddress(.house, id: key, part: "photos") }
        if let key = rest("housepicture-") { return ResultAddress(.house, id: key, part: "picture") }
        if let key = rest("housescan-") { return ResultAddress(.houseScans, id: key) }
        if let key = rest("shops-") { return ResultAddress(.shops, object: UUID(uuidString: key)) }
        return nil
    }

    private static func uuid(_ text: String) -> String? { UUID(uuidString: text)?.uuidString }

    // MARK: Ссылка

    static let host = "result"

    /// smetapro://result/estimate?id=…&object=… — в уведомлении и в карточке на экране блокировки.
    var url: URL {
        var c = URLComponents()
        c.scheme = "smetapro"
        c.host = Self.host
        c.path = "/" + place.rawValue
        var query: [URLQueryItem] = []
        if let id { query.append(URLQueryItem(name: "id", value: id)) }
        if let part { query.append(URLQueryItem(name: "part", value: part)) }
        if let object { query.append(URLQueryItem(name: "object", value: object.uuidString)) }
        if !query.isEmpty { c.queryItems = query }
        return c.url ?? URL(fileURLWithPath: "/")
    }

    /// nil — не наша ссылка или место, которого эта версия не знает.
    init?(url: URL) {
        guard url.scheme?.lowercased() == "smetapro", let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.host?.lowercased() == Self.host,
              let word = parts.path.split(separator: "/").first, let place = Place(rawValue: String(word)) else { return nil }
        func value(_ name: String) -> String? {
            parts.queryItems?.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 }
        }
        self.init(place, id: value("id"), part: value("part"), object: value("object").flatMap(UUID.init(uuidString:)))
    }

    // MARK: Из уведомления

    /// Поле уведомления, где лежит ссылка.
    static let notificationKey = "result"
    /// Уведомление о готовой задаче: повторное (уточнился адрес) заменяет прежнее, а не добавляется.
    static func readyID(_ task: String) -> String { "ready-" + task }

    /// Куда ведёт касание уведомления: ссылка в нём или, у напоминаний без ссылки (в том числе поставленных прежней
    /// версией), номер: «task-…», «payment-<объект>-<этап>-day», «shopping-list-<объект>.json».
    static func notification(id: String, link: String?) -> ResultAddress? {
        if let link, let url = URL(string: link), let address = ResultAddress(url: url) { return address }
        func rest(_ prefix: String) -> String? { id.hasPrefix(prefix) ? String(id.dropFirst(prefix.count)) : nil }
        if let task = rest("ready-") { return of(task: task) ?? ResultAddress(.process, id: task) }
        // «<36 знаков задачи>-hour» — второе напоминание о том же приезде.
        if let key = rest("task-") ?? rest("maket.nikaHint.") { return uuid(String(key.prefix(36))).map { ResultAddress(.task, id: $0) } }
        if let key = rest("payment-"), key.count >= 73 {
            // «<36 знаков объекта>-<36 знаков этапа>-eve»
            let object = UUID(uuidString: String(key.prefix(36)))
            let stage = uuid(String(key.dropFirst(37).prefix(36)))
            return object.map { ResultAddress(.payment, id: stage, object: $0) }
        }
        if let key = rest("shopping-list-") {
            let name = key.hasSuffix(".json") ? String(key.dropLast(5)) : key
            return ResultAddress(.shopping, object: UUID(uuidString: name))
        }
        return nil
    }
}

// MARK: - Готовое, которое ещё не посмотрели

/// Одна готовая задача: что это, где и куда ведёт «Открыть».
struct ReadyResult: Codable, Identifiable, Equatable, Sendable {
    /// Номер задачи: сделали заново — запись одна.
    var id: String
    /// smeta | walk | render
    var kind: String
    /// Тексты уже переведены.
    var title: String
    var symbol: String
    var stage: String
    var place: String?
    var address: ResultAddress?
    var at: Date

    init(id: String, kind: String, title: String, symbol: String, stage: String, place: String? = nil, address: ResultAddress? = nil, at: Date) {
        self.id = id; self.kind = kind; self.title = title; self.symbol = symbol; self.stage = stage
        self.place = place; self.address = address; self.at = at
    }

    // Место, которого эта версия не знает, — не повод терять запись: откроем раздел.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? ""
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        symbol = (try? c.decodeIfPresent(String.self, forKey: .symbol)) ?? "checkmark"
        stage = (try? c.decodeIfPresent(String.self, forKey: .stage)) ?? ""
        place = (try? c.decodeIfPresent(String.self, forKey: .place)) ?? nil
        address = (try? c.decodeIfPresent(ResultAddress.self, forKey: .address)) ?? nil
        at = (try? c.decodeIfPresent(Date.self, forKey: .at)) ?? .distantPast
    }

    private enum CodingKeys: String, CodingKey { case id, kind, title, symbol, stage, place, address, at }
}

/// Полка готового: плашка «Рендер готов · Смотреть» ждёт, пока её не открыли или не закрыли, — и после перезапуска.
struct ReadyShelf: Equatable, Sendable {
    static let limit = 6
    /// Через три дня о готовом уже не напоминаем: оно лежит на своём месте.
    static let keep: TimeInterval = 3 * 86_400

    /// Старые сверху — как задачи на плашке: видна последняя.
    private(set) var items: [ReadyResult] = []

    init(_ items: [ReadyResult] = [], now: Date = Date()) {
        for item in items.sorted(by: { $0.at < $1.at }) { put(item, now: now) }
        prune(now: now)
    }

    mutating func put(_ item: ReadyResult, now: Date = Date()) {
        items.removeAll { $0.id == item.id }
        items.append(item)
        prune(now: now)
    }

    /// Адрес узнали позже (картинка ложится в «Мои файлы» после того, как кадр готов).
    @discardableResult
    mutating func setAddress(_ id: String, _ address: ResultAddress) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].address != address else { return false }
        items[index].address = address
        return true
    }

    /// Открыли или закрыли.
    @discardableResult
    mutating func remove(_ id: String) -> Bool {
        let before = items.count
        items.removeAll { $0.id == id }
        return items.count != before
    }

    private mutating func prune(now: Date) {
        items.removeAll { now.timeIntervalSince($0.at) > Self.keep }
        if items.count > Self.limit { items.removeFirst(items.count - Self.limit) }
    }

    // MARK: Диск

    private struct Lossy: Decodable {
        let item: ReadyResult?
        init(from decoder: Decoder) throws { item = try? ReadyResult(from: decoder) }
    }

    static func load(_ url: URL, now: Date = Date()) -> ReadyShelf {
        guard let data = try? Data(contentsOf: url), let list = try? JSONDecoder().decode([Lossy].self, from: data) else { return ReadyShelf(now: now) }
        return ReadyShelf(list.compactMap(\.item), now: now)
    }

    func save(_ url: URL) {
        guard !items.isEmpty else { try? FileManager.default.removeItem(at: url); return }
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
