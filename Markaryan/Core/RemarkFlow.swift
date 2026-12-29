import Foundation

// MARK: - Путь замечания: новое → у мастера → исправлено → закрыто, с возвратом в работу
//
// Раньше у ещё не исправленного замечания главной кнопкой было «Принять» — одно касание закрывало его навсегда, «у
// мастера» стояло, даже если сообщение не отправили, а поправить текст или срок было нельзя. Здесь правила одни на все
// экраны: какая кнопка главная, когда замечание на самом деле у мастера, что ему уходит и что остаётся в истории.
// Только Foundation: проверяется тестами (Tests/Works).

/// Что человек вписывает в форме замечания — в новом и при правке прежнего.
struct RemarkDraft: Equatable {
    var title = ""
    var detail = ""
    /// Комната; nil — объект целиком.
    var roomID: UUID?
    var room = ""
    var place = ""
    /// Стена, у которой поставили метку на макете.
    var wall: Int?
    /// Точное место на ней — когда его узнала камера.
    var spot: WallSpot?
    var severity: Remark.Severity = .fix
    var assigneeID: UUID?
    var assignee = ""
    var due: Date?
    var photo: UUID?

    init(title: String = "", roomID: UUID? = nil, room: String = "") {
        self.title = title; self.roomID = roomID; self.room = room
    }

    init(_ remark: Remark) {
        title = remark.title; detail = remark.detail
        roomID = remark.roomID; room = remark.room; place = remark.place; wall = remark.wall; spot = remark.spot
        severity = remark.severity
        assigneeID = remark.assigneeID; assignee = remark.assignee
        due = remark.due; photo = remark.beforePhoto
    }

    /// Замечание из проверки: что нашли, на сколько больше нормы и сама норма.
    init(check: AcceptanceCheck) {
        roomID = check.roomID; room = check.room; photo = check.photoID
        if let kind = check.measureKind {
            title = kind.title.tr
            detail = [check.measureText, check.norm.tr].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
        } else if let point = check.point.flatMap({ AcceptancePoint.point($0) }) {
            title = String(format: "%@: есть замечание".tr, point.title.tr)
        } else {
            // «2. Скол на плитке» — номер кружка на фото, в названии он ни к чему.
            title = Self.withoutNumber(check.title.tr)
            detail = [check.detail.tr, check.norm.tr].filter { !$0.isEmpty }.joined(separator: "\n")
        }
    }

    var cleanTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Без лишних пробелов и пустых строк по краям — так и хранится.
    var trimmed: RemarkDraft {
        var draft = self
        draft.title = cleanTitle
        draft.place = place.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.detail = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        return draft
    }

    /// Почему ещё нельзя сохранить (русский ключ); nil — можно. Кнопка серая — под ней эта причина.
    var problem: String? { cleanTitle.isEmpty ? "Напишите, что не так" : nil }

    static func withoutNumber(_ title: String) -> String {
        let head = title.prefix { $0.isNumber }
        guard !head.isEmpty, title.dropFirst(head.count).hasPrefix(". ") else { return title }
        return String(title.dropFirst(head.count + 2))
    }
}

/// Действие на экране замечания.
enum RemarkStep: String, CaseIterable {
    /// Отправить мастеру: фото, комната, место, срок.
    case send
    /// Срок прошёл — напомнить тем же сообщением.
    case remind
    /// Мастер исправил, хозяин проверил — принять.
    case accept
    /// Исправлено без переписки: закрыть, фото не обязательно.
    case close
    /// Исправили плохо — вернуть мастеру.
    case giveBack
    /// Закрыли зря — вернуть в работу.
    case reopen

    /// Русский ключ кнопки.
    var title: String {
        switch self {
        case .send: return "Отправить мастеру"
        case .remind: return "Напомнить"
        case .accept: return "Принять"
        case .close: return "Исправлено, закрыть"
        case .giveBack: return "Вернуть мастеру"
        case .reopen: return "Вернуть в работу"
        }
    }
}

extension Remark {
    /// Мастер получил замечание таким, каким оно написано сейчас: после возврата или правки — уже нет.
    var isDelivered: Bool {
        guard let sentAt else { return status == .sent }
        return sentAt >= ([returnedAt, editedAt].compactMap { $0 }.max() ?? .distantPast)
    }

