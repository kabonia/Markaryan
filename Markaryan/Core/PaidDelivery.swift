import UIKit

// MARK: - Ответ ИИ, который пришёл, когда приложение было закрыто: разложить по местам и сказать, где он
//
// Дизайн ложится в свою комнату, прочитанный план — в черновик «Плана по фото». На плашке появляется «Дизайн комнаты готов ·
// Открыть», в уведомлении — то же с адресом. Работа, у которой своего правила нет, ждёт экрана: он забирает ответ сам
// (`PaidDelivery.take(tool:object:)` при открытии), а без этого — тот же запрос получит его сразу и бесплатно. Раздел со своим
// хранилищем добавляет правило:
//     PaidDelivery.rules["quote"] = { ticket, answer in … сохранить …; return .stored(ResultAddress(…)) }
// Что и где лежит на диске — Core/PaidAnswers.swift.

/// Ответ сервера на платный запрос.
struct PaidAnswer {
    /// То, что просил экран: содержимое `json` ответа `/v1/ai/json`, у остальных — ответ целиком.
    let data: Data
    /// Какая модель ответила (сервер может промолчать).
    let model: String?
    /// Снимки из запроса.
    let images: [Data]

    init?(_ raw: Data, images: [Data]) {
        guard let json = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any] else { return nil }
        let inner = json["json"].flatMap { try? JSONSerialization.data(withJSONObject: $0) }
        data = inner ?? raw
        model = json["model"] as? String
        self.images = images
    }
}

@MainActor enum PaidDelivery {
    enum Outcome {
        /// Сохранили на своё место: здесь его и откроют.
        case stored(ResultAddress)
        /// Ответ заберёт своя запись, когда её откроют (черновик с тем же ключом запроса), — пусть лежит.
        case waits(ResultAddress)
        /// Класть некуда: комнату удалили, ответ не разобрать.
        case nowhere
    }
    typealias Rule = @MainActor (PaidTicket, PaidAnswer) -> Outcome

    /// Инструмент запроса («design_proposal») или его адрес — правило.
    static var rules: [String: Rule] = ["design_proposal": design, "floor_plan": planImage, "shop_prices": shopPrices, "defects": waits, "trouble": waits, "remark_fix": fixCheck,
                                         "similar_goods": similar, LiveHouse.buildTool: yardBuild]

    private static var vault: PaidAnswers { .shared }

    /// Ответ лежит, показать его некому: разложить и поставить на плашку готового. nil — открывать нечего (сказали почему).
    @discardableResult
    static func deliver(_ ticket: PaidTicket) -> ResultAddress? {
        guard let raw = vault.answer(ticket.id), let answer = PaidAnswer(raw, images: vault.images(ticket.id)) else { return refuse(ticket) }
        var stage = "Готово"
        let outcome: Outcome
        if SavedResults.owner(ofRequest: ticket.id) != nil {
            // Проверка сметы, счёт, размеры, цены: у них своя запись — ответ ложится прямо в неё.
            outcome = saved(ticket, answer)
        } else if let rule = rules[ticket.tool ?? ""] ?? rules[ticket.path] { outcome = rule(ticket, answer) } else {
            // Своего места у такого ответа пока нет — он ждёт экрана.
            outcome = .waits(ResultAddress(.answer, id: ticket.id, object: ticket.owner.object))
            if !answer.images.isEmpty { stage = "Готово: выберите то же фото" }
        }
        switch outcome {
        case .stored(let address):
            // Билет стираем, только когда результат уже на диске: приложение могут закрыть в ту же секунду.
            AppStore.main().flush()
            vault.close(ticket.id)
            show(ticket, stage: stage, address: address)
            return address
        case .waits(let address):
            // Второй раз о нём не напоминаем.
            vault.told(ticket.id)
            show(ticket, stage: stage, address: address)
            return address
        case .nowhere: return refuse(ticket)
        }
    }

    /// Экрану при открытии: ответ, который пришёл без него, и снимки, по которым он сделан. Отдаётся один раз; нет — nil.
    static func take(tool: String, object: UUID? = nil) -> PaidAnswer? {
        guard let ticket = vault.ready(tool: tool, object: object).last else { return nil }
        taken(ticket)
        guard let raw = vault.answer(ticket.id), let answer = PaidAnswer(raw, images: vault.images(ticket.id)) else {
            vault.close(ticket.id)
            return nil
        }
        BackgroundAI.shared.hand(ticket.id, raw)
        return answer
    }

    /// Ответ забрал экран — открыл его сам или повторил тот же запрос: плашка и уведомление о нём больше не нужны. Плашку
    /// занял новый запуск — его не трогаем.
    static func taken(_ ticket: PaidTicket) {
        let id = task(ticket)
        if TaskCenter.shared.item(id)?.finished == true { TaskCenter.shared.dismiss(id) }
    }

