import Foundation

// MARK: - Кто видит объект: люди по коду, ссылки и закрытие доступа
//
// Строка «Кто видит объект» открывала книгу телефонов мастеров. Здесь — настоящий ответ: кто вошёл по коду и когда был,
// какие ссылки ещё открываются и до какого дня, и что из этого закрывается прямо сейчас. Чистая логика: ответы сервера,
// отказы, очередь «Закроем, когда появится связь», возвращение по коду. Сеть и память — ObjectSync.swift, экран —
// Views/WhoSeesView.swift. Только Foundation: проверяется тестами (Tests/ObjectPeople).

/// Человек, который вошёл в объект по коду: видит и меняет всё.
struct ObjectPerson: Codable, Equatable, Identifiable {
    /// Короткая метка от сервера: по ней хозяин закрывает доступ. Номеров установок сервер не отдаёт.
    var id: String
    /// Как человек подписал себя; пусто — не подписал.
    var name: String = ""
    var owner = false
    var me = false
    /// Когда вошёл; nil — вошёл до того, как сервер стал это записывать.
    var joinedAt: Date?
    /// Когда его приложение последний раз обращалось к объекту.
    var seenAt: Date?
    /// До какого дня открыт доступ; nil — без срока.
    var until: Date? = nil

    /// Имя для списка: свой экран зовёт человека «Вы».
    var shownName: String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? "Без имени".tr : clean
    }
}

/// Ссылка, которая ещё открывается в браузере без приложения.
struct OpenLink: Codable, Equatable, Identifiable {
    /// Для кого и о чём ссылка — от этого зависит, что в ней видно.
    enum Kind: Equatable {
        /// Подрядчику по договору: работы, задачи и его платежи.
        case contractor
        /// Дизайнеру: комнаты, планы и материалы.
        case designer
        /// Наклейка на щиток: что внутри стен и чем отделано.
        case passport
        /// Мастеру: только его работы.
        case master(String)
        /// Объём работ по смете, без цен.
        case estimate
        /// Сводка прежней версии: для кого она, не записано.
        case summary
        case walk
        /// «Пусть выберет семья»: варианты дизайна и сердечки.
        case vote
        case model
        case prices
        /// Предложение заказчику с ценой и подписью.
        case proposal
        /// «Ссылка мастеру»: свои работы, и он присылает фото и отчёты.
        case crew(String)
        /// Сервер новее приложения: вид ссылки ему известен, нам — ещё нет.
        case other
    }

    var key: String
    /// Вид, как его называет сервер.
    var type: String = ""
    var title: String = ""
    /// Для кого: «contractor», «estimate» или имя мастера.
    var to: String?
    /// Сервер знает, что ссылка об этом объекте; false — сделана прежней версией, объект не записан.
    var bound = true
    var mine = true
    /// Кто сделал чужую ссылку (пусто — без имени) и закрыли ли ему доступ.
    var by: String?
    var byGone = false
    var canClose = true
    var createdAt: Date?
    /// До какого дня открывается; nil — без срока.
    var until: Date?
    /// Дольше этого дня ссылка не живёт, как ни продлевай; nil — предела нет (или его не назвал прежний сервер).
    var last: Date? = nil
    /// Сколько раз открывали; nil — у старой ссылки не считали.
    var opens: Int?
    var openedAt: Date?
    /// Запрос цен: сколько предложений пришло и выбран ли мастер.
    var bids: Int?
    var chosen = false
    /// Адрес — только у своей ссылки.
    var url: String?
    /// Объект знает только этот iPhone (запрос цен прежней версии): «закрыть всем» на сервере её не увидит.
    var boundHere = false
    /// Сервер, на котором она живёт (если серверов два).
    var host: String?
    /// Сервер умеет закрыть её в названный день.
    var limits: Bool? = nil

    var id: String { key }

