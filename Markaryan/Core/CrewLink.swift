import Foundation

// MARK: - «Ссылка мастеру»: ответы мастера из браузера становятся обычными записями объекта
//
// Мастер открывает страницу /b/<ключ> в телефоне — без приложения и регистрации — и присылает фото и сообщения, отмечает
// «Готово, принимайте» и «Исправил». Сервер отдаёт его ответы событиями по порядку номеров. Здесь — что объект помнит о
// ссылке, разбор событий и правила, во что каждое превращается: отчёт мастера за день, сданная работа, исправленное
// замечание. И обратная дорога: что именно уходит на страницу мастера (`CrewContent`) — в ней нет полей для денег.
//
// Каждый ответ записывается ровно один раз: номер последнего (`CrewLink.seen`) меняется вместе с самими записями и лежит в
// том же объекте, поэтому сохраняются они только вместе. Повтор, обрыв связи и закрытое на полпути приложение ничего не
// задваивают. Слова записываются сразу, а фото качаются следом: их номера в записях стоят с самого начала.
// Сеть — CrewInbox.swift, действия над объектом — AppStore+Crew.swift, экран — Views/CrewLinkView.swift.
// Только Foundation: проверяется тестами (Tests/CrewLink).

/// Ссылка на одного мастера. Лежит в объекте (`ObjectWorks.links`): второй участник видит, что она есть.
struct CrewLink: Codable, Identifiable, Equatable {
    var id = UUID()
    /// Ключ на сервере — конец адреса страницы.
    var key: String
    /// Адрес страницы целиком — его и отправляют.
    var url: String
    /// Участник команды объекта.
    var workerID: UUID
    var worker: String
    /// Язык страницы: тот, на котором ссылку сделали. Хозяин сменит язык телефона — страница мастера останется прежней.
    var lang = "ru"
    var createdAt = Date()
    /// До какого номера ответы мастера уже в объекте.
    var seen = 0
    /// Закрыли: страница больше не открывается.
    var closedAt: Date?

    init(id: UUID = UUID(), key: String, url: String, workerID: UUID, worker: String, lang: String = "ru", createdAt: Date = Date(), seen: Int = 0) {
        self.id = id; self.key = key; self.url = url; self.workerID = workerID; self.worker = worker
        self.lang = lang; self.createdAt = createdAt; self.seen = seen
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Без ключа и мастера это не ссылка — запись пропустится, остальные останутся.
        key = try c.decode(String.self, forKey: .key)
        workerID = try c.decode(UUID.self, forKey: .workerID)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? CrewLink.stableID("link", key)
        url = (try? c.decodeIfPresent(String.self, forKey: .url)) ?? ""
        worker = (try? c.decodeIfPresent(String.self, forKey: .worker)) ?? ""
        lang = (try? c.decodeIfPresent(String.self, forKey: .lang)) ?? "ru"
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? Date()
        seen = (try? c.decodeIfPresent(Int.self, forKey: .seen)) ?? 0
        closedAt = (try? c.decodeIfPresent(Date.self, forKey: .closedAt)) ?? nil
    }

    private enum CodingKeys: String, CodingKey { case id, key, url, workerID, worker, lang, createdAt, seen, closedAt }

    var isOpen: Bool { closedAt == nil }

    /// Та же страница глазами хозяина: «открывал» не отмечается, отправить с неё нельзя.
    var previewURL: String { url + "?see=1" }

    /// Готовое сообщение мастеру: что это и что делать.
    func words(object: String) -> String {
        String(format: "%@, здесь ваши работы и замечания по объекту «%@». Откройте на телефоне: оттуда можно прислать фото и отметить «Готово». Приложение не нужно.".tr, worker, object)
    }

    func invitation(object: String) -> String { words(object: object) + "\n" + url }

    /// Номер отчёта мастера за день: дополняем один и тот же, сколько бы раз за день он ни писал.
    func reportID(on day: Date, calendar: Calendar) -> UUID {
        let d = calendar.dateComponents([.year, .month, .day], from: day)
        return Self.stableID("report", id.uuidString, "\(d.year ?? 0)-\(d.month ?? 0)-\(d.day ?? 0)")
    }

    /// Номер фото мастера в объекте — свой, а не присланный: чужой номер не заденет фото, которые в объекте уже есть.
    func photoID(_ source: UUID) -> UUID { Self.stableID("photo", id.uuidString, source.uuidString) }

    /// Из одних и тех же слов — один и тот же номер: повтор находит прежнюю запись, а не заводит вторую.
    static func stableID(_ parts: String...) -> UUID {
        var a: UInt64 = 0xcbf2_9ce4_8422_2325, b: UInt64 = 0x9ae1_6a3b_2f90_404f
        for byte in parts.joined(separator: "|").utf8 {
            a = (a ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
            b = (b ^ UInt64(byte) ^ (a >> 32)) &* 0x9e37_79b9_7f4a_7c15
        }
        a ^= a >> 33; a = a &* 0xff51_afd7_ed55_8ccd; a ^= a >> 33
        b ^= b >> 33; b = b &* 0xc4ce_b9fe_1a85_ec53; b ^= b >> 33
        var r: [UInt8] = []
        for word in [a, b] {
            for index in 0..<8 {
                let shift = UInt64(56 - 8 * index)
                r.append(UInt8(truncatingIfNeeded: word >> shift))
            }
        }
        // Версия и вид — как у обычных номеров.
        r[6] = (r[6] & 0x0f) | 0x80
        r[8] = (r[8] & 0x3f) | 0x80
        let bytes: uuid_t = (r[0], r[1], r[2], r[3], r[4], r[5], r[6], r[7], r[8], r[9], r[10], r[11], r[12], r[13], r[14], r[15])
        return UUID(uuid: bytes)
    }
}

/// Работа или задача, которую мастер сдал по ссылке: «Готово, принимайте». Закроется она, только когда хозяин примет.
struct Handover: Codable, Identifiable, Equatable {
    enum Status: String, Codable {
        /// Ждёт хозяина.
        case sent
        /// Принята: работа закрыта.
        case accepted
        /// «Ещё не готово»: мастер видит, что поправить, и сдаст снова.
        case returned
    }

