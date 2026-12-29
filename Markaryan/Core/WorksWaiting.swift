import Foundation

// MARK: - «Ждёт вас»: что в объекте ждёт человека — один список для «Работ» и для «Дальше» на «Доме»
//
// Раньше сюда попадали только уже исправленные замечания, отчёты (даже свои) и акты, которые создались сами, стоило
// открыть комнату; срок замечания проходил молча, а о ценах мастеров не говорилось нигде. Теперь правило одно:
// сначала недавно просроченное, потом сегодняшнее и то, что держит других людей, потом ближайшие дни.
// Одно забытое полгода назад дело не занимает первую строку навсегда — старое просроченное уходит ниже сегодняшнего.
// Только Foundation: проверяется тестами (Tests/Works). Данные открытого объекта собирает `AppStore.waiting()`.

struct WaitingItem: Identifiable, Equatable {
    enum Kind: Int, Equatable {
        // Порядок — вес внутри одной срочности: деньги и люди важнее своих дел.
        case payment, workCheck, remarkCheck, remarkLate, remarkDue, remarkSend, act, contract, report, offers, acceptance, event, purchase, task, work

        /// Ждёт человек, а не подошедший срок.
        var isPerson: Bool {
            switch self {
            case .workCheck, .remarkCheck, .remarkLate, .remarkDue, .remarkSend, .act, .contract, .report, .offers, .acceptance: return true
            case .payment, .event, .purchase, .task, .work: return false
            }
        }

        /// Ролик `shelf-<имя>` и значок строки — одни на «Доме» и в «Работах».
        var clip: String {
            switch self {
            case .payment: return "pay"
            case .remarkCheck, .remarkLate, .remarkDue, .remarkSend: return "remarks"
            case .act, .acceptance, .workCheck: return "shield"
            case .contract: return "docs"
            case .report: return "photo"
            case .offers: return "quotecheck"
            case .event, .work: return "cal"
            case .purchase: return "cart"
            case .task: return "hammer"
            }
        }

        var symbol: String {
            switch self {
            case .payment: return "banknote"
            case .remarkCheck, .remarkLate, .remarkDue, .remarkSend: return "exclamationmark.bubble"
            case .act, .contract: return "signature"
            case .acceptance, .workCheck: return "checkmark.shield"
            case .report: return "doc.text"
            case .offers: return "person.2"
            case .event, .work: return "calendar"
            case .purchase: return "cart"
            case .task: return "checklist"
            }
        }
    }

    enum Urgency: Int, Equatable, Comparable {
        case overdue, today, soon
        static func < (a: Urgency, b: Urgency) -> Bool { a.rawValue < b.rawValue }
    }

    /// Что открыть.
    enum Target: Equatable {
        case remark(UUID)
        case remarks
        case report(UUID)
        case act(UUID)
        /// Договор с мастером: отправлен и ждёт подписи.
        case contract(UUID)
        /// Приёмка комнаты; nil — объекта целиком.
        case acceptance(UUID?)
        case payment(UUID)
        case task(UUID)
        case work(UUID)
        case schedule
        /// Цены мастеров: номер запроса.
        case offers(String)
        case purchase
    }

    var id: String
    var kind: Kind
    var urgency: Urgency
    /// Срок или дата события.
    var date: Date?
    var target: Target
    /// Уже переведено — показывать как есть.
    var title: String
    var subtitle: String
    var button: String
    /// Просрочено больше двух недель назад — или столько же лежит без ответа: акт без второй подписи, непринятый отчёт.
    var isStale = false

    /// Дело на сейчас: такое «Дом» ставит в «Дальше» раньше следующего этапа. Давно забытое дорогу не загораживает — оно
    /// остаётся в «Работах» красным; неоплаченный платёж не забываем.
    var isPressing: Bool { urgency != .soon && (!isStale || kind == .payment) }
}

/// Данные для списка: из объекта, платежей, задач и тендеров — простыми значениями.
struct WaitingSource {
    struct Payment {
        var id: UUID
        /// Кому или название платежа.
        var name: String
        /// Готовая сумма «120 000 ₽»; пусто — суммы нет.
        var amount: String
        var due: Date?
        var paid: Bool
    }

