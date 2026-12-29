import SwiftUI

// MARK: - Деньги объекта: хватит ли, где сберечь, сколько платить за сделанное, «отдал Артёму…»
// Счёт — Core/MoneyForecast.swift (под тестами); здесь — откуда берём данные.

/// Одно место, где можно сберечь: что поменять, на сколько дешевле и куда идти.
struct MoneySaving: Identifiable {
    let title: String
    let note: String
    let sum: Double
    let place: AppPlace
    var id: String { title + note }
}

@MainActor extension AppStore {
    /// Бюджет хозяина, а пока его нет — смета.
    var moneyForecast: MoneyForecast { MoneyForecast.make(ledger, cap: moneyGauge.cap) }

    /// Где сберечь: лишнее из закупки, магазины дешевле, отделка попроще. Каждая сумма — настоящая: из закупки, найденных цен и сметы
    /// этих же комнат; ничего не нашлось — пусто. Считает сметы комнат, поэтому не при перерисовке.
    func savings(limit: Int = 3) async -> [MoneySaving] {
        var out: [MoneySaving] = []
        let list = ShoppingListStore().current((activeProjectID ?? Self.looseWorkID).uuidString)
        if let list {
            let table = ShopTable.make(list, money: objectMoney, city: projectCityOrNil)
            // Сравниваем с тем, что стоит в закупке, и только те позиции, у которых есть обе цены.
            let gain = table.rows.reduce(0.0) { sum, row in
                guard let now = row.need.listPerUnit, let best = row.best, now > 0 else { return sum }
                return sum + max(0, now * row.need.amount - best.total)
            }
            if gain >= 500 { out.append(MoneySaving(title: "Материалы в магазинах дешевле".tr, note: "тот же список, другие магазины".tr, sum: gain, place: .compareShops)) }
            let extra = Leftover.total(Leftover.list(list.items, reserve: list.reserve))
            if extra >= 500 { out.append(MoneySaving(title: "Вернуть лишнее в магазин".tr, note: "пока принимают".tr, sum: extra, place: .shopping)) }
        }
        out += await cheaperFinish()
        return Array(out.sorted { $0.sum > $1.sum }.prefix(limit))
    }

    /// Пол и стены попроще — по каждой комнате с дизайном, настоящей сметой до и после.
    private func cheaperFinish() async -> [MoneySaving] {
        let rooms = floorPlans.compactMap { plan in plan.chosenProposal.map { (plan: plan, design: $0) } }.prefix(8)
        guard !rooms.isEmpty else { return [] }
        let options = studioEstimateOptions()
        var out: [MoneySaving] = []
        for room in rooms {
            func total(_ design: DesignProposal) -> Double { StudioEstimate.make([(plan: room.plan, proposal: design)], options: options).total }
            let now = total(room.design)
            if let floor = RoomBudget.floor(0, now: room.design.floor.pattern), floor != room.design.floor.pattern {
                var next = room.design
                next.floor.pattern = floor
                let gain = now - total(next), name = FinishCatalog.floors.first { $0.id == floor }?.name.tr ?? ""
                if gain >= 1_000 { out.append(MoneySaving(title: room.plan.name + ": " + "пол попроще".tr, note: name, sum: gain, place: .room(room.plan.id, .design))) }
            }
            if let walls = RoomBudget.walls(0, now: room.design.walls.pattern), walls != room.design.walls.pattern {
                var next = room.design
                next.walls.pattern = walls
                let gain = now - total(next), name = WallFinishCatalog.finish(walls)?.name.tr ?? "Краска".tr
                if gain >= 1_000 { out.append(MoneySaving(title: room.plan.name + ": " + "стены попроще".tr, note: name, sum: gain, place: .room(room.plan.id, .design))) }
            }
            await Task.yield()
            if Task.isCancelled { return [] }
        }
        return out
    }

    // MARK: Вернуть лишнее

