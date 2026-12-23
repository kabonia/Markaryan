import Foundation
import UIKit

// MARK: - «Работы» открытого объекта: приёмка, замечания, акты, этапы, график и «Ждёт вас»
//
// Правила — в чистых файлах (RoomAcceptance, RemarkFlow, WorksPlan, ObjectStages, WorksWaiting) с тестами; здесь только
// данные открытого объекта, фото и сохранение. Экраны зовут эти функции и не правят книгу работ сами.

extension AppStore {
    // MARK: Где принимаем

    /// Комнаты объекта: id → название на языке интерфейса.
    var roomNames: [UUID: String] { Dictionary(floorPlans.map { ($0.id, $0.name.tr) }, uniquingKeysWith: { first, _ in first }) }

    /// Объект целиком — его словом (русский ключ): «Вся квартира», «Весь дом», «Всё помещение».
    private var wholeName: String {
        switch objectKind {
        case .apartment: return "Вся квартира"
        case .house: return "Весь дом"
        case .premises: return "Всё помещение"
        }
    }

    /// Место приёмки: комната, а без неё — объект целиком.
    func acceptancePlace(_ roomID: UUID?) -> AcceptancePlace {
        guard let plan = roomID.flatMap({ id in floorPlans.first { $0.id == id } }) else {
            // Комнату удалили — её акт и замечания остаются её, а не всего объекта.
            if let roomID { return AcceptancePlace(roomID: roomID, name: objectWorks.acts.first { $0.roomID == roomID }?.room ?? "Комната".tr) }
            return AcceptancePlace(roomID: nil, name: wholeName.tr, kind: .whole, rooms: floorPlans.map { acceptancePlace($0.id) })
        }
        let kind: AcceptancePlace.Kind
        switch RoomKind.detect(plan: plan, proposal: plan.proposals.last) {
        case .bathroom: kind = .wet
        case .kitchen, .cafe: kind = .kitchen
        // Кухня‑гостиная и студия: вода и вытяжка там тоже есть.
        case .living: kind = RoomKind.kitchenAllowed(.living, text: plan.name) ? .kitchen : .room
        default: kind = .room
        }
        return AcceptancePlace(roomID: plan.id, name: plan.name.tr, kind: kind, windows: !plan.windows.isEmpty)
    }

