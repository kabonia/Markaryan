import Foundation

// MARK: - Правки денег объекта: статьи, траты, чеки и платежи меняются вместе
//
// Сумма статьи (`ProjectBudgetItem.actual`) и список трат сходятся всегда: сумма = внесённое раньше + чеки прежних версий +
// записи. Поэтому складывают и вычитают только здесь, а экран, голос и Siri зовут готовые действия (MoneyLedger+App.swift).
// Любое действие отменяется одинаково — `undoing(from:to:)`. Только Foundation: проверяется на Linux (Tests/Money).

struct MoneyLedger: Equatable {
    var items: [ProjectBudgetItem]
    var money: ObjectMoney

    init(items: [ProjectBudgetItem], money: ObjectMoney = ObjectMoney()) {
        self.items = items
        self.money = money
    }

    // MARK: Прочитать

    func index(_ itemID: String) -> Int? { items.firstIndex { $0.id == itemID } }
    func item(_ itemID: String) -> ProjectBudgetItem? { items.first { $0.id == itemID } }
    func spend(_ id: UUID) -> SpendRecord? { money.spends.first { $0.id == id } }
    func receipt(_ id: UUID) -> ReceiptRecord? { money.receipts.first { $0.id == id } }

    /// Траты статьи, новые первыми; в конце — внесённое раньше одной суммой.
    func lines(_ itemID: String) -> [SpendLine] {
        item(itemID).map { SpendBook.lines(itemID: itemID, actual: $0.actual, money: money) } ?? []
    }

    /// Строка общего списка трат: статья и сама трата.
    struct Row: Identifiable, Equatable {
        let item: ProjectBudgetItem
        let line: SpendLine
        var id: String { item.id + line.id }
    }

    /// Траты всех статей, новые первыми; без даты — в конце. `withRest` — и «внесено раньше одной суммой».
    func rows(withRest: Bool = true) -> [Row] {
        items.flatMap { item in lines(item.id).filter { withRest || $0.origin != .rest }.map { Row(item: item, line: $0) } }
            .sorted { SpendBook.newer($0.line.record, $1.line.record) }
    }

    /// Траты одного дня — «Сегодня · 35 740 ₽»; без даты — отдельной кучкой в конце.
    struct Day: Identifiable, Equatable {
        /// Начало дня; nil — без даты.
        let date: Date?
        var rows: [Row]
        var total: Double { rows.reduce(0) { $0 + $1.line.record.amount } }
        var id: Double { date?.timeIntervalSinceReferenceDate ?? -.infinity }
    }

    /// Строки (новые первыми) по дням.
    static func days(_ rows: [Row], calendar: Calendar = .current) -> [Day] {
        var out: [Day] = []
        for row in rows {
            let day = row.line.record.date.map { calendar.startOfDay(for: $0) }
            if out.last?.date == day, !out.isEmpty { out[out.count - 1].rows.append(row) } else { out.append(Day(date: day, rows: [row])) }
        }
        return out
    }

    /// Доля на круге «На что ушло».
    struct Share: Identifiable, Equatable {
        /// nil — «Остальное»: все статьи, что не поместились.
        let item: ProjectBudgetItem?
        let actual: Double
        let planned: Double
        var id: String { item?.id ?? "rest" }
    }

    /// Самые большие статьи, остальные — одной долей «Остальное». Ничего не потрачено — пусто.
    func shares(limit: Int = 4) -> [Share] {
        let big = items.filter { $0.included && $0.actual > 0 }.sorted { a, b in a.actual == b.actual ? a.id < b.id : a.actual > b.actual }
        let all = big.map { Share(item: $0, actual: $0.actual, planned: $0.planned) }
        guard all.count > limit else { return all }
        let rest = all.dropFirst(limit - 1)
        return Array(all.prefix(limit - 1)) + [Share(item: nil, actual: rest.reduce(0) { $0 + $1.actual }, planned: rest.reduce(0) { $0 + $1.planned })]
    }

    /// Покупка или платёж целиком: записи с одним номером.
    func purchase(_ id: UUID) -> SpendPurchase? {
        let records = money.linkedSpends.filter { $0.purchaseID == id }
        return records.isEmpty ? nil : SpendPurchase(id: id, records: records)
    }

    /// Обычные статьи: без «Оплата по договору: …».
    private var articles: [ProjectBudgetItem] { items.filter { !$0.id.hasPrefix(SpendBook.paymentPrefix) } }

    /// Статья для покупки или фразы — из статей этого объекта; nil — по словам не понять.
    func article(for name: String, stage: ShoppingStage? = nil) -> String? {
        let list = articles
        return PurchaseArticle.title(for: name, stage: stage, in: list.filter(\.included).map(\.title), spare: list.filter { !$0.included }.map(\.title))
    }

    /// Ближайшая статья этого объекта к названной голосом: «Коробка» в квартире — «Черновые работы».
    func article(like title: String) -> String {
        let list = articles
        return PurchaseArticle.resolve(title, in: list.filter(\.included).map(\.title), spare: list.filter { !$0.included }.map(\.title))
    }

    // MARK: Траты

    /// Изменить сумму статьи. Ниже нуля не уходит (возврат больше потраченного) — вернётся то, что изменилось на деле.
    @discardableResult
    private mutating func shift(_ itemID: String, by delta: Double) -> Double {
        guard let i = index(itemID), delta.isFinite else { return 0 }
        let before = items[i].actual
        items[i].actual = max(0, SpendBook.rounded(before + delta))
        // Статья выключена из расчёта, а деньги в неё пишут — снова считаем, иначе трата пропала бы из «Потрачено».
        if delta > 0, !items[i].included { items[i].included = true }
        return SpendBook.rounded(items[i].actual - before)
    }

    /// Убрать из статьи сумму записи (самой записи в списке уже нет).
    private mutating func withdraw(_ record: SpendRecord) {
        trimRefunds(record.itemID, SpendBook.rounded(record.amount + shift(record.itemID, by: -record.amount)))
    }