    /// Номер самой работы графика или задачи.
    var id: UUID
    var isTask = false
    var workerID: UUID?
    var worker = ""
    var status: Status = .sent
    /// Когда сдал.
    var at: Date
    /// Что написал мастер.
    var note = ""
    /// Фото объекта (`ProjectPhoto`).
    var photos: [UUID] = []
    var acceptedAt: Date?
    var returnedAt: Date?
    /// Что поправить — это увидит мастер.
    var returnNote = ""

    init(id: UUID, isTask: Bool = false, workerID: UUID? = nil, worker: String = "", at: Date, note: String = "", photos: [UUID] = []) {
        self.id = id; self.isTask = isTask; self.workerID = workerID; self.worker = worker; self.at = at; self.note = note; self.photos = photos
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        isTask = (try? c.decodeIfPresent(Bool.self, forKey: .isTask)) ?? false
        workerID = (try? c.decodeIfPresent(UUID.self, forKey: .workerID)) ?? nil
        worker = (try? c.decodeIfPresent(String.self, forKey: .worker)) ?? ""
        status = (try? c.decodeIfPresent(Status.self, forKey: .status)) ?? .sent
        at = (try? c.decodeIfPresent(Date.self, forKey: .at)) ?? Date()
        note = (try? c.decodeIfPresent(String.self, forKey: .note)) ?? ""
        photos = (try? c.decodeIfPresent([UUID].self, forKey: .photos)) ?? []
        acceptedAt = (try? c.decodeIfPresent(Date.self, forKey: .acceptedAt)) ?? nil
        returnedAt = (try? c.decodeIfPresent(Date.self, forKey: .returnedAt)) ?? nil
        returnNote = (try? c.decodeIfPresent(String.self, forKey: .returnNote)) ?? ""
    }

    private enum CodingKeys: String, CodingKey {
        case id, isTask, workerID, worker, status, at, note, photos, acceptedAt, returnedAt, returnNote
    }

    /// Ждёт хозяина: принять или вернуть.
    var waits: Bool { status == .sent }
}

// MARK: - Что приходит с сервера

/// Один ответ мастера.
struct CrewEvent: Decodable, Equatable {
    enum Kind: String {
        /// Фото и сообщение: «Что сделали», «Что нужно от хозяина».
        case report
        /// «Готово, принимайте».
        case done
        /// «Исправил».
        case fixed
        /// Передумал: отменил «Готово» или «Исправил».
        case undo
    }

    struct Photo: Decodable, Equatable {
        var id: UUID
        /// Сервер это фото уже удалил: забирать нечего.
        var gone = false
    }

    var n: Int
    var kind: Kind
    var at: Date
    var job: UUID?
    var fix: UUID?
    /// Как работа или замечание назывались у мастера: в объекте их могли убрать, пока он был без связи.
    var title = ""
    var text = ""
    var needs = ""
    /// Мастер писал на своём языке: `text` и `needs` — перевод, здесь — его слова.
    var said = ""
    var photos: [Photo] = []

    init(n: Int, kind: Kind, at: Date, job: UUID? = nil, fix: UUID? = nil, title: String = "", text: String = "", needs: String = "", photos: [UUID] = []) {
        self.n = n; self.kind = kind; self.at = at; self.job = job; self.fix = fix
        self.title = title; self.text = text; self.needs = needs; self.photos = photos.map { Photo(id: $0) }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        n = try c.decode(Int.self, forKey: .n)
        // Незнакомый вид из новой версии сервера: слова и фото из него всё равно не потеряем.
        kind = (try? c.decode(String.self, forKey: .kind)).flatMap(Kind.init(rawValue:)) ?? .report
        at = (try? c.decode(String.self, forKey: .at)).flatMap(CrewTime.date) ?? Date()
        job = c.id(.job)
        fix = c.id(.fix)
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        text = (try? c.decodeIfPresent(String.self, forKey: .text)) ?? ""
        needs = (try? c.decodeIfPresent(String.self, forKey: .needs)) ?? ""
        said = (try? c.decodeIfPresent(String.self, forKey: .said)) ?? ""
        photos = (try? c.decodeIfPresent([Photo].self, forKey: .photos)) ?? []
        // Перевёл сервер: рядом остаются слова мастера — спорное место можно проверить.
        if !said.isEmpty {
            let own = String(format: "Мастер написал: %@".tr, said)
            if text.isEmpty { needs += "\n" + own } else { text += "\n" + own }
        }
    }

    private enum CodingKeys: String, CodingKey { case n, kind, at, job, fix, title, text, needs, said, photos }

    /// Сообщение по строкам: каждая — своя строка «Сделано».
    var lines: [String] {
        text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

extension CrewEvent.Photo {
    private enum CodingKeys: String, CodingKey { case id, gone }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        gone = (try? c.decodeIfPresent(Bool.self, forKey: .gone)) ?? false
    }
}

private extension KeyedDecodingContainer {
    func id(_ key: Key) -> UUID? { ((try? decodeIfPresent(String.self, forKey: key)) ?? nil).flatMap(UUID.init(uuidString:)) }
}

enum CrewTime {
    /// «сегодня, 14:20», «вчера, 9:05», «17 дек., 14:20».
    static func words(_ date: Date, now: Date = Date(), calendar: Calendar = .current, time: (Date) -> String = { $0.formatted(date: .omitted, time: .shortened) }) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days == 0 { return String(format: "сегодня, %@".tr, time(date)) }
        if days == 1 { return String(format: "вчера, %@".tr, time(date)) }
        return WorksWaiting.day(date) + ", " + time(date)
    }

