import SwiftUI

// MARK: - Удалить с «Отменить»: записи, которые раньше стирались сразу и насовсем
//
// Экрану — одна строка вместо `removeAll`: `store.deleteRemark(id)`. Каждая функция убирает запись, показывает плашку
// «… · Отменить» (UndoCenter) и умеет вернуть запись на её место в её объекте. Акт с подписями и неотправленный обход дома
// сначала спрашивают (`AskFirst`). Сметы по документам — DocEstimateCenter.deleteWithUndo, предложения —
// ProposalHistoryStore.remove, переписка поддержки — HelperCenter.clearMessages, разговоры — VoiceAssistantModel,
// поставки сметы — UndoCenter.remove(_:from:of:_:). Комнаты и квартиры — прежние `store.deletePlan(план)` и
// `store.deleteApartment(id)`: «Отменить» у них внутри (DataDeletionCenter.purge(plan:)), вопрос до удаления — у экрана.

extension AppStore {
    // MARK: «Работы» открытого объекта

    func deleteReport(_ id: UUID) { deleteWork(id, \.reports, .report) }
    func deleteWorkItem(_ id: UUID) { deleteWork(id, \.schedule, .work) }

    func deleteRemark(_ id: UUID) {
        // Пока замечания не было, его номер могло занять новое: вернувшееся получает следующий.
        deleteWork(id, \.remarks, .remark) { item, works in
            if works.remarks.contains(where: { $0.number == item.number }) { item.number = works.nextRemarkNumber }
        }
    }

    /// Акт, на котором уже есть подпись, — сначала вопрос. `done` — когда правда удалили: закрыть экран акта.
    func deleteAct(_ id: UUID, done: @escaping () -> Void = {}) {
        guard let act = objectWorks.acts.first(where: { $0.id == id }) else { return }
        let run: () -> Void = { [self] in
            deleteWork(id, \.acts, .act)
            done()
        }
        let signed = act.ownerSignature != nil || act.executorSignature != nil
        if let question = DeletedRecord.act.question(signed: signed) { AskFirst.ask(question, run) } else { run() }
    }

    private func deleteWork<Item: Identifiable>(_ id: UUID, _ list: WritableKeyPath<ObjectWorks, [Item]>, _ record: DeletedRecord,
                                                fix: @escaping (inout Item, ObjectWorks) -> Void = { _, _ in }) where Item.ID == UUID {
        guard let object = activeProjectID, let index = objectWorks[keyPath: list].firstIndex(where: { $0.id == id }) else { return }
        let item = objectWorks[keyPath: list][index]
        updateBooks(of: object) { works, _ in works[keyPath: list].removeAll { $0.id == id } }
        UndoCenter.shared.deleted(record) { [self] in
            updateBooks(of: object) { works, _ in
                var back = item
                fix(&back, works)
                works[keyPath: list].putBack(back, at: index)
            }
        }
    }

    /// Задача команды. Напоминание о ней снимает и возвращает сам список задач.
    func deleteTask(_ id: UUID) {
        guard let object = activeProjectID, let index = projectTasks.firstIndex(where: { $0.id == id }) else { return }
        let task = projectTasks.remove(at: index)
        UndoCenter.shared.deleted("Задача удалена".tr) { [self] in updateTasks(of: object) { $0.putBack(task, at: index) } }
    }

    /// Как вернуть комнату, которую сейчас удалят (`deletePlan`): на прежнее место, с вариантами и расчётом материалов; у
    /// соавтора она тоже вернётся — возврат новее удаления. nil — в открытом объекте её уже нет.
    func roomUndo(_ id: UUID) -> (() -> Void)? {
        guard let object = activeProjectID, let index = floorPlans.firstIndex(where: { $0.id == id }) else { return nil }
        let plan = floorPlans[index], works = roomWorks(for: id)
        return { [self] in
            updatePlans(of: object) { $0.putBack(plan, at: index) }
            if let works { setRoomWorks(works, for: id) }
        }
    }

    // MARK: «Деньги» открытого объекта

    /// Чек уходит из списка; потраченное в бюджете и фото чека остаются.
    func deleteReceipt(_ id: UUID) {
        guard let object = activeProjectID, let index = objectMoney.receipts.firstIndex(where: { $0.id == id }) else { return }
        let item = objectMoney.receipts[index]
        updateBooks(of: object) { _, money in money.receipts.removeAll { $0.id == id } }
        UndoCenter.shared.deleted(.receipt) { [self] in
            updateBooks(of: object) { _, money in money.receipts.putBack(item, at: index) }
        }
    }

    // MARK: Приёмка

    /// Проверка приёмки и её фото. Список лежит в настройках по объекту, открытый экран перечитывает его сам.
    func deleteCheck(_ id: UUID) {
        let object = inObject ? activeProjectID : nil
        guard let index = AcceptanceList.read(object).firstIndex(where: { $0.id == id }) else { return }
        let check = AcceptanceList.read(object)[index]
        AcceptanceList.edit(object) { $0.removeAll { $0.id == id } }
        let photo = check.imageFile.map { UserDataPaths.base.appendingPathComponent("Acceptance/" + $0) }
        let files = UndoTrash.put(files: [photo].compactMap { $0 })
        let reload: () -> Void = { [self] in AcceptanceStore.shared.load(object: inObject ? activeProjectID : nil) }
        reload()
        UndoCenter.shared.deleted(.check, files: [files]) {
            AcceptanceList.edit(object) { $0.putBack(check, at: index) }
            reload()
        }
    }
}

