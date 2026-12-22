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
    /// Сметы по документам, картинки и макет дома, привязанные к этому объекту. Раньше считалось чужое: рендер одного
    /// объекта закрывал «Дизайн» у всех, а расчёт плитки — «Смету».
    @MainActor static func of(_ object: UUID, store: AppStore) -> MaketPath.Outside {
        let links = ObjectLinks.shared
        var out = MaketPath.Outside()
        out.estimates = links.items(in: object, kind: .docEstimate).count
        out.pictures = links.items(in: object, kind: .picture).count
        out.houses = links.items(in: object, kind: .houseScan).count
        // Сметы, сделанные до привязки к объектам: объект один — значит, они его.
        if out.estimates == 0, store.objects.count == 1, store.objects.first?.id == object {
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

    func refresh(_ store: AppStore) async {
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
        if found != byObject { byObject = found }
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
        facts.purchaseReminder = PurchaseFacts.shared.byObject[store.activeProjectID ?? AppStore.looseWorkID]?.reminder
        let stages = store.paymentStages
        let amounts = PaymentStage.amounts(stages, total: store.paymentContractSum)
        for (index, stage) in stages.enumerated() where store.paymentPaid(stage) == nil {
            facts.payments.append(NextStep.Payment(id: stage.id, title: stage.title, payee: stage.payee,
                                                   amount: index < amounts.count ? amounts[index] : 0, due: stage.due))
        }
        return facts
    }
}

extension NextStep {
    /// «Дальше» открытого объекта и сколько ещё срочных дел.
    @MainActor static func active(_ store: AppStore) -> Choice { choose(Facts.active(store)) }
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
            replaceWorkspace(workspace)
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
        leaveObject(id)
        MaketObjectArchive.shared.archive(id)
    }

    /// В приложении один объект — пустой и без имени: в шапке вместо имени слова вкладки («С чего начнём?»).
    var isFreshStart: Bool { objects.count <= 1 && (activeWorkspace?.isUnnamed ?? true) && isActiveObjectBlank }

    /// Открытый объект пуст — на «Доме» показываем «С чего начнём?».
    var isActiveObjectBlank: Bool {
        guard let active = activeWorkspace else { return true }
        return active.isBlank && MaketPath.Outside.of(active.id, store: self).isEmpty
    }

    /// «Новый объект»: открытый ещё пуст и без имени — называем его и продолжаем в нём, а не заводим второй.
    @discardableResult
    func startObject(name: String, address: String = "", kind: ProjectKind? = nil, floor: Int? = nil) -> UUID {
        guard inObject, let active = activeWorkspace,
              active.canBecomeNew(outside: MaketPath.Outside.of(active.id, store: self), shared: ObjectSync.code(active.id) != nil) else {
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
