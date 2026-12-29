import Foundation

// MARK: - «Работы и приёмка» объекта: график, замечания, отчёты мастера, проверки комнат, акты с подписями.
// Хранится в самом объекте (ProjectWorkspace.works): уходит соавторам и в резервную копию, а не живёт только в смете.
// Приёмка комнаты — одни данные на весь путь: проверка → замечания → акт → подписи (RoomAcceptance.swift, RemarkFlow.swift).
// Кто сегодня на объекте и график — WorksPlan.swift; что ждёт человека — WorksWaiting.swift; этапы объекта —
// ObjectStages.swift; слияние с соавторами — WorksSync.swift; действия над открытым объектом — AppStore+Works.swift.
// Ссылки мастерам и то, что мастера по ним сдали, — CrewLink.swift; договоры с мастерами — WorkContract.swift.
// Только Foundation — проверяется тестами без UIKit (Tests/Works).

struct ObjectWorks: Codable, Equatable {
    var schedule: [WorkItem] = []
    var remarks: [Remark] = []
    var reports: [DailyReport] = []
    var acts: [RoomAcceptanceAct] = []
    /// Проверки комнат: замеры, дефекты по фото, пункты чек‑листа, «осмотрел сам». Раньше лежали только на этом iPhone.
    var checks: [AcceptanceCheck] = []
    /// Сканы комнат после ремонта (сравнение с планом): живут внутри своей комнаты, а не отдельной комнатой объекта.
    var scans: [RoomAfterScan] = []
    /// Этапы объекта, которые человек сам отметил: «Уже сделано» или «Не нужно».
    var stages: [StageMark] = []
    /// Ссылки мастерам: по ним мастер отвечает из браузера (CrewLink.swift).
    var links: [CrewLink] = []
    /// Работы и задачи, которые мастера сдали по ссылке: ждут, пока хозяин примет.
    var handovers: [Handover] = []
    /// Договоры с мастерами: черновики, отправленные и подписанные (WorkContract.swift). Паспортов в них нет.
    var contracts: [WorkContract] = []
    /// Гарантии на вещи и работы (`Warranty` внизу файла).
    var warranties: [Warranty] = []
    /// Самый большой выданный номер замечания: удалили последнее — его номер другому уже не достанется.
    var lastNumber = 0

    init() {}

    // Поле за полем: новая версия может добавить поля, старая читает то, что знает. Испорченная запись — пропуск,
    // а не потеря всего списка.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schedule = c.kept(.schedule)
        remarks = c.kept(.remarks)
        reports = c.kept(.reports)
        acts = c.kept(.acts)
        checks = c.kept(.checks)
        scans = c.kept(.scans)
        stages = c.kept(.stages)
        links = c.kept(.links)
        handovers = c.kept(.handovers)
        contracts = c.kept(.contracts)
        warranties = c.kept(.warranties)
        lastNumber = (try? c.decodeIfPresent(Int.self, forKey: .lastNumber)) ?? 0
    }

    private enum CodingKeys: String, CodingKey {
        case schedule, remarks, reports, acts, checks, scans, stages, lastNumber
        case links, handovers, contracts, warranties
    }

    var isEmpty: Bool {
        schedule.isEmpty && remarks.isEmpty && reports.isEmpty && acts.isEmpty && checks.isEmpty && scans.isEmpty && stages.isEmpty
            && links.isEmpty && handovers.isEmpty && contracts.isEmpty && warranties.isEmpty
    }

    /// Следующий номер замечания (номера не переиспользуются: старый номер мог уже уйти мастеру).
    var nextRemarkNumber: Int { max(remarks.map(\.number).max() ?? 0, lastNumber) + 1 }

    /// Сдача — конец последней работы графика; доставки и переезд — не работа.
    var finish: Date? { schedule.filter { $0.kind == .work }.map(\.end).max() ?? schedule.map(\.end).max() }

    func remark(_ id: UUID) -> Remark? { remarks.first { $0.id == id } }

    /// После любой правки (`AppStore.updateWorks`): номер запомнен, подписанный акт застыл, сданная работа согласна со своей
    /// отметкой в графике, а «исправлено» у проверки — то же, что у её замечания. Замечание удалили — проверка больше не держит комнату: человек решил, что это не проблема.
    mutating func tidy() {
        lastNumber = max(lastNumber, remarks.map(\.number).max() ?? 0)
        // Открыть акт — ещё не создать: пустые черновики прошлой версии убираем, комната откроет свой заново.
        acts.removeAll(where: \.isUntouched)
        // Прошлая версия «Не принято» не писала: её подписанные акты (без `autoWorks`) — принятые.
        for index in acts.indices where acts[index].isSigned && acts[index].lines == nil {
            acts[index] = sealed(acts[index], refusable: acts[index].autoWorks != nil)
        }
        settleHandovers()
        guard checks.contains(where: { $0.remarkID != nil }) else { return }
        let closed = Dictionary(remarks.map { ($0.id, $0.isClosed) }, uniquingKeysWith: { first, _ in first })
        for index in checks.indices {
            guard let id = checks[index].remarkID else { continue }
            if let done = closed[id] {
                if checks[index].fixed != done { checks[index].fixed = done }
            } else {
                checks[index].remarkID = nil
                checks[index].fixed = true
            }
        }
    }
}

