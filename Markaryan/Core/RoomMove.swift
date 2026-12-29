import Foundation

// MARK: - Перенос комнаты в другой объект — вместе со всем, что к ней относится
//
// Раньше переезжали только размеры и дизайн: фото, замечания, акт и задачи оставались в прежнем объекте и пропадали вместе
// с ним. Теперь едет всё, что привязано к комнате, а «Отменить» возвращает каждую запись на своё место.
// Файлы на месте, меняются записи. Копия файла — только у фото, которое нужно обоим объектам: снимок комнаты в отчёте за
// день (отчёт остаётся) или общий вид, на который ссылается её замечание.
// Только Foundation: проверяется тестами (Tests/Room/Sync). Прогулки, закупка и сохранение — RoomMove+App.swift.

/// Комната переехала: что уехало вместе с ней и как было — по этому работает «Отменить».
struct RoomMove {
    /// Сколько у комнаты своего — для вопроса перед переносом.
    struct Count: Equatable {
        var photos = 0, remarks = 0, acts = 0
        /// Задачи и работы графика.
        var tasks = 0

        var isEmpty: Bool { self == Count() }
        static func + (a: Count, b: Count) -> Count {
            Count(photos: a.photos + b.photos, remarks: a.remarks + b.remarks, acts: a.acts + b.acts, tasks: a.tasks + b.tasks)
        }
    }

    let room: UUID
    let source: UUID
    let target: UUID
    fileprivate(set) var count = Count()
    /// Копии фото, которые больше никому не нужны: их файлы можно стереть.
    fileprivate(set) var spareFiles: [String] = []
    /// Что переехало.
    fileprivate var moved = Set<String>()
    /// Каким по счёту что стояло в прежнем объекте.
    fileprivate var places: [String: Int] = [:]
    /// Прежние номера замечаний: занятый в новом объекте номер меняется.
    fileprivate var numbers: [UUID: Int] = [:]
    /// Задачи, которые называли комнату только словами, и к чему они были привязаны. В новом объекте они привязаны к ней по
    /// номеру: там может быть ещё одна кухня.
    fileprivate var links: [UUID: UUID?] = [:]
    /// Мастера, чьи работы уехали: их записали в команду нового объекта, чтобы было кому дать ссылку.
    fileprivate var people = Set<UUID>()
    /// Что в новом объекте числилось за этой комнатой и до переноса: она там уже бывала. «Отменить» это не забирает.
    fileprivate var earlier = Set<String>()

    /// Что относится к этой комнате и только к ней. Для вопроса — без переноса.
    static func count(_ room: UUID, in object: ProjectWorkspace) -> Count {
        var source = object, target = ProjectWorkspace()
        return perform(room, from: &source, to: &target) { _ in nil }?.count ?? Count()
    }

    /// Перенести комнату; `everything` — вместе с её фото, замечаниями, актами, задачами, работами графика и строкой бюджета.
    /// nil — комнаты здесь нет или там она уже есть. `copy` делает копию файла фото и возвращает её имя (nil — не вышло).
    static func perform(_ room: UUID, from source: inout ProjectWorkspace, to target: inout ProjectWorkspace, everything: Bool = true,
                        at now: Date = Date(), copy: (String) -> String?) -> RoomMove? {
        let rooms = RoomTasks.Rooms(source.floorPlans.map { (id: $0.id, name: $0.name) })
        /// Дело только про эту комнату. «Обои в кухне и спальне» остаётся: оно и про другую.
        func only(_ text: String, _ link: UUID?) -> Bool { everything && RoomTasks.rooms(text: text, link: link, in: rooms) == [room] }
        let earlier = records(of: room, in: target)
        var move = carry(room, from: &source, to: &target, records: everything, at: now, copy: copy,
                         task: { only($0.title + " " + $0.notes, $0.roomID) }, job: { $0.kind == .work && only($0.place + " " + $0.title, nil) })
        move?.earlier = earlier
        return move
    }

