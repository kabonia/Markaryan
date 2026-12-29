import Foundation
import UIKit

// MARK: - Комната в приложении: факты для следующего шага, варианты дизайна, дизайн «в работе»
// Правила — в RoomDesigns.swift, RoomSteps.swift, ApartmentSummary.swift (Tests/Room); здесь — данные объекта и файлы.

extension AppStore {
    // MARK: Что известно о комнате

    /// Дела комнаты: задачи — привязанные к ней и старые, где она названа словами; работы графика — по месту.
    struct RoomDeals {
        var tasks: [ProjectTask] = []
        var jobs: [WorkItem] = []
    }

    /// Дела всех комнат открытого объекта — за один проход по задачам и графику.
    private func dealsByRoom() -> [UUID: RoomDeals] {
        let rooms = RoomTasks.Rooms(floorPlans)
        var deals: [UUID: RoomDeals] = [:]
        for task in projectTasks {
            for id in RoomTasks.rooms(text: task.title + " " + task.notes, link: task.roomID, in: rooms) { deals[id, default: RoomDeals()].tasks.append(task) }
        }
        for job in objectWorks.schedule where job.kind == .work {
            for id in RoomTasks.rooms(of: job, in: rooms) { deals[id, default: RoomDeals()].jobs.append(job) }
        }
        return deals
    }

    func roomDeals(_ planID: UUID) -> RoomDeals { dealsByRoom()[planID] ?? RoomDeals() }

    /// Замечания, которые человек сам отметил на приёмке этой комнаты.
    func roomRemarks(_ planID: UUID) -> [Remark] { objectWorks.remarks.filter { $0.roomID == planID } }

    /// Метка на макете: замечание, задача или фото у стены.
    struct RoomMark: Identifiable {
        enum Kind { case remark(Remark), task(ProjectTask), photos(Int) }
        let id: UUID
        let kind: Kind
        let wall: Int
        let at: PlanPoint
    }

    /// Что стоит на макете у стен: незакрытые замечания, несделанные задачи и снимки. Стена неизвестна — метки на макете нет
    /// (в списках всё это есть): в случайный угол не ставим.
    func roomMarks(_ plan: FloorPlan) -> [RoomMark] {
        let walls = RoomWalls.list(plan)
        var byWall: [Int: [(id: UUID, kind: RoomMark.Kind)]] = [:]
        let shots = projectPhotos.filter { $0.roomID == plan.id && $0.wall != nil }
        for remark in roomRemarks(plan.id) where !remark.isClosed {
            guard let wall = remark.wall ?? remark.beforePhoto.flatMap({ photo in shots.first { $0.id == photo }?.wall }) else { continue }
            byWall[wall, default: []].append((remark.id, .remark(remark)))
        }
        for task in projectTasks where task.roomID == plan.id && task.status != .done {
            if let wall = task.wall { byWall[wall, default: []].append((task.id, .task(task))) }
        }
        for (wall, photos) in Dictionary(grouping: shots, by: { $0.wall ?? 0 }) {
            if let first = photos.first { byWall[wall, default: []].append((first.id, .photos(photos.count))) }
        }
        return byWall.filter { walls.indices.contains($0.key) }.sorted { $0.key < $1.key }.flatMap { wall, marks in
            zip(marks, walls[wall].pins(marks.count)).map { RoomMark(id: $0.id, kind: $0.kind, wall: wall, at: $1) }
        }
    }

    /// Стены пронумеровались заново — метки замечаний и задач едут за ними.
    fileprivate func renumberMarks(_ room: UUID, _ walls: [Int: Int]) {
        if projectTasks.contains(where: { $0.roomID == room && $0.wall != nil }) {
            projectTasks = projectTasks.map { task in
                var kept = task
                if task.roomID == room { kept.wall = task.wall.flatMap { walls[$0] } }
                return kept
            }
        }
        guard objectWorks.remarks.contains(where: { $0.roomID == room && $0.wall != nil }) else { return }
        updateWorks { book in
            for index in book.remarks.indices where book.remarks[index].roomID == room {
                book.remarks[index].wall = book.remarks[index].wall.flatMap { walls[$0] }
                // Стены больше нет — и точки на ней тоже.
                if book.remarks[index].wall == nil { book.remarks[index].spot = nil }
            }
        }
    }