    struct Job {
        var id: UUID
        var title: String
        var due: Date?
        var done: Bool
        /// Час, если о нём договорились («18:30»); пусто — у дела только день.
        var clock = ""
    }

    /// Закупка: сколько позиций осталось и когда человек просил напомнить.
    struct Purchase {
        var left: Int
        var reminder: Date?
    }

    /// Мастера прислали цены по ссылке.
    struct Offers {
        var id: String
        var title: String
        var count: Int
        /// Сколько предложений человек уже видел.
        var seen: Int
        var chosen: Bool
    }

    var works = ObjectWorks()
    var rooms: [UUID: String] = [:]
    var payments: [Payment] = []
    var jobs: [Job] = []
    var offers: [Offers] = []
    var purchase: Purchase?
}

enum WorksWaiting {
    /// Ближайшие дела — на столько дней вперёд.
    static let soonDays = 3
    /// Просроченное дольше — ниже сегодняшнего.
    static let staleDays = 14
    /// Договор только что отправили — мастеру нужно время прочитать; дольше — пора спросить.
    static let contractDays = 2

    static func items(_ source: WaitingSource, now: Date = Date(), calendar: Calendar = .current,
                      day: (Date) -> String = WorksWaiting.day) -> [WaitingItem] {
        let today = calendar.startOfDay(for: now)
        func days(to date: Date) -> Int { calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: date)).day ?? 0 }
        func urgency(_ date: Date?) -> WaitingItem.Urgency? {
            guard let date else { return nil }
            let left = days(to: date)
            return left < 0 ? .overdue : (left == 0 ? .today : (left <= soonDays ? .soon : nil))
        }
        func line(_ parts: String?...) -> String { parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ") }

        let works = source.works
        func room(_ remark: Remark) -> String { remark.roomID.flatMap { source.rooms[$0] } ?? remark.room.tr }
        var out: [WaitingItem] = []
        /// С какого дня ждёт то, у чего своего срока нет: строка → день.
        var since: [String: Date] = [:]

        // Мастер сдал по ссылке: пока хозяин не принял или не вернул, работа не закрыта, а мастер ждёт.
        func handed(_ id: UUID) -> Bool { works.handover(id).map { $0.status != .returned } ?? false }
        for item in works.handovers {
            let name: String, target: WaitingItem.Target
            if item.isTask {
                guard let job = source.jobs.first(where: { $0.id == item.id }), !job.done, handed(item.id) else { continue }
                (name, target) = (job.title, .task(item.id))
            } else {
                guard item.waits, let work = works.schedule.first(where: { $0.id == item.id }) else { continue }
                (name, target) = (work.titleWithPlace, .work(item.id))
            }
            out.append(WaitingItem(id: "handed-\(item.id)", kind: .workCheck, urgency: .today, date: item.at, target: target,
                                   title: String(format: "Примите работу: %@".tr, name), subtitle: line(item.worker, item.note.crewShort(120)), button: "Проверить".tr))
        }

        // Замечания: исправленные — проверить; срок прошёл — напомнить или отправить; выбрали мастера, но не отправили.
        for remark in works.remarks where remark.awaitsCheck {
            since["remark-\(remark.id)"] = remark.fixedAt
            out.append(WaitingItem(id: "remark-\(remark.id)", kind: .remarkCheck, urgency: .today, date: remark.fixedAt, target: .remark(remark.id),
                                   title: String(format: "Замечание %lld исправлено".tr, remark.number),
                                   subtitle: line(remark.title, room(remark)), button: "Проверить".tr))
        }
        let late = works.remarks.filter { $0.isOverdue(now: now, calendar: calendar) }
        for remark in late {
            let button = remark.assignee.isEmpty ? "Открыть" : (remark.needsSending ? "Отправить" : "Напомнить")
            out.append(WaitingItem(id: "remark-\(remark.id)", kind: .remarkLate, urgency: .overdue, date: remark.due, target: .remark(remark.id),
                                   title: String(format: "Замечание %lld: срок прошёл".tr, remark.number),
                                   subtitle: line(remark.title, remark.assignee, remark.due.map { String(format: "срок %@".tr, day($0)) }), button: button.tr))
        }
        // Срок сегодня. Выбрали мастера, но не отправили — об этом строка ниже.
        for remark in works.remarks where !remark.isClosed && !remark.awaitsCheck && urgency(remark.due) == .today {
            guard !remark.needsSending || remark.assignee.isEmpty else { continue }
            out.append(WaitingItem(id: "remark-\(remark.id)", kind: .remarkDue, urgency: .today, date: remark.due, target: .remark(remark.id),
                                   title: String(format: "Замечание %lld: срок сегодня".tr, remark.number),
                                   subtitle: line(remark.title, remark.assignee, room(remark)), button: "Открыть".tr))
        }
        let unsent = works.remarks.filter { remark in
            remark.needsSending && !remark.assignee.isEmpty && !late.contains { $0.id == remark.id }
        }.sorted { $0.number < $1.number }
        // Дописали или вернули в работу вчера — ждёт со вчера, а не с дня, когда нашли. Срок ещё впереди — не забытое.
        let written = unsent.contains { $0.due != nil } ? nil
            : unsent.map { [$0.createdAt, $0.editedAt, $0.returnedAt].compactMap { $0 }.max() ?? $0.createdAt }.max()
        if let only = unsent.first, unsent.count == 1 {
            since["remark-\(only.id)"] = written
            out.append(WaitingItem(id: "remark-\(only.id)", kind: .remarkSend, urgency: .today, date: only.due, target: .remark(only.id),
                                   title: String(format: "Замечание %lld не отправлено".tr, only.number),
                                   subtitle: line(only.title, only.assignee), button: "Отправить".tr))
        } else if unsent.count > 1 {
            since["remarks-unsent"] = written
            out.append(WaitingItem(id: "remarks-unsent", kind: .remarkSend, urgency: .today, date: unsent.compactMap(\.due).min(), target: .remarks,
                                   title: String(format: "Не отправлены замечания: %lld".tr, unsent.count),
                                   subtitle: unsent.map(\.title).prefix(3).joined(separator: ", "), button: "Отправить".tr))
        }

        // Отчёты мастера, которые ещё не смотрели. Свои — не ждут никого.
        for report in works.reports where report.awaitsAccept {
            since["report-\(report.id)"] = report.date
            out.append(WaitingItem(id: "report-\(report.id)", kind: .report, urgency: .today, date: report.date, target: .report(report.id),
                                   title: String(format: "Отчёт за %@".tr, day(report.date)),
                                   subtitle: line(report.author, report.needs.isEmpty ? nil : String(format: "нужно: %@".tr, report.needs.crewShort(120))), button: "Посмотреть".tr))
        }

        // Акты: не хватает одной подписи; черновик со словами человека. Нетронутый черновик не ждёт.
        for act in works.acts where !act.isDraft && !works.isSettled(act) {
            let title: String, subtitle: String, button: String
            if act.isSigned && act.ownerSignature == nil {
                (title, subtitle, button) = ("Подпишите акт: %@", "мастер уже подписал", "Подписать")
            } else if act.isSigned {
                (title, subtitle, button) = ("Акт: %@", "не хватает подписи мастера", "Дать подписать")
            } else {
                (title, subtitle, button) = ("Акт не подписан: %@", "проверьте итог и подпишите", "Подписать")
            }
            let name = act.roomID.flatMap { source.rooms[$0] } ?? act.room
            since["act-\(act.id)"] = act.signedAt
            out.append(WaitingItem(id: "act-\(act.id)", kind: .act, urgency: act.isSigned ? .today : .soon, date: act.signedAt, target: .act(act.id),
                                   title: String(format: title.tr, name), subtitle: subtitle.tr, button: button.tr))
        }

        // Договор отправлен, а подписи нет. Работы начинаются завтра или уже идут — подписать пора сейчас.
        for contract in works.contracts where contract.state == .sent {
            let sent = contract.sentAt ?? contract.stateAt
            let begins = contract.start.map { days(to: $0) <= 1 } ?? false
            since["contract-\(contract.id)"] = sent
            out.append(WaitingItem(id: "contract-\(contract.id)", kind: .contract,
                                   urgency: begins || days(to: sent) <= -contractDays ? .today : .soon, date: contract.start, target: .contract(contract.id),
                                   title: String(format: "Договор № %lld ждёт подписи".tr, contract.number),
                                   subtitle: line(contract.master.name.trimmingCharacters(in: .whitespacesAndNewlines),
                                                  String(format: "отправлен %@".tr, day(sent))), button: "Открыть".tr))
        }

        // Срок по подписанному договору подошёл или вышел, а работа не готова.
        for contract in works.contracts {
            guard contract.held == nil, let watch = contract.watch(works, now: now, ahead: 0, calendar: calendar) else { continue }
            let head = watch.isOver ? String(format: "Срок по договору № %lld вышел".tr, contract.number) : String(format: "Сегодня срок по договору № %lld".tr, contract.number)
            out.append(WaitingItem(id: "term-\(contract.id)", kind: .contract, urgency: watch.isOver ? .overdue : .today, date: contract.deadline, target: .contract(contract.id),
                                   title: head, subtitle: line(contract.master.name.trimmingCharacters(in: .whitespacesAndNewlines),
                                                               watch.progress.map { String(format: "готово %lld %%".tr, Int(($0 * 100).rounded())) }), button: "Решить".tr))
        }

        // Мастера прислали цены. Новые — сейчас; уже просмотренные ждут решения ниже.
        for offer in source.offers where !offer.chosen && offer.count > 0 {
            out.append(WaitingItem(id: "offers-\(offer.id)", kind: .offers, urgency: offer.count > offer.seen ? .today : .soon, date: nil,
                                   target: .offers(offer.id), title: Self.offers(offer.count), subtitle: offer.title, button: "Сравнить".tr))
        }

        // Платежи и задачи: просроченные, сегодня и на три дня вперёд.
        for payment in source.payments where !payment.paid {
            guard let when = urgency(payment.due) else { continue }
            out.append(WaitingItem(id: "payment-\(payment.id)", kind: .payment, urgency: when, date: payment.due, target: .payment(payment.id),
                                   title: String(format: "Платёж: %@".tr, payment.name),
                                   subtitle: line(payment.amount, payment.due.map(day)), button: "Открыть".tr))
        }
        if let purchase = source.purchase, purchase.left > 0, let when = urgency(purchase.reminder) {
            out.append(WaitingItem(id: "purchase", kind: .purchase, urgency: when, date: purchase.reminder, target: .purchase,
                                   title: "Купить материалы".tr, subtitle: String(format: "осталось позиций: %lld".tr, purchase.left), button: "Открыть".tr))
        }
        for job in source.jobs where !job.done && !handed(job.id) {
            guard let when = urgency(job.due) else { continue }
            out.append(WaitingItem(id: "task-\(job.id)", kind: .task, urgency: when, date: job.due, target: .task(job.id),
                                   title: job.title, subtitle: line(when == .overdue ? "срок прошёл".tr : nil,
                                                                   job.due.map { job.clock.isEmpty ? day($0) : day($0) + ", " + job.clock }), button: "Открыть".tr))
        }

        // График: приёмка и доставка — в свой день; опоздания — одной строкой, а не списком из шести этапов.
        for event in works.events(on: now, calendar: calendar) {
            if isAcceptance(event.title) {
                guard !isHeld(event, works: works, rooms: source.rooms, calendar: calendar) else { continue }
                out.append(WaitingItem(id: "event-\(event.id)", kind: .acceptance, urgency: .today, date: event.start,
                                       target: .acceptance(roomID(event, rooms: source.rooms)),
                                       title: String(format: "Сегодня приёмка: %@".tr, event.place.isEmpty ? event.title : event.place),
                                       subtitle: event.note, button: "Проверить".tr))
            } else {
                out.append(WaitingItem(id: "event-\(event.id)", kind: .event, urgency: .today, date: event.start, target: .work(event.id),
                                       title: String(format: "Сегодня: %@".tr, event.title), subtitle: line(event.place, event.note), button: "Открыть".tr))
            }
        }
        let behind = works.lateWorks(now: now, calendar: calendar)
        if let only = behind.first, behind.count == 1 {
            out.append(WaitingItem(id: "work-\(only.id)", kind: .work, urgency: .overdue, date: only.end, target: .work(only.id),
                                   title: String(format: "По графику уже готово: %@".tr, only.titleWithPlace),
                                   subtitle: String(format: "срок был %@ — отметьте или перенесите".tr, day(only.end)), button: "Отметить".tr))
        } else if let last = behind.first {
            out.append(WaitingItem(id: "works-late", kind: .work, urgency: .overdue, date: last.end, target: .schedule,
                                   title: String(format: "Опаздывают работы: %lld".tr, behind.count),
                                   subtitle: behind.map(\.title).prefix(3).joined(separator: ", "), button: "Открыть".tr))
        }

        for index in out.indices where out[index].urgency != .soon {
            let from = out[index].urgency == .overdue ? out[index].date : since[out[index].id]
            out[index].isStale = from.map { days(to: $0) < -staleDays } ?? false
        }
        func rank(_ item: WaitingItem) -> Int {
            if item.isStale { return 2 }
            switch item.urgency {
            case .overdue: return 0
            case .today: return 1
            case .soon: return 3
            }
        }
        return out.sorted { a, b in
            let x = rank(a), y = rank(b)
            if x != y { return x < y }
            if a.kind != b.kind, x != 3 { return a.kind.rawValue < b.kind.rawValue }
            // Просроченное — недавнее первым, ближайшее — раннее первым; без даты — после дел с датой.
            switch (a.date, b.date) {
            case let (l?, r?) where l != r: return x == 0 || x == 2 ? l > r : l < r
            case (.some, nil): return true
            case (nil, .some): return false
            default: return a.kind != b.kind ? a.kind.rawValue < b.kind.rawValue : a.id < b.id
            }
        }
    }

    static func day(_ date: Date) -> String { date.formatted(.dateTime.day().month(.abbreviated)) }
    /// «22 дек. – 27 дек.»; один день — просто «28 дек.».
    static func span(_ start: Date, _ end: Date) -> String {
        Calendar.current.isDate(start, inSameDayAs: end) ? day(start) : day(start) + " – " + day(end)
    }

    /// Приёмка по графику уже прошла: в этот день или позже хозяин подписал акт её комнаты или всего объекта.
    static func isHeld(_ event: WorkItem, works: ObjectWorks, rooms: [UUID: String], calendar: Calendar = .current) -> Bool {
        let room = roomID(event, rooms: rooms), day = calendar.startOfDay(for: event.start)
        func signed(_ id: UUID?) -> Bool {
            works.acts.contains { $0.roomID == id && $0.ownerSignature != nil && ($0.ownerSignedAt ?? $0.date) >= day }
        }
        return signed(room) || signed(nil) || (room == nil && works.allAccepted(rooms: Array(rooms.keys)))
    }

    /// «3 мастера прислали цены» — по‑русски со склонением, на других языках — «Цены мастеров: 3».
    static func offers(_ count: Int) -> String {
        guard AppLanguage.isRussian else { return String(format: "Прислали цены: %lld".tr, count) }
        let ten = count % 10, hundred = count % 100
        if ten == 1, hundred != 11 { return "\(count) мастер прислал цены" }
        if (2...4).contains(ten), !(12...14).contains(hundred) { return "\(count) мастера прислали цены" }
        return "\(count) мастеров прислали цены"
    }

    /// Событие графика — приёмка (в любом языке, на котором его могли записать).
    static func isAcceptance(_ title: String) -> Bool {
        let t = title.lowercased().replacingOccurrences(of: "ё", with: "е")
        return ["приемк", "accept", "inspection", "walkthrough", "recepci", "验收"].contains { t.contains($0) }
    }

    /// Комната события по месту; место не указали или не нашли — объект целиком.
    static func roomID(_ item: WorkItem, rooms: [UUID: String]) -> UUID? {
        let found = rooms.filter { ObjectWorks.samePlace($0.value, item.place) }
        return found.first { $0.value.lowercased() == item.place.lowercased() }?.key ?? found.min { $0.value.count < $1.value.count }?.key
    }
}

