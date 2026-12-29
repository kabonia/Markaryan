import Foundation

// MARK: - Напоминания: одна пересборка на всё приложение
//
// Задачи, замечания, платежи, закупка, приезды, фото дня и советы Ники собираются заново из того, что записано в объектах
// сейчас: муж перенёс срок — у жены напоминание встаёт по новой дате, восстановили копию — напоминания вернулись, объект
// убрали в архив — замолчал. iOS держит не больше 64 отложенных уведомлений на приложение: берём ближайшие, остальные
// встанут, когда до них дойдёт. Только Foundation (Tests/Reminders); ставит и снимает ReminderCenter.

/// Одно отложенное уведомление. Тексты уже переведены.
struct Reminder: Equatable {
    var id: String
    var kind: NotifyKind
    var date: Date
    /// true — сам момент: «перезвонить в 18:30» и в другом часовом поясе тот же миг. false — час на часах: «в 9:00».
    var isMoment = false
    var title: String
    var body: String
    var link: ResultAddress?
    /// Кому позвонить прямо из уведомления.
    var phone: String?
    /// Свои кнопки: категория из `NotifyCategories` и что понадобится кнопке.
    var category: String?
    var info: [String: String] = [:]
}

/// Объект и то, что лежит рядом с ним.
struct ReminderObject {
    var workspace: ProjectWorkspace
    var shopping: ShoppingList? = nil
    /// «Без объекта»: в напоминаниях его имя не пишем.
    var isLoose = false
    /// В архиве, или доступ к чужому объекту закрыли: молчит.
    var isSilent = false
}

enum ReminderPlan {
    /// Больше iOS не держит.
    static let limit = 64

    /// Все напоминания, ближайшие первыми. `room` — сколько мест осталось: часть могут занимать чужие (запасное «Смета готова»).
    /// `extra` — фото дня и советы: они уже собраны и делят те же места.
    static func build(_ objects: [ReminderObject], extra: [Reminder] = [], room: Int = limit, now: Date, calendar: Calendar = .current,
                      isOn: (NotifyKind) -> Bool) -> [Reminder] {
        let live = objects.filter { !$0.isSilent }
        let named = live.filter { !$0.isLoose }.count > 1
        var all = extra
        for object in live {
            let name = named && !object.isLoose ? object.workspace.displayName : nil
            all += tasks(object.workspace, name: name, now: now, calendar: calendar)
            if !object.isLoose { all += payments(object.workspace, now: now, calendar: calendar) }
            all += drying(object.workspace, name: name, now: now, calendar: calendar)
            all += terms(object.workspace, now: now, calendar: calendar)
            if let list = object.shopping { all += purchase(list, now: now) + returns(list, now: now, calendar: calendar) }
        }
        var taken = Set<String>()
        let wanted = all.filter { $0.date > now && isOn($0.kind) && taken.insert($0.id).inserted }
        let sorted = wanted.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
        return Array(sorted.prefix(max(0, room)))
    }

    // MARK: Задачи, приезды и сроки замечаний

    static func tasks(_ workspace: ProjectWorkspace, name: String?, now: Date, calendar: Calendar = .current) -> [Reminder] {
        var out: [Reminder] = []
        for task in workspace.tasks where task.status != .done {
            // Мастер уже сдал эту задачу по ссылке: напоминать о сроке поздно, она ждёт приёмки.
            guard workspace.works?.handover(task.id)?.waits != true else { continue }
            let moments = TaskMoments.list(due: task.dueDate, remindAt: task.remindAt, timed: task.timed == true, since: task.timeSetAt ?? task.createdAt,
                                           now: now, calendar: calendar)
            out += moments.map { reminder(task, $0, name: name) }
        }
        for remark in workspace.works?.remarks ?? [] where !remark.isClosed && !remark.awaitsCheck {
            guard let due = remark.due else { continue }
            let title = String(format: "Замечание %lld: %@".tr, remark.number, remark.title)
            let phone = (workspace.team ?? []).first { $0.id == remark.assigneeID }?.phone
            let task = ProjectTask(id: remark.id, title: title, dueDate: due, createdAt: remark.editedAt ?? remark.createdAt, assigneePhone: phone)
            let moments = TaskMoments.list(due: due, remindAt: nil, timed: false, since: task.createdAt, now: now, calendar: calendar)
            out += moments.map { moment in
                var one = reminder(task, moment, name: name)
                one.link = ResultAddress(.remark, id: remark.id.uuidString, object: workspace.id)
                return one
            }
        }
        return out
    }

