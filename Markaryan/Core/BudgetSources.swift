import Foundation

// MARK: - «В бюджет объекта»: одно место на все экраны
//
// Смета, цена дизайна, материалы комнаты, плитка на стене, документ, выбранный мастер, мебель — каждый экран писал план
// по‑своему: один заменял сумму статьи, другой прибавлял, третий заводил строку. Кухня считалась дважды, а сумма плитки
// пропадала после обновления сметы. Теперь план статьи складывается из долей (`BudgetShare`): повтор того же источника
// заменяет свою долю, комната — свою же часть общей сметы, а вписанное руками молча не стирается — экран спрашивает.
// Только Foundation: проверяется на Linux (Tests/Money).

/// Что переносят в план: источник и суммы по статьям.
struct BudgetTransfer: Equatable {
    enum Scope: Equatable {
        /// Смета на весь объект: по комнатам, дом, документ. Две такие вместе — почти всегда одно и то же дважды.
        case object
        /// Одна комната или её стена: уточняет ту же комнату в смете.
        case room
        /// Отдельная сумма: выбранный мастер.
        case extra
    }

    struct Line: Equatable {
        /// Статья этого объекта.
        var article: String
        var room: String? = nil
        var part: BudgetShare.Part = .all
        var amount: Double
        var covers: Double? = nil
    }

    var source: String
    var scope: Scope
    var lines: [Line]
    /// Номер своей статьи («tender-…»), если сумма живёт отдельной строкой.
    var itemID: String? = nil
    /// Строки прежних версий, которые заменяет этот перенос: номер или его начало с «*».
    var replaces: [String] = []
    /// Сколько от этого источника прежняя версия уже прибавила к плану статьи: эти деньги — его доля, а не вписанное руками.
    var known = 0.0

    var total: Double { lines.reduce(0) { $0 + $1.amount } }

    static let rooms = "rooms"
    static func design(_ room: String) -> String { "design-" + room }
    static func materials(_ room: String) -> String { "materials-" + room }
    static func wall(_ room: String, _ wall: Int) -> String { "wall-\(room)-\(wall)" }
    static func furniture(_ key: String) -> String { "furniture-" + key }
    static func document(_ id: String) -> String { "doc-" + id }
    static func bid(_ id: String) -> String { "bid-" + id }
    static let house = "house"

    /// Одинаковые строки (та же статья, комната и часть) — одной.
    static func joined(_ lines: [Line]) -> [Line] {
        var out: [Line] = []
        var places: [String: Int] = [:]
        for line in lines where line.amount > 0 {
            let key = [line.article, line.room ?? "", line.part.rawValue].joined(separator: "|")
            if let at = places[key] {
                out[at].amount += line.amount
            } else {
                places[key] = out.count
                out.append(line)
            }
        }
        return out
    }

    /// Источник — смета на весь объект.
    static func isObject(_ source: String) -> Bool { source == rooms || source == house || source.hasPrefix("doc-") }
    /// Сумма за весь объект или его большую часть: смета или цена мастера.
    fileprivate static func isWhole(_ source: String) -> Bool { isObject(source) || source.hasPrefix("bid-") }

    /// Комната уточняет план, мастера обычно берут на часть работ — их прибавляем; новая смета заменяет прежнюю.
    fileprivate var suggested: BudgetAnswer { scope == .object ? .replace : .add }
}

/// Ответ человека на вопрос перед переносом.
enum BudgetAnswer: Equatable { case replace, add }

/// О чём спросить перед переносом: в плане уже есть вписанное руками или другая смета на весь объект.
struct BudgetQuestion: Equatable {
    enum Kind: Equatable { case hand, estimate }
    var kind: Kind
    /// План статей, о которых речь: сейчас, если заменить и если прибавить.
    var old: Double
    var replaced: Double
    var added: Double
    /// Что предложить первой кнопкой.
    var suggested: BudgetAnswer
}

// MARK: - План из долей

