import Foundation

// MARK: - «Без объекта» → объект: переезжает всё сделанное, а не одни комнаты
// Человек поработал без объекта, завёл квартиру и нажал «Перенести». Раньше уезжали только комнаты, а фото, задачи, траты
// с чеками и закупка оставались в «Без объекта», куда больше не зайти.
// Правила:
// • всё, что снято и записано в комнате, едет вместе с ней; фото — вместе с записью, где оно стоит;
// • суммы одинаковых статей складываются; та же смета в обоих местах второй раз план не прибавляет;
// • у объекта своё не меняется: график платежей и «Мой бюджет» переезжают, только если своих ещё нет;
// • «Отменить» убирает ровно то, что переехало, — сделанное после остаётся.
// Работы и деньги переносим деревом записей: уедет и то, что в них добавят следующие версии.
// Чистый Foundation, проверяется тестами (Tests/HomeRecords). Живые данные — в LooseMove+App.swift.

struct LooseMove {
    /// Галочка листа «Перенести в объект».
    enum Part: String, CaseIterable, Identifiable, Sendable {
        case rooms, photos, works, money, estimates, files

        var id: String { rawValue }
        /// Русский ключ.
        var title: String {
            switch self {
            case .rooms: return "Комнаты"
            case .photos: return "Фото"
            case .works: return "Работы и задачи"
            case .money: return "Деньги и закупка"
            case .estimates: return "Сметы и расчёты"
            case .files: return "Рендеры и модели"
            }
        }
        /// Ролик `shelf-<clip>`.
        var clip: String {
            switch self {
            case .rooms: return "apartment"
            case .photos: return "photo"
            case .works: return "hammer"
            case .money: return "pay"
            case .estimates: return "smeta"
            case .files: return "render"
            }
        }
    }

    /// Рабочее место и его список закупки (он лежит отдельным файлом).
    struct Side {
        var object: ProjectWorkspace
        var purchases: ShoppingList?
    }

    let parts: Set<Part>
    private let looseBefore: Side
    private let homeBefore: Side
    /// Что осталось без объекта и каким стал объект.
    private(set) var loose: Side
    private(set) var home: Side

    /// Номера переехавших записей и сколько прибавили к статьям, которые в объекте уже были.
    private var moved = Set<String>()
    private var added: [String: (planned: Double, actual: Double)] = [:]
    private var marks: [RecordTree] = []
    /// График платежей переехал целиком.
    private(set) var movesPayments = false

