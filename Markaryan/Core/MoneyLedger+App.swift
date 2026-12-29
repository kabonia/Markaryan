import SwiftUI
import UIKit

// MARK: - Деньги объекта для экранов, голоса и Siri
// Готовые действия с «Отменить», списки и подписи. Сами правила счёта — MoneyLedger.swift (проверяются Tests/Money).

/// Как вернуть действие с деньгами: что изменилось в статьях и записях, а у чека — ещё запись журнала и фото.
struct MoneyUndo {
    let object: UUID?
    let before: MoneyLedger
    let after: MoneyLedger
    var diary: UUID? = nil
    var photo: UUID? = nil
    /// Закупка до записи и что в ней отметил чек.
    var list: ShoppingList? = nil
    var bought: [UUID] = []
    /// Этап графика до оплаты: сколько оставляли до исправления замечаний.
    var stage: PaymentStage? = nil
    /// На сколько изменилось «Потрачено».
    var change: Double { SpendBook.rounded((after.items.map(\.actual) + before.items.map { -$0.actual }).reduce(0, +)) }
    @MainActor var boughtNames: [String] { bought.compactMap { list?.item($0)?.name.tr } }
}

@MainActor extension AppStore {
    // MARK: Общее

    /// Изменить статьи, траты и чеки открытого объекта одним действием `MoneyLedger`.
    @discardableResult
    func changeMoney<T>(_ change: (inout MoneyLedger) -> T) -> T {
        var book = ledger
        let known = Set(book.money.spends.map(\.id)), me = payerName("")
        let result = change(&book)
        if !me.isEmpty {
            for at in book.money.spends.indices where book.money.spends[at].payer.isEmpty && book.money.spends[at].carried == 0 && !known.contains(book.money.spends[at].id) {
                book.money.spends[at].payer = me
            }
        }
        setLedger(book)
        return result
    }

    /// Как записать, кто платил: «Вы» в общем объекте — своё имя, иначе у второго человека «Вы» стало бы им самим.
    func payerName(_ payer: String) -> String {
        guard payer.isEmpty, let object = activeProjectID, ObjectSync.code(object) != nil else { return payer }
        return MemberName.answer ?? ""
    }

    /// Объект открывают второму: всё, что в нём записано без имени, платил хозяин этого iPhone.
    func signSpends(of object: UUID) {
        guard let me = MemberName.answer, !me.isEmpty else { return }
        updateBooks(of: object) { _, money in
            for at in money.spends.indices where money.spends[at].payer.isEmpty { money.spends[at].payer = me }
        }
    }

    /// То же и плашка «… · Отменить». `message` — русский ключ: «Трата записана».
    @discardableResult
    func changeMoney<T>(undo message: String, _ change: (inout MoneyLedger) -> T) -> T {
        let before = ledger
        let result = withAnimation(.snappy) { changeMoney(change) }
        offerMoneyUndo(message, released(MoneyUndo(object: activeProjectID, before: before, after: ledger)))
        return result
    }

    /// Трату или чек удалили: товары закупки, записанные этой покупкой, снова «куплено, но не записано». «Отменить» вернёт и это.
    private func released(_ undo: MoneyUndo) -> MoneyUndo {
        let gone = Set(undo.before.money.spends.map(\.purchaseID)).subtracting(undo.after.money.spends.map(\.purchaseID))
        let io = ShoppingListStore(), key = (activeProjectID ?? Self.looseWorkID).uuidString
        guard !gone.isEmpty, var list = io.load(key) else { return undo }
        var out = undo
        out.list = list
        out.bought = list.unrecord(purchases: gone)
        guard !out.bought.isEmpty, (try? io.save(list)) != nil else { return undo }
        NotificationCenter.default.post(name: ShoppingListStore.received, object: key)
        return out
    }

    /// `always` — суммы могли не измениться, но вместе с ними изменилось что‑то ещё (`also` вернёт и это).
    private func offerMoneyUndo(_ message: String, _ undo: MoneyUndo, always: Bool = false, also: @escaping () -> Void = {}) {
        guard always || undo.before != undo.after else { return }
        UndoCenter.shared.offer(message.tr) { [weak self] in
            guard let self, self.undoMoney(undo) else { return }
            also()
        }
    }

    /// Вернуть действие, не трогая сделанного после. false — открыт уже другой объект.
    @discardableResult
    func undoMoney(_ undo: MoneyUndo) -> Bool {
        guard undo.object == activeProjectID else { return false }
        let restored = ledger.undoing(from: undo.before, to: undo.after)
        withAnimation(.snappy) { setLedger(restored) }
        if let stage = undo.stage { updatePayment(stage.id) { $0.hold = stage.hold; $0.agreedHold = stage.agreedHold } }
        if let entry = undo.diary { diary.removeAll { $0.id == entry } }
        if let photo = undo.photo, let index = projectPhotos.firstIndex(where: { $0.id == photo }) { deleteProjectPhotos(at: IndexSet(integer: index)) }
        if let old = undo.list, !undo.bought.isEmpty {
            let io = ShoppingListStore()
            if var saved = io.load(old.projectKey) {
                saved.restoreMarks(undo.bought, from: old, bought: true)
                try? io.save(saved)
                NotificationCenter.default.post(name: ShoppingListStore.received, object: old.projectKey)
            }
        }
        return true
    }

    // MARK: Траты

    /// Статья расходов для слов «плитка», «отдал электрику» — из статей этого объекта. Не понять — «Прочие расходы».
    func spendArticle(for phrase: String) -> String {
        let book = ledger
        if let found = book.article(for: phrase) { return found }
        // Английские и разговорные слова знает словарь помощника; его статьи — дома, берём ближайшую у этого объекта.
        if let known = AssistantVocabulary.spendItem(phrase), PurchaseArticle.builtIn.contains(known) { return book.article(like: known) }
        return PurchaseArticle.other
    }