    /// Покупку убрали или уменьшили, а возврат по ней остался: вычитать его больше не из чего — запись возврата становится
    /// меньше, как и при самой записи. Иначе эта разница всплыла бы строкой «Внесено раньше одной суммой».
    private mutating func trimRefunds(_ itemID: String, _ excess: Double) {
        var excess = excess
        let refunds = money.spends.indices.filter { money.spends[$0].itemID == itemID && money.spends[$0].amount < 0 }
        for i in refunds.sorted(by: { SpendBook.newer(money.spends[$0], money.spends[$1]) }) where excess >= 0.01 {
            let part = min(excess, -money.spends[i].amount)
            money.spends[i].amount = SpendBook.rounded(money.spends[i].amount + part)
            excess = SpendBook.rounded(excess - part)
        }
    }

    /// Новая сумма записи `at` — и статьи вместе с ней. Возврат вычитается, сколько есть; обычная трата — ровно как вписали.
    private mutating func resize(_ at: Int, to amount: Double) {
        let old = money.spends[at], target = SpendBook.rounded(amount)
        let asked = SpendBook.rounded(target - old.amount), applied = shift(old.itemID, by: asked)
        money.spends[at].amount = target < 0 ? SpendBook.rounded(old.amount + applied) : target
        if target >= 0 { trimRefunds(old.itemID, SpendBook.rounded(applied - asked)) }
    }

    /// Записи, от которых ничего не осталось; их чеки — «не записаны».
    private mutating func dropEmpty() {
        let empty = money.spends.filter { abs($0.amount) < SpendBook.noise }
        guard !empty.isEmpty else { return }
        money.spends.removeAll { abs($0.amount) < SpendBook.noise }
        for id in Set(empty.compactMap(\.receiptID)) { money.relink(id) }
    }

    private static func isMoney(_ amount: Double) -> Bool { amount.isFinite && abs(amount) >= SpendBook.noise && abs(amount) < SpendBook.limit }

    /// Записать трату. Возвращает запись с суммой, которая вошла на деле; nil — статьи нет или суммы не вышло.
    @discardableResult
    mutating func add(_ record: SpendRecord) -> SpendRecord? {
        guard Self.isMoney(record.amount), index(record.itemID) != nil else { return nil }
        var saved = record
        // Номер уже занят (эту запись раньше правили или переносили) — это другая трата.
        if spend(saved.id) != nil { saved.id = UUID() }
        saved.carried = 0
        saved.amount = shift(record.itemID, by: SpendBook.rounded(record.amount))
        guard Self.isMoney(saved.amount) else { return nil }
        money.spends.append(saved)
        if let id = saved.receiptID { money.relink(id) }
        return saved
    }

    /// Поправить запись: сумму, дату, на что, кому, статью.
    @discardableResult
    mutating func update(_ record: SpendRecord) -> Bool {
        guard let at = money.spends.firstIndex(where: { $0.id == record.id }), Self.isMoney(record.amount), let target = item(record.itemID) else { return false }
        let old = money.spends[at]
        // Возврат больше нуля вычитать не из чего.
        guard record.amount > 0 || target.actual - (old.itemID == target.id ? old.amount : 0) >= SpendBook.noise else { return false }
        money.spends[at] = record
        money.spends[at].amount = old.amount
        // Экран собирает запись сам и не знает, сколько в ней старых денег. В другой статье они уже новые.
        money.spends[at].carried = old.itemID == record.itemID ? old.carried : 0
        if old.itemID != record.itemID {
            money.spends[at].amount = 0
            withdraw(old)
        }
        resize(at, to: record.amount)
        dropEmpty()
        for id in Set([old.receiptID, record.receiptID].compactMap { $0 }) { money.relink(id) }
        return true
    }

    /// Удалить запись: её сумма уходит из статьи, чек остаётся в «Чеках» незаписанным.
    mutating func remove(_ id: UUID) {
        guard let at = money.spends.firstIndex(where: { $0.id == id }) else { return }
        let old = money.spends.remove(at: at)
        withdraw(old)
        dropEmpty()
        if let id = old.receiptID { money.relink(id) }
    }

    /// Сохранить правку строки статьи. Чек прежней версии, старый платёж и «внесено раньше» становятся обычной записью.
    @discardableResult
    mutating func save(_ line: SpendLine, as record: SpendRecord) -> Bool {
        let before = self
        var edited = record
        edited.id = adopt(line)
        if update(edited) { return true }
        self = before
        return false
    }

    /// Удалить строку статьи вместе с её суммой.
    mutating func delete(_ line: SpendLine) { remove(adopt(line)) }

    /// Из внесённого раньше одной суммой выделить трату с датой и «на что»: сумма статьи не меняется, пока хватает остатка.
    @discardableResult
    mutating func carve(_ record: SpendRecord) -> Bool {
        guard Self.isMoney(record.amount), record.amount > 0, index(record.itemID) != nil else { return false }
        let left = max(0, lines(record.itemID).last { $0.origin == .rest }?.record.amount ?? 0)
        var saved = record
        if spend(saved.id) != nil { saved.id = UUID() }
        saved.amount = SpendBook.rounded(record.amount)
        saved.carried = min(saved.amount, left)
        if saved.amount > left { shift(record.itemID, by: saved.amount - left) }
        money.spends.append(saved)
        if let id = saved.receiptID { money.relink(id) }
        return true
    }

    /// Строка без своей записи получает запись; сумма статьи не меняется — эти деньги в ней уже есть. Возвращает номер записи:
    /// он собран из самой строки, поэтому двое, разобравшие одну и ту же строку, получат одну запись, а не две.
    private mutating func adopt(_ line: SpendLine) -> UUID {
        guard line.origin != .record else { return line.record.id }
        var record = line.record
        record.carried = record.amount
        if line.origin != .oldReceipt { record.id = SpendBook.number("rest", record.itemID, "\(record.amount)") }
        if line.origin == .oldPayment, record.what.isEmpty { record.what = item(record.itemID)?.title ?? "" }
        if spend(record.id) != nil {
            // Чек уже записан; а «внесено раньше» с той же суммой могло набраться снова.
            guard line.origin != .oldReceipt else { return record.id }
            record.id = UUID()
        }
        money.spends.append(record)
        if let id = record.receiptID { money.relink(id) }
        return record.id
    }

    // MARK: Статьи