    /// Комната, названная словами («Кухня»): из старых экранов и голосом. Не нашли — объект целиком.
    func acceptancePlace(named text: String) -> AcceptancePlace {
        let id = ObjectWorks.room(named: text, in: roomNames) ?? ObjectWorks.room(named: text, in: Dictionary(floorPlans.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }))
        return acceptancePlace(id)
    }

    /// Места приёмки по порядку: комнаты, затем объект целиком.
    var acceptancePlaces: [AcceptancePlace] {
        floorPlans.sorted { $0.createdAt < $1.createdAt }.map { acceptancePlace($0.id) } + [acceptancePlace(nil)]
    }

    /// Какую комнату открыть с плитки «Приёмка» — ту, где пора (`RoomAcceptance.first`). Объект целиком — когда комнат нет
    /// или его акт уже начат.
    var acceptanceToOpen: AcceptancePlace {
        let names = roomNames
        let today = objectWorks.events(on: Date()).filter { WorksWaiting.isAcceptance($0.title) }.map { acceptancePlace(WorksWaiting.roomID($0, rooms: names)).id }
        let list = acceptancePlaces.map { roomAcceptance($0.roomID) }.filter { $0.place.roomID != nil || $0.act != nil }
        return RoomAcceptance.first(list, planned: Set(today)) ?? acceptancePlace(nil)
    }

    /// Состояние приёмки комнаты: чек‑лист, замечания, акт (`renewed` — начали новый акт после подписанного).
    func roomAcceptance(_ roomID: UUID?, renewed: Bool = false) -> RoomAcceptance { objectWorks.acceptance(of: acceptancePlace(roomID), renewed: renewed) }

    /// Название комнаты замечания: живое, а если комнату удалили — записанное.
    func roomName(of remark: Remark) -> String { remark.roomID.flatMap { roomNames[$0] } ?? remark.room.tr }

    // MARK: Кто делает

    /// Мастера команды (не магазин и не УК).
    var masters: [ObjectTeamMember] { projectTeam.filter { ["master", "brigade", "foreman"].contains($0.role) } }

    /// Кому поручить замечание в этой комнате: кто делал там работу по графику, а если мастер в команде один — он.
    /// Нескольких не угадываем: чужое имя в акте хуже пустого места.
    func worker(at place: AcceptancePlace) -> RemarkWorker? {
        if let known = objectWorks.worker(at: place.name, rooms: Array(roomNames.values)) { return known }
        return masters.count == 1 ? masters.first.map { RemarkWorker(id: $0.id, name: $0.name) } : nil
    }

    // MARK: Проверки

    /// Проверки объекта (nil — открытого): для рейтинга подрядчика и сводки.
    func acceptanceChecks(of object: UUID?) -> [AcceptanceCheck] {
        guard let object, object != activeProjectID else { return objectWorks.checks }
        return workspaceSnapshot(object)?.works?.checks ?? []
    }

    /// Записать проверки одного снимка: фото — в объект, проблемы — сразу замечаниями этой комнаты. Возвращает замечания.
    @discardableResult
    func addChecks(_ checks: [AcceptanceCheck], photo: UIImage?, in place: AcceptancePlace) -> [Remark] {
        let photoID = keepCheckPhoto(photo, place: place), worker = self.worker(at: place)
        var added: [Remark] = []
        updateWorks { book in
            // Первая проверка снимка — сверху списка.
            for check in checks.reversed() { if let remark = book.record(check, in: place, photo: photoID, worker: worker) { added.append(remark) } }
        }
        return added.sorted { $0.number < $1.number }
    }

    /// Ответ поиска дефектов по фото. `photo` — снимок с номерами дефектов.
    @discardableResult
    func addDefects(_ reading: DefectReading, photo: UIImage?, in place: AcceptancePlace) -> [Remark] {
        let photoID = keepCheckPhoto(photo, place: place), worker = self.worker(at: place)
        var added: [Remark] = []
        updateWorks { added = $0.record(reading, in: place, photo: photoID, worker: worker) }
        return added
    }

    /// Галочка или проблема в чек‑листе; проблема — с текстом и фото из формы замечания. Мастер из формы — как выбрал
    /// человек: убрал его там — сами обратно не ставим.
    @discardableResult
    func checkPoint(_ point: AcceptancePoint, ok: Bool, in place: AcceptancePlace, draft: RemarkDraft? = nil) -> Remark? {
        let worker = draft == nil ? self.worker(at: place) : nil
        var remark: Remark?
        updateWorks { remark = $0.record(.pointCheck(point, room: place.name, ok: ok), in: place, draft: draft, worker: worker) }
        if draft?.due != nil { TaskReminders.askIfNeeded() }
        return remark
    }

    /// Снять ошибочную отметку «В порядке».
    func uncheckPoint(_ point: AcceptancePoint, in place: AcceptancePlace) { updateWorks { $0.uncheck(point, in: place) } }

    /// Скан готовой комнаты сравнили с планом: что не по плану — одним замечанием с картой отклонений (`photo`). `scan` —
    /// какой скан сравнивали (`FloorPlan.id`): вывод запомнится у него; nil — последний скан комнаты.
    @discardableResult
    func addPlanCheck(_ differences: [String], compared: Int, photo: UIImage?, in place: AcceptancePlace, scan: UUID? = nil) -> Remark? {
        let photoID = keepCheckPhoto(photo, place: place), worker = self.worker(at: place)
        var remark: Remark?
        updateWorks { book in
            remark = book.recordPlan(differences, compared: compared, in: place, photo: photoID, worker: worker)
            if let index = book.scans.firstIndex(where: { $0.roomID == place.roomID && (scan == nil || $0.plan?.id == scan) }) {
                book.scans[index].issues = differences.count
            }
        }
        return remark
    }

    /// Удалить проверку; возвращает, что вернёт «Отменить» (`restoreCheck`).
    func removeCheck(_ id: UUID) -> RemovedCheck? {
        var removed: RemovedCheck?
        updateWorks { removed = $0.removeCheck(id) }
        return removed
    }

    func restoreCheck(_ removed: RemovedCheck) { updateWorks { $0.restore(removed) } }

    /// «Осмотрел сам, замечаний нет».
    func lookedAround(_ place: AcceptancePlace) { updateWorks { $0.record(.looked(room: place.name), in: place) } }

    private func keepCheckPhoto(_ image: UIImage?, place: AcceptancePlace) -> UUID? {
        image.flatMap { try? addProjectPhoto($0, caption: String(format: "Приёмка: %@".tr, place.name), roomID: place.roomID, wall: nil, hidden: nil) }
    }

    // MARK: Замечания

    /// Заготовка для формы: комната, мастер, который там работал, и срок через три дня. `point` — пункт чек‑листа, где
    /// нажали «Есть проблема».
    func remarkDraft(in place: AcceptancePlace? = nil, point: AcceptancePoint? = nil) -> RemarkDraft {
        var draft = point.map { RemarkDraft(check: .pointCheck($0, room: place?.name ?? "", ok: false)) } ?? RemarkDraft()
        draft.roomID = place?.roomID
        draft.room = place?.roomID == nil ? "" : place?.name ?? ""
        if let worker = place.flatMap({ self.worker(at: $0) }) {
            draft.assigneeID = worker.id
            draft.assignee = worker.name
        }
        draft.due = Calendar.current.date(byAdding: .day, value: 3, to: Calendar.current.startOfDay(for: Date()))
        return draft
    }

    /// Новое замечание. Мастеру оно ещё не ушло: «у мастера» — после `remarksSent`.
    @discardableResult
    func addRemark(_ draft: RemarkDraft) -> Remark? {
        guard draft.problem == nil else { return nil }
        var draft = draft, remark: Remark?
        if draft.room.isEmpty { draft.room = draft.roomID.flatMap { roomNames[$0] } ?? "" }
        updateWorks { remark = $0.add(draft) }
        if draft.due != nil { TaskReminders.askIfNeeded() }
        return remark
    }

    func editRemark(_ id: UUID, with draft: RemarkDraft) {
        updateWorks { $0.edit(id, with: draft) }
        if draft.due != nil { TaskReminders.askIfNeeded() }
    }

    func changeRemark(_ id: UUID, _ change: (inout Remark) -> Void) { updateWorks { $0.change(id, change) } }

    /// Окно отправки сказало «отправлено».
    func remarksSent(_ ids: [UUID], to member: ObjectTeamMember? = nil) {
        updateWorks { $0.markSent(ids, to: member.map { RemarkWorker(id: $0.id, name: $0.name) }) }
    }

    /// Что отправить мастеру: текст с комнатой, местом и сроком и файлы фото. Только что снятое фото ещё пишется на диск —
    /// дожидаемся его, иначе сразу после «Сохранить и отправить» мастеру ушёл бы один текст.
    func remarkMessage(_ ids: [UUID], remind: Bool = false) async -> (text: String, photos: [URL]) {
        await photosReady(objectWorks.remarks.filter { ids.contains($0.id) }.flatMap(\.photosToSend))
        let remarks = objectWorks.remarks.filter { ids.contains($0.id) }
        let text = RemarkMessage.text(remarks, object: projectDisplayName, remind: remind, room: { roomName(of: $0) })
        var seen = Set<UUID>()
        let files = remarks.sorted { $0.number < $1.number }.flatMap(\.photosToSend).filter { seen.insert($0).inserted }
            .compactMap { id in projectPhotos.first { $0.id == id } }.compactMap { projectPhotoURL($0) }
        return (text, files)
    }

    /// Удалить замечание; возвращает, что вернёт «Отменить» (`restoreRemark`).
    func removeRemark(_ id: UUID) -> RemovedRemark? {
        var removed: RemovedRemark?
        updateWorks { removed = $0.removeRemark(id) }
        return removed
    }

    func restoreRemark(_ removed: RemovedRemark) { updateWorks { $0.restore(removed) } }

    // MARK: Акты

    /// Из чего собрать «Работы» и «Исполнителя» акта: работы графика этого места и задачи комнаты.
    func actSources(_ place: AcceptancePlace) -> ActSources {
        let book = objectWorks
        var works: [String]
        if let id = place.roomID {
            works = book.works(at: place.name, rooms: Array(roomNames.values)).map(\.title) + MaketRoomInfo.tasks(of: id, plans: floorPlans, tasks: projectTasks).map(\.title)
        } else {
            works = book.schedule.filter { $0.kind == .work }.sorted { $0.start < $1.start }.map(\.title)
        }
        let worker = self.worker(at: place)
        return ActSources(works: works, executor: worker?.name ?? "", executorID: worker?.id)
    }

    /// Акт комнаты для экрана — сохранённый и обновлённый или черновик. Открыть — ещё не создать: запись появится после
    /// правки (`keepAct`) или подписи (`signAct`).
    func act(for roomID: UUID?, renewed: Bool = false) -> RoomAcceptanceAct {
        let place = acceptancePlace(roomID)
        return objectWorks.act(for: place, sources: actSources(place), renewed: renewed)
    }

    /// Сохранить акт со словами человека (нетронутый черновик не сохраняется).
    func keepAct(_ act: RoomAcceptanceAct) { updateWorks { $0.keep(act) } }

    @discardableResult
    func signAct(_ act: RoomAcceptanceAct, by signer: ActSigner, png: Data) -> RoomAcceptanceAct {
        var signed = act
        updateWorks { signed = $0.sign(act, by: signer, png: png) }
        return signed
    }

    /// Обновить неподписанный акт по нынешним проверкам и замечаниям — при любом входе в него.
    func refreshAct(_ id: UUID) {
        guard let act = objectWorks.acts.first(where: { $0.id == id }) else { return }
        let place = acceptancePlace(act.roomID), sources = actSources(place)
        updateWorks { $0.refreshAct(id, place: place, sources: sources) }
    }

    /// Акт для прежнего экрана, который открывает его по номеру: черновик тоже записывается. Новому экрану — `act(for:)`.
    func openAct(_ roomID: UUID?) -> UUID {
        let act = self.act(for: roomID)
        updateWorks { book in
            if let index = book.acts.firstIndex(where: { $0.id == act.id }) {
                if !book.acts[index].isSigned { book.acts[index] = act }
            } else {
                book.acts.append(act)
            }
        }
        return act.id
    }

    // MARK: Этапы

    /// Путь открытого объекта из шести этапов: что видно по его данным и что отметил человек.
    var stagePath: ObjectStagePath { activeWorkspace.map { stagePath(of: $0) } ?? ObjectStagePath(facts: StageFacts()) }

    /// Путь любого объекта — для списка «Мои объекты». Только данные самого объекта: смета или расчёт другого объекта
    /// этап этому не закрывают (раньше закрывал любой расчёт в приложении). `purchase` — сколько куплено по списку
    /// покупок (`ShoppingListStore().progress`, читать в фоне); nil — списка нет, закупка по нему не идёт.
    func stagePath(of workspace: ProjectWorkspace, purchase: (bought: Int, total: Int)? = nil) -> ObjectStagePath {
        func has(_ kind: ObjectLinks.Kind) -> Bool { !ObjectLinks.shared.items(in: workspace.id, kind: kind).isEmpty }
        let book = workspace.works ?? ObjectWorks()
        let works = book.schedule.filter { $0.kind == .work }
        var facts = StageFacts()
        facts.rooms = max(workspace.floorPlans.count, has(.houseScan) ? 1 : 0)
        facts.designs = max(workspace.floorPlans.filter { !$0.proposals.isEmpty }.count, has(.picture) ? 1 : 0)
        let costs = workspace.budgetItems.filter { $0.included && $0.planned > 0 }
        // Сметы, сделанные до привязки к объектам: объект один — значит, они его.
        let loose = objects.count == 1 && objects.first?.id == workspace.id
            && DocEstimateCenter.shared.saved.contains { ObjectLinks.shared.object(of: .docEstimate, id: $0.id) == nil }
        facts.hasEstimate = !costs.isEmpty || has(.docEstimate) || loose
        facts.toBuy = purchase?.total ?? 0
        facts.bought = purchase?.bought ?? 0
        facts.costsSpent = !costs.isEmpty && costs.allSatisfy { $0.actual > 0 }
        facts.works = works.count
        facts.worksDone = works.filter { $0.status == .done }.count
        facts.tasks = workspace.tasks.count
        facts.tasksDone = workspace.tasks.filter { $0.status == .done }.count
        facts.worksStarted = book.isUnderway
        facts.accepted = book.allAccepted(rooms: workspace.floorPlans.map(\.id))
        facts.milestones = Set(workspace.milestones.filter(\.completed).map(\.id))
        return ObjectStagePath(facts: facts, marks: book.stages)
    }

    /// До какого дня гарантия мастера — строка паспорта «Гарантия до 17 дек. 2028»: срок из выбранного предложения, счёт
    /// с приёмки объекта. nil — объект не принят или срока никто не называл: тогда строки нет.
    var warrantyUntil: Date? {
        guard let accepted = objectWorks.acceptedAt(rooms: floorPlans.map(\.id)),
              let months = TenderCenter.shared.warrantyMonths(for: inObject ? activeProjectID : nil) else { return nil }
        return Calendar.current.date(byAdding: .month, value: months, to: accepted)
    }

    /// «Мы уже здесь»: всё до этого этапа — позади. Возвращает, что отметили: «Отменить» снимет эти отметки (`markStage(_, nil)`).
    @discardableResult
    func reachStage(_ stage: ObjectStage) -> [ObjectStage] {
        let marks = stagePath.marks(before: stage)
        updateWorks { book in for mark in marks { book.markStage(mark.stage, mark.state) } }
        return marks.map(\.stage)
    }

    /// «Уже сделано», «Не нужно» или nil — вернуть. Возвращают и старую веху «Плана стройки»: иначе этап остался бы пройденным.
    func markStage(_ stage: ObjectStage, _ state: StageMark.State?) {
        updateWorks { $0.markStage(stage, state) }
        if state == nil, let id = stage.milestone, let index = milestones.firstIndex(where: { $0.id == id }), milestones[index].completed {
            milestones[index].completed = false
        }
    }

    // MARK: График

    /// Кто на объекте в этот день: по «Кто делает» у работ и по задачам «в работе». Одно и то же на «Доме» и в «Работах».
    func onSite(_ day: Date = Date()) -> [OnSitePerson] {
        let team = projectTeam.map { SiteMember(id: $0.id, name: $0.name, phone: $0.phone ?? "") }
        let jobs = projectTasks.filter { $0.status == .inProgress }
            .map { SiteJob(id: $0.id, title: $0.title, worker: $0.assignee, phone: $0.assigneePhone ?? "") }
        return objectWorks.onSite(day, team: team, jobs: jobs)
    }

    /// Дела участника — карточка человека в «Команде».
    func duties(of member: ObjectTeamMember) -> (remarks: [Remark], works: [WorkItem], tasks: [ProjectTask]) {
        let own = objectWorks.duties(of: member.id, name: member.name)
        return (own.remarks, own.works, projectTasks.filter { $0.status != .done && ContractorKit.same($0.assignee, member.name) })
    }

    /// С чего начать на пустой вкладке «Работы»: сначала человек, потом график.
    enum WorksStart {
        /// «Кто делает ремонт?» — «Добавить мастера», «Найти мастера».
        case master
        /// «Составьте график работ» — «Начать».
        case schedule
    }

    /// nil — работы уже ведут.
    var worksStart: WorksStart? {
        guard objectWorks.schedule.isEmpty else { return nil }
        return masters.isEmpty && !objectWorks.isUnderway ? .master : .schedule
    }

    /// Что может войти в график из сметы — для вопроса «Что войдёт в график».
    static let scheduleStages: [WorkStage] = [.demolition, .rough, .electrical, .plumbing, .windowsDoors, .finish, .logistics]

    /// Работы графика из сметы комнат по выбранным этапам. Черновые работы, электрика и вывоз считаются и для комнат без
    /// дизайна; отделке и сантехнике дизайн нужен. Настройки сметы объекта от этого не меняются.
    func scheduleDraft(_ stages: Set<WorkStage>) -> [WorkItem] {
        var settings = objectPriceSettings
        settings.includeRough = stages.contains(.rough) || stages.contains(.demolition)
        settings.includeElectrics = stages.contains(.electrical)
        settings.includePlumbing = stages.contains(.plumbing)
        settings.includeLogistics = stages.contains(.logistics)
        let rooms: [(plan: FloorPlan, proposal: DesignProposal?)] = floorPlans.map { ($0, $0.proposals.last?.placed(in: $0)) }
        let estimate = StudioEstimate.make(rooms, options: studioEstimateOptions(settings))
        // «Свои работы» из прайса идут вместе с отделкой.
        return workSchedule(estimate).stages.filter { stages.contains($0.stage) || $0.stage == .custom && stages.contains(.finish) }
            .map { WorkItem(title: $0.stage.title.tr, start: $0.start, end: $0.end, source: $0.stage.rawValue) }
    }

    /// Собрать график из сметы: заменить свой или добавить недостающее. Возвращает, сколько работ добавилось.
    @discardableResult
    func fillSchedule(_ items: [WorkItem], _ mode: ScheduleFill) -> Int {
        var count = 0
        updateWorks { count = $0.fill(items, mode) }
        return count
    }

    /// Метка дня в полосе недели.
    func dayMark(_ day: Date) -> DayMark? {
        objectWorks.mark(on: day, payments: paymentStages.filter { paymentPaid($0) == nil }.compactMap(\.due),
                         tasks: projectTasks.filter { $0.status != .done }.compactMap(\.dueDate))
    }

    /// Задачи объекта по срокам — для экрана «Задачи».
    func taskGroups(now: Date = Date()) -> [(group: TaskGroup, items: [ProjectTask])] {
        TaskGroup.split(projectTasks, due: \.dueDate, done: { $0.status == .done }, now: now)
    }

    // MARK: Ссылка мастеру

    /// График и замечания для ссылки подрядчику и мастеру (ContractorKit): без цен.
    var kitWorks: [ContractorKit.Assigned] {
        objectWorks.schedule.sorted { $0.start < $1.start }.map { item in
            let dates = WorksWaiting.day(item.start) + (Calendar.current.isDate(item.start, inSameDayAs: item.end) ? "" : "–" + WorksWaiting.day(item.end))
            return ContractorKit.Assigned(text: item.titleWithPlace + ", " + dates, assignee: item.assignee)
        }
    }

    var kitRemarks: [ContractorKit.Assigned] {
        objectWorks.remarks.filter { !$0.isClosed }.sorted { $0.number < $1.number }
            .map { ContractorKit.Assigned(text: RemarkMessage.line($0, room: roomName(of: $0)), assignee: $0.assignee) }
    }

    /// Кому можно дать ссылку «только своё»: у кого в объекте есть задача, работа или замечание, и мастера команды.
    var kitRecipients: [String] {
        ContractorKit.recipients(projectTasks.map(\.assignee) + objectWorks.schedule.map(\.assignee) + objectWorks.remarks.map(\.assignee) + masters.map(\.name))
    }

    // MARK: Отчёты

    /// Подпись под своим отчётом: имя, а не «Вы», — в общем объекте его прочитает и второй человек.
    var ownReportAuthor: String {
        let name = (UserDefaults.standard.string(forKey: MaketUserName.key) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Хозяин".tr : name
    }

    // MARK: Ждёт вас

    /// Что ждёт человека в открытом объекте — одна функция для «Работ» и для «Дальше» на «Доме» (`isPressing`).
    /// `purchase` — напоминание о закупке: список лежит файлом, его читают в фоне.
    func waiting(now: Date = Date(), purchase: WaitingSource.Purchase? = nil) -> [WaitingItem] {
        activeWorkspace.map { waiting(in: $0, now: now, purchase: purchase) } ?? []
    }

    /// То же про любой объект — «ждут вас: 2» в «Моих объектах» (`isPressing`).
    func waiting(in workspace: ProjectWorkspace, now: Date = Date(), purchase: WaitingSource.Purchase? = nil) -> [WaitingItem] {
        var source = WaitingSource()
        source.works = workspace.works ?? ObjectWorks()
        source.rooms = Dictionary(workspace.floorPlans.map { ($0.id, $0.name.tr) }, uniquingKeysWith: { first, _ in first })
        let amounts = workspace.paymentAmounts
        source.payments = (workspace.paymentStages ?? []).enumerated().map { index, stage in
            // Оплачено — есть трата по этому платежу (как `paymentPaid` у открытого объекта).
            let paid = workspace.budgetItems.contains { $0.id == ProjectWorkspace.paymentBudgetID(stage) && $0.actual > 0 }
            return WaitingSource.Payment(id: stage.id, name: stage.payee.isEmpty ? stage.title.tr : stage.payee,
                                         amount: index < amounts.count && amounts[index] > 0 ? CalculationEngine.money(amounts[index]) : "",
                                         due: stage.due, paid: paid)
        }
        source.jobs = workspace.tasks.map { WaitingSource.Job(id: $0.id, title: $0.title, due: $0.dueDate, done: $0.status == .done) }
        // Запросы цен без объекта показываем только у открытого: иначе они считались бы у каждого.
        source.offers = TenderCenter.shared.offers(for: workspace.id == Self.looseWorkID ? nil : workspace.id, loose: workspace.id == activeProjectID)
        source.purchase = purchase
        return WorksWaiting.items(source, now: now)
    }

    /// Подписи под плитками «Работ».
    func worksDigest(now: Date = Date()) -> WorksDigest {
        WorksDigest(works: objectWorks, rooms: roomNames, team: projectTeam.count,
                    jobs: projectTasks.map { WaitingSource.Job(id: $0.id, title: $0.title, due: $0.dueDate, done: $0.status == .done) }, now: now)
    }
}