    /// Акт, с которым сейчас работают в этой комнате: пустой черновик, который приложение завело само, и «Не принято», по
    /// которому всё исправили, — это ещё не акт.
    func roomAct(_ planID: UUID) -> RoomAcceptanceAct? { roomAcceptance(planID).act }

    /// Снимки этой комнаты, новые первыми.
    func roomPhotos(_ planID: UUID) -> [ProjectPhoto] {
        projectPhotos.filter { $0.roomID == planID }.sorted { $0.createdAt > $1.createdAt }
    }

    /// Факты о комнате открытого объекта — по ним `RoomStep.next` и `RoomButton.on` решают, что дальше.
    /// `shots` — сколько ракурсов у комнаты (`RoomRenderJobs.shots`): от них цена рендеров.
    func roomFacts(_ plan: FloorPlan, shots: Int = 4) -> RoomFacts {
        var facts = roomFacts(plan, deals: roomDeals(plan.id), estimated: hasEstimate, draws: canDraw)
        facts.renders = roomRenders(plan)
        facts.shots = shots
        return facts
    }

    /// Смета объекта посчитана — то же правило, что у этапа «Смета» на «Доме».
    private var hasEstimate: Bool { MaketPath.active(self).isDone(.smeta) }
    /// Без сервера ищет ключ в связке ключей — это небыстро: спрашиваем один раз на все комнаты.
    private var canDraw: Bool { usesAIServer || photorealAvailable }

    /// Всё, от чего зависит следующий шаг. Рендеры на него не влияют, а их файлы ищут на диске — для плиток всех комнат не нужно.
    private func roomFacts(_ plan: FloorPlan, deals: RoomDeals, estimated: Bool, draws: Bool) -> RoomFacts {
        var facts = RoomFacts()
        let design = plan.chosenProposal
        facts.variants = plan.proposals.count
        facts.hasFurniture = design?.furniture.isEmpty == false
        facts.designing = RoomDesignJobs.shared.isRunning(plan.id)
        facts.rendering = design.map { RoomRenderJobs.shared.isRunning($0.id) } ?? false
        facts.canRender = draws
        facts.hasEstimate = estimated
        facts.tasks = deals.tasks.count + deals.jobs.count
        facts.tasksStarted = deals.tasks.filter { $0.status != .planned }.count + deals.jobs.filter { $0.status != .waiting }.count
        facts.tasksDone = deals.tasks.filter { $0.status == .done }.count + deals.jobs.filter { $0.status == .done }.count
        let remarks = roomRemarks(plan.id)
        facts.remarks = remarks.count
        facts.remarksOpen = remarks.filter { !$0.isClosed }.count
        facts.remarksToSend = remarks.filter(\.needsSending).count
        facts.remarksToCheck = remarks.filter(\.awaitsCheck).count
        facts.skipsDesign = objectWorks.stages.contains { $0.stage == .design }
        facts.skipsEstimate = objectWorks.stages.contains { $0.stage == .estimate }
        let acceptance = roomAcceptance(plan.id)
        if acceptance.state == .accepted || acceptance.act?.acceptsRoom == true {
            // Хозяин принял: подпись мастера может прийти позже, о ней напомнит «Ждут вас».
            facts.act = .signed
        } else {
            // Подписал мастер — слово за хозяином. Подписанное хозяином «Не принято» — ещё не акт: дальше ведут замечания.
            facts.act = acceptance.state == .waitsOwner ? .partly : .missing
        }
        facts.photos = projectPhotos.filter { $0.roomID == plan.id }.count
        return facts
    }

    /// Какие рендеры варианта готовы (без `proposal` — выбранного): считаем только картинки, которые лежат на этом iPhone.
    func roomRenders(_ plan: FloorPlan, proposal: DesignProposal? = nil) -> RoomRenders {
        RoomRenders(plan: plan, proposal: proposal) { self.presentationFile($0, $1.file) != nil }
    }

