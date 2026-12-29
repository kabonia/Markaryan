import Foundation

// MARK: - Перенос комнаты в приложении: оба объекта, копии фото, прогулки и 360°, закупка, правки электрики, «Отменить»
// Что едет вместе с комнатой — RoomMove.swift (Tests/Room/Sync).

/// Перенос, который ещё можно отменить (`AppStore.undoMove`).
struct MovedRoom {
    let move: RoomMove
    /// Прогулки, 360° и файлы комнаты: теперь они числятся за новым объектом.
    fileprivate let files: [DataLedgerEntry]
    /// Закупка обоих объектов до переноса и сразу после.
    fileprivate let shopping: (before: ShoppingPair, after: ShoppingPair)?

    fileprivate typealias ShoppingPair = (from: ShoppingList?, to: ShoppingList?)
}

/// Вопрос перед переносом. `hasMore` — у комнаты есть свои записи: кнопок две, «Перенести всё» и «Только комнату»; иначе
/// одна — «Перенести».
struct RoomMoveQuestion {
    var text: String
    var hasMore: Bool
}

extension AppStore {
    /// «Перенести комнату «Кухня» и всё, что к ней относится: 12 фото, 3 замечания, 1 акт?»
    func moveQuestion(_ ids: [FloorPlan.ID]) -> RoomMoveQuestion {
        var count = RoomMove.Count(), names: [String] = []
        for id in ids {
            guard let owner = object(with: id), let object = workspaceSnapshot(owner) else { continue }
            count = count + RoomMove.count(id, in: object)
            names += object.floorPlans.filter { $0.id == id }.map(\.name.tr)
        }
        let more = count.text
        if names.count == 1, let name = names.first {
            return RoomMoveQuestion(text: more.isEmpty ? String(format: "Перенести комнату «%@»?".tr, name)
                : String(format: "Перенести комнату «%1$@» и всё, что к ней относится: %2$@?".tr, name, more), hasMore: !more.isEmpty)
        }
        return RoomMoveQuestion(text: more.isEmpty ? String(format: "Перенести комнаты (%lld)?".tr, names.count)
            : String(format: "Перенести комнаты (%1$lld) и всё, что к ним относится: %2$@?".tr, names.count, more), hasMore: !more.isEmpty)
    }

    /// Перенести комнаты в другой объект — одна функция на все экраны. `everything: false` — «Только комнату»: переедут
    /// размеры, дизайн, рендеры и прогулки, а фото, замечания, акты и задачи останутся. «Отменить» возвращает всё как было.
    func moveRooms(_ ids: [FloorPlan.ID], to target: UUID, everything: Bool = true) {
        let moved = ids.compactMap { moveFloorPlan($0, to: target, everything: everything) }
        guard !moved.isEmpty else { return }
        let text = moved.count == 1 ? "Комната перенесена".tr : String(format: "Перенесено комнат: %lld".tr, moved.count)
        UndoCenter.shared.offer(text) { [weak self] in moved.reversed().forEach { self?.undoMove($0) } }
    }

    /// Перенести одну комнату, откуда бы ни переносили. nil — комнаты нет или она уже там.
    @discardableResult
    func moveFloorPlan(_ planID: FloorPlan.ID, to target: UUID, everything: Bool = true) -> MovedRoom? {
        guard let source = object(with: planID), source != target, var from = workspaceSnapshot(source), var to = workspaceSnapshot(target),
              let room = from.floorPlans.first(where: { $0.id == planID }) else { return nil }
        let files = DataDeletionCenter.files(of: room, in: from)
        guard let move = RoomMove.perform(planID, from: &from, to: &to, everything: everything, copy: Self.copiedPhotoFile) else { return nil }
        DataLedger.move(files, to: target)
        EngineeringSettings.hand(room: planID, from: source, to: target)
        store(from, to, spare: move.spareFiles)
        LiveHouseStore.hand(from: from, to: to)
        // Закупка — после объектов: снимок объекта может нести с собой и прежний список.
        return MovedRoom(move: move, files: files, shopping: everything ? handOverShopping(planID, from: source, to: to) : nil)
    }

    /// «Отменить» перенос: комната и её записи — на прежних местах, файлы и закупка — у прежнего объекта.
    func undoMove(_ moved: MovedRoom) {
        let move = moved.move
        guard var from = workspaceSnapshot(move.target), var to = workspaceSnapshot(move.source),
              let spare = move.undo(from: &from, to: &to, copy: Self.copiedPhotoFile) else { return }
        DataLedger.move(moved.files, to: move.source)
        EngineeringSettings.hand(room: move.room, from: move.target, to: move.source)
        store(from, to, spare: spare)
        LiveHouseStore.hand(from: from, to: to)
        guard let shopping = moved.shopping else { return }
        let lists = ShoppingListStore(), a = move.source.uuidString, b = move.target.uuidString
        if lists.load(a) == shopping.after.from, lists.load(b) == shopping.after.to {
            lists.put(shopping.before.from, for: a)
            lists.put(shopping.before.to, for: b)
        } else {
            // Закупку успели поправить — возвращаем только то, что относится к комнате.
            _ = handOverShopping(move.room, from: move.target, to: to)
        }
    }

    // MARK: Внутреннее

    /// Объект, в котором лежит комната.
    private func object(with planID: FloorPlan.ID) -> UUID? {
        if floorPlans.contains(where: { $0.id == planID }) { return activeProjectID }
        return projectWorkspaces.first { $0.id != activeProjectID && $0.floorPlans.contains { $0.id == planID } }?.id
    }