    /// Ждёт отправки мастеру.
    var needsSending: Bool { !isClosed && !awaitsCheck && !isDelivered }

    /// Главная (жёлтая) и вторая кнопка экрана замечания. «Принять» — только когда исправлено.
    var steps: (main: RemarkStep?, second: RemarkStep?) { steps(now: Date()) }

    func steps(now: Date, calendar: Calendar = .current) -> (main: RemarkStep?, second: RemarkStep?) {
        if isClosed { return (nil, .reopen) }
        if awaitsCheck { return (.accept, .giveBack) }
        if needsSending { return (.send, .close) }
        return isOverdue(now: now, calendar: calendar) ? (.remind, .close) : (.close, .remind)
    }

    /// Состояние словами (русский ключ). «У мастера» — только если сообщение на самом деле ушло.
    var stateTitle: String {
        switch status {
        case .accepted: return "закрыто"
        case .fixed: return "проверьте"
        case .open, .sent, .returned:
            if needsSending { return assignee.isEmpty && status == .open ? "новое" : "не отправлено" }
            return status == .returned ? "вернули мастеру" : "у мастера"
        }
    }

    // MARK: Шаги

    /// Замечание прошлой версии хранило только даты. Перед новым шагом переносим их в историю: иначе «ушло мастеру» и
    /// «исправлено» пропали бы из пути, как только в нём появится первая запись.
    private mutating func keepPast() { if log.isEmpty { log = pastByDates } }

    private var pastByDates: [RemarkEvent] {
        var events: [RemarkEvent] = []
        if let sentAt { events.append(RemarkEvent(.sent, date: sentAt)) }
        if let fixedAt { events.append(RemarkEvent(.fixed, date: fixedAt, note: fixNote, photo: afterPhoto)) }
        if let closedAt, isClosed { events.append(RemarkEvent(.accepted, date: closedAt)) }
        return events
    }

    /// Сообщение ушло. Зовут только после того, как окно отправки сказало «отправлено».
    mutating func send(to worker: RemarkWorker? = nil, at date: Date = Date()) {
        keepPast()
        if let worker {
            assigneeID = worker.id
            assignee = worker.name
        }
        if status == .open { status = .sent }
        sentAt = date
        log.append(RemarkEvent(.sent, date: date, note: assignee))
    }

    /// Мастер исправил: фото «стало» и его ответ — ждёт проверки хозяина.
    mutating func fix(photo: UUID? = nil, note: String = "", at date: Date = Date()) {
        keepPast()
        status = .fixed
        fixedAt = date
        // Прежняя проверка — про прежнее фото.
        photoCheck = ""
        if let photo { afterPhoto = photo }
        if !note.isEmpty { fixNote = note }
        log.append(RemarkEvent(.fixed, date: date, note: note, photo: photo))
    }

    /// Мастер ответил по ссылке. Первое фото — «стало», остальные остаются в истории рядом с ним.
    mutating func fix(photos: [UUID], note: String, at date: Date) {
        fix(photo: photos.first, note: note, at: date)
        // Слова прошлой попытки к этой не относятся.
        fixNote = note
        log[log.count - 1].more = Array(photos.dropFirst())
    }

    /// Мастер передумал: «Исправил» нажато по ошибке. Замечание снова у него — раз ответил, значит, видел его.
    mutating func undoFix(at date: Date = Date()) {
        guard awaitsCheck else { return }
        if log.last?.kind == .fixed { log.removeLast() }
        afterPhoto = nil
        fixedAt = nil
        fixNote = ""
        status = pending
        guard !isDelivered else { return }
        sentAt = [date, returnedAt, editedAt].compactMap { $0 }.max()
        if status == .open { status = .sent }
    }

    /// Принято: замечание закрыто. `note` — почему, если закрылось само (по двум фото).
    mutating func accept(note: String = "", at date: Date = Date()) {
        keepPast()
        status = .accepted
        closedAt = date
        log.append(RemarkEvent(.accepted, date: date, note: note))
    }

    /// Сравнили «было» и «стало». Точно исправлено — замечание закрывается само; иначе решает человек. true — закрылось.
    @discardableResult
    mutating func judge(_ verdict: FixVerdict, at date: Date = Date()) -> Bool {
        // Слов нет — остаётся сам итог: проверка сделана и оплачена.
        photoCheck = verdict.note.isEmpty ? verdict.title.tr : verdict.note
        guard verdict.closes, awaitsCheck else { return false }
        accept(note: verdict.note, at: date)
        return true
    }