// MARK: - Проверки для экрана приёмки

/// Проверки открытого объекта. Сами данные — в объекте (`ObjectWorks.checks`), уходят в резервную копию и соавторам.
@MainActor final class AcceptanceStore: ObservableObject {
    static let shared = AcceptanceStore()
    private var store: AppStore { AppStore.main() }

    var checks: [AcceptanceCheck] { store.objectWorks.checks }

    /// Открыли экран: данные уже в объекте.
    func load(object: UUID?) { objectWillChange.send() }

    func add(_ check: AcceptanceCheck, image: UIImage?) { add([check], image: image) }

    /// Проверки одного снимка: фото — у каждой.
    func add(_ checks: [AcceptanceCheck], image: UIImage?) {
        guard let first = checks.first else { return }
        store.addChecks(checks, photo: image, in: place(first.room))
        objectWillChange.send()
    }

    /// Ответ поиска дефектов по фото.
    func add(_ reading: DefectReading, image: UIImage?, room: String) {
        store.addDefects(reading, photo: image, in: place(room))
        objectWillChange.send()
    }

    func toggleFixed(_ id: UUID) {
        guard let check = checks.first(where: { $0.id == id }) else { return }
        store.updateWorks { $0.setFixed(check: id, !check.fixed) }
        objectWillChange.send()
    }