    /// Статья с таким названием: есть — она же, нет — новая в конце.
    @discardableResult
    mutating func addItem(_ title: String, planned: Double = 0) -> String? {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let plan = planned.isFinite && planned < SpendBook.limit ? max(0, planned.rounded()) : 0
        let key = ShoppingClassifier.normalized(clean)
        if let i = items.firstIndex(where: { !$0.id.hasPrefix(SpendBook.paymentPrefix) && ShoppingClassifier.normalized($0.title) == key }) {
            items[i].included = true
            if plan > 0, plan != items[i].planned { items[i].typePlan(plan) }
            return items[i].id
        }
        // Номер — из названия: «Прочие расходы», заведённые голосом на двух iPhone, — одна статья, а не две одинаковых.
        let same = "budget-" + SpendBook.number("item", key).uuidString
        let item = ProjectBudgetItem(id: index(same) == nil ? same : "budget-\(UUID().uuidString)", title: clean, planned: plan)
        items.append(item)
        return item.id
    }

    /// Поправить статью: название, план, «в расчёте». nil — не менять. Вписанный план заменяет всё, из чего он складывался.
    mutating func updateItem(_ id: String, title: String? = nil, planned: Double? = nil, included: Bool? = nil) {
        guard let i = index(id) else { return }
        let old = items[i]
        let clean = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        items[i] = ProjectBudgetItem(id: old.id, title: clean.isEmpty ? old.title : clean, planned: old.planned, actual: old.actual,
                                     included: included ?? old.included, shares: old.shares)
        let plan = planned.flatMap { $0.isFinite && $0 < SpendBook.limit ? max(0, $0.rounded()) : nil }
        if let plan, plan != old.planned { items[i].typePlan(plan) }
    }

    /// Удалить статью. `target` — перенести всё потраченное в другую статью; nil — удалить вместе с тратами (чеки останутся
    /// в «Чеках» незаписанными). Оплату по договору удаление статьи не отменяет: её часть уходит в статью «Оплата по договору: …»,
    /// а отметку снимают в платеже. false — ничего не удалили: статьи нет или переносить некуда.
    @discardableResult
    mutating func removeItem(_ id: String, moveTo target: String? = nil) -> Bool {
        guard let i = index(id) else { return false }
        let receipts = money.receipts.filter { $0.budgetItemID == id }.map(\.id)
        if let target {
            guard target != id, index(target) != nil, !target.hasPrefix(SpendBook.paymentPrefix) else { return false }
            // Старый платёж в новой статье остаётся платежом: без записи с номером этапа он стал бы «не оплачен».
            for line in lines(id) where line.origin == .oldPayment { _ = adopt(line) }
            for at in money.spends.indices where money.spends[at].itemID == id { money.spends[at].itemID = target }
            for at in money.receipts.indices where money.receipts[at].budgetItemID == id {
                // Квитанция к платежу сумму статьи не прибавляла: её строка — сам платёж.
                if !id.hasPrefix(SpendBook.paymentPrefix) { money.receipts[at].budgetItemID = target }
            }
            shift(target, by: items[i].actual)
            if id.hasPrefix(SpendBook.paymentPrefix) { for receipt in receipts { money.relink(receipt) } }
        } else {
            if !id.hasPrefix(SpendBook.paymentPrefix) { keepPayments(id) }
            money.spends.removeAll { $0.itemID == id }
            for receipt in receipts { money.relink(receipt) }
        }
        items.removeAll { $0.id == id }
        return true
    }

    /// Части оплат по договору из удаляемой статьи — в свои статьи «Оплата по договору: …».
    private mutating func keepPayments(_ id: String) {
        for at in money.spends.indices where money.spends[at].itemID == id {
            guard let stage = money.spends[at].stageID else { continue }
            let own = Self.paymentItemID(stage), title = money.spends[at].what
            if index(own) == nil { items.append(ProjectBudgetItem(id: own, title: title.isEmpty ? "Оплата по договору" : title)) }
            money.spends[at].itemID = own
            money.spends[at].carried = 0
            shift(own, by: money.spends[at].amount)
        }
    }

    // MARK: Покупки

    /// Часть покупки или платежа в одной статье.
    struct Part: Equatable {
        var itemID: String
        var amount: Double
        var what = ""
    }

    /// Записать покупку, разложенную по статьям, под одним номером. nil — записывать нечего. `number` — номер, который уже есть
    /// у покупки (`PurchaseDraft.id`): записи с ним получают номера от него же, одинаковые на любом iPhone.
    @discardableResult
    mutating func addPurchase(_ parts: [Part], template: SpendRecord, number: UUID? = nil) -> UUID? {
        let real = parts.filter { Self.isMoney($0.amount) && index($0.itemID) != nil }
        guard !real.isEmpty else { return nil }
        let group = number ?? (real.count > 1 ? UUID() : nil), split = real.map(\.itemID).sorted().joined(separator: " ")
        var out: UUID?
        for part in real {
            var record = template
            record.id = number.map { SpendBook.number("part", $0.uuidString, split, part.itemID) } ?? UUID()
            record.itemID = part.itemID
            record.amount = part.amount
            record.groupID = group
            if !part.what.isEmpty { record.what = part.what }
            if let saved = add(record) { out = out ?? saved.purchaseID }
        }
        return out
    }

    /// Записать купленное из списка закупки. `total` — точная сумма (вписали или с чека), nil — по ценам списка.
    /// `what` — подпись части: «Плиточный клей, затирка и ещё 3». Второй раз ту же покупку не прибавляет.
    @discardableResult
    mutating func record(_ draft: PurchaseDraft, total: Double? = nil, receipt: ReceiptRecord? = nil, date: Date = Date(),
                         what: ([String]) -> String) -> UUID? {
        if let known = purchase(draft.id) {
            // «Записать» нажали дважды, или эту покупку уже записал второй участник: чек к ней приложим.
            if let receipt, known.receiptID == nil { attach(receipt.id, to: known.id) }
            return known.id
        }
        let exact = receipt?.total ?? total, weights = draft.parts.map(\.amount)
        // Чек возврата покупкой не бывает.
        if let exact, exact <= 0 { return nil }
        let parts = zip(draft.parts, exact.map { SpendBook.split($0, weights: weights) } ?? weights).compactMap { part, amount -> Part? in
            guard Self.isMoney(amount), let id = addItem(part.article) else { return nil }
            return Part(itemID: id, amount: amount, what: what(part.names))
        }
        // «Из закупки» без чека — сумма плановая: чек потом её уточнит, правка цены — изменит. Вписанную рукой не трогаем.
        let typed = receipt == nil && total.map { abs($0 - draft.total) >= 1 } == true
        let shop = receipt.map(\.storeName).flatMap { $0.isEmpty ? nil : $0 } ?? draft.shop
        return addPurchase(parts, template: SpendRecord(itemID: "", amount: 0, date: receipt?.date ?? date, payee: shop, receiptID: receipt?.id,
                                                        source: typed ? .manual : .shopping, createdAt: date), number: draft.id)
    }