    /// Номера — как у прежних версий: их напоминания заменяются, а не приходят вторыми. У приезда напоминаний два, у второго свой.
    private static func reminder(_ task: ProjectTask, _ moment: TaskMoment, name: String?) -> Reminder {
        let hour = moment.kind == .hourBefore || moment.kind == .exact
        return Reminder(id: "task-" + task.id.uuidString + (moment.kind == .hourBefore ? "-hour" : ""), kind: .tasks, date: moment.date, isMoment: hour,
                        title: title(task, moment), body: [task.title, name].compactMap { $0 }.joined(separator: " · "),
                        link: ResultAddress(.task, id: task.id.uuidString), phone: task.assigneePhone)
    }

    private static func title(_ task: ProjectTask, _ moment: TaskMoment) -> String {
        let clock = task.clock.map { $0.formatted(date: .omitted, time: .shortened) }
        switch moment.kind {
        case .eve: return clock.map { String(format: "Завтра в %@".tr, $0) } ?? "Завтра срок задачи".tr
        case .day: return "Сегодня срок задачи".tr
        case .hourBefore: return clock.map { String(format: "Сегодня в %@".tr, $0) } ?? "Сегодня срок задачи".tr
        case .exact:
            // Слова общие: в общем объекте напоминание приходит и второму участнику, который его не ставил.
            if task.remindAt == nil || task.remindAt == task.dueDate, let clock { return String(format: "Сегодня в %@".tr, clock) }
            return "Напоминание".tr
        }
    }

    // MARK: Высохло и срок по договору

    static let contractCategory = "work.contract"
    static let contractKey = "contract", objectKey = "object", termKey = "until"

    /// Срок договора всё ещё тот, о котором уведомление; у прежних уведомлений срока в них нет.
    static func isTerm(_ mark: String?, _ contract: WorkContract?) -> Bool {
        guard let contract, contract.held == nil, let deadline = contract.deadline else { return false }
        return mark == nil || mark == Self.mark(deadline)
    }
    private static func mark(_ date: Date) -> String { String(Int(date.timeIntervalSince1970)) }

    /// Утром первого сухого дня: что высохло и что теперь можно. Высохло «по сроку» — влажность проверяет человек.
    static func drying(_ workspace: ProjectWorkspace, name: String?, now: Date, calendar: Calendar = .current) -> [Reminder] {
        let items = workspace.works?.schedule ?? []
        return Drying.now(items, now: now, calendar: calendar).compactMap { wait in
            guard let moment = calendar.date(bySettingHour: TaskMoments.hour, minute: 0, second: 0, of: wait.until) else { return nil }
            let next = items.filter { Drying.blocks(wait.work, $0) }.min { $0.start < $1.start }
            let what = next.map { String(format: "Дальше по графику: %@. Сначала проверьте влажность.".tr, $0.titleWithPlace) } ?? "Сначала проверьте влажность.".tr
            return Reminder(id: "dry-" + wait.work.id.uuidString, kind: .tasks, date: moment, title: String(format: "Срок сушки прошёл: %@".tr, wait.work.titleWithPlace),
                            body: [what, name].compactMap { $0 }.joined(separator: " · "), link: ResultAddress(.work, id: (next ?? wait.work).id.uuidString, object: workspace.id))
        }
    }