    /// «Вернул» с вкладки «Деньги»: список закупки — из файла, деньги уходят из «Потрачено», «Отменить» возвращает и то и другое.
    func giveBack(_ item: Leftover) {
        let io = ShoppingListStore(), key = (activeProjectID ?? Self.looseWorkID).uuidString
        guard let old = io.load(key) else { return }
        var list = old
        let before = ledger, back = list.giveBack(item.id, count: item.count)
        guard (try? io.save(list)) != nil else { storageError = "Список не сохранился: на iPhone нет места.".tr; return }
        if !back.isEmpty { changeMoney { $0.apply(back) } }
        let undo = MoneyUndo(object: activeProjectID, before: before, after: ledger)
        NotificationCenter.default.post(name: ShoppingListStore.received, object: key)
        Haptics.success()
        UndoCenter.shared.offer("Вернули в магазин".tr) { [weak self] in
            guard back.isEmpty || self?.undoMoney(undo) == true else { return }
            try? io.save(old)
            NotificationCenter.default.post(name: ShoppingListStore.received, object: key)
        }
    }

    func keepLeftover(_ item: Leftover) { ShopDesk.edit((activeProjectID ?? Self.looseWorkID).uuidString) { $0.setLeftover(0, of: item.id) } }

    // MARK: Платить за сделанное

    /// Платежи этого же человека: он делает работу целиком, а не по строкам графика.
    private func lines(of line: PaymentLine) -> [PaymentLine] {
        let who = line.stage.payee
        guard line.stage.payeeID != nil || !who.isEmpty else { return [line] }
        return paymentLines.filter { ($0.stage.payeeID != nil && $0.stage.payeeID == line.stage.payeeID) || (!who.isEmpty && $0.stage.payee == who) }
    }

    /// Сколько сделал получатель платежа — по графику работ и задачам. nil — ему ничего не поручали: судить не по чему.
    func fairPay(_ line: PaymentLine) -> FairPay? {
        let who = line.stage.payee.trimmingCharacters(in: .whitespacesAndNewlines), id = line.stage.payeeID
        guard id != nil || !who.isEmpty else { return nil }
        let calendar = Calendar.current
        var jobs = objectWorks.schedule.filter { $0.kind == .work && ($0.assigneeID != nil && $0.assigneeID == id || !who.isEmpty && $0.assignee == who) }.map { work -> FairPay.Job in
            let days = max(1, (calendar.dateComponents([.day], from: work.start, to: work.end).day ?? 0) + 1)
            return FairPay.Job(share: work.status == .done ? 1 : work.status == .inProgress ? work.progress : 0, weight: Double(days))
        }
        // Работ в графике нет — судим по задачам.
        if jobs.isEmpty, !who.isEmpty {
            jobs = projectTasks.filter { $0.assignee == who }.map { FairPay.Job(share: $0.status == .done ? 1 : 0) }
        }
        return FairPay.make(jobs, lines: lines(of: line))
    }

    /// Последние снимки его работы — чтобы платить не вслепую.
    func workPhotos(_ line: PaymentLine, limit: Int = 6) -> [UUID] {
        let who = line.stage.payee, id = line.stage.payeeID
        let reports = objectWorks.reports.filter { ($0.authorID != nil && $0.authorID == id) || (!who.isEmpty && $0.author == who) }.sorted { $0.date > $1.date }
        return Array(reports.flatMap(\.photos).prefix(limit))
    }

    /// Заплатили часть этапа: остальное остаётся к оплате, а не пропадает.
    func keepRest(_ line: PaymentLine, paying amount: Double) {
        guard !line.isPaid else { return }
        updatePayment(line.id) { $0.keepRest(of: line.full, paying: amount) }
    }

    // MARK: «Отдал Артёму двадцать тысяч за плитку»

    /// Кому платил человек этой фразой: имя из команды или из графика платежей.
    private func payees() -> [String] {
        Array(Set(projectTeam.map(\.name) + paymentLines.map(\.stage.payee)).filter { !$0.isEmpty }).sorted()
    }