    /// nil — записи не прочитались: тогда не трогаем ничего.
    init?(_ parts: Set<Part>, from loose: Side, to home: Side) {
        guard loose.object.id != home.object.id,
              let works = RecordTree(loose.object.works ?? ObjectWorks()), let homeWorks = RecordTree(home.object.works ?? ObjectWorks()),
              let money = RecordTree(loose.object.money ?? ObjectMoney()), let homeMoney = RecordTree(home.object.money ?? ObjectMoney()) else { return nil }
        self.parts = parts
        looseBefore = loose
        homeBefore = home
        self.loose = loose
        self.home = home
        let from = loose.object
        let rooms = Set(from.floorPlans.map(\.id.uuidString))
        let takesRooms = parts.contains(.rooms), takesMoney = parts.contains(.money)

        // Работы: записи комнаты — вместе с комнатой, остальные — по своей галочке.
        let fresh = home.object.works?.isEmpty ?? true
        let book = works.split { record in
            if let room = record["roomID"]?.text, rooms.contains(room) { return takesRooms }
            // Отметки этапов без номера: в объект, где работы уже ведут, чужие не подмешиваем.
            return parts.contains(.works) && (record["id"] != nil || fresh)
        }
        // Деньги: у объекта свой график платежей — чужой остаётся вместе со своими оплатами.
        let stages = from.paymentStages ?? []
        let staying = Set((home.object.paymentStages ?? []).isEmpty ? [] : stages.map(\.id.uuidString))
        let purse = money.split { record in takesMoney && !(record["stageID"]?.text.map(staying.contains) ?? false) }

        // Дела комнаты — вместе с комнатой, остальные — по своей галочке.
        let tasks = from.tasks.filter { task in task.roomID.map { rooms.contains($0.uuidString) } == true ? takesRooms : parts.contains(.works) }
        let going = Set(tasks.map(\.id))
        func shots(_ goes: Bool) -> [String] { from.tasks.filter { going.contains($0.id) == goes }.compactMap { $0.photo?.uuidString } }

        // Фото: сначала те, на которые ссылаются записи.
        let used = book.moved.texts.union(purse.moved.texts).union(shots(true)), kept = book.left.texts.union(purse.left.texts).union(shots(false))
        let photos = from.projectPhotos.filter { photo in
            let id = photo.id.uuidString
            if used.contains(id) { return true }
            if let room = photo.roomID?.uuidString, rooms.contains(room) { return takesRooms }
            return parts.contains(.photos) && !kept.contains(id)
        }
        self.home.object.projectPhotos = Self.woven(photos, into: home.object.projectPhotos, by: \.createdAt)
        take(photos.map(\.id.uuidString))
        self.loose.object.projectPhotos.removeAll { moved.contains($0.id.uuidString) }

        if takesRooms { moveRooms() }
        let people = moveTeam(adds: parts.contains(.works))
        move(tasks)
        guard let articles = takesMoney ? moveMoney(staying: staying, left: purse.left, people: people) : [:] else { return nil }

        // Человек, который в команде объекта уже есть, и статья с тем же названием — под их номерами.
        let names = people.merging(articles) { a, _ in a }
        guard put(works: book, into: homeWorks, names: names), put(money: purse, into: homeMoney, names: names) else { return nil }
    }

    private mutating func take(_ ids: [String]) { moved.formUnion(ids) }

    /// Новые записи — среди своих по дате, новые выше; порядок прежних не меняется.
    private static func woven<T>(_ list: [T], into home: [T], by date: (T) -> Date) -> [T] {
        list.reduce(into: home) { out, item in out.insert(item, at: out.firstIndex { date($0) < date(item) } ?? out.count) }
    }

    // MARK: Комнаты, люди, дела

    private mutating func moveRooms() {
        let plans = loose.object.floorPlans, ids = plans.map(\.id.uuidString)
        // Уровень цен и свои цены считали сметы этих комнат. Других комнат в объекте нет — пусть и суммы останутся прежними.
        if home.object.floorPlans.isEmpty, home.object.priceSettings == nil { home.object.priceSettings = loose.object.priceSettings }
        loose.object.handWorks(of: Set(plans.map(\.id)), to: &home.object)
        home.object.floorPlans += plans
        loose.object.floorPlans = []
        take(ids)
        for id in ids {
            guard let works = loose.object.roomWorks?[id] else { continue }
            home.object.roomWorks = (home.object.roomWorks ?? [:]).merging([id: works]) { _, new in new }
            loose.object.roomWorks?[id] = nil
        }
    }

    /// Команда. Возвращает номера тех, кто в объекте уже есть: старый → тамошний.
    private mutating func moveTeam(adds: Bool) -> [String: String] {
        func plain(_ text: String?) -> String { (text ?? "").lowercased().filter { $0.isLetter || $0.isNumber } }
        var known: [String: String] = [:], arriving: [ObjectTeamMember] = []
        let team = home.object.team ?? []
        for member in loose.object.team ?? [] {
            let name = plain(member.name), phone = plain(member.phone)
            let same = team.first { mine in
                if mine.id == member.id { return true }
                if let contact = mine.contactID, contact == member.contactID { return true }
                return !name.isEmpty && plain(mine.name) == name && mine.role == member.role && plain(mine.phone) == phone
            }
            if let same { known[member.id.uuidString] = same.id.uuidString } else { arriving.append(member) }
        }
        guard adds else { return known }
        if !arriving.isEmpty { home.object.team = team + arriving }
        take(arriving.map(\.id.uuidString))
        loose.object.team = nil
        return known
    }