    /// Записать трату словами (голос, Siri). `article` — статья, которую уже назвали; nil — подбираем по `what`.
    /// Плашку «Отменить» не показывает: у голоса своя отмена.
    @discardableResult
    func addSpend(_ amount: Double, what: String = "", article: String? = nil, payee: String = "", date: Date = Date(),
                  source: SpendRecord.Source = .manual) -> SpendRecord? {
        // «Потратил ноль» статью «Прочие расходы» не заводит.
        guard amount.isFinite, abs(amount) >= SpendBook.noise else { return nil }
        let title = article.map { ledger.article(like: $0) } ?? spendArticle(for: what)
        return changeMoney { book in
            guard let item = book.addItem(title) else { return nil }
            return book.add(SpendRecord(itemID: item, amount: amount, date: date, what: what, payee: payee, source: source))
        }
    }

    /// Трата голосом и как её вернуть («отмени», журнал «Что делал ИИ»). В отмене — номер самой записи.
    func addVoiceSpend(_ amount: Double, article: String) -> AssistantDataUndo? {
        let known = Set(budgetItems.map(\.id))
        guard let saved = addSpend(amount.rounded(), article: article, source: .voice) else { return nil }
        return .spend(project: activeProjectID, itemID: saved.id.uuidString, amount: saved.amount, created: !known.contains(saved.itemID))
    }

    /// Вернуть трату голосом. `id` — номер записи, у сделанных прежней версией — номер статьи. false — возвращать нечего:
    /// запись удалили или сумму поправили руками.
    func undoVoiceSpend(_ id: String, amount: Double, created: Bool) -> Bool {
        let record = UUID(uuidString: id).flatMap { ledger.spend($0) }
        if UUID(uuidString: id) != nil, record.map({ abs($0.amount - amount) < 0.01 }) != true { return false }
        guard let item = ledger.item(record?.itemID ?? id), item.actual >= amount else { return false }
        changeMoney { book in
            if let record {
                book.remove(record.id)
            } else if let i = book.index(item.id) {
                book.items[i].actual = SpendBook.rounded(item.actual - amount)
            }
            if created, let left = book.item(item.id), left.actual < SpendBook.noise, left.planned == 0, book.lines(item.id).isEmpty { book.removeItem(item.id) }
        }
        // Это была оплата этапа частью: этап снова не оплачен целиком.
        if let stage = record?.stageID, paymentLines.first(where: { $0.id == stage })?.isPaid == false { updatePayment(stage) { $0.forgetRest() } }
        return true
    }

    /// Статьи для выбора «Куда записать»: последние выбранные — первыми, подсказка (`suggested`) — самой первой.
    func articleChoices(suggested: String? = nil) -> [ProjectBudgetItem] {
        let book = ledger
        var last: [String: Date] = [:]
        for spend in book.money.spends where spend.createdAt > last[spend.itemID] ?? .distantPast { last[spend.itemID] = spend.createdAt }
        let open = book.items.filter { $0.included && !$0.isPayment }
        return open.enumerated().sorted { a, b in
            let first = a.element.title == suggested, second = b.element.title == suggested
            if first != second { return first }
            let x = last[a.element.id] ?? .distantPast, y = last[b.element.id] ?? .distantPast
            return x != y ? x > y : a.offset < b.offset
        }.map(\.element)
    }

    // MARK: С чем сравниваем потраченное

    /// Карточка «Потрачено»: бюджет хозяина, а пока его нет — смета, и сколько должно быть к сегодня по графику платежей.
    var moneyGauge: MoneyGauge {
        let lines = paymentLines
        return MoneyGauge(spent: budgetActual, limit: budgetLimit(for: activeProjectID), planned: budgetPlanned,
                          schedule: PaymentLine.scheduled(lines), contract: paymentContractSum, paid: lines.reduce(0) { $0 + $1.paid })
    }

    // MARK: «В бюджет объекта»

    /// О чём спросить перед `putToBudget`: в плане вписанное руками или другая смета. nil — переносите сразу.
    func budgetQuestion(_ transfer: BudgetTransfer) -> BudgetQuestion? { ledger.question(transfer) }

    /// Перенести сумму в план — одно место на все экраны, с «Отменить». Тот же источник второй раз не прибавляется, комната
    /// заменяет свою часть общей сметы. Возвращает число статей; 0 — переносить нечего.
    @discardableResult
    func putToBudget(_ transfer: BudgetTransfer, answer: BudgetAnswer? = nil) -> Int {
        let count = changeMoney(undo: "План обновлён") { $0.put(transfer, answer: answer) }
        // Прежняя версия помнила сумму материала стены в настройках — теперь она в самой статье.
        if count > 0, transfer.known > 0 { UserDefaults.standard.removeObject(forKey: Self.oldWallSum + transfer.source) }
        return count
    }

    /// Кнопка переноса: «В бюджет объекта»; уже перенесли — «В бюджете 84 300 ₽», а посчитали заново — «… · обновить».
    func budgetButton(_ transfer: BudgetTransfer) -> (text: String, isDone: Bool) {
        guard let old = ledger.planned(from: transfer.source) else { return ("В бюджет объекта".tr, false) }
        let isDone = abs(old - transfer.total) < 1
        return (String(format: (isDone ? "В бюджете %@" : "В бюджете %@ · обновить").tr, CalculationEngine.money(old)), isDone)
    }

    private static let oldWallSum = "maket.wallMaterial.budget."