enum BudgetPlan {
    static let hand = "hand"
    /// Убранные доли помним столько же, сколько надгробия совместного доступа.
    static let memory: TimeInterval = 90 * 24 * 3600

    /// План статьи, целыми рублями.
    static func total(_ shares: [BudgetShare]) -> Double {
        let alive = shares.filter { $0.amount >= SpendBook.noise && $0.amount < SpendBook.limit }
        var sum = alive.reduce(0) { $1.room == nil ? $0 + $1.amount : $0 }
        for list in Dictionary(grouping: alive.filter { $0.room != nil }, by: { $0.room ?? "" }).values { sum += room(list) }
        return sum.rounded()
    }

    /// Одна комната в одной статье: её собственные расчёты заменяют ту же часть общей сметы.
    private static func room(_ list: [BudgetShare]) -> Double {
        let walls = list.filter { $0.covers != nil }, estimate = list.filter { BudgetTransfer.isObject($0.source) }
        let own = list.filter { $0.covers == nil && !BudgetTransfer.isObject($0.source) }
        /// Доли последнего расчёта, где такая часть есть; своих нет — из общей сметы.
        func latest(_ parts: Set<BudgetShare.Part>) -> [BudgetShare] {
            let mine = own.filter { parts.contains($0.part) }
            guard let last = mine.max(by: { $0.at != $1.at ? $0.at < $1.at : $0.source < $1.source })?.source else { return estimate.filter { parts.contains($0.part) } }
            return mine.filter { $0.source == last }
        }
        func sum(_ shares: [BudgetShare]) -> Double { shares.reduce(0) { $0 + $1.amount } }

        let goods = latest([.materials, .walls]), works = latest([.works])
        // Плитка на одной стене заменяет обычную отделку только этой стены.
        let covered = min(1, walls.reduce(0) { $0 + ($1.covers ?? 0) })
        let tiles = sum(walls) - sum(goods.filter { $0.part == .walls }) * covered
        var base = sum(goods) + sum(works)
        // Расчёт одной суммой (цена дизайна из прежней версии): материалы комнаты внутри него уже есть.
        if let whole = own.filter({ $0.part == .all }).max(by: { $0.at < $1.at }) {
            base = max(whole.amount, own.contains { $0.part == .materials || $0.part == .walls } ? sum(goods) : 0)
        }
        return base + tiles + sum(latest([.furniture])) + sum(estimate.filter { $0.part == .all })
    }

    static func key(_ share: BudgetShare) -> String { share.source + "|" + (share.room ?? "") + "|" + share.part.rawValue }

    /// Те же доли; порядок не важен: после обмена с соавтором он другой.
    static func same(_ a: [BudgetShare]?, _ b: [BudgetShare]?) -> Bool {
        func ordered(_ list: [BudgetShare]?) -> [BudgetShare] { (list ?? []).sorted { key($0) < key($1) } }
        return ordered(a) == ordered(b)
    }

    /// «Отменить» перенос: доли как были. Убранные помечаем, а вернувшиеся считаем свежими: у второго участника перенос уже мог
    /// появиться, и при обмене он вернул бы его.
    static func restored(_ was: ProjectBudgetItem, after became: ProjectBudgetItem, now: Date) -> [BudgetShare]? {
        guard !same(was.shares, became.shares) else { return was.shares }
        let old = was.planShares, new = became.planShares
        return old.map { share in
            guard !new.contains(share) else { return share }
            var back = share
            back.at = now
            return back
        } + new.filter { share in !old.contains { key($0) == key(share) } }.map { share in
            BudgetShare(source: share.source, room: share.room, part: share.part, amount: 0, covers: share.covers, at: now)
        }
    }