    /// Время сервера: «2026-12-21T14:20:31.512Z», с долями секунды и без.
    static func date(_ text: String) -> Date? {
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = format.date(from: text) { return date }
        format.formatOptions = [.withInternetDateTime]
        return format.date(from: text)
    }
}

/// Ссылка глазами сервера: открывал ли её мастер, и новые ответы.
struct CrewReply: Decodable, Equatable {
    var key: String
    /// Сервер ссылку не знает: закрыта, истекла или сделана на другом телефоне.
    var closed = false
    var url = ""
    var object = ""
    var master = ""
    /// Когда мастер открывал страницу в последний раз; nil — ещё не открывал.
    var openedAt: Date?
    var opens = 0
    /// Номер последнего ответа и до какого мы подтвердили запись.
    var last = 0
    var saved = 0
    var events: [CrewEvent] = []
    /// Ответов больше, чем поместилось: спросить ещё раз.
    var more = false

    init(key: String, closed: Bool = false, last: Int = 0, saved: Int = 0, events: [CrewEvent] = []) {
        self.key = key; self.closed = closed; self.last = last; self.saved = saved; self.events = events
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .id)
        closed = (try? c.decodeIfPresent(Bool.self, forKey: .closed)) ?? false
        url = (try? c.decodeIfPresent(String.self, forKey: .url)) ?? ""
        object = (try? c.decodeIfPresent(String.self, forKey: .object)) ?? ""
        master = (try? c.decodeIfPresent(String.self, forKey: .master)) ?? ""
        openedAt = ((try? c.decodeIfPresent(String.self, forKey: .openedAt)) ?? nil).flatMap(CrewTime.date)
        opens = (try? c.decodeIfPresent(Int.self, forKey: .opens)) ?? 0
        last = (try? c.decodeIfPresent(Int.self, forKey: .last)) ?? 0
        saved = (try? c.decodeIfPresent(Int.self, forKey: .saved)) ?? 0
        events = (try? c.decodeIfPresent([CrewEvent].self, forKey: .events)) ?? []
        more = (try? c.decodeIfPresent(Bool.self, forKey: .more)) ?? false
    }

    private enum CodingKeys: String, CodingKey { case id, closed, url, object, master, openedAt, opens, last, saved, events, more }
}

/// Ответ на «что нового по ссылкам»; `others` — ссылки этой установки, о которых мы не спросили.
struct CrewReplies: Decodable {
    var links: [CrewReply]
    var others: [CrewReply]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        links = (try? c.decodeIfPresent([CrewReply].self, forKey: .links)) ?? []
        others = (try? c.decodeIfPresent([CrewReply].self, forKey: .others)) ?? []
    }

    private enum CodingKeys: String, CodingKey { case links, others }
}

/// Ответ на «создать» и «обновить»: ссылка и картинки, которых у сервера ещё нет.
struct CrewMade: Decodable {
    var link: CrewReply
    var need: [String]
    /// Такая ссылка уже была: вторая на того же мастера не заводится.
    var again: Bool

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        link = try c.decode(CrewReply.self, forKey: .link)
        need = (try? c.decodeIfPresent([String].self, forKey: .need)) ?? []
        again = (try? c.decodeIfPresent(Bool.self, forKey: .again)) ?? false
    }

    private enum CodingKeys: String, CodingKey { case link, need, again }
}

// MARK: - Во что превращается ответ

/// Задача объекта простыми значениями. Заметок здесь нет: в них бывают суммы, а отсюда строки уходят мастеру.
struct CrewTask: Equatable {
    var id: UUID
    var title: String
    var worker = ""
    var due: Date?
    var done = false
    /// Фото места с меткой, где делать.
    var photo: UUID?
    var room: UUID?
}

/// Объект простыми значениями: чтобы правила проверялись тестами без остального приложения.
struct CrewSite: Equatable {
    var object: UUID
    var name: String
    /// Комнаты: номер → название на языке интерфейса.
    var rooms: [UUID: String] = [:]
    var tasks: [CrewTask] = []
}

/// Новое от мастера — для уведомления и для строки в приложении.
struct CrewNews: Identifiable, Equatable {
    enum Kind: String, CaseIterable {
        /// Только фото.
        case photos
        /// Сообщение, с фото или без.
        case message
        /// «Готово, принимайте».
        case done
        /// «Исправил».
        case fixed
    }

    /// Один и тот же при любом повторе.
    var id: String
    var kind: Kind
    var object: UUID
    var objectName: String
    var workerID: UUID
    var worker: String
    /// Работа, задача или замечание; у фото и сообщения — пусто.
    var title: String
    /// Первые слова мастера.
    var text: String
    /// Сколько фото.
    var photos: Int
    var date: Date
    /// Что открыть по касанию.
    var target: WaitingItem.Target

    /// Заголовок уведомления: «Иван · Квартира на Лесной».
    var heading: String { [worker, objectName].filter { !$0.isEmpty }.joined(separator: " · ") }

    /// Строка уведомления: «Примите работу: Плитка — Санузел», «Новые фото: 5».
    var line: String {
        switch kind {
        case .photos: return String(format: "Новые фото: %lld".tr, photos)
        case .message: return photos == 0 ? text : [text, String(format: "фото: %lld".tr, photos)].filter { !$0.isEmpty }.joined(separator: " · ")
        case .done: return String(format: "Примите работу: %@".tr, title)
        case .fixed: return String(format: "%@ — проверьте".tr, title)
        }
    }
}

/// Что вышло из новых ответов: фото, которые надо скачать в объект, и новости для хозяина.
struct CrewTaken: Equatable {
    /// Фото мастера. В записях объекта его номер уже стоит, самого файла ещё нет.
    struct Photo: Codable, Equatable {
        /// Номер в объекте.
        var id: UUID
        /// Номер на сервере и ответ, в котором оно пришло.
        var source: UUID
        var n: Int
        var date: Date
        var caption: String
        var roomID: UUID?
        /// Ответ записал другой телефон хозяина: снимок может лежать у него, и если на сервере его уже нет — из записей не убирать.
        var isLate: Bool?
    }