extension ObjectWorks {
    /// Работу отметили готовой — запомнить когда; отметку сняли — забыть. Зовёт `AppStore.updateWorks`, со старой книгой.
    mutating func stampDone(from old: ObjectWorks?, now: Date = Date()) {
        let before = Dictionary((old?.schedule ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for index in schedule.indices {
            let item = schedule[index]
            if item.status != .done {
                if item.doneAt != nil { schedule[index].doneAt = nil }
            } else if let was = before[item.id], was.status != .done, item.doneAt == was.doneAt {
                // День, оставшийся от прошлого раза, — не сегодняшний.
                schedule[index].doneAt = now
            }
        }
    }

    /// Хранить нечего: ни записей, ни выданного номера. Единственное замечание удалили — номер всё равно помним: он уже мог
    /// уйти мастеру.
    var isBlank: Bool { isEmpty && lastNumber == 0 }

    /// Название комнаты — рядом с замечанием: переименовали — новое, удалили — остаётся последнее известное.
    mutating func nameRooms(_ names: [UUID: String]) {
        for index in remarks.indices {
            guard let id = remarks[index].roomID, let name = names[id], remarks[index].room != name else { continue }
            remarks[index].room = name
        }
    }

    /// То же с людьми: участника команды переименовали — в его работах и замечаниях новое имя. Мастеру заново ничего не
    /// отправляем: замечание не поменялось.
    mutating func namePeople(_ names: [UUID: String]) {
        func name(_ id: UUID?) -> String? { id.flatMap { names[$0] }.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 } }
        for index in schedule.indices { if let name = name(schedule[index].assigneeID), schedule[index].assignee != name { schedule[index].assignee = name } }
        for index in remarks.indices { if let name = name(remarks[index].assigneeID), remarks[index].assignee != name { remarks[index].assignee = name } }
    }
}

/// Участника команды поправили: в записях, где мастер стоит только именем, он тот же.
struct TeamRename: Equatable {
    struct Person: Equatable {
        var id: UUID
        var name: String
        var phone: String? = nil
        var telegram: String? = nil
    }

    var old: Person
    var new: Person

    /// Двое с одним именем — чьи записи, не понять: их не трогаем.
    static func list(from before: [Person], to after: [Person]) -> [TeamRename] {
        before.compactMap { old in
            guard let new = after.first(where: { $0.id == old.id }), new != old, !key(old.name).isEmpty, !key(new.name).isEmpty,
                  before.filter({ key($0.name) == key(old.name) }).count == 1, !after.contains(where: { $0.id != old.id && key($0.name) == key(old.name) }) else { return nil }
            return TeamRename(old: old, new: new)
        }
    }

    func concerns(_ name: String) -> Bool { Self.key(name) == Self.key(old.name) }

    private static func key(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
}

extension Array where Element == TeamRename {
    /// Новое имя; не о них — прежнее.
    func name(_ name: String) -> String { first { $0.concerns(name) }?.new.name ?? name }
}

/// Список поштучно: испорченная запись — пропуск.
private struct KeptElement<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

private extension KeyedDecodingContainer {
    func kept<T: Decodable>(_ key: Key) -> [T] {
        ((try? decodeIfPresent([KeptElement<T>].self, forKey: key)) ?? nil)?.compactMap(\.value) ?? []
    }
}

/// Что должно быть готово до начала работы: отмечает человек.
enum WorkPrep: String, Codable, CaseIterable, Identifiable {
    case material, master, place

    var id: String { rawValue }