    /// Смета по комнатам: у каждой статьи — доли комнат, работы, материалы и мебель отдельно.
    func budgetTransfer(_ estimate: StudioEstimate) -> BudgetTransfer {
        let kind = objectKind
        let lines = estimate.lines.flatMap { line -> [BudgetTransfer.Line] in
            let article = Self.budgetTitle(line.workStage.budgetTitle, kind: kind)
            let room = line.roomID == StudioEstimate.objectRoomID ? nil : line.roomID.uuidString
            let goods: BudgetShare.Part = line.group == "Стены" ? .walls : .materials
            return [BudgetTransfer.Line(article: article, room: room, part: .works, amount: line.labor),
                    BudgetTransfer.Line(article: article, room: room, part: goods, amount: line.material),
                    BudgetTransfer.Line(article: article, room: room, part: .furniture, amount: line.furniture)]
        }
        return BudgetTransfer(source: BudgetTransfer.rooms, scope: .object, lines: BudgetTransfer.joined(lines))
    }

    /// Статья плана для строки расчёта: как у сметы по комнатам, чтобы комната заменяла в ней свою же часть.
    private func budgetArticle(_ name: String) -> String {
        Self.budgetTitle(PurchaseArticle.title(for: name, in: ProjectKind.apartment.budgetTitles) ?? "Отделка", kind: objectKind)
    }

    /// «Цена этого дизайна»: строки с ценами рынка.
    func designTransfer(room: UUID, rows: [(name: String, sum: Double, isWork: Bool)]) -> BudgetTransfer {
        let lines = rows.map { BudgetTransfer.Line(article: budgetArticle($0.name), room: room.uuidString, part: $0.isWork ? .works : .materials, amount: $0.sum) }
        return BudgetTransfer(source: BudgetTransfer.design(room.uuidString), scope: .room, lines: BudgetTransfer.joined(lines), replaces: ["market-" + room.uuidString])
    }

    /// «Сколько купить»: материалы комнаты.
    func materialsTransfer(room: UUID, rows: [(name: String, sum: Double)]) -> BudgetTransfer {
        let lines = rows.map { BudgetTransfer.Line(article: budgetArticle($0.name), room: room.uuidString, part: .materials, amount: $0.sum) }
        return BudgetTransfer(source: BudgetTransfer.materials(room.uuidString), scope: .room, lines: BudgetTransfer.joined(lines))
    }

    /// Материал одной стены: в смете комнаты он заменяет обычную отделку только этой стены.
    func wallTransfer(_ plan: FloorPlan, wall: Int, area: Double, sum: Double) -> BudgetTransfer {
        let room = plan.id.uuidString, all = RoomMaterials.surfaces(plan).wallsNet
        let line = BudgetTransfer.Line(article: budgetArticle("Плитка"), room: room, part: .walls, amount: sum, covers: all > 0 ? min(max(area / all, 0), 1) : 0)
        let source = BudgetTransfer.wall(room, wall)
        return BudgetTransfer(source: source, scope: .room, lines: [line], known: UserDefaults.standard.double(forKey: Self.oldWallSum + source))
    }

    /// Смета по документам, дома или навеса: `id` — номер сметы, `title` — её название (так прежняя версия называла строки).
    func documentTransfer(id: String, title: String, sections: [(title: String, sum: Double)]) -> BudgetTransfer {
        let lines = sections.map { BudgetTransfer.Line(article: $0.title, amount: $0.sum) }
        var old = sections.map { "estimate-" + $0.title }
        old.append("estimate-\(title)-*")
        return BudgetTransfer(source: BudgetTransfer.document(id), scope: .object, lines: lines, replaces: old)
    }

    /// Выбрали мастера в «Сравнить цены мастеров»: его сумма — своей статьёй.
    func bidTransfer(id: String, name: String, sum: Double) -> BudgetTransfer {
        let line = BudgetTransfer.Line(article: String(format: "Мастер: %@".tr, name), amount: sum)
        return BudgetTransfer(source: BudgetTransfer.bid(id), scope: .extra, lines: [line], itemID: "tender-" + id)
    }

    /// Выбранная мебель: по комнатам заменяет мебель сметы. `key` — строка прежней версии.
    func furnitureTransfer(key: String, rooms: [(room: UUID, sum: Double)]) -> BudgetTransfer {
        let article = Self.budgetTitle("Мебель и техника", kind: objectKind)
        let lines = rooms.map { BudgetTransfer.Line(article: article, room: $0.room.uuidString, part: .furniture, amount: $0.sum) }
        return BudgetTransfer(source: BudgetTransfer.furniture(key), scope: .room, lines: BudgetTransfer.joined(lines), replaces: [key])
    }

    // MARK: Закупка → «Потрачено»

    /// Купленное, которого ещё нет в «Потрачено»: `ids` — только что оплаченное, nil — всё пропущенное.
    func purchaseDraft(_ list: ShoppingList, ids: [UUID]? = nil) -> PurchaseDraft? {
        let book = ledger
        return list.purchase(ids) { book.article(for: $0.name, stage: $0.stage) ?? PurchaseArticle.other }
    }

    /// Эта покупка уже записана — чеком из «Чеков» (сняли раньше, чем нажали «Оплатил») или руками: спросить «Это та же покупка?».
    func savedReceipt(for draft: PurchaseDraft, date: Date = Date()) -> SpendPurchase? {
        let spends = objectMoney.linkedSpends
        return SpendBook.twin(.byReceipt, total: draft.total, date: date, in: spends) ?? SpendBook.twin(.byHand, total: draft.total, date: date, in: spends)
    }

    /// Такую же сумму уже записали в этот день — руками, голосом или чеком: предупредить, но не мешать.
    func similarSpend(_ amount: Double, date: Date?) -> SpendPurchase? {
        guard amount > 0, let date else { return nil }
        return SpendBook.purchases(objectMoney.linkedSpends).first { purchase in
            guard let day = purchase.date, Calendar.current.isDate(day, inSameDayAs: date) else { return false }
            return abs(purchase.total - amount) < 1
        }
    }

