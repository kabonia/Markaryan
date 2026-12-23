import Foundation

// MARK: - «Работы» двух участников: слияние по одной записи
//
// Раньше замечания, отчёты, акты и график сливались одним куском: более поздняя правка одного стирала всё, что за это
// время сделал другой. Теперь у каждой записи своя отметка времени и своё «надгробие» — как у задач и комнат
// (ProjectWorkspace.stamps / deletedIDs). Соавтор на прошлой версии ставит одну отметку на всю книгу — её тоже понимаем.
// Только Foundation: проверяется тестами (Tests/Works).

enum WorksKey {
    /// Одна отметка на всю книгу — так писали прошлые версии (и пишем мы, чтобы они нас понимали).
    static let book = "worksBook"
    static let remark = "remark:", report = "report:", act = "act:", work = "job:", check = "inspect:", scan = "after:", stage = "stage:"
    static let link = "crew:", handover = "handed:"
}

/// Слияние «Работ» с этого iPhone (`local`) и с сервера (`remote`).
struct WorksMerge {
    var localStamps: [String: Date]
    var remoteStamps: [String: Date]
    /// Удалённые записи обоих участников: ключ → когда.
    var deleted: [String: Date]

    struct Result {
        var works: ObjectWorks?
        /// Замечания, которым сменили номер: их отметка — «сейчас», чтобы новый номер разошёлся по всем телефонам.
        var renumbered: [UUID] = []
    }

    func merge(_ local: ObjectWorks?, _ remote: ObjectWorks?) -> Result {
        guard let local, let remote else {
            // У одного «Работ» ещё нет — берём те, что есть, но удалённое не возвращаем.
            guard var only = local ?? remote else { return Result(works: nil) }
            only = kept(only)
            return Result(works: only.isEmpty ? nil : only)
        }
        var out = ObjectWorks()
        out.schedule = list(WorksKey.work, local.schedule, remote.schedule, key: { $0.id.uuidString }) { $0.adopt(from: $1) }
        out.remarks = list(WorksKey.remark, local.remarks, remote.remarks, key: { $0.id.uuidString }) { $0.adopt(from: $1) }
        out.reports = reports(local.reports, remote.reports)
        out.acts = acts(local.acts, remote.acts)
        out.checks = list(WorksKey.check, local.checks, remote.checks, key: { $0.id.uuidString }) { _, _ in }
        out.scans = list(WorksKey.scan, local.scans, remote.scans, key: { $0.id.uuidString }) { _, _ in }
        out.stages = list(WorksKey.stage, local.stages, remote.stages, key: { $0.id }) { _, _ in }
        out.links = links(local.links, remote.links)
        out.handovers = list(WorksKey.handover, local.handovers, remote.handovers, key: { $0.id.uuidString }) { _, _ in }
        out.lastNumber = max(local.lastNumber, remote.lastNumber)
        let renumbered = out.renumber()
        out.tidy()
        return Result(works: out.isEmpty ? nil : out, renumbered: renumbered)
    }

    /// Чья копия записи новее. Своих отметок нет или они одинаковы (правил соавтор на прошлой версии) — решает
    /// отметка всей книги; `tie` — вторая сторона могла не знать новых полей.
    private func pick(_ key: String) -> (local: Bool, tie: Bool) {
        let l = localStamps[key], r = remoteStamps[key]
        if l != r { return ((l ?? .distantPast) > (r ?? .distantPast), false) }
        return ((localStamps[WorksKey.book] ?? .distantPast) > (remoteStamps[WorksKey.book] ?? .distantPast), true)
    }

    private func alive(_ key: String) -> Bool {
        guard let buried = deleted[key] else { return true }
        return max(localStamps[key] ?? .distantPast, remoteStamps[key] ?? .distantPast) > buried
    }

    private func list<T>(_ prefix: String, _ local: [T], _ remote: [T], key: (T) -> String, adopt: (inout T, T) -> Void) -> [T] {
        let mine = Dictionary(local.map { (key($0), $0) }, uniquingKeysWith: { first, _ in first })
        var out: [T] = []
        var seen = Set<String>()
        for item in remote {
            let k = key(item)
            guard seen.insert(k).inserted, alive(prefix + k) else { continue }
            guard let own = mine[k] else { out.append(item); continue }
            let choice = pick(prefix + k)
            var next = choice.local ? own : item
            if choice.tie { adopt(&next, choice.local ? item : own) }
            out.append(next)
        }
        for item in local {
            let k = key(item)
            guard seen.insert(k).inserted, alive(prefix + k) else { continue }
            out.append(item)
        }
        return out
    }

