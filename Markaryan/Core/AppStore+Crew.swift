import Foundation
import UIKit

// MARK: - «Ссылка мастеру»: данные объекта
//
// Что уходит на страницу мастера, как записать его ответы и что происходит, когда хозяин принял работу или вернул её.
// Правила — в чистом файле CrewLink.swift с тестами; здесь только данные объекта, фото и сохранение. Сеть — CrewInbox.swift.

extension AppStore {
    // MARK: Страница мастера

    /// Объект простыми значениями — для разбора ответов и для страницы мастера.
    func crewSite(_ workspace: ProjectWorkspace) -> CrewSite {
        CrewSite(object: workspace.id, name: workspace.displayName,
                 rooms: Dictionary(workspace.floorPlans.map { ($0.id, $0.name.tr) }, uniquingKeysWith: { first, _ in first }),
                 tasks: workspace.tasks.map { CrewTask(id: $0.id, title: $0.title, worker: $0.assignee, due: $0.dueDate, done: $0.status == .done, photo: $0.photo, room: $0.roomID) })
    }

    /// Страница мастера, какой она должна быть сейчас.
    func crewPage(_ link: CrewLink, in workspace: ProjectWorkspace, materials: [String]) -> CrewContent {
        var link = link
        // Мастера переименовали в команде — на странице его имя тоже новое.
        if let name = workspace.team?.first(where: { $0.id == link.workerID })?.name.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { link.worker = name }
        let rooms = workspace.floorPlans.sorted { $0.createdAt < $1.createdAt }.map { plan in
            let area = Units.area(plan.area), around = Units.length(plan.perimeter), height = Units.length(plan.ceilingHeight)
            return CrewContent.Room(name: plan.name.tr, line: String(format: "%@ · периметр %@ · потолок %@".tr, area, around, height),
                                    photo: Self.crewPlanName(plan, workspace))
        }
        let works = workspace.works ?? ObjectWorks()
        let before = Dictionary(works.schedule.compactMap { item in Self.beforePhoto(item, in: workspace).map { (item.id, $0) } }, uniquingKeysWith: { first, _ in first })
        let sizes = Dictionary(workspace.floorPlans.map { ($0.name.tr, Units.area($0.area) + " · " + String(format: "потолок %@".tr, Units.length($0.ceilingHeight))) }, uniquingKeysWith: { first, _ in first })
        var page = works.crewContent(link, site: crewSite(workspace), rooms: rooms, materials: materials, before: before, sizes: sizes)
        page.notice = Self.crewNotice(works, worker: link.workerID)
        return page
    }

    /// Срок по договору — за неделю и пока не решили, что делать с опозданием.
    private static func crewNotice(_ works: ObjectWorks, worker: UUID) -> String {
        guard let contract = works.contracts.first(where: { $0.masterID == worker && $0.held == nil && $0.watch(works, ahead: 7) != nil }), let day = contract.deadline,
              let watch = contract.watch(works, ahead: 7) else { return "" }
        return watch.isOver ? String(format: "Срок по договору вышел %@. Напишите, когда закончите.".tr, WorksWaiting.day(day)) : String(format: "Срок по договору — %@.".tr, WorksWaiting.day(day))
    }

    /// Как было до работы: первое фото, снятое с её страницы хозяином. Фото, которые прислал мастер, — уже «стало».
    static func beforePhoto(_ item: WorkItem, in workspace: ProjectWorkspace) -> UUID? {
        guard !item.title.isEmpty else { return nil }
        let caption = item.title + (item.place.isEmpty ? "" : " · " + item.place)
        let sent = Set((workspace.works?.handovers ?? []).flatMap(\.photos) + (workspace.works?.reports ?? []).flatMap(\.photos))
        return workspace.projectPhotos.filter { $0.caption == caption && !sent.contains($0.id) }.min { $0.date < $1.date }?.id
    }