    /// Одно ближайшее дело вкладки «Деньги» — жёлтая кнопка под «Потрачено».
    var moneyNext: MoneyNext {
        let list = activeProjectID.flatMap { ShoppingListStore().current($0.uuidString) }
        return MoneyNext.of(payment: nextPayment, unrecorded: list.flatMap { purchaseDraft($0) })
    }

    /// Что на верхней карточке вкладки. `isEstimated` — «Ремонт обойдётся от … до …» есть чем заполнить (`smetaRange()`).
    func moneyTop(isEstimated: Bool) -> MoneyTop {
        let list = activeProjectID.flatMap { ShoppingListStore().current($0.uuidString) }
        return MoneyTop.of(spent: budgetActual, cap: MoneyGauge.cap(limit: budgetLimit(for: activeProjectID), planned: budgetPlanned),
                           isEstimated: isEstimated, hasRecords: !objectMoney.isEmpty || !paymentStages.isEmpty || list?.isEmpty == false)
    }

    /// «Записать без чека»: по ценам списка или вписанной суммой (`total`). Список отмечен записанным; «Отменить» вернёт и его.
    func recordPurchase(_ draft: PurchaseDraft, total: Double? = nil, list: Binding<ShoppingList>) {
        finishPurchase(draft, list: list, message: "Записано в «Потрачено»") { $0.record(draft, total: total, what: Self.purchaseText) }
    }

    /// «Это та же покупка»: чек уже в «Потрачено», список только отмечаем.
    func claimReceipt(_ purchase: SpendPurchase, for draft: PurchaseDraft, list: Binding<ShoppingList>) {
        finishPurchase(draft, list: list, message: "Записано в «Потрачено»") { ledger in
            ledger.claim(purchase.id)
            return purchase.id
        }
    }

    /// «Не записывать»: больше не предлагаем. Нажали случайно — «Отменить».
    func skipPurchase(_ draft: PurchaseDraft, list: Binding<ShoppingList>) {
        let old = list.wrappedValue
        list.wrappedValue.markSpendRecorded(draft.itemIDs)
        UndoCenter.shared.offer("Покупка не записана".tr) { Self.restoreMarks(draft.itemIDs, from: old, list: list) }
    }

    /// Цену в списке поправили: записанное по ценам списка меняется следом, купленное по чеку — нет. Звать после правки товара.
    func followPrices(_ list: Binding<ShoppingList>) {
        guard !list.wrappedValue.priceDrift().isEmpty else { return }
        var edited = list.wrappedValue
        changeMoney { $0.followPrices(&edited) }
        list.wrappedValue = edited
    }

    /// «Не куплено» у записанного товара, и человек согласился убрать его сумму: отметка снимается, сумма уходит из
    /// «Потрачено». «Отменить» вернёт и то и другое.
    func takeBack(_ id: UUID, list: Binding<ShoppingList>) {
        let old = list.wrappedValue
        var next = old
        next.setStatus(.needed, of: id)
        let back = next.unrecord(id), before = ledger
        withAnimation(.snappy) {
            if !back.isEmpty { changeMoney { $0.apply(back) } }
            list.wrappedValue = next
        }
        offerMoneyUndo("Убрано из «Потрачено»", MoneyUndo(object: activeProjectID, before: before, after: ledger)) {
            Self.restoreMarks([id], from: old, list: list, bought: true)
        }
    }

    private func finishPurchase(_ draft: PurchaseDraft, list: Binding<ShoppingList>, message: String, _ change: (inout MoneyLedger) -> UUID?) {
        let old = list.wrappedValue, before = ledger
        guard let purchase = withAnimation(.snappy, { changeMoney(change) }) else { return }
        list.wrappedValue.markSpendRecorded(draft.itemIDs, purchase: purchase)
        offerMoneyUndo(message, MoneyUndo(object: activeProjectID, before: before, after: ledger)) { Self.restoreMarks(draft.itemIDs, from: old, list: list) }
    }

    /// «Отменить» возвращает отметки и в файл списка: экран закупки к этому времени могли закрыть.
    private static func restoreMarks(_ ids: [UUID], from old: ShoppingList, list: Binding<ShoppingList>, bought: Bool = false) {
        let io = ShoppingListStore()
        guard var saved = io.load(old.projectKey) else {
            // Пример на снимках экрана на диске не лежит.
            if list.wrappedValue.projectKey == old.projectKey { list.wrappedValue.restoreMarks(ids, from: old, bought: bought) }
            return
        }
        saved.restoreMarks(ids, from: old, bought: bought)
        try? io.save(saved)
        if list.wrappedValue.projectKey == old.projectKey { list.wrappedValue = saved }
    }

    /// «Плиточный клей, затирка и ещё 3».
    nonisolated static func purchaseText(_ names: [String]) -> String {
        SpendBook.what(names.map(\.tr), more: { String(format: "и ещё %lld".tr, $0) })
    }

    // MARK: Чеки

    /// Покупка, к которой похоже относится чек: записана без него рядом по дню и сумме — приложить, а не прибавить ещё раз. В чеке
    /// бывает и то, чего в закупке не было, и сумма другая — тогда узнаём покупку по товарам (`items`).
    func recordedPurchase(total: Double, date: Date?, items: [ReceiptItem] = []) -> SpendPurchase? {
        let day = date ?? Date(), book = ledger
        if let twin = SpendBook.twin(.withoutReceipt, total: total, date: day, in: objectMoney.linkedSpends) { return twin }
        let list = items.isEmpty ? nil : ShoppingListStore().current((activeProjectID ?? Self.looseWorkID).uuidString)
        return list?.purchases(in: items).lazy.filter { book.isPlanned($0) }.compactMap { book.purchase($0) }
            .first { purchase in purchase.total <= total && purchase.date.map { abs($0.timeIntervalSince(day)) <= 3 * 86_400 } == true }
    }