    /// Покупка записана по ценам списка: чека нет и сумму руками не правили.
    func isPlanned(_ purchase: UUID) -> Bool {
        let records = money.spends.filter { $0.purchaseID == purchase }
        return !records.isEmpty && records.allSatisfy { $0.source == .shopping && $0.receiptID == nil }
    }

    /// Изменить покупку на разницу в этой статье: поправили цену товара, вернули его в магазин или отметили по ошибке. В статье
    /// столько нет (товар потом записали в другую) — остальное вычитается из прочих частей той же покупки.
    mutating func adjust(_ purchase: UUID, article: String, by delta: Double) {
        let at = money.spends.indices.filter { money.spends[$0].purchaseID == purchase && money.spends[$0].amount > 0 }
        let order = at.filter { item(money.spends[$0].itemID)?.title == article }
            + at.filter { item(money.spends[$0].itemID)?.title != article }.sorted { money.spends[$0].amount > money.spends[$1].amount }
        var rest = delta
        for i in order where abs(rest) >= 0.01 {
            let old = money.spends[i].amount
            resize(i, to: max(0, old + rest))
            rest = SpendBook.rounded(rest - (money.spends[i].amount - old))
        }
        dropEmpty()
    }

    /// Поправки к покупкам: что в списке закупки поменялось после записи.
    mutating func apply(_ corrections: [ShoppingList.Correction]) {
        for one in corrections { adjust(one.purchase, article: article(for: one.name, stage: one.stage) ?? "", by: one.delta) }
    }

    /// Цены в списке закупки поправили — записанное по этим ценам меняется следом; купленное по чеку уже точное.
    mutating func followPrices(_ list: inout ShoppingList) {
        apply(list.priceDrift().filter { isPlanned($0.purchase) })
        list.settlePrices()
    }

    // MARK: Чеки

    /// Куда записать чек.
    enum ReceiptTarget: Equatable {
        /// В статью расходов (номер статьи).
        case item(String)
        /// Купленное из списка закупки: точная сумма чека делится по его статьям.
        case shopping(PurchaseDraft)
        /// Эта покупка уже записана без чека: приложить, сумму не прибавлять второй раз (`SpendBook.twin`).
        case purchase(UUID)
        /// Квитанция к платежу по договору. `title` — название статьи на случай, если этап ещё не оплачен.
        case payment(PaymentStage, title: String)
        /// Чек разложен по статьям сам: название статьи, сумма и что в неё вошло.
        case split([Share])
        /// Только сохранить чек, в «Потрачено» не писать.
        case keep

        struct Share: Equatable {
            var article: String
            var amount: Double
            var names: [String]
        }
    }

    /// Чек с QR получает номер от самого чека: снятый двумя людьми, он остаётся одним. Такой уже лежит — это он и есть.
    func numbered(_ receipt: ReceiptRecord) -> ReceiptRecord {
        guard let number = receipt.fiscalID else { return receipt }
        var out = receipt
        out.id = money.receipts.first { $0.fiscalID == number }?.id ?? number
        return out
    }

    /// Сохранить чек и записать его сумму. Возвращает номер покупки; nil — чек сохранён без записи. Тот же чек второй раз
    /// ничего не прибавляет; лежал незаписанным — записывается.
    @discardableResult
    mutating func save(_ receipt: ReceiptRecord, to target: ReceiptTarget, what: ([String]) -> String = { $0.joined(separator: ", ") }) -> UUID? {
        var saved = numbered(receipt)
        if let at = money.receipts.firstIndex(where: { $0.id == saved.id }) {
            // Сняли ещё раз: дополняем то, чего не было, — подпись и товары (по QR их не узнать), а у незаписанного и фото.
            if let photo = saved.photoID, !money.spends.contains(where: { $0.receiptID == saved.id }) { money.receipts[at].photoID = photo }
            if money.receipts[at].storeName.isEmpty { money.receipts[at].storeName = saved.storeName }
            if money.receipts[at].what.isEmpty { money.receipts[at].what = saved.what }
            if money.receipts[at].items.isEmpty { money.receipts[at].items = saved.items }
        } else {
            saved.budgetItemID = nil
            saved.listed = true
            money.receipts.append(saved)
        }
        return file(saved.id, to: target, what: what)
    }

    /// Записать чек, который уже лежит в «Чеках» без записи. Записан — вернётся его покупка.
    @discardableResult
    mutating func file(_ id: UUID, to target: ReceiptTarget, what: ([String]) -> String = { $0.joined(separator: ", ") }) -> UUID? {
        guard let at = money.receipts.firstIndex(where: { $0.id == id }) else { return nil }
        if let known = money.spends.first(where: { $0.receiptID == id }) { return known.purchaseID }
        let saved = money.receipts[at]
        // Чек прежней версии: его сумма уже в статье.
        guard saved.listed == true || saved.budgetItemID == nil else { return nil }
        if case .payment(let stage, _) = target { money.receipts[at].stageID = stage.id }
        switch target {
        case .item(let item):
            // Номер записи — номер чека: двое, снявшие один чек, получат одну запись.
            return add(SpendRecord(id: saved.id, itemID: item, amount: saved.total, date: saved.date ?? saved.createdAt, what: saved.what,
                                   payee: saved.storeName, receiptID: saved.id, source: .receipt, createdAt: saved.createdAt))?.purchaseID
        case .shopping(let draft):
            return record(draft, receipt: saved, date: saved.createdAt, what: what)
        case .split(let shares):
            let parts = shares.compactMap { share -> Part? in
                guard Self.isMoney(share.amount), let id = addItem(share.article) else { return nil }
                return Part(itemID: id, amount: share.amount, what: share.names.isEmpty ? saved.what : what(share.names))
            }
            // Номер покупки — номер чека: двое, снявшие один чек, получат одну запись.
            return addPurchase(parts, template: SpendRecord(itemID: "", amount: 0, date: saved.date ?? saved.createdAt, payee: saved.storeName, receiptID: saved.id,
                                                            source: .receipt, createdAt: saved.createdAt), number: saved.id)
        case .purchase(let number):
            attach(saved.id, to: number)
            return purchase(number) == nil ? nil : number
        case .payment(let stage, let title):
            if paid(stage) == nil { return pay(stage, amount: saved.total, title: title, date: saved.date ?? saved.createdAt, receiptID: saved.id) }
            adoptOldPayment(stage)
            guard let last = payments(of: stage).first else { return nil }
            attach(saved.id, to: last.id)
            return last.id
        case .keep:
            return nil
        }
    }