    /// Ключ каталога строк.
    var title: String {
        switch self {
        case .material: return "Материал на объекте"
        case .master: return "Мастер подтвердил"
        case .place: return "Место свободно"
        }
    }
}

/// Работа или событие графика: даты, состояние, доля готовности.
struct WorkItem: Codable, Identifiable, Equatable {
    enum Status: String, Codable, CaseIterable { case waiting, inProgress, done }
    enum Kind: String, Codable { case work, event }

    var id = UUID()
    var title: String
    /// Где: «санузел», «кухня» — свободный текст.
    var place: String = ""
    var start: Date
    var end: Date
    var status: Status = .waiting
    /// 0…1 для «в работе».
    var progress: Double = 0
    var kind: Kind = .work
    /// Почему ждёт: «ждёт фото», «сохнет».
    var note: String = ""
    /// Кто делает — участник команды объекта; имя хранится рядом: человека могли убрать из команды.
    var assigneeID: UUID?
    var assignee: String = ""
    /// Из какого этапа сметы собрана (`WorkStage.rawValue`): по нему «Добавить недостающее» не задваивает работу,
    /// даже если её переименовали. Пусто — добавлена вручную.
    var source: String = ""
    /// Что уже готово к началу (`WorkPrep.rawValue`): материал, мастер, место. Новые слова старая версия не теряет.
    var prep: [String] = []
    /// Когда на самом деле закончили: отсюда сохнет стяжка, клей или краска (Drying.swift). nil — отметили в прежней версии.
    var doneAt: Date?
    /// Сколько сохнет, дней, — если человек поправил по мешку; nil — обычный срок по названию работы.
    var dryDays: Int?

    init(id: UUID = UUID(), title: String, place: String = "", start: Date, end: Date, status: Status = .waiting,
         progress: Double = 0, kind: Kind = .work, note: String = "", assigneeID: UUID? = nil, assignee: String = "", source: String = "") {
        self.id = id; self.title = title; self.place = place; self.start = start; self.end = max(end, start)
        self.status = status; self.progress = progress; self.kind = kind; self.note = note
        self.assigneeID = assigneeID; self.assignee = assignee; self.source = source
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        place = (try? c.decodeIfPresent(String.self, forKey: .place)) ?? ""
        start = (try? c.decode(Date.self, forKey: .start)) ?? Date()
        end = (try? c.decode(Date.self, forKey: .end)) ?? start
        status = (try? c.decodeIfPresent(Status.self, forKey: .status)) ?? .waiting
        progress = (try? c.decodeIfPresent(Double.self, forKey: .progress)) ?? 0
        kind = (try? c.decodeIfPresent(Kind.self, forKey: .kind)) ?? .work
        note = (try? c.decodeIfPresent(String.self, forKey: .note)) ?? ""
        assigneeID = (try? c.decodeIfPresent(UUID.self, forKey: .assigneeID)) ?? nil
        assignee = (try? c.decodeIfPresent(String.self, forKey: .assignee)) ?? ""
        source = (try? c.decodeIfPresent(String.self, forKey: .source)) ?? ""
        prep = (try? c.decodeIfPresent([String].self, forKey: .prep)) ?? []
        doneAt = (try? c.decodeIfPresent(Date.self, forKey: .doneAt)) ?? nil
        dryDays = (try? c.decodeIfPresent(Int.self, forKey: .dryDays)) ?? nil
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, place, start, end, status, progress, kind, note, assigneeID, assignee, source, prep, doneAt, dryDays
    }

    func has(_ thing: WorkPrep) -> Bool { prep.contains(thing.rawValue) }
    /// Пусто — отметок нет или их стёрла прежняя версия: слияние различит по времени правки.
    var knownPrep: [String]? { prep.isEmpty ? nil : prep }

    mutating func set(_ thing: WorkPrep, _ on: Bool) {
        prep.removeAll { $0 == thing.rawValue }
        if on { prep.append(thing.rawValue) }
    }

    /// Идёт в этот день (по календарным дням).
    func covers(_ day: Date, calendar: Calendar = .current) -> Bool {
        let d = calendar.startOfDay(for: day)
        return calendar.startOfDay(for: start) <= d && d <= calendar.startOfDay(for: end)
    }

    /// По графику уже должна быть готова, а «Готово» не отмечено.
    func isLate(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        kind == .work && status != .done && calendar.startOfDay(for: end) < calendar.startOfDay(for: now)
    }
}

/// Точка на стене: от левого угла, если стоять к ней лицом, и от пола, м.
struct WallSpot: Codable, Equatable, Hashable, Sendable {
    var along: Double
    var up: Double