    /// Сохранить чек с фото и записать его сумму. Возвращает номер покупки (для списка закупки) и как всё вернуть
    /// («Отменить запись» на экране чека — `undoMoney`).
    @discardableResult
    func saveReceipt(_ receipt: ReceiptRecord, photo: UIImage?, to target: MoneyLedger.ReceiptTarget, marksList: Bool = false) -> (purchase: UUID?, undo: MoneyUndo) {
        let before = ledger
        var saved = before.numbered(receipt)
        // Тот же чек уже записан: ни суммы, ни второго фото — только товары и подпись, если их не было.
        if let known = before.receipt(saved.id), before.recorded(known).amount != 0 {
            saved.photoID = known.photoID
            changeMoney { $0.save(saved, to: target, what: Self.purchaseText) }
            return (before.money.spends.first { $0.receiptID == saved.id }?.purchaseID, MoneyUndo(object: activeProjectID, before: before, after: ledger))
        }
        let amount = CalculationEngine.money(receipt.total)
        saved.photoID = photo.flatMap { try? addProjectPhoto($0, caption: "Чек".tr + " · " + amount, roomID: nil, wall: nil, hidden: nil) } ?? receipt.photoID
        let purchase = withAnimation(.snappy) { changeMoney { $0.save(saved, to: target, what: Self.purchaseText) } }
        var undo = MoneyUndo(object: activeProjectID, before: before, after: ledger)
        undo.photo = photo == nil ? nil : saved.photoID
        if purchase != nil {
            let shop = ["Чек".tr, receipt.storeName].filter { !$0.isEmpty }.joined(separator: " ")
            let articles = ledger.recorded(saved).itemIDs.compactMap { ledger.item($0)?.displayTitle }.joined(separator: ", ")
            let count = diary.count
            let place = articles.isEmpty ? "" : " → «" + articles + "»"
            addDiary(shop + ": " + amount + place)
            if diary.count > count { undo.diary = diary.first?.id }
        }
        return (purchase, marksList ? marked(by: [saved.id], undo) : undo)
    }

    /// Пачка чеков с одного снимка — одним действием: фото одно на всех, «Отменить запись» уберёт все сразу. nil — записывать нечего.
    func saveReceipts(_ all: [(receipt: ReceiptRecord, target: MoneyLedger.ReceiptTarget)], photo: UIImage?) -> MoneyUndo? {
        guard !all.isEmpty else { return nil }
        let before = ledger, total = CalculationEngine.money(all.reduce(0) { $0 + $1.receipt.total })
        let picture = photo.flatMap { try? addProjectPhoto($0, caption: String(format: "Чеков: %lld".tr, all.count) + " · " + total, roomID: nil, wall: nil, hidden: nil) }
        var ids: [UUID] = []
        withAnimation(.snappy) {
            changeMoney { book in
                for one in all {
                    var receipt = book.numbered(one.receipt)
                    receipt.photoID = picture
                    book.save(receipt, to: one.target, what: Self.purchaseText)
                    ids.append(receipt.id)
                }
            }
        }
        var undo = MoneyUndo(object: activeProjectID, before: before, after: ledger)
        undo.photo = picture
        let count = diary.count
        addDiary(String(format: "Чеков: %lld".tr, all.count) + ": " + total)
        if diary.count > count { undo.diary = diary.first?.id }
        return marked(by: ids, undo)
    }

    /// Покупки с чека, которые стояли в закупке, — сразу купленные: отдельной кнопки не нужно, «Отменить запись» вернёт и их.
    private func marked(by receipts: [UUID], _ undo: MoneyUndo) -> MoneyUndo {
        let io = ShoppingListStore(), key = (activeProjectID ?? Self.looseWorkID).uuidString
        guard var list = io.load(key) else { return undo }
        let old = list
        var out = undo
        for id in receipts {
            guard let receipt = ledger.receipt(id), receipt.total > 0, let purchase = ledger.money.spends.first(where: { $0.receiptID == id })?.purchaseID else { continue }
            let ids = list.markBought(by: receipt.items)
            guard !ids.isEmpty else { continue }
            changeMoney { $0.claim(purchase) }
            list.markSpendRecorded(ids, purchase: purchase)
            out.bought += ids
        }
        guard !out.bought.isEmpty, (try? io.save(list)) != nil else { return undo }
        out.list = old
        NotificationCenter.default.post(name: ShoppingListStore.received, object: key)
        return MoneyUndo(object: out.object, before: out.before, after: ledger, diary: out.diary, photo: out.photo, list: old, bought: out.bought)
    }

    /// Чек лежит незаписанным («не записан в «Потрачено»») — записать его сумму в статью, к покупке или к платежу.
    @discardableResult
    func fileReceipt(_ id: UUID, to target: MoneyLedger.ReceiptTarget) -> UUID? {
        let purchase = changeMoney(undo: "Записано в «Потрачено»") { $0.file(id, to: target, what: Self.purchaseText) }
        return purchase
    }

    /// «Отметить купленным: 3» на странице чека (`list.matches(receipt.items)`): его сумма уже в «Потрачено», поэтому список
    /// только отмечаем — той же покупкой. Чек «только хранится» — купленное предложим записать, как после «Оплатил».
    func markBought(by receipt: ReceiptRecord, list: Binding<ShoppingList>) {
        let old = list.wrappedValue, before = ledger
        var next = old
        let ids = next.markBought(by: receipt.items, unrecorded: before.recorded(receipt).amount != 0)
        guard !ids.isEmpty else { return }
        if let purchase = before.money.spends.first(where: { $0.receiptID == receipt.id })?.purchaseID {
            changeMoney { $0.claim(purchase) }
            next.markSpendRecorded(ids, purchase: purchase)
        } else if before.recorded(receipt).amount != 0 {
            next.markSpendRecorded(ids)
        }
        withAnimation(.snappy) { list.wrappedValue = next }
        offerMoneyUndo("Отмечено в закупке", MoneyUndo(object: activeProjectID, before: before, after: ledger), always: true) {
            Self.restoreMarks(ids, from: old, list: list, bought: true)
        }
    }