    /// «Было» для сданной работы или задачи открытого объекта.
    func beforePhoto(_ id: UUID) -> UUID? {
        if let task = projectTasks.first(where: { $0.id == id }) { return task.photo }
        guard let workspace = activeWorkspace, let item = objectWorks.schedule.first(where: { $0.id == id }) else { return nil }
        return Self.beforePhoto(item, in: workspace)
    }

    /// Имя картинки плана: комнату поправили — имя другое, и на страницу уходит новый рисунок.
    nonisolated static func crewPlanName(_ plan: FloorPlan, _ workspace: ProjectWorkspace) -> String {
        let id = plan.id.uuidString
        let edited = workspace.stamps?[ProjectWorkspace.SyncKey.plan + id] ?? plan.createdAt
        return "plan-\(id.lowercased().prefix(8))-\(Int(edited.timeIntervalSince1970))"
    }

    /// Материалы открытого объекта для мастера: название, сколько и чего. Цен нет.
    func crewMaterials() -> [String] {
        ObjectPurchase.lines(store: self).map { line in
            let amount = CalculationEngine.format((line.quantity * 10).rounded() / 10)
            let text = "\(line.name): \(amount) \(line.unit)"
            guard let packs = line.packs else { return text }
            return text + " (\(packs) × \(line.pack ?? ""))"
        }
    }

    // MARK: Ответы мастера

    /// Записать ответы мастера: отчёт за день, сданная работа или исправленное замечание. Возвращает новости и фото,
    /// которые осталось скачать.
    func takeCrew(_ events: [CrewEvent], link: UUID, object: UUID) -> CrewTaken {
        guard let workspace = workspaceSnapshot(object) else { return CrewTaken() }
        let site = crewSite(workspace)
        var taken = CrewTaken()
        updateWorks(in: object) { taken = $0.take(events, link: link, site: site) }
        return taken
    }

    /// Фото из ответов, которые записал другой телефон хозяина: кроме тех, что здесь уже есть.
    func lateCrewPhotos(_ events: [CrewEvent], link: UUID, object: UUID) -> [CrewTaken.Photo] {
        guard let workspace = workspaceSnapshot(object), let works = workspace.works, let seen = works.links.first(where: { $0.id == link })?.seen,
              events.contains(where: { $0.n <= seen }) else { return [] }
        let here = Set(workspace.projectPhotos.map(\.id))
        return works.latePhotos(events, link: link, site: crewSite(workspace)).filter { !here.contains($0.id) }
    }

    /// Файл фото скачан — показать его в объекте, на своём месте по времени: свежие первыми.
    func addCrewPhoto(_ photo: CrewTaken.Photo, filename: String, object: UUID) {
        func adding(to photos: [ProjectPhoto]) -> [ProjectPhoto] {
            guard !photos.contains(where: { $0.id == photo.id }) else { return photos }
            var out = photos
            out.insert(ProjectPhoto(id: photo.id, createdAt: photo.date, caption: photo.caption, filename: filename, roomID: photo.roomID),
                       at: photos.firstIndex { $0.createdAt <= photo.date } ?? photos.endIndex)
            return out
        }
        if object == activeProjectID { projectPhotos = adding(to: projectPhotos); return }
        guard var workspace = workspaceSnapshot(object) else { return }
        workspace.projectPhotos = adding(to: workspace.projectPhotos)
        replaceWorkspace(workspace)
    }

    /// Мастер открыл страницу: замечания, которые на ней были, у него.
    func crewSaw(_ page: CrewContent, link: CrewLink, object: UUID, opened: Date) {
        guard let workspace = projectWorkspaces.first(where: { $0.id == object }), workspace.works?.remarks.contains(where: \.needsSending) == true else { return }
        let site = crewSite(workspace)
        updateWorks(in: object) { $0.markSeen(page, link: link, site: site, opened: opened) }
    }

