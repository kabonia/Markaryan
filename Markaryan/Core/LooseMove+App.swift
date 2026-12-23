import SwiftUI
import UserNotifications

// MARK: - «Без объекта» → объект: живые данные приложения
// Что переезжает и как складывается — LooseMove.swift (под тестами). Здесь — собрать оба места, записать результат и то,
// что лежит вне объекта: список закупки, сметы и расчёты, запросы цен, журнал файлов, прежние проверки приёмки.
// Экран: `let contents = store.looseContents()` — строки с галочками; `store.moveLoose(parts, to: id)` — перенести и открыть
// объект; вернулось не nil — плашка «Перенесли в «…» · Отменить», а в ней `store.undoLooseMove(transfer)`.

/// Перенос, который ещё можно отменить.
struct LooseTransfer {
    let object: UUID
    fileprivate let move: LooseMove
    /// Какой объект был открыт до переноса.
    fileprivate let opened: UUID?
    fileprivate var links: [(kind: ObjectLinks.Kind, id: String)] = []
    fileprivate var requests: [String] = []
    fileprivate var journal: [DataLedgerEntry] = []
    /// Проверки приёмки прежних версий: лежали по объектам в настройках телефона.
    fileprivate var checks: (loose: Data?, home: Data?) = (nil, nil)
}

extension AppStore {
    // MARK: Что сделано без объекта

    /// Смета или расчёт ничьи: не привязаны и сделаны не в другом объекте (оттуда их убрал сам человек).
    private var looseEstimates: [DocEstimateCenter.Saved] {
        DocEstimateCenter.shared.saved.filter { item in
            guard ObjectLinks.shared.object(of: .docEstimate, id: item.id) == nil else { return false }
            return (DataLedger.project(of: .docEstimate, key: item.id) ?? Self.looseWorkID) == Self.looseWorkID
        }
    }
    private var looseCalculations: [SavedCalculation] {
        calculations.filter { ObjectLinks.shared.object(of: .calculation, id: $0.id.uuidString) == nil }
    }
    private var looseRequests: [Tender] { TenderCenter.shared.tenders.filter { TenderCenter.shared.object(of: $0) == nil } }

    /// С какой галочкой едет запись журнала: прогулки, 360° и рендеры сделаны из комнат — вместе с ними.
    private static func part(of entry: DataLedgerEntry) -> LooseMove.Part {
        switch entry.kind {
        case .walk, .live360, .studioRender, .presentation, .roomLook, .roomScan, .marketEstimate: return .rooms
        // Цены материалов комнаты — с комнатой; проверки, счёт и размеры по фото — с файлами.
        case .savedResult: return SavedResultKind(key: entry.key) == .prices ? .rooms : .files
        case .docEstimate: return .estimates
        default: return .files
        }
    }

    /// Записи журнала «Без объекта». Что человек сам положил в другой объект — уже тамошнее: с этим не уедет и с ним не удалится.
    private func looseJournal(_ parts: Set<LooseMove.Part>) -> [DataLedgerEntry] {
        DataLedger.entries(project: Self.looseWorkID).filter { entry in
            guard parts.contains(Self.part(of: entry)) else { return false }
            switch entry.kind {
            case .docEstimate: return ObjectLinks.shared.object(of: .docEstimate, id: entry.key) == nil
            case .photoScan: return ObjectLinks.shared.object(of: .photoScan, id: entry.key) == nil
            default: return true
            }
        }
    }

    /// Строки листа «Перенести в объект»: `contents.parts` — какие галочки показать, `line(part)` — что под каждой.
    func looseContents() -> LooseMove.Contents {
        guard let object = workspaceSnapshot(Self.looseWorkID) else { return LooseMove.Contents() }
        return LooseMove.Contents(LooseMove.Side(object: object, purchases: ShoppingListStore().load(Self.looseWorkID.uuidString)),
                                  estimates: looseEstimates.count, calculations: looseCalculations.count, requests: looseRequests.count, files: looseJournal([.files]).count)
    }

    // MARK: Перенести

    /// Перенести отмеченное в объект и открыть его. nil — не вышло, всё осталось как было.
    @discardableResult
    func moveLoose(_ parts: Set<LooseMove.Part> = Set(LooseMove.Part.allCases), to object: UUID) -> LooseTransfer? {
        let loose = Self.looseWorkID, opened = activeProjectID
        guard object != loose, let from = workspaceSnapshot(loose), let to = workspaceSnapshot(object) else { return nil }
        let was = (loose: side(from), home: side(to))
        guard let move = LooseMove(parts, from: was.loose, to: was.home) else { return nil }
        var transfer = LooseTransfer(object: object, move: move, opened: opened)
        write((move.loose, move.home), was: was)

        transfer.journal = looseJournal(parts)
        DataLedger.move(transfer.journal, to: object)
        // 3D‑модели предметов объект знает ещё и по связям: по ним их видно в нём самом.
        for entry in transfer.journal where entry.kind == .photoScan {
            guard let item = PhotoScanStore.item(entry.key) else { continue }
            ObjectLinks.shared.link(.photoScan, id: entry.key, to: object, title: item.title)
            transfer.links.append((.photoScan, entry.key))
        }
        if parts.contains(.estimates) {
            for item in looseEstimates {
                ObjectLinks.shared.link(.docEstimate, id: item.id, to: object, title: item.title, subtitle: CalculationEngine.money(item.total))
                transfer.links.append((.docEstimate, item.id))
            }
            for item in looseCalculations {
                ObjectLinks.shared.link(.calculation, id: item.id.uuidString, to: object, title: item.kind.title,
                                        subtitle: item.result.lines.first.map { "\($0.label): \($0.formatted)" })
                transfer.links.append((.calculation, item.id.uuidString))
            }
            transfer.requests = looseRequests.map(\.id)
            for id in transfer.requests { UserDefaults.standard.set(object.uuidString, forKey: "tenderObject." + id) }
        }
        if parts.contains(.works) { transfer.checks = joinChecks(into: object) }

        selectProject(object)
        settle(move, from: loose, to: object)
        return transfer
    }