    private mutating func move(_ tasks: [ProjectTask]) {
        let from = loose.object
        home.object.tasks = Self.woven(tasks, into: home.object.tasks, by: \.createdAt)
        take(tasks.map(\.id.uuidString))
        loose.object.tasks.removeAll { moved.contains($0.id.uuidString) }
        guard parts.contains(.works) else { return }
        home.object.diary = Self.woven(from.diary, into: home.object.diary, by: \.date)
        home.object.checklistDone.formUnion(from.checklistDone)
        take(from.diary.map(\.id.uuidString))
        loose.object.diary = []
        loose.object.checklistDone = []
    }

    // MARK: Деньги

    /// Статьи, график платежей, «Мой бюджет», закупка. Возвращает новые номера статей: старый → тот, что в объекте; nil —
    /// список закупки не прочитался.
    private mutating func moveMoney(staying: Set<String>, left: RecordTree, people: [String: String]) -> [String: String]? {
        var names: [String: String] = [:]
        // Оплаты оставшегося графика стоят в обычных статьях — в них и остаются.
        let held = left.sums(of: "amount", by: "itemID")
        var rest: [ProjectBudgetItem] = []
        for var line in loose.object.budgetItems {
            if line.id.hasPrefix(ProjectWorkspace.paymentBudgetPrefix), staying.contains(String(line.id.dropFirst(ProjectWorkspace.paymentBudgetPrefix.count))) {
                rest.append(line)
                continue
            }
            if let sum = held[line.id], abs(sum) > 0.005 {
                var kept = line
                (kept.planned, kept.actual) = (0, sum)
                rest.append(kept)
                line.actual = max(0, line.actual - sum)
            }
            let id = put(line)
            if id != line.id { names[line.id] = id }
        }
        loose.object.budgetItems = rest

        if staying.isEmpty, let stages = loose.object.paymentStages, !stages.isEmpty {
            home.object.paymentStages = stages.map { stage in
                var next = stage
                if let id = stage.payeeID.flatMap({ people[$0.uuidString] }) { next.payeeID = UUID(uuidString: id) }
                return next
            }
            home.object.paymentContractSum = loose.object.paymentContractSum
            loose.object.paymentStages = nil
            loose.object.paymentContractSum = nil
            movesPayments = true
        }
        if (home.object.budgetLimit ?? 0) <= 0, let limit = loose.object.budgetLimit, limit > 0 {
            home.object.budgetLimit = limit
            loose.object.budgetLimit = nil
        }
        if let list = loose.purchases, !list.items.isEmpty {
            guard let joined = Self.joined(list, into: home.purchases, for: home.object) else { return nil }
            home.purchases = joined
            loose.purchases = nil
        }
        return names
    }