    /// «Отменить»: комната и всё, что с ней уехало, — на прежние места; что успело измениться, вернётся изменённым.
    /// Возвращает копии фото, которые больше не нужны; nil — в новом объекте комнаты уже нет.
    func undo(from target: inout ProjectWorkspace, to source: inout ProjectWorkspace, at now: Date = Date(), copy: (String) -> String?) -> [String]? {
        guard target.id == self.target, source.id == self.source else { return nil }
        let before = source
        // Своё у нового объекта узнаём не по словам: «Плитка, кухня» могла быть в нём и раньше.
        guard let back = Self.carry(room, from: &target, to: &source, records: true, except: earlier, at: now, copy: copy,
                                    task: { moved.contains($0.id.uuidString) || $0.roomID == room }, job: { moved.contains($0.id.uuidString) }) else { return nil }
        for index in source.tasks.indices {
            if let link = links[source.tasks[index].id] { source.tasks[index].roomID = link }
        }
        source.floorPlans.settle(back.moved, places) { $0.id.uuidString }
        source.tasks.settle(back.moved, places) { $0.id.uuidString }
        source.projectPhotos.settle(back.moved, places) { $0.id.uuidString }
        source.budgetItems.settle(back.moved, places) { $0.id }
        if var works = source.works {
            for index in works.remarks.indices {
                guard let number = numbers[works.remarks[index].id], !works.remarks.contains(where: { $0.number == number }) else { continue }
                works.remarks[index].number = number
            }
            works.schedule.settle(back.moved, places) { $0.id.uuidString }
            works.remarks.settle(back.moved, places) { $0.id.uuidString }
            works.checks.settle(back.moved, places) { $0.id.uuidString }
            works.scans.settle(back.moved, places) { $0.id.uuidString }
            works.acts.settle(back.moved, places) { $0.id.uuidString }
            works.handovers.settle(back.moved, places, id: Self.handed)
            source.works = works
        }
        source.recordChanges(from: before, plansChanged: true, at: now)
        // Мастера приехали с комнатой и никому здесь больше не нужны — уезжают с ней.
        let crowd = target, busy = Self.references(target.works).union(Self.references(target.tasks))
        target.team?.removeAll { people.contains($0.id) && !busy.contains($0.id) }
        if crowd.team != target.team { target.recordChanges(from: crowd, plansChanged: false, at: now) }
        return back.spareFiles
    }

    // MARK: Сам перенос

    /// `except` — записи, которые остаются, хоть и числятся за комнатой.
    private static func carry(_ room: UUID, from source: inout ProjectWorkspace, to target: inout ProjectWorkspace, records: Bool, except: Set<String> = [],
                              at now: Date, copy: (String) -> String?, task: (ProjectTask) -> Bool, job: (WorkItem) -> Bool) -> RoomMove? {
        guard source.id != target.id, let index = source.floorPlans.firstIndex(where: { $0.id == room }),
              !target.floorPlans.contains(where: { $0.id == room }) else { return nil }
        let oldSource = source, oldTarget = target
        var move = RoomMove(room: room, source: source.id, target: target.id)
        move.remember(source)

        let key = room.uuidString
        target.floorPlans.append(source.floorPlans.remove(at: index))
        move.moved.insert(key)
        if let works = source.roomWorks?[key] {
            source.roomWorks?[key] = nil
            if source.roomWorks?.isEmpty == true { source.roomWorks = nil }
            target.roomWorks = (target.roomWorks ?? [:]).merging([key: works]) { $1 }
        }
        source.handWorks(of: [room], to: &target)
        if records {
            var tasks = source.tasks.filter { task($0) && !except.contains($0.id.uuidString) }
            let going = Set(tasks.map(\.id))
            source.tasks.removeAll { going.contains($0.id) }
            for index in tasks.indices where tasks[index].roomID != room {
                move.links[tasks[index].id] = .some(tasks[index].roomID)
                tasks[index].roomID = room
            }
            target.tasks.insert(contentsOf: tasks, at: 0)

            var book = source.works ?? ObjectWorks()
            // Как после любой правки: пустые черновики актов не храним — их и не обещаем, а акт, подписанный в прошлой версии,
            // застывает с прежними номерами замечаний, а не с теми, что они получат на новом месте.
            book.tidy()
            var part = book.take(room: room)
            let stay = part.take(except)
            book.remarks += stay.remarks
            book.checks += stay.checks
            book.scans += stay.scans
            book.acts += stay.acts
            part.schedule = book.schedule.filter(job)
            book.schedule.removeAll(where: job)
            // Сданное мастером по ссылке — вместе со своей работой или задачей: иначе из «Ждут вас» пропало бы «Примите работу».
            let jobs = going.union(part.schedule.map(\.id))
            part.handovers = book.handovers.filter { jobs.contains($0.id) }
            book.handovers.removeAll { jobs.contains($0.id) }
            source.works = book == ObjectWorks() ? nil : book
            if part != ObjectWorks() {
                var home = target.works ?? ObjectWorks()
                home.join(part)
                home.schedule += part.schedule
                home.handovers += part.handovers.filter { home.handover($0.id) == nil }
                target.works = home
            }
            move.carryPeople(from: source, to: &target, needed: Self.references(part.schedule).union(Self.references(part.handovers)).union(Self.references(part.remarks)))
            let carried = [tasks.map(\.id), part.schedule.map(\.id)] + part.recordIDs
            for ids in carried { move.moved.formUnion(ids.map(\.uuidString)) }
            move.moved.formUnion(part.handovers.map(handed))
            move.numbers = Dictionary(part.remarks.map { ($0.id, $0.number) }, uniquingKeysWith: { first, _ in first })
            move.count = Count(remarks: part.remarks.count, acts: part.acts.count, tasks: tasks.count + part.schedule.count)
            move.carryBudget(from: &source.budgetItems, to: &target.budgetItems)
            move.carryShares(from: &source.budgetItems, to: &target.budgetItems, at: now)
            move.carryPhotos(from: &source, to: &target, needed: references(part).union(references(tasks)), except: except, copy: copy)
        }
        source.recordChanges(from: oldSource, plansChanged: true, at: now)
        target.recordChanges(from: oldTarget, plansChanged: true, at: now)
        return move
    }