    init(along: Double, up: Double) {
        self.along = (along * 100).rounded() / 100
        self.up = (up * 100).rounded() / 100
    }
}

/// Замечание: номер, что не так, где, насколько важно, кто и до какого срока исправляет, фото «было» и «стало».
/// Путь замечания — новое → у мастера → исправлено → закрыто, с возвратом в работу — в RemarkFlow.swift.
struct Remark: Codable, Identifiable, Equatable {
    enum Severity: String, Codable, CaseIterable { case minor, fix, reject }
    enum Status: String, Codable { case open, sent, fixed, accepted, returned }

    var id = UUID()
    var number: Int
    var title: String
    /// Комната; nil — объект целиком. Название — рядом (как в плане, показывать через `.tr`): комнату могли удалить или
    /// перенести в другой объект.
    var roomID: UUID?
    var room: String = ""
    /// Место в комнате: «пол у ванны».
    var place: String = ""
    /// Стена комнаты (номер из `RoomWalls`): у неё стоит метка на макете.
    var wall: Int?
    /// Точное место на этой стене — когда снимали камерой, которая узнала комнату: здесь висит метка.
    var spot: WallSpot?
    /// Подробно для мастера: на сколько больше нормы, как исправить.
    var detail: String = ""
    var severity: Severity = .fix
    /// Кто исправляет — участник команды объекта.
    var assigneeID: UUID?
    var assignee: String = ""
    var due: Date?
    /// Фото «было» и «стало» — id фото объекта (ProjectPhoto).
    var beforePhoto: UUID?
    var afterPhoto: UUID?
    var status: Status = .open
    var createdAt = Date()
    /// Когда замечание на самом деле ушло мастеру (а не когда его записали).
    var sentAt: Date?
    var fixedAt: Date?
    var closedAt: Date?
    /// Когда вернули в работу и что снова не так.
    var returnedAt: Date?
    var returnNote: String = ""
    /// Когда поменяли текст, место, срок или фото: отправленное мастеру до этого — уже старое.
    var editedAt: Date?
    /// Что ответил мастер: «Затёр угол эпоксидной затиркой».
    var fixNote: String = ""
    /// Что сказало сравнение двух фото («Скола больше нет»): за него заплачено, оно остаётся с этой попыткой.
    var photoCheck: String = ""
    /// Для обмена между телефонами: пусто — значит, не знаем.
    var knownCheck: String? { photoCheck.isEmpty ? nil : photoCheck }
    /// Проверка, которая нашла это замечание (`AcceptanceCheck.id`); nil — записали руками.
    var checkID: UUID?
    /// История: возвраты с их фото не пропадают, даже если мастер переделывал несколько раз.
    var log: [RemarkEvent] = []

    init(number: Int, title: String, roomID: UUID? = nil, room: String = "", place: String = "", detail: String = "",
         severity: Severity = .fix, assigneeID: UUID? = nil, assignee: String = "", due: Date? = nil, beforePhoto: UUID? = nil,
         checkID: UUID? = nil, createdAt: Date = Date()) {
        self.number = number; self.title = title; self.roomID = roomID; self.room = room; self.place = place
        self.detail = detail; self.severity = severity
        self.assigneeID = assigneeID; self.assignee = assignee; self.due = due; self.beforePhoto = beforePhoto
        self.checkID = checkID; self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        number = (try? c.decode(Int.self, forKey: .number)) ?? 0
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        roomID = (try? c.decodeIfPresent(UUID.self, forKey: .roomID)) ?? nil
        room = (try? c.decodeIfPresent(String.self, forKey: .room)) ?? ""
        place = (try? c.decodeIfPresent(String.self, forKey: .place)) ?? ""
        wall = (try? c.decodeIfPresent(Int.self, forKey: .wall)) ?? nil
        spot = (try? c.decodeIfPresent(WallSpot.self, forKey: .spot)) ?? nil
        detail = (try? c.decodeIfPresent(String.self, forKey: .detail)) ?? ""
        severity = (try? c.decodeIfPresent(Severity.self, forKey: .severity)) ?? .fix
        assigneeID = (try? c.decodeIfPresent(UUID.self, forKey: .assigneeID)) ?? nil
        assignee = (try? c.decodeIfPresent(String.self, forKey: .assignee)) ?? ""
        due = (try? c.decodeIfPresent(Date.self, forKey: .due)) ?? nil
        beforePhoto = (try? c.decodeIfPresent(UUID.self, forKey: .beforePhoto)) ?? nil
        afterPhoto = (try? c.decodeIfPresent(UUID.self, forKey: .afterPhoto)) ?? nil
        status = (try? c.decodeIfPresent(Status.self, forKey: .status)) ?? .open
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? Date()
        sentAt = (try? c.decodeIfPresent(Date.self, forKey: .sentAt)) ?? nil
        fixedAt = (try? c.decodeIfPresent(Date.self, forKey: .fixedAt)) ?? nil
        closedAt = (try? c.decodeIfPresent(Date.self, forKey: .closedAt)) ?? nil
        returnedAt = (try? c.decodeIfPresent(Date.self, forKey: .returnedAt)) ?? nil
        returnNote = (try? c.decodeIfPresent(String.self, forKey: .returnNote)) ?? ""
        editedAt = (try? c.decodeIfPresent(Date.self, forKey: .editedAt)) ?? nil
        fixNote = (try? c.decodeIfPresent(String.self, forKey: .fixNote)) ?? ""
        photoCheck = (try? c.decodeIfPresent(String.self, forKey: .photoCheck)) ?? ""
        checkID = (try? c.decodeIfPresent(UUID.self, forKey: .checkID)) ?? nil
        log = c.kept(.log)
    }

