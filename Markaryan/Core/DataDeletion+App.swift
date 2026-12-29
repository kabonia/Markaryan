import SwiftUI

// MARK: - Удаление в приложении: объект целиком и любой элемент из списка. Правила — Core/DataDeletion.swift
// (что чьё, где лежит, что оплачено). Здесь — сбор «следа» объекта из AppStore, связей и журнала, списки в памяти
// (расчёты, сметы, связи) и сигнал экранам: главная, «Недавние», «Мои файлы» перечитываются сразу.

/// Что удалить из списка.
enum DeletableItem: Equatable {
    case plan(UUID)
    case walk(key: String, title: String)
    case myFile(URL)
    case live360(key: String)
    case panorama(UUID)
    case photoDesign(UUID)
    case photoScan(UUID)
    case docEstimate(id: String, title: String)
    /// Скан дома на сервере: оплаченный макет (3D‑модель и размеры) — в архив, в списках скрывается.
    case houseScan(id: String, result: HouseResult?)
    case calculation(UUID)
}

/// Удаление объекта, подготовленное для листа подтверждения.
struct ProjectDeletionPreview: Identifiable {
    let id: UUID
    let summary: DeletionSummary
}

@MainActor enum DataDeletionCenter {

    // MARK: Объект целиком

    /// Что удалится вместе с объектом (для листа подтверждения).
    static func preview(_ id: UUID, store: AppStore) -> ProjectDeletionPreview? {
        guard let workspace = store.workspaceSnapshot(id) else { return nil }
        let footprint = footprint(workspace)
        var summary = DataDeletion.summary(footprint, targets: DataDeletion.targets(footprint))
        summary.paid += workspace.floorPlans.flatMap(\.proposals).filter(\.isPaid).count
        return ProjectDeletionPreview(id: id, summary: summary)
    }

    /// Удалить объект насовсем: всё его — с диска и из списков; оплаченное — в «Оплаченные». Ничего от него не остаётся
    /// ни на главной, ни в «Недавних», ни в виджете на экране блокировки.
    static func deleteProject(_ id: UUID, store: AppStore) {
        MaketObjectArchive.shared.forget(id)
        store.deleteObject(id)
    }

    /// Каскад объекта (зовёт AppStore.deleteObject до того, как убрать рабочее место).
    static func purge(_ workspace: ProjectWorkspace, store: AppStore) {
        // Возвращать удалённое раньше станет некуда: его оплаченное — сразу в «Оплаченные».
        UndoCenter.shared.dismiss()
        UndoCenter.shared.forget(object: workspace.id)
        let footprint = footprint(workspace)
        let targets = DataDeletion.targets(footprint)
        let name = footprint.name
        for plan in workspace.floorPlans { keepDesigns(plan.proposals, of: plan, projectName: name) }

        // Списки в памяти — сразу. Сметы — маленькие JSON: в архив здесь же, потом из списка смет.
        let estimates = targets.filter { $0.kind == .docEstimate }
        DataDeletion.execute(estimates, projectName: name)
        for target in estimates { DocEstimateCenter.shared.delete(target.key) }
        let calculations = Set(footprint.links.filter { $0.kind == ObjectLinks.Kind.calculation.rawValue }.map(\.id))
        if !calculations.isEmpty { store.calculations.removeAll { calculations.contains($0.id.uuidString) } }
        ObjectLinks.shared.removeAll(object: workspace.id)
        // «Что делал ИИ»: строки этого объекта.
        AIActionLog.shared.forget(project: workspace.id)

        // Общий доступ: код и ссылки удалённого объекта закрываются; нет связи — закроются, когда появится.
        ObjectSync.closeDeleted(workspace.id, name: name)

        // Настройки объекта и его комнат, закупки, фото приёмки, паспорта и подписанные договоры.
        removeAcceptancePhotos(workspace.id)
        ContractFiles(object: workspace.id).removeAll()
        for key in DataDeletion.defaultsKeys(project: workspace.id) { UserDefaults.standard.removeObject(forKey: key) }
        for plan in workspace.floorPlans {
            for key in DataDeletion.defaultsKeys(plan: plan.id) { UserDefaults.standard.removeObject(forKey: key) }
        }
        ShoppingListStore().delete(workspace.id.uuidString)
        // Недописанные предложения заказчику; выданные остаются в «Выданных».
        ProposalDraftStore.clear(ProposalDraftStore.object(workspace.id))
        for plan in workspace.floorPlans { ProposalDraftStore.clear(ProposalDraftStore.room(plan.id)) }
        // Участок и черновики («План пальцем», «План по картинке», скан) этого объекта.
        ParcelStore.remove(workspace.id)
        for key in [workspace.id] + LiveHouseStore.keys(workspace.floorPlans) { LiveHouseStore.remove(key) }
        SketchDraft.clear(workspace.id)
        PlanImageDraft.clear(workspace.id)
        RoomScanDraft.clear(workspace.id)
        RoomScanDraft.clear(workspace.id, floor: true)

        // Оплаченные файлы для программ (IFC, STEP, раскрой) — в «Оплаченные».
        CADJobCollector.forget(object: workspace.id, rooms: workspace.floorPlans.map(\.id), name: name)

        // Обмеры дома живут на сервере: из списков — сразу, макет (размеры и 3D‑модель) — в «Оплаченные».
        archiveAndHideHouseScans(targets.filter { $0.kind == .houseScan }, projectName: name)

        // Файлы: оплаченное переносится в архив (на том же диске — мгновенно), остальное стирается.
        let files = targets.filter { $0.kind != .docEstimate && $0.kind != .houseScan }
        let projectID = workspace.id
        announce()
        Task.detached(priority: .userInitiated) {
            DataDeletion.execute(files, projectName: name)
            DataLedger.forget(project: projectID)
            await MainActor.run { announce() }
        }
    }