    /// Доли статьи от двух участников: у каждой — более поздняя. Один вписал план руками, а второй в это время перенёс
    /// смету, не зная об этом, — остаётся более позднее, а не сумма двух планов.
    static func merged(_ mine: [BudgetShare], _ theirs: [BudgetShare]) -> [BudgetShare] {
        var out: [String: BudgetShare] = [:]
        // Время одно, а суммы разные (план прежней версии делили на двух телефонах) — у обоих должна выйти одна и та же.
        for share in theirs + mine { if out[key(share)].map({ (share.at, -share.amount) > ($0.at, -$0.amount) }) ?? true { out[key(share)] = share } }
        for (known, other) in [(mine, theirs), (theirs, mine)] {
            guard let typed = known.first(where: { $0.source == hand && $0.amount > 0 }), !other.contains(where: { $0.source == hand }) else { continue }
            let seen = Dictionary(known.map { (key($0), $0.at) }, uniquingKeysWith: { max($0, $1) })
            // Что второй участник перенёс, не зная о вписанном.
            let news = other.filter { (seen[key($0)] ?? .distantPast) < $0.at }
            guard let last = news.map(\.at).max() else { continue }
            // Проигравшее гаснет временем победителя: при следующем обмене оно не вернётся.
            for share in last > typed.at ? [typed] : news {
                out[key(share)]?.amount = 0
                out[key(share)]?.at = max(last, typed.at)
            }
        }
        return out.values.sorted { ($0.at, key($0)) < ($1.at, key($1)) }
    }
}

extension ProjectBudgetItem {
    /// Доли, если они сходятся с планом. План поправили мимо них (прежняя версия, поле статьи) — всё вписано руками.
    var planShares: [BudgetShare] {
        if let shares, abs(BudgetPlan.total(shares) - planned) < 1 { return shares }
        return planned >= SpendBook.noise ? [BudgetShare(source: BudgetPlan.hand, amount: planned, at: .distantPast)] : []
    }

    /// План вписан руками — целиком или частью.
    var hasHandPlan: Bool { planShares.contains { $0.source == BudgetPlan.hand && $0.amount > 0 } }

    fileprivate mutating func setShares(_ list: [BudgetShare], now: Date) {
        shares = list.filter { $0.amount > 0 || now.timeIntervalSince($0.at) < BudgetPlan.memory }
        planned = BudgetPlan.total(list)
    }

    /// Вписать план руками: прежние доли больше не в счёт.
    mutating func typePlan(_ value: Double, now: Date = Date()) {
        var list = planShares.map { share -> BudgetShare in
            var gone = share
            gone.amount = 0
            gone.at = now
            return gone
        }.filter { $0.source != BudgetPlan.hand }
        list.append(BudgetShare(source: BudgetPlan.hand, amount: value, at: now))
        shares = list
        planned = value
    }
}

// MARK: - Перенос

extension MoneyLedger {
    /// Статья переноса: своя строка, такая же по названию или — новая.
    private func target(_ transfer: BudgetTransfer, _ article: String) -> ProjectBudgetItem? {
        if let own = transfer.itemID { return item(own) }
        let key = ShoppingClassifier.normalized(article)
        return items.first { !$0.id.hasPrefix(SpendBook.paymentPrefix) && ShoppingClassifier.normalized($0.title) == key }
    }

    /// Этот источник уже в плане: повтор только обновляет его долю, спрашивать не о чем.
    private func isKnown(_ source: String, in item: ProjectBudgetItem? = nil) -> Bool {
        (item.map { [$0] } ?? items).contains { $0.planShares.contains { $0.source == source && $0.amount > 0 } }
    }

    /// Сколько уже перенесли из этого источника; nil — ещё не переносили.
    func planned(from source: String) -> Double? {
        let shares = items.flatMap(\.planShares).filter { $0.source == source && $0.amount > 0 }
        return shares.isEmpty ? nil : shares.reduce(0) { $0 + $1.amount }
    }

