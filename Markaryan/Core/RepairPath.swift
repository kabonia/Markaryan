import Foundation

// MARK: - Путь ремонта: шесть этапов объекта
// Один расчёт на всё приложение: «Дом», «Мои объекты», «Вся квартира», «Путь ремонта», экраны этапов, архив и пример
// дома. Раньше рядом жили «33 % готово», «шаг 3 из 6» и «2 из 7» — и между собой не сходились.
// Считаем только то, что лежит в самом объекте. Процент один — на «Ремонте», и это доля сделанных работ, а не этапов.
// Без UIKit: проверяется тестами (Tests/HomePath). Живые данные приложения — в RepairPath+App.swift.

enum MaketStage: Int, CaseIterable, Identifiable, Hashable {
    case obmer, dizain, smeta, zakupka, remont, priemka

    var id: Int { rawValue }
    var number: Int { rawValue + 1 }

    /// Русский ключ.
    var title: String {
        switch self {
        case .obmer: return "Обмер"
        case .dizain: return "Дизайн"
        case .smeta: return "Смета"
        case .zakupka: return "Закупка"
        case .remont: return "Ремонт"
        case .priemka: return "Приёмка"
        }
    }

    var asset: String {
        switch self {
        case .obmer: return "i3d_tape"
        case .dizain: return "i3d_finish"
        case .smeta: return "i3d_estimate"
        case .zakupka: return "i3d_cart"
        case .remont: return "i3d_roller"
        case .priemka: return "i3d_acceptance"
        }
    }

    var symbol: String {
        switch self {
        case .obmer: return "ruler"
        case .dizain: return "sofa"
        case .smeta: return "doc.text"
        case .zakupka: return "cart"
        case .remont: return "paintroller"
        case .priemka: return "checkmark.shield"
        }
    }

    /// Ролик этапа — `shelf-<имя>`.
    var clip: String {
        switch self {
        case .obmer: return "scan"
        case .dizain: return "dphoto"
        case .smeta: return "smeta"
        case .zakupka: return "cart"
        case .remont: return "roller"
        case .priemka: return "shield"
        }
    }
}

/// Путь объекта из шести этапов — по тому, что реально лежит в объекте.
struct MaketPath: Equatable {
    /// Отметка человека на этапе: «Уже сделано» или «Этап не нужен» (ремонт без дизайна, материалы покупает мастер).
    enum Mark: String, Codable, CaseIterable { case done, notNeeded }

    /// Что объекту принадлежит вне комнат: сметы по документам, картинки, макет дома снаружи и 3D‑модели предметов (этапа
    /// они не закрывают, но объект уже не пуст: они лежат в его «Фото и файлах»).
    struct Outside: Equatable {
        var estimates = 0
        var pictures = 0
        var houses = 0
        var models = 0

        var isEmpty: Bool { estimates == 0 && pictures == 0 && houses == 0 && models == 0 }
    }

    var rooms = 0
    var area: Double = 0
    var designs = 0
    var planned: Double = 0
    var spent: Double = 0
    var itemsPlanned = 0
    var itemsBought = 0
    var tasks = 0
    var tasksDone = 0
    var milestonesDone: Set<String> = []
    /// Смета посчитана другим способом (по документам) — этап «Смета» пройден.
    var smetaElsewhere = false
    var designElsewhere = false
    /// Дом снят снаружи: обмер есть и без комнат.
    var exterior = false
    /// График объекта: работы, сколько закончено, началась ли хоть одна, доля сделанного 0…1 (по дням).
    var works = 0
    var worksDone = 0
    var worksStarted = false
    var worksShare: Double = 0
    /// Ремонт уже идёт: работа по графику начата, есть отчёт за день или подпись под актом.
    var underway = false
    /// Когда по графику кончается последняя незаконченная работа и какой самый поздний срок у открытых задач.
    var worksEnd: Date?
    var lastTaskDue: Date?
    /// Список закупки объекта: всего позиций и куплено (0 — списка нет или он ещё не прочитан).
    var purchaseTotal = 0
    var purchaseBought = 0
    /// Комнаты, где владелец подписал акт приёмки; один акт на весь объект — приняты все.
    var roomsAccepted = 0
    var wholeAccepted = false
    var marks: [MaketStage: Mark] = [:]