    var kind: Kind {
        let who = (to ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch type {
        case "summary":
            switch who {
            case "": return .summary
            case Self.contractor: return .contractor
            case Self.estimate: return .estimate
            case Self.designer: return .designer
            default: return .master(who)
            }
        case "walk": return .walk
        case "vote": return .vote
        case "model": return .model
        case "prices": return .prices
        case "passport": return .passport
        case "proposal": return .proposal
        case "crew": return .crew(who.isEmpty ? title : who)
        default: return .other
        }
    }

    /// Значения `to`, которые приложение шлёт при создании ссылки (остальное — имя мастера).
    static let contractor = "contractor"
    static let estimate = "estimate"
    static let designer = "designer"

    /// Строка списка: кому или что.
    var name: String {
        switch kind {
        case .contractor: return "Подрядчику".tr
        case .designer: return "Дизайнеру".tr
        case .passport: return "Наклейка на щиток".tr
        case .master(let who), .crew(let who): return who.isEmpty ? "Мастеру".tr : String(format: "Мастеру: %@".tr, who)
        case .estimate: return "Список работ без цен".tr
        case .summary: return "Сводка по объекту".tr
        case .walk: return "Прогулка".tr
        case .vote: return "Выбор семьи".tr
        case .model: return "Модель в 3D".tr
        case .prices: return "Запрос цен".tr
        case .proposal: return "Предложение заказчику".tr
        case .other: return title.isEmpty ? "Ссылка".tr : title
        }
    }

    /// Что видит тот, кто её открыл, — простыми словами.
    var sees: String {
        switch kind {
        case .contractor: return "Видит работы, задачи и платежи по договору. Бюджета и трат там нет.".tr
        case .designer: return "Видит комнаты, планы и материалы. Денег там нет.".tr
        case .passport: return "Видно, что внутри стен и чем отделано. Адреса, имён и денег там нет.".tr
        case .master: return "Видит только свои работы. Денег там нет.".tr
        case .crew: return "Видит только свои работы, присылает фото и отчёты. Денег там нет.".tr
        case .estimate: return "Видит работы и объёмы. Цен там нет.".tr
        case .summary: return "Видит комнаты и список работ. Что именно — откройте и посмотрите.".tr
        case .walk: return "Видит рендеры комнат. Размеров и денег там нет.".tr
        case .vote: return "Видит варианты дизайна с примерной ценой и ставит сердечки.".tr
        case .model: return "Видит модель и может её скачать. Денег там нет.".tr
        case .prices: return "Видит список работ и объёмы. Ваших цен там нет.".tr
        case .proposal: return "Видит цену, сроки, платежи и комнату в 3D. Расчёта и наценки там нет.".tr
        case .other: return "Только смотрит, ничего не меняет.".tr
        }
    }

    /// Номер запроса цен — из адреса: по нему приложение помнит, для какого объекта собирали цены.
    var tenderID: String? {
        guard type == "prices", let url, let last = url.split(separator: "/").last else { return nil }
        return String(last.prefix { $0 != "#" && $0 != "?" })
    }
}

/// Что знаем об одном объекте: последний ответ сервера.
struct AccessSnapshot: Codable, Equatable {
    var code: String?
    /// Я — хозяин. Без кода объект только мой.
    var owner = true
    var people: [ObjectPerson] = []
    /// Прежний сервер людей не называет — только сколько их вместе со мной.
    var count: Int?
    var links: [OpenLink] = []
    /// Сервер называет людей и закрывает по одному; false — прежний: только код, число участников и «закрыть всем».
    var detailed = true
    /// Сервер показывает ссылки; false — прежний: они доживают свой срок, и сказать о них нечего; nil — ещё не спрашивали.
    var linksKnown: Bool?
    /// До какого дня работают старые ссылки, у которых хозяин не записан; nil — таких нет.
    var unsignedUntil: Date?
    var at = Date()

    var me: ObjectPerson? { people.first(where: \.me) }
    var others: [ObjectPerson] { people.filter { !$0.me } }
    /// Сколько человек, кроме меня.
    var othersCount: Int { detailed ? others.count : max(0, (count ?? 1) - 1) }
}

/// Доступ к объекту закончился: хозяин закрыл его мне, всем, вышел названный день, или объекта на сервере больше нет.
struct LostAccess: Codable, Equatable {
    enum Reason: String, Codable { case removed, closed, expired, gone }
    var reason: Reason
    var at: Date
    var code: String
    /// Код был мой: объект мой же и остался.
    var owner = false
    /// Человеку уже сказали.
    var told = false

    /// Заголовок и пояснение — в окне и на экране.
    var title: String {
        if owner { return "Код больше не работает".tr }
        switch reason {
        case .removed, .closed: return "Хозяин закрыл доступ".tr
        case .expired: return "Время доступа вышло".tr
        case .gone: return "Общий доступ закончился".tr
        }
    }