    private static func show(_ ticket: PaidTicket, stage: String, address: ResultAddress) {
        let id = task(ticket)
        let seen = TaskCenter.shared.ready(id, kind: kind(ticket), title: name(ticket), symbol: "sparkles", stage: stage.tr,
                                           place: ticket.owner.plan.flatMap(roomName), address: address)
        // Карточка на экране блокировки осталась от прошлого запуска и всё ещё «идёт» — закончить и её.
        if !seen, LiveProgress.shared.snapshot(id)?.finished == false { LiveProgress.shared.finish(id, stage: stage.tr) }
    }

    /// Класть ответ некуда: не молчим — за него могли заплатить.
    private static func refuse(_ ticket: PaidTicket) -> ResultAddress? {
        vault.close(ticket.id)
        forget(task(ticket))
        let lostRoom = ticket.owner.plan.map { ResultOpener.owner(ofPlan: $0) == nil } ?? false
        tell(ticket, title: "%@: не получилось", text: lostRoom ? "Комнату удалили, пока ИИ работал." : "ИИ прислал неполный ответ.", money: false)
        return nil
    }

    /// Ни «ИИ работает…» на плашке, ни карточки на экране блокировки: ждать больше нечего.
    private static func forget(_ task: String) {
        TaskCenter.shared.remove(task)
        LiveProgress.shared.closeCard(task)
    }

    /// Номер на плашке, в уведомлении и в сообщениях об этом ответе: у дизайна комнаты — тот же, что у самой задачи.
    static func task(_ ticket: PaidTicket) -> String {
        guard ticket.tool == "design_proposal", let plan = ticket.owner.plan else { return "paid-" + ticket.id }
        return "roomdesign-" + plan.uuidString
    }

    /// Вид задачи — раздел, где искать, если открыть нечего.
    private static func kind(_ ticket: PaidTicket) -> String { ticket.work?.place == .room ? "render" : "smeta" }

    /// Работа словами человека: «Дизайн комнаты».
    static func name(_ ticket: PaidTicket) -> String { (ticket.work?.title ?? "Ответ ИИ").tr }

    /// Куда ответ ляжет, если его ждёт живой экран: для уведомления, когда приложение свёрнуто.
    static func home(_ ticket: PaidTicket) -> ResultAddress? {
        // «Проверить по фото» запишет найденное само — адрес был бы дизайном комнаты.
        if ticket.tool == "defects" { return nil }
        if ticket.tool == "remark_fix" { return ResultAddress(.remark, id: ticket.owner.note, object: ticket.owner.object) }
        if let plan = ticket.owner.plan { return ResultAddress(.design, id: plan.uuidString) }
        if ticket.tool == "shop_prices" { return ResultAddress(.shops, object: ticket.owner.object) }
        if ticket.tool == LiveHouse.buildTool { return LiveHouseStore.address(ticket.owner.object) }
        return ticket.tool == "floor_plan" ? ResultAddress(.planImage, object: ticket.owner.object) : nil
    }

    private static func roomName(_ plan: UUID) -> String? {
        AppStore.main().floorPlans.first { $0.id == plan }?.name
    }

    // MARK: Правила

    /// Платный разбор со своей записью (Core/SavedResults.swift). Записи уже нет — удалили, пока ИИ работал.
    private static func saved(_ ticket: PaidTicket, _ answer: PaidAnswer) -> Outcome {
        let body = vault.body(ticket.id) ?? [:]
        guard let entry = SavedResults.take(answer.data, request: ticket.id, body: body, store: AppStore.main()) else { return .nowhere }
        return .stored(ResultAddress(.saved, id: entry, object: ticket.owner.object))
    }

    /// Вариант дизайна — в свою комнату, в каком бы объекте она ни была.
    private static func design(_ ticket: PaidTicket, _ answer: PaidAnswer) -> Outcome {
        let store = AppStore.main()
        guard let id = ticket.owner.plan, let object = ResultOpener.owner(ofPlan: id) else { return .nowhere }
        let plans = object == store.activeProjectID ? store.floorPlans : store.projectWorkspaces.first { $0.id == object }?.floorPlans
        guard let plan = plans?.first(where: { $0.id == id }) else { return .nowhere }
        guard var proposal = try? DesignComposer.proposal(from: answer.data, plan: plan, purpose: ticket.owner.note ?? ""),
              !proposal.furniture.isEmpty else {
            // В комнату не встал ни один предмет: дизайна нет — кредиты назад, как на экране (AppStore.aiDesign).
            Task { @MainActor in
                if let balance = await RenderRefund.reject(requestKey: ticket.id, design: true)?.balance { BillingCenter.shared.setBalance(balance) }
            }
            return .nowhere
        }
        proposal.designModel = answer.model
        // Экран успел сохранить этот вариант, а приложение закрыли раньше, чем мы об этом узнали: второго такого же не нужно.
        let kept = plan.proposals.last { sameAnswer($0, proposal) }
        if kept == nil { store.addDesign(proposal, planID: id, project: object) }
        return .stored(ResultAddress(.design, id: id.uuidString, part: (kept ?? proposal).id.uuidString, object: object))
    }