    init() {}

    init(plans: [FloorPlan], tasks list: [ProjectTask], milestones: [ProjectMilestone], budget: [ProjectBudgetItem],
         works book: ObjectWorks? = nil) {
        rooms = plans.count
        area = plans.reduce(0) { $0 + $1.area }
        designs = plans.filter { !$0.proposals.isEmpty }.count
        let included = budget.filter(\.included)
        planned = included.reduce(0) { $0 + $1.planned }
        spent = included.reduce(0) { $0 + $1.actual }
        itemsPlanned = included.filter { $0.planned > 0 }.count
        itemsBought = included.filter { $0.planned > 0 && $0.actual > 0 }.count
        tasks = list.count
        tasksDone = list.filter { $0.status == .done }.count
        lastTaskDue = list.filter { $0.status != .done }.compactMap(\.dueDate).max()
        milestonesDone = Set(milestones.filter(\.completed).map(\.id))
        guard let book else { return }
        let jobs = book.schedule.filter { $0.kind == .work }
        works = jobs.count
        worksDone = jobs.filter { $0.status == .done }.count
        worksStarted = jobs.contains { $0.status != .waiting }
        let signed = book.acts.contains { $0.acceptedByOwner || $0.executorSignature != nil }
        underway = worksStarted || signed || !book.reports.isEmpty
        worksShare = Self.share(jobs)
        worksEnd = jobs.filter { $0.status != .done }.map(\.end).max()
        let ids = Set(plans.map(\.id))
        let accepted = book.acts.filter(\.acceptedByOwner)
        roomsAccepted = Set(accepted.compactMap(\.roomID)).intersection(ids).count
        wholeAccepted = accepted.contains { $0.roomID == nil }
    }

    init(workspace: ProjectWorkspace) {
        self.init(plans: workspace.floorPlans, tasks: workspace.tasks, milestones: workspace.milestones,
                  budget: workspace.budgetItems, works: workspace.works)
    }

    mutating func add(_ outside: Outside) {
        smetaElsewhere = outside.estimates > 0
        designElsewhere = outside.pictures > 0
        exterior = outside.houses > 0
    }

    /// Сделано по графику, 0…1: неделя плитки весит больше, чем день уборки.
    private static func share(_ jobs: [WorkItem]) -> Double {
        let calendar = Calendar.current
        var total = 0.0, done = 0.0
        for job in jobs {
            let from = calendar.startOfDay(for: job.start), to = calendar.startOfDay(for: job.end)
            let days = Double(max(0, calendar.dateComponents([.day], from: from, to: to).day ?? 0) + 1)
            total += days
            switch job.status {
            case .done: done += days
            case .inProgress: done += days * (job.progress.isFinite ? min(max(job.progress, 0), 1) : 0)
            case .waiting: break
            }
        }
        return total > 0 ? done / total : 0
    }

    // MARK: Что пройдено

    func isDone(_ stage: MaketStage) -> Bool {
        if marks[stage] != nil { return true }
        switch stage {
        case .obmer: return rooms > 0 || exterior
        case .dizain: return designs > 0 || designElsewhere
        case .smeta: return planned > 0 || smetaElsewhere || milestonesDone.contains("estimate")
        case .zakupka:
            if milestonesDone.contains("contract") { return true }
            if purchaseTotal > 0 { return purchaseBought >= purchaseTotal }
            // Списка нет, но во всех статьях бюджета уже есть траты — закупка позади. Самих статей покупками не
            // называем: «куплено 0 из 8», когда список пуст, — неправда.
            return itemsPlanned > 0 && itemsBought >= itemsPlanned
        case .remont:
            if milestonesDone.contains("work") { return true }
            if works > 0 { return worksDone == works }
            return tasks > 0 && tasksDone == tasks && milestonesDone.contains("acceptance")
        case .priemka: return milestonesDone.contains("acceptance") || wholeAccepted || (rooms > 0 && roomsAccepted >= rooms)
        }
    }