    private enum CodingKeys: String, CodingKey {
        case id, number, title, roomID, room, place, wall, spot, detail, severity, assigneeID, assignee, due, beforePhoto, afterPhoto, status
        case createdAt, sentAt, fixedAt, closedAt, returnedAt, returnNote, editedAt, fixNote, photoCheck, checkID, log
    }

    var isClosed: Bool { status == .accepted }
    /// Ждёт проверки владельца: мастер исправил.
    var awaitsCheck: Bool { status == .fixed }
    var overdue: Bool { isOverdue() }

    /// Срок прошёл, а замечание не исправлено. Исправленное ждёт уже не мастера, а хозяина — оно не просрочено.
    func isOverdue(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard !isClosed, !awaitsCheck, let due else { return false }
        return calendar.startOfDay(for: due) < calendar.startOfDay(for: now)
    }
}

/// Строка истории замечания.
struct RemarkEvent: Codable, Equatable {
    enum Kind: String, Codable { case sent, fixed, returned, accepted }

    var kind: Kind
    var date: Date
    /// Что сказали: ответ мастера или что снова не так.
    var note: String = ""
    /// Фото этого шага: «стало» мастера или фото хозяина при возврате.
    var photo: UUID?
    /// Остальные фото этого шага: по ссылке мастер присылает их сразу несколько.
    var more: [UUID] = []

    init(_ kind: Kind, date: Date, note: String = "", photo: UUID? = nil) {
        self.kind = kind; self.date = date; self.note = note; self.photo = photo
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(Kind.self, forKey: .kind)
        date = try c.decode(Date.self, forKey: .date)
        note = (try? c.decodeIfPresent(String.self, forKey: .note)) ?? ""
        photo = (try? c.decodeIfPresent(UUID.self, forKey: .photo)) ?? nil
        more = (try? c.decodeIfPresent([UUID].self, forKey: .more)) ?? []
    }

    private enum CodingKeys: String, CodingKey { case kind, date, note, photo, more }
}

/// Отчёт за день: что сделано (с долей), сколько людей и часов, что купить, фото и план на завтра.
struct DailyReport: Codable, Identifiable, Equatable {
    struct Line: Codable, Identifiable, Equatable {
        var id = UUID()
        var title: String
        var note: String = ""
        /// 0…1; nil — без процента («вынесли мусор»).
        var share: Double? = 1
    }

    var id = UUID()
    var date: Date
    /// Имя того, кто отчитался. «Вы» не пишем: в общем объекте отчёт откроет и второй человек.
    var author: String
    /// Мастер из команды; nil — отчёт записал сам участник объекта (хозяин, супруг).
    var authorID: UUID?
    var from: String = "9:00"
    var to: String = "18:00"
    var people: Int = 1
    var lines: [Line] = []
    /// «Нужно от вас»: что купить или решить.
    var needs: String = ""
    var photos: [UUID] = []
    var tomorrow: String = ""
    var accepted: Bool = false
    var createdAt = Date()
    /// Отчёт пришёл по ссылке мастера: какой (`CrewLink.id`) и номер последнего ответа в нём. nil — записали в приложении.
    var crew: UUID?
    var crewLast = 0