    /// День срока и день после него, в 10:00, — пока работа не готова. Удержали или продлили — уже решено.
    static func terms(_ workspace: ProjectWorkspace, now: Date, calendar: Calendar = .current) -> [Reminder] {
        guard let works = workspace.works else { return [] }
        return works.contracts.flatMap { contract -> [Reminder] in
            guard contract.held == nil, let deadline = contract.deadline, let watch = contract.watch(works, now: now, ahead: 60, calendar: calendar) else { return [] }
            let who = contract.master.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let days: [Int] = [0, 1]
            return days.compactMap { (after: Int) -> Reminder? in
                guard let day = calendar.date(byAdding: .day, value: after, to: calendar.startOfDay(for: deadline)),
                      let moment = calendar.date(bySettingHour: 10, minute: 0, second: 0, of: day) else { return nil }
                let title = after == 0 ? "Сегодня срок по договору" : "Срок по договору вышел вчера"
                var words = [who.isEmpty ? contract.subject : who + ": " + contract.subject]
                if let share = watch.progress { words.append(String(format: "Готово %lld %%.".tr, Int((share * 100).rounded()))) }
                if contract.penaltyPerDay > 0 { words.append(String(format: "Можно продлить или удержать %@ за день.".tr, CalculationEngine.money(contract.penaltyPerDay))) }
                return Reminder(id: "contract-\(contract.id.uuidString)-\(after)", kind: .tasks, date: moment, title: title.tr, body: words.joined(separator: ". ").replacingOccurrences(of: "..", with: "."),
                                link: ResultAddress(.screen, id: "contract", part: contract.id.uuidString, object: workspace.id), category: contractCategory,
                                info: [contractKey: contract.id.uuidString, objectKey: workspace.id.uuidString, termKey: mark(deadline)])
            }
        }
    }

    // MARK: Платежи

    /// Неоплаченные платежи с датой и «Напомнить»: накануне и в день оплаты.
    static func payments(_ workspace: ProjectWorkspace, now: Date, calendar: Calendar = .current) -> [Reminder] {
        let amounts = workspace.paymentAmounts
        return (workspace.paymentStages ?? []).enumerated().flatMap { index, stage -> [Reminder] in
            guard stage.remind, let due = stage.due, workspace.paymentPaid(stage) == nil else { return [] }
            let full = index < amounts.count ? amounts[index] : 0
            // К дате платят без удержанного до исправления замечаний.
            let sum = full - (full * stage.hold / 100).rounded()
            var body = workspace.displayName
            if !stage.payee.isEmpty { body += " · " + stage.payee }
            if sum > 0 { body += " — " + CalculationEngine.money(sum) }
            return PaymentMoments.moments(due: due, now: now, calendar: calendar).map { moment in
                Reminder(id: "payment-\(workspace.id.uuidString)-\(stage.id.uuidString)-" + moment.mark, kind: .payments, date: moment.date,
                         title: String(format: "Оплата: %@".tr, stage.title.tr), body: body,
                         link: ResultAddress(.payment, id: stage.id.uuidString, object: workspace.id))
            }
        }
    }

    // MARK: Закупка

    /// Номер напоминания списка — как у прежней версии.
    static func purchaseID(_ projectKey: String) -> String { "shopping-" + ShoppingListStore.fileName(for: projectKey) }

    /// В тексте — то, что ещё не куплено; всё куплено или время прошло — напоминать не о чем.
    static func purchase(_ list: ShoppingList, now: Date) -> [Reminder] {
        let state = PurchaseMoment.state(reminder: list.reminder, isAllBought: !list.items.contains { !$0.isBought }, allowed: true, isKindOn: true, now: now)
        guard case .on(let date) = state else { return [] }
        return [Reminder(id: purchaseID(list.projectKey), kind: .deliveries, date: date, isMoment: true,
                         title: list.reminderTitle + (list.title.isEmpty ? "" : " · " + list.title), body: list.reminderBody(),
                         link: ResultAddress(.shopping, object: UUID(uuidString: list.projectKey)))]
    }

    /// Лишнее ещё принимают обратно: за три дня до конца срока — что осталось, до какого дня и сколько вернут.
    static func returns(_ list: ShoppingList, now: Date, calendar: Calendar = .current) -> [Reminder] {
        Leftover.notices(Leftover.list(list.items, reserve: list.reserve, now: now, calendar: calendar), now: now, calendar: calendar).map { notice in
            let first = notice.items[0], more = notice.items.count - 1, money = Leftover.total(notice.items)
            var title = String(format: "Осталось лишнее: %@".tr, first.name.tr + ", " + first.text)
            if more > 0 { title += " " + String(format: "и ещё %lld".tr, more) }
            let day = notice.until.formatted(.dateTime.day().month(.wide))
            let body = money > 0 ? String(format: "Вернуть можно до %@, это %@".tr, day, CalculationEngine.money(money)) : String(format: "Вернуть можно до %@".tr, day)
            return Reminder(id: returnPrefix + list.projectKey + "-" + first.id.uuidString, kind: .deliveries, date: notice.date, title: title, body: body,
                            link: ResultAddress(.shopping, object: UUID(uuidString: list.projectKey)))
        }
    }