    var photos: [Photo] = []
    var news: [CrewNews] = []
}

extension ObjectWorks {
    /// Открытая ссылка мастера.
    func link(of worker: UUID) -> CrewLink? { links.last { $0.workerID == worker && $0.isOpen } }

    /// Сдал ли мастер эту работу или задачу.
    func handover(_ id: UUID) -> Handover? { handovers.first { $0.id == id } }

    /// Записать новые ответы мастера. Уже записанные (номер не больше `CrewLink.seen`) пропускаются. Фото, которых на
    /// сервере больше нет, в записи не попадут; остальные вызывающий скачает (`CrewTaken.photos`).
    mutating func take(_ events: [CrewEvent], link id: UUID, site: CrewSite, calendar: Calendar = .current) -> CrewTaken {
        var out = CrewTaken()
        guard let at = links.firstIndex(where: { $0.id == id }) else { return out }
        for event in events.sorted(by: { $0.n < $1.n }) where event.n > links[at].seen {
            links[at].seen = event.n
            var step = CrewStep(event: event, link: links[at], site: site, calendar: calendar)
            switch event.kind {
            case .report: takeReport(&step)
            case .done: takeDone(&step)
            case .fixed: takeFixed(&step)
            case .undo: takeUndo(step, &out)
            }
            out.photos += step.kept
            if let news = step.news { out.news.append(news) }
        }
        tidy()
        return out
    }

    /// Фото из ответов, слова которых уже записаны с другого телефона хозяина. Только те, что в записях ещё есть.
    func latePhotos(_ events: [CrewEvent], link id: UUID, site: CrewSite, calendar: Calendar = .current) -> [CrewTaken.Photo] {
        guard let link = links.first(where: { $0.id == id }) else { return [] }
        var past = self
        past.links = past.links.map { var next = $0; if next.id == id { next.seen = 0 }; return next }
        var known = Set(handovers.flatMap(\.photos) + reports.flatMap(\.photos))
        for step in remarks.flatMap(\.log) { known.formUnion(step.more + (step.photo.map { [$0] } ?? [])) }
        known.formUnion(remarks.compactMap(\.afterPhoto))
        return past.take(events.filter { $0.n <= link.seen }, link: id, site: site, calendar: calendar).photos.filter { known.contains($0.id) }
            .map { var photo = $0; photo.isLate = true; return photo }
    }

    /// Фото и сообщение — в отчёт этого мастера за день.
    private mutating func takeReport(_ step: inout CrewStep) {
        let event = step.event
        guard !event.lines.isEmpty || !event.needs.isEmpty || !step.photos.isEmpty || !event.photos.isEmpty else { return }
        let first = event.lines.first ?? event.needs
        step.keep(caption: first.isEmpty ? String(format: "От мастера: %@".tr, step.link.worker) : step.link.worker + ": " + first.crewShort(80))
        // Фото уже нет на сервере, а слов не было: сказать об этом честнее, чем промолчать.
        let lost = event.photos.count - step.photos.count
        write(event.lines.map { DailyReport.Line(title: $0, share: nil) } + (lost > 0 ? [.lost(lost)] : []), step)
        step.tell(event.lines.isEmpty && event.needs.isEmpty ? .photos : .message, text: first, target: .report(step.reportID))
    }

    /// «Готово, принимайте»: работа ждёт хозяина и сама не закрывается.
    private mutating func takeDone(_ step: inout CrewStep) {
        let event = step.event
        let work = event.job.flatMap { id in schedule.first { $0.id == id } }, task = event.job.flatMap { id in step.site.tasks.first { $0.id == id } }
        guard let id = work?.id ?? task?.id else {
            // Работу успели убрать из объекта: слова и фото мастера остаются в отчёте за день.
            step.keep(caption: event.title.isEmpty ? String(format: "От мастера: %@".tr, step.link.worker) : event.title)
            write([DailyReport.Line(title: String(format: "Готово: %@".tr, event.title), note: event.text, share: nil)], step)
            step.tell(.message, text: String(format: "Готово: %@".tr, event.title), target: .report(step.reportID))
            return
        }
        let title = work?.titleWithPlace ?? task?.title ?? event.title
        // Подпись — как у фото, снятых с экрана работы: они соберутся вместе.
        var caption = title, room: UUID?
        if let work {
            caption = [work.title, work.place].filter { !$0.isEmpty }.joined(separator: " · ")
            if !work.place.isEmpty { room = Self.room(named: work.place, in: step.site.rooms) }
        }
        step.keep(caption: caption, room: room)
        if work?.status == .done || work == nil && task?.done == true {
            // Хозяин принял раньше, чем дошло «Готово». Мастер что‑то написал или снял — сохраним.
            guard !event.text.isEmpty || !step.photos.isEmpty else { return }
            write([DailyReport.Line(title: title, note: event.text, share: nil)], step)
            step.tell(event.text.isEmpty ? .photos : .message, text: event.text, target: .report(step.reportID))
            return
        }
        var next = Handover(id: id, isTask: work == nil, workerID: step.link.workerID, worker: step.link.worker, at: event.at, note: event.text, photos: step.photos)
        if let old = handover(id) {
            next.returnedAt = old.returnedAt
            next.returnNote = old.returnNote
            // Дослал ещё раз, не дождавшись проверки: первые фото и слова остаются.
            if old.waits {
                next.photos = old.photos + next.photos
                next.note = [old.note, next.note].filter { !$0.isEmpty }.joined(separator: "\n")
            }
        }
        handovers.removeAll { $0.id == id }
        handovers.append(next)
        step.tell(.done, title: title, text: event.text, target: work == nil ? .task(id) : .work(id))
    }

