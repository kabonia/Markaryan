import Foundation

// MARK: - «Успеем к сроку?»: что ускорит ремонт и что его задержит
// Только то, что видно в графике: пустые дни перед работой и длинные работы, где поможет вторая пара рук. Вероятностей не
// придумываем: ответ — сколько дней запаса.

enum ScheduleRush {
    struct Option: Identifiable, Equatable {
        enum Kind: String { case gap, helper }
        let kind: Kind
        let work: UUID
        let title: String
        /// На сколько дней раньше закончится весь ремонт.
        let days: Int
        var id: String { kind.rawValue + work.uuidString }
    }

    /// Вдвоём быстрее, но не вдвое: экономия — две пятых оставшихся дней.
    static let helperShare = 0.4

    /// Варианты по отдельности: что даёт каждый. Больше четырёх не показываем.
    static func options(_ items: [WorkItem], today: Date = Date(), isDayOff: (Date) -> Bool = { _ in false }, calendar: Calendar = .current) -> [Option] {
        guard let finish = ScheduleShift.finish(items) else { return [] }
        func gain(_ changed: [WorkItem]) -> Int { ScheduleShift.finish(changed).flatMap { calendar.dateComponents([.day], from: calendar.startOfDay(for: $0), to: calendar.startOfDay(for: finish)).day } ?? 0 }
        var out: [Option] = []
        for item in items where item.kind == .work && item.status != .done {
            if gap(items, item, today: today, isDayOff: isDayOff, calendar: calendar) >= 2 {
                let days = gain(filled(items, item.id, today: today, isDayOff: isDayOff, calendar: calendar))
                if days > 0 { out.append(Option(kind: .gap, work: item.id, title: item.title, days: days)) }
            }
            let days = gain(helped(items, item.id, today: today, calendar: calendar))
            if days > 0 { out.append(Option(kind: .helper, work: item.id, title: item.title, days: days)) }
        }
        return Array(out.sorted { ($0.days, $0.kind == .gap ? 1 : 0) > ($1.days, $1.kind == .gap ? 1 : 0) }.prefix(4))
    }

    /// График, если сделать выбранное. Вторая пара рук — сначала: после неё пустые дни уже другие.
    static func applied(_ items: [WorkItem], _ chosen: [Option], today: Date = Date(), isDayOff: (Date) -> Bool = { _ in false }, calendar: Calendar = .current) -> [WorkItem] {
        var out = items
        for option in chosen where option.kind == .helper { out = helped(out, option.work, today: today, calendar: calendar) }
        for option in chosen.filter({ $0.kind == .gap }).sorted(by: { start($0, items) < start($1, items) }) {
            out = filled(out, option.work, today: today, isDayOff: isDayOff, calendar: calendar)
        }
        return out
    }

    private static func start(_ option: Option, _ items: [WorkItem]) -> Date { items.first { $0.id == option.work }?.start ?? .distantFuture }

    // MARK: Пустые дни

    /// На сколько дней раньше начать: не раньше доставки, которую ждёт работа, и не в выходной.
    private static func gap(_ items: [WorkItem], _ item: WorkItem, today: Date, isDayOff: (Date) -> Bool, calendar: Calendar) -> Int {
        let room = ScheduleShift.room(items, item, today: today, calendar: calendar)
        guard room > 0 else { return 0 }
        let start = calendar.startOfDay(for: item.start)
        let delivery = items.filter { $0.kind == .event && $0.status != .done && calendar.startOfDay(for: $0.end) <= start }.map { calendar.startOfDay(for: $0.end) }.max()
        for days in stride(from: room, to: 0, by: -1) {
            guard let day = calendar.date(byAdding: .day, value: -days, to: start) else { return 0 }
            if let delivery, day <= delivery { continue }
            if !isDayOff(day) { return days }
        }
        return 0
    }

    private static func filled(_ items: [WorkItem], _ id: UUID, today: Date, isDayOff: (Date) -> Bool, calendar: Calendar) -> [WorkItem] {
        guard let item = items.first(where: { $0.id == id }) else { return items }
        let days = gap(items, item, today: today, isDayOff: isDayOff, calendar: calendar)
        return days > 0 ? ScheduleShift.move(items, id: id, days: -days, today: today, calendar: calendar).items : items
    }

    // MARK: Вторая пара рук

    private static func helped(_ items: [WorkItem], _ id: UUID, today: Date, calendar: Calendar) -> [WorkItem] {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].kind == .work, items[index].status != .done else { return items }
        let item = items[index]
        let from = max(calendar.startOfDay(for: item.start), calendar.startOfDay(for: today)), end = calendar.startOfDay(for: item.end)
        let left = (calendar.dateComponents([.day], from: from, to: end).day ?? 0) + 1
        guard left >= 4 else { return items }
        let saved = Int((Double(left) * helperShare).rounded(.down))
        var out = items
        out[index].end = calendar.date(byAdding: .day, value: -saved, to: item.end) ?? item.end
        // Первая за ней едет на освободившиеся дни, остальные — вместе с ней; рядом идёт другая работа — дальше неё не пойдёт.
        if let next = ScheduleShift.after(items, item, calendar: calendar).min(by: { ($0.start, $0.end) < ($1.start, $1.end) }) {
            out = ScheduleShift.move(out, id: next.id, days: -saved, today: today, calendar: calendar).items
        }
        return out
    }

    // MARK: Что задержит

    enum Threat: Equatable {
        /// Срок прошёл, а работа не сделана.
        case late(UUID, title: String, days: Int)
        /// Мастер не назначен: столько работ.
        case nobody(count: Int, first: UUID)
        /// Праздники до конца ремонта.
        case holidays(ClosedRange<Date>)
    }

    static func threats(_ items: [WorkItem], today: Date = Date(), isHoliday: (Date) -> Bool = { _ in false }, calendar: Calendar = .current) -> [Threat] {
        let now = calendar.startOfDay(for: today)
        let open = items.filter { $0.kind == .work && $0.status != .done }.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
        var out: [Threat] = []
        for item in open where calendar.startOfDay(for: item.end) < now {
            out.append(.late(item.id, title: item.title, days: calendar.dateComponents([.day], from: calendar.startOfDay(for: item.end), to: now).day ?? 0))
        }
        let nobody = open.filter { $0.assigneeID == nil && $0.assignee.trimmingCharacters(in: .whitespaces).isEmpty }
        if let first = nobody.first { out.append(.nobody(count: nobody.count, first: first.id)) }
        if let finish = ScheduleShift.finish(open), finish > now, let span = ScheduleShift.breaks(from: now, to: finish, isHoliday: isHoliday, calendar: calendar).first { out.append(.holidays(span)) }
        return Array(out.prefix(4))
    }
}
