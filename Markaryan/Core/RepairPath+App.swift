import SwiftUI

// MARK: - Путь, «Дальше» и комнаты объекта — по живым данным приложения
// Расчёты — в RepairPath, NextStep, RoomWorkState, ObjectStart и AppSearch (они без экранов и под тестами); здесь только
// собираем для них данные из хранилища. Экраны зовут эти функции и сами ничего не считают.

extension MaketPath {
    /// Путь открытого объекта.
    @MainActor static func active(_ store: AppStore) -> MaketPath {
        var path = MaketPath(plans: store.floorPlans, tasks: store.projectTasks, milestones: store.milestones,
                             budget: store.budgetItems, works: store.activeWorkspace?.works)
        path.attach(store.activeProjectID ?? AppStore.looseWorkID, store: store)
        return path
    }

    /// Путь любого объекта из списка: открытый — по живым данным, остальные — по сохранённым. Этап в «Моих объектах»
    /// и на «Доме» один и тот же.
    @MainActor static func of(_ workspace: ProjectWorkspace, store: AppStore) -> MaketPath {
        guard workspace.id != store.activeProjectID else { return active(store) }
        var path = MaketPath(workspace: workspace)
        path.attach(workspace.id, store: store)
        return path
    }

    @MainActor private mutating func attach(_ object: UUID, store: AppStore) {
        add(Outside.of(object, store: store))
        if let purchase = PurchaseFacts.shared.byObject[object] {
            purchaseTotal = purchase.total
            purchaseBought = purchase.bought
        }
    }
}

extension MaketPath.Outside {
    /// Сметы по документам, картинки, макет дома и 3D‑модели предметов, привязанные к этому объекту. Раньше считалось чужое:
    /// рендер одного объекта закрывал «Дизайн» у всех, а расчёт плитки — «Смету».
    @MainActor static func of(_ object: UUID, store: AppStore) -> MaketPath.Outside {
        let links = ObjectLinks.shared
        var out = MaketPath.Outside()
        out.estimates = links.items(in: object, kind: .docEstimate).count
        out.pictures = links.items(in: object, kind: .picture).count
        out.houses = links.items(in: object, kind: .houseScan).count
        out.models = links.items(in: object, kind: .photoScan).count
        // Сметы, которые никуда не положили: объект один — значит, они его; работают без объекта — они здесь и лежат.
        let only = store.objects.count == 1 && store.objects.first?.id == object
        if out.estimates == 0, only || object == AppStore.looseWorkID {
            out.estimates = DocEstimateCenter.shared.saved.filter { links.object(of: .docEstimate, id: $0.id) == nil }.count
        }
        return out
    }
}

/// Сколько куплено в закупке каждого объекта. Список лежит файлом: читаем в фоне и держим готовые числа — путь и
/// «Дальше» считаются в `body` и на диск не ходят. Обновить — `.task { await PurchaseFacts.shared.refresh(store) }` на
/// появлении «Дома» и после закупки.
@MainActor final class PurchaseFacts: ObservableObject {
    struct Progress: Equatable {
        var bought: Int
        var total: Int
        var reminder: Date?
    }

    static let shared = PurchaseFacts()
    @Published private(set) var byObject: [UUID: Progress] = [:]
    /// Номер последнего чтения. «Дом» ещё читает списки, а человек уже отметил покупку: раннее чтение, если оно закончилось
    /// позже, не вернёт прежние числа.
    private var lastRead = 0

    /// Для «Ждут вас»: сколько осталось купить и когда напомнить — `store.waiting(in: object, purchase: …)`.
    func waiting(_ object: UUID) -> WaitingSource.Purchase? {
        byObject[object].map { WaitingSource.Purchase(left: max(0, $0.total - $0.bought), reminder: $0.reminder) }
    }