    /// «Исправил»: замечание ждёт проверки хозяина, фото — «стало».
    private mutating func takeFixed(_ step: inout CrewStep) {
        let event = step.event
        guard let index = event.fix.flatMap({ id in remarks.firstIndex { $0.id == id } }) else {
            step.keep(caption: event.title.isEmpty ? String(format: "От мастера: %@".tr, step.link.worker) : event.title)
            write([DailyReport.Line(title: String(format: "Исправлено: %@".tr, event.title), note: event.text, share: nil)], step)
            step.tell(.message, text: String(format: "Исправлено: %@".tr, event.title), target: .report(step.reportID))
            return
        }
        let remark = remarks[index], name = String(format: "Замечание %lld".tr, remark.number)
        step.keep(caption: String(format: "Замечание %lld — стало".tr, remark.number), room: remark.roomID)
        if remark.isClosed {
            guard !event.text.isEmpty || !step.photos.isEmpty else { return }
            write([DailyReport.Line(title: name + ": " + remark.title, note: event.text, share: nil)], step)
            step.tell(event.text.isEmpty ? .photos : .message, text: event.text, target: .report(step.reportID))
            return
        }
        remarks[index].fix(photos: step.photos, note: event.text, at: event.at)
        step.tell(.fixed, title: String(format: "Замечание %lld исправлено".tr, remark.number), text: event.text, target: .remark(remark.id))
    }

    /// Мастер передумал: «Готово» или «Исправил» нажал по ошибке.
    private mutating func takeUndo(_ step: CrewStep, _ out: inout CrewTaken) {
        let event = step.event
        if let id = event.job, let index = handovers.firstIndex(where: { $0.id == id }), handovers[index].waits {
            // До этого возвращали — снова «поправьте», а не «ещё не делали».
            if handovers[index].returnedAt == nil { handovers.remove(at: index) } else { handovers[index].status = .returned }
            out.news.removeAll { $0.target == .work(id) || $0.target == .task(id) }
        }
        if let id = event.fix, let index = remarks.firstIndex(where: { $0.id == id }), remarks[index].awaitsCheck {
            remarks[index].undoFix(at: event.at)
            out.news.removeAll { $0.target == .remark(id) }
        }
    }

    /// Эти фото скачать уже не получится. Записи остаются, а в отчёте так и сказано.
    mutating func lose(_ photos: Set<UUID>) {
        for index in reports.indices {
            let count = reports[index].photos.filter(photos.contains).count
            guard count > 0 else { continue }
            reports[index].photos.removeAll(where: photos.contains)
            reports[index].lines.append(.lost(count))
        }
        for index in handovers.indices { handovers[index].photos.removeAll(where: photos.contains) }
        for index in remarks.indices {
            if let after = remarks[index].afterPhoto, photos.contains(after) { remarks[index].afterPhoto = nil }
            for step in remarks[index].log.indices {
                if let photo = remarks[index].log[step].photo, photos.contains(photo) { remarks[index].log[step].photo = nil }
                remarks[index].log[step].more.removeAll(where: photos.contains)
            }
        }
    }

    /// Дописать отчёт мастера за день; нет ещё такого — завести.
    private mutating func write(_ lines: [DailyReport.Line], _ step: CrewStep) {
        let id = step.reportID
        if !reports.contains(where: { $0.id == id }) {
            var fresh = DailyReport(date: step.calendar.startOfDay(for: step.event.at), author: step.link.worker, authorID: step.link.workerID)
            fresh.id = id
            // Часов и числа людей мастер по ссылке не пишет — и мы их не выдумываем.
            fresh.from = ""
            fresh.to = ""
            fresh.people = 0
            fresh.createdAt = step.event.at
            fresh.crew = step.link.id
            reports.append(fresh)
        }
        guard let index = reports.firstIndex(where: { $0.id == id }) else { return }
        reports[index].lines += lines
        reports[index].needs = [reports[index].needs, step.event.needs].filter { !$0.isEmpty }.joined(separator: "\n")
        reports[index].photos += step.photos
        reports[index].crewLast = max(reports[index].crewLast, step.event.n)
        // Прислал ещё — посмотреть надо ещё раз.
        reports[index].accepted = false
    }

    // MARK: Хозяин решает

    /// Как было до «Принять» или «Ещё не готово» — вернёт «Отменить».
    struct HandoverUndo: Equatable {
        var handover: Handover
        var work: WorkItem?
        /// Состояние задачи до «Принять» (`ProjectTaskStatus`): задачи лежат не в книге работ, их меняет хранилище.
        var task: String?
    }

    /// Принять сданную работу: она закрывается. Состояние задачи меняет вызывающий.
    @discardableResult
    mutating func acceptHandover(_ id: UUID, at date: Date = Date()) -> HandoverUndo? {
        // Задачу приняли, а потом сняли с неё отметку: принять можно ещё раз.
        guard let index = handovers.firstIndex(where: { $0.id == id }), handovers[index].status != .accepted || handovers[index].isTask else { return nil }
        let undo = HandoverUndo(handover: handovers[index], work: schedule.first { $0.id == id })
        handovers[index].status = .accepted
        handovers[index].acceptedAt = date
        if let work = schedule.firstIndex(where: { $0.id == id }) {
            schedule[work].status = .done
            schedule[work].progress = 1
        }
        return undo
    }

    /// Ещё не готово: мастер увидит на своей странице, что поправить, и сдаст снова.
    @discardableResult
    mutating func returnHandover(_ id: UUID, note: String, at date: Date = Date()) -> HandoverUndo? {
        guard let index = handovers.firstIndex(where: { $0.id == id }), handovers[index].waits || handovers[index].isTask && handovers[index].status == .accepted else { return nil }
        let undo = HandoverUndo(handover: handovers[index], work: schedule.first { $0.id == id })
        handovers[index].status = .returned
        handovers[index].acceptedAt = nil
        handovers[index].returnedAt = date
        handovers[index].returnNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return undo
    }

    mutating func undo(_ step: HandoverUndo) {
        if let index = handovers.firstIndex(where: { $0.id == step.handover.id }) { handovers[index] = step.handover } else { handovers.append(step.handover) }
        if let work = step.work, let index = schedule.firstIndex(where: { $0.id == work.id }) {
            schedule[index].status = work.status
            schedule[index].progress = work.progress
        }
    }

