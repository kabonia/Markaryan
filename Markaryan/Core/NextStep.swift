import Foundation

// MARK: - «Дальше»: одно ближайшее дело объекта
// Одна карточка, одна кнопка. Порядок: просроченное → сегодняшнее и то, что ждёт именно вас (проверить, подписать) →
// следующий этап ремонта. Кнопка открывает само дело — эту комнату, этот платёж, — а не «экран объекта», где его ещё
// искать. Отсюда берут карточку «Дом», «Мои объекты» и «Вся квартира», чтобы везде стояло одно и то же.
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
    /// Дело этапа — какого: под ним тихая ссылка «Уже сделано или не нужно» на сам этап. У срочного — nil.
    var stage: MaketStage? = nil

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
    /// Из чего выбирается следующий этап. Срочное собирает «Ждут вас» (WorksWaiting).
    struct Facts {
        var path = MaketPath()
        var plans: [FloorPlan] = []
        var tasks: [ProjectTask] = []
        var works = ObjectWorks()
        /// Город для цен выбран: пока нет — «цены вашего города» не обещаем.
        var cityChosen = true
    }

    /// Что показать на карточке и сколько ещё срочного осталось: «ещё 3» ведёт в «Работы».
    struct Choice: Equatable {
        let step: NextStep
        let more: Int
    }

    /// Срочное уже собрано по порядку: первое — на карточку; ничего нет — следующий этап.
    static func choose(_ urgent: [NextStep], then facts: Facts, now: Date = Date()) -> Choice {
        guard let first = urgent.first else { return Choice(step: stage(facts, now: now), more: 0) }
        return Choice(step: first, more: urgent.count - 1)
    }

    // MARK: Следующий этап

    /// Срочного нет — следующий шаг текущего этапа и то, что для него открыть.
    /// `wanted` — шаг названного этапа, а не текущего: кнопка на его странице и здесь одна и та же.
    static func stage(_ facts: Facts, at wanted: MaketStage? = nil, now: Date = Date()) -> NextStep {
        let path = facts.path
        guard let stage = wanted ?? path.current else {
            return NextStep(kind: .finished, id: "stage-finished", title: "Все этапы пройдены".tr, detail: "", button: "Открыть",
                            open: .repairPath, due: nil, symbol: "checkmark.seal", clip: "shield")
        }
        func step(_ title: String, _ detail: String, _ button: String, _ open: AppSpot) -> NextStep {
            NextStep(kind: .stage, id: "stage-\(stage)", title: title, detail: detail, button: button, open: open, due: nil,
                     symbol: stage.symbol, clip: stage.clip, stage: stage)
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
            let detail = facts.cityChosen ? "работы и материалы по ценам вашего города" : "работы и материалы по комнатам"
            return step("Посчитать смету".tr, detail.tr, "Посчитать", .estimate)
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

    private static func left(_ path: MaketPath) -> String {
        String(format: "осталось позиций: %lld".tr, max(0, path.purchaseTotal - path.purchaseBought))
    }

    /// Комната без дизайна, с которой работали последней.
    private static func roomForDesign(_ plans: [FloorPlan]) -> FloorPlan? {
        plans.filter { $0.proposals.isEmpty }.max { ($0.editedAt ?? $0.createdAt) < ($1.editedAt ?? $1.createdAt) }
    }

    /// Первая непринятая комната — в том порядке, в каком их снимали.
    private static func roomToAccept(_ facts: Facts) -> FloorPlan? {
        let accepted = Set(facts.works.acts.filter(\.acceptsRoom).compactMap(\.roomID))
        return facts.plans.filter { !accepted.contains($0.id) }.min { $0.createdAt < $1.createdAt }
    }
}