    /// Приложить чек к записанной покупке: точная сумма заменяет плановую, прежний чек этой покупки становится «не записан».
    /// У платежа сумма остаётся — её назвал договор, а вторая квитанция ложится рядом с первой (`stageID`).
    mutating func attach(_ receiptID: UUID, to purchase: UUID) {
        guard let new = receipt(receiptID) else { return }
        let at = money.spends.indices.filter { money.spends[$0].purchaseID == purchase }
        guard let first = at.first else { return }
        let before = Set(at.compactMap { money.spends[$0].receiptID }.filter { receipt($0) != nil }).subtracting([receiptID])
        if let stage = money.spends[first].stageID {
            if let i = money.receipts.firstIndex(where: { $0.id == receiptID }) { money.receipts[i].stageID = stage }
            guard before.isEmpty else { return money.relink(receiptID) }
        } else if new.total > 0 {
            for (i, amount) in zip(at, SpendBook.split(new.total, weights: at.map { money.spends[$0].amount })) { resize(i, to: amount) }
        }
        for i in at {
            money.spends[i].receiptID = receiptID
            if money.spends[i].payee.isEmpty { money.spends[i].payee = new.storeName }
            if money.spends[i].what.isEmpty { money.spends[i].what = new.what }
            if money.spends[i].stageID == nil, let date = new.date { money.spends[i].date = date }
        }
        dropEmpty()
        for id in before.union([receiptID]) { money.relink(id) }
    }

    /// «Оплатил» в закупке, а чек этой покупки уже записан: список только отмечаем, второй раз не предлагаем.
    mutating func claim(_ purchase: UUID) {
        for i in money.spends.indices where money.spends[i].purchaseID == purchase && money.spends[i].source == .receipt { money.spends[i].source = .shopping }
    }

    /// Удалить чек. `keepSpend` — трата остаётся в «Потрачено» без чека; иначе уходит и сумма. Платёж по договору
    /// удалением квитанции не отменяется никогда.
    mutating func removeReceipt(_ id: UUID, keepSpend: Bool) {
        guard let receipt = receipt(id) else { return }
        let linked = money.spends.filter { $0.receiptID == id }
        if linked.isEmpty, receipt.listed != true, let itemID = receipt.budgetItemID, index(itemID) != nil, !itemID.hasPrefix(SpendBook.paymentPrefix) {
            // Чек прежней версии: его сумма уже в статье.
            if keepSpend {
                var record = SpendRecord(oldReceipt: receipt, itemID: itemID)
                record.receiptID = nil
                record.source = .manual
                money.spends.append(record)
            } else {
                withdraw(SpendRecord(oldReceipt: receipt, itemID: itemID))
            }
        }
        for record in linked {
            if keepSpend || record.stageID != nil, let at = money.spends.firstIndex(where: { $0.id == record.id }) {
                money.spends[at].receiptID = nil
                // Сумма осталась точной: цены в списке закупки её больше не двигают.
                if record.stageID == nil { money.spends[at].source = .manual }
            } else {
                remove(record.id)
            }
        }
        money.receipts.removeAll { $0.id == id }
    }

    /// Подписать чек: магазин и что купили. Подпись трат по нему меняется следом, если у них не своя.
    mutating func describe(_ id: UUID, storeName: String, what: String) {
        guard let at = money.receipts.firstIndex(where: { $0.id == id }) else { return }
        let old = money.receipts[at]
        let shop = storeName.trimmingCharacters(in: .whitespacesAndNewlines), text = what.trimmingCharacters(in: .whitespacesAndNewlines)
        money.receipts[at].storeName = shop
        money.receipts[at].what = text
        for i in money.spends.indices where money.spends[i].receiptID == id && money.spends[i].stageID == nil {
            if money.spends[i].payee.isEmpty || money.spends[i].payee == old.storeName { money.spends[i].payee = shop }
            if money.spends[i].what.isEmpty || money.spends[i].what == old.what { money.spends[i].what = text }
        }
    }

    /// Чек для списка «Чеки»: статья и сколько из него в «Потрачено» (0 — только хранится).
    func recorded(_ receipt: ReceiptRecord) -> (amount: Double, itemIDs: [String]) {
        let parts = money.spends.filter { $0.receiptID == receipt.id }
        if !parts.isEmpty {
            var ids: [String] = []
            for part in parts.sorted(by: { abs($0.amount) > abs($1.amount) }) where !ids.contains(part.itemID) { ids.append(part.itemID) }
            return (parts.reduce(0) { $0 + $1.amount }, ids)
        }
        guard receipt.listed != true, let id = receipt.budgetItemID, index(id) != nil else { return (0, []) }
        return (receipt.total, [id])
    }

    // MARK: Платежи по договору

    static func paymentItemID(_ stage: UUID) -> String { SpendBook.paymentPrefix + stage.uuidString }

    /// Оплачено по этапу; nil — ещё не оплачен. Записи с номером этапа, а у прежних версий — статья «Оплата по договору».
    func paid(_ stage: PaymentStage) -> Double? {
        let records = money.spends.filter { $0.stageID == stage.id }
        let sum = records.isEmpty ? item(Self.paymentItemID(stage.id))?.actual ?? 0 : SpendBook.rounded(records.reduce(0) { $0 + $1.amount })
        return sum > 0 ? sum : nil
    }