    /// Докуда дело точно дошло, даже если прежние этапы в приложении не делали: по графику уже работают, комнату
    /// приняли, ремонт закончен. Человеку с мастерами в квартире «Снимите комнату» и «Сделать дизайн» уже не говорим.
    private var reached: MaketStage {
        if isDone(.priemka) { return .priemka }
        return isDone(.remont) || underway ? .remont : .obmer
    }

    /// Текущий этап: первый непройденный; nil — пройдены все.
    var current: MaketStage? {
        let from = reached.rawValue
        return MaketStage.allCases.first { $0.rawValue >= from && !isDone($0) }
    }

    /// Сколько этапов позади.
    var doneCount: Int { current?.rawValue ?? MaketStage.allCases.count }

    /// Этап позади, но в приложении его не делали: галочки нет, пишем «этап пропущен».
    func isSkipped(_ stage: MaketStage) -> Bool {
        marks[stage] == .notNeeded || (stage.rawValue < doneCount && !isDone(stage))
    }

    /// Доля этапа 0…1 (для полосок).
    func progress(_ stage: MaketStage) -> Double {
        if isDone(stage) { return 1 }
        switch stage {
        case .zakupka: return purchaseTotal > 0 ? Double(purchaseBought) / Double(purchaseTotal) : 0
        case .remont:
            if works > 0 { return worksShare }
            return tasks > 0 ? Double(tasksDone) / Double(tasks) : 0
        case .priemka: return rooms > 0 ? min(1, Double(roomsAccepted) / Double(rooms)) : 0
        default: return 0
        }
    }

    var isEmpty: Bool {
        rooms == 0 && tasks == 0 && planned <= 0 && spent <= 0 && milestonesDone.isEmpty
            && works == 0 && !exterior && !smetaElsewhere && !designElsewhere
    }

    // MARK: Слова (уже переведённые)

    /// Строка под названием этапа.
    func detail(_ stage: MaketStage) -> String {
        if isSkipped(stage) { return "этап пропущен".tr }
        switch stage {
        case .obmer:
            guard rooms > 0 else { return (exterior ? "Дом снят снаружи" : "Снимите комнаты камерой").tr }
            return String(format: "Комнат: %lld · %@".tr, rooms, Units.area(area, digits: 0))
        case .dizain:
            return designs > 0 ? String(format: "Дизайн готов в комнатах: %lld".tr, designs) : "Подберите стиль для комнат".tr
        case .smeta:
            return planned > 0 ? LiveHomeMoney.short(planned) : (isDone(.smeta) ? "Смета посчитана" : "Посчитайте по комнатам").tr
        case .zakupka:
            guard purchaseTotal > 0 else { return (isDone(.zakupka) ? "Материалы куплены" : "Соберём список из сметы").tr }
            return String(format: "Куплено: %lld из %lld".tr, purchaseBought, purchaseTotal)
        case .remont:
            if works > 0 { return Self.worksLine(percent(worksShare)) }
            guard tasks > 0 else { return "Задачи мастерам и фото работ".tr }
            return String(format: "задач готово: %lld из %lld".tr, tasksDone, tasks)
        case .priemka:
            if isDone(.priemka) { return "Объект принят".tr }
            guard roomsAccepted > 0 else { return "Проверка по нормам и акт".tr }
            return String(format: "Принято комнат: %lld из %lld".tr, roomsAccepted, rooms)
        }
    }

    /// «Смета · этап 3 из 6».
    var stepLine: String {
        guard let current else { return "Все этапы пройдены".tr }
        return String(format: "%@ · этап %lld из %lld".tr, current.title.tr, current.number, MaketStage.allCases.count)
    }

    static func worksLine(_ percent: Int) -> String { String(format: "работ сделано %lld %%".tr, percent) }

    /// Проценты без обмана на концах: 99,6 % — это ещё не «100 %», а начатое — уже не «0 %».
    private func percent(_ share: Double) -> Int {
        if share >= 1 { return 100 }
        return share <= 0 ? 0 : min(99, max(1, Int((share * 100).rounded())))
    }