    init(date: Date, author: String, authorID: UUID? = nil) {
        self.date = date; self.author = author; self.authorID = authorID
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        date = (try? c.decode(Date.self, forKey: .date)) ?? Date()
        author = (try? c.decodeIfPresent(String.self, forKey: .author)) ?? ""
        authorID = try? c.decodeIfPresent(UUID.self, forKey: .authorID)
        from = (try? c.decodeIfPresent(String.self, forKey: .from)) ?? ""
        to = (try? c.decodeIfPresent(String.self, forKey: .to)) ?? ""
        people = (try? c.decodeIfPresent(Int.self, forKey: .people)) ?? 1
        lines = c.kept(.lines)
        needs = (try? c.decodeIfPresent(String.self, forKey: .needs)) ?? ""
        photos = c.kept(.photos)
        tomorrow = (try? c.decodeIfPresent(String.self, forKey: .tomorrow)) ?? ""
        accepted = (try? c.decodeIfPresent(Bool.self, forKey: .accepted)) ?? false
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? Date()
        crew = (try? c.decodeIfPresent(UUID.self, forKey: .crew)) ?? nil
        crewLast = (try? c.decodeIfPresent(Int.self, forKey: .crewLast)) ?? 0
    }

    private enum CodingKeys: String, CodingKey {
        case id, date, author, authorID, from, to, people, lines, needs, photos, tomorrow, accepted, createdAt, crew, crewLast
    }

    /// Записал сам участник объекта: просить его же «Принять» и «Ответить» незачем.
    var isOwn: Bool { authorID == nil }
    /// Отчёт мастера, который ещё не посмотрели.
    var awaitsAccept: Bool { !isOwn && !accepted }
}

/// Кто подписывает акт.
enum ActSigner: String, CaseIterable { case owner, executor }

/// Акт приёмки комнаты: что принимали, кто делал, сколько проверено, замечания, итог и подписи пальцем.
struct RoomAcceptanceAct: Codable, Identifiable, Equatable {
    var id = UUID()
    /// Комната; nil — объект целиком.
    var roomID: UUID?
    var room: String = ""
    /// День подписания; у черновика — день, когда его начали (на экране у черновика даты нет — `signedAt`).
    var date = Date()
    var works: String = ""
    var executor: String = ""
    var executorID: UUID?
    var checked: Int = 0
    var passed: Int = 0
    var remarkIDs: [UUID] = []
    /// Итог: «Принято с замечанием: исправить перепад до пт, 26 дек».
    var verdict: String = ""
    /// Что составило приложение. Пока совпадает с полем, человек его не правил — поле можно обновлять само;
    /// nil у работ и исполнителя — акт прошлой версии: его слова не трогаем.
    var autoVerdict: String?
    var autoWorks: String?
    var autoExecutor: String?
    /// Замечания на день подписи: подписанный акт не меняется, даже если замечание потом закрыли или удалили.
    var lines: [ActLine]?
    /// Подписали «Не принято»: в день подписи оставалось неисправленное замечание «Не принимать». Комната после такого
    /// акта не принята — исправят, и нужен новый.
    var refused = false
    /// Сколько удержать из оплаты до исправления замечаний, ₽; nil — не решали: приложение предлагает само (`ActHold`).
    var hold: Double?
    /// Подписи — PNG штриха пальцем.
    var ownerSignature: Data?
    var ownerSignedAt: Date?
    var executorSignature: Data?
    var executorSignedAt: Date?

    init(roomID: UUID?, room: String) {
        self.roomID = roomID; self.room = room
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        roomID = try? c.decodeIfPresent(UUID.self, forKey: .roomID)
        room = (try? c.decodeIfPresent(String.self, forKey: .room)) ?? ""
        date = (try? c.decodeIfPresent(Date.self, forKey: .date)) ?? Date()
        works = (try? c.decodeIfPresent(String.self, forKey: .works)) ?? ""
        executor = (try? c.decodeIfPresent(String.self, forKey: .executor)) ?? ""
        executorID = try? c.decodeIfPresent(UUID.self, forKey: .executorID)
        checked = (try? c.decodeIfPresent(Int.self, forKey: .checked)) ?? 0
        passed = (try? c.decodeIfPresent(Int.self, forKey: .passed)) ?? 0
        remarkIDs = (try? c.decodeIfPresent([UUID].self, forKey: .remarkIDs)) ?? []
        verdict = (try? c.decodeIfPresent(String.self, forKey: .verdict)) ?? ""
        autoVerdict = try? c.decodeIfPresent(String.self, forKey: .autoVerdict)
        autoWorks = (try? c.decodeIfPresent(String.self, forKey: .autoWorks)) ?? nil
        autoExecutor = (try? c.decodeIfPresent(String.self, forKey: .autoExecutor)) ?? nil
        lines = (try? c.decodeIfPresent([ActLine].self, forKey: .lines)) ?? nil
        refused = (try? c.decodeIfPresent(Bool.self, forKey: .refused)) ?? false
        hold = (try? c.decodeIfPresent(Double.self, forKey: .hold)) ?? nil
        ownerSignature = try? c.decodeIfPresent(Data.self, forKey: .ownerSignature)
        ownerSignedAt = try? c.decodeIfPresent(Date.self, forKey: .ownerSignedAt)
        executorSignature = try? c.decodeIfPresent(Data.self, forKey: .executorSignature)
        executorSignedAt = try? c.decodeIfPresent(Date.self, forKey: .executorSignedAt)
    }