    func text(object name: String) -> String {
        if owner { return String(format: "Объект «%@» у вас, но другие больше не видят изменений. Пригласите их заново.".tr, name) }
        if reason == .expired { return String(format: "Попросите у хозяина новый код — и объект «%@» снова откроется. Всё, что в нём было, осталось на этом iPhone.".tr, name) }
        return String(format: "Объект «%@» больше не обновляется, и ваших правок хозяин не увидит. Всё, что в нём было, осталось на этом iPhone — эту копию видите только вы.".tr, name)
    }
}

// MARK: - Закрытие доступа

/// Что закрываем. Пока сервер не подтвердил, на экране не «закрыто», а «Закроем, когда появится связь».
struct AccessClosing: Codable, Equatable, Identifiable {
    enum Kind: String, Codable {
        /// Один человек, одна ссылка.
        case person, link
        /// Всем: люди и ссылки этого объекта.
        case everyone
        /// Самому выйти из чужого объекта.
        case leave
    }

    var id = UUID()
    var kind: Kind
    var object: UUID?
    var code: String?
    /// Метка человека или ссылки.
    var target: String?
    /// Кого или что закрываем: «Анна», «Прогулка», имя объекта.
    var title: String
    var host: String?
    var asked = Date()
    /// Уже пробовали — связи не было. До первой попытки на экране «Закрываем…», после — «Закроем, когда появится связь».
    var waited = false
}

/// Закрыли — и сервер это подтвердил: строка «Доступ закрыт: Анна» на экране.
struct ClosedAccess: Codable, Equatable, Identifiable {
    var id = UUID()
    var kind: AccessClosing.Kind
    var object: UUID?
    var title: String
    var at: Date
}

/// Почему сервер отказал: что делать приложению. Текст для человека присылает сам сервер.
enum AccessRefusal: Equatable {
    /// Хозяин закрыл доступ мне; всем; объекта с таким кодом нет.
    case removed, closed, gone
    /// Доступ был до названного дня, и день прошёл.
    case expired
    /// Код сменили, а я ещё не участник.
    case codeChanged
    /// Код верный, но этой установки среди участников нет (новый телефон без переноса).
    case notMember
    case notOwner
    /// Под этим кодом другой объект.
    case otherObject
    /// Такого человека в объекте уже нет.
    case unknownPerson
    /// Прежний сервер: такого запроса он не знает.
    case notSupported
    /// Объект перерос предел сервера.
    case tooBig
    /// Занят или не отвечает — повторить позже.
    case busy
    case other

    /// Причину новый сервер называет сам (`code`); прежний отличает только кодом ответа и текстом.
    static func read(status: Int, json: [String: Any]) -> AccessRefusal {
        switch json["code"] as? String {
        case "removed": return json["why"] as? String == "expired" ? .expired : .removed
        case "closed": return .closed
        case "not_found": return .gone
        case "code_changed": return .codeChanged
        case "not_member": return .notMember
        case "not_owner": return .notOwner
        case "other_object": return .otherObject
        case "no_person": return .unknownPerson
        default: break
        }
        if status == 429 || status >= 500 || status == 0 { return .busy }
        if status == 413 { return .tooBig }
        let text = json["error"] as? String ?? ""
        if status == 404 { return text.contains("кодом") || text.contains("код объекта") ? .gone : .notSupported }
        if status == 403, text.contains("по коду") { return .notMember }
        return .other
    }

    /// Доступ к общему объекту закончился — и почему.
    var lost: LostAccess.Reason? {
        switch self {
        case .removed: return .removed
        case .closed: return .closed
        case .expired: return .expired
        case .gone, .codeChanged, .otherObject: return .gone
        default: return nil
        }
    }
}

/// Чем кончилась попытка закрыть.
enum ClosingResult: Equatable {
    case done
    /// Нет связи или сервер занят: повторится само.
    case wait
    /// Сервер отказал: повторять бесполезно, человеку — причина.
    case refused
}

/// Всё, что приложение помнит о доступе: последние списки, очередь закрытий, где доступ закончился.
struct AccessBook: Codable, Equatable {
    var lists: [String: AccessSnapshot] = [:]
    var closings: [AccessClosing] = []
    var closed: [ClosedAccess] = []
    var lost: [String: LostAccess] = [:]
    /// Объекты, которые были общими, а теперь сами по себе: когда сделан последний снимок, который дошёл до сервера.
    var parted: [String: Date] = [:]
    /// Последняя смета объекта: сумма и дата — у кого бы ни лежал её файл (SharedObject.swift).
    var estimates: [String: EstimateNote] = [:]
    /// Сроки, которые соблюдает этот iPhone: сервер прежней версии сам не закроет.
    var terms: [LocalTerm] = []