    /// Номер и время у варианта каждый раз новые, а мебель могла не встать — узнаём ответ по его словам.
    private static func sameAnswer(_ a: DesignProposal, _ b: DesignProposal) -> Bool {
        !(a.summary + a.renderPrompt).isEmpty && a.title == b.title && a.summary == b.summary && a.renderPrompt == b.renderPrompt && a.palette == b.palette
    }

    /// Прочитанный план — в черновик своего объекта: «План по фото» откроет его как готовый.
    private static func planImage(_ ticket: PaidTicket, _ answer: PaidAnswer) -> Outcome {
        guard let object = ticket.owner.object, let image = answer.images.first.flatMap(UIImage.init(data:)),
              let reading = try? JSONDecoder().decode(PlanReading.self, from: answer.data),
              !PlanFromImage.plans(reading, apartment: "").isEmpty else { return .nowhere }
        PlanImageDraft.save(answer: answer.data, image: image, object: object, key: ticket.id)
        return .stored(ResultAddress(.planImage, object: object))
    }

    /// «Сравнить магазины»: цены — в закупку своего объекта. Записали их ещё до закрытия приложения — просто открываем сравнение.
    private static func shopPrices(_ ticket: PaidTicket, _ answer: PaidAnswer) -> Outcome {
        .stored(ResultAddress(.shops, object: ShopSearch.shared.receive(answer.data, key: ticket.id) ?? ticket.owner.object))
    }

    /// «Найти похожие»: найденное — к модели этой вещи. Модель удалили — класть некуда.
    private static func similar(_ ticket: PaidTicket, _ answer: PaidAnswer) -> Outcome {
        let goods = SimilarGoods.read(answer.data)
        guard !goods.isEmpty, let id = ticket.owner.note.flatMap(UUID.init(uuidString:)), var note = SimilarNote.load(id) else { return .nowhere }
        note.goods = goods
        note.city = vault.body(ticket.id)?["city"] as? String ?? note.city
        note.date = SimilarGoods.date(answer.data) ?? ticket.sentAt
        note.save(id)
        return .stored(ResultAddress(.saved, id: FileEntry.id(.photoScan, id.uuidString), object: ticket.owner.object))
    }

    /// Постройка по словам — к участку своего дома: живая сцена поставит её при входе.
    private static func yardBuild(_ ticket: PaidTicket, _ answer: PaidAnswer) -> Outcome {
        guard let made = LiveHouse.checkedBuild(answer.data), LiveHouseStore.keep(build: made, for: ticket.owner.object ?? AppStore.looseWorkID) != nil else { return .nowhere }
        return .stored(LiveHouseStore.address(ticket.owner.object))
    }

    /// «Проверить по фото» ждёт «Приёмку» — она откроется с этой комнатой и запишет найденное (`DefectSearch.collect`); «Снять
    /// поломку» — «Найти мастера» (`TroubleEyes.collect`).
    private static func waits(_ ticket: PaidTicket, _ answer: PaidAnswer) -> Outcome {
        .waits(ResultAddress(.answer, id: ticket.id, object: ticket.owner.object))
    }

    /// «Сравнить фото»: ответ — в само замечание, исправленное закрывается.
    private static func fixCheck(_ ticket: PaidTicket, _ answer: PaidAnswer) -> Outcome {
        guard let object = ticket.owner.object, let id = ticket.owner.note.flatMap(UUID.init(uuidString:)),
              let verdict = try? JSONDecoder().decode(FixVerdict.self, from: answer.data), AppStore.main().judgeRemark(id, verdict, in: object) != nil else { return .nowhere }
        return .stored(ResultAddress(.remark, id: id.uuidString, object: object))
    }

    // MARK: При запуске

    private static var recovered = false

    /// Приложение открыли: разложить то, что пришло без нас, и честно сказать о том, что не дошло. Один раз за запуск.
    /// `alive` — запросы, которые iOS ещё везёт: их ждём.
    static func recover(alive: Set<String>) {
        guard !recovered else { return }
        recovered = true
        let ready = vault.ready().filter { !$0.told }, lost = vault.lost(alive: alive), travelling = vault.travelling(alive)
        ready.forEach { deliver($0) }
        for ticket in lost {
            forget(task(ticket))
            tellLost(ticket)
        }
        for ticket in travelling { showRunning(ticket, stage: "ИИ работает…", since: ticket.sentAt) }
        LiveProgress.shared.closeInterrupted(except: Set((ready + lost + travelling).map(task)))
    }