    /// След объекта: комнаты, концепции, фото, связи «В объект», журнал и ключи прогулок/360° по его комнатам.
    static func footprint(_ workspace: ProjectWorkspace) -> ProjectFootprint {
        let plans = workspace.floorPlans
        let name = workspace.passport.name.trimmingCharacters(in: .whitespacesAndNewlines)
        var f = ProjectFootprint(id: workspace.id, name: name.isEmpty ? "Мой объект" : name)
        f.planIDs = plans.map(\.id)
        f.proposalIDs = plans.flatMap { $0.proposals.map(\.id) }
        // И сканы после ремонта: они лежат внутри комнат, а не в списке комнат.
        f.roomScanFiles = workspace.scannedPlans.compactMap(\.modelFilename) + workspace.scannedPlans.compactMap { $0.scan3D?.folder }
        f.photoFiles = workspace.projectPhotos.map(\.filename)
        let keys = derivedKeys(plans)
        f.walkKeys = keys.walks
        f.live360Keys = keys.live360
        f.links = ObjectLinks.shared.links.filter { $0.object == workspace.id }
            .map { ProjectFootprint.Link(kind: $0.kind, id: $0.itemID, title: $0.title) }
        // Смета сделана здесь, а потом её переложили в другой объект — она уже его, вместе с этим не удаляем.
        f.ledger = DataLedger.entries(project: workspace.id).filter { entry in
            entry.kind != .docEstimate || (ObjectLinks.shared.object(of: .docEstimate, id: entry.key) ?? workspace.id) == workspace.id
        }
        f.tasks = workspace.tasks.count
        f.diary = workspace.diary.count
        f.budget = workspace.budgetItems.filter { $0.actual > 0 }.count
        f.calculations = f.links.filter { $0.kind == ObjectLinks.Kind.calculation.rawValue }.count
        return f
    }

    /// Ключи прогулок и 360° по комнатам: каждая комната, каждая квартира (и её этажи), весь объект — как их строит прогулка.
    /// Нужны для данных, сделанных до журнала; новые находятся по журналу.
    static func derivedKeys(_ plans: [FloorPlan]) -> (walks: [String], live360: [String]) {
        var walks: [String] = [], live: [String] = []
        for layout in layouts(plans) {
            walks.append(PhotoTourStore.key(WalkMap(layout: layout)))
            live.append(Live360Store.key(rooms: layout.rooms.map(\.plan)))
        }
        return (walks, live)
    }

    /// Раскладки, по которым могли снимать прогулку: каждая комната, квартира и её этажи, весь объект.
    static func layouts(_ plans: [FloorPlan]) -> [ApartmentLayout] {
        guard !plans.isEmpty else { return [] }
        var layouts: [ApartmentLayout] = plans.map { Apartment(id: $0.id, name: $0.name, rooms: [$0]).layout }
        for apartment in Apartment.group(plans) {
            layouts.append(apartment.layout)
            if apartment.levels.count > 1 {
                for level in apartment.levels {
                    layouts.append(ApartmentLayout(apartment, level: level))
                    layouts.append(apartment.onLevel(level).layout)
                }
            }
        }
        if plans.count > 1 { layouts.append(Apartment(id: UUID(), name: "", rooms: plans).layout) }
        return layouts.filter { !$0.rooms.isEmpty }
    }

    // MARK: Комната

