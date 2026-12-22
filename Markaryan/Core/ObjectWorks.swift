import Foundation

// MARK: - «Работы и приёмка» объекта: график, замечания, отчёты мастера, акты с подписями.
// Хранится в самом объекте (ProjectWorkspace.works): уходит соавторам и в резервную копию, а не живёт только в смете.
// Только Foundation — проверяется тестами без UIKit.

struct ObjectWorks: Codable, Equatable {
    var schedule: [WorkItem] = []
    var remarks: [Remark] = []
    var reports: [DailyReport] = []
    var acts: [RoomAcceptanceAct] = []

    init() {}

    // Поле за полем: новая версия может добавить поля, старая читает то, что знает.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schedule = (try? c.decodeIfPresent([WorkItem].self, forKey: .schedule)) ?? []
        remarks = (try? c.decodeIfPresent([Remark].self, forKey: .remarks)) ?? []
        reports = (try? c.decodeIfPresent([DailyReport].self, forKey: .reports)) ?? []
        acts = (try? c.decodeIfPresent([RoomAcceptanceAct].self, forKey: .acts)) ?? []
    }

    private enum CodingKeys: String, CodingKey { case schedule, remarks, reports, acts }

    var isEmpty: Bool { schedule.isEmpty && remarks.isEmpty && reports.isEmpty && acts.isEmpty }

    /// Следующий номер замечания (номера не переиспользуются).
    var nextRemarkNumber: Int { (remarks.map(\.number).max() ?? 0) + 1 }

    /// Сдача — конец последней работы графика.
    var finish: Date? { schedule.map(\.end).max() }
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

    init(id: UUID = UUID(), title: String, place: String = "", start: Date, end: Date, status: Status = .waiting,
         progress: Double = 0, kind: Kind = .work, note: String = "") {
        self.id = id; self.title = title; self.place = place; self.start = start; self.end = max(end, start)
        self.status = status; self.progress = progress; self.kind = kind; self.note = note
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
    }

    private enum CodingKeys: String, CodingKey { case id, title, place, start, end, status, progress, kind, note }

    /// Идёт в этот день (по календарным дням).
    func covers(_ day: Date, calendar: Calendar = .current) -> Bool {
        let d = calendar.startOfDay(for: day)
        return calendar.startOfDay(for: start) <= d && d <= calendar.startOfDay(for: end)
    }
}

/// Замечание приёмки: номер, что не так, где, насколько важно, кто и до какого срока исправляет, фото «было» и «стало».
struct Remark: Codable, Identifiable, Equatable {
    enum Severity: String, Codable, CaseIterable { case minor, fix, reject }
    enum Status: String, Codable { case open, sent, fixed, accepted, returned }

    var id = UUID()
    var number: Int
    var title: String
    var roomID: UUID?
    var place: String = ""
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
    var sentAt: Date?
    var fixedAt: Date?
    var closedAt: Date?
    /// Что ответил мастер: «Затёр угол эпоксидной затиркой».
    var fixNote: String = ""

    init(number: Int, title: String, roomID: UUID? = nil, place: String = "", severity: Severity = .fix,
         assigneeID: UUID? = nil, assignee: String = "", due: Date? = nil, beforePhoto: UUID? = nil) {
        self.number = number; self.title = title; self.roomID = roomID; self.place = place; self.severity = severity
        self.assigneeID = assigneeID; self.assignee = assignee; self.due = due; self.beforePhoto = beforePhoto
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        number = (try? c.decode(Int.self, forKey: .number)) ?? 0
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        roomID = try? c.decodeIfPresent(UUID.self, forKey: .roomID)
        place = (try? c.decodeIfPresent(String.self, forKey: .place)) ?? ""
        severity = (try? c.decodeIfPresent(Severity.self, forKey: .severity)) ?? .fix
        assigneeID = try? c.decodeIfPresent(UUID.self, forKey: .assigneeID)
        assignee = (try? c.decodeIfPresent(String.self, forKey: .assignee)) ?? ""
        due = try? c.decodeIfPresent(Date.self, forKey: .due)
        beforePhoto = try? c.decodeIfPresent(UUID.self, forKey: .beforePhoto)
        afterPhoto = try? c.decodeIfPresent(UUID.self, forKey: .afterPhoto)
        status = (try? c.decodeIfPresent(Status.self, forKey: .status)) ?? .open
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? Date()
        sentAt = try? c.decodeIfPresent(Date.self, forKey: .sentAt)
        fixedAt = try? c.decodeIfPresent(Date.self, forKey: .fixedAt)
        closedAt = try? c.decodeIfPresent(Date.self, forKey: .closedAt)
        fixNote = (try? c.decodeIfPresent(String.self, forKey: .fixNote)) ?? ""
    }

    private enum CodingKeys: String, CodingKey {
        case id, number, title, roomID, place, severity, assigneeID, assignee, due, beforePhoto, afterPhoto, status
        case createdAt, sentAt, fixedAt, closedAt, fixNote
    }

    var isClosed: Bool { status == .accepted }
    /// Ждёт проверки владельца: мастер отметил «исправлено».
    var awaitsCheck: Bool { status == .fixed }
    var overdue: Bool { !isClosed && (due.map { $0 < Calendar.current.startOfDay(for: Date()) } ?? false) }
}

/// Отчёт мастера за день: что сделано (с долей), сколько людей и часов, что купить, фото и план на завтра.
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
    var author: String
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
        lines = (try? c.decodeIfPresent([Line].self, forKey: .lines)) ?? []
        needs = (try? c.decodeIfPresent(String.self, forKey: .needs)) ?? ""
        photos = (try? c.decodeIfPresent([UUID].self, forKey: .photos)) ?? []
        tomorrow = (try? c.decodeIfPresent(String.self, forKey: .tomorrow)) ?? ""
        accepted = (try? c.decodeIfPresent(Bool.self, forKey: .accepted)) ?? false
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? Date()
    }

    private enum CodingKeys: String, CodingKey {
        case id, date, author, authorID, from, to, people, lines, needs, photos, tomorrow, accepted, createdAt
    }
}

/// Акт приёмки комнаты: что принимали, кто делал, сколько проверено, замечания, итог и подписи пальцем.
struct RoomAcceptanceAct: Codable, Identifiable, Equatable {
    var id = UUID()
    var roomID: UUID?
    var room: String = ""
    var date = Date()
    var works: String = ""
    var executor: String = ""
    var executorID: UUID?
    var checked: Int = 0
    var passed: Int = 0
    var remarkIDs: [UUID] = []
    /// Итог: «Принято с замечанием: исправить перепад до пт, 26 дек».
    var verdict: String = ""
    /// Итог, который составило приложение: пока он совпадает с `verdict`, человек его не правил и итог можно обновить.
    var autoVerdict: String?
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
        ownerSignature = try? c.decodeIfPresent(Data.self, forKey: .ownerSignature)
        ownerSignedAt = try? c.decodeIfPresent(Date.self, forKey: .ownerSignedAt)
        executorSignature = try? c.decodeIfPresent(Data.self, forKey: .executorSignature)
        executorSignedAt = try? c.decodeIfPresent(Date.self, forKey: .executorSignedAt)
    }

    private enum CodingKeys: String, CodingKey {
        case id, roomID, room, date, works, executor, executorID, checked, passed, remarkIDs, verdict, autoVerdict
        case ownerSignature, ownerSignedAt, executorSignature, executorSignedAt
    }

    var signedByBoth: Bool { ownerSignature != nil && executorSignature != nil }
}
