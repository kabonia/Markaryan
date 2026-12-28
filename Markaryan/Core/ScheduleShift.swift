import Foundation

// MARK: - График: перенести работу, запас до переезда, что нужно к началу
// Остальные двигаются сами: перенесли на день позже — на столько же позже всё несделанное, что стоит за этой работой.
// Доставки и другие события не двигаем: их день вы договорили с магазином. Начатая работа начало не меняет: она просто дольше.

enum ScheduleShift {
    struct Result: Equatable {
        var items: [WorkItem]
        /// На сколько дней работа сдвинулась на самом деле.
        var days: Int
        /// Сколько других работ сдвинулось вместе с ней.
        var others: Int
    }

    /// Перенести работу на `days` дней: вперёд — вместе со всем, что за ней; назад — не раньше сегодняшнего дня и не раньше,
    /// чем закончится то, что стоит перед ней.
    static func move(_ items: [WorkItem], id: UUID, days: Int, today: Date = Date(), calendar: Calendar = .current) -> Result {
        guard days != 0, let index = items.firstIndex(where: { $0.id == id }), items[index].status != .done else { return Result(items: items, days: 0, others: 0) }
        let item = items[index]
        let real = days > 0 ? days : -min(-days, room(items, item, today: today, calendar: calendar))
        guard real != 0 else { return Result(items: items, days: 0, others: 0) }
        let behind = Set(after(items, item, calendar: calendar).map(\.id))
        var out = items
        for i in out.indices where out[i].id == id || behind.contains(out[i].id) {
            let going = out[i].id == id && item.status == .inProgress
            if !going { out[i].start = calendar.date(byAdding: .day, value: real, to: out[i].start) ?? out[i].start }
            out[i].end = calendar.date(byAdding: .day, value: real, to: out[i].end) ?? out[i].end
        }
        return Result(items: out, days: real, others: behind.count)
    }