    /// Оба объекта — разом: сначала открытый, чтобы напоминания собрались уже по обоим. Лишние копии фото стираем.
    private func store(_ from: ProjectWorkspace, _ to: ProjectWorkspace, spare: [String]) {
        for workspace in [from, to].sorted(by: { a, _ in a.id == activeProjectID }) { replaceWorkspace(workspace, own: true) }
        guard !spare.isEmpty else { return }
        // Стирать фото можно, только когда объекты без него уже на диске; иначе хватит плановой записи — одной на все комнаты.
        flush()
        for file in spare { UserDataPaths.paths(.projectPhoto, key: file).forEach { try? FileManager.default.removeItem(at: $0) } }
    }

    /// Копия файла фото рядом с оригиналом; nil — файла нет или не хватило места.
    nonisolated private static func copiedPhotoFile(_ file: String) -> String? {
        let name = "project-\(UUID().uuidString).jpg"
        guard let from = UserDataPaths.paths(.projectPhoto, key: file).first, let to = UserDataPaths.paths(.projectPhoto, key: name).first,
              (try? FileManager.default.copyItem(at: from, to: to)) != nil else { return nil }
        return name
    }

    /// Материалы комнаты — в закупку другого объекта. nil — переносить нечего или список не сохранился.
    private func handOverShopping(_ room: UUID, from source: UUID, to target: ProjectWorkspace) -> (before: MovedRoom.ShoppingPair, after: MovedRoom.ShoppingPair)? {
        let store = ShoppingListStore()
        guard var from = store.load(source.uuidString) else { return nil }
        let old = store.load(target.id.uuidString), before = from
        var to = old ?? ShoppingList(projectKey: target.id.uuidString, title: target.displayName)
        guard from.handOver(room: room, to: &to) else { return nil }
        // Сначала — куда приехало: сорвётся вторая запись — позиция будет в обоих, но не пропадёт.
        guard (try? store.save(to)) != nil, (try? store.save(from)) != nil else { return nil }
        return ((before, old), (store.load(source.uuidString), store.load(target.id.uuidString)))
    }
}

extension RoomMove.Count {
    /// «12 фото, 3 замечания, 1 акт, 2 задачи» — на языке приложения; пусто — у комнаты ничего своего.
    var text: String {
        func part(_ count: Int, _ one: String, _ few: String, _ many: String) -> String? {
            guard count > 0 else { return nil }
            if AppLanguage.isRussian { return "\(count) " + ShoppingText.plural(count, one, few, many) }
            return count == 1 ? "1 \(one)".tr : String(format: "%lld \(many)".tr, count)
        }
        return [part(photos, "фото", "фото", "фото"), part(remarks, "замечание", "замечания", "замечаний"), part(acts, "акт", "акта", "актов"),
                part(tasks, "задача", "задачи", "задач")].compactMap { $0 }.joined(separator: ", ")
    }
}

extension DataDeletionCenter {
    /// Записи журнала о файлах этой комнаты: прогулки и 360° всех её вариантов, всё, что хранится под номером комнаты или
    /// её дизайна, и прежние прогулки, снятые только в ней.
    static func files(of plan: FloorPlan, in object: ProjectWorkspace) -> [DataLedgerEntry] {
        let ledger = DataLedger.entries(project: object.id)
        guard !ledger.isEmpty else { return [] }
        var keys = Set<String>()
        for variant in plan.proposals.isEmpty ? [plan] : plan.proposals.map({ plan.choosing($0.id) }) {
            let own = derivedKeys([variant])
            keys.formUnion(own.walks + own.live360)
        }
        // Комнату правили после съёмки — ключ прогулки прежний, узнаём её по названию на кадрах.
        if object.floorPlans.filter({ $0.name == plan.name }).count == 1, ledger.contains(where: { $0.kind == .walk && !keys.contains($0.key) }) {
            for walk in PhotoTourStore.saved() where !walk.rooms.isEmpty && walk.rooms.allSatisfy({ $0 == plan.name || $0 == plan.name.tr }) { keys.insert(walk.key) }
        }
        let ids = [plan.id.uuidString] + plan.proposals.map(\.id.uuidString)
        return ledger.filter { entry in keys.contains(entry.key) || ids.contains { entry.key.contains($0) } }
    }
}

private extension ShoppingListStore {
    /// nil — списка не было: остаётся пустой. Стёртый файл вернулся бы от соавтора вместе с материалами уехавшей комнаты.
    func put(_ list: ShoppingList?, for key: String) {
        guard var next = list ?? load(key) else { return }
        if list == nil { (next.items, next.sources, next.dismissed) = ([], [], [:]) }
        try? save(next)
    }
}

private extension EngineeringSettings {
    /// Розетки и трубы, которые в этой комнате переставили руками, — в схему другого объекта. Щит едет с комнатой, если там
    /// его ещё не ставили.
    static func hand(room: UUID, from source: UUID, to target: UUID) {
        var from = load(source), to = load(target)
        let points = from.edits.local.filter { $0.key.hasPrefix(room.uuidString) }
        let panel = from.edits.panelRoom == room ? from.edits.panelLocal : nil
        guard !points.isEmpty || panel != nil else { return }
        for id in points.keys { from.edits.reset(id) }
        to.edits.local.merge(points) { $1 }
        if let panel {
            from.edits.resetPanel()
            if to.edits.panel == nil, to.edits.panelLocal == nil { (to.edits.panelLocal, to.edits.panelRoom) = (panel, room) }
        }
        save(from, object: source)
        save(to, object: target)
    }
}