    /// Следующий шаг комнаты — для страницы комнаты и плитки на «Доме».
    func roomStep(_ plan: FloorPlan) -> RoomStep { RoomStep.next(roomFacts(plan, deals: roomDeals(plan.id), estimated: hasEstimate, draws: canDraw)) }

    /// Шаги всех комнат открытого объекта разом (плитки «Комнаты»).
    func roomSteps() -> [UUID: RoomStep] {
        let deals = dealsByRoom(), estimated = hasEstimate, draws = canDraw
        return Dictionary(floorPlans.map { ($0.id, RoomStep.next(roomFacts($0, deals: deals[$0.id] ?? RoomDeals(), estimated: estimated, draws: draws))) },
                          uniquingKeysWith: { first, _ in first })
    }

    /// Сводка квартиры или дома: этажи, комнаты, что дальше.
    func apartmentSummary(_ apartment: Apartment) -> ApartmentSummary {
        let deals = dealsByRoom(), estimated = hasEstimate, draws = canDraw
        return ApartmentSummary(apartment) { roomFacts($0, deals: deals[$0.id] ?? RoomDeals(), estimated: estimated, draws: draws) }
    }

    /// «Вся квартира» («Весь дом», «Всё помещение»): квартира по номеру, а без номера — все комнаты открытого объекта.
    func wholeApartment(_ id: UUID? = nil) -> Apartment? {
        Apartment.whole(id, plans: floorPlans, object: activeProjectID ?? Self.looseWorkID, name: wholeTitle.tr)
    }

    /// Сборка 3D‑модели комнаты, 0…1: после «Переснять» она идёт под номером новой съёмки. nil — не собирается.
    func modelProgress(_ planID: FloorPlan.ID) -> Double? {
        let running = RoomScan3DJobs.shared.progress
        return running[planID] ?? retakes.first { $0.value.room == planID && running[$0.key] != nil }.flatMap { running[$0.key] }
    }

    // MARK: Картинки

    /// Картинка варианта дизайна: первый рендер, а если ИИ рисовал неточно — точный вид из 3D. nil — рендеров ещё нет.
    func designPicture(_ proposal: DesignProposal) -> URL? {
        guard let saved = proposal.presentation else { return nil }
        let ordered = saved.pictures.filter { !$0.isExact } + saved.pictures.filter(\.isExact)
        return ordered.lazy.compactMap { self.presentationFile(saved, $0.file) }.first
    }

    /// Какой комната станет — для крупной карточки, плитки и «Как станет»: картинка выбранного варианта, без неё —
    /// последняя примерка отделки. nil — показываем макет.
    func roomPicture(_ plan: FloorPlan) -> URL? {
        if let url = plan.chosenProposal.flatMap({ designPicture($0) }) { return url }
        return UserDataPaths.roomPicture(plan.id)
    }

    // MARK: Варианты дизайна

    /// Лист стиля: «Как в гостиной» — другие комнаты с дизайном, и вкусы, которые помнит помощник (их можно снять). Выключено
    /// «Запоминать, что вам нравится» — пусто. Дописать в пожелания — `DesignTastes.wishes`.
    func designHints(_ planID: FloorPlan.ID?) -> (examples: [RoomExample], tastes: [String]) {
        let memory = AssistantMemory.shared
        guard memory.learns else { return ([], []) }
        return (RoomExample.list(for: planID, in: floorPlans), DesignTastes.pick(memory.memory.facts.map(\.text)))
    }

    /// Выбрать вариант дизайна комнаты: с этого момента его берут прогулка, 360°, ролик, студия, чертежи и смета. Из студии —
    /// тоже отсюда: `savePlan` порядок вариантов не меняет.
    @discardableResult
    func chooseDesign(_ proposalID: UUID, planID: FloorPlan.ID) -> Bool {
        guard var plan = planInAnyObject(planID), plan.chooseProposal(proposalID) else { return false }
        updatePlanInAnyObject(plan)
        return true
    }