    func remove(_ id: UUID) {
        store.updateWorks { $0.removeCheck(id) }
        objectWillChange.send()
    }

    func image(_ check: AcceptanceCheck) -> UIImage? {
        if let photo = store.projectPhotos.first(where: { $0.id == check.photoID }), let url = store.projectPhotoURL(photo) {
            return UIImage(contentsOfFile: url.path)
        }
        // Снимок прошлой версии, который не удалось перенести.
        return check.imageFile.flatMap { UIImage(contentsOfFile: LocalAcceptance.folder.appendingPathComponent($0).path) }
    }

    /// Название вписывают руками: не нашли такую комнату — оставляем слово человека, а проверку относим к объекту.
    private func place(_ room: String) -> AcceptancePlace {
        var place = store.acceptancePlace(named: room)
        let text = room.trimmingCharacters(in: .whitespacesAndNewlines)
        if place.roomID == nil, !text.isEmpty { place.name = text }
        return place
    }
}

// MARK: - Перенос из прошлых версий

/// Проверки «Приёмки» прошлых версий: список — в настройках, снимки — в папке Acceptance этого iPhone. Их не было ни в
/// резервной копии, ни у супруга, хотя поиск дефектов платный. Переносим один раз при запуске.
struct LocalAcceptance {
    static var folder: URL { UserDataPaths.base.appendingPathComponent("Acceptance", isDirectory: true) }