    /// Правило для `tidy()`: работу закрыли обычной отметкой — сданное принято; отметку сняли — снова ждёт проверки.
    mutating func settleHandovers(at date: Date = Date()) {
        guard handovers.contains(where: { !$0.isTask }) else { return }
        let done = Dictionary(schedule.map { ($0.id, $0.status == .done) }, uniquingKeysWith: { first, _ in first })
        for index in handovers.indices where !handovers[index].isTask {
            guard let closed = done[handovers[index].id] else { continue }
            if closed, handovers[index].status != .accepted {
                handovers[index].status = .accepted
                handovers[index].acceptedAt = date
            } else if !closed, handovers[index].status == .accepted {
                handovers[index].status = .sent
                handovers[index].acceptedAt = nil
            }
        }
    }
}

/// Один ответ в разборе: что пришло, от кого и что из него уже вышло.
private struct CrewStep {
    let event: CrewEvent
    let link: CrewLink
    let site: CrewSite
    let calendar: Calendar
    /// Фото, которые ещё можно забрать, — номерами объекта.
    let photos: [UUID]
    private(set) var kept: [CrewTaken.Photo] = []
    private(set) var news: CrewNews?

    init(event: CrewEvent, link: CrewLink, site: CrewSite, calendar: Calendar) {
        self.event = event; self.link = link; self.site = site; self.calendar = calendar
        photos = event.photos.filter { !$0.gone }.map { link.photoID($0.id) }
    }

    var reportID: UUID { link.reportID(on: event.at, calendar: calendar) }

    mutating func keep(caption: String, room: UUID? = nil) {
        kept = event.photos.filter { !$0.gone }
            .map { CrewTaken.Photo(id: link.photoID($0.id), source: $0.id, n: event.n, date: event.at, caption: caption, roomID: room) }
    }

    mutating func tell(_ kind: CrewNews.Kind, title: String = "", text: String, target: WaitingItem.Target) {
        news = CrewNews(id: "\(link.id.uuidString)-\(event.n)", kind: kind, object: site.object, objectName: site.name, workerID: link.workerID, worker: link.worker,
                        title: title, text: text.crewShort(160), photos: photos.count, date: event.at, target: target)
    }
}

extension String {
    /// Одной строкой и не длиннее `limit`: для подписи под фото и уведомления.
    func crewShort(_ limit: Int) -> String {
        let flat = components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: ", ")
        guard flat.count > limit else { return flat }
        return flat.prefix(limit - 1).trimmingCharacters(in: .whitespaces) + "…"
    }
}

private extension DailyReport.Line {
    static func lost(_ count: Int) -> DailyReport.Line { DailyReport.Line(title: String(format: "Фото не сохранились: %lld".tr, count), share: nil) }
}

extension DailyReport {
    /// «9:00–18:00 · людей: 3». Пусто — мастер прислал отчёт по ссылке, часов в нём нет.
    var hours: String {
        if !from.isEmpty, !to.isEmpty { return String(format: "%@–%@ · людей: %lld".tr, from, to, people) }
        return people > 0 ? String(format: "людей: %lld".tr, people) : ""
    }

    /// Одной строкой для списка: что сделано, без слов — что нужно, без слов совсем — сколько фото.
    var summary: String {
        let done = lines.map(\.title).filter { !$0.isEmpty }.joined(separator: ", ")
        if !done.isEmpty { return done.crewShort(160) }
        if !needs.isEmpty { return String(format: "нужно: %@".tr, needs.crewShort(120)) }
        return photos.isEmpty ? "" : String(format: "фото: %lld".tr, photos.count)
    }
}

// MARK: - Что видит мастер

/// Страница мастера: его работы, задачи и замечания, размеры комнат и материалы. Денег, чужих дел, телефонов и заметок
/// хозяина здесь нет — для них нет и полей.
struct CrewContent: Codable, Equatable {
    /// Что с работой или замечанием на странице: сделать, отправлено, принято, вернули.
    enum State: String, Codable { case todo, sent, done, back }

    struct Job: Codable, Equatable {
        var id: String
        /// «work» — работа графика, «task» — задача.
        var kind: String
        var title: String
        var place = ""
        /// Дни «2026-12-21»; пусто — срока нет.
        var from = ""
        var to = ""
        var state: State
        /// Вернули — что поправить.
        var note = ""
        /// Размеры места: «18,4 м² · потолок 2,70 м».
        var size = ""
        /// Как было до работы или где делать: картинка с меткой. С того же места мастер снимет «стало».
        var photo = ""
    }

    struct Fix: Codable, Equatable {
        var id: String
        var number: Int
        var title: String
        var room = ""
        var place = ""
        var detail = ""
        var due = ""
        var state: State
        var note = ""
        /// Картинки: «было» и то, что не приняли. Сами файлы уходят отдельно.
        var photo = ""
        var back = ""
    }

    struct Room: Codable, Equatable {
        var name: String
        /// «12,4 м² · периметр 14,2 м · потолок 2,70 м».
        var line: String
        /// План комнаты.
        var photo = ""
    }

    var object: String
    var master: String
    var title: String
    var name: String
    var lang: String
    var jobs: [Job] = []
    var fixes: [Fix] = []
    var rooms: [Room] = []
    var materials: [String] = []
    /// Важное сверху страницы: срок по договору.
    var notice = ""
    /// До какого номера ответы мастера здесь уже учтены и до какого хозяин посмотрел его отчёты.
    var seen = 0
    var looked = 0
    /// Отправляет не тот телефон, на котором ссылку сделали: фото «было» здесь нет — пусть на странице останутся прежние.
    var keepPhotos: Bool?

    /// Сколько дней принятое ещё видно мастеру: чтобы он увидел «Принято».
    static let doneWorkDays = 30
    static let doneFixDays = 14

