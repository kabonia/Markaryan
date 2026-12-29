import Combine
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

    /// Место приёмки: комната, а без неё — объект целиком.
    func acceptancePlace(_ roomID: UUID?) -> AcceptancePlace {
        guard let plan = roomID.flatMap({ id in floorPlans.first { $0.id == id } }) else {
            // Комнату удалили — её акт и замечания остаются её, а не всего объекта.
            if let roomID { return AcceptancePlace(roomID: roomID, name: objectWorks.acts.first { $0.roomID == roomID }?.room ?? "Комната".tr) }
            return AcceptancePlace(roomID: nil, name: wholeTitle.tr, kind: .whole, rooms: floorPlans.map { acceptancePlace($0.id) })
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

    /// Ответ поиска дефектов по фото — в тот объект, где снимали. `photo` — снимок с номерами дефектов, `takenAt` — когда снят,
    /// `worker` — кто работал в этой комнате (`worker(at:)`).
    func addDefects(_ reading: DefectReading, photo: UIImage?, takenAt: Date?, in place: AcceptancePlace, object: UUID, worker: RemarkWorker?) -> [Remark] {
        let photoID = keepCheckPhoto(photo, takenAt: takenAt, place: place, object: object)
        var added: [Remark] = []
        updateWorks(in: object) { added = $0.record(reading, in: place, photo: photoID, worker: worker) }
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

    private func keepCheckPhoto(_ image: UIImage?, takenAt: Date? = nil, place: AcceptancePlace, object: UUID? = nil) -> UUID? {
        image.flatMap { try? addProjectPhoto($0, caption: String(format: "Приёмка: %@".tr, place.name), roomID: place.roomID, wall: nil, hidden: nil, takenAt: takenAt, object: object) }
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

    /// Два фото сравнили: true — точно исправлено, замечание закрылось само. Объект могли сменить, пока ИИ работал. nil — замечания уже нет
    /// или у него новое «стало» (`photo` — какое сравнивали).
    func judgeRemark(_ id: UUID, _ verdict: FixVerdict, photo: UUID? = nil, in object: UUID) -> Bool? {
        var closed: Bool?
        updateWorks(in: object) { book in
            book.change(id) { remark in if photo == nil || remark.afterPhoto == photo { closed = remark.judge(verdict) } }
        }
        return closed
    }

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
        return (text, photoFiles(remarks.sorted { $0.number < $1.number }.flatMap(\.photosToSend)))
    }

    /// Отчёт за день — слова и снимки: раньше уходили только слова.
    func reportMessage(_ report: DailyReport) async -> (text: String, photos: [URL]) {
        await photosReady(report.photos)
        return (ReportMessage.text(report), photoFiles(report.photos))
    }

    /// Файлы снимков объекта, без повторов; удалённый снимок пропускаем.
    func photoFiles(_ ids: [UUID]) -> [URL] {
        var seen = Set<UUID>()
        return ids.filter { seen.insert($0).inserted }.compactMap { id in projectPhotos.first { $0.id == id } }.compactMap { projectPhotoURL($0) }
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
        var next = act
        // Всё уже исправили — удерживать не за что. Предложенную сумму не меняли — с ней согласны: в подписанном акте она стоит числом.
        if !next.isSigned { next.hold = openRemarks(next).isEmpty ? nil : next.hold ?? suggestedHold(next) }
        var signed = next
        updateWorks { signed = $0.sign(next, by: signer, png: png) }
        // Подписали оба — удержание встаёт в платёж само.
        if holds(signed), let line = actPayment(signed) { holdPayment(line, by: signed) }
        return signed
    }

    /// Замечания акта, которые ещё не исправлены.
    private func openRemarks(_ act: RoomAcceptanceAct) -> [Remark] {
        let ids = Set(act.remarkIDs)
        return objectWorks.remarks.filter { ids.contains($0.id) && !$0.isClosed }
    }

    /// Платёж этому человеку: по номеру в команде, а кого там нет — по имени. В договоре имя полное, «как в паспорте», в команде — короткое.
    func pays(_ stage: PaymentStage, _ id: UUID?, _ name: String) -> Bool { stage.isFor(id, name, team: Set(projectTeam.map(\.id))) }

    /// Платёж этого акта: к которому он приложен, иначе ближайший неоплаченный этому мастеру, иначе — с неотданным остатком.
    func actPayment(_ act: RoomAcceptanceAct) -> PaymentLine? {
        let open = paymentLines.filter(\.isOpen), own = open.filter { pays($0.stage, act.executorID, act.executor) }
        return open.first { $0.stage.actIDs?.contains(act.id) == true } ?? own.first { !$0.isPaid } ?? own.first
    }

    /// Сколько предложить удержать: по открытым замечаниям акта и платежу; платежа нет — не выдумываем.
    func suggestedHold(_ act: RoomAcceptanceAct) -> Double? {
        actPayment(act).flatMap { ActHold.suggested(openRemarks(act), payment: $0.isPaid ? $0.held : $0.full) }
    }

    /// Акт удерживает: подписан обоими, и исправлять ещё есть что.
    private func holds(_ act: RoomAcceptanceAct) -> Bool { act.signedByBoth && (act.hold ?? 0) > 0 && !openRemarks(act).isEmpty }

    /// Акт — к платежу, его удержание — к удержанному по прежним актам.
    func holdPayment(_ line: PaymentLine, by act: RoomAcceptanceAct) {
        let others = paymentActs(line.stage).filter { $0.id != act.id }
        if holds(act) { setHold(line, was: others, acts: others + [act]) }
        attachAct(act.id, to: line.id)
    }

    private func setHold(_ line: PaymentLine, was: [RoomAcceptanceAct], acts: [RoomAcceptanceAct]) {
        guard line.full > 0 else { return }
        func share(_ list: [RoomAcceptanceAct]) -> Double { list.reduce(0) { $0 + ($1.hold ?? 0) } / line.full * 100 }
        let before = share(was.filter(\.signedByBoth)), after = share(acts.filter(holds))
        updatePayment(line.id) { stage in
            stage.hold = PaymentStage.following(stage.hold, was: before, acts: after)
            stage.agreedHold = stage.agreedHold.map { PaymentStage.following($0, was: before, acts: after) }
        }
    }

    /// Акт удаляют: из платежей уходят и он, и удержанное по нему. Возвращает, как вернуть. У оплаченного остаток не трогаем: его
    /// мастеру ещё должны.
    func releaseAct(_ act: RoomAcceptanceAct) -> () -> Void {
        let lines = paymentLines.filter { $0.stage.actIDs?.contains(act.id) == true }
        for line in lines {
            let acts = paymentActs(line.stage)
            if !line.isPaid, act.signedByBoth { setHold(line, was: acts, acts: acts.filter { $0.id != act.id }) }
            updatePayment(line.id) { $0.actIDs?.removeAll { $0 == act.id } }
        }
        return { [weak self] in
            guard let self else { return }
            for line in paymentLines where lines.contains(where: { $0.id == line.id }) { holdPayment(line, by: act) }
        }
    }

    /// Обновить неподписанный акт по нынешним проверкам и замечаниям — при любом входе в него.
    func refreshAct(_ id: UUID) {
        guard let act = objectWorks.acts.first(where: { $0.id == id }) else { return }
        let place = acceptancePlace(act.roomID), sources = actSources(place)
        updateWorks { $0.refreshAct(id, place: place, sources: sources) }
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

    /// До какого дня гарантия мастера — строка паспорта «Гарантия до 17 дек. 2028»: срок из подписанного договора, а без него —
    /// из выбранного предложения; счёт с приёмки объекта. nil — объект не принят или срока никто не называл: тогда строки нет.
    var warrantyUntil: Date? {
        guard let accepted = objectWorks.acceptedAt(rooms: floorPlans.map(\.id)),
              let months = objectWorks.signedWarranty ?? TenderCenter.shared.warrantyMonths(for: inObject ? activeProjectID : nil) else { return nil }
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

    /// Работы графика из сметы комнат по выбранным этапам: комнаты — как в «Смете», без дизайна у них обычная отделка. Настройки сметы
    /// объекта от этого не меняются.
    func scheduleDraft(_ stages: Set<WorkStage>) -> [WorkItem] {
        let input = scheduleInput(stages)
        return scheduleWorks(StudioEstimate.make(input.rooms, options: input.options), stages)
    }

    /// То же, но смета считается в фоне: отметки в «Что войдёт в график» не подвисают.
    func scheduleDraftLater(_ stages: Set<WorkStage>) async -> [WorkItem] {
        let input = HouseBuildBox(value: scheduleInput(stages))
        let estimate = await Task.detached(priority: .userInitiated) { HouseBuildBox(value: StudioEstimate.make(input.value.rooms, options: input.value.options)) }.value.value
        return scheduleWorks(estimate, stages)
    }

    private func scheduleInput(_ stages: Set<WorkStage>) -> (rooms: [(plan: FloorPlan, proposal: DesignProposal?)], options: StudioEstimate.Options) {
        var settings = objectPriceSettings
        settings.includeRough = stages.contains(.rough) || stages.contains(.demolition)
        settings.includeElectrics = stages.contains(.electrical)
        settings.includePlumbing = stages.contains(.plumbing)
        settings.includeLogistics = stages.contains(.logistics)
        return (quoteRooms().map { ($0.plan, $0.design) }, studioEstimateOptions(settings))
    }

    private func scheduleWorks(_ estimate: StudioEstimate, _ stages: Set<WorkStage>) -> [WorkItem] {
        // «Свои работы» из прайса идут вместе с отделкой.
        return workSchedule(estimate).stages.filter { stages.contains($0.stage) || $0.stage == .custom && stages.contains(.finish) }
            .map { WorkItem(title: $0.stage.title.tr, start: $0.start, end: $0.end, source: $0.stage.rawValue) }
    }

    /// Этапы готовой сметы — дома или по документам: когда какой, если начать в день из настроек. `chosen` — только эти названия.
    func estimateTimeline(_ chosen: Set<String>? = nil) -> MoneyTimeline? {
        guard case .saved(let id, _) = smetaEntry, let result = DocEstimateCenter.shared.chosenResult(id) else { return nil }
        let stages = result.buildStages(dayRate: masterDayRate).filter { chosen?.contains($0.title) ?? true }
        return MoneyTimeline(stages, start: max(Date(), objectPriceSettings.startDate ?? Date()))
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
        source.payments = workspace.waitingPayments
        source.jobs = workspace.tasks.map(Self.waitingJob)
        // Запросы цен без объекта показываем только у открытого: иначе они считались бы у каждого.
        source.offers = TenderCenter.shared.offers(for: workspace.id == Self.looseWorkID ? nil : workspace.id, loose: workspace.id == activeProjectID)
        source.purchase = purchase
        return WorksWaiting.items(source, now: now)
    }

    /// Подписи под плитками «Работ».
    func worksDigest(now: Date = Date()) -> WorksDigest {
        WorksDigest(works: objectWorks, rooms: roomNames, team: projectTeam.count,
                    jobs: projectTasks.map(Self.waitingJob), now: now)
    }

    private static func waitingJob(_ task: ProjectTask) -> WaitingSource.Job {
        // Срока нет, а напомнить просили — дело на день напоминания.
        let clock = task.clock ?? (task.dueDate == nil ? task.remindAt : nil)
        return WaitingSource.Job(id: task.id, title: task.title, due: task.dueDate ?? task.remindAt, done: task.status == .done,
                                 clock: clock?.formatted(date: .omitted, time: .shortened) ?? "")
    }

    // MARK: Мастера выбрали по ценам

    /// Что было в объекте до выбора мастера — для «Отменить».
    struct WinnerRecord {
        var line: ProjectBudgetItem
        /// Строка сметы до выбора; nil — её не было.
        var before: ProjectBudgetItem?
        /// Кого добавили в команду и кого убрали.
        var added: ObjectTeamMember?
        var removed: ObjectTeamMember?
    }

    /// Мастера выбрали: сумма и имя — в смету объекта, человек — в команду. Запрос цен другого объекта записываем в него, а не
    /// в открытый; объекта уже нет — nil, никуда не пишем. `old` — кого заменили: его строка и место в команде переходят к
    /// новому, если дел за ним ещё нет. В плане уже есть смета — экран сначала спрашивает
    /// `budgetQuestion(bidTransfer(id:name:sum:))` и передаёт ответ в `answer`: иначе цена мастера прибавится к смете.
    @discardableResult
    func recordWinner(_ bid: TenderBid, of tender: Tender, replacing old: TenderBid? = nil, answer: BudgetAnswer? = nil) -> WinnerRecord? {
        withinObject(of: tender) { putWinner(bid, of: tender, replacing: old, answer: answer) }
    }

    /// О чём спросить до выбора мастера: в плане объекта, для которого собирали цены, уже есть смета. nil — записываем сразу.
    func winnerQuestion(_ bid: TenderBid, of tender: Tender) -> BudgetQuestion? {
        let move = bidTransfer(id: "\(tender.id)", name: bid.name, sum: bid.total)
        return withinObject(of: tender) { budgetQuestion(move) } ?? nil
    }

    /// «Отменить» выбор: строка сметы и команда — как были. Оплаченное не трогаем.
    func undoWinner(_ record: WinnerRecord, of tender: Tender) {
        _ = withinObject(of: tender) {
            if let index = budgetItems.firstIndex(where: { $0.id == record.line.id }) {
                let paid = budgetItems[index].actual
                if var before = record.before {
                    before.actual = paid
                    budgetItems[index] = before
                } else if paid == 0 {
                    budgetItems.remove(at: index)
                }
            }
            if let added = record.added { projectTeam.removeAll { $0.id == added.id } }
            if let removed = record.removed, !projectTeam.contains(where: { $0.id == removed.id }) { projectTeam.append(removed) }
        }
    }

    private func withinObject<T>(of tender: Tender, _ change: () -> T) -> T? {
        guard let object = TenderCenter.shared.object(of: tender), object != activeProjectID else { return change() }
        return projectWorkspaces.contains { $0.id == object } ? SmetaIntentStore.within(object, store: self, change) : nil
    }

    private func putWinner(_ bid: TenderBid, of tender: Tender, replacing old: TenderBid?, answer: BudgetAnswer?) -> WinnerRecord {
        let id = "tender-\(tender.id)"
        let before = budgetItems.first { $0.id == id }
        // Имя прежнего мастера в названии меняется, а своё название статьи остаётся.
        changeMoney { $0.put(bidTransfer(id: "\(tender.id)", name: bid.name, sum: bid.total), answer: answer) }
        let line = ledger.item(id) ?? ProjectBudgetItem(id: id, title: String(format: "Мастер: %@".tr, bid.name))
        var record = WinnerRecord(line: line, before: before)
        // В команду — только объекта, из которого спрашивали цены.
        let object = TenderCenter.shared.object(of: tender)
        guard inObject, object == nil || object == activeProjectID else { return record }
        func index(_ phone: String) -> Int? {
            guard let key = PhoneRU.normalize(phone) else { return nil }
            return projectTeam.firstIndex { $0.phone.flatMap(PhoneRU.normalize) == key }
        }
        if let old, old.id != bid.id, let at = index(old.phone), isFree(projectTeam[at], of: tender) { record.removed = projectTeam.remove(at: at) }
        guard index(bid.phone) == nil else { return record }
        let firm = bid.company?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let member = ObjectTeamMember(name: bid.name, role: (firm.isEmpty ? ContactRole.master : ContactRole.brigade).rawValue,
                                      phone: PhoneRU.normalize(bid.phone) ?? bid.phone, note: String(format: "Выбран по ценам: «%@»".tr, tender.title),
                                      contactID: ContactsBook.shared.find(phone: bid.phone)?.id)
        projectTeam.append(member)
        record.added = member
        return record
    }

    /// Человека добавил сам выбор по этому запросу, и работ, замечаний и задач за ним нет — его место свободно.
    private func isFree(_ member: ObjectTeamMember, of tender: Tender) -> Bool {
        let notes = ["Выбран по ценам: «%@»", "Подрядчик по тендеру «%@»"].map { String(format: $0.tr, tender.title) }
        guard let note = member.note, notes.contains(note) else { return false }
        let own = duties(of: member)
        return own.remarks.isEmpty && own.works.isEmpty && own.tasks.isEmpty
    }

    // MARK: Итог разговора

    /// О чём договорились по телефону — задачами со своим часом: «Перезвонить» напомнит ровно в это время, «Приезд» —
    /// накануне и за час.
    func addCallTasks(_ call: PendingCall, agreed: String, visit: Date?, callBack: Date?) {
        let notes = agreed.trimmingCharacters(in: .whitespacesAndNewlines)
        var added: [ProjectTask] = []
        if let callBack {
            added.append(ProjectTask(title: CallRecap.callBackTask(call), assignee: call.name, dueDate: callBack, notes: notes,
                                     assigneePhone: call.phone).reminding(at: callBack))
        }
        if let visit {
            added.append(ProjectTask(title: CallRecap.visitTask(call), assignee: call.name, dueDate: visit, notes: notes,
                                     assigneePhone: call.phone).reminding(at: nil))
        }
        guard !added.isEmpty else { return }
        projectTasks.insert(contentsOf: added, at: 0)
    }
}

// MARK: - «Мои мастера» и объекты

/// Карточку поправили в книге — копии имени и номера в командах и задачах всех объектов едут следом, откуда бы ни правили.
@MainActor enum ContactFollower {
    private static var token: AnyCancellable?
    private static var known: [CraftContact] = []

    static func start(_ store: AppStore) {
        let book = ContactsBook.shared
        known = book.contacts
        token = book.$contacts.dropFirst().sink { [weak store] next in
            let changes = ContactChange.list(from: known, to: next)
            known = next
            guard !changes.isEmpty else { return }
            // Значение приходит чуть раньше, чем книга его запишет, — объекты правим следующим шагом.
            Task { @MainActor in store?.contactsChanged(changes) }
        }
    }
}

extension ContactsBook {
    /// Исправить названную цену. `index` — из `CraftContact.datedQuotes`.
    func setQuote(_ quote: CraftQuote, at index: Int, of id: UUID) {
        guard var card = contact(id), card.setQuote(quote, at: index) else { return }
        upsert(card)
    }

    /// Удалить названную цену; возвращает её — для «Отменить» (`restoreQuote`).
    @discardableResult
    func removeQuote(at index: Int, of id: UUID) -> CraftQuote? {
        guard var card = contact(id), let removed = card.removeQuote(at: index) else { return nil }
        upsert(card)
        return removed
    }

    func restoreQuote(_ quote: CraftQuote, at index: Int, of id: UUID) {
        guard var card = contact(id) else { return }
        card.insertQuote(quote, at: index)
        upsert(card)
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
        // Одна испорченная проверка не держит остальные (исходная запись — в копии); не прочиталось ничего — остаётся на месте.
        checks = StoreFiles.list(AcceptanceCheck.self, defaultsKey: key)
        if checks.isEmpty { return nil }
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