    /// Оплаты этапа, новые первыми: обычно одна, с удержанием — две.
    func payments(of stage: PaymentStage) -> [SpendPurchase] { SpendBook.purchases(money.spends.filter { $0.stageID == stage.id }) }

    /// Оплата, отмеченная в прежней версии, становится записью с номером этапа.
    private mutating func adoptOldPayment(_ stage: PaymentStage) {
        for line in lines(Self.paymentItemID(stage.id)) where line.origin == .oldPayment {
            let id = adopt(line)
            for at in money.spends.indices where money.spends[at].id == id && money.spends[at].payee.isEmpty { money.spends[at].payee = stage.payee }
        }
    }

    /// За какие статьи платёж; выбранных нет — своя статья «Оплата по договору: …», как раньше.
    private mutating func parts(_ stage: PaymentStage, amount: Double, title: String) -> [Part] {
        let chosen = (stage.itemIDs ?? []).compactMap { item($0) }.filter { !$0.id.hasPrefix(SpendBook.paymentPrefix) }
        guard !chosen.isEmpty else {
            let id = Self.paymentItemID(stage.id)
            if index(id) == nil { items.append(ProjectBudgetItem(id: id, title: title)) }
            return [Part(itemID: id, amount: amount, what: title)]
        }
        // Делим по тому, сколько в статьях ещё не потрачено; плана нет — поровну.
        let open = chosen.map { max(0, $0.planned - $0.actual) }
        let weights = open.contains { $0 > 0 } ? open : chosen.map(\.planned)
        return zip(chosen, SpendBook.split(amount, weights: weights)).map { Part(itemID: $0.id, amount: $1, what: title) }
    }

    /// Записать оплату этапа (или доплату удержанного). `title` — «Оплата по договору: Аванс».
    @discardableResult
    mutating func pay(_ stage: PaymentStage, amount: Double, title: String, date: Date? = Date(), receiptID: UUID? = nil) -> UUID? {
        guard Self.isMoney(amount), amount > 0 else { return nil }
        adoptOldPayment(stage)
        let list = parts(stage, amount: SpendBook.rounded(amount), title: title)
        return addPurchase(list, template: SpendRecord(itemID: "", amount: 0, date: date, payee: stage.payee, receiptID: receiptID, stageID: stage.id, source: .payment))
    }

    /// Исправить, сколько всего оплачено по этапу. Поправка — в последней оплате; у неоплаченного — новая.
    mutating func setPaid(_ stage: PaymentStage, total: Double, title: String, date: Date? = Date()) {
        guard Self.isMoney(total), total > 0 else { return }
        adoptOldPayment(stage)
        var delta = SpendBook.rounded(total - (paid(stage) ?? 0))
        guard paid(stage) != nil else { pay(stage, amount: total, title: title, date: date); return }
        for payment in payments(of: stage) where abs(delta) >= 0.01 {
            let next = max(0, SpendBook.rounded(payment.total + delta))
            let at = money.spends.indices.filter { money.spends[$0].purchaseID == payment.id }
            for (i, amount) in zip(at, SpendBook.split(next, weights: at.map { money.spends[$0].amount })) { resize(i, to: amount) }
            delta = SpendBook.rounded(delta - (next - payment.total))
        }
        dropEmpty()
    }

    /// Снять отметку оплаты: деньги уходят из статей, квитанция остаётся приложенной к этапу.
    mutating func unpay(_ stage: PaymentStage) {
        let receipts = Set(money.spends.filter { $0.stageID == stage.id }.compactMap(\.receiptID))
            .union(money.receipts.filter { $0.budgetItemID == Self.paymentItemID(stage.id) }.map(\.id))
        adoptOldPayment(stage)
        for record in money.spends where record.stageID == stage.id { remove(record.id) }
        dropPaymentItem(stage)
        for id in receipts {
            money.relink(id)
            if let at = money.receipts.firstIndex(where: { $0.id == id }) { money.receipts[at].stageID = stage.id }
        }
    }

    /// Разложить уже отмеченную оплату по статьям `stage.itemIDs` (выбрали или поменяли «За что платим»): даты и чеки те же.
    mutating func assign(_ stage: PaymentStage, title: String) {
        adoptOldPayment(stage)
        for payment in payments(of: stage).reversed() {
            guard var template = payment.records.first else { continue }
            let total = payment.total
            for record in payment.records { remove(record.id) }
            template.groupID = nil
            template.source = .payment
            addPurchase(parts(stage, amount: total, title: template.what.isEmpty ? title : template.what), template: template)
        }
        dropPaymentItem(stage)
    }

    /// Своя статья платежа больше не нужна. Если человек сам записал в неё что‑то ещё — остаётся.
    private mutating func dropPaymentItem(_ stage: PaymentStage) {
        let id = Self.paymentItemID(stage.id)
        guard let i = index(id), items[i].actual < SpendBook.noise, items[i].planned == 0, !money.spends.contains(where: { $0.itemID == id }) else { return }
        items.remove(at: i)
    }

    /// Платежи по графику: сколько за этап, заплачено и сколько сейчас.
    func payments(_ stages: [PaymentStage], contract: Double) -> [PaymentLine] {
        let amounts = PaymentStage.amounts(stages, total: contract)
        return stages.enumerated().map { index, stage in
            PaymentLine(stage: stage, number: index + 1, full: stage.owed(index < amounts.count ? amounts[index] : 0), paid: paid(stage) ?? 0)
        }
    }

    // MARK: Отменить