    /// Статья в объекте: такая же есть — суммы складываются, нет — новая в конце. Возвращает её номер.
    private mutating func put(_ line: ProjectBudgetItem) -> String {
        func plain(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        /// «budget-…» — обычная статья; у статьи сметы, запроса цен или платежа номер — от них.
        func isPlain(_ id: String) -> Bool { id.hasPrefix("budget-") }
        let same = home.object.budgetItems.firstIndex { mine in
            guard plain(mine.title) == plain(line.title), mine.included == line.included else { return false }
            return mine.id == line.id || (isPlain(mine.id) && isPlain(line.id))
        }
        if let same {
            var mine = home.object.budgetItems[same]
            // Раздел той же сметы в обоих местах — это один и тот же план.
            let planned = isPlain(line.id) ? line.planned : max(0, line.planned - mine.planned)
            mine.planned += planned
            mine.actual += line.actual
            home.object.budgetItems[same] = mine
            let before = added[mine.id] ?? (0, 0)
            added[mine.id] = (before.planned + planned, before.actual + line.actual)
            return mine.id
        }
        var next = line
        if home.object.budgetItems.contains(where: { $0.id == line.id }) {
            next = ProjectBudgetItem(id: "budget-" + UUID().uuidString, title: line.title, planned: line.planned, actual: line.actual, included: line.included)
        }
        home.object.budgetItems.append(next)
        take([next.id])
        return next.id
    }

    // MARK: Работы и чеки

    private mutating func put(works book: (moved: RecordTree, left: RecordTree), into homeBook: RecordTree, names: [String: String]) -> Bool {
        guard !book.moved.records.isEmpty else { return true }
        guard let all: ObjectWorks = homeBook.joined(book.moved.renamed(names).numbered(after: homeBook)).value(), let left: ObjectWorks = book.left.value() else { return false }
        remember(book.moved)
        home.object.works = all
        loose.object.works = left.isEmpty ? nil : left
        return true
    }

    private mutating func put(money book: (moved: RecordTree, left: RecordTree), into homeBook: RecordTree, names: [String: String]) -> Bool {
        guard !book.moved.records.isEmpty else { return true }
        guard let all: ObjectMoney = homeBook.joined(book.moved.renamed(names)).value(), let left: ObjectMoney = book.left.value() else { return false }
        remember(book.moved)
        home.object.money = all
        loose.object.money = left.isEmpty ? nil : left
        return true
    }

    private mutating func remember(_ book: RecordTree) {
        take(book.records.compactMap { $0["id"]?.text })
        marks += book.records.filter { $0["id"] == nil }
    }

    // MARK: Закупка

    /// Списки вместе: одинаковая позиция одна, купленное и нужное в ней складываются. nil — позиции не прочитались.
    static func joined(_ list: ShoppingList, into home: ShoppingList?, for object: ProjectWorkspace) -> ShoppingList? {
        guard var out = home, !out.items.isEmpty else {
            var whole = list
            whole.projectKey = object.id.uuidString
            whole.title = home?.title ?? object.displayName
            return whole
        }
        for item in list.items {
            guard let at = out.items.firstIndex(where: { $0.key == item.key }) else { out.items.append(item); continue }
            guard let one = joined(item, into: out.items[at], reserves: (list.reservePercent / 100, out.reservePercent / 100)) else { return nil }
            out.items[at] = one
        }
        for source in list.sources where !out.sources.contains(where: { $0.key == source.key }) { out.sources.append(source) }
        out.dismissed.merge(list.dismissed) { mine, _ in mine }
        out.dismissedSuggestions += list.dismissedSuggestions.filter { !out.dismissedSuggestions.contains($0) }
        out.requests += list.requests
        // Найденные цены магазинов оплачены — остаются из обоих списков.
        out.shops = ShopPriceBook.merged(out.shops, list.shops)
        out.reminder = out.reminder ?? list.reminder
        out.updatedAt = max(out.updatedAt, list.updatedAt)
        return out
    }

    private static func joined(_ item: ShoppingItem, into mine: ShoppingItem, reserves: (Double, Double)) -> ShoppingItem? {
        guard let a = RecordTree(mine), let b = RecordTree(item), var out: ShoppingItem = a.summed(b, ["quantity", "fixedPacks"]).value() else { return nil }
        // Фасовка бывает разной: две канистры по 10 л — это четыре по 5 л.
        let ratio = item.packs(of: mine)
        // Один и тот же расчёт в обоих списках — количество по вкладам, а не вдвое больше.
        if !out.contributions.isEmpty { out.recalculate() }
        // Количество поправлено руками хотя бы в одном списке — складываем то, что показано.
        if mine.manualCount != nil || item.manualCount != nil { out.manualCount = mine.buyCount(reserve: reserves.1) + item.buyCount(reserve: reserves.0) * ratio }
        out.status = mine.status == item.status ? mine.status : .needed
        out.boughtCount = mine.boughtCount + item.boughtCount * ratio
        out.plannedPrice = mine.plannedPrice ?? item.plannedPrice.map { $0 / ratio }
        out.actualPrice = mine.actualPrice ?? item.actualPrice.map { $0 / ratio }
        let paid = (mine.actualPrice ?? 0) * mine.boughtCount + (item.actualPrice ?? 0) * item.boughtCount
        if mine.actualPrice != nil, item.actualPrice != nil, out.boughtCount > 0 { out.actualPrice = paid / out.boughtCount }
        // Записанное в «Потрачено» — покупками обеих позиций.
        var both = mine
        both.addRecorded(from: item)
        (out.recorded, out.spentRecorded) = (both.recorded, both.spentRecorded)
        out.note = mine.note == item.note || item.note.isEmpty ? mine.note : [mine.note, item.note].filter { !$0.isEmpty }.joined(separator: " · ")
        return out
    }
}

// MARK: - «Отменить»

extension LooseMove {
    /// Вернуть переехавшее. `loose` и `home` — какими они стали к этой минуте: сделанное после переноса остаётся на месте.
    func undone(loose now: Side, home here: Side) -> (loose: Side, home: Side) {
        var back = here, out = now
        let before = looseBefore.object
        func gone(_ id: UUID) -> Bool { moved.contains(id.uuidString) }

        back.object.floorPlans.removeAll { gone($0.id) }
        back.object.projectPhotos.removeAll { gone($0.id) }
        back.object.tasks.removeAll { gone($0.id) }
        back.object.diary.removeAll { gone($0.id) }
        for id in moved { back.object.roomWorks?[id] = nil }
        if back.object.roomWorks?.isEmpty == true { back.object.roomWorks = homeBefore.object.roomWorks }
        if parts.contains(.works) {
            back.object.checklistDone.subtract(before.checklistDone.subtracting(homeBefore.object.checklistDone))
            back.object.team?.removeAll { gone($0.id) }
            if back.object.team?.isEmpty == true { back.object.team = homeBefore.object.team }
        }
        let settled = home.object.priceSettings != homeBefore.object.priceSettings && back.object.priceSettings == home.object.priceSettings
        back.object.handWorks(of: Set(before.floorPlans.map(\.id).filter(gone)), to: &out.object)
        if settled { back.object.priceSettings = homeBefore.object.priceSettings }

        back.object.budgetItems.removeAll { moved.contains($0.id) }
        for index in back.object.budgetItems.indices {
            guard let sum = added[back.object.budgetItems[index].id] else { continue }
            back.object.budgetItems[index].planned = max(0, back.object.budgetItems[index].planned - sum.planned)
            back.object.budgetItems[index].actual = max(0, back.object.budgetItems[index].actual - sum.actual)
        }
        if movesPayments {
            back.object.paymentStages = homeBefore.object.paymentStages
            back.object.paymentContractSum = homeBefore.object.paymentContractSum
            out.object.paymentStages = before.paymentStages
            out.object.paymentContractSum = before.paymentContractSum
        }
        if home.object.budgetLimit != homeBefore.object.budgetLimit {
            if back.object.budgetLimit == home.object.budgetLimit { back.object.budgetLimit = homeBefore.object.budgetLimit }
            out.object.budgetLimit = before.budgetLimit
        }

        if let tree = back.object.works.flatMap({ RecordTree($0) }), let works: ObjectWorks = tree.without(moved, marks).value() {
            back.object.works = works.isEmpty ? homeBefore.object.works : works
        }
        if let tree = back.object.money.flatMap({ RecordTree($0) }), let money: ObjectMoney = tree.without(moved, marks).value() {
            back.object.money = money.isEmpty ? homeBefore.object.money : money
        }

        out.object.floorPlans = restored(before.floorPlans, now.object.floorPlans) { $0.id.uuidString }
        out.object.projectPhotos = restored(before.projectPhotos, now.object.projectPhotos) { $0.id.uuidString }
        out.object.tasks = restored(before.tasks, now.object.tasks) { $0.id.uuidString }
        out.object.diary = restored(before.diary, now.object.diary) { $0.id.uuidString }
        if parts.contains(.works) {
            out.object.checklistDone.formUnion(before.checklistDone)
            out.object.team = before.team
        }
        if parts.contains(.money) { out.object.budgetItems = before.budgetItems + now.object.budgetItems.filter { line in !before.budgetItems.contains { $0.id == line.id } } }
        if parts.contains(.rooms), let works = before.roomWorks { out.object.roomWorks = (now.object.roomWorks ?? [:]).merging(works) { mine, _ in mine } }
        out.object.works = refilled(before.works, now.object.works) ?? now.object.works
        out.object.money = refilled(before.money, now.object.money) ?? now.object.money

        if home.purchases != homeBefore.purchases {
            back.purchases = here.purchases == home.purchases ? homeBefore.purchases : here.purchases.map(unjoined)
            // Успели завести без объекта новый список — прежний складываем с ним.
            if let old = looseBefore.purchases { out.purchases = now.purchases.map { Self.joined($0, into: old, for: out.object) ?? old } ?? old }
        }
        return (out, back)
    }