/// Проверки приёмки на диске — те же, что читает AcceptanceStore.
private enum AcceptanceList {
    private static func key(_ object: UUID?) -> String { "acceptance." + (object?.uuidString ?? "loose") }

    static func read(_ object: UUID?) -> [AcceptanceCheck] {
        UserDefaults.standard.data(forKey: key(object)).flatMap { try? JSONDecoder().decode([AcceptanceCheck].self, from: $0) } ?? []
    }

    static func edit(_ object: UUID?, _ change: (inout [AcceptanceCheck]) -> Void) {
        var list = read(object)
        change(&list)
        if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: key(object)) }
    }
}

extension UndoCenter {
    // MARK: Съёмка

    /// Обход дома на iPhone: ещё не отправленный — сначала вопрос. `changed` — перечитать список (после удаления и «Отменить»).
    func deleteHouseWalk(_ walk: HouseScanStore.Pending, changed: @escaping () -> Void) {
        let run: () -> Void = { [self] in
            guard let files = UndoTrash.put(files: [walk.folder]) else {
                // Перенести не вышло (на диске нет места) — стираем сразу, без «Отменить».
                try? FileManager.default.removeItem(at: walk.folder)
                changed()
                return
            }
            changed()
            deleted(.houseWalk, files: [files]) { changed() }
        }
        let sent = walk.state.status != "local" && walk.state.status != "uploading"
        if let question = DeletedRecord.houseWalk.question(sent: sent) { AskFirst.ask(question, run) } else { run() }
    }

    /// 3D‑модель предмета или участка вместе с кадрами и связью с объектом.
    func deleteModel(_ item: PhotoScanItem, changed: @escaping () -> Void) {
        let key = item.id.uuidString
        guard let files = UndoTrash.put(DeletionTarget(kind: .photoScan, key: key, title: item.title)) else {
            PhotoScanStore.delete(item.id)
            changed()
            return
        }
        let link = ObjectLinks.shared.take(.photoScan, id: key)
        changed()
        DataDeletionCenter.announce()
        deleted(.model, note: DeletedRecord.keptPaid, files: [files]) {
            ObjectLinks.shared.putBack(link)
            changed()
        }
    }

    /// Одно фото со счётом. Пока ИИ его считает, возвращать нечего: ответ придёт в никуда.
    func deleteCount(_ id: UUID, in session: CountSession) {
        guard let index = session.parts.firstIndex(where: { $0.id == id }) else { return }
        deleteCounts([(index, session.parts[index])], in: session, text: DeletedRecord.count.message.tr) { session.remove(id) }
    }

    /// «Сбросить» весь счёт.
    func resetCount(_ session: CountSession) {
        deleteCounts(session.parts.enumerated().map { ($0.offset, $0.element) }, in: session, text: "Счёт сброшен".tr) { session.reset() }
    }

    private func deleteCounts(_ parts: [(index: Int, part: CountPart)], in session: CountSession, text: String, _ delete: () -> Void) {
        let name = session.detectedName, selected = session.selectedID
        delete()
        let ready = parts.filter { $0.part.status != .counting }
        guard !ready.isEmpty else { return }
        deleted(text) {
            for item in ready { session.parts.putBack(item.part, at: item.index) }
            session.selectedID = selected
            if session.detectedName.isEmpty { session.detectedName = name }
        }
    }

    // MARK: Файлы, прогулки, картинки из списков

    /// Элемент списка («Мои файлы», «Недавние», прогулки, панорамы): пропадает сразу, «Отменить» возвращает, через
    /// 10 секунд оплаченное — в «Оплаченных». `title` — как он назван в списке. `changed` — перечитать список.
    func delete(_ item: DeletableItem, title: String, store: AppStore, changed: @escaping () -> Void = {}) {
        let target: DeletionTarget
        switch item {
        case .walk(let key, _): target = DeletionTarget(kind: .walk, key: key, title: title)
        case .live360(let key): target = DeletionTarget(kind: .live360, key: key, title: title)
        case .myFile(let url): target = DeletionTarget(kind: .myFile, key: MyFileKey.from(url), title: title)
        case .panorama(let id): target = DeletionTarget(kind: .panorama, key: id.uuidString, title: title)
        case .photoDesign(let id): target = DeletionTarget(kind: .photoDesign, key: id.uuidString, title: title)
        case .photoScan(let id):
            target = DeletionTarget(kind: .photoScan, key: id.uuidString, title: title)
        case .docEstimate(let id, _):
            DocEstimateCenter.shared.deleteWithUndo(id)
            changed()
            return
        case .plan, .houseScan, .calculation:
            // «Отменить» у комнаты — внутри её удаления; обмер дома живёт на сервере: у него вопрос до удаления.
            DataDeletionCenter.delete(item, store: store)
            changed()
            return
        }
        guard let files = UndoTrash.put(target) else {
            DataDeletionCenter.delete(item, store: store)
            changed()
            return
        }
        let link = target.kind == .photoScan ? ObjectLinks.shared.take(.photoScan, id: target.key) : nil
        changed()
        DataDeletionCenter.announce()
        deleted(String(format: "«%@» удалено".tr, title), note: target.paid ? "Осталось в «Оплаченных»".tr : nil, files: [files]) {
            ObjectLinks.shared.putBack(link)
            changed()
        }
    }
}