    private enum CodingKeys: String, CodingKey {
        case id, roomID, room, date, works, executor, executorID, checked, passed, remarkIDs, verdict
        case autoVerdict, autoWorks, autoExecutor, lines, refused, hold
        case ownerSignature, ownerSignedAt, executorSignature, executorSignedAt
    }

    var signedByBoth: Bool { ownerSignature != nil && executorSignature != nil }
    /// Есть хотя бы одна подпись: содержимое больше не меняется.
    var isSigned: Bool { ownerSignature != nil || executorSignature != nil }
    /// Хозяин принял работу. Подпись мастера может прийти позже — о ней напомнит «Ждёт вас».
    var acceptsRoom: Bool { ownerSignature != nil && !refused }

    /// День подписания: у акта с двумя подписями — день второй; nil — не подписан, даты у акта ещё нет.
    var signedAt: Date? {
        guard isSigned else { return nil }
        return [ownerSignature == nil ? nil : ownerSignedAt, executorSignature == nil ? nil : executorSignedAt].compactMap { $0 }.max() ?? date
    }
}

/// Замечание в подписанном акте — каким оно было в день подписи.
struct ActLine: Codable, Equatable {
    var remarkID: UUID?
    var number: Int
    var title: String
    var room: String = ""
    var place: String = ""
    var due: Date?
    /// К дню подписи замечание было закрыто.
    var closed: Bool = false
    /// Фото «было» и «стало».
    var before: UUID?
    var after: UUID?

    init(_ remark: Remark) {
        remarkID = remark.id
        number = remark.number
        title = remark.title
        room = remark.room
        place = remark.place
        due = remark.due
        closed = remark.isClosed
        before = remark.beforePhoto
        after = remark.afterPhoto
    }

    var photo: UUID? { after ?? before }

    /// Под названием замечания: «Кухня, пол у окна · исправить до 25 дек». Комната — только в акте на весь объект.
    func caption(whole: Bool, day: (Date) -> String = RoomAcceptance.day) -> String {
        let spot = [whole ? room.tr : "", place].filter { !$0.isEmpty }.joined(separator: ", ")
        let when = closed ? "исправлено".tr : due.map { String(format: "исправить до %@".tr, day($0)) } ?? ""
        return [spot, when].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        remarkID = (try? c.decodeIfPresent(UUID.self, forKey: .remarkID)) ?? nil
        number = (try? c.decode(Int.self, forKey: .number)) ?? 0
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        room = (try? c.decodeIfPresent(String.self, forKey: .room)) ?? ""
        place = (try? c.decodeIfPresent(String.self, forKey: .place)) ?? ""
        due = (try? c.decodeIfPresent(Date.self, forKey: .due)) ?? nil
        closed = (try? c.decodeIfPresent(Bool.self, forKey: .closed)) ?? false
        before = (try? c.decodeIfPresent(UUID.self, forKey: .before)) ?? nil
        after = (try? c.decodeIfPresent(UUID.self, forKey: .after)) ?? nil
    }

    private enum CodingKeys: String, CodingKey { case remarkID, number, title, room, place, due, closed, before, after }
}

/// Скан комнаты после ремонта: строка «Скан после ремонта, 17 дек» внутри комнаты. Планом объекта не считается —
/// в списке комнат, в площади, на макете и в актах его нет.
struct RoomAfterScan: Codable, Identifiable, Equatable {
    var id = UUID()
    var roomID: UUID?
    var date = Date()
    /// Сам скан; nil — запись не прочиталась (сравнить нельзя, можно только удалить).
    var plan: FloorPlan?
    /// Сколько размеров разошлось с планом и какой был вывод — для строки в комнате без пересчёта.
    var issues: Int?