    /// Удалить чек: `keepSpend` — сумма остаётся в «Потрачено», иначе уходит вместе с ним. Фото остаётся в «Фото и файлах».
    func removeReceipt(_ id: UUID, keepSpend: Bool) { changeMoney(undo: "Чек удалён") { $0.removeReceipt(id, keepSpend: keepSpend) } }

    /// Чеки, новые первыми, — с подписью и статьёй для списка.
    var receiptRows: [ReceiptRow] {
        let book = ledger
        return book.money.receipts.map { receipt in
            let recorded = book.recorded(receipt)
            return ReceiptRow(receipt: receipt, articles: recorded.itemIDs.compactMap { book.item($0)?.displayTitle }, recorded: recorded.amount)
        }.sorted { $0.date > $1.date }
    }

    // MARK: Платежи по договору

    /// Платежи по графику с суммами: сколько за этап, заплачено, сколько сейчас и сколько удержано.
    var paymentLines: [PaymentLine] { ledger.payments(paymentStages, contract: paymentContractSum) }
    /// Ближайший платёж: просроченный, потом по дате; nil — платить нечего.
    var nextPayment: PaymentLine? { PaymentLine.upcoming(paymentLines).first }

    /// «Оплата по договору: Аванс» — подпись траты и название статьи, если обычные статьи не выбраны.
    func paymentTitle(_ stage: PaymentStage) -> String { String(format: "Оплата по договору: %@".tr, stage.title.tr) }

    /// Отметить платёж с «Отменить». `amount` — сколько заплатили сейчас, nil — сколько положено (без удержания или удержанный
    /// остаток). `keepsRest` — заплатили меньше: остальное остаётся в графике. `items` — «За что платим»; nil — как выбрали раньше.
    /// false — ничего не записали: пока окно было открыто, платёж уже отметили (второе касание или другой человек), или суммы нет.
    /// `offer: false` — «Отменить» предложит сам вызвавший (Ника).
    @discardableResult
    func payPayment(_ line: PaymentLine, amount: Double? = nil, keepsRest: Bool = false, items: [String]? = nil, date: Date = Date(), offer: Bool = true) -> Bool {
        guard inObject, let current = paymentLines.first(where: { $0.id == line.id }), abs(current.paid - line.paid) < 0.01, current.isOpen else { return false }
        let before = ledger
        if let items { updatePayment(line.id) { $0.itemIDs = items } }
        let stage = paymentStages.first { $0.id == line.id } ?? line.stage
        let title = paymentTitle(stage)
        guard withAnimation(.snappy, { changeMoney { $0.pay(stage, amount: amount ?? current.now, title: title, date: date) } }) != nil else { return false }
        if keepsRest, let amount { keepRest(current, paying: amount) }
        if offer { offerMoneyUndo("Оплата отмечена", MoneyUndo(object: activeProjectID, before: before, after: ledger, stage: current.stage)) }
        return true
    }

    /// «Изменить сумму» у оплаченного: сколько по этапу заплачено всего.
    func correctPayment(_ line: PaymentLine, total: Double) {
        let before = ledger
        withAnimation(.snappy) { markPaymentPaid(line.stage, amount: total) }
        offerMoneyUndo("Сумма изменена", MoneyUndo(object: activeProjectID, before: before, after: ledger))
    }

    /// Снять отметку с «Отменить».
    func unpayPayment(_ stage: PaymentStage) {
        let before = ledger, old = paymentStages.first { $0.id == stage.id }
        unmarkPaymentPaid(stage)
        offerMoneyUndo("Отметка оплаты снята", MoneyUndo(object: activeProjectID, before: before, after: ledger, stage: old))
    }

    /// Поправить этап графика: дата, кому, напоминание, удержание.
    func updatePayment(_ id: UUID, _ change: (inout PaymentStage) -> Void) {
        setPaymentStages(paymentStages.map { stage in
            guard stage.id == id else { return stage }
            var edited = stage
            change(&edited)
            return edited
        })
    }

    /// «За что платим»: статьи расходов этапа. Уже отмеченная оплата сразу раскладывается по ним.
    func setPaymentItems(_ ids: [String], for id: UUID) {
        updatePayment(id) { $0.itemIDs = ids }
        guard let stage = paymentStages.first(where: { $0.id == id }), paymentPaid(stage) != nil else { return }
        let title = paymentTitle(stage)
        changeMoney { $0.assign(stage, title: title) }
    }

    /// Акты, которые человек сам привязал к платежу.
    func paymentActs(_ stage: PaymentStage) -> [RoomAcceptanceAct] {
        let acts = objectWorks.acts
        return (stage.actIDs ?? []).compactMap { id in acts.first { $0.id == id } }
    }

    func paymentActState(_ stage: PaymentStage) -> PaymentActState {
        PaymentActState(stage, acts: Dictionary(objectWorks.acts.map { ($0.id, $0.signedByBoth) }, uniquingKeysWith: { first, _ in first }))
    }

    func setPaymentActs(_ ids: [UUID], for id: UUID) { updatePayment(id) { $0.actIDs = ids } }

    /// «Составить акт» из платежа: готовый акт сразу привязан к нему.
    func attachAct(_ act: UUID, to id: UUID) {
        updatePayment(id) { stage in
            var ids = stage.actIDs ?? []
            if !ids.contains(act) { ids.append(act) }
            stage.actIDs = ids
        }
    }

    /// Квитанции платежа, новые первыми. У прежней версии чек помнил статью платежа, а не сам этап.
    func paymentReceipts(_ stage: PaymentStage) -> [ReceiptRecord] {
        let item = MoneyLedger.paymentItemID(stage.id)
        return objectMoney.receipts.filter { $0.stageID == stage.id || $0.budgetItemID == item }.sorted { ($0.date ?? $0.createdAt) > ($1.date ?? $1.createdAt) }
    }