    /// Удалить вариант дизайна вместе с его картинками и прогулками; оплаченное — в «Оплаченные», как при удалении
    /// комнаты. Спросить человека — дело экрана. false — такого варианта нет.
    @discardableResult
    func deleteDesign(_ proposalID: UUID, planID: FloorPlan.ID) -> Bool {
        guard let before = planInAnyObject(planID) else { return false }
        var plan = before
        guard let removed = plan.removeProposal(proposalID) else { return false }
        RoomRenderJobs.shared.stop(proposalID)
        updatePlanInAnyObject(plan)
        let index = before.proposals.firstIndex { $0.id == proposalID } ?? 0
        DataDeletionCenter.purge(design: removed, before: before, after: plan, projectName: objectName(activeProjectID)) { [self] in
            // Комнату за эти секунды могли поправить: возвращаем только вариант.
            guard var now = planInAnyObject(planID) else { return }
            now.proposals.putBack(removed, at: index)
            updatePlanInAnyObject(now)
        }
        return true
    }

    /// «Вернуть комнату» из «Оплаченных»: комната с этим вариантом — в объект `object` (без него — в открытый) под прежним
    /// номером, поэтому оставшиеся фото, задачи и замечания снова её. Комната ещё есть — в неё возвращается только вариант.
    /// Его рендеры и презентация — тоже на месте. nil — в архиве не дизайн (`DesignArchive.isDesign`) или объекта нет.
    @discardableResult
    func returnDesign(_ item: PaidArchiveItem, to object: UUID? = nil) -> FloorPlan.ID? {
        guard var room = DesignArchive.room(item), var design = room.proposals.last, let target = object ?? activeProjectID,
              var workspace = workspaceSnapshot(target) else { return nil }
        let id = design.id.uuidString
        func back(_ kind: UserDataKind) -> Bool {
            guard let name = kind.archiveKind(key: id), let ref = kind.archiveRef(key: id), let folder = UserDataPaths.paths(kind, key: id).first else { return false }
            return PaidArchive.giveBack(kind: name, ref: ref, to: folder)
        }
        if design.presentation != nil, !back(.presentation) { design.presentation = nil }
        _ = back(.studioRender)
        // Комната лежит в «Удалённом» — туда не возвращаем: в выбранном объекте она станет новой.
        if projectWorkspaces.contains(where: { isRemoved($0.id) && $0.floorPlans.contains { $0.id == room.id } }) { room.id = UUID() }
        if !addDesign(design, planID: room.id) {
            let before = workspace
            room.proposals = [design]
            workspace.floorPlans.append(room)
            workspace.recordChanges(from: before, plansChanged: true)
            replaceWorkspace(workspace, own: true)
        }
        PaidArchive.delete(item.id)
        DataDeletionCenter.announce()
        return room.id
    }

    /// «Переименовать»: название и, если выбрали, тип комнаты — одной правкой.
    func renameRoom(_ planID: FloorPlan.ID, to name: String, kind: RoomKind? = nil) {
        guard let plan = planInAnyObject(planID) else { return }
        updatePlanInAnyObject(plan.renamed(name, kind: kind))
    }

    /// Тип комнаты из 3D‑студии: название и тип у всех вариантов дизайна.
    func setRoomKind(_ kind: RoomKind, planID: FloorPlan.ID) {
        guard let plan = planInAnyObject(planID) else { return }
        updatePlanInAnyObject(plan.retyped(kind, among: floorPlans))
    }

    // MARK: Переснять