    static let returnPrefix = "return-"

    // MARK: Деньги кончаются раньше ремонта

    static let shortPrefix = "short-"

    /// Одно уведомление на объект: сколько не хватит и к какому времени (`MoneyForecast`). Ставит ReminderCenter: бюджет хозяина
    /// лежит не в объекте.
    static func short(_ workspace: ProjectWorkspace, cap: Double, now: Date, calendar: Calendar = .current) -> Reminder? {
        let forecast = MoneyForecast.make(MoneyLedger(items: workspace.budgetItems, money: workspace.money ?? ObjectMoney()), cap: cap, now: now, calendar: calendar)
        guard case .short(let sum) = forecast.verdict, let date = forecast.notice(now: now, calendar: calendar) else { return nil }
        let title = String(format: "Денег может не хватить: %@".tr, CalculationEngine.money((sum / 1000).rounded() * 1000))
        let body = forecast.runsOut.map { String(format: "При таком темпе бюджет кончится около %@. Посмотрите, где сберечь.".tr, $0.formatted(.dateTime.day().month(.wide))) }
            ?? "Бюджет уже потрачен. Посмотрите, где сберечь.".tr
        return Reminder(id: shortPrefix + workspace.id.uuidString, kind: .payments, date: date, title: title, body: body,
                        link: ResultAddress(.screen, id: "spending", object: workspace.id))
    }

    // MARK: Когда

    /// Время для системы. Час на часах — без пояса: уехали в другой город, перевели часы — «в 9:00» остаётся девятью утра.
    /// Момент — с поясом: «перезвонить в 18:30» по Москве придёт тогда же, а не на час позже.
    static func components(_ reminder: Reminder, calendar: Calendar = .current) -> DateComponents {
        var parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.date)
        if reminder.isMoment { parts.timeZone = calendar.timeZone }
        return parts
    }

    // MARK: Что снять

    /// Приставки номеров, которые ставит пересборка: стоящее с ними и не вошедшее в новый список — лишнее. «maket.nikaHint.» ставила
    /// подсказка прежней версии — вторым уведомлением о той же задаче, «warranty-» — напоминание о гарантии.
    static let prefixes = ["warranty-", "task-", "payment-", "shopping-", PhotoDay.prefix, NikaTips.prefix, MorningCall.prefix, DayReport.prefix, "dry-", "contract-", WeatherCall.prefix, "maket.nikaHint.", returnPrefix, shortPrefix]
    static func isOurs(_ id: String) -> Bool { prefixes.contains(where: id.hasPrefix) }

    /// Уведомление уже пришло, а дела больше нет: сделали, оплатили, купили — на этом телефоне или на другом. Его убираем.
    static func isOver(_ id: String, info: [String: String] = [:], _ objects: [ReminderObject]) -> Bool {
        if id.hasPrefix(WeatherCall.prefix) || id.hasPrefix("contract-") {
            guard let works = objects.first(where: { !$0.isSilent && $0.workspace.id.uuidString == info[objectKey] })?.workspace.works else { return true }
            if let contract = info[contractKey] { return !isTerm(info[termKey], works.contracts.first { $0.id.uuidString == contract }) }
            return !works.schedule.contains { $0.id.uuidString == info[WeatherCall.workKey] && WeatherCall.stands(info[WeatherCall.skipKey] ?? "", $0) }
        }
        guard ["task-", "payment-", "shopping-"].contains(where: id.hasPrefix), let address = ResultAddress.notification(id: id, link: nil) else { return false }
        let live = objects.filter { !$0.isSilent }
        switch address.place {
        case .task:
            return !live.contains { object in
                object.workspace.tasks.contains { $0.id.uuidString == address.id && $0.status != .done }
                    || (object.workspace.works?.remarks ?? []).contains { $0.id.uuidString == address.id && !$0.isClosed && !$0.awaitsCheck }
            }
        case .payment:
            guard let space = live.first(where: { $0.workspace.id == address.object })?.workspace else { return true }
            return !(space.paymentStages ?? []).contains { $0.id.uuidString == address.id && space.paymentPaid($0) == nil }
        case .shopping:
            guard let list = live.first(where: { $0.workspace.id == address.object })?.shopping else { return true }
            return !list.items.contains { !$0.isBought }
        default: return false
        }
    }
}