    /// Список как был: переехавшие записи — на прежних местах; новое, что появилось без объекта после, — в конце.
    private func restored<T>(_ before: [T], _ now: [T], key: (T) -> String) -> [T] {
        let current = Dictionary(now.map { (key($0), $0) }, uniquingKeysWith: { first, _ in first })
        let known = Set(before.map(key))
        return before.compactMap { current[key($0)] ?? (moved.contains(key($0)) ? $0 : nil) } + now.filter { !known.contains(key($0)) }
    }

    private func refilled<T: Codable>(_ before: T?, _ now: T?) -> T? {
        guard let before, let old = RecordTree(before) else { return nil }
        guard let now, let fresh = RecordTree(now) else { return before }
        return old.joined(fresh).value()
    }

    /// Закупку объекта успели поправить: убираем только переехавшие позиции, а сложенные — как были у объекта.
    private func unjoined(_ list: ShoppingList) -> ShoppingList {
        var out = list
        let mine = homeBefore.purchases?.items ?? []
        let arrived = Set((looseBefore.purchases?.items ?? []).map(\.key))
        out.items = list.items.compactMap { item in arrived.contains(item.key) ? mine.first { $0.key == item.key } : item }
        return out
    }
}

// MARK: - Что переедет

extension LooseMove {
    /// Что лежит «Без объекта» — по строке на галочку.
    struct Contents: Equatable {
        var rooms = 0, roomPhotos = 0, roomTasks = 0, roomRemarks = 0
        var photos = 0
        var tasks = 0, diary = 0, jobs = 0, remarks = 0, reports = 0, acts = 0
        var spent = 0.0, receipts = 0, purchases = 0, payments = 0
        var estimates = 0, calculations = 0, requests = 0
        var files = 0