    /// «Переснять»: съёмка `scan`, которую камера сохранила новой комнатой, даёт размеры комнате `room`; второй комнаты не
    /// остаётся, фото новой съёмки переходят к прежней. Модель и детали новой съёмки, которые ещё готовятся, лягут в комнату
    /// сами (`retakes`). Старая 3D‑модель удаляется, когда «Отменить» уже не нажать. false — одной из комнат уже нет.
    @discardableResult
    func retakeRoom(_ room: FloorPlan.ID, with scan: FloorPlan.ID) -> Bool {
        guard room != scan, let before = floorPlans.first(where: { $0.id == room }), let fresh = floorPlans.first(where: { $0.id == scan }) else { return false }
        var link = RoomRetake(fresh, over: before)
        link.photoWalls = Dictionary(projectPhotos.compactMap { photo in photo.roomID == room ? photo.wall.map { (photo.id, $0) } : nil }, uniquingKeysWith: { $1 })
        let after = link.applied(to: before)
        // Пересняли второй раз: дописывать прежнюю съёмку больше некуда.
        retakes = retakes.filter { $0.value.room != room }
        retakes[scan] = link
        floorPlans = floorPlans.compactMap { $0.id == scan ? nil : ($0.id == room ? after : $0) }
        let walls = RoomWalls.renumbering(from: before, to: after)
        if projectPhotos.contains(where: { $0.roomID == scan || ($0.roomID == room && $0.wall != nil) }) {
            projectPhotos = projectPhotos.map { photo in
                var kept = photo
                if photo.roomID == scan {
                    kept.roomID = room
                    kept.wall = nil
                } else if photo.roomID == room {
                    kept.wall = photo.wall.flatMap { walls[$0] }
                }
                return kept
            }
        }
        renumberMarks(room, walls)
        MaketMeasureLog.set(MaketMeasureLog.method(fresh), for: room)
        let name = objectName(activeProjectID)
        AfterUndo { [weak self] in DataDeletionCenter.purgeScan(of: before, keeping: self?.planInAnyObject(room), projectName: name) }
        return true
    }

    /// «Отменить» сразу после «Переснять»: прежние размеры, 3D‑модель, буквы стен у фото и обмер. Дизайн и рендеры, которые
    /// пришли за эти секунды, остаются. false — отменять нечего.
    @discardableResult
    func undoRetake(_ room: FloorPlan.ID) -> Bool {
        guard let (scan, link) = retakes.first(where: { $0.value.room == room }), let now = planInAnyObject(room) else { return false }
        retakes[scan] = nil
        var plan = link.before.keepingArrived(in: now, arrived: Set(now.proposals.map(\.id)))
        // Уходили из приложения — старой модели уже нет.
        if let file = plan.modelFilename, !UserDataPaths.exists(.roomScan, key: file) { plan.modelFilename = nil }
        if let folder = plan.scan3D?.folder, !UserDataPaths.exists(.roomScan, key: folder) { plan.scan3D = nil }
        plan.editedAt = Date()
        updatePlanInAnyObject(plan)
        renumberMarks(room, RoomWalls.renumbering(from: now, to: plan))
        if !link.photoWalls.isEmpty {
            projectPhotos = projectPhotos.map { photo in
                var kept = photo
                if let wall = link.photoWalls[photo.id], photo.roomID == room { kept.wall = wall }
                return kept
            }
        }
        DataDeletionCenter.purgeScan(of: now, keeping: plan, projectName: objectName(activeProjectID))
        return true
    }
}

/// Дело, которое ждёт, пока на экране ещё может быть «Отменить»: полминуты или до ухода из приложения.
@MainActor private final class AfterUndo {
    private var run: (() -> Void)?
    private var observer: NSObjectProtocol?

    @discardableResult
    init(_ run: @escaping () -> Void) {
        self.run = run
        observer = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in self.fire() }
        }
        Task {
            try? await Task.sleep(for: .seconds(30))
            fire()
        }
    }

    private func fire() {
        guard let run else { return }
        self.run = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        run()
    }
}

/// «1 вариант», «2 варианта», «5 вариантов» — на языке приложения.
enum DesignText {
    static func variants(_ count: Int) -> String {
        if AppLanguage.isRussian { return "\(count) " + ShoppingText.plural(count, "вариант", "варианта", "вариантов") }
        return count == 1 ? "1 вариант".tr : String(format: "%lld вариантов".tr, count)
    }
}

// MARK: - Дизайн, который сейчас делает ИИ

/// Дизайн комнаты «в работе» — в приложении, а не на экране: ушли со страницы и вернулись — видно ход, а не кнопку с
/// ценой, второй раз не заплатят. Готовый вариант ложится в свою комнату, даже если открыт другой объект.
@MainActor final class RoomDesignJobs: ObservableObject {
    static let shared = RoomDesignJobs()