    /// Всё сохранённое по комнате: варианты дизайна, рендеры студии, презентации, примерка отделки, прогулки и 360° всех её
    /// вариантов, 3D‑модель скана и сканы после ремонта. Зовёт AppStore.deletePlan, пока комната ещё в списке: файлы ждут
    /// «Отменить», вышло время — оплаченное в «Оплаченных». В списке её уже нет (удалили в студии, там своя отмена) — сразу
    /// насовсем.
    static func purge(plan: FloorPlan, projectName: String?) {
        let store = AppStore.main(), keys = derivedKeys([plan])
        var targets = DataDeletion.roomTargets(plan.id, name: plan.name, proposals: plan.proposals.map(\.id), modelFile: plan.modelFilename,
                                               scanFolder: plan.scan3D?.folder, walks: keys.walks, live360: keys.live360)
        targets += otherWalkTargets(plan)
        for scan in store.objectWorks.scans.filter({ $0.roomID == plan.id }).compactMap(\.plan) { targets += scanTargets(scan) }
        let undo = store.roomUndo(plan.id)
        for key in DataDeletion.defaultsKeys(plan: plan.id) { UserDefaults.standard.removeObject(forKey: key) }
        // Варианты дизайна — в «Оплаченные» сразу, пока их картинки на месте; вернут комнату — уйдут оттуда.
        let designs = keepDesigns(plan.proposals, of: plan, projectName: projectName)
        // Черновик предложения по цене дизайна — вместе с комнатой, но не раньше, чем пройдёт время «Отменить».
        let draft = ProposalDraftStore.room(plan.id)
        guard let undo else {
            RoomRenderJobs.shared.stop(in: [plan])
            ProposalDraftStore.clear(draft)
            CADJobCollector.forget(room: plan.id, name: projectName)
            erase(targets, projectName: projectName)
            return
        }
        let tasks = tasks(of: plan, keys)
        // Плашка готового вела бы в пустоту.
        for item in TaskCenter.shared.items where item.finished && tasks.contains(item.id) { TaskCenter.shared.dismiss(item.id) }
        let files = targets.filter(\.exists).map { UndoTrash.put($0, projectName: projectName) }
        UndoCenter.shared.deleted(.room, files: files, gone: {
            // Возвращать уже не будут: рисовать для неё больше нечего, а что успело прийти за эти секунды — убрать следом.
            RoomRenderJobs.shared.stop(in: [plan])
            for item in TaskCenter.shared.running where item.stoppable && tasks.contains(item.id) { LiveProgress.shared.cancel(item.id) }
            ProposalDraftStore.clear(draft)
            CADJobCollector.forget(room: plan.id, name: projectName)
            erase(targets, projectName: projectName)
        }, undo: {
            undo()
            designs.forEach { PaidArchive.delete($0) }
        })
    }

    /// Задачи ИИ этой комнаты — по их номерам (`LiveProgress.start`).
    private static func tasks(of plan: FloorPlan, _ keys: (walks: [String], live360: [String])) -> Set<String> {
        var ids: Set<String> = ["roomdesign-" + plan.id.uuidString, "render-materials-" + plan.id.uuidString]
        for proposal in plan.proposals { ids.formUnion(["render-" + proposal.id.uuidString, "design-pres-" + proposal.id.uuidString]) }
        for key in keys.walks { ids.insert("walk-" + key) }
        for key in keys.live360 { ids.formUnion(["live360-" + key, "street360-" + key]) }
        return ids
    }

    private static func erase(_ targets: [DeletionTarget], projectName: String?) {
        let existing = targets.filter(\.exists)
        guard !existing.isEmpty else { return }
        Task.detached(priority: .userInitiated) {
            DataDeletion.execute(existing, projectName: projectName)
            await MainActor.run { announce() }
        }
    }

    // MARK: Элемент из списка

    /// Удалить один элемент: оплаченное — в «Оплаченные», остальное стирается; списки обновляются сразу.
    static func delete(_ item: DeletableItem, store: AppStore) {
        switch item {
        case .plan(let id):
            if let plan = store.floorPlans.first(where: { $0.id == id }) { store.deletePlan(plan) }
        case .walk(let key, let title):
            DataDeletion.remove(.walk, key: key, title: title)
        case .myFile(let url):
            DataDeletion.remove(.myFile, key: MyFileKey.from(url), title: url.deletingPathExtension().lastPathComponent)
        case .live360(let key):
            DataDeletion.remove(.live360, key: key, title: "Рендер 360°")
        case .panorama(let id):
            DataDeletion.remove(.panorama, key: id.uuidString, title: "Панорама")
        case .photoDesign(let id):
            DataDeletion.remove(.photoDesign, key: id.uuidString, title: "Дизайн по фото")
        case .photoScan(let id):
            DataDeletion.remove(.photoScan, key: id.uuidString, title: "3D‑модель")
            ObjectLinks.shared.unlink(.photoScan, id: id.uuidString)
        case .docEstimate(let id, _):
            DocEstimateCenter.shared.delete(id)
        case .houseScan(let id, let result):
            DataLedger.hide(.houseScan, key: id)
            Task {
                if await secureHouseScan(id: id, known: result, title: "Дом снаружи", projectName: nil) {
                    ObjectLinks.shared.unlink(.houseScan, id: id)
                    for path in UserDataPaths.paths(.houseScan, key: id) { try? FileManager.default.removeItem(at: path) }
                    HouseScanBook.remove(id, in: HouseScanStore.root)
                } else {
                    DataLedger.unhide(.houseScan, key: id)
                }
                announce()
            }
        case .calculation(let id):
            store.calculations.removeAll { $0.id == id }
            ObjectLinks.shared.unlink(.calculation, id: id.uuidString)
        }
        announce()
    }

