import Foundation

// MARK: - График работ: кто сегодня на объекте, что опаздывает, сборка из сметы и даты над диаграммой
//
// Раньше «Сейчас на объекте» всегда показывало первого мастера команды, даже если выбрали завтра; «Собрать из сметы»
// молча стирало свои работы; а над графиком на два месяца даты налезали друг на друга. Правила — здесь, экран только рисует.
// Только Foundation: проверяется тестами (Tests/Works).

/// Участник команды для графика.
struct SiteMember: Equatable {
    var id: UUID
    var name: String
    var phone: String = ""
}

/// Задача «в работе» с исполнителем: на объекте он тоже есть, даже если графика нет.
struct SiteJob: Equatable {
    var id: UUID
    var title: String
    var worker: String
    var phone: String = ""
}

/// Кто по графику на объекте в этот день и что делает.
struct OnSitePerson: Equatable, Identifiable {
    /// Участник команды; nil — имя вписано руками или мастера у работы нет.
    var memberID: UUID?
    /// Пусто — «Кто делает» у работы не указан.
    var name: String
    var phone: String
    /// «Плитка — санузел».
    var works: [String]
    /// Первая работа графика этого человека (открыть по касанию); nil — он здесь по задаче.
    var workID: UUID?

    var id: String { memberID?.uuidString ?? (name.isEmpty ? "nobody" : name) }
}

/// Слова на снимке вкладки «Работы»: что делают в этот день и кто.
struct SiteHeadline: Equatable {
    /// Уже переведены: там названия работ и имена.
    let title: String
    let note: String
}

/// Как собрать график из сметы, когда в нём уже что‑то есть.
enum ScheduleFill: String, CaseIterable {
    /// «Заменить»: работы и отметки пропадут, события (доставки) останутся.
    case replace
    /// «Добавить недостающее»: своё не трогаем.
    case addMissing
}

extension WorkItem {
    /// «Плитка — санузел».
    var titleWithPlace: String { place.isEmpty ? title : title + " — " + place }
}

extension ObjectWorks {
    /// Работы этого дня, кроме готовых.
    func works(on day: Date, calendar: Calendar = .current) -> [WorkItem] {
        schedule.filter { $0.kind == .work && $0.status != .done && $0.covers(day, calendar: calendar) }.sorted { $0.start < $1.start }
    }

    /// События этого дня: доставка, приёмка.
    func events(on day: Date, calendar: Calendar = .current) -> [WorkItem] {
        schedule.filter { $0.kind == .event && $0.status != .done && $0.covers(day, calendar: calendar) }.sorted { $0.start < $1.start }
    }

    /// День словами: идёт работа — её название и мастера; тихо — ближайшее по графику.
    func headline(_ people: [OnSitePerson], day: Date, isToday: Bool, calendar: Calendar = .current, date: (Date) -> String) -> SiteHeadline {
        let jobs = people.flatMap(\.works)
        guard let first = jobs.first else {
            let next = schedule.filter { $0.kind == .work && $0.status == .waiting && calendar.startOfDay(for: $0.start) > calendar.startOfDay(for: day) }
                .min { $0.start < $1.start }
            let note = next.map { String(format: "Ближайшее: %1$@, %2$@".tr, $0.titleWithPlace, date($0.start)) }
            return SiteHeadline(title: (isToday ? "Сегодня тихо" : "Работ нет").tr, note: note ?? "По графику ничего не назначено".tr)
        }
        let names = people.map(\.name).filter { !$0.isEmpty }
        var parts = [names.isEmpty ? "мастер не указан".tr : names.prefix(3).joined(separator: ", ")]
        if jobs.count > 1 { parts.append(String(format: "ещё работ: %lld".tr, jobs.count - 1)) }
        return SiteHeadline(title: first, note: parts.joined(separator: " · "))
    }

    /// Опаздывают: срок по графику прошёл, «Готово» нет. Самые недавние первыми. Сданная мастером работа не опаздывает:
    /// она ждёт уже хозяина.
    func lateWorks(now: Date = Date(), calendar: Calendar = .current) -> [WorkItem] {
        schedule.filter { $0.isLate(now: now, calendar: calendar) && handover($0.id)?.waits != true }.sorted { $0.end > $1.end }
    }