    struct Request: Equatable {
        var style: String
        var purpose: String
        var wishes: String
        /// Правка словами, как её написал человек: не вышло — вернуть в поле.
        var correction: String? = nil

        /// «Поправить словами»: стиль и назначение — как у варианта, плюс то, о чём попросил человек. Получится новый
        /// вариант, прежний остаётся.
        static func edit(_ proposal: DesignProposal, _ text: String) -> Request {
            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return Request(style: proposal.style.isEmpty ? "Современный" : proposal.style, purpose: proposal.roomPurpose,
                           wishes: "Возьми за основу текущую концепцию «\(proposal.title)»: \(proposal.summary). Внеси правки клиента: \(clean)", correction: clean)
        }
    }

    struct Job: Equatable {
        let request: Request
        let startedAt: Date
        /// Собирает сам iPhone — простой вариант, бесплатно.
        var simple = false
        /// Почему не вышло и вернулись ли кредиты; nil — ещё делается.
        var failure: String?
        /// Запуск с ценой кнопки. Связь оборвалась — «Сделать ещё раз» идёт им же: готовый ответ сервер отдаёт без второй оплаты.
        var launch: AILaunch?
        /// Не хватило кредитов: вместо «Сделать ещё раз» — «Пополнить».
        var needsCredits = false
        var isRunning: Bool { failure == nil }
        /// Вторая кнопка рядом с ошибкой — «Простой вариант · бесплатно» (`startSimple`). Правку словами без ИИ не сделать.
        var offersSimple: Bool { failure != nil && !simple && request.correction == nil }
    }

    @Published private(set) var jobs: [UUID: Job] = [:]

    /// Сколько обычно ждать, с.
    static let expected: TimeInterval = 60

    func job(_ planID: UUID) -> Job? { jobs[planID] }
    func isRunning(_ planID: UUID) -> Bool { jobs[planID]?.isRunning == true }
    /// Ошибку прочитали или запускают снова.
    func clear(_ planID: UUID) { if !isRunning(planID) { jobs[planID] = nil } }

    /// 3D‑студия делает дизайн сама — он сразу встаёт в сцену, — но комната об этом знает: на её странице идёт та же работа, и
    /// второго платного запроса по ней нет. false — эту комнату уже делают.
    func claim(_ request: Request, planID: UUID) -> Bool {
        guard !isRunning(planID) else { return false }
        jobs[planID] = Job(request: request, startedAt: Date())
        return true
    }

    /// Студия закончила. `failure` — не вышло, а студию уже закрыли: причина и «Сделать ещё раз» ждут на странице комнаты.
    func release(_ planID: UUID, failure: Error? = nil) {
        guard let failure else { jobs[planID] = nil; return }
        jobs[planID]?.needsCredits = (failure as? ClaudeError)?.needsTopUp == true
        jobs[planID]?.failure = failure.localizedDescription
    }

    /// ИИ сейчас не ответит: нет связи или он не подключён. Тогда до нажатия на кнопке — не цена, а «Простой вариант ·
    /// бесплатно», и запускает она `startSimple`.
    static func onlySimple(_ store: AppStore) -> Bool { store.claudeClient == nil || !MaketNetwork.shared.online }

    /// «Простой вариант · бесплатно»: мебель по правилам ставит сам iPhone — без ИИ, связи и кредитов. false — эту комнату
    /// уже делают.
    @discardableResult
    func startSimple(_ request: Request, plan: FloorPlan, store: AppStore) -> Bool {
        guard !isRunning(plan.id) else { return false }
        jobs[plan.id] = Job(request: request, startedAt: Date(), simple: true)
        Task {
            await Task.yield()
            guard let result = OfflineDesigner.propose(plan: plan, style: request.style, purpose: request.purpose, wishes: request.wishes) else {
                jobs[plan.id]?.failure = "Не удалось расставить предметы в этом помещении. Проверьте скан.".tr
                return
            }
            jobs[plan.id] = nil
            if store.addDesign(result, planID: plan.id) {
                store.track("design_offline")
                store.registerMeaningfulAction()
            }
        }
        return true
    }