    init() {}

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        // Не прочитался один раздел — остальные целы: очередь закрытий важнее списков.
        lists = (try? box.decode([String: AccessSnapshot].self, forKey: .lists)) ?? [:]
        closings = (try? box.decode([AccessClosing].self, forKey: .closings)) ?? []
        closed = (try? box.decode([ClosedAccess].self, forKey: .closed)) ?? []
        lost = (try? box.decode([String: LostAccess].self, forKey: .lost)) ?? [:]
        parted = (try? box.decode([String: Date].self, forKey: .parted)) ?? [:]
        estimates = (try? box.decode([String: EstimateNote].self, forKey: .estimates)) ?? [:]
        terms = (try? box.decode([LocalTerm].self, forKey: .terms)) ?? []
    }

    /// Поставить в очередь. То же самое второй раз не ставится; «всем» забирает с собой людей и ссылки этого объекта.
    @discardableResult
    mutating func ask(_ closing: AccessClosing) -> AccessClosing {
        if let same = closings.first(where: { $0.kind == closing.kind && $0.object == closing.object && $0.code == closing.code && $0.target == closing.target }) { return same }
        if closing.kind == .everyone || closing.kind == .leave, closing.object != nil {
            closings.removeAll { $0.object == closing.object }
        }
        closings.append(closing)
        return closing
    }

    /// Передумали, пока связи не было.
    mutating func cancel(_ id: UUID) { closings.removeAll { $0.id == id } }

    /// Ответ сервера на закрытие: подтверждено — строка «Доступ закрыт», отказ — из очереди вон, нет связи — ждёт вся очередь.
    mutating func settle(_ closing: AccessClosing, _ result: ClosingResult, now: Date = Date()) {
        guard result != .wait else {
            for index in closings.indices { closings[index].waited = true }
            return
        }
        closings.removeAll { $0.id == closing.id }
        guard result == .done else { return }
        closed.removeAll { now.timeIntervalSince($0.at) > 7 * 86_400 }
        closed.insert(ClosedAccess(kind: closing.kind, object: closing.object, title: closing.title, at: now), at: 0)
        guard let object = closing.object, var list = lists[object.uuidString] else { return }
        // До нового списка с сервера — без того, что уже закрыто.
        switch closing.kind {
        case .person: list.people.removeAll { $0.id == closing.target }
        case .link: list.links.removeAll { $0.key == closing.target }
        case .everyone:
            list.people = []
            list.links.removeAll(where: \.bound)
            list.code = nil
            list.owner = true
            list.count = nil
        case .leave:
            list.people = []
            list.links.removeAll { !$0.mine }
            list.code = nil
            list.owner = true
            list.count = nil
        }
        lists[object.uuidString] = list
    }

    // MARK: Сроки

    /// Срок соблюдает этот iPhone; nil — снят.
    mutating func keep(_ term: LocalTerm?, target: String) {
        terms.removeAll { $0.target == target }
        if let term { terms.append(term) }
    }

    /// День прошёл: кого закрыть. Второй раз не вернутся.
    mutating func due(now: Date = Date()) -> [AccessClosing] {
        let over = terms.filter { $0.until <= now }
        terms.removeAll { $0.until <= now }
        return over.map { AccessClosing(kind: $0.kind, object: $0.object, target: $0.target, title: $0.title, host: $0.host) }
    }

    /// Ждёт ли этот человек или ссылка закрытия.
    func waiting(_ target: String, object: UUID) -> AccessClosing? {
        closings.first { $0.object == object && ($0.target == target || $0.kind == .everyone) }
    }

    func waitingForAll(_ object: UUID) -> AccessClosing? { closings.first { $0.object == object && ($0.kind == .everyone || $0.kind == .leave) } }
}

// MARK: - Правила и слова