    /// Готовность объекта по‑честному — для тёмной карточки «Дома», «Моих объектов» и макета во весь экран.
    var readiness: ObjectReadiness {
        let stage = current
        let ruler = (Double(doneCount) + (stage.map { progress($0) } ?? 0)) / Double(MaketStage.allCases.count)
        var out = ObjectReadiness(stage: stage, ruler: min(1, max(0, ruler)))
        if stage == .remont {
            // График составлен, но ещё не начат — «работ сделано 0 %» ничего не говорит, лучше показать срок.
            if works > 0 { if worksStarted { out.percent = percent(worksShare) } } else if tasks > 0 { out.tasks = (tasksDone, tasks) }
        }
        if let end = worksEnd { out.finish = .works(end) } else if works == 0, let due = lastTaskDue { out.finish = .lastTask(due) }
        // Всё принято — сроков больше нет.
        if stage == nil { out.finish = nil }
        return out
    }
}

extension RoomAcceptanceAct {
    /// Владелец расписался — комната принята (подпись мастера может прийти позже).
    var acceptedByOwner: Bool { ownerSignature != nil || ownerSignedAt != nil }
}

// MARK: - Готовность по‑честному

/// На каком объект этапе и что про него можно сказать без обмана. Процента готовности квартиры нет: два пройденных
/// этапа из шести — не «33 % ремонта». Процент появляется на «Ремонте» — это сделанные работы по графику.
struct ObjectReadiness: Equatable {
    /// Когда закончат: по графику или хотя бы по самой поздней задаче. «Сдача» — слово громче, чем то, что мы знаем.
    enum Finish: Equatable { case works(Date), lastTask(Date) }

    /// Текущий этап; nil — все пройдены.
    let stage: MaketStage?
    /// Линейка 0…1 из шести делений: пройденные этапы и доля текущего.
    let ruler: Double
    /// Сделано работ по графику, % — только на «Ремонте».
    var percent: Int?
    /// Графика нет, но есть задачи — на «Ремонте» считаем их штуками.
    var tasks: (done: Int, total: Int)?
    var finish: Finish?

    static func == (a: ObjectReadiness, b: ObjectReadiness) -> Bool {
        a.stage == b.stage && a.ruler == b.ruler && a.percent == b.percent && a.finish == b.finish
            && a.tasks?.done == b.tasks?.done && a.tasks?.total == b.tasks?.total
    }

    /// «Этап 3 из 6 · Смета».
    var title: String {
        guard let stage else { return "Все этапы пройдены".tr }
        return String(format: "Этап %lld из %lld · %@".tr, stage.number, MaketStage.allCases.count, stage.title.tr)
    }

    /// Справа от этапа: «работ сделано 40 %», «задач готово: 3 из 8» — на «Ремонте»; иначе срок или ничего.
    func note(now: Date = Date()) -> String? {
        if let percent { return MaketPath.worksLine(percent) }
        if let tasks { return String(format: "задач готово: %lld из %lld".tr, tasks.done, tasks.total) }
        return finishLine(now: now)
    }

    /// Срок прошёл, а работы или задачи не закончены.
    func isLate(now: Date = Date()) -> Bool {
        guard let finish else { return false }
        return Self.date(finish) < Calendar.current.startOfDay(for: now)
    }

    /// «работы до 14 янв.», прошло — «срок был 14 янв.»; без графика — «последняя задача 28 дек.».
    func finishLine(now: Date = Date()) -> String? {
        guard let finish else { return nil }
        let day = Self.date(finish).formatted(.dateTime.day().month(.abbreviated))
        switch finish {
        case .works: return String(format: (isLate(now: now) ? "срок был %@" : "работы до %@").tr, day)
        case .lastTask: return String(format: "последняя задача %@".tr, day)
        }
    }

    private static func date(_ finish: Finish) -> Date {
        switch finish {
        case .works(let date), .lastTask(let date): return date
        }
    }
}