    /// Мастера уехавших работ — копией: в прежнем объекте у них есть и другие дела. Тот же телефон там уже записан — второго не заводим.
    private mutating func carryPeople(from source: ProjectWorkspace, to target: inout ProjectWorkspace, needed: Set<UUID>) {
        let there = target.team ?? [], phones = Set(there.compactMap(\.phone).filter { !$0.isEmpty })
        let going = (source.team ?? []).filter { member in
            needed.contains(member.id) && !there.contains { $0.id == member.id } && !(member.phone.map(phones.contains) ?? false)
        }.map { member in
            var copy = member
            // Кому открыт новый объект, телефонов мастеров не давали.
            copy.shared = false
            return copy
        }
        guard !going.isEmpty else { return }
        target.team = there + going
        people = Set(going.map(\.id))
    }

    /// Строка бюджета самой комнаты («Отделка: Кухня»): план едет с ней, потраченное остаётся там, где потратили.
    private mutating func carryBudget(from source: inout [ProjectBudgetItem], to target: inout [ProjectBudgetItem]) {
        for var line in source where line.id.contains(room.uuidString) && line.planned > 0 {
            if line.actual > 0, let index = source.firstIndex(where: { $0.id == line.id }) { source[index].planned = 0 } else { source.removeAll { $0.id == line.id } }
            line.actual = 0
            if let index = target.firstIndex(where: { $0.id == line.id }) { target[index].planned += line.planned } else { target.append(line) }
            moved.insert(line.id)
        }
    }

    /// Доли комнаты в общих статьях («Отделка» = кухня + гостиная) едут с ней. Статью в новом объекте ищем по названию, нет
    /// такой — заводим; опустевшая заведённая так же статья уходит.
    private mutating func carryShares(from source: inout [ProjectBudgetItem], to target: inout [ProjectBudgetItem], at now: Date) {
        func copy(_ share: BudgetShare, _ amount: Double, _ at: Date) -> BudgetShare {
            BudgetShare(source: share.source, room: share.room, part: share.part, amount: amount, covers: share.covers, at: at)
        }
        for index in source.indices.reversed() {
            let list = source[index].planShares, going = list.filter { $0.room == room.uuidString && $0.amount > 0 }.sorted { $0.at < $1.at }
            guard !going.isEmpty else { continue }
            let title = source[index].title, name = ShoppingClassifier.normalized(title), keys = Set(going.map(BudgetPlan.key))
            source[index].shares = list.map { going.contains($0) ? copy($0, 0, now) : $0 }
            source[index].planned = BudgetPlan.total(source[index].shares ?? [])
            if source[index].planned < SpendBook.noise, source[index].actual < SpendBook.noise, source[index].id.hasPrefix(BudgetPlan.itemPrefix) {
                moved.insert(source.remove(at: index).id)
            }
            let place = target.firstIndex { !$0.id.hasPrefix(SpendBook.paymentPrefix) && ShoppingClassifier.normalized($0.title) == name } ?? target.count
            if place == target.count {
                let id = BudgetPlan.itemPrefix + SpendBook.number("plan", name).uuidString
                target.append(ProjectBudgetItem(id: id, title: title))
            }
            // Порядок расчётов прежний, а время — новое: комната могла уезжать и отсюда, тогда её доли здесь погашены.
            var shares = target[place].planShares.filter { !keys.contains(BudgetPlan.key($0)) }
            for (step, share) in going.enumerated() { shares.append(copy(share, share.amount, now.addingTimeInterval(Double(step) / 1000))) }
            target[place].shares = shares
            target[place].planned = BudgetPlan.total(shares)
        }
    }

