import Foundation

// MARK: - «Дальше»: одно ближайшее дело объекта
// Одна карточка, одна кнопка. Порядок: просроченное → сегодняшнее и то, что ждёт именно вас (проверить, подписать) →
// следующий этап ремонта. Кнопка открывает само дело — эту комнату, этот платёж, — а не «экран объекта», где его ещё
// искать. Отсюда берут карточку «Дом», «Мои объекты» и «Макет объекта», чтобы везде стояло одно и то же.
// Чистый Foundation, проверяется тестами (Tests/HomePath). Живые данные приложения — в RepairPath+App.swift.

struct NextStep: Equatable, Identifiable {
    enum Kind: Int, Equatable { case overdue, today, waiting, stage, finished }

    let kind: Kind
    /// Устойчивый ключ дела: «task-…», «stage-smeta» — карточка меняется, только когда дело другое.
    let id: String
    /// Уже переведено; название задачи и имя мастера — как их ввёл человек.
    let title: String
    /// Пояснение одной строкой; может быть пусто.
    let detail: String
    /// Русский ключ, одно короткое слово: подпись целиком видна и на маленьком iPhone.
    let button: String
    let open: AppSpot
    var due: Date?
    let symbol: String
    /// Ролик `shelf-<clip>`.
    let clip: String

    var isLate: Bool { kind == .overdue }

    /// Над делом: «Просрочено · 12 дек.», «Сегодня», «Ждёт вас», «Дальше».
    var kicker: String {
        switch kind {
        case .overdue:
            guard let due else { return "Просрочено".tr }
            return String(format: "Просрочено · %@".tr, Self.day(due))
        case .today: return "Сегодня".tr
        case .waiting: return "Ждёт вас".tr
        case .stage: return "Дальше".tr
        case .finished: return "Готово".tr
        }
    }

    static func day(_ date: Date) -> String { date.formatted(.dateTime.day().month(.abbreviated)) }
}

extension NextStep {
    /// Платёж по договору, который ещё не оплачен.
    struct Payment: Equatable {
        var id: UUID
        var title: String
        var payee = ""
        var amount: Double = 0
        var due: Date?
    }

    /// Всё, из чего выбирается дело.
    struct Facts {
        var path = MaketPath()
        var plans: [FloorPlan] = []
        var tasks: [ProjectTask] = []
        var works = ObjectWorks()
        var payments: [Payment] = []
        /// Когда человек просил напомнить о закупке.
        var purchaseReminder: Date?
    }

    /// Что показать на карточке и сколько ещё срочного осталось: «ещё 3» ведёт в «Работы».
    struct Choice: Equatable {
        let step: NextStep
        let more: Int
    }

    /// Забытое больше двух недель назад дорогу не загораживает: дело остаётся в «Работах» красным, а «Дальше» идёт вперёд.
    /// Неоплаченный платёж не забываем — он только пропускает вперёд сегодняшнее.
    static let staleDays = 14

    static func choose(_ facts: Facts, now: Date = Date()) -> Choice { choose(deals(facts, now: now), then: facts, now: now) }

    /// Срочное уже собрано по порядку: первое — на карточку; ничего нет — следующий этап.
    static func choose(_ urgent: [NextStep], then facts: Facts, now: Date = Date()) -> Choice {
        guard let first = urgent.first else { return Choice(step: stage(facts, now: now), more: 0) }
        return Choice(step: first, more: urgent.count - 1)
    }

    // MARK: Срочное

    /// Очередь дела: просроченное → сегодняшнее и то, что держит других людей → давно просроченный платёж. Внутри —
    /// деньги и люди раньше своих дел; среди просроченного — недавнее первым. Порядок тот же, что у «Ждут вас» в «Работах».
    private struct Order {
        var level: Int
        var rank: Int
        var days: Int
    }

    private struct Found {
        let step: NextStep
        let order: Order
    }