    /// Акты: подпись важнее времени правки — подписанный текст не меняется, а подписи с двух телефонов под одним
    /// текстом складываются.
    private func acts(_ local: [RoomAcceptanceAct], _ remote: [RoomAcceptanceAct]) -> [RoomAcceptanceAct] {
        let mine = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let theirs = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return list(WorksKey.act, local, remote, key: { $0.id.uuidString }) { _, _ in }.map { picked in
            guard let l = mine[picked.id], let r = theirs[picked.id] else { return picked }
            func signs(_ act: RoomAcceptanceAct) -> Int { (act.ownerSignature == nil ? 0 : 1) + (act.executorSignature == nil ? 0 : 1) }
            guard signs(l) + signs(r) > 0 else { return picked }
            var best = signs(l) == signs(r) ? picked : (signs(l) > signs(r) ? l : r)
            let other = best == l ? r : l
            guard best.works == other.works, best.executor == other.executor, best.verdict == other.verdict else { return best }
            if best.ownerSignature == nil, let png = other.ownerSignature {
                best.ownerSignature = png
                best.ownerSignedAt = other.ownerSignedAt
            }
            if best.executorSignature == nil, let png = other.executorSignature {
                best.executorSignature = png
                best.executorSignedAt = other.executorSignedAt
            }
            if best.lines == nil { best.lines = other.lines }
            return best
        }
    }

    /// Отчёт мастера по ссылке дополняет один телефон, а «Принять» могли нажать на другом: верна та сторона, где ответов
    /// мастера больше, — иначе «Принято» стёрло бы то, чего второй человек ещё не видел.
    private func reports(_ local: [DailyReport], _ remote: [DailyReport]) -> [DailyReport] {
        let mine = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let theirs = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return list(WorksKey.report, local, remote, key: { $0.id.uuidString }) { $0.adopt(from: $1) }.map { picked in
            guard let l = mine[picked.id], let r = theirs[picked.id], l.crew != nil, r.crew != nil, l.crewLast != r.crewLast else { return picked }
            return l.crewLast > r.crewLast ? l : r
        }
    }

    /// Ссылки: записанный ответ второй раз не записывается, закрытая ссылка снова не открывается — чья бы правка ни была новее.
    private func links(_ local: [CrewLink], _ remote: [CrewLink]) -> [CrewLink] {
        let mine = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let theirs = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return list(WorksKey.link, local, remote, key: { $0.id.uuidString }) { _, _ in }.map { picked in
            guard let l = mine[picked.id], let r = theirs[picked.id] else { return picked }
            var link = picked
            link.seen = max(l.seen, r.seen)
            link.closedAt = [l.closedAt, r.closedAt].compactMap { $0 }.min()
            return link
        }
    }

    /// Книга одного участника без записей, которые другой уже удалил.
    private func kept(_ works: ObjectWorks) -> ObjectWorks {
        var out = works
        out.schedule.removeAll { !alive(WorksKey.work + $0.id.uuidString) }
        out.remarks.removeAll { !alive(WorksKey.remark + $0.id.uuidString) }
        out.reports.removeAll { !alive(WorksKey.report + $0.id.uuidString) }
        out.acts.removeAll { !alive(WorksKey.act + $0.id.uuidString) }
        out.checks.removeAll { !alive(WorksKey.check + $0.id.uuidString) }
        out.scans.removeAll { !alive(WorksKey.scan + $0.id.uuidString) }
        out.stages.removeAll { !alive(WorksKey.stage + $0.id) }
        out.links.removeAll { !alive(WorksKey.link + $0.id.uuidString) }
        out.handovers.removeAll { !alive(WorksKey.handover + $0.id.uuidString) }
        out.tidy()
        return out
    }
}

private extension WorkItem {
    /// Прошлая версия не знает «Кто делает» и стирает его при сохранении — берём со второй стороны.
    mutating func adopt(from other: WorkItem) {
        if assignee.isEmpty, assigneeID == nil { assignee = other.assignee; assigneeID = other.assigneeID }
        if source.isEmpty { source = other.source }
    }
}