    func refresh(_ store: AppStore) async {
        lastRead += 1
        let read = lastRead
        let ids = Set(store.objects.map(\.id) + [store.activeProjectID ?? AppStore.looseWorkID])
        let found = await Task.detached(priority: .utility) { () -> [UUID: Progress] in
            let io = ShoppingListStore()
            var out: [UUID: Progress] = [:]
            for id in ids {
                guard let list = io.load(id.uuidString), !list.items.isEmpty else { continue }
                let totals = list.totals()
                out[id] = Progress(bought: totals.bought, total: totals.items, reminder: list.reminder)
            }
            return out
        }.value
        guard read == lastRead, found != byObject else { return }
        byObject = found
        // Этап, «Дальше» и слова в шапке экраны берут у хранилища объектов — пусть пересчитают.
        store.objectWillChange.send()
    }
}

extension NextStep.Facts {
    /// Дела открытого объекта.
    @MainActor static func active(_ store: AppStore) -> NextStep.Facts {
        var facts = NextStep.Facts()
        facts.path = MaketPath.active(store)
        facts.plans = store.floorPlans
        facts.tasks = store.projectTasks
        facts.works = store.objectWorks
        facts.cityChosen = store.projectCityOrNil != nil
        return facts
    }
}

extension NextStep {
    /// «Дальше» открытого объекта и сколько ещё срочных дел. Срочное — из «Ждут вас», общего с «Работами».
    @MainActor static func active(_ store: AppStore) -> Choice {
        let urgent = store.waiting(purchase: PurchaseFacts.shared.waiting(store.activeProjectID ?? AppStore.looseWorkID)).filter(\.isPressing)
        return choose(urgent.map { NextStep($0) }, then: Facts.active(store))
    }
}

extension AppSearch {
    /// Один на приложение: язык интерфейса до перезапуска не меняется.
    @MainActor static let shared: AppSearch = {
        SearchCache.translate = { $0.tr }
        return AppSearch(language: AppLanguage.code, translate: { $0.tr })
    }()
}

extension AppStore {
    /// Объекты для списков выбора: без архива. Открытый виден всегда.
    var listedObjects: [ProjectWorkspace] {
        objects.filter { $0.id == activeProjectID || !MaketObjectArchive.shared.contains($0.id) }
    }

    /// Сколько объектов завёл сам человек: пустой объект первого запуска — не в счёт.
    var ownObjects: Int { listedObjects.filter { !isSpare($0) }.count }

    /// Новое название любого объекта, открытого тоже. Другой объект правим в его копии: ради названия на него не
    /// переключаемся.
    func renameObject(_ id: UUID, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, id != Self.looseWorkID else { return }
        if id == activeProjectID {
            if passport.name != clean { passport.name = clean }
        } else if var workspace = workspaceSnapshot(id), workspace.passport.name != clean {
            workspace.passport.name = clean
            // Отметка правки паспорта: при совместном доступе новое название не проиграет слиянию с сервером.
            workspace.touch(ProjectWorkspace.SyncKey.passport)
            replaceWorkspace(workspace, own: true)
        }
    }

    /// Уйти с объекта — его убирают в архив или удаляют: открываем другой, но не из архива; других нет — без объекта.
    func leaveObject(_ id: UUID) {
        guard id == activeProjectID else { return }
        if let next = objects.first(where: { $0.id != id && !MaketObjectArchive.shared.contains($0.id) }) {
            selectProject(next.id)
        } else {
            workWithoutObject()
        }
    }

    /// Убрать в архив — и открытый тоже. Вернуть — `MaketObjectArchive.shared.restore`.
    func archiveObject(_ id: UUID) {
        guard id != Self.looseWorkID else { return }
        leaveObject(id)
        MaketObjectArchive.shared.archive(id)
        TaskCenter.shared.refreshReady()
    }

    /// Удалить объект: месяц лежит в «Удалённом», потом стирается. Чужой доступ закрывает `closeTrashed` — когда «Отменить»
    /// уже не нажать.
    func trashObject(_ id: UUID) {
        guard id != Self.looseWorkID, let target = workspaceSnapshot(id) else { return }
        leaveObject(id)
        RoomRenderJobs.shared.stop(in: target.floorPlans)
        MaketObjectArchive.shared.trash(id)
        BudgetActivityCenter.shared.refresh()
        TaskCenter.shared.refreshReady()
    }