    /// Кто на объекте в этот день: по «Кто делает» у работ графика, а сегодня — ещё и по задачам «в работе».
    /// Работы без мастера — одной строкой без имени: экран спросит «Кто делает?».
    func onSite(_ day: Date, team: [SiteMember] = [], jobs: [SiteJob] = [], now: Date = Date(), calendar: Calendar = .current) -> [OnSitePerson] {
        func same(_ a: String, _ b: String) -> Bool {
            a.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == b.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        func member(_ id: UUID?, _ name: String) -> SiteMember? {
            team.first { $0.id == id } ?? (name.isEmpty ? nil : team.first { same($0.name, name) })
        }
        var people: [OnSitePerson] = []
        func put(id: UUID?, name: String, phone: String, title: String, workID: UUID?) {
            let known = member(id, name)
            let name = known?.name ?? name.trimmingCharacters(in: .whitespacesAndNewlines)
            let phone = known?.phone.isEmpty == false ? known?.phone ?? "" : phone
            if let index = people.firstIndex(where: { same($0.name, name) }) {
                if !people[index].works.contains(title) { people[index].works.append(title) }
                if people[index].workID == nil { people[index].workID = workID }
            } else {
                people.append(OnSitePerson(memberID: known?.id, name: name, phone: phone, works: [title], workID: workID))
            }
        }
        for work in works(on: day, calendar: calendar) {
            put(id: work.assigneeID, name: work.assignee, phone: "", title: work.titleWithPlace, workID: work.id)
        }
        if calendar.isDate(day, inSameDayAs: now) {
            for job in jobs where !job.worker.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                put(id: nil, name: job.worker, phone: job.phone, title: job.title, workID: nil)
            }
        }
        // Люди с именем — первыми, «кто делает — не указано» — последней строкой.
        return people.filter { !$0.name.isEmpty } + people.filter { $0.name.isEmpty }
    }

    /// Каких работ сметы ещё нет в графике: по этапу сметы, а у собранных прошлой версией — по названию.
    func missing(from items: [WorkItem]) -> [WorkItem] {
        items.filter { item in
            !schedule.contains { own in
                (!item.source.isEmpty && own.source == item.source) || own.title.lowercased() == item.title.lowercased()
            }
        }
    }

    /// Собрать график из сметы. Возвращает, сколько работ добавилось.
    @discardableResult
    mutating func fill(_ items: [WorkItem], _ mode: ScheduleFill) -> Int {
        switch mode {
        case .replace:
            guard !items.isEmpty else { return 0 }
            schedule = items + schedule.filter { $0.kind == .event }
            return items.count
        case .addMissing:
            let added = missing(from: items)
            schedule.append(contentsOf: added)
            return added.count
        }
    }

    /// Дела одного человека — для его карточки в «Команде»: незакрытые замечания и незаконченные работы. Сверяем по
    /// участнику, а у вписанных руками — по имени.
    func duties(of id: UUID?, name: String) -> (remarks: [Remark], works: [WorkItem]) {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        func his(_ other: UUID?, _ text: String) -> Bool {
            if let id, let other { return id == other }
            return !key.isEmpty && text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == key
        }
        return (remarks.filter { !$0.isClosed && his($0.assigneeID, $0.assignee) }.sorted { $0.number < $1.number },
                schedule.filter { $0.kind == .work && $0.status != .done && his($0.assigneeID, $0.assignee) }.sorted { $0.start < $1.start })
    }

    /// Есть что терять при «Заменить»: свои работы или отметки о ходе.
    var hasOwnSchedule: Bool { schedule.contains { $0.kind == .work } }

    /// Кто делает работы в этой комнате — для акта и нового замечания: по последней работе графика этого места.
    func worker(at place: String, rooms: [String] = []) -> RemarkWorker? {
        let own = schedule.filter { $0.kind == .work && !$0.assignee.isEmpty && Self.samePlace($0.place, place, rooms: rooms) }
        return own.max { ($0.end, $0.start) < ($1.end, $1.start) }.map { RemarkWorker(id: $0.assigneeID, name: $0.assignee) }
    }

    /// Работы графика в этой комнате; `rooms` — названия всех комнат объекта.
    func works(at place: String, rooms: [String] = []) -> [WorkItem] {
        schedule.filter { $0.kind == .work && Self.samePlace($0.place, place, rooms: rooms) }.sorted { $0.start < $1.start }
    }

    /// «санузел» и «Санузел 1», «кухня» и «Кухня‑столовая» — одно место: место работы человек пишет словами. Но если
    /// написано точное имя другой комнаты из `rooms`, это она: «Комната 2» — не «Комната».
    static func samePlace(_ written: String, _ room: String, rooms: [String] = []) -> Bool {
        func plain(_ s: String) -> String { s.lowercased().replacingOccurrences(of: "ё", with: "е").trimmingCharacters(in: .whitespacesAndNewlines) }
        let x = plain(written), y = plain(room)
        guard !x.isEmpty, !y.isEmpty else { return false }
        if x == y { return true }
        return !rooms.contains { plain($0) == x } && (x.contains(y) || y.contains(x))
    }
}

// MARK: Неделя и задачи

/// Метка дня в полосе недели — одна, самая важная. Черновик акта меткой не считается: раньше он появлялся сам, стоило
/// открыть комнату.
enum DayMark: String, CaseIterable {
    case acceptance, payment, remark, event, task

    var symbol: String {
        switch self {
        case .acceptance: return "checkmark.shield"
        case .payment: return "banknote"
        case .remark: return "exclamationmark.circle"
        case .event: return "shippingbox"
        case .task: return "checklist"
        }
    }