// MARK: - Фото дня: одним уведомлением в 19:00

/// Мастера за день прислали фото — в семь вечера одно уведомление на всё. Снимки, о которых уже рассказали или которые
/// посмотрели (отчёт принят, на этом телефоне или на другом), не считаются.
struct PhotoDay: Codable, Equatable {
    static let hour = 19
    static let prefix = "photos-"

    /// Отчёт → о скольких его фото уже знают.
    var told: [UUID: Int] = [:]
    /// Что объявит уведомление, которое сейчас стоит: пришло его время — это уже рассказано.
    var planned: [UUID: Int] = [:]
    var at: Date?

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        told = (try? c.decodeIfPresent([UUID: Int].self, forKey: .told)) ?? [:]
        planned = (try? c.decodeIfPresent([UUID: Int].self, forKey: .planned)) ?? [:]
        at = (try? c.decodeIfPresent(Date.self, forKey: .at)) ?? nil
    }

    private enum CodingKeys: String, CodingKey { case told, planned, at }

    /// Фото мастеров, которые хозяин ещё не смотрел: отчёт → сколько.
    static func waiting(_ objects: [ReminderObject]) -> [UUID: Int] {
        var out: [UUID: Int] = [:]
        for object in objects where !object.isSilent {
            for report in object.workspace.works?.reports ?? [] where report.crew != nil && report.awaitsAccept && !report.photos.isEmpty {
                out[report.id] = report.photos.count
            }
        }
        return out
    }

    /// Первый запуск этой версии: всё, что уже лежит в объекте, — не новость.
    mutating func settle(_ objects: [ReminderObject]) { told = Self.waiting(objects); planned = [:]; at = nil }

    /// Уведомление на ближайшие 19:00; nil — рассказывать не о чем. Запоминает, о чём оно.
    mutating func plan(_ objects: [ReminderObject], now: Date, calendar: Calendar = .current) -> Reminder? {
        if let at, at <= now {
            for (id, count) in planned { told[id] = max(told[id] ?? 0, count) }
            planned = [:]
        }
        at = nil
        let current = Self.waiting(objects)
        // Отчёта больше нет или его посмотрели — помнить о нём незачем; пришлют ещё фото — придут все заново посчитанные.
        told = told.filter { current[$0.key] != nil }
        let fresh = current.filter { $0.value > told[$0.key] ?? 0 }
        planned = fresh
        guard !fresh.isEmpty, let date = Self.next(after: now, calendar: calendar) else { return nil }
        at = date
        let count = fresh.reduce(0) { $0 + $1.value - (told[$1.key] ?? 0) }
        let from = objects.filter { object in !object.isSilent && (object.workspace.works?.reports ?? []).contains { fresh[$0.id] != nil } }
        let reports = from.flatMap { $0.workspace.works?.reports ?? [] }.filter { fresh[$0.id] != nil }
        var names: [String] = []
        for name in reports.map(\.author) + from.map(\.workspace.displayName) where !name.isEmpty && !names.contains(name) { names.append(name) }
        // Отчёт один — открываем его, несколько — фото объекта.
        let object = from.count == 1 ? from.first?.workspace.id : nil
        let link = reports.count == 1 ? ResultAddress(.report, id: reports[0].id.uuidString, object: object) : ResultAddress(.photos, object: object)
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        let id = Self.prefix + [day.year, day.month, day.day].compactMap { $0.map(String.init) }.joined(separator: "-")
        return Reminder(id: id, kind: .photoOfDay, date: date, title: String(format: "Фото за день: %lld".tr, count), body: names.joined(separator: " · "), link: link)
    }

    static func next(after now: Date, calendar: Calendar) -> Date? {
        calendar.nextDate(after: now, matching: DateComponents(hour: hour, minute: 0, second: 0), matchingPolicy: .nextTime)
    }
}

// MARK: - Погода мешает работе на улице