    let key: String
    let checks: [AcceptanceCheck]

    /// nil — переносить нечего.
    init?(object: UUID?) {
        key = "acceptance." + (object?.uuidString ?? "loose")
        guard let data = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([AcceptanceCheck].self, from: data) else { return nil }
        checks = list
    }

    /// Проверки — в «Работы» объекта, снимки — в его фото. Имя файла зависит только от проверки: если приложение закрыли
    /// на полпути, второй перенос найдёт те же файлы, а не сделает новые.
    func move(into workspace: inout ProjectWorkspace, photoFolder: URL) {
        let rooms = Dictionary(workspace.floorPlans.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let jobs = defectTasks(in: workspace)
        // Комнату вписывали словами — как в плане или как она называлась на языке интерфейса.
        func room(_ text: String) -> UUID? { ObjectWorks.room(named: text, in: rooms) ?? ObjectWorks.room(named: text, in: rooms.mapValues(\.tr)) }
        var photos: [UUID: UUID] = [:]
        for check in checks {
            guard let file = check.imageFile else { continue }
            let filename = Self.photoName(check), target = photoFolder.appendingPathComponent(filename)
            if !FileManager.default.fileExists(atPath: target.path) {
                guard (try? FileManager.default.copyItem(at: Self.folder.appendingPathComponent(file), to: target)) != nil else { continue }
            }
            photos[check.id] = check.id
            guard !workspace.projectPhotos.contains(where: { $0.id == check.id }) else { continue }
            var photo = ProjectPhoto(id: check.id, createdAt: check.date, caption: String(format: "Приёмка: %@".tr, check.room.tr), filename: filename)
            photo.roomID = room(check.room)
            workspace.projectPhotos.append(photo)
        }
        var book = workspace.works ?? ObjectWorks()
        book.adopt(checks.map { check in
            var next = check
            next.roomID = check.roomID ?? room(check.room)
            return next
        }, rooms: rooms, photos: photos, tasks: jobs.mapValues(\.task))
        workspace.works = book.isBlank ? nil : book
        // Открытая задача «Устранить: …» стала замечанием с тем же мастером и сроком — второй раз в «Задачах» она не нужна.
        let gone = Set(jobs.values.filter { !$0.task.done }.map(\.id))
        workspace.tasks.removeAll { gone.contains($0.id) }
        for id in gone { workspace.bury(ProjectWorkspace.SyncKey.task + id.uuidString) }
    }

    /// Задачи, которые прошлая версия завела кнопкой «Замечания → задачи бригаде»: проверка → её задача.
    private func defectTasks(in workspace: ProjectWorkspace) -> [UUID: (id: UUID, task: OldDefectTask)] {
        var found: [UUID: (id: UUID, task: OldDefectTask)] = [:]
        var used = Set<UUID>()
        for check in checks where check.isOpen {
            let titles = [String(format: "Устранить: %@ (%@)".tr, check.title.tr, check.room.tr), "Устранить: \(check.title) (\(check.room))"]
            guard let task = workspace.tasks.first(where: { titles.contains($0.title) && !used.contains($0.id) }) else { continue }
            used.insert(task.id)
            var old = OldDefectTask(due: task.dueDate, words: Self.ownWords(task.notes, about: check), started: task.status == .inProgress,
                                    done: task.status == .done, date: task.createdAt)
            let name = task.assignee.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { old.worker = RemarkWorker(id: workspace.team?.first { ContractorKit.same($0.name, name) }?.id, name: name) }
            found[check.id] = (task.id, old)
        }
        return found
    }

    /// Что человек дописал в заметку задачи сам: замер, пояснение и норму приложение ставило туда за него.
    private static func ownWords(_ notes: String, about check: AcceptanceCheck) -> String {
        let auto = [check.detail, check.norm.tr, AcceptanceCheck.plainNorm(check.norm).tr].flatMap { $0.components(separatedBy: "\n") }
        let measure = "Отклонение %@ · допуск %@".tr.components(separatedBy: "%@").first ?? ""
        return notes.components(separatedBy: "\n").filter { line in
            !line.trimmingCharacters(in: .whitespaces).isEmpty && !auto.contains(line) && (measure.isEmpty || !line.hasPrefix(measure))
        }.joined(separator: "\n")
    }

    /// Новые записи уже на диске — старые больше не нужны. Снимок, который не скопировался, остаётся на месте.
    func forget(photoFolder: URL) {
        UserDefaults.standard.removeObject(forKey: key)
        for check in checks {
            guard let file = check.imageFile,
                  FileManager.default.fileExists(atPath: photoFolder.appendingPathComponent(Self.photoName(check)).path) else { continue }
            try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(file))
        }
    }