    /// Трата голосом с разбором фразы: кому и за что. Человек стоит в графике платежей — это оплата его этапа, и остаток
    /// пересчитывается; нет — трата с его именем. `answer` — что сказать: «Артём: осталось 32 000 ₽».
    func addVoiceSpend(_ amount: Double, article: String, phrase: String) -> (undo: AssistantDataUndo?, answer: String?) {
        let said = SpendPhrase.read(phrase, people: payees())
        // «За плитку» — в списке трат «Плитка».
        let what = NikaPurchase.list(said.what).map(\.name).joined(separator: ", ")
        guard let who = said.who else {
            let known = Set(budgetItems.map(\.id))
            guard let saved = addSpend(amount.rounded(), what: what, article: article, source: .voice) else { return (nil, nil) }
            return (.spend(project: activeProjectID, itemID: saved.id.uuidString, amount: saved.amount, created: !known.contains(saved.itemID)), nil)
        }
        let open = PaymentLine.upcoming(paymentLines).filter { $0.stage.payee == who || projectTeam.first { $0.name == who }?.id == $0.stage.payeeID && $0.stage.payeeID != nil }
        let known = Set(budgetItems.map(\.id))
        if let line = open.first {
            let title = what.isEmpty ? paymentTitle(line.stage) : what
            let item = line.stage.itemIDs?.first { id in budgetItems.contains { $0.id == id } }
            let saved = changeMoney { book -> SpendRecord? in
                guard let id = item ?? book.addItem(book.article(like: article)) else { return nil }
                return book.add(SpendRecord(itemID: id, amount: amount.rounded(), what: title, payee: who, stageID: line.id, source: .voice))
            }
            guard let saved else { return (nil, nil) }
            keepRest(line, paying: amount)
            // Отдали больше, чем стоил этап: лишнее — в счёт следующих. За закрытый этап договорились на меньшее — это не долг.
            let left = max(0, lines(of: line).reduce(0) { sum, one in sum + (one.isOpen ? one.full - one.paid : min(0, one.full - one.paid)) })
            let answer = String(format: "%@: осталось отдать %@".tr, who, CalculationEngine.money(left))
            return (.spend(project: activeProjectID, itemID: saved.id.uuidString, amount: saved.amount, created: !known.contains(saved.itemID)), answer)
        }
        guard let saved = addSpend(amount.rounded(), what: what, article: article, payee: who, source: .voice) else { return (nil, nil) }
        let total = ledger.money.spends.filter { $0.payee == who }.reduce(0) { $0 + $1.amount }
        return (.spend(project: activeProjectID, itemID: saved.id.uuidString, amount: saved.amount, created: !known.contains(saved.itemID)),
                String(format: "%@: всего отдали %@".tr, who, CalculationEngine.money(total)))
    }
}

// MARK: - Слова прогноза

extension MoneyForecast {
    /// «Хватает до конца», «Не хватит 64 000 ₽ к марту»; сравнивать не с чем — nil.
    var text: String? {
        switch verdict {
        case .unknown: return nil
        case .fits: return "Хватает до конца".tr
        case .short(let sum):
            let money = MoneyText.short((sum / 1_000).rounded() * 1_000)
            guard let runsOut else { return String(format: "До конца не хватит %@".tr, money) }
            return String(format: "Не хватит %@, деньги кончатся около %@".tr, money, runsOut.formatted(.dateTime.day().month(.wide)))
        }
    }

    var isShort: Bool { if case .short = verdict { return true } else { return false } }

    /// Почему так считаем.
    var why: String {
        var parts: [String] = []
        if pace > 1.01 { parts.append(String(format: "закрытые статьи вышли дороже плана на %lld %%".tr, Int(((pace - 1) * 100).rounded()))) }
        if !atRisk.isEmpty { parts.append(String(format: "под вопросом: %@".tr, atRisk.prefix(2).map { PurchaseArticle.builtIn.contains($0) ? $0.tr : $0 }.joined(separator: ", "))) }
        return parts.joined(separator: " · ")
    }
}