// MARK: Подписи плиток «Работ»

/// Что написать под шестью плитками: «до 14 янв», «открыто 3», «санузел в пт», «новый за 21 дек», «в команде 4», «осталось 5».
/// Пусто — подписи нет: у нового объекта плитка без «0 из 0». Просроченное видно и на плитке.
struct WorksDigest: Equatable {
    var schedule = ""
    var remarks = ""
    var acceptance = ""
    var reports = ""
    var team = ""
    var tasks = ""
    /// Плитки, где что‑то просрочено, — подпись красным.
    var alarms: Set<String> = []

    init(works: ObjectWorks, rooms: [UUID: String], team: Int, jobs: [WaitingSource.Job], now: Date = Date(), calendar: Calendar = .current,
         day: (Date) -> String = WorksWaiting.day, weekday: (Date) -> String = { $0.formatted(.dateTime.weekday(.abbreviated)) }) {
        let work = works.schedule.filter { $0.kind == .work }
        let late = works.lateWorks(now: now, calendar: calendar)
        if !late.isEmpty {
            schedule = String(format: "опаздывает %lld".tr, late.count)
            alarms.insert("schedule")
        } else if !work.isEmpty, work.allSatisfy({ $0.status == .done }) {
            schedule = "готово".tr
        } else if let finish = works.finish {
            schedule = String(format: "до %@".tr, day(finish))
        }

        let open = works.remarks.filter { !$0.isClosed }
        if !open.isEmpty { remarks = String(format: "открыто %lld".tr, open.count) } else if !works.remarks.isEmpty { remarks = "все закрыты".tr }
        if open.contains(where: { $0.isOverdue(now: now, calendar: calendar) }) { alarms.insert("remarks") }

        let today = calendar.startOfDay(for: now)
        let planned = works.schedule.filter { item in
            item.kind == .event && item.status != .done && WorksWaiting.isAcceptance(item.title) && calendar.startOfDay(for: item.start) >= today
                && !WorksWaiting.isHeld(item, works: works, rooms: rooms, calendar: calendar)
        }.min { $0.start < $1.start }
        let accepted = rooms.keys.filter { works.isAccepted($0) }
        if works.allAccepted(rooms: Array(rooms.keys)) {
            acceptance = "всё принято".tr
        } else if let planned {
            let left = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: planned.start)).day ?? 0
            let when = left == 0 ? "сегодня".tr : (left < 7 ? weekday(planned.start) : day(planned.start))
            acceptance = [planned.place.lowercased(), when].filter { !$0.isEmpty }.joined(separator: " · ")
        } else if !accepted.isEmpty {
            acceptance = String(format: "принято %lld из %lld".tr, accepted.count, rooms.count)
        }

        if let fresh = works.reports.filter(\.awaitsAccept).max(by: { $0.date < $1.date }) {
            reports = String(format: "новый за %@".tr, day(fresh.date))
        } else if let last = works.reports.max(by: { $0.date < $1.date }) {
            reports = String(format: "последний %@".tr, day(last.date))
        }

        if team > 0 { self.team = String(format: "в команде %lld".tr, team) }

        let left = jobs.filter { !$0.done }
        if !left.isEmpty { tasks = String(format: "осталось %lld".tr, left.count) } else if !jobs.isEmpty { tasks = "все сделаны".tr }
        if left.contains(where: { job in job.due.map { calendar.startOfDay(for: $0) < today } ?? false }) { alarms.insert("tasks") }
    }
}