private extension Remark {
    /// То же для подробностей, комнаты и истории замечания.
    mutating func adopt(from other: Remark) {
        if room.isEmpty { room = other.room }
        if detail.isEmpty { detail = other.detail }
        if checkID == nil { checkID = other.checkID }
        if log.isEmpty { log = other.log }
        if returnedAt == nil, status == other.status { returnedAt = other.returnedAt; returnNote = other.returnNote }
        if editedAt == nil { editedAt = other.editedAt }
    }
}

private extension DailyReport {
    /// Прошлая версия не знает, что отчёт пришёл по ссылке, и стирает это при сохранении.
    mutating func adopt(from other: DailyReport) {
        guard crew == nil else { return }
        crew = other.crew
        crewLast = other.crewLast
    }
}

extension ObjectWorks {
    /// Два участника записали по замечанию одновременно — у обоих номер 3. Номер остаётся у того, что появилось
    /// раньше, второе получает следующий. Возвращает, кому номер сменили.
    mutating func renumber() -> [UUID] {
        var changed: [UUID] = []
        var used = Set<Int>()
        var next = max(remarks.map(\.number).max() ?? 0, lastNumber)
        let order = remarks.indices.sorted { a, b in
            let x = remarks[a], y = remarks[b]
            return x.createdAt != y.createdAt ? x.createdAt < y.createdAt : x.id.uuidString < y.id.uuidString
        }
        for index in order {
            if used.insert(remarks[index].number).inserted { continue }
            next += 1
            remarks[index].number = next
            used.insert(next)
            changed.append(remarks[index].id)
        }
        lastNumber = max(lastNumber, next)
        return changed
    }

    /// Книга для копии объекта: у копии свои номера комнат и фото. `plan` — копия скана (свои файлы); nil — скан не берём.
    func remapped(room: (UUID) -> UUID?, photo: (UUID) -> UUID?, plan: (FloorPlan) -> FloorPlan?) -> ObjectWorks {
        var book = self
        func newRoom(_ id: UUID?) -> UUID? { id.flatMap(room) }
        func newPhoto(_ id: UUID?) -> UUID? { id.flatMap(photo) }
        for index in book.remarks.indices {
            book.remarks[index].roomID = newRoom(book.remarks[index].roomID)
            book.remarks[index].beforePhoto = newPhoto(book.remarks[index].beforePhoto)
            book.remarks[index].afterPhoto = newPhoto(book.remarks[index].afterPhoto)
            for step in book.remarks[index].log.indices {
                book.remarks[index].log[step].photo = newPhoto(book.remarks[index].log[step].photo)
                book.remarks[index].log[step].more = book.remarks[index].log[step].more.compactMap(photo)
            }
        }
        for index in book.reports.indices {
            book.reports[index].photos = book.reports[index].photos.compactMap(photo)
            book.reports[index].crew = nil
            book.reports[index].crewLast = 0
        }
        // Ссылка мастера остаётся у оригинала: копии — своя. У задач копии новые номера — сданное по ним не переносим.
        book.links = []
        book.handovers = handovers.filter { !$0.isTask }.map { handed in
            var next = handed
            next.photos = handed.photos.compactMap(photo)
            return next
        }
        for index in book.acts.indices {
            // Акт удалённой комнаты не должен стать актом «на весь объект».
            if let id = book.acts[index].roomID { book.acts[index].roomID = room(id) ?? id }
            if let lines = book.acts[index].lines {
                book.acts[index].lines = lines.map { line in
                    var next = line
                    next.before = newPhoto(line.before)
                    next.after = newPhoto(line.after)
                    return next
                }
            }
        }
        for index in book.checks.indices {
            if let id = book.checks[index].roomID { book.checks[index].roomID = room(id) ?? id }
            book.checks[index].photoID = newPhoto(book.checks[index].photoID)
            // Файлы папки Acceptance в копию не входят.
            book.checks[index].imageFile = nil
        }
        book.scans = scans.compactMap { scan in
            guard let old = scan.plan, let copy = plan(old) else { return nil }
            var next = scan
            next.plan = copy
            if let id = scan.roomID { next.roomID = room(id) ?? id }
            return next
        }
        return book
    }

    /// Шаблон: график остаётся (снова «ждёт»), замечания, отчёты, проверки, акты, ссылки мастерам и отметки этапов — нет.
    var template: ObjectWorks {
        var clean = ObjectWorks()
        clean.schedule = schedule.map { item in
            var reset = item
            reset.status = .waiting
            reset.progress = 0
            return reset
        }
        return clean
    }
}