    /// Закрыли по ошибке («Отменить»): замечание там же, где было, а не «вернули мастеру».
    mutating func undoAccept() {
        guard isClosed else { return }
        if log.last?.kind == .accepted { log.removeLast() }
        closedAt = nil
        status = fixedAt == nil ? pending : .fixed
    }

    /// Где замечание, пока его не исправили: новое, у мастера или вернули ему.
    private var pending: Status {
        if let returnedAt, returnedAt >= sentAt ?? .distantPast { return .returned }
        return log.contains { $0.kind == .returned } ? .returned : (sentAt == nil ? .open : .sent)
    }

    /// Вернуть мастеру или, если уже закрыто, снова в работу. Фото прошлой попытки уходит в историю, а не пропадает.
    mutating func giveBack(note: String = "", photo: UUID? = nil, at date: Date = Date()) {
        keepPast()
        // Прежние экраны писали фото и ответ мастера мимо истории.
        let shown = afterPhoto == nil || log.contains { $0.photo == afterPhoto }
        let told = fixNote.isEmpty || log.contains { $0.note == fixNote }
        if !shown || !told { log.append(RemarkEvent(.fixed, date: fixedAt ?? date, note: fixNote, photo: afterPhoto)) }
        status = .returned
        returnedAt = date
        returnNote = note
        afterPhoto = nil
        // Ответ про прошлую попытку остаётся в истории: к новой он не относится.
        fixNote = ""
        photoCheck = ""
        fixedAt = nil
        closedAt = nil
        log.append(RemarkEvent(.returned, date: date, note: note, photo: photo))
    }

    /// Фото для мастера: у нового — «было», у возвращённого — то, что не приняли, и «было».
    var photosToSend: [UUID] {
        var photos: [UUID] = []
        if status == .returned {
            let last = log.last { $0.kind == .returned }?.photo ?? log.last { $0.kind == .fixed && $0.photo != nil }?.photo
            if let last { photos.append(last) }
        }
        if let beforePhoto, !photos.contains(beforePhoto) { photos.append(beforePhoto) }
        return photos
    }

    // MARK: Путь для экрана

    struct PathStep: Equatable {
        /// Русский ключ.
        var title: String
        /// nil — этого ещё не было: шаг, который сейчас ждём.
        var date: Date?
        var note: String = ""
        var photo: UUID?
        /// Остальные фото шага: мастер прислал по ссылке несколько.
        var more: [UUID] = []
    }

    /// Что уже было и чего ждём: «нашли → ушло мастеру → исправлено → вернули → …».
    var path: [PathStep] {
        var steps = [PathStep(title: "нашли", date: createdAt, photo: beforePhoto)]
        for event in log.isEmpty ? pastByDates : log {
            let title: String
            switch event.kind {
            case .sent: title = "ушло мастеру"
            case .fixed: title = "исправлено"
            case .returned: title = "вернули в работу"
            case .accepted: title = "закрыто"
            }
            steps.append(PathStep(title: title, date: event.date, note: event.note, photo: event.photo, more: event.more))
        }
        if awaitsCheck { steps.append(PathStep(title: "ваша проверка")) }
        else if needsSending { steps.append(PathStep(title: "отправить мастеру")) }
        else if !isClosed { steps.append(PathStep(title: "ждём мастера")) }
        return steps
    }
}

/// Ответ на «исправлено ли»: ИИ сравнил снимки «было» и «стало».
struct FixVerdict: Decodable, Equatable {
    enum State: String, Decodable { case fixed, left, unsure }
    var state: State
    /// На обоих снимках одно и то же место.
    var samePlace: Bool
    /// Одной короткой фразой: «Скола больше нет».
    var note: String

    init(state: State, samePlace: Bool, note: String) { self.state = state; self.samePlace = samePlace; self.note = note }