    /// Срочное объекта по порядку. Ближайшие дни сюда не входят: о них скажет этап.
    static func deals(_ facts: Facts, now: Date = Date()) -> [NextStep] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        var found: [Found] = []

        func days(_ date: Date) -> Int { calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: today).day ?? 0 }
        func add(_ step: NextStep, rank: Int, late: Int = 0) {
            let level = late > staleDays ? 2 : (late > 0 ? 0 : 1)
            found.append(Found(step: step, order: Order(level: level, rank: rank, days: late)))
        }
        /// Срок сегодня или раньше — какого вида дело и сколько дней прошло; впереди или давно забыто — nil.
        func due(_ date: Date?, keepStale: Bool = false) -> (kind: Kind, late: Int)? {
            guard let date else { return nil }
            let late = days(date)
            guard late >= 0, keepStale || late <= staleDays else { return nil }
            return (late > 0 ? .overdue : .today, late)
        }

        for item in facts.payments {
            guard let when = due(item.due, keepStale: true) else { continue }
            add(payment(item, kind: when.kind), rank: 0, late: when.late)
        }
        for remark in facts.works.remarks {
            if remark.awaitsCheck {
                add(check(remark), rank: 1)
            } else if !remark.isClosed, let when = due(remark.due) {
                add(late(remark, kind: when.kind), rank: 2, late: when.late)
            }
        }
        // Мастер расписался, владелец — нет. Пустой черновик акта, который приложение завело само, не напоминаем.
        for act in facts.works.acts where !act.acceptedByOwner && act.executorSignature != nil { add(sign(act), rank: 3) }
        // Свой отчёт никого не ждёт — только отчёт мастера.
        for report in facts.works.reports where report.authorID != nil && !report.accepted { add(read(report), rank: 4) }
        // Доставка или замер — только в свой день: отметить вчерашнее событие никто не вспоминает.
        for item in facts.works.schedule where item.kind == .event && item.status != .done && item.covers(now) {
            add(work(item, kind: .today, detail: item.place), rank: 5)
        }
        if facts.path.purchaseTotal > facts.path.purchaseBought, let date = facts.purchaseReminder, let when = due(date) {
            add(purchase(facts.path, kind: when.kind, due: date), rank: 6, late: when.late)
        }
        for item in facts.tasks where item.status != .done && !item.title.trimmingCharacters(in: .whitespaces).isEmpty {
            guard let when = due(item.dueDate) else { continue }
            // То, что уже делают, видно в «Сейчас на объекте»: сначала показываем ещё не начатое.
            add(task(item, kind: when.kind), rank: item.status == .inProgress ? 8 : 7, late: when.late)
        }
        jobs(facts.works.schedule, now: now, late: { due($0.end)?.late ?? 0 }, add: { add($0, rank: 9, late: $1) })

        let sorted = found.enumerated().sorted { a, b in
            let one = a.element.order, two = b.element.order
            if one.level != two.level { return one.level < two.level }
            if one.rank != two.rank { return one.rank < two.rank }
            if one.days != two.days { return one.days < two.days }
            return a.offset < b.offset
        }
        return sorted.map(\.element.step)
    }

    /// Работы графика: одна опаздывает — её и отметить; несколько — одной строкой, а не списком; начинается сегодня.
    private static func jobs(_ schedule: [WorkItem], now: Date, late: (WorkItem) -> Int, add: (NextStep, Int) -> Void) {
        let open = schedule.filter { $0.kind == .work && $0.status != .done }
        let behind = open.filter { late($0) > 0 }.sorted { $0.end > $1.end }
        if let last = behind.first {
            add(behind.count == 1 ? work(last, kind: .overdue, detail: "Закончили? Отметьте готовой".tr) : delayed(behind, last: last), late(last))
        }
        for item in open where item.status == .waiting && late(item) == 0 && Calendar.current.isDate(item.start, inSameDayAs: now) {
            add(work(item, kind: .today, detail: "по графику начинается сегодня".tr), 0)
        }
    }

    private static func payment(_ item: Payment, kind: Kind) -> NextStep {
        let who = item.payee.trimmingCharacters(in: .whitespaces)
        var title = String(format: "Платёж: %@".tr, who.isEmpty ? item.title.tr : who)
        if item.amount > 0 { title += " · " + CalculationEngine.money(item.amount) }
        return NextStep(kind: kind, id: "payment-\(item.id.uuidString)", title: title, detail: who.isEmpty ? "" : item.title.tr,
                        button: "Открыть", open: .payment(item.id), due: item.due, symbol: "banknote", clip: "pay")
    }

    private static func work(_ item: WorkItem, kind: Kind, detail: String) -> NextStep {
        let place = item.place.trimmingCharacters(in: .whitespaces)
        let title = place.isEmpty || item.kind == .event ? item.title : item.title + " · " + place
        return NextStep(kind: kind, id: "work-\(item.id.uuidString)", title: title, detail: detail,
                        button: kind == .overdue && item.kind == .work ? "Отметить" : "Открыть",
                        open: .work(item.id), due: kind == .overdue ? item.end : item.start, symbol: "calendar", clip: "cal")
    }

    private static func task(_ item: ProjectTask, kind: Kind) -> NextStep {
        NextStep(kind: kind, id: "task-\(item.id.uuidString)", title: item.title, detail: item.assignee.trimmingCharacters(in: .whitespaces),
                 button: "Открыть", open: .task(item.id), due: item.dueDate, symbol: "checklist", clip: "hammer")
    }

    private static func purchase(_ path: MaketPath, kind: Kind, due: Date) -> NextStep {
        NextStep(kind: kind, id: "purchase", title: "Купить материалы".tr, detail: left(path), button: "Закупка", open: .shopping,
                 due: due, symbol: "cart", clip: "cart")
    }

    private static func delayed(_ jobs: [WorkItem], last: WorkItem) -> NextStep {
        NextStep(kind: .overdue, id: "works-late", title: String(format: "Опаздывают работы: %lld".tr, jobs.count),
                 detail: jobs.prefix(3).map(\.title).joined(separator: ", "), button: "График", open: .schedule, due: last.end,
                 symbol: "calendar", clip: "cal")
    }

    private static func read(_ report: DailyReport) -> NextStep {
        NextStep(kind: .waiting, id: "report-\(report.id.uuidString)", title: String(format: "Отчёт за %@".tr, day(report.date)),
                 detail: report.author, button: "Посмотреть", open: .report(report.id), due: nil, symbol: "doc.text", clip: "photo")
    }

    private static func check(_ remark: Remark) -> NextStep {
        NextStep(kind: .waiting, id: "remark-\(remark.id.uuidString)", title: String(format: "Замечание %lld исправлено".tr, remark.number),
                 detail: remark.title, button: "Проверить", open: .remark(remark.id), due: nil, symbol: "exclamationmark.bubble", clip: "remarks")
    }

    private static func late(_ remark: Remark, kind: Kind) -> NextStep {
        NextStep(kind: kind, id: "remark-\(remark.id.uuidString)", title: String(format: "Замечание %lld: %@".tr, remark.number, remark.title),
                 detail: remark.assignee, button: "Открыть", open: .remark(remark.id), due: remark.due, symbol: "exclamationmark.bubble", clip: "remarks")
    }

    private static func sign(_ act: RoomAcceptanceAct) -> NextStep {
        NextStep(kind: .waiting, id: "act-\(act.id.uuidString)",
                 title: act.room.isEmpty ? "Подписать акт приёмки".tr : String(format: "Подписать акт: %@".tr, act.room.tr),
                 detail: act.executor, button: "Подписать", open: .act(act.id), due: nil, symbol: "signature", clip: "shield")
    }

    private static func left(_ path: MaketPath) -> String {
        String(format: "осталось позиций: %lld".tr, max(0, path.purchaseTotal - path.purchaseBought))
    }

    // MARK: Следующий этап

    /// Срочного нет — следующий шаг текущего этапа и то, что для него открыть.
    static func stage(_ facts: Facts, now: Date = Date()) -> NextStep {
        let path = facts.path
        guard let stage = path.current else {
            return NextStep(kind: .finished, id: "stage-finished", title: "Все этапы пройдены".tr, detail: "", button: "Открыть",
                            open: .repairPath, due: nil, symbol: "checkmark.seal", clip: "shield")
        }
        func step(_ title: String, _ detail: String, _ button: String, _ open: AppSpot) -> NextStep {
            NextStep(kind: .stage, id: "stage-\(stage)", title: title, detail: detail, button: button, open: open, due: nil,
                     symbol: stage.symbol, clip: stage.clip)
        }
        switch stage {
        case .obmer:
            return step("Добавить первую комнату".tr, "камерой, по фото плана или размерами".tr, "Добавить", .addRoom)
        case .dizain:
            guard let room = roomForDesign(facts.plans) else {
                // Комнат нет, но дом снят снаружи.
                return step("Примерить фасад".tr, "дом и участок после стройки".tr, "Примерить", .facade)
            }
            let name = room.name.trimmingCharacters(in: .whitespaces)
            let title = facts.plans.count == 1 || name.isEmpty ? "Сделать дизайн".tr : String(format: "Сделать дизайн: %@".tr, name.tr)
            return step(title, "стиль, мебель и материалы по вашему плану".tr, "Сделать", .room(room.id, .design))
        case .smeta:
            return step("Посчитать смету".tr, "работы и материалы по ценам вашего города".tr, "Посчитать", .price)
        case .zakupka:
            guard path.purchaseTotal > 0 else {
                return step("Составить закупку".tr, "что купить — соберём из сметы".tr, "Составить", .shopping)
            }
            return step("Купить материалы".tr, left(path), "Закупка", .shopping)
        case .remont:
            return repair(facts, step: step, now: now)
        case .priemka:
            let open = facts.works.remarks.filter { !$0.isClosed }.count
            if open > 0 { return step("Закрыть замечания".tr, String(format: "открыто: %lld".tr, open), "Открыть", .remarks) }
            guard let room = roomToAccept(facts) else {
                return step("Проверить и принять работу".tr, "проверка и акт с подписями".tr, "Проверить", .acceptance)
            }
            return step(String(format: "Принять работу: %@".tr, room.name.tr), "проверка и акт с подписями".tr, "Проверить", .acceptRoom(room.id))
        }
    }

    /// «Ремонт» идёт, срочного нет: ближайшая работа или задача впереди; ничего не составлено — график; всё сделано —
    /// проверить. Задача, забытая давно, вперёд не лезет и здесь: о таких — одной строкой в самом конце.
    private static func repair(_ facts: Facts, step: (String, String, String, AppSpot) -> NextStep, now: Date) -> NextStep {
        let today = Calendar.current.startOfDay(for: now)
        let open = facts.tasks.filter { $0.status != .done }
        let undated = open.filter { $0.dueDate == nil }
        var dated: (task: ProjectTask, due: Date)?
        for task in open {
            guard let due = task.dueDate, due >= today, due < dated?.due ?? .distantFuture else { continue }
            dated = (task, due)
        }
        let coming = facts.works.schedule.filter { $0.status == .waiting && $0.start > now }.min { $0.start < $1.start }
        if let job = coming, job.start <= dated?.due ?? .distantFuture {
            let title = job.place.isEmpty || job.kind == .event ? job.title : job.title + " · " + job.place
            return step(title, String(format: "по графику с %@".tr, day(job.start)), "График", .schedule)
        }
        if let dated { return step(dated.task.title, String(format: "срок %@".tr, day(dated.due)), "Открыть", .task(dated.task.id)) }
        if let task = undated.first(where: { $0.status == .planned }) ?? undated.first {
            return step(task.title, task.assignee, "Открыть", .task(task.id))
        }
        // Работы по графику идут и сами закончатся — показываем график, а не «всё сделано».
        if facts.path.works > 0 { return step("Отметить сделанное".tr, "в графике работ".tr, "График", .schedule) }
        if !open.isEmpty { return step("Отметить сделанное".tr, String(format: "просроченных задач: %lld".tr, open.count), "Задачи", .tasks) }
        if facts.path.tasks > 0 { return step("Проверить и принять работу".tr, "все задачи сделаны".tr, "Проверить", .acceptance) }
        return step("Составить график работ".tr, "соберём из сметы или впишете сами".tr, "Составить", .schedule)
    }

    /// Комната без дизайна, с которой работали последней.
    private static func roomForDesign(_ plans: [FloorPlan]) -> FloorPlan? {
        plans.filter { $0.proposals.isEmpty }.max { ($0.editedAt ?? $0.createdAt) < ($1.editedAt ?? $1.createdAt) }
    }

    /// Первая непринятая комната — в том порядке, в каком их снимали.
    private static func roomToAccept(_ facts: Facts) -> FloorPlan? {
        let accepted = Set(facts.works.acts.filter(\.acceptedByOwner).compactMap(\.roomID))
        return facts.plans.filter { !accepted.contains($0.id) }.min { $0.createdAt < $1.createdAt }
    }
}