        init() {}

        init(_ side: Side, estimates: Int = 0, calculations: Int = 0, requests: Int = 0, files: Int = 0) {
            let object = side.object, plans = Set(object.floorPlans.map(\.id))
            func inRoom(_ id: UUID?) -> Bool { id.map(plans.contains) ?? false }
            rooms = plans.count
            roomPhotos = object.projectPhotos.filter { inRoom($0.roomID) }.count
            photos = object.projectPhotos.count - roomPhotos
            roomTasks = object.tasks.filter { inRoom($0.roomID) }.count
            tasks = object.tasks.count - roomTasks
            diary = object.diary.count
            if let book = object.works {
                roomRemarks = book.remarks.filter { inRoom($0.roomID) }.count
                remarks = book.remarks.count - roomRemarks
                jobs = book.schedule.count
                reports = book.reports.count
                acts = book.acts.filter { !inRoom($0.roomID) }.count
            }
            spent = object.budgetItems.reduce(0) { $0 + $1.actual }
            receipts = object.money?.receipts.count ?? 0
            purchases = side.purchases?.items.count ?? 0
            payments = object.paymentStages?.count ?? 0
            (self.estimates, self.calculations, self.requests, self.files) = (estimates, calculations, requests, files)
        }

        var isEmpty: Bool { Part.allCases.allSatisfy { line($0) == nil } }