    /// О чём спросить перед переносом; nil — молча можно.
    func question(_ transfer: BudgetTransfer) -> BudgetQuestion? {
        guard transfer.total >= SpendBook.noise else { return nil }
        var plain = self
        plain.adoptOldPlans(transfer, now: .distantPast)
        let targets = Set(transfer.lines.map(\.article)).compactMap { plain.target(transfer, $0) }
        let typed = targets.contains { $0.hasHandPlan && !plain.isKnown(transfer.source, in: $0) }
        let other = transfer.scope != .room && !plain.isKnown(transfer.source) && plain.items.contains { item in
            item.planShares.contains { $0.amount > 0 && $0.source != transfer.source && BudgetTransfer.isWhole($0.source) }
        }
        guard typed || other else { return nil }
        var replaced = plain, added = plain
        replaced.put(transfer, answer: .replace)
        added.put(transfer, answer: .add)
        // Статьи, которых перенос не касается, в вопросе не нужны.
        let names = Set(targets.map(\.id))
        let rest = plain.items.reduce(0) { sum, item in
            names.contains(item.id) || replaced.item(item.id)?.planned != item.planned || added.item(item.id)?.planned != item.planned ? sum : sum + item.planned
        }
        func plan(_ ledger: MoneyLedger) -> Double { ledger.items.reduce(0) { $0 + $1.planned } - rest }
        // Всё равно выйдет то же самое.
        guard abs(plan(replaced) - plan(plain)) >= 1 || abs(plan(added) - plan(plain)) >= 1 else { return nil }
        return BudgetQuestion(kind: typed ? .hand : .estimate, old: plan(plain), replaced: plan(replaced), added: plan(added), suggested: transfer.suggested)
    }

    /// Перенести в план. Тот же источник второй раз заменяет свою долю; чего в нём больше нет — уходит из плана.
    /// `answer` — что ответил человек на `question`; nil — как обычно: новая смета заменяет прежний план, остальное прибавляется.
    /// Возвращает число статей с суммами этого источника.
    @discardableResult
    mutating func put(_ transfer: BudgetTransfer, answer: BudgetAnswer? = nil, now: Date = Date()) -> Int {
        let lines = transfer.lines.filter { $0.amount.isFinite && $0.amount >= SpendBook.noise && $0.amount < SpendBook.limit }
        guard !lines.isEmpty else { return 0 }
        adoptOldPlans(transfer, now: now)
        let isRepeat = isKnown(transfer.source)
        var fresh: [String: [BudgetShare]] = [:]
        for line in lines {
            guard let id = target(transfer, line.article)?.id ?? newItem(transfer, line.article) else { continue }
            let share = BudgetShare(source: transfer.source, room: line.room, part: line.part, amount: line.amount, covers: line.covers, at: now)
            if let i = fresh[id]?.firstIndex(where: { BudgetPlan.key($0) == BudgetPlan.key(share) }) {
                fresh[id]?[i].amount += share.amount
            } else {
                fresh[id, default: []].append(share)
            }
        }
        for i in items.indices {
            let new = fresh[items[i].id] ?? [], keys = Set(new.map(BudgetPlan.key))
            let here = answer ?? (isKnown(transfer.source, in: items[i]) ? .add : transfer.suggested)
            let everywhere = answer ?? (isRepeat ? .add : transfer.suggested)
            var changed = !new.isEmpty
            let list = items[i].planShares.compactMap { share -> BudgetShare? in
                if keys.contains(BudgetPlan.key(share)) { return nil }
                let isReplaced = !new.isEmpty && here == .replace && share.source == BudgetPlan.hand
                    || transfer.scope != .room && everywhere == .replace && BudgetTransfer.isWhole(share.source)
                guard share.amount > 0, share.source == transfer.source || isReplaced else { return share }
                changed = true
                return BudgetShare(source: share.source, room: share.room, part: share.part, amount: 0, covers: share.covers, at: now)
            }
            guard changed else { continue }
            items[i].setShares(list + new, now: now)
            if let own = transfer.itemID, items[i].id == own, let name = lines.first?.article, name != items[i].title { items[i] = items[i].renamed(name) }
            if !new.isEmpty { items[i].included = true }
        }
        dropBare(transfer)
        return fresh.count
    }