    /// Фото комнаты и снимки без комнаты, на которые ссылаются её замечания. Фото, нужное и тем, кто остался (отчёту за
    /// день, акту на весь объект, чеку), остаётся там копией; чужое фото, нужное уехавшим, едет копией.
    private mutating func carryPhotos(from source: inout ProjectWorkspace, to target: inout ProjectWorkspace, needed: Set<UUID>, except: Set<String>,
                                      copy: (String) -> String?) {
        var rest = source
        (rest.projectPhotos, rest.floorPlans, rest.stamps, rest.deletedIDs) = ([], [], nil, nil)
        let kept = Self.references(rest)
        var stay: [ProjectPhoto] = [], arrive: [ProjectPhoto] = []
        for photo in source.projectPhotos {
            let own = photo.roomID == room || (photo.roomID == nil && needed.contains(photo.id))
            if own && !except.contains(photo.id.uuidString) {
                moved.insert(photo.id.uuidString)
                count.photos += 1
                arrive.append(photo)
                if kept.contains(photo.id), let file = copy(photo.filename) { stay.append(photo.loose(file)) }
            } else {
                stay.append(photo)
                if needed.contains(photo.id), !target.projectPhotos.contains(where: { $0.id == photo.id }), let file = copy(photo.filename) {
                    arrive.append(photo.loose(file))
                }
            }
        }
        source.projectPhotos = stay
        // Там уже есть копия этого снимка — остаётся тот, что знает свою комнату.
        for photo in arrive {
            guard let index = target.projectPhotos.firstIndex(where: { $0.id == photo.id }) else { continue }
            let own = target.projectPhotos[index]
            let better = own.roomID == nil && photo.roomID != nil
            spareFiles.append(better ? own.filename : photo.filename)
            if better { target.projectPhotos[index] = photo }
        }
        let known = Set(target.projectPhotos.map(\.id))
        target.projectPhotos.insert(contentsOf: arrive.filter { !known.contains($0.id) }, at: 0)
    }

    private mutating func remember(_ object: ProjectWorkspace) {
        let works = object.works ?? ObjectWorks()
        let lists = [object.floorPlans.map(\.id), object.tasks.map(\.id), object.projectPhotos.map(\.id), works.schedule.map(\.id)]
        for list in lists + works.recordIDs { for (place, id) in list.enumerated() { places[id.uuidString] = place } }
        for (place, item) in works.handovers.enumerated() { places[Self.handed(item)] = place }
        for (place, line) in object.budgetItems.enumerated() { places[line.id] = place }
    }

    /// Номер у сданного — тот же, что у самой работы: среди записей переноса он со своей приставкой.
    private static func handed(_ item: Handover) -> String { WorksKey.handover + item.id.uuidString }

    /// Записи объекта, привязанные к комнате по номеру.
    private static func records(of room: UUID, in object: ProjectWorkspace) -> Set<String> {
        var works = object.works ?? ObjectWorks()
        let part = works.take(room: room)
        var ids = object.tasks.filter { $0.roomID == room }.map(\.id)
        ids += object.projectPhotos.filter { $0.roomID == room }.map(\.id)
        ids += part.recordIDs.flatMap { $0 }
        return Set(ids.map(\.uuidString))
    }

    /// На что ссылается запись: все номера в ней. Новые списки и поля найдутся сами.
    static func references<T: Encodable>(_ value: T) -> Set<UUID> {
        guard let data = try? JSONEncoder().encode([value]), let json = try? JSONSerialization.jsonObject(with: data) else { return [] }
        var found = Set<UUID>()
        func walk(_ node: Any) {
            if let text = node as? String {
                if text.utf8.count == 36, let id = UUID(uuidString: text) { found.insert(id) }
            } else if let list = node as? [Any] {
                list.forEach(walk)
            } else if let object = node as? [String: Any] {
                object.values.forEach(walk)
            }
        }
        walk(json)
        return found
    }
}