        /// «комнат: 2 · фото: 9 · замечаний: 3»; nil — такого нет, строку не показываем.
        func line(_ part: Part) -> String? {
            func count(_ key: String, _ n: Int) -> String? { n > 0 ? String(format: key.tr, n) : nil }
            let bits: [String?]
            switch part {
            case .rooms: bits = [count("комнат: %lld", rooms), count("фото: %lld", roomPhotos), count("задач: %lld", roomTasks), count("замечаний: %lld", roomRemarks)]
            case .photos: bits = [count("фото: %lld", photos)]
            case .works:
                bits = [count("задач: %lld", tasks), count("записей в дневнике: %lld", diary), count("работ в графике: %lld", jobs),
                        count("замечаний: %lld", remarks), count("отчётов: %lld", reports), count("актов приёмки: %lld", acts)]
            case .money:
                bits = [spent >= 1 ? String(format: "потрачено: %@".tr, CalculationEngine.money(spent)) : nil, count("чеков: %lld", receipts),
                        count("покупок: %lld", purchases), count("платежей: %lld", payments)]
            case .estimates: bits = [count("смет: %lld", estimates), count("расчётов: %lld", calculations), count("запросов цен: %lld", requests)]
            case .files: bits = [count("файлов: %lld", files)]
            }
            let words = bits.compactMap { $0 }
            return words.isEmpty ? nil : words.joined(separator: " · ")
        }

        /// Галочки, которые стоит показать.
        var parts: [Part] { Part.allCases.filter { line($0) != nil } }

        /// «Переедут: комнат: 2 · фото: 14 · потрачено: 42 000 ₽ · смет: 1» — по отмеченному; пусто — нечего.
        func summary(_ parts: Set<Part>) -> String {
            let words = self.parts.filter(parts.contains).compactMap(line).joined(separator: " · ")
            return words.isEmpty ? "" : String(format: "Переедут: %@".tr, words)
        }
    }
}

// MARK: - Записи деревом

/// Записи работ, денег и покупок такими, как они лежат в файле объекта: чтобы перенести, знать каждое поле не нужно.
enum RecordTree: Codable, Equatable {
    case null, flag(Bool), number(Double), string(String), list([RecordTree]), fields([String: RecordTree])

    init(from decoder: Decoder) throws {
        let box = try decoder.singleValueContainer()
        if box.decodeNil() { self = .null; return }
        if let value = try? box.decode(Bool.self) { self = .flag(value); return }
        if let value = try? box.decode(Double.self) { self = .number(value); return }
        if let value = try? box.decode(String.self) { self = .string(value); return }
        if let value = try? box.decode([RecordTree].self) { self = .list(value); return }
        self = .fields(try box.decode([String: RecordTree].self))
    }

    func encode(to encoder: Encoder) throws {
        var box = encoder.singleValueContainer()
        switch self {
        case .null: try box.encodeNil()
        case .flag(let value): try box.encode(value)
        case .number(let value): try box.encode(value)
        case .string(let value): try box.encode(value)
        case .list(let value): try box.encode(value)
        case .fields(let value): try box.encode(value)
        }
    }

    init?<T: Encodable>(_ value: T) {
        guard let data = try? JSONEncoder().encode(value), let tree = try? JSONDecoder().decode(RecordTree.self, from: data) else { return nil }
        self = tree
    }

    func value<T: Decodable>() -> T? { (try? JSONEncoder().encode(self)).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }

    subscript(_ key: String) -> RecordTree? { if case .fields(let all) = self { return all[key] } else { return nil } }
    var text: String? { if case .string(let value) = self { return value } else { return nil } }
    private var amount: Double? { if case .number(let value) = self { return value } else { return nil } }

    /// Все записи всех списков книги.
    var records: [RecordTree] {
        guard case .fields(let all) = self else { return [] }
        return all.values.flatMap { tree -> [RecordTree] in if case .list(let list) = tree { return list } else { return [] } }
    }

    /// Все строки внутри: по ним видно, на какие фото ссылаются записи.
    var texts: Set<String> {
        switch self {
        case .string(let value): return [value]
        case .list(let list): return list.reduce(into: []) { $0.formUnion($1.texts) }
        case .fields(let all): return all.values.reduce(into: []) { $0.formUnion($1.texts) }
        default: return []
        }
    }