    /// Новая статья для суммы, которой в объекте ещё не было места.
    private mutating func newItem(_ transfer: BudgetTransfer, _ article: String) -> String? {
        let clean = article.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        // Номер — из названия: перенесли двое — статья одна.
        let own = transfer.itemID ?? "plan-" + SpendBook.number("plan", ShoppingClassifier.normalized(clean)).uuidString
        items.append(ProjectBudgetItem(id: index(own) == nil ? own : "plan-" + UUID().uuidString, title: clean))
        return items.last?.id
    }

    /// Строки, которые заводила прежняя версия, — теперь доля их источника.
    private mutating func adoptOldPlans(_ transfer: BudgetTransfer, now: Date) {
        // «Отделка: Кухня» — цена дизайна комнаты: дальше она часть «Отделки», а не вторая кухня.
        for old in items where old.id.hasPrefix("market-") && old.shares == nil && old.planned >= SpendBook.noise {
            let room = String(old.id.dropFirst("market-".count))
            guard let id = items.first(where: { $0.title == "Отделка" })?.id ?? addItem("Отделка"), let to = index(id), let from = index(old.id) else { continue }
            let share = BudgetShare(source: BudgetTransfer.design(room), room: room, amount: old.planned, at: .distantPast)
            items[to].setShares(items[to].planShares.filter { BudgetPlan.key($0) != BudgetPlan.key(share) } + [share], now: now)
            items[from].typeZero()
        }
        if transfer.known >= SpendBook.noise, let line = transfer.lines.first, let id = target(transfer, line.article)?.id, let i = index(id), !isKnown(transfer.source),
           let typed = items[i].planShares.first(where: { $0.source == BudgetPlan.hand }), typed.amount >= transfer.known {
            var rest = typed
            rest.amount -= transfer.known
            let share = BudgetShare(source: transfer.source, room: line.room, part: line.part, amount: transfer.known, covers: line.covers, at: typed.at)
            items[i].setShares(items[i].planShares.filter { $0.source != BudgetPlan.hand } + [rest, share], now: now)
        }
        for mark in transfer.replaces {
            for i in items.indices where items[i].shares == nil && (mark.hasSuffix("*") ? items[i].id.hasPrefix(String(mark.dropLast())) : items[i].id == mark) {
                items[i].typeZero()
            }
        }
        dropBare(transfer)
    }

    /// Строка прежней версии или убранный раздел документа: ни плана, ни трат — не нужна. Статьи, которые завёл человек, и
    /// готовые статьи объекта остаются.
    private mutating func dropBare(_ transfer: BudgetTransfer) {
        items.removeAll { item in
            guard item.shares != nil, item.planned < SpendBook.noise, item.actual < SpendBook.noise, !money.spends.contains(where: { $0.itemID == item.id }) else { return false }
            return ["plan-", "market-", "estimate-", "tender-"].contains { item.id.hasPrefix($0) } || transfer.replaces.contains(item.id)
        }
    }
}

extension ProjectBudgetItem {
    fileprivate func renamed(_ title: String) -> ProjectBudgetItem {
        ProjectBudgetItem(id: id, title: title, planned: planned, actual: actual, included: included, shares: shares)
    }

    /// Плана здесь больше нет: он ушёл в другую статью.
    fileprivate mutating func typeZero() {
        planned = 0
        shares = []
    }

    /// Копия объекта: у комнат новые номера.
    mutating func renameRooms(_ map: [String: String]) {
        guard let list = shares else { return }
        shares = list.compactMap { share in
            guard let room = share.room else { return share }
            // Комнаты в копии нет — её сумма остаётся, но уже без имени.
            guard let next = map[room] else { return share }
            var out = share
            out.room = next
            out.source = share.source.replacingOccurrences(of: room, with: next)
            return out
        }
    }
}