    /// Запустить ИИ. `image` — план с номерами стен для него, `open` — как вернуться к комнате с плашки задач. Не вышло —
    /// причина и возврат кредитов остаются в `Job.failure`: простой вариант сам, без спроса, на место дизайна не встаёт.
    /// false — эту комнату уже делают: второго запроса и второй оплаты нет.
    @discardableResult
    func start(_ request: Request, plan: FloorPlan, image: UIImage?, store: AppStore, open: (@MainActor () -> Void)? = nil) -> Bool {
        guard !isRunning(plan.id), !ExampleHouse.shared.stops(.roomDesign) else { return false }
        let before = jobs[plan.id].flatMap { $0.request == request ? $0.launch : nil }
        let place = AIPlace(title: plan.name, planID: plan.id, objectID: store.activeProjectID)
        let launch = before ?? AILaunch(.roomDesign, price: BillingCenter.shared.price(.roomDesign), place: place)
        jobs[plan.id] = Job(request: request, startedAt: Date())
        let task = "roomdesign-" + plan.id.uuidString, action = "Дизайн комнаты"
        let again: @MainActor () -> Void = { [weak self] in _ = self?.start(request, plan: plan, image: image, store: store, open: open) }
        LiveProgress.shared.start(task, kind: "render", title: action.tr, symbol: "wand.and.stars", stage: "ИИ подбирает мебель и отделку…".tr,
                                  place: plan.name.tr, expected: Self.expected, open: open, retry: again)
        Task {
            do {
                let result = try await launch.run {
                    try await store.generateDesign(for: plan, planImage: image, style: request.style, purpose: request.purpose,
                                                   wishes: request.wishes, allowOffline: false)
                }
                jobs[plan.id] = nil
                guard store.addDesign(result, planID: plan.id) else {
                    LiveProgress.shared.finish(task, stage: "Комнату удалили — дизайн не применён".tr, failed: true)
                    return
                }
                LiveProgress.shared.finish(task, stage: "Дизайн готов".tr, action: "Открыть".tr)
            } catch {
                // Остановили или не дали согласия отправить данные ИИ — это не «дизайн не получился».
                if error is CancellationError || error is AIConsentDeclined {
                    jobs[plan.id] = nil
                    LiveProgress.shared.cancel(task)
                    if error is AIConsentDeclined { HelperCenter.shared.failed(error, action: action, task: task, retry: again) }
                    return
                }
                jobs[plan.id]?.launch = error is URLError ? launch : nil
                jobs[plan.id]?.needsCredits = (error as? ClaudeError)?.needsTopUp == true
                jobs[plan.id]?.failure = error.localizedDescription
                LiveProgress.shared.finish(task, stage: "Дизайн не получился".tr, failed: true)
                HelperCenter.shared.failed(error, action: action, task: task, retry: again)
            }
        }
        return true
    }
}

// MARK: - Файлы вариантов

extension DataDeletionCenter {
    /// Оплаченные варианты — в «Оплаченные», до того как их картинки переедут туда же: обложка копируется сразу. Возвращает
    /// номера в архиве: удаление отменили — `PaidArchive.delete` для каждого.
    @discardableResult
    static func keepDesigns(_ designs: [DesignProposal], of plan: FloorPlan, projectName: String?) -> [String] {
        designs.compactMap { DesignArchive.keep($0, of: plan, cover: cover($0), projectName: projectName)?.id }
    }

    /// Картинка для обложки: рендер варианта, а без него — последний рендер студии.
    private static func cover(_ design: DesignProposal) -> URL? {
        func first(_ kind: UserDataKind, _ order: (URL, URL) -> Bool) -> URL? {
            UserDataPaths.paidFiles(kind, key: design.id.uuidString).filter { $0.pathExtension == "jpg" }.sorted(by: order).first
        }
        return first(.presentation) { UserDataPaths.natural($0.lastPathComponent, $1.lastPathComponent) }
            ?? first(.studioRender) { UserDataPaths.natural($1.lastPathComponent, $0.lastPathComponent) }
    }