    /// Русский ключ — для VoiceOver.
    var title: String {
        switch self {
        case .acceptance: return "приёмка"
        case .payment: return "платёж"
        case .remark: return "срок замечания"
        case .event: return "событие"
        case .task: return "задача"
        }
    }
}

extension ObjectWorks {
    /// `payments` и `tasks` — сроки неоплаченных платежей и открытых задач.
    func mark(on day: Date, payments: [Date] = [], tasks: [Date] = [], calendar: Calendar = .current) -> DayMark? {
        func here(_ date: Date?) -> Bool { date.map { calendar.isDate($0, inSameDayAs: day) } ?? false }
        let events = events(on: day, calendar: calendar)
        if events.contains(where: { WorksWaiting.isAcceptance($0.title) }) || acts.contains(where: { here($0.signedAt) }) { return .acceptance }
        if payments.contains(where: here) { return .payment }
        if remarks.contains(where: { !$0.isClosed && here($0.due) }) { return .remark }
        if !events.isEmpty { return .event }
        return tasks.contains(where: here) ? .task : nil
    }
}

/// Задачи по срокам: просроченные → на сегодня → дальше → готовые.
enum TaskGroup: String, CaseIterable, Identifiable {
    case overdue, today, later, done

    var id: String { rawValue }

    /// Русский ключ.
    var title: String {
        switch self {
        case .overdue: return "Просрочено"
        case .today: return "На сегодня"
        case .later: return "Дальше"
        case .done: return "Готово"
        }
    }

    static func of(due: Date?, done: Bool, now: Date = Date(), calendar: Calendar = .current) -> TaskGroup {
        if done { return .done }
        guard let due else { return .later }
        let day = calendar.startOfDay(for: due), today = calendar.startOfDay(for: now)
        return day < today ? .overdue : (day == today ? .today : .later)
    }

    /// Группы с задачами по порядку; внутри — ранний срок первым, без срока — последними, готовые — как лежали.
    static func split<T>(_ list: [T], due: (T) -> Date?, done: (T) -> Bool, now: Date = Date(), calendar: Calendar = .current) -> [(group: TaskGroup, items: [T])] {
        allCases.compactMap { group in
            var items = list.filter { of(due: due($0), done: done($0), now: now, calendar: calendar) == group }
            guard !items.isEmpty else { return nil }
            if group != .done {
                items = items.enumerated().sorted { a, b in
                    let x = due(a.element) ?? .distantFuture, y = due(b.element) ?? .distantFuture
                    return x == y ? a.offset < b.offset : x < y
                }.map(\.element)
            }
            return (group, items)
        }
    }
}

// MARK: Даты над диаграммой

/// Сколько дат помещается над графиком: через неделю, две, четыре, а на долгом ремонте — месяцы («дек», «янв»).
struct GanttScale: Equatable {
    enum Step: Equatable { case weeks(Int), months(Int) }

    var step: Step
    /// Дни, над которыми стоит подпись, по порядку.
    var ticks: [Date]
    var showsMonths: Bool { if case .months = step { return true } else { return false } }

    /// `width` — ширина диаграммы, `label` — ширина одной подписи с зазором (в тех же единицах).
    static func make(from start: Date, to finish: Date, width: Double, label: Double = 52, calendar: Calendar = .current) -> GanttScale {
        let first = calendar.startOfDay(for: min(start, finish)), last = calendar.startOfDay(for: max(start, finish))
        let days = max(1, (calendar.dateComponents([.day], from: first, to: last).day ?? 0) + 1)
        let perDay = max(width, 1) / Double(days)
        for weeks in [1, 2, 4] where Double(weeks * 7) * perDay >= label && days <= 26 * 7 {
            var ticks: [Date] = [], day = first
            while day <= last {
                ticks.append(day)
                guard let next = calendar.date(byAdding: .day, value: weeks * 7, to: day) else { break }
                day = next
            }
            return GanttScale(step: .weeks(weeks), ticks: ticks)
        }
        // Месяцы: подпись над первым днём графика и над первым числом каждого следующего месяца — если помещается.
        // Много лет бывает по опечатке в дате: шаг растёт, пока подписи не встанут, — но не бесконечно.
        var step = 1
        while Double(step) * 28 * perDay < label, step < 1200 { step += 1 }
        var ticks = [first]
        var month = calendar.date(from: calendar.dateComponents([.year, .month], from: first)) ?? first
        while let next = calendar.date(byAdding: .month, value: step, to: month), next <= last {
            month = next
            let gap = Double(calendar.dateComponents([.day], from: ticks[ticks.count - 1], to: next).day ?? 0) * perDay
            // Первый месяц неполный: если его подпись мешает следующей — оставляем следующую.
            if gap < label { ticks.removeLast() }
            ticks.append(next)
        }
        return GanttScale(step: .months(step), ticks: ticks)
    }
}