/// Вечером накануне плохого дня, в 18:00: перенести работу или оставить. Прогноз взяли уже после шести — сразу.
struct WeatherCall: Codable, Equatable {
    static let prefix = "weather-"
    static let hour = 18
    static let category = "work.weather"
    static let workKey = "work", daysKey = "days", objectKey = "object", skipKey = "skip"

    var object: UUID
    var advice: WorkWeather.Advice
    /// Когда придёт; прошло — второй раз о том же дне не говорим.
    var at: Date

    init?(_ advice: WorkWeather.Advice, object: UUID, now: Date, calendar: Calendar = .current) {
        guard let eve = calendar.date(byAdding: .day, value: -1, to: advice.bad), let moment = calendar.date(bySettingHour: Self.hour, minute: 0, second: 0, of: eve), advice.bad > now else { return nil }
        self.object = object
        self.advice = advice
        at = max(moment, now.addingTimeInterval(120))
    }

    /// Работа всё ещё стоит на том дне, о котором предупреждали (`Advice.id` — «<работа>-<помеха>-<день>»).
    static func stands(_ advice: String, _ item: WorkItem, calendar: Calendar = .current) -> Bool {
        guard item.status != .done, let day = advice.split(separator: "-").last.flatMap({ Double($0) }) else { return false }
        let bad = Date(timeIntervalSince1970: day)
        return calendar.startOfDay(for: item.start) <= bad && calendar.startOfDay(for: item.end) >= calendar.startOfDay(for: bad)
    }

    /// Работа на месте и всё ещё стоит на плохом дне: объект к этому времени мог быть и закрыт, и убран в архив.
    func isActual(_ objects: [ReminderObject]) -> Bool {
        let works = objects.first { !$0.isSilent && $0.workspace.id == object }?.workspace.works
        return works?.schedule.contains { $0.id == advice.work && Self.stands(advice.id, $0) } == true
    }

    func reminder(day: (Date) -> String) -> Reminder {
        let head = String(format: advice.reason.title.tr, day(advice.bad)), title = head.prefix(1).uppercased() + head.dropFirst()
        let body = advice.to.map { String(format: "«%1$@» лучше начать %2$@: по прогнозу будет сухо.".tr, advice.title, WorksWaiting.day($0)) }
            ?? String(format: "«%@»: укройте место и материалы.".tr, advice.title)
        return Reminder(id: Self.prefix + advice.work.uuidString, kind: .tasks, date: at, isMoment: true, title: title, body: body,
                        link: ResultAddress(.work, id: advice.work.uuidString, object: object), category: advice.to == nil ? nil : Self.category,
                        info: [Self.workKey: advice.work.uuidString, Self.daysKey: "\(advice.days)", Self.objectKey: object.uuidString, Self.skipKey: advice.id])
    }
}

// MARK: - «Утро за 30 секунд»

/// Каждое утро в 8:00 — одна фраза о самом дне: что сегодня, что платить, что решить. Ставим на неделю вперёд и пересобираем после
/// каждой правки: приложением пользуются — неделя сдвигается, забыли о нём — замолчит само. Касание — Ника расскажет за полминуты.
enum MorningCall {
    static let prefix = "morning-"
    static let hour = 8
    static let days = 7

    /// `brief` — что записано на этот день; nil — объекта ещё нет, фраза общая.
    static func plan(now: Date, calendar: Calendar = .current, money: (Double) -> String = { "\(Int($0))" }, brief: (Date) -> MorningBrief? = { _ in nil }) -> [Reminder] {
        var out: [Reminder] = [], from = now
        for _ in 0..<days {
            guard let date = calendar.nextDate(after: from, matching: DateComponents(hour: hour, minute: 0, second: 0), matchingPolicy: .nextTime) else { break }
            let day = calendar.dateComponents([.year, .month, .day], from: date)
            let id = prefix + [day.year, day.month, day.day].compactMap { $0.map(String.init) }.joined(separator: "-")
            let words = brief(date)?.call(tr: { $0.tr }, money: money) ?? ("Утро за 30 секунд".tr, "Что сегодня, сколько платить и что решить вам.".tr)
            out.append(Reminder(id: id, kind: .morning, date: date, title: words.title, body: words.text, link: ResultAddress(.screen, id: "morning")))
            from = date
        }
        return out
    }
}