    /// Закрыть другим доступ к удалённому; вернули его, пока видно «Отменить», — ничего не закрываем.
    func closeTrashed(_ id: UUID) {
        guard MaketObjectArchive.shared.isTrashed(id) else { return }
        ObjectSync.closeRemoved(id, name: objectName(id) ?? "")
    }

    /// Чей месяц вышел — стереть со всем своим. Зовут при запуске. Открытый не трогаем: в нём работают — он снова среди своих.
    func emptyExpiredTrash() {
        let archive = MaketObjectArchive.shared, late = ObjectTrash.expired(archive.trashed)
        for id in late {
            archive.restore(id)
            if id != activeProjectID { deleteObject(id) }
        }
        // Приложение закрыли раньше, чем ушло «Отменить»: доступ к удалённому ещё открыт.
        for id in archive.trashed.keys where !late.contains(id) && UndoCenter.shared.current == nil { closeTrashed(id) }
    }

    /// В приложении один объект — пустой и без имени: в шапке вместо имени слова вкладки («С чего начнём?»).
    var isFreshStart: Bool { objects.count <= 1 && (activeWorkspace?.isUnnamed ?? true) && isActiveObjectBlank }

    /// Открытый объект пуст — на «Доме» показываем «С чего начнём?». Список закупки — уже не пусто.
    var isActiveObjectBlank: Bool {
        guard let active = activeWorkspace else { return true }
        return active.isBlank && PurchaseFacts.shared.byObject[active.id] == nil && MaketPath.Outside.of(active.id, store: self).isEmpty
    }

    /// «Новый объект»: пустой безымянный, который приложение завело само, получает это имя, а второй не заводится. Сначала
    /// смотрим открытый, потом остальные — человек мог работать в другом объекте или без объекта. Дальше он такой же, как
    /// только что созданный: тип — по выбору или по названию, вехи и статьи бюджета — по типу.
    @discardableResult
    func startObject(name: String, address: String = "", kind: ProjectKind? = nil, floor: Int? = nil) -> UUID {
        let order = objects.filter { $0.id == activeProjectID } + objects.filter { $0.id != activeProjectID }
        guard let spare = order.first(where: { isSpare($0) }) else {
            return createProject(name: name, address: address, kind: kind, floor: floor)
        }
        selectProject(spare.id)
        let fresh = Self.newWorkspace(name: name, address: address, kind: kind, floor: floor)
        passport = fresh.passport
        milestones = fresh.milestones
        budgetItems = fresh.budgetItems
        kindNotice = nil
        return spare.id
    }

    /// Объект под новое имя, не открывая его: «Новый объект» в списках выбора («В какой объект», «Куда сохранить?»). Пустой
    /// безымянный получает это имя, второй не заводится.
    func namedObject(_ name: String, kind: ProjectKind? = nil) -> UUID {
        guard let spare = objects.first(where: { $0.id != activeProjectID && isSpare($0) }) else { return addObject(name: name, kind: kind) }
        var fresh = Self.newWorkspace(name: name, address: "", kind: kind, floor: nil)
        fresh.id = spare.id
        fresh.touch(ProjectWorkspace.SyncKey.passport)
        replaceWorkspace(fresh)
        return spare.id
    }

    /// Объект ничей: в нём пусто и снаружи — в закупке, приёмке, среди смет и картинок — тоже ничего его нет.
    func isSpare(_ object: ProjectWorkspace) -> Bool {
        guard object.canBecomeNew(outside: MaketPath.Outside.of(object.id, store: self), shared: ObjectSync.code(object.id) != nil),
              ObjectLinks.shared.count(in: object.id) == 0, !MaketObjectArchive.shared.contains(object.id) else { return false }
        let bought = ShoppingListStore().load(object.id.uuidString).map { !$0.items.isEmpty } ?? false
        return !bought && UserDefaults.standard.object(forKey: "acceptance." + object.id.uuidString) == nil
    }
}