    /// Файлы удалённого варианта: рендеры студии, презентация, прогулка и 360° по комнате с ним. Ключи, которые нужны
    /// оставшимся вариантам (копия с той же мебелью), не трогаем.
    /// Файлы ждут в корзине отмены: «Отменить» вернёт их вместе с вариантом (`undo`).
    static func purge(design: DesignProposal, before: FloorPlan, after: FloorPlan, projectName: String?, undo: @escaping () -> Void) {
        let kept = keepDesigns([design], of: before, projectName: projectName)
        let title = before.name
        var targets = [DeletionTarget(kind: .studioRender, key: design.id.uuidString, title: "Рендеры · " + title),
                       DeletionTarget(kind: .presentation, key: design.id.uuidString, title: "Презентация · " + title),
                       DeletionTarget(kind: .marketEstimate, key: design.id.uuidString, title: "Цена этого дизайна · " + title)]
        targets += walkTargets(before, variants: [design.id], keeping: after)
        let files = targets.filter(\.exists).map { UndoTrash.put($0, projectName: projectName) }
        UndoCenter.shared.deleted("Вариант удалён".tr, files: files, gone: { remove(targets, projectName: projectName) }, undo: {
            undo()
            kept.forEach { PaidArchive.delete($0) }
        })
    }

    /// Комнату пересняли: файлы прежней съёмки, которые новой не нужны.
    static func purgeScan(of before: FloorPlan, keeping after: FloorPlan?, projectName: String?) {
        let kept = Set([after?.modelFilename, after?.scan3D?.folder].compactMap { $0 })
        remove(scanTargets(before).filter { !kept.contains($0.key) }, projectName: projectName)
    }

    /// Файлы съёмки: чертёж и 3D‑модель.
    static func scanTargets(_ scan: FloorPlan) -> [DeletionTarget] {
        var targets: [DeletionTarget] = []
        if let file = scan.modelFilename { targets.append(DeletionTarget(kind: .roomScan, key: file, title: scan.name)) }
        if let folder = scan.scan3D?.folder { targets.append(DeletionTarget(kind: .roomScan, key: folder, title: "3D‑модель · " + scan.name)) }
        return targets
    }

    /// Удаляют комнату: прогулки и 360°, снятые, когда был выбран другой её вариант (выбранного — в `purge(plan:)`).
    static func otherWalkTargets(_ plan: FloorPlan) -> [DeletionTarget] {
        var chosen = plan
        chosen.proposals = Array(plan.proposals.suffix(1))
        return walkTargets(plan, variants: plan.proposals.dropLast().map(\.id), keeping: chosen)
    }

    /// Прогулка и 360° комнаты, как их строит приложение при каждом из этих вариантов, — кроме нужных комнате `kept`.
    private static func walkTargets(_ plan: FloorPlan, variants: [UUID], keeping kept: FloorPlan) -> [DeletionTarget] {
        guard !variants.isEmpty else { return [] }
        var walks = Set<String>(), live = Set<String>()
        for id in variants {
            let keys = derivedKeys([plan.choosing(id)])
            walks.formUnion(keys.walks)
            live.formUnion(keys.live360)
        }
        for id in kept.proposals.map(\.id) {
            let keys = derivedKeys([plan.choosing(id)])
            walks.subtract(keys.walks)
            live.subtract(keys.live360)
        }
        return walks.sorted().map { DeletionTarget(kind: .walk, key: $0, title: "Прогулка · " + plan.name) }
            + live.sorted().map { DeletionTarget(kind: .live360, key: $0, title: "Рендер 360° · " + plan.name) }
    }

    private static func remove(_ targets: [DeletionTarget], projectName: String?) {
        let existing = targets.filter(\.exists)
        guard !existing.isEmpty else { return }
        Task.detached(priority: .userInitiated) {
            DataDeletion.execute(existing, projectName: projectName)
            await MainActor.run { announce() }
        }
    }
}