enum ObjectPeople {
    /// Ответ сервера на попытку закрыть → что дальше. `refusal` — nil, если сервер ответил согласием.
    static func result(_ kind: AccessClosing.Kind, _ refusal: AccessRefusal?) -> ClosingResult {
        guard let refusal else { return .done }
        switch refusal {
        case .busy: return .wait
        // Объекта на сервере уже нет, человек уже вышел, нас самих там нет — закрывать нечего: доступа и так нет.
        case .removed, .closed, .gone, .expired, .codeChanged, .notMember, .unknownPerson, .otherObject: return .done
        // Прежний сервер закрывает только всем сразу; его «не знаю такого» про ссылки «всем» не мешает.
        case .notSupported: return kind == .everyone || kind == .leave ? .done : .refused
        case .notOwner, .tooBig, .other: return .refused
        }
    }

    // MARK: Ответы сервера

    /// Время с сервера: «2026-12-22T20:42:08.800Z».
    static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        let exact = ISO8601DateFormatter()
        exact.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return exact.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }

    /// Люди из ответа сервера; nil — сервер их не называет (прежний).
    static func people(_ json: [String: Any]) -> [ObjectPerson]? {
        guard let list = json["people"] as? [[String: Any]] else { return nil }
        return list.compactMap { item in
            guard let id = item["id"] as? String, !id.isEmpty else { return nil }
            return ObjectPerson(id: id, name: item["name"] as? String ?? "", owner: item["owner"] as? Bool ?? false,
                                me: item["me"] as? Bool ?? false, joinedAt: date(item["joinedAt"]), seenAt: date(item["seenAt"]), until: date(item["until"]))
        }
    }

    /// Живые ссылки из ответа сервера; nil — сервер их не показывает (прежний).
    static func links(_ json: [String: Any], host: String? = nil) -> [OpenLink]? {
        guard let list = json["links"] as? [[String: Any]] else { return nil }
        return list.compactMap { item in
            guard let key = item["key"] as? String, !key.isEmpty else { return nil }
            var link = OpenLink(key: key)
            link.type = item["kind"] as? String ?? ""
            link.title = item["title"] as? String ?? ""
            link.to = item["to"] as? String
            link.bound = item["bound"] as? Bool ?? true
            link.mine = item["mine"] as? Bool ?? false
            let maker = item["by"] as? [String: Any]
            link.by = maker.map { $0["name"] as? String ?? "" }
            link.byGone = maker?["gone"] as? Bool ?? false
            link.canClose = item["canClose"] as? Bool ?? false
            link.createdAt = date(item["createdAt"])
            link.until = date(item["until"])
            link.last = date(item["last"])
            link.opens = (item["opens"] as? NSNumber)?.intValue
            link.openedAt = date(item["openedAt"])
            link.bids = (item["bids"] as? NSNumber)?.intValue
            link.chosen = item["chosen"] as? Bool ?? false
            link.url = item["url"] as? String
            link.limits = item["limits"] as? Bool ?? false
            link.host = host
            return link
        }
    }

    /// Ссылки этого объекта. Запрос цен прежней версии приложение узнаёт само: оно помнит, для какого объекта собирало цены
    /// (`tenderObject`), и чужой в список не пускает.
    static func links(_ all: [OpenLink], of object: UUID, tenderObject: (String) -> UUID?) -> [OpenLink] {
        all.compactMap { link in
            guard !link.bound, let id = link.tenderID, let own = tenderObject(id) else { return link }
            guard own == object else { return nil }
            var known = link
            known.bound = true
            known.boundHere = true
            return known
        }
    }

    // MARK: Вход по коду

    /// Что делать с объектом, который открывают по коду, если такой уже есть на этом iPhone.
    enum Entrance: Equatable {
        /// Такого нет — просто открыть. Есть и связан с этим же кодом — слить правки.
        case open, merge
        /// Есть, но давно сам по себе (доступ закрывали, выходили): общий берём как есть, свои правки в него не вливаем —
        /// иначе всё, что человек менял «для себя», разошлось бы по чужим телефонам. Было что менять — своя копия рядом.
        case adopt(keepCopy: Bool)
        /// Этот же объект уже открыт под другим кодом: смешать их нельзя.
        case otherCode
    }

    /// `connected` — код этого объекта на iPhone; `current` — нынешний код того же общего объекта, если он сменился.
    static func entrance(exists: Bool, connected: String?, entered: String, current: String?, changed: Bool) -> Entrance {
        guard exists else { return .open }
        if let connected {
            return connected == entered || current == entered ? .merge : .otherCode
        }
        return .adopt(keepCopy: changed)
    }

    /// Есть ли на этом iPhone правки, которых в общем объекте нет: сделаны после последней отправки (`since`), и такой же
    /// отметки у общего нет. Чужая правка с часов, ушедших вперёд, сюда не попадает: её отметка есть в общем. Когда
    /// отправляли, неизвестно — считаем своё, что новее общего.
    static func unsent(stamps: [String: Date], deleted: [String: Date], sharedStamps: [String: Date], sharedDeleted: [String: Date], since: Date?) -> Bool {
        func news(_ mine: [String: Date], _ shared: [String: Date]) -> Bool {
            mine.contains { key, date in
                let ahead = date.timeIntervalSince(shared[key] ?? .distantPast)
                guard let since else { return ahead > 0.001 }
                return date > since && abs(ahead) > 0.001
            }
        }
        return news(stamps, sharedStamps) || news(deleted, sharedDeleted)
    }

    /// Имя для участников: одной строкой, до 40 знаков — как хранит сервер.
    static func cleanName(_ text: String) -> String {
        String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(40))
    }

    // MARK: Слова

    /// «Только вы» · «Вы и ещё 2».
    static func headline(others: Int) -> String {
        others > 0 ? String(format: "Вы и ещё %lld".tr, others) : "Только вы".tr
    }

    /// Одна строка о доступе для других экранов: «Только вы», «Вы и ещё 2 · ссылок: 3». Пока списка не было, говорим только
    /// то, что знаем: «Открыт по коду» — или о чём этот список.
    static func summary(code: String?, _ list: AccessSnapshot?) -> String {
        guard let list, code == nil ? list.linksKnown != nil : list.code != nil else {
            return code == nil ? "по коду и по ссылкам".tr : "Открыт по коду".tr
        }
        let people = headline(others: code == nil ? 0 : list.othersCount), links = list.links.filter(\.bound).count
        return links > 0 ? people + " · " + String(format: "ссылок: %lld".tr, links) : people
    }

    /// Когда: «только что», «сегодня в 14:20», «вчера в 9:05», «12 декабря», «12 декабря 2025».
    static func when(_ date: Date, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        if abs(now.timeIntervalSince(date)) < 120 { return "только что".tr }
        var time = Date.FormatStyle(date: .omitted, time: .shortened)
        time.locale = locale
        time.timeZone = calendar.timeZone
        if calendar.isDate(date, inSameDayAs: now) { return String(format: "сегодня в %@".tr, date.formatted(time)) }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return String(format: "вчера в %@".tr, date.formatted(time))
        }
        return day(date, now: now, calendar: calendar, locale: locale)
    }

    /// День без времени: «21 января», в другом году — с годом.
    static func day(_ date: Date, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        var style = Date.FormatStyle.dateTime.day().month(.wide)
        if !calendar.isDate(date, equalTo: now, toGranularity: .year), abs(date.timeIntervalSince(now)) > 200 * 86_400 { style = style.year() }
        style.locale = locale
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    /// Вторая строка о человеке: когда был и с какого дня в объекте. Пусто — сервер этого ещё не записал.
    static func presence(_ person: ObjectPerson, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        var parts: [String] = []
        if let seen = person.seenAt {
            parts.append(String(format: "Последний раз: %@".tr, when(seen, now: now, calendar: calendar, locale: locale)))
        }
        if let joined = person.joinedAt {
            parts.append(String(format: "в объекте с %@".tr, day(joined, now: now, calendar: calendar, locale: locale)))
        }
        guard let first = parts.first else { return "" }
        return ([first.prefix(1).uppercased() + first.dropFirst()] + parts.dropFirst()).joined(separator: " · ")
    }

    /// Вторая строка о ссылке: до какого дня и открывали ли.
    static func life(_ link: OpenLink, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        var parts: [String] = []
        if let until = link.until {
            parts.append(String(format: "До %@".tr, day(until, now: now, calendar: calendar, locale: locale)))
        } else {
            parts.append("Без срока".tr)
        }
        if let opened = link.openedAt {
            parts.append(String(format: "открывали %@".tr, when(opened, now: now, calendar: calendar, locale: locale)))
        } else if link.opens == 0 {
            parts.append("ещё не открывали".tr)
        }
        if let bids = link.bids, bids > 0 { parts.append(String(format: "предложений: %lld".tr, bids)) }
        return parts.joined(separator: " · ")
    }
}