    /// То же, что `updateWorks`, но для любого объекта: ответ мастера приходит и в тот, который сейчас не открыт.
    func updateWorks(in object: UUID, _ change: (inout ObjectWorks) -> Void) {
        if object == activeProjectID { updateWorks(change); return }
        guard let old = workspaceSnapshot(object) else { return }
        var next = old, book = old.works ?? ObjectWorks()
        change(&book)
        book.nameRooms(Dictionary(old.floorPlans.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first }))
        book.stampDone(from: old.works)
        ScheduleDry.settle(&book, from: old.works, object: object)
        book.tidy()
        next.works = book.isEmpty ? nil : book
        guard next.works != old.works else { return }
        next.recordChanges(from: old, plansChanged: false)
        replaceWorkspace(next)
        if ObjectSync.code(object) != nil { Task { await ObjectSync.refresh(self, object: object, force: true) } } else { ObjectSync.changed(self, object: object) }
    }

    /// Строка под именем мастера — в списке и на его карточке: «ждёт приёмки: 1», «открывали: сегодня, 14:20».
    func crewLine(for worker: UUID) -> String {
        let waiting = handedOver(by: worker).count
        if waiting > 0 { return String(format: "ждёт приёмки: %lld".tr, waiting) }
        guard let link = objectWorks.link(of: worker) else { return "ссылки ещё нет".tr }
        guard let known = CrewInbox.shared.memory[link.key] else { return "ссылка открыта".tr }
        return known.openedAt.map { String(format: "открывали: %@".tr, CrewTime.words($0)) } ?? "ссылку ещё не открывали".tr
    }

    // MARK: Принять или вернуть

    /// Как называется сданная работа или задача; nil — её уже удалили.
    func handedTitle(_ handover: Handover) -> String? {
        handover.isTask ? projectTasks.first { $0.id == handover.id }?.title : objectWorks.schedule.first { $0.id == handover.id }?.titleWithPlace
    }

    /// Ждёт ли сданная работа или задача хозяина.
    func waitsForOwner(_ handover: Handover) -> Bool {
        guard handover.isTask else { return handover.waits && handedTitle(handover) != nil }
        // Задачу приняли, а потом сняли с неё отметку — снова ждёт.
        guard handover.status != .returned, let task = projectTasks.first(where: { $0.id == handover.id }) else { return false }
        return task.status != .done
    }

    /// Сданное этим мастером, что ждёт хозяина; старое — первым.
    func handedOver(by worker: UUID) -> [Handover] {
        objectWorks.handovers.filter { $0.workerID == worker && waitsForOwner($0) }.sorted { $0.at < $1.at }
    }

    /// Принять работу или задачу, которую мастер сдал по ссылке. Возвращает, что вернёт «Отменить» (`undoHandover`).
    @discardableResult
    func acceptHandover(_ id: UUID) -> ObjectWorks.HandoverUndo? {
        var undo: ObjectWorks.HandoverUndo?
        updateWorks { undo = $0.acceptHandover(id) }
        if undo?.handover.isTask == true, let index = projectTasks.firstIndex(where: { $0.id == id }) {
            undo?.task = projectTasks[index].status.rawValue
            projectTasks[index].status = .done
        }
        return undo
    }

    /// Ещё не готово: мастер увидит на своей странице, что поправить.
    @discardableResult
    func returnHandover(_ id: UUID, note: String) -> ObjectWorks.HandoverUndo? {
        var undo: ObjectWorks.HandoverUndo?
        updateWorks { undo = $0.returnHandover(id, note: note) }
        return undo
    }

    func undoHandover(_ undo: ObjectWorks.HandoverUndo) {
        updateWorks { $0.undo(undo) }
        if let status = undo.task.flatMap(ProjectTaskStatus.init(rawValue:)), let index = projectTasks.firstIndex(where: { $0.id == undo.handover.id }) {
            projectTasks[index].status = status
        }
    }
}