    // MARK: Отправить

    /// «На что ушло» текстом: статьи с планом и тратами.
    var spendReport: String {
        let book = ledger
        var out = [String(format: "Потрачено: %@".tr, projectDisplayName) + " — " + CalculationEngine.money(budgetActual)]
        for item in book.items where item.included && (item.planned > 0 || item.actual > 0) {
            out.append("")
            out.append(item.displayTitle + ": " + item.amountsText)
            out += book.lines(item.id).map { line in
                "• " + [line.title, line.subtitle].filter { !$0.isEmpty }.joined(separator: " · ") + " — " + CalculationEngine.money(line.record.amount)
            }
        }
        return out.joined(separator: "\n")
    }

    /// Для Ники, на вопрос «на что ушло»: последние траты по строке — «22 дек., плиточный клей (Леруа): 9 554 ₽, статья
    /// «Отделка»». Имён мастеров здесь нет: из получателей — только магазины.
    func spendDigest(_ count: Int = 10) -> [String] {
        // «Сколько я потратил в декабре»: итоги месяцев, чтобы не складывать на глаз.
        let months = MoneyForecast.months(ledger).prefix(6).map { month in
            "За \(month.month.formatted(.dateTime.month(.wide).year())): \(CalculationEngine.money(month.sum)), больше всего — «\(month.most)»"
        }
        return months + ledger.rows(withRest: false).prefix(count).map { row in
            let record = row.line.record, name = row.line.title
            let isShop = record.stageID == nil && (record.receiptID != nil || record.source == .shopping)
            let shop = isShop && !record.payee.isEmpty && name != record.payee ? " (" + record.payee + ")" : ""
            let title = !isShop && name == record.payee ? "Трата".tr : name
            let day = record.date.map { $0.formatted(.dateTime.day().month(.abbreviated)) + ", " } ?? ""
            let sum = CalculationEngine.money(record.amount)
            return "\(day)\(title)\(shop): \(sum), статья «\(row.item.displayTitle)»"
        }
    }

    /// Таблица трат (первая строка — заголовок) для «Отправить»: дата, статья, на что, кому, сумма, чек.
    var spendTable: [[String]] {
        let rows = ledger.rows().map { row -> [String] in
            let record = row.line.record
            return [record.date.map { $0.formatted(date: .numeric, time: .omitted) } ?? "", row.item.displayTitle, row.line.title, record.payee,
                    ShoppingList.csvNumber(record.amount), record.receiptID == nil ? "" : "чек".tr]
        }
        return [["Дата", "Статья", "На что", "Кому", "Сумма", "Чек"].map(\.tr)] + rows
    }
}

// MARK: - Подписи

/// Чек в списке «Чеки»: первой строкой — магазин или что купили, рядом статья.
struct ReceiptRow: Identifiable {
    let receipt: ReceiptRecord
    let articles: [String]
    /// Сколько из него в «Потрачено»; 0 — чек только хранится.
    let recorded: Double

    var id: UUID { receipt.id }
    var date: Date { receipt.date ?? receipt.createdAt }

    /// «Леруа Мерлен», «Плиточный клей, затирка», а без подписи — «Чек от 22 дек.».
    var title: String {
        let known = [receipt.storeName, receipt.what].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
        return known ?? String(format: "Чек от %@".tr, date.formatted(.dateTime.day().month(.abbreviated)))
    }