    /// Запрос прошлого запуска кончился без ответа. Приложение на виду — говорим сразу; нет — скажет `recover`, когда откроют.
    static func missed(_ id: String) {
        guard let ticket = vault.ticket(id) else { return }
        forget(task(ticket))
        if recovered { tellLost(ticket) }
    }

    private static func tellLost(_ ticket: PaidTicket) {
        vault.told(ticket.id)
        guard let words = ticket.refusal else { return tellMissing(ticket) }
        let failure = AppNotice.Failure(description: words, action: ticket.work?.title ?? "Ответ ИИ", explained: true,
                                        needsTopUp: ticket.needsTopUp, canRetry: true, task: task(ticket))
        if let notice = AppNotice.make(failure, tr: { $0.tr }) { HelperCenter.shared.tell(notice, retry: { fetch(ticket) }) }
    }

    private static func tellMissing(_ ticket: PaidTicket) {
        tell(ticket, title: "%@: ответ не дошёл", text: "Приложение закрылось, пока ИИ работал.", money: ticket.canAskAgain())
    }

    /// На плашке — «Дизайн комнаты · ИИ работает…»: открывать пока нечего, но видно, что запрос не пропал.
    private static func showRunning(_ ticket: PaidTicket, stage: String, since: Date? = nil) {
        TaskCenter.shared.start(task(ticket), kind: kind(ticket), title: name(ticket), symbol: "sparkles", stage: stage.tr,
                                place: ticket.owner.plan.flatMap(roomName), startedAt: since, open: nil)
    }

    /// `money` — ответ ещё можно забрать без второй оплаты; нет — дорога в поддержку.
    private static func tell(_ ticket: PaidTicket, title: String, text: String, money again: Bool) {
        let notice = AppNotice(kind: .failure, scope: task(ticket), title: String(format: title.tr, name(ticket)), text: text.tr,
                               money: (again ? "Повторите: готовый ответ отдадим без второй оплаты." : "Если кредиты списаны, напишите в поддержку.").tr,
                               buttons: again ? [.retry, .support] : [.support], at: Date())
        // Сообщение могло провисеть час, а сервер помнит ответ полчаса: позже повтор стал бы второй оплатой.
        let retry: @MainActor () -> Void = { if ticket.canAskAgain() { fetch(ticket) } else { tellMissing(ticket) } }
        HelperCenter.shared.tell(notice, retry: again ? retry : nil)
    }

    /// Забрать ответ прежним ключом: сервер помнит его полчаса и второй раз не списывает. `sent` — тело прошлой попытки:
    /// сервер отказал — билета уже нет, а «Повторить» на сообщении осталось.
    private static func fetch(_ ticket: PaidTicket, sent: [String: Any]? = nil) {
        guard let base = AIServerConfig.baseURL, let body = sent ?? vault.body(ticket.id) else {
            return tell(ticket, title: "%@: ответ не дошёл", text: "Приложение закрылось, пока ИИ работал.", money: false)
        }
        showRunning(ticket, stage: "Забираем ответ…")
        Task {
            do {
                let json = try await ServerAIClient(base: base).owned(ticket.owner).again(ticket.path, body)
                let raw = try JSONSerialization.data(withJSONObject: json)
                guard let kept = vault.keep(ticket.id, answer: raw) else { throw ClaudeError.badResponse }
                let address = deliver(kept)
                TaskNotice.post(task: task(ticket), title: name(ticket), stage: nil, failed: address == nil, address: address)
            } catch {
                TaskCenter.shared.remove(task(ticket))
                HelperCenter.shared.failed(error, action: ticket.work?.title, task: task(ticket), retry: { fetch(ticket, sent: body) })
                TaskNotice.post(task: task(ticket), title: name(ticket), stage: nil, failed: true, address: home(ticket))
            }
        }
    }

    // MARK: Приложение засыпает

    /// iOS разбудила приложение ради ответа и сейчас снова усыпит: дать экрану дописать результат и сохранить всё на диск.
    static func settle() async {
        try? await Task.sleep(for: .seconds(2))
        AppStore.main().flush(wait: true)
        vault.settled()
    }

    /// Свернули сразу после ответа: экран его уже получил, наша копия не нужна — иначе в следующий раз она придёт снова.
    static func sleeping() {
        guard vault.holdsHanded else { return }
        let time = ServerAIClient.beginBackground()
        Task {
            await settle()
            time.end()
        }
    }
}