extension ProjectWorkspace {
    /// Свои работы и материалы стен — строки сметы этих комнат — в смету другого объекта.
    mutating func handWorks(of rooms: Set<UUID>, to other: inout ProjectWorkspace) {
        guard let works = priceSettings?.takeWorks(of: rooms), !works.isEmpty else { return }
        var settings = other.priceSettings ?? ObjectPriceSettings()
        works.forEach { settings.put($0) }
        other.priceSettings = settings
        // Ничего, кроме этих строк, в настройках не было — как до них.
        if priceSettings == ObjectPriceSettings() { priceSettings = nil }
    }
}

private extension ProjectPhoto {
    /// Тот же снимок своим файлом и без комнаты: в этом объекте её нет.
    func loose(_ file: String) -> ProjectPhoto {
        var copy = self
        (copy.filename, copy.roomID, copy.wall) = (file, nil, nil)
        return copy
    }
}

private extension Array {
    /// Вернувшиеся записи — на прежние места: перед первой из тех, что стояли после них.
    mutating func settle(_ back: Set<String>, _ places: [String: Int], id: (Element) -> String) {
        let returned = filter { back.contains(id($0)) && places[id($0)] != nil }.sorted { places[id($0)] ?? 0 < places[id($1)] ?? 0 }
        guard !returned.isEmpty else { return }
        let ids = Set(returned.map(id))
        removeAll { ids.contains(id($0)) }
        for item in returned {
            let place = places[id(item)] ?? 0
            insert(item, at: firstIndex { (places[id($0)] ?? -1) > place } ?? endIndex)
        }
    }
}

// MARK: Записи комнаты в «Работах»
// Вынуть и принять записи комнаты — `ObjectWorks.take(room:)` и `join` (RoomAcceptance.swift).

private extension ObjectWorks {
    /// Номера записей приёмки: замечания, проверки, сканы после ремонта, акты.
    var recordIDs: [[UUID]] { [remarks.map(\.id), checks.map(\.id), scans.map(\.id), acts.map(\.id)] }

    /// Вынуть записи с этими номерами.
    mutating func take(_ ids: Set<String>) -> ObjectWorks {
        guard !ids.isEmpty else { return ObjectWorks() }
        var part = ObjectWorks()
        part.remarks = remarks.filter { ids.contains($0.id.uuidString) }
        part.checks = checks.filter { ids.contains($0.id.uuidString) }
        part.scans = scans.filter { ids.contains($0.id.uuidString) }
        part.acts = acts.filter { ids.contains($0.id.uuidString) }
        remarks.removeAll { ids.contains($0.id.uuidString) }
        checks.removeAll { ids.contains($0.id.uuidString) }
        scans.removeAll { ids.contains($0.id.uuidString) }
        acts.removeAll { ids.contains($0.id.uuidString) }
        return part
    }
}

// MARK: Материалы комнаты в закупке

extension ShoppingList {
    /// Ключ комнаты в источниках списка.
    static func roomKey(_ room: UUID) -> String { "room-" + room.uuidString }

    /// Комната переехала — её материалы переходят в список другого объекта вместе с отметками «куплено» и ценами: расчёт комнаты, плитка
    /// каждой стены, примерка на фото. false — материалов у неё не было.
    @discardableResult
    mutating func handOver(room: UUID, to other: inout ShoppingList, now: Date = Date()) -> Bool {
        let marks = dismissed.keys.compactMap { $0.split(separator: "|").first.map(String.init) }
        let keys = Set(items.flatMap(\.contributions.keys) + marks).filter { Self.room(of: $0) == room }
        return keys.sorted().reduce(false) { moved, key in handOver(source: key, to: &other, now: now) || moved }
    }