    /// Оплачен ли элемент (подтверждение говорит, что он останется в «Оплаченных»).
    static func isPaid(_ item: DeletableItem) -> Bool {
        switch item {
        case .plan, .walk, .live360, .photoDesign, .photoScan, .houseScan: return true
        // Смета по размерам и быстрый расчёт бесплатные: их не хранят, а стирают — так и говорим.
        case .docEstimate(let id, _): return UserDataKind.docEstimate.archiveKind(key: id) != nil
        case .myFile(let url): return UserDataKind.myFile.archiveKind(key: MyFileKey.from(url)) != nil
        case .panorama, .calculation: return false
        }
    }

    /// Оплаченный обмер дома — в «Оплаченные» перед удалением с сервера: 3D‑модель (если скачана) и размеры (JSON).
    /// Уже в архиве (повторная попытка после ошибки сети) — второй раз не кладётся.
    static func archiveHouseScan(id: String, result: HouseResult?, title: String = "Дом снаружи", projectName: String? = nil) {
        guard !PaidArchive.list().contains(where: { $0.kind == "houseScan" && $0.ref == id }) else { return }
        var files = UserDataPaths.paidFiles(.houseScan, key: id)
        var temporary: URL?
        if let result, let data = try? JSONEncoder().encode(result) {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("house-\(id).json")
            if (try? data.write(to: url, options: .atomic)) != nil { files.append(url); temporary = url }
        }
        PaidArchive.keep(kind: "houseScan", title: title, ref: id, files: files, projectName: projectName)
        if let temporary { try? FileManager.default.removeItem(at: temporary) }
    }

    /// Обмеры дома удалённого объекта: сразу скрыть из списков, затем забрать с сервера макет (размеры и 3D‑модель)
    /// в «Оплаченные» и убрать скачанную модель с iPhone. Без сети и без скачанной модели обмер возвращается в списки:
    /// оплаченное не пропадает.
    private static func archiveAndHideHouseScans(_ scans: [DeletionTarget], projectName: String) {
        guard !scans.isEmpty else { return }
        for scan in scans { DataLedger.hide(.houseScan, key: scan.key) }
        Task {
            for scan in scans {
                if await secureHouseScan(id: scan.key, known: nil, title: scan.title, projectName: projectName) {
                    for path in scan.paths { try? FileManager.default.removeItem(at: path) }
                    HouseScanBook.remove(scan.key, in: HouseScanStore.root)
                } else {
                    DataLedger.unhide(.houseScan, key: scan.key)
                }
                DataLedger.forget(.houseScan, key: scan.key)
            }
            announce()
        }
    }

    /// Забрать оплаченный обмер с сервера (размеры и 3D‑модель) в «Оплаченные». false — нет связи, а на iPhone модели нет:
    /// удалять нельзя, иначе оплаченное пропало бы.
    private static func secureHouseScan(id: String, known: HouseResult?, title: String, projectName: String?) async -> Bool {
        var result = known
        var complete = false
        if let uploader = HouseScanUploader(), let remote = try? await uploader.status(id) {
            result = remote.result ?? known
            complete = !remote.hasModel
            if remote.hasModel, (try? await uploader.model(id)) != nil { complete = true }
        }
        guard complete || !UserDataPaths.paidFiles(.houseScan, key: id).isEmpty else { return false }
        archiveHouseScan(id: id, result: result, title: title, projectName: projectName)
        return true
    }

    /// Экранам — перечитать (главная, «Недавние», «Мои файлы», «Оплаченные»).
    static func announce() {
        NotificationCenter.default.post(name: DataDeletion.changed, object: nil)
        NotificationCenter.default.post(name: MyFiles.changed, object: nil)
        NotificationCenter.default.post(name: SavedResults.changed, object: nil)
    }

    // MARK: Внутреннее

    private static func removeAcceptancePhotos(_ object: UUID) {
        guard let data = UserDefaults.standard.data(forKey: "acceptance.\(object.uuidString)"),
              let checks = try? JSONDecoder().decode([AcceptanceCheck].self, from: data) else { return }
        let folder = UserDataPaths.base.appendingPathComponent("Acceptance", isDirectory: true)
        for file in checks.compactMap(\.imageFile) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(file)) }
    }
}