    init(id: UUID = UUID(), roomID: UUID?, date: Date = Date(), plan: FloorPlan?, issues: Int? = nil) {
        self.id = id; self.roomID = roomID; self.date = date; self.plan = plan; self.issues = issues
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        roomID = (try? c.decodeIfPresent(UUID.self, forKey: .roomID)) ?? nil
        date = (try? c.decodeIfPresent(Date.self, forKey: .date)) ?? Date()
        plan = (try? c.decodeIfPresent(FloorPlan.self, forKey: .plan)) ?? nil
        issues = (try? c.decodeIfPresent(Int.self, forKey: .issues)) ?? nil
    }

    private enum CodingKeys: String, CodingKey { case id, roomID, date, plan, issues }

    /// Скан после съёмки не правят: хватает номера плана и его файлов.
    static func == (a: RoomAfterScan, b: RoomAfterScan) -> Bool {
        a.id == b.id && a.roomID == b.roomID && a.date == b.date && a.issues == b.issues && a.plan?.id == b.plan?.id
            && a.plan?.modelFilename == b.plan?.modelFilename && a.plan?.segments.count == b.plan?.segments.count
    }
}

// MARK: - Гарантии: до какого дня можно вернуться в магазин или к мастеру
// Лежат в «Работах» объекта: уходят соавторам и в резервную копию. Чек остаётся чеком — гарантия на него только ссылается.

struct Warranty: Codable, Identifiable, Equatable {
    var id = UUID()
    /// На что: «Смеситель», «Плитка в ванной».
    var title: String
    /// Магазин или мастер.
    var seller = ""
    /// С какого дня.
    var start: Date
    var months: Int
    var receiptID: UUID?
    var createdAt = Date()

    init(id: UUID = UUID(), title: String, seller: String = "", start: Date, months: Int, receiptID: UUID? = nil, createdAt: Date = Date()) {
        self.id = id; self.title = title; self.seller = seller; self.start = start
        self.months = max(1, months); self.receiptID = receiptID; self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        seller = (try? c.decodeIfPresent(String.self, forKey: .seller)) ?? ""
        start = (try? c.decode(Date.self, forKey: .start)) ?? Date()
        months = max(1, (try? c.decode(Int.self, forKey: .months)) ?? 12)
        receiptID = (try? c.decodeIfPresent(UUID.self, forKey: .receiptID)) ?? nil
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? start
    }

    private enum CodingKeys: String, CodingKey { case id, title, seller, start, months, receiptID, createdAt }

    /// Последний день гарантии.
    func end(_ calendar: Calendar = .current) -> Date { calendar.date(byAdding: .month, value: months, to: calendar.startOfDay(for: start)) ?? start }

    /// Сколько осталось; меньше нуля — кончилась.
    func daysLeft(now: Date = Date(), calendar: Calendar = .current) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: end(calendar)).day ?? 0
    }

    /// Доля оставшегося срока — для кольца.
    func share(now: Date = Date(), calendar: Calendar = .current) -> Double {
        let all = calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: end(calendar)).day ?? 0
        guard all > 0 else { return 0 }
        return min(1, max(0, Double(daysLeft(now: now, calendar: calendar)) / Double(all)))
    }

    enum Left: Equatable { case years(Int), months(Int), days(Int), over }

    /// Как сказать, сколько осталось: годами, потом месяцами, потом днями.
    func left(now: Date = Date(), calendar: Calendar = .current) -> Left {
        let days = daysLeft(now: now, calendar: calendar)
        guard days >= 0 else { return .over }
        let parts = calendar.dateComponents([.year, .month], from: calendar.startOfDay(for: now), to: end(calendar))
        let years = parts.year ?? 0, months = parts.month ?? 0
        if years >= 2 { return .years(years) }
        let all = years * 12 + months
        return all >= 2 ? .months(all) : .days(days)
    }

    /// Скоро кончится: два месяца — время проверить вещь и вернуться с чеком.
    func isSoon(now: Date = Date(), calendar: Calendar = .current) -> Bool { (0..<60).contains(daysLeft(now: now, calendar: calendar)) }

    /// Что кончится раньше — первым; кончившиеся — в конце.
    static func sorted(_ list: [Warranty], now: Date = Date(), calendar: Calendar = .current) -> [Warranty] {
        list.sorted { a, b in
            let x = a.daysLeft(now: now, calendar: calendar), y = b.daysLeft(now: now, calendar: calendar)
            return (x < 0) == (y < 0) ? (x, a.title) < (y, b.title) : x >= 0
        }
    }
}