    /// «22 дек. · Отделка», «22 дек. · не записан в «Потрачено»».
    var subtitle: String {
        let place: String
        if !articles.isEmpty { place = articles.joined(separator: ", ") }
        else { place = receipt.stageID == nil ? "не записан в «Потрачено»".tr : "к платежу по договору".tr }
        return [date.formatted(.dateTime.day().month(.abbreviated)), receipt.storeName.isEmpty ? "" : receipt.what, place].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

extension ProjectBudgetItem {
    /// Готовые статьи переводятся, свои — как назвал человек.
    var displayTitle: String { PurchaseArticle.builtIn.contains(title) ? title.tr : title }
    /// «Оплата по договору: …» — статья платежа, для которого не выбрали обычные статьи.
    var isPayment: Bool { id.hasPrefix(SpendBook.paymentPrefix) }
    var overspent: Double { planned > 0 ? max(0, actual - planned) : 0 }

    /// Этап договора, за который эта статья; nil — обычная статья.
    var stageID: UUID? { isPayment ? UUID(uuidString: String(id.dropFirst(SpendBook.paymentPrefix.count))) : nil }

    /// «120 000 ₽ из 300 000 ₽»; без плана — «120 000 ₽ · план не указан»; ни плана, ни трат — «план не указан — вписать».
    var amountsText: String {
        if planned <= 0, actual < SpendBook.noise, !isPayment { return "план не указан — вписать".tr }
        let spent = CalculationEngine.money(actual)
        return planned > 0 ? String(format: "%@ из %@".tr, spent, CalculationEngine.money(planned)) : spent + " · " + "план не указан".tr
    }
}

extension SpendLine {
    /// «Плитка в ванную»; без подписи — кому или откуда запись.
    var title: String {
        // Меньше нуля — сумму статьи поправили после записей (прежняя версия у соавтора).
        if origin == .rest { return (record.amount < 0 ? "Поправка суммы" : "Внесено раньше одной суммой").tr }
        if origin == .oldPayment { return "Оплата по договору".tr }
        if !record.what.isEmpty { return record.what }
        if record.stageID != nil { return "Оплата по договору".tr }
        if !record.payee.isEmpty { return record.payee }
        if record.amount < 0 { return "Возврат".tr }
        return (record.receiptID == nil ? "Трата" : "Покупка по чеку").tr
    }

    /// «22 дек. · Леруа · чек».
    var subtitle: String {
        let payee = record.what.isEmpty ? "" : record.payee
        return [record.date.map { $0.formatted(.dateTime.day().month(.abbreviated)) } ?? "без даты".tr, payee, record.receiptID == nil ? "" : "чек".tr]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

extension BudgetQuestion {
    /// Вопрос перед переносом в план.
    var title: String {
        switch (kind, suggested) {
        case (.hand, .replace): return String(format: "Заменить %@ на %@?".tr, CalculationEngine.money(old), CalculationEngine.money(replaced))
        case (.hand, .add): return String(format: "В плане уже %@. Прибавить %@?".tr, CalculationEngine.money(old), CalculationEngine.money(added - old))
        case (.estimate, _): return String(format: "В плане уже %@ — по другой смете или цене мастера. Заменить?".tr, CalculationEngine.money(old))
        }
    }

    /// Кнопки: «Заменить · 340 000 ₽», «Прибавить · 640 000 ₽» — сколько станет в плане. Третья — «Оставить как есть».
    func button(_ answer: BudgetAnswer) -> String {
        let word = answer == .replace ? "Заменить".tr : "Прибавить".tr
        return word + " · " + CalculationEngine.money(answer == .replace ? replaced : added)
    }
}

extension MoneyGauge {
    /// Вывод карточки «Потрачено». nil — сравнивать не с чем: предложить вписать бюджет.
    var verdictText: String? {
        switch verdict {
        case .unknown: return nil
        case .over(let sum): return String(format: "Перерасход %@".tr, CalculationEngine.money(sum))
        case .estimateOver(let sum): return String(format: "Смета больше бюджета на %@".tr, CalculationEngine.money(sum))
        case .ahead: return (scheduleCoversAll ? "В бюджет укладываетесь, но тратите быстрее графика" : "В бюджет укладываетесь, но по договору заплатили раньше графика").tr
        case .fits: return "Укладываетесь".tr
        }
    }

    /// «из 1 200 000 ₽ по бюджету» или «… по смете».
    var capText: String? {
        guard cap > 0 else { return nil }
        return String(format: (capIsLimit ? "из %@ по бюджету" : "из %@ по смете").tr, CalculationEngine.money(cap))
    }

    /// Отдельной строкой под полосой. Договор только на часть ремонта — рядом с графиком заплаченное по нему, а не все траты.
    var scheduleText: String? {
        guard let schedule, schedule > 0 else { return nil }
        guard scheduleCoversAll else {
            return String(format: "По договору к сегодня — %@, заплачено %@".tr, CalculationEngine.money(schedule), CalculationEngine.money(paid))
        }
        return String(format: "К сегодняшнему дню по графику — %@".tr, CalculationEngine.money(schedule))
    }
}

extension PaymentLine {
    private static let weekdays = ["Платёж в воскресенье", "Платёж в понедельник", "Платёж во вторник", "Платёж в среду", "Платёж в четверг",
                                   "Платёж в пятницу", "Платёж в субботу"]

    /// «Платёж в пятницу», «Платёж просрочен», «Платёж 24 янв.».
    var whenText: String {
        switch when() {
        // 10 % оставляют до исправления; другая доля — заплатили за сделанное, остальное потом.
        case .held: return (stage.hold == 10 ? "Остаток — после исправления замечаний" : "Остаток — когда доделает").tr
        case .noDate: return "Следующий платёж".tr
        case .overdue: return "Платёж просрочен".tr
        case .today: return "Платёж сегодня".tr
        case .tomorrow: return "Платёж завтра".tr
        case .weekday(let day): return Self.weekdays[max(0, day - 1) % 7].tr
        case .later(let date): return String(format: "Платёж %@".tr, date.formatted(.dateTime.day().month(.abbreviated)))
        }
    }

    /// «Олег, Аванс · 150 000 ₽».
    var whoText: String {
        [stage.payee, stage.title.tr].filter { !$0.isEmpty }.joined(separator: ", ") + (now > 0 ? " · " + CalculationEngine.money(now) : "")
    }

    /// Плитка «Платежи»: «оплачено 2 из 4»; nil — графика нет.
    static func tileText(_ lines: [PaymentLine]) -> String? {
        progress(lines).map { String(format: "оплачено %lld из %lld".tr, $0.paid, $0.total) }
    }
}

extension PaymentStage {
    /// «30 % · до начала работ — на закупку материалов».
    var termsText: String {
        let share = CalculationEngine.format(percent) + " %"
        let terms = condition.trimmingCharacters(in: .whitespacesAndNewlines)
        return terms.isEmpty ? share : share + " · " + terms.tr
    }
}

extension MoneyNext {
    /// Мелкая строка, крупная строка и кнопка карточки.
    var texts: (caption: String, title: String, button: String) {
        switch self {
        case .payment(let line): return (line.whenText, line.whoText, "Открыть".tr)
        case .recordPurchase(let draft):
            return ("Куплено, но не записано".tr, AppStore.purchaseText(draft.names) + " · " + CalculationEngine.money(draft.total), "Записать".tr)
        case .scanReceipt: return ("Купили материалы?".tr, "Снимите чек — сумма запишется сама".tr, "Снять чек".tr)
        }
    }
}

extension PaymentActState {
    /// Строка про акт у платежа; nil — про акт не пишем (аванс).
    var text: String? {
        switch self {
        case .notNeeded: return nil
        case .notChosen: return "Акт не выбран".tr
        case .waiting(let signed, let total): return total == 1 ? "Акт ещё не подписан".tr : String(format: "Подписано актов: %lld из %lld".tr, signed, total)
        case .signed(let total): return total == 1 ? "Акт подписан обоими".tr : "Акты подписаны обоими".tr
        }
    }

    var isSigned: Bool {
        if case .signed = self { return true }
        return false
    }
}