    private enum CodingKeys: String, CodingKey { case state, samePlace, note }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        state = (try? c.decode(State.self, forKey: .state)) ?? .unsure
        samePlace = (try? c.decode(Bool.self, forKey: .samePlace)) ?? false
        note = ((try? c.decode(String.self, forKey: .note)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Закрываем сами, только когда сомнений нет и снято то же место.
    var closes: Bool { state == .fixed && samePlace }

    /// Русский ключ.
    var title: String {
        if !samePlace { return "На фото другое место" }
        switch state {
        case .fixed: return "Исправлено"
        case .left: return "Ещё не исправлено"
        case .unsure: return "По фото не понять"
        }
    }
}

// MARK: Сообщение мастеру

/// Текст замечаний для мастера: номер, комната и место, что не так, до какого числа. Фото уходят рядом (`photosToSend`).
enum RemarkMessage {
    /// «Замечание 3 · Санузел, пол у ванны · нет затирки · исправить до 25 дек».
    static func line(_ remark: Remark, room: String, day: (Date) -> String = RoomAcceptance.day) -> String {
        let head: String
        // Тому, кто замечание ещё не видел (новый мастер, закрыли и вернули до отправки), «не принято» непонятно.
        if remark.status == .returned, remark.sentAt != nil { head = String(format: "Замечание %lld не принято".tr, remark.number) }
        else { head = String(format: "Замечание %lld".tr, remark.number) }
        let place = [room, remark.place].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: ", ")
        let due = remark.due.map { String(format: "исправить до %@".tr, day($0)) } ?? ""
        return [head, place, remark.title, due].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Одно замечание — строка и подробности; несколько — список с названием объекта. `room` — название комнаты замечания.
    static func text(_ remarks: [Remark], object: String, remind: Bool = false, room: (Remark) -> String,
                     day: (Date) -> String = RoomAcceptance.day) -> String {
        let list = remarks.sorted { $0.number < $1.number }
        func full(_ remark: Remark) -> String {
            var lines = [line(remark, room: room(remark), day: day)]
            if remark.status == .returned, !remark.returnNote.isEmpty { lines.append(String(format: "Что не так: %@".tr, remark.returnNote)) }
            if !remark.detail.isEmpty { lines.append(remark.detail) }
            return lines.joined(separator: "\n")
        }
        var out: [String] = []
        if remind { out.append("Напоминаю, срок прошёл:".tr) }
        if list.count > 1 { out.append(String(format: "Замечания: %@".tr, object)) }
        return (out + list.map(full)).joined(separator: list.count > 1 ? "\n\n" : "\n")
    }
}

/// Отчёт за день словами: «Отправить» шлёт их вместе со снимками (`report.photos`).
enum ReportMessage {
    static func text(_ report: DailyReport, day: (Date) -> String = RoomAcceptance.day) -> String {
        var out = [[String(format: "Отчёт за %@".tr, day(report.date)), report.author].filter { !$0.isEmpty }.joined(separator: " · ")]
        out += report.lines.map { line in
            "• " + line.title + (line.shareWords.map { " — " + $0 } ?? "") + (line.note.isEmpty ? "" : " (\(line.note))")
        }
        if !report.needs.isEmpty { out.append(String(format: "Нужно: %@".tr, report.needs)) }
        if !report.tomorrow.isEmpty { out.append(String(format: "Завтра: %@".tr, report.tomorrow)) }
        return out.joined(separator: "\n")
    }
}

extension DailyReport.Line {
    /// «60 %»; работа идёт, а доли ещё нет — «в работе». nil — строка без процента.
    var shareWords: String? { share.map { $0 > 0 ? "\(Int((min($0, 1) * 100).rounded())) %" : "в работе".tr } }
}

// MARK: Действия над списком

/// Удалённое замечание — чтобы «Отменить» вернуло его на место вместе с проверкой, которая его нашла.
struct RemovedRemark: Equatable {
    var remark: Remark
    var index: Int
    var check: AcceptanceCheck?
    var checkIndex: Int = 0
}

extension ObjectWorks {
    @discardableResult
    mutating func add(_ draft: RemarkDraft, checkID: UUID? = nil, at date: Date = Date()) -> Remark {
        let draft = draft.trimmed
        var remark = Remark(number: nextRemarkNumber, title: draft.title, roomID: draft.roomID, room: draft.room,
                            place: draft.place, detail: draft.detail, severity: draft.severity,
                            assigneeID: draft.assigneeID, assignee: draft.assignee, due: draft.due, beforePhoto: draft.photo,
                            checkID: checkID, createdAt: date)
        remark.wall = draft.roomID == nil ? nil : draft.wall
        remark.spot = remark.wall == nil ? nil : draft.spot
        remarks.append(remark)
        lastNumber = max(lastNumber, remark.number)
        return remark
    }

    mutating func change(_ id: UUID, _ body: (inout Remark) -> Void) {
        guard let index = remarks.firstIndex(where: { $0.id == id }) else { return }
        body(&remarks[index])
        tidy()
    }

    /// Правка замечания. Отправленное раньше — уже старое: мастеру надо отправить ещё раз; другому мастеру — заново.
    mutating func edit(_ id: UUID, with draft: RemarkDraft, at date: Date = Date()) {
        // Лишний пробел в конце — не правка: из‑за него замечание просилось бы к мастеру ещё раз.
        let draft = draft.trimmed
        guard draft.problem == nil, let before = remark(id).map({ RemarkDraft($0) }), before != draft else { return }
        // Комнату замечания поправили — его проверка едет с ним, иначе в прежней осталась бы проблема без замечания.
        if before.roomID != draft.roomID {
            for index in checks.indices where checks[index].remarkID == id {
                checks[index].roomID = draft.roomID
                checks[index].room = draft.room
            }
        }
        change(id) { remark in
            remark.title = draft.title
            remark.detail = draft.detail
            remark.roomID = draft.roomID
            // Выбрали объект целиком — прежней комнаты у замечания больше нет.
            remark.room = draft.roomID == nil && before.roomID != nil ? "" : draft.room
            remark.place = draft.place
            // Другая комната — другие стены.
            remark.wall = before.roomID == draft.roomID ? draft.wall : nil
            remark.spot = remark.wall != nil && remark.wall == before.wall ? draft.spot : nil
            remark.severity = draft.severity
            remark.due = draft.due
            remark.beforePhoto = draft.photo
            let moved = remark.assigneeID != draft.assigneeID || remark.assignee != draft.assignee
            remark.assigneeID = draft.assigneeID
            remark.assignee = draft.assignee
            if moved, remark.sentAt != nil, !remark.isClosed, !remark.awaitsCheck {
                remark.sentAt = nil
                if remark.status == .sent { remark.status = .open }
            } else if remark.sentAt != nil {
                remark.editedAt = date
            }
        }
    }

    /// Замечания ушли мастеру (после ответа окна отправки).
    mutating func markSent(_ ids: [UUID], to worker: RemarkWorker? = nil, at date: Date = Date()) {
        for id in ids { change(id) { if !$0.isClosed { $0.send(to: worker, at: date) } } }
    }

    /// Ждут отправки, по мастерам: «Ивану — 2, Петру — 1»; без мастера — последними.
    func unsent() -> [(worker: RemarkWorker?, remarks: [Remark])] {
        var order: [String] = []
        var groups: [String: [Remark]] = [:]
        for remark in remarks.filter(\.needsSending).sorted(by: { $0.number < $1.number }) {
            let key = remark.assigneeID?.uuidString ?? remark.assignee
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(remark)
        }
        return order.sorted { ($0.isEmpty ? 1 : 0) < ($1.isEmpty ? 1 : 0) }.map { key in
            let list = groups[key] ?? []
            let worker = key.isEmpty ? nil : list.first.map { RemarkWorker(id: $0.assigneeID, name: $0.assignee) }
            return (worker, list)
        }
    }

    /// Удалить замечание. Ошибочная находка ИИ и пункт чек‑листа уходят вместе с ним, замер остаётся: его число — факт.
    mutating func removeRemark(_ id: UUID) -> RemovedRemark? {
        guard let index = remarks.firstIndex(where: { $0.id == id }) else { return nil }
        var removed = RemovedRemark(remark: remarks.remove(at: index), index: index)
        if let at = checks.firstIndex(where: { $0.remarkID == id }) {
            removed.check = checks[at]
            removed.checkIndex = at
            if !checks[at].ok, checks[at].kind == .defect || checks[at].kind == .point { checks.remove(at: at) }
        }
        tidy()
        return removed
    }

    /// «Отменить» удаление.
    mutating func restore(_ removed: RemovedRemark) {
        guard !remarks.contains(where: { $0.id == removed.remark.id }) else { return }
        remarks.insert(removed.remark, at: min(removed.index, remarks.count))
        if let check = removed.check {
            if let at = checks.firstIndex(where: { $0.id == check.id }) { checks[at] = check }
            else { checks.insert(check, at: min(removed.checkIndex, checks.count)) }
        }
        tidy()
    }
}