    /// Отменить действие (`before` → `after`): вернуть то, что изменило оно, не трогая сделанного после.
    func undoing(from before: MoneyLedger, to after: MoneyLedger, now: Date = Date()) -> MoneyLedger {
        func reverted<T: Identifiable & Equatable>(_ list: [T], _ was: [T], _ became: [T]) -> [T] {
            var out = list
            for item in became where !was.contains(where: { $0.id == item.id }) { out.removeAll { $0.id == item.id } }
            for (position, item) in was.enumerated() {
                if let next = became.first(where: { $0.id == item.id }) {
                    if next != item, let i = out.firstIndex(where: { $0.id == item.id }), out[i] == next { out[i] = item }
                } else if !out.contains(where: { $0.id == item.id }) {
                    out.insert(item, at: min(position, out.count))
                }
            }
            return out
        }
        var out = self
        out.money.spends = reverted(money.spends, before.money.spends, after.money.spends)
        out.money.receipts = reverted(money.receipts, before.money.receipts, after.money.receipts)
        /// Сумма статьи без записей: возвращается отдельно, иначе правка записи после действия разошлась бы с суммой.
        func base(_ ledger: MoneyLedger, _ id: String) -> Double { ledger.item(id).map { SpendMerge.base($0, spends: ledger.money.spends) } ?? 0 }
        for id in Set(before.items.map(\.id)).union(after.items.map(\.id)) {
            let was = before.item(id), became = after.item(id)
            guard was != became || before.money.spends != after.money.spends else { continue }
            let rest = base(self, id) - base(after, id) + base(before, id)
            let actual = max(0, SpendBook.rounded(rest + out.money.spends.reduce(0) { $1.itemID == id ? $0 + $1.amount - $1.carried : $0 }))
            if let was, became == nil, out.index(id) == nil {
                let position = before.index(id) ?? out.items.count
                out.items.insert(was.returned(now), at: min(position, out.items.count))
            }
            guard let i = out.index(id) else { continue }
            if was == nil, let became, actual < SpendBook.noise, out.items[i].planned == became.planned {
                // Статью завело само действие, и с тех пор в ней ничего не прибавилось.
                out.items.remove(at: i)
                continue
            }
            var item = out.items[i]
            if let was, let became {
                let samePlan = item.planned == became.planned && BudgetPlan.same(item.shares, became.shares)
                item = ProjectBudgetItem(id: id, title: item.title == became.title ? was.title : item.title,
                                         planned: samePlan ? was.planned : item.planned, actual: item.actual,
                                         included: item.included == became.included ? was.included : item.included,
                                         shares: samePlan ? BudgetPlan.restored(was, after: became, now: now) : item.shares)
            }
            item.actual = actual
            out.items[i] = item
        }
        return out
    }
}

// MARK: - Платёж в списке

/// Платёж по договору: этап, сколько за него, сколько заплачено и сколько платить сейчас.
struct PaymentLine: Identifiable, Equatable {
    let stage: PaymentStage
    /// Номер в графике, с единицы.
    let number: Int
    /// Сколько всего за этап: по договору, без неустойки.
    let full: Double
    /// Заплачено; 0 — ещё нет.
    let paid: Double

    var id: UUID { stage.id }
    var isPaid: Bool { paid > 0 }

    /// Удержано до исправления замечаний и ещё не отдано.
    var held: Double {
        guard stage.hold > 0 else { return 0 }
        let part = (full * stage.hold / 100).rounded()
        let left = isPaid ? min(full - paid, part) : part
        return left >= 1 ? left : 0
    }

    /// Сколько платить сейчас: этап без удержания, а у оплаченного — удержанный остаток.
    var now: Double { isPaid ? held : full - held }
    /// Ещё есть что платить. Весь этап ушёл на неустойку — платить нечего.
    var isOpen: Bool { isPaid ? held > 0 : full > 0 || (stage.penalty ?? 0) <= 0 }
    /// К какому дню платить. Удержанный остаток отдают, когда исправят замечания: дата этапа прошла вместе с оплатой, и
    /// «Платёж просрочен» на следующий день после неё был бы неправдой.
    var due: Date? { isPaid ? nil : stage.due }

    func isOverdue(_ today: Date = Date(), calendar: Calendar = .current) -> Bool { (daysLeft(today, calendar: calendar) ?? 0) < 0 }

    /// Сколько дней до оплаты; меньше нуля — просрочен, nil — даты нет.
    func daysLeft(_ today: Date = Date(), calendar: Calendar = .current) -> Int? {
        due.flatMap { calendar.dateComponents([.day], from: calendar.startOfDay(for: today), to: calendar.startOfDay(for: $0)).day }
    }

    /// Вычесть неустойку: из первого платежа, не хватило — из следующего. Возвращает этапы, которые изменились.
    static func deducting(_ sum: Double, from lines: [PaymentLine]) -> [PaymentStage] {
        var rest = sum.rounded()
        return lines.compactMap { line in
            let part = min(rest, line.full)
            guard !line.isPaid, part > 0 else { return nil }
            rest -= part
            var stage = line.stage
            stage.penalty = (stage.penalty ?? 0) + part
            return stage
        }
    }

    /// Вернуть неустойку в платежи; у оплаченного она становится остатком, который ещё отдать.
    static func returning(_ sum: Double, to lines: [PaymentLine]) -> [PaymentStage] {
        var rest = sum.rounded()
        return lines.compactMap { line in
            let part = min(rest, line.stage.penalty ?? 0)
            guard part > 0 else { return nil }
            rest -= part
            var stage = line.stage
            stage.penalty = (stage.penalty ?? 0) - part
            if line.isPaid {
                stage.agreedHold = stage.agreedHold ?? stage.hold
                stage.hold = (line.held + part) / (line.full + part) * 100
            }
            return stage
        }
    }

    /// Когда платить — для слов «Платёж в пятницу».
    enum When: Equatable {
        case noDate, overdue, today, tomorrow
        /// Удержанное — после исправления замечаний.
        case held
        /// На этой неделе: день недели, 1 — воскресенье.
        case weekday(Int)
        case later(Date)
    }

    func when(_ today: Date = Date(), calendar: Calendar = .current) -> When {
        guard !isPaid else { return .held }
        guard let due, let days = daysLeft(today, calendar: calendar) else { return .noDate }
        switch days {
        case ..<0: return .overdue
        case 0: return .today
        case 1: return .tomorrow
        case 2...6: return .weekday(calendar.component(.weekday, from: due))
        default: return .later(due)
        }
    }

    /// Сколько этапов оплачено — плитка «Платежи»; nil — графика нет.
    static func progress(_ lines: [PaymentLine]) -> (paid: Int, total: Int)? { lines.isEmpty ? nil : (lines.filter(\.isPaid).count, lines.count) }