    /// Что мастер увидит и чего не увидит — словами до создания ссылки. Списки сверены с полями выше.
    static let sees = ["Свои работы и задачи: что сегодня, фото места и размеры", "Свои замечания с фото", "Размеры комнат и планы", "Материалы без цен"]
    static let hides = ["Смету, бюджет, траты и платежи", "Чужие работы и замечания", "Чеки, договор и акты", "Телефоны, адрес и ваши заметки"]

    /// Какие картинки нужны странице.
    var pictures: [String] {
        var seen = Set<String>()
        return (jobs.map(\.photo) + fixes.flatMap { [$0.photo, $0.back] } + rooms.map(\.photo)).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// Тело запроса; одинаковое содержимое — одинаковые байты: по ним видно, поменялось ли что‑то.
    var body: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)) ?? Data()
    }

    /// День «2026-12-21» по григорианскому календарю — каким бы ни был календарь телефона.
    static func day(_ date: Date?, zone: TimeZone = .current) -> String {
        guard let date else { return "" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let d = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", d.year ?? 0, d.month ?? 0, d.day ?? 0)
    }

    /// Номер картинки замечания — номер фото объекта.
    static func picture(_ photo: UUID?) -> String { photo?.uuidString.lowercased() ?? "" }
}

extension ObjectWorks {
    /// Страница этого мастера сейчас. `rooms` и `materials` готовит приложение: в них нужны планы и расчёты.
    func crewContent(_ link: CrewLink, site: CrewSite, rooms: [CrewContent.Room] = [], materials: [String] = [], before: [UUID: UUID] = [:], sizes: [String: String] = [:],
                     now: Date = Date(), zone: TimeZone = .current) -> CrewContent {
        var page = CrewContent(object: site.object.uuidString, master: link.workerID.uuidString, title: site.name, name: link.worker, lang: link.lang)
        page.rooms = rooms
        page.materials = materials
        page.seen = link.seen
        page.looked = looked(link.id)

        func same(_ a: String, _ b: String) -> Bool {
            let x = a.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return !x.isEmpty && x == b.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        func his(_ id: UUID?, _ name: String) -> Bool { id.map { $0 == link.workerID } ?? same(name, link.worker) }
        func recent(_ date: Date, _ days: Int) -> Bool { now.timeIntervalSince(date) < Double(days) * 86_400 }
        func state(_ handed: Handover?) -> (CrewContent.State, String) {
            switch handed?.status {
            case .sent: return (.sent, "")
            case .returned: return (.back, handed?.returnNote ?? "")
            case .accepted: return (.done, "")
            case nil: return (.todo, "")
            }
        }

        var open: [CrewContent.Job] = [], closed: [CrewContent.Job] = []
        for work in schedule.sorted(by: { ($0.start, $0.end) < ($1.start, $1.end) }) where work.kind == .work && his(work.assigneeID, work.assignee) {
            let handed = handover(work.id), done = work.status == .done
            guard !done || recent(handed?.acceptedAt ?? work.end, CrewContent.doneWorkDays) else { continue }
            var job = CrewContent.Job(id: work.id.uuidString.lowercased(), kind: "work", title: work.title, place: work.place, state: .done)
            job.photo = CrewContent.picture(before[work.id])
            job.size = Self.room(named: work.place, in: site.rooms).flatMap { site.rooms[$0] }.flatMap { sizes[$0] } ?? ""
            job.from = CrewContent.day(work.start, zone: zone)
            job.to = CrewContent.day(work.end, zone: zone)
            if done { closed.append(job); continue }
            (job.state, job.note) = state(handed)
            open.append(job)
        }
        for task in site.tasks.sorted(by: { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }) where same(task.worker, link.worker) {
            let handed = handover(task.id)
            // Когда закрыли обычную задачу, неизвестно: мастеру показываем только ту, что он сдал сам.
            if task.done { guard let at = handed?.acceptedAt ?? handed?.at, recent(at, CrewContent.doneWorkDays) else { continue } }
            var job = CrewContent.Job(id: task.id.uuidString.lowercased(), kind: "task", title: task.title, state: .done)
            job.to = CrewContent.day(task.due, zone: zone)
            job.photo = CrewContent.picture(task.photo)
            if let room = task.room.flatMap({ site.rooms[$0] }) { (job.place, job.size) = (room, sizes[room] ?? "") }
            if task.done { closed.append(job); continue }
            (job.state, job.note) = state(handed)
            // Приняли, а потом сняли отметку: снова ждёт хозяина.
            if handed?.status == .accepted { job.state = .sent }
            open.append(job)
        }
        page.jobs = open + closed

        var waiting: [CrewContent.Fix] = [], fixed: [CrewContent.Fix] = []
        for remark in remarks.sorted(by: { $0.number < $1.number }) where his(remark.assigneeID, remark.assignee) {
            var fix = CrewContent.Fix(id: remark.id.uuidString.lowercased(), number: remark.number, title: remark.title,
                                      room: remark.roomID.flatMap { site.rooms[$0] } ?? remark.room.tr, place: remark.place, state: .todo)
            if remark.isClosed {
                guard recent(remark.closedAt ?? remark.createdAt, CrewContent.doneFixDays) else { continue }
                fix.state = .done
                fixed.append(fix)
                continue
            }
            fix.detail = remark.detail
            fix.due = CrewContent.day(remark.due, zone: zone)
            fix.photo = CrewContent.picture(remark.beforePhoto)
            if remark.awaitsCheck {
                fix.state = .sent
            } else if remark.status == .returned {
                fix.state = .back
                fix.note = remark.returnNote
                // Фото хозяина при возврате; не снимал — то, что не приняли, мастер и так знает.
                fix.back = CrewContent.picture(remark.log.last { $0.kind == .returned }?.photo)
            }
            waiting.append(fix)
        }
        page.fixes = waiting + fixed
        return page
    }

    /// Мастер открыл страницу, на которой уже стояли эти замечания, — они у него, отдельно отправлять не нужно. `page` — что
    /// на странице было, `opened` — когда он её открыл. Замечание, которое после этого поправили, он ещё не видел.
    @discardableResult
    mutating func markSeen(_ page: CrewContent, link: CrewLink, site: CrewSite, opened: Date, zone: TimeZone = .current) -> Bool {
        let now = crewContent(link, site: site, now: opened, zone: zone)
        var changed = false
        for fix in page.fixes where fix.state == .todo || fix.state == .back {
            guard let index = remarks.firstIndex(where: { $0.id.uuidString.lowercased() == fix.id }), remarks[index].needsSending,
                  now.fixes.first(where: { $0.id == fix.id }) == fix else { continue }
            // Часы сервера и телефона могут расходиться: отправка — не раньше самого возврата.
            remarks[index].send(at: [opened, remarks[index].returnedAt, remarks[index].editedAt].compactMap { $0 }.max() ?? opened)
            changed = true
        }
        return changed
    }

    /// До какого номера хозяин посмотрел отчёты этого мастера: дальше есть непосмотренный — не дальше него.
    func looked(_ link: UUID) -> Int {
        let own = reports.filter { $0.crew == link }
        let next = own.filter { !$0.accepted }.map(\.crewLast).min() ?? .max
        return own.filter { $0.accepted && $0.crewLast < next }.map(\.crewLast).max() ?? 0
    }
}

// MARK: - Память телефона о своей ссылке

/// Что сервер уже принял и что ещё не ушло. В объект не входит: у каждого телефона хозяина — свои дела со ссылкой.
struct CrewMemory: Codable, Equatable {
    var object: UUID
    var worker: UUID
    /// Содержимое страницы, которое сервер подтвердил, и когда — по его часам.
    var page: CrewContent?
    var pageAt: Date?
    /// Картинки, которых у сервера ещё нет.
    var need: [String] = []
    /// Фото мастера, которые ещё надо скачать: ответы записаны в фоне или связь оборвалась на полпути.
    var photos: [CrewTaken.Photo] = []
    /// Когда мастер открывал страницу в последний раз; nil — ещё не открывал.
    var openedAt: Date?
    /// Когда последний раз узнали у сервера.
    var checkedAt: Date?
    /// Ссылку закрывают: закроется, как только появится связь.
    var closing = false
    /// С какого времени мастера нет в команде или нет самого объекта.
    var missingSince: Date?
    /// Мастера видели в команде на этом iPhone: не видели — значит, его тут и не было, и закрывать нечего.
    var met: Bool
    /// Ссылку сделали не здесь: другой телефон хозяина или этот до переустановки.
    var isGuest = false
    /// До какого ответа фото забраны именно сюда; nil — запись прежней версии, всё записанное здесь.
    var here: Int?