    /// У позиции на несколько комнат уезжает только доля этой: купленное остаётся там, где купили.
    private mutating func handOver(source key: String, to other: inout ShoppingList, now: Date) -> Bool {
        let going = items.filter { $0.contributions[key] != nil }, marks = dismissed.filter { $0.key.hasPrefix(key + "|") }
        guard !going.isEmpty || !marks.isEmpty else { return false }
        let source = sources.first { $0.key == key }
        for item in going {
            guard let share = item.contributions[key] else { continue }
            if item.contributions.count == 1 {
                remove(item.id, now: now)
                other.receive(item, share: share, of: key)
            } else {
                var rest = item
                rest.contributions[key] = nil
                rest.recalculate()
                update(rest, now: now)
                other.receive(item.part(share, of: key), share: share, of: key)
            }
        }
        // Найденные для этих материалов цены магазинов оплачены — нужны и там.
        other.shops = ShopPriceBook.merged(other.shops, shops.only(Set(going.map(\.key))), now: now)
        // Убранное человеком из этой комнаты там тоже само не появится.
        for mark in dismissed.keys where mark.hasPrefix(key + "|") { dismissed[mark] = nil }
        other.dismissed.merge(marks) { $1 }
        sources.removeAll { $0.key == key }
        if let source, !other.sources.contains(where: { $0.key == key }), other.items.contains(where: { $0.contributions[key] != nil }) { other.sources.append(source) }
        (updatedAt, other.updatedAt) = (now, now)
        return true
    }

    /// Куплено и записано в другом объекте: деньги остались там, здесь — одной записью «не записывать», чтобы не предложить
    /// их второй раз.
    private static func elsewhere(_ list: [ShoppingRecorded]) -> [ShoppingRecorded] {
        guard let last = list.map(\.at).max() else { return [] }
        return [ShoppingRecorded(purchase: nil, count: list.reduce(0) { $0 + $1.count }, amount: list.reduce(0) { $0 + $1.amount }, at: last)]
    }

    /// Такая позиция здесь уже есть — складываем нужное и купленное; иначе — как приехала. Фасовка бывает разной: две
    /// канистры по 10 л — это четыре по 5 л, и цена у них своя, а потраченное от переезда не меняется.
    private mutating func receive(_ item: ShoppingItem, share: Double, of key: String) {
        var item = item
        item.setRecorded(Self.elsewhere(item.allRecorded))
        guard let index = items.firstIndex(where: { $0.key == item.key }) else {
            var next = item
            if items.contains(where: { $0.id == item.id }) { next.id = UUID() }
            items.append(next)
            return
        }
        var own = items[index]
        let ratio = item.packs(of: own)
        let bought = own.isBought || item.isBought, spent = own.spent + item.spent
        let records = own.allRecorded, foreign = item.recorded.map { ShoppingRecorded(purchase: nil, count: $0.count * ratio, amount: $0.amount, at: $0.at) }
        // Число вписали руками хоть в одной — складываем то, что собирались купить; иначе считает расчёт.
        let typed = own.custom || own.manualCount != nil || item.manualCount != nil
        var count = own.buyCount(reserve: reserve) + item.buyCount(reserve: reserve) * ratio
        if own.package != nil || own.fixedPacks != nil { count = (count - 1e-6).rounded(.up) }
        own.custom = false
        own.contributions[key] = share
        own.recalculate()
        own.manualCount = typed ? count : nil
        own.boughtCount += item.boughtCount * ratio
        own.setRecorded(records.filter { $0.purchase != nil } + Self.elsewhere(records.filter { $0.purchase == nil } + foreign))
        own.actualPrice = own.actualPrice ?? item.actualPrice.map { $0 / ratio }
        own.plannedPrice = own.plannedPrice ?? item.plannedPrice.map { $0 / ratio }
        // Покупали по разным ценам — средняя.
        if spent > 0, own.boughtCount > 1e-9, abs(own.spent - spent) >= 0.01 { own.actualPrice = spent / own.boughtCount }
        own.boughtAt = own.boughtAt ?? item.boughtAt
        own.barcodes += item.barcodes.filter { !own.barcodes.contains($0) }
        if own.note.isEmpty { own.note = item.note }
        if item.reserveIncluded != true { own.reserveIncluded = nil }
        if bought { own.status = own.boughtCount + 1e-9 >= own.buyCount(reserve: reserve) ? .bought : .needed }
        items[index] = own
    }
}

private extension ShoppingItem {
    /// Доля одной комнаты — отдельной позицией: её ещё предстоит купить.
    func part(_ share: Double, of source: String) -> ShoppingItem {
        var part = ShoppingItem(key: key, name: name, unit: unit, quantity: quantity, contributions: [source: share], package: package,
                                fixedPacks: fixedPacks, packLabel: packLabel, stage: stage, section: section, plannedPrice: plannedPrice,
                                note: note, norm: norm, addedAt: addedAt, storeName: storeName, productURL: productURL, article: article,
                                reserveIncluded: reserveIncluded)
        part.recalculate()
        return part
    }
}