    /// Разложить списки книги: что едет и что остаётся. Остальные поля — в обеих частях.
    func split(_ goes: (RecordTree) -> Bool) -> (moved: RecordTree, left: RecordTree) {
        guard case .fields(let all) = self else { return (self, self) }
        var moved = all, left = all
        for (key, tree) in all {
            guard case .list(let list) = tree else { continue }
            moved[key] = .list(list.filter(goes))
            left[key] = .list(list.filter { !goes($0) })
        }
        return (.fields(moved), .fields(left))
    }

    /// Дописать записи другой книги, каких здесь ещё нет; счётчики — больший.
    func joined(_ other: RecordTree) -> RecordTree {
        guard case .fields(var out) = self, case .fields(let more) = other else { return self }
        for (key, tree) in more {
            switch (out[key], tree) {
            case (.list(let mine)?, .list(let list)):
                let ids = Set(mine.compactMap { $0["id"]?.text })
                out[key] = .list(mine + list.filter { record in record["id"]?.text.map { !ids.contains($0) } ?? !mine.contains(record) })
            case (.number(let mine)?, .number(let value)): out[key] = .number(max(mine, value))
            case (nil, _), (.null?, _): out[key] = tree
            default: break
            }
        }
        return .fields(out)
    }

    /// Убрать записи с этими номерами и отметки без номера.
    func without(_ ids: Set<String>, _ marks: [RecordTree]) -> RecordTree {
        split { record in record["id"]?.text.map(ids.contains) ?? marks.contains(record) }.left
    }

    /// Старые номера → новые, где бы они ни стояли.
    func renamed(_ names: [String: String]) -> RecordTree {
        guard !names.isEmpty else { return self }
        switch self {
        case .string(let value): return .string(names[value] ?? value)
        case .list(let list): return .list(list.map { $0.renamed(names) })
        case .fields(let all): return .fields(all.mapValues { $0.renamed(names) })
        default: return self
        }
    }

    /// Номера замечаний: занятый в объекте получает приезжее — прежний мог уже уйти мастеру.
    func numbered(after home: RecordTree) -> RecordTree {
        guard case .fields(var out) = self, case .list(var list)? = out["remarks"], case .list(let mine)? = home["remarks"] else { return self }
        func number(_ record: RecordTree) -> Double { record["number"]?.amount ?? 0 }
        var taken = Set(mine.map(number))
        var highest: Double = home["lastNumber"]?.amount ?? 0
        for record in mine + list { highest = max(highest, number(record)) }
        var next = highest + 1
        for index in list.indices {
            guard case .fields(var record) = list[index], !taken.insert(number(list[index])).inserted else { continue }
            record["number"] = .number(next)
            list[index] = .fields(record)
            next += 1
        }
        out["remarks"] = .list(list)
        return .fields(out)
    }

    /// Суммы поля `key` по значению `group`.
    func sums(of key: String, by group: String) -> [String: Double] {
        records.reduce(into: [:]) { out, record in
            if let name = record[group]?.text, let sum = record[key]?.amount { out[name, default: 0] += sum }
        }
    }

    /// Две одинаковые позиции — одной: названные числа и вклады складываются, списки — вместе, остальное — своё.
    func summed(_ other: RecordTree, _ keys: Set<String>) -> RecordTree {
        guard case .fields(var out) = self, case .fields(let more) = other else { return self }
        for (key, tree) in more {
            switch (out[key], tree) {
            case (.number(let mine)?, .number(let value)) where keys.contains(key): out[key] = .number(mine + value)
            case (.list(let mine)?, .list(let list)): out[key] = .list(mine + list.filter { !mine.contains($0) })
            case (.fields(let mine)?, .fields(let values)):
                guard values.values.allSatisfy({ $0.amount != nil }) else { continue }
                // Один и тот же источник в обоих списках — это один и тот же расчёт, а не вдвое больше.
                out[key] = .fields(mine.merging(values) { a, b in .number(max(a.amount ?? 0, b.amount ?? 0)) })
            case (nil, _), (.null?, _): out[key] = tree
            default: break
            }
        }
        return .fields(out)
    }
}