    private static func photoName(_ check: AcceptanceCheck) -> String { "project-\(check.id.uuidString).jpg" }
}

extension ProjectWorkspace {
    /// Комнаты и сканы после ремонта: файлы 3D‑моделей есть у тех и других (резервная копия, удаление).
    var scannedPlans: [FloorPlan] { floorPlans + (works?.scans.compactMap(\.plan) ?? []) }

    /// Лишние комнаты «Приёмка: Гостиная» — внутрь своих комнат. true — что‑то переехало.
    mutating func adoptAfterScans() -> Bool {
        let found = RoomAfterScan.leftovers(in: floorPlans)
        guard !found.isEmpty else { return false }
        var book = works ?? ObjectWorks()
        for item in found {
            book.scans.append(RoomAfterScan(roomID: item.room, date: item.scan.createdAt, plan: item.scan))
            // Замечания, акты и фото, записанные на лишнюю комнату, — туда же: иначе остались бы без комнаты. Стены у скана
            // свои, их номера настоящей комнате не подходят.
            book.reassign(room: item.scan.id, to: item.room, name: floorPlans.first { $0.id == item.room }?.name ?? "")
            for index in projectPhotos.indices where projectPhotos[index].roomID == item.scan.id {
                projectPhotos[index].roomID = item.room
                projectPhotos[index].wall = nil
            }
            floorPlans.removeAll { $0.id == item.scan.id }
            // Иначе общий объект вернул бы эту «комнату» с сервера.
            bury(SyncKey.plan + item.scan.id.uuidString)
            roomWorks?[item.scan.id.uuidString] = nil
        }
        works = book
        return true
    }
}
