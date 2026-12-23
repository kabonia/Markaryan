import Foundation

// MARK: - Объекты: пусто ли, как назвать, переименовать, убрать в архив
// Нужны шапке вкладок, «Моим объектам» и пустым корням. В ветке «Дома» (Core/ObjectStart, Core/RepairPath+App) — те же
// имена с полной логикой: когда она вливается, этот файл удалить, больше ничего менять не надо.

extension ProjectWorkspace {
    /// Имени человек ещё не дал: «Мой объект» и «Новый объект» придумало приложение.
    var isUnnamed: Bool { ["", "Мой объект", "Новый объект"].contains(passport.name.trimmingCharacters(in: .whitespacesAndNewlines)) }

    /// В объекте пусто: ни комнат, ни денег, ни дел, ни фото.
    var isBlank: Bool {
        guard floorPlans.isEmpty, tasks.isEmpty, diary.isEmpty, projectPhotos.isEmpty, checklistDone.isEmpty else { return false }
        guard !budgetItems.contains(where: { $0.planned > 0 || $0.actual > 0 }), (budgetLimit ?? 0) <= 0 else { return false }
        guard !milestones.contains(where: \.completed), (paymentStages ?? []).isEmpty, (team ?? []).isEmpty else { return false }
        return (works?.isEmpty ?? true) && (money?.receipts.isEmpty ?? true)
    }
}

extension AppStore {
    /// Объекты для списков выбора: без архива. Открытый виден всегда.
    var listedObjects: [ProjectWorkspace] {
        objects.filter { $0.id == activeProjectID || !MaketObjectArchive.shared.contains($0.id) }
    }

    /// В приложении один объект — пустой и без имени: в шапке вместо имени слова вкладки («С чего начнём?»).
    var isFreshStart: Bool { objects.count <= 1 && (activeWorkspace?.isUnnamed ?? true) && isActiveObjectBlank }

    /// Открытый объект пуст: корни вкладок показывают, с чего начать.
    var isActiveObjectBlank: Bool {
        guard let active = activeWorkspace else { return true }
        return active.isBlank && !ObjectLinks.shared.links.contains { $0.object == active.id }
    }

    /// Новое название любого объекта, открытого тоже: на другой ради названия не переключаемся.
    func renameObject(_ id: UUID, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, id != Self.looseWorkID else { return }
        if id == activeProjectID {
            if passport.name != clean { passport.name = clean }
        } else if var workspace = workspaceSnapshot(id), workspace.passport.name != clean {
            workspace.passport.name = clean
            // Отметка правки: при совместном доступе новое название не проиграет слиянию с сервером.
            workspace.touch(ProjectWorkspace.SyncKey.passport)
            replaceWorkspace(workspace)
        }
    }

    /// Убрать в архив — и открытый тоже: открываем другой (не из архива), других нет — без объекта.
    func archiveObject(_ id: UUID) {
        if id == activeProjectID {
            if let next = objects.first(where: { $0.id != id && !MaketObjectArchive.shared.contains($0.id) }) {
                selectProject(next.id)
            } else {
                workWithoutObject()
            }
        }
        MaketObjectArchive.shared.archive(id)
    }

    /// «Новый объект»: открытый ещё пуст и без имени — называем его и продолжаем в нём, а не заводим второй.
    @discardableResult
    func startObject(name: String, address: String = "", kind: ProjectKind? = nil, floor: Int? = nil) -> UUID {
        guard inObject, let active = activeWorkspace, active.isUnnamed, isActiveObjectBlank, active.passport.address.isEmpty,
              ObjectSync.code(active.id) == nil else {
            return createProject(name: name, address: address, kind: kind, floor: floor)
        }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var next = passport
        if !clean.isEmpty { next.name = clean }
        next.address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if let floor { next.floor = floor }
        passport = next
        // Тип выбрал человек — статьи бюджета и вехи под него; не выбрал — определится по названию и адресу.
        if let kind { setObjectKind(kind, source: .user, floor: floor) }
        return active.id
    }
}