    /// Ближайшие сверху: по дате, без даты — по порядку договора.
    static func upcoming(_ lines: [PaymentLine]) -> [PaymentLine] {
        lines.filter(\.isOpen).sorted { a, b in
            let x = a.due ?? .distantFuture, y = b.due ?? .distantFuture
            return x != y ? x < y : a.number < b.number
        }
    }

    /// Сколько по графику должно быть заплачено к этому дню (удержанное — после исправления замечаний); nil — дат ещё нет.
    static func scheduled(_ lines: [PaymentLine], to day: Date = Date(), calendar: Calendar = .current) -> Double? {
        let today = calendar.startOfDay(for: day)
        let sum = lines.reduce(0.0) { total, line in
            guard let due = line.stage.due, calendar.startOfDay(for: due) <= today else { return total }
            return total + line.full - line.held
        }
        return sum > 0 ? sum : nil
    }
}

// MARK: - Верх вкладки «Деньги»

/// Что на верхней карточке вкладки.
enum MoneyTop: Equatable {
    /// «Потрачено 412 000 ₽ из 1 200 000 ₽».
    case spent
    /// Трат ещё нет, а ремонт посчитан: «Ремонт обойдётся от … до …».
    case estimate
    /// Пока пусто: «Посчитайте ремонт за 2 минуты».
    case empty

    /// `cap` — «Мой бюджет» или план по статьям; `isEstimated` — есть смета или комнаты, по которым она считается сама;
    /// `hasRecords` — есть чеки, платежи или список закупки.
    static func of(spent: Double, cap: Double, isEstimated: Bool, hasRecords: Bool) -> MoneyTop {
        if spent > 0 { return .spent }
        if isEstimated { return .estimate }
        return cap > 0 || hasRecords ? .spent : .empty
    }
}

/// Одна жёлтая кнопка вкладки — что сделать с деньгами сейчас. Посчитать ремонт и купить материалы зовёт «Дальше» на «Доме».
enum MoneyNext: Equatable {
    /// Платёж просрочен или в ближайшие три дня.
    case payment(PaymentLine)
    /// Куплено, но в «Потрачено» ещё нет.
    case recordPurchase(PurchaseDraft)
    /// Срочного нет — снять чек, сразу камера.
    case scanReceipt

    static func of(payment: PaymentLine?, unrecorded: PurchaseDraft?, today: Date = Date(), calendar: Calendar = .current) -> MoneyNext {
        if let payment, let days = payment.daysLeft(today, calendar: calendar), days <= 3 { return .payment(payment) }
        return unrecorded.map { .recordPurchase($0) } ?? .scanReceipt
    }
}

// MARK: - Платёж и акт приёмки

/// Акты к платежу — только те, что человек сам к нему привязал (`PaymentStage.actIDs`): раньше у суммы горело «Акт подписан
/// обоими», хотя подписан был акт другой комнаты.
enum PaymentActState: Equatable {
    /// Аванс и материалы по чекам платят до работ: про акт не пишем.
    case notNeeded
    /// Ни одного акта не выбрали.
    case notChosen
    /// Выбраны, но подписаны обоими не все.
    case waiting(signed: Int, total: Int)
    /// Все выбранные подписаны обоими — только это зелёное.
    case signed(Int)

    /// `acts` — акты объекта: номер → подписан обоими. Удалённые акты не считаются.
    init(_ stage: PaymentStage, acts: [UUID: Bool]) {
        let chosen = (stage.actIDs ?? []).compactMap { acts[$0] }
        let signed = chosen.filter { $0 }.count
        if !chosen.isEmpty {
            self = signed == chosen.count ? .signed(signed) : .waiting(signed: signed, total: chosen.count)
        } else {
            self = stage.isAdvance ? .notNeeded : .notChosen
        }
    }
}

extension PaymentStage {
    /// Соавтор на старой версии поправил график и потерял выбранные акты, статьи и неустойку (его версия о них не знает) — вернуть их.
    /// «Ничего не выбрано» в этой версии — пустой список, а не nil.
    static func keepingLinks(_ stages: [PaymentStage]?, from known: [PaymentStage]) -> [PaymentStage]? {
        stages.map { list in
            list.map { stage in
                var out = stage
                if out.actIDs == nil { out.actIDs = known.first { $0.id == stage.id && $0.actIDs != nil }?.actIDs }
                if out.itemIDs == nil { out.itemIDs = known.first { $0.id == stage.id && $0.itemIDs != nil }?.itemIDs }
                if out.penalty == nil { out.penalty = known.first { $0.id == stage.id && $0.penalty != nil }?.penalty }
                // Доля та же — значит, договорённость до частичной оплаты потерялась, а не отменена.
                if out.agreedHold == nil { out.agreedHold = known.first { $0.id == stage.id && $0.hold == stage.hold && $0.agreedHold != nil }?.agreedHold }
                return out
            }
        }
    }

    /// Платёж этому человеку: по номеру в команде (`team`), а кого там нет — по имени.
    func isFor(_ id: UUID?, _ name: String, team: Set<UUID>) -> Bool {
        if let payeeID, let id, team.contains(payeeID), team.contains(id) { return payeeID == id }
        func clean(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        return !clean(name).isEmpty && clean(payee) == clean(name)
    }

    /// Доля удержания, когда акты платежа изменились (`was` → `acts`, %): за актами она идёт следом, а большую, которую поставил
    /// человек, не трогаем.
    static func following(_ hold: Double, was: Double, acts: Double) -> Double {
        abs(hold - min(100, was)) < 1 ? min(100, acts) : max(hold, min(100, acts))
    }

    /// Аванс или материалы по чекам: акта приёмки к ним не бывает.
    var isAdvance: Bool {
        let text = ShoppingClassifier.normalized(title + " " + condition)
        return ["аванс", "предоплат", "до начала работ", "материалы — по чекам", "по чекам и накладным"].contains { text.contains($0) }
    }

    /// Подсказка «За что платим»: статьи объекта по словам этапа. Человек подтверждает или меняет.
    func suggestedItems(_ items: [ProjectBudgetItem]) -> [String] {
        let open = items.filter { $0.included && !$0.id.hasPrefix(SpendBook.paymentPrefix) }
        let titles = PurchaseArticle.titles(forStage: title + " " + condition, in: open.map(\.title))
        return open.filter { titles.contains($0.title) }.map(\.id)
    }
}