    /// «Отменить»: вернуть ровно то, что переехало, и открыть то, что было открыто.
    func undoLooseMove(_ transfer: LooseTransfer) {
        let loose = Self.looseWorkID
        guard let from = workspaceSnapshot(loose), let to = workspaceSnapshot(transfer.object) else { return }
        let was = (loose: side(from), home: side(to))
        write(transfer.move.undone(loose: was.loose, home: was.home), was: was)
        // График платежей снова не у объекта — и напоминания о нём тоже.
        if transfer.move.movesPayments { PaymentReminders.sync(object: transfer.object, name: "", stages: [], amounts: []) }
        for link in transfer.links { ObjectLinks.shared.unlink(link.kind, id: link.id) }
        for id in transfer.requests { UserDefaults.standard.removeObject(forKey: "tenderObject." + id) }
        DataLedger.move(transfer.journal, to: loose)
        if let checks = transfer.checks.loose {
            UserDefaults.standard.set(checks, forKey: Self.checksKey(nil))
            UserDefaults.standard.set(transfer.checks.home, forKey: Self.checksKey(transfer.object))
        }
        if let opened = transfer.opened { selectProject(opened) }
        settle(transfer.move, from: transfer.object, to: loose)
    }

    private func side(_ object: ProjectWorkspace) -> LooseMove.Side {
        LooseMove.Side(object: object, purchases: ShoppingListStore().load(object.id.uuidString))
    }

    /// Оба места — на диск. Сначала сами объекты, потом закупка: список лежит отдельным файлом, и последним должен лечь он.
    /// Список объекта не записался — прежний не стираем: покупки останутся там, где были.
    private func write(_ now: (loose: LooseMove.Side, home: LooseMove.Side), was: (loose: LooseMove.Side, home: LooseMove.Side)) {
        var home = now.home.object
        // Кто и когда правил: в общем объекте переехавшее не проиграет слиянию, а отменённое уберётся и у второго человека.
        home.recordChanges(from: was.home.object, plansChanged: true)
        replaceWorkspace(now.loose.object)
        replaceWorkspace(home)
        // «Мой бюджет» уехал — и копия для Siri тоже.
        if home.budgetLimit != was.home.object.budgetLimit {
            for object in [now.loose.object, home] { ObjectBudget.setLimit(object.budgetLimit ?? 0, for: object.id) }
        }
        let lists = ShoppingListStore()
        var sides = [(now.home, was.home), (now.loose, was.loose)]
        // Сначала пишем, потом стираем: туда, куда список приехал, — раньше.
        if now.home.purchases == nil { sides.reverse() }
        for (side, before) in sides where side.purchases != before.purchases {
            guard let list = side.purchases else { lists.delete(side.object.id.uuidString); continue }
            do { try lists.save(list) } catch { storageError = error.localizedDescription; return }
        }
    }

    private func settle(_ move: LooseMove, from old: UUID, to new: UUID) {
        if move.movesPayments { syncAllPaymentReminders() }
        if move.parts.contains(.money) { Self.syncShoppingReminders([old, new]) }
        Task { await PurchaseFacts.shared.refresh(self) }
        DataDeletionCenter.announce()
    }

    /// Напоминание о закупке стоит под номером списка: списки сменились — ставим у обоих мест то, что теперь в списке.
    private static func syncShoppingReminders(_ places: [UUID]) {
        let center = UNUserNotificationCenter.current()
        for place in places {
            let id = "shopping-" + ShoppingListStore.fileName(for: place.uuidString)
            center.removePendingNotificationRequests(withIdentifiers: [id])
            guard let list = ShoppingListStore().load(place.uuidString), let date = list.reminder, date > Date() else { continue }
            let content = UNMutableNotificationContent()
            content.title = list.reminderTitle + (list.title.isEmpty ? "" : " · " + list.title)
            content.body = list.reminderBody()
            guard NotifyPrefs.configure(content, .deliveries, at: date) else { continue }
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        }
    }

    // MARK: Проверки приёмки прежних версий

    private static func checksKey(_ object: UUID?) -> String { "acceptance." + (object?.uuidString ?? "loose") }

    /// Проверки, сделанные без объекта, — к проверкам объекта. Возвращает, что было, — для «Отменить».
    private func joinChecks(into object: UUID) -> (loose: Data?, home: Data?) {
        let defaults = UserDefaults.standard, from = Self.checksKey(nil), to = Self.checksKey(object)
        guard let data = defaults.data(forKey: from), let list = try? JSONDecoder().decode([RecordTree].self, from: data), !list.isEmpty else { return (nil, nil) }
        let mine = defaults.data(forKey: to)
        let known = mine.flatMap { try? JSONDecoder().decode([RecordTree].self, from: $0) } ?? []
        guard let joined = try? JSONEncoder().encode(known + list.filter { !known.contains($0) }) else { return (nil, nil) }
        defaults.set(joined, forKey: to)
        defaults.removeObject(forKey: from)
        return (data, mine)
    }
}