    /// Работу поправили руками: конец уехал — всё, что стояло за прежним концом, едет на столько же дней. `new` — уже с новыми днями.
    static func follow(_ items: [WorkItem], _ new: WorkItem, calendar: Calendar = .current) -> Result {
        guard let index = items.firstIndex(where: { $0.id == new.id }) else { return Result(items: items + [new], days: 0, others: 0) }
        let old = items[index]
        var out = items
        out[index] = new
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: old.end), to: calendar.startOfDay(for: new.end)).day ?? 0
        // Раньше закончили — остальных не торопим: у них свои дни. Готовое и доставки никого не двигают.
        guard days > 0, new.kind == .work, old.kind == .work, new.status != .done else { return Result(items: out, days: 0, others: 0) }
        let behind = Set(after(items, old, calendar: calendar).map(\.id))
        for i in out.indices where behind.contains(out[i].id) {
            out[i].start = calendar.date(byAdding: .day, value: days, to: out[i].start) ?? out[i].start
            out[i].end = calendar.date(byAdding: .day, value: days, to: out[i].end) ?? out[i].end
        }
        return Result(items: out, days: days, others: behind.count)
    }

    /// Сколько дней работа опаздывает: срок прошёл, а «Готово» нет.
    static func lateness(_ item: WorkItem, now: Date = Date(), calendar: Calendar = .current) -> Int {
        guard item.isLate(now: now, calendar: calendar) else { return 0 }
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: item.end), to: calendar.startOfDay(for: now)).day ?? 0
    }

    /// Опоздавшая заканчивает сегодня в лучшем случае: подтянуть её конец к сегодняшнему дню и подвинуть всё за ней. Сначала — та,
    /// что раньше: её сдвиг уже может догнать остальные.
    static func catchUp(_ items: [WorkItem], now: Date = Date(), calendar: Calendar = .current) -> Result {
        var out = items, total = 0
        var moved = Set<UUID>()
        for item in items.sorted(by: { ($0.end, $0.start) < ($1.end, $1.start) }) {
            guard let live = out.first(where: { $0.id == item.id }) else { continue }
            let days = lateness(live, now: now, calendar: calendar)
            guard days > 0 else { continue }
            let behind = after(out, live, calendar: calendar).map(\.id)
            out = move(out, id: live.id, days: days, today: now, calendar: calendar).items
            moved.formUnion(behind)
            total = max(total, days)
        }
        return Result(items: out, days: total, others: moved.count)
    }

    /// Кому сказать: у кого поменялись дни, по мастерам. Доставки и работы без мастера — отдельно от людей.
    struct Notice: Equatable, Identifiable {
        /// Участник команды; nil — имя вписали руками.
        let member: UUID?
        let name: String
        let works: [WorkItem]
        var id: String { (member?.uuidString ?? "") + name }
    }

    static func notices(from old: [WorkItem], to new: [WorkItem], calendar: Calendar = .current) -> [Notice] {
        let was = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let changed = new.filter { item in
            guard item.kind == .work, item.status != .done, !item.assignee.isEmpty, let before = was[item.id] else { return false }
            return !calendar.isDate(before.start, inSameDayAs: item.start) || !calendar.isDate(before.end, inSameDayAs: item.end)
        }
        var out: [Notice] = []
        for item in changed.sorted(by: { $0.start < $1.start }) {
            if let index = out.firstIndex(where: { $0.member == item.assigneeID && $0.name == item.assignee }) {
                out[index] = Notice(member: out[index].member, name: out[index].name, works: out[index].works + [item])
            } else { out.append(Notice(member: item.assigneeID, name: item.assignee, works: [item])) }
        }
        return out
    }

    /// На сколько дней работу можно начать раньше. Начатую назад не двигаем: она уже идёт.
    static func room(_ items: [WorkItem], _ item: WorkItem, today: Date = Date(), calendar: Calendar = .current) -> Int {
        guard item.status == .waiting else { return 0 }
        let start = calendar.startOfDay(for: item.start)
        var earliest = calendar.startOfDay(for: today)
        for other in before(items, item, calendar: calendar) {
            let free = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: other.end)) ?? other.end
            earliest = max(earliest, free)
        }
        return max(0, calendar.dateComponents([.day], from: earliest, to: start).day ?? 0)
    }

    /// Несделанные работы, которые начинаются после этой: поедут вместе с ней.
    static func after(_ items: [WorkItem], _ item: WorkItem, calendar: Calendar = .current) -> [WorkItem] {
        let end = calendar.startOfDay(for: item.end)
        return items.filter { $0.id != item.id && $0.kind == .work && $0.status != .done && calendar.startOfDay(for: $0.start) > end }
    }

    /// Чего ждёт работа: несделанное, что должно закончиться до её начала. Последнее — первым.
    static func before(_ items: [WorkItem], _ item: WorkItem, calendar: Calendar = .current) -> [WorkItem] {
        let start = calendar.startOfDay(for: item.start)
        return items.filter { $0.id != item.id && $0.kind == .work && $0.status != .done && calendar.startOfDay(for: $0.end) < start }
            .sorted { ($0.end, $0.start) > ($1.end, $1.start) }
    }

    /// Последний день работ: доставки и переезд — не работа.
    static func finish(_ items: [WorkItem]) -> Date? {
        items.filter { $0.kind == .work }.map(\.end).max() ?? items.map(\.end).max()
    }

    /// Запас: сколько дней между последней работой и переездом. Меньше нуля — не успеваем.
    static func spare(_ items: [WorkItem], moveIn: Date, calendar: Calendar = .current) -> Int? {
        guard let finish = finish(items) else { return nil }
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: finish), to: calendar.startOfDay(for: moveIn)).day
    }

    /// Нерабочие праздники подряд — одной полосой на диаграмме; один день посреди недели не рисуем.
    static func breaks(from start: Date, to finish: Date, isHoliday: (Date) -> Bool, calendar: Calendar = .current) -> [ClosedRange<Date>] {
        var out: [ClosedRange<Date>] = []
        var day = calendar.startOfDay(for: start), open: Date?, last = day
        let end = calendar.startOfDay(for: finish)
        func close() { if let first = open, first < last { out.append(first...last) }; open = nil }
        while day <= end {
            if isHoliday(day) { if open == nil { open = day }; last = day } else { close() }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        close()
        return out
    }
}