// MARK: - Сегодня на объекте

/// Кто сегодня работает: задача «в работе» с исполнителем, иначе работа графика на сегодня. Никого — строки нет.
struct SiteToday: Equatable {
    /// Имя; пусто — по графику работа есть, а кто её делает, не записано.
    let who: String
    let what: String
    let phone: String?
    /// Отмечено «в работе», а не просто стоит в графике на сегодня.
    let started: Bool
    let open: AppSpot

    /// Русский ключ.
    var kicker: String { started ? "Сейчас на объекте" : "Сегодня по графику" }

    static func find(tasks: [ProjectTask], works: ObjectWorks, team: [ObjectTeamMember], now: Date = Date()) -> SiteToday? {
        let going = tasks.filter { $0.status == .inProgress && !$0.assignee.trimmingCharacters(in: .whitespaces).isEmpty }
            .min { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }
        if let task = going {
            return SiteToday(who: task.assignee, what: task.title, phone: phone(task, team: team), started: true, open: .task(task.id))
        }
        let today = works.schedule.filter { $0.kind == .work && $0.status != .done && $0.covers(now) }
        guard let job = today.first(where: { $0.status == .inProgress }) ?? today.first else { return nil }
        // Кто именно пришёл, график не знает: имя пишем, только когда мастер в команде один.
        let crew = team.filter { ["master", "brigade", "foreman"].contains($0.role) }
        let master = crew.count == 1 ? crew.first : nil
        return SiteToday(who: master?.name ?? "", what: job.place.isEmpty ? job.title : job.title + " · " + job.place,
                         phone: master?.phone.flatMap { $0.isEmpty ? nil : $0 }, started: job.status == .inProgress, open: .work(job.id))
    }

    /// Телефон исполнителя: из задачи, иначе из команды объекта по имени.
    private static func phone(_ task: ProjectTask, team: [ObjectTeamMember]) -> String? {
        if let phone = task.assigneePhone, !phone.isEmpty { return phone }
        let name = task.assignee.lowercased()
        let member = team.first { member in
            let known = member.name.trimmingCharacters(in: .whitespaces).lowercased()
            return !known.isEmpty && (known == name || name.contains(known))
        }
        return member?.phone.flatMap { $0.isEmpty ? nil : $0 }
    }
}