    init(object: UUID, worker: UUID, page: CrewContent? = nil, pageAt: Date? = nil, need: [String] = []) {
        self.object = object; self.worker = worker; self.page = page; self.pageAt = pageAt; self.need = need
        met = page != nil
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        object = try c.decode(UUID.self, forKey: .object)
        worker = try c.decode(UUID.self, forKey: .worker)
        page = (try? c.decodeIfPresent(CrewContent.self, forKey: .page)) ?? nil
        pageAt = (try? c.decodeIfPresent(Date.self, forKey: .pageAt)) ?? nil
        need = (try? c.decodeIfPresent([String].self, forKey: .need)) ?? []
        photos = (try? c.decodeIfPresent([CrewTaken.Photo].self, forKey: .photos)) ?? []
        openedAt = (try? c.decodeIfPresent(Date.self, forKey: .openedAt)) ?? nil
        checkedAt = (try? c.decodeIfPresent(Date.self, forKey: .checkedAt)) ?? nil
        closing = (try? c.decodeIfPresent(Bool.self, forKey: .closing)) ?? false
        missingSince = (try? c.decodeIfPresent(Date.self, forKey: .missingSince)) ?? nil
        met = (try? c.decodeIfPresent(Bool.self, forKey: .met)) ?? (page != nil && missingSince == nil)
        isGuest = (try? c.decodeIfPresent(Bool.self, forKey: .isGuest)) ?? false
        here = (try? c.decodeIfPresent(Int.self, forKey: .here)) ?? nil
    }

    private enum CodingKeys: String, CodingKey { case object, worker, page, pageAt, need, photos, openedAt, checkedAt, closing, missingSince, met, isGuest, here }

    /// С какого ответа спрашивать: слова записаны до `seen`, а фото с другого телефона хозяина могли сюда ещё не дойти.
    func after(_ seen: Int) -> Int { min(seen, here ?? seen) }

    /// До какого ответа забрано всё, и фото тоже: пока фото не здесь, сервер их бережёт. `seen` — до какого записаны слова.
    func got(_ seen: Int) -> Int {
        guard let first = photos.map(\.n).min() else { return seen }
        return min(seen, first - 1)
    }

    /// Мастер открыл страницу уже после того, как на ней появилось нынешнее содержимое.
    var opened: Date? {
        guard let openedAt, let pageAt, openedAt >= pageAt else { return nil }
        return openedAt
    }

    /// Удаление могут отменить, а объект — просто не прочитаться при запуске: закрываем не сразу.
    static let undoTime: TimeInterval = 60, doubtTime: TimeInterval = 86_400

    /// Мастера убрали из команды или объект удалили — его страница больше ни к чему. `sure` — пропал на наших глазах, а не
    /// отсутствовал с запуска; `noObject` — нет всего объекта. Возвращает, пора ли закрывать.
    mutating func missing(_ gone: Bool, sure: Bool, noObject: Bool = false, now: Date = Date()) -> Bool {
        guard gone else { missingSince = nil; met = true; return false }
        guard met || noObject else { return false }
        let since = missingSince ?? now
        missingSince = since
        return now.timeIntervalSince(since) >= (sure ? Self.undoTime : Self.doubtTime)
    }
}
