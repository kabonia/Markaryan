import AppIntents
import SwiftUI

// MARK: - Siri, «Команды» и Spotlight: «Привет, Siri, спроси СтройПлан 3D» — любая просьба своими словами (тот же помощник,
// что в приложении), «Добавь трату в СтройПлан 3D», «Сколько потрачено», задача в объект, голосовой помощник, скан комнаты,
// смета, закупка и «Дом в соснах».
// Интенты работают в процессе приложения. Траты и задачи пишутся тем же путём, что и голосом в объекте (VoiceAction),
// экраны открываются ссылками (DeepLinks.swift). Фразы ответа и суммы «как говорят» — SiriReply / SiriMoney.

// MARK: Данные приложения для Siri

@MainActor enum SmetaIntentStore {
    /// Живое хранилище приложения. Если Siri подняла приложение в фоне и экранов ещё нет — AppStore читает
    /// сохранённое с диска; всё, что меняем, сразу пишем на диск (`within` → `flush`).
    static func store() -> AppStore { HelperCenter.shared.store ?? AppStore.main() }

    static var language: SiriLanguage { SiriLanguage(code: AppLanguage.code) }
    static var symbol: String { CalculationEngine.currencySymbol }

    /// Объекты для Siri и «Команд»: без «Без объекта» и без архива — трату в архивном объекте на экранах не увидеть.
    static func projects(_ store: AppStore) -> [SmetaProjectEntity] {
        choices(store).filter { !$0.archived }.map { SmetaProjectEntity(id: $0.id, name: $0.name) }
    }

    static func choices(_ store: AppStore) -> [SiriTarget.Choice] {
        store.objects.map { SiriTarget.Choice(id: $0.id, name: $0.displayName.tr, archived: $0.id != store.activeProjectID && MaketObjectArchive.shared.contains($0.id)) }
    }

    /// Куда записать: названный объект; иначе открытый; иначе единственный живой. Живых несколько, а открыта работа «Без объекта» —
    /// Siri спросит (`question`). Названный — в архиве: туда не пишем, говорим об этом и ждём другой.
    static func target(_ parameter: IntentParameter<SmetaProjectEntity?>, question: IntentDialog, store: AppStore) throws -> UUID {
        switch SiriTarget.pick(parameter.wrappedValue?.id, open: store.inObject ? store.activeProjectID : nil, from: choices(store)) {
        case .object(let id): return id
        case .loose: return store.activeProjectID ?? AppStore.looseWorkID
        case .ask: throw parameter.needsValueError(question)
        case .archived(let name):
            let text: LocalizedStringResource = "Объект «\(name)» в архиве. Верните его: «Объекты», «Ещё», «Архив» — или назовите другой."
            throw parameter.needsValueError(IntentDialog(text))
        }
    }

    /// Сделать `change` в объекте `id`. Открыт другой — откроем нужный на время и вернём прежний в том же такте
    /// (экран не мигает), затем сразу запишем на диск.
    static func within<T>(_ id: UUID, store: AppStore, _ change: () -> T) -> T {
        let previous = store.activeProjectID
        if previous != id { store.selectProject(id) }
        let result = change()
        if let previous, previous != id { store.selectProject(previous) }
        store.flush()
        return result
    }

    /// Деньги объекта: траты, смета, «Мой бюджет» и статьи.
    static func budget(_ id: UUID, store: AppStore) -> SiriBudget {
        guard let workspace = store.workspaceSnapshot(id) else { return SiriBudget(project: "Мой объект".tr, spent: 0, planned: 0, limit: 0) }
        let lines = workspace.budgetItems.filter(\.included).map { SiriBudget.Line(title: $0.title, planned: $0.planned, actual: $0.actual) }
        return SiriBudget(project: workspace.displayName.tr, spent: workspace.budgetActual, planned: workspace.budgetPlanned,
                          limit: ObjectBudget.limit(id), lines: lines)
    }
}

// MARK: Объект — параметр для Siri и «Команд»

struct SmetaProjectEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Объект")
    static let defaultQuery = SmetaProjectQuery()

    let id: UUID
    let name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct SmetaProjectQuery: EntityStringQuery {
    @MainActor func entities(for identifiers: [UUID]) async throws -> [SmetaProjectEntity] {
        SmetaIntentStore.projects(SmetaIntentStore.store()).filter { identifiers.contains($0.id) }
    }

    @MainActor func suggestedEntities() async throws -> [SmetaProjectEntity] {
        SmetaIntentStore.projects(SmetaIntentStore.store())
    }

    /// «на даче» → «Дача»: слова сравниваются по основе. Среди живых такого нет, а в архиве есть — его: Siri скажет, что он в архиве.
    @MainActor func entities(matching string: String) async throws -> [SmetaProjectEntity] {
        let store = SmetaIntentStore.store()
        let live = SmetaIntentStore.projects(store).filter { SiriText.matches($0.name, query: string) }
        guard live.isEmpty else { return live }
        return SmetaIntentStore.choices(store).filter { $0.archived && SiriText.matches($0.name, query: string) }.map { SmetaProjectEntity(id: $0.id, name: $0.name) }
    }
}

// MARK: Деньги и задачи — без открытия приложения

/// «Привет, Siri, добавь трату в СтройПлан 3D» → «Сколько потратили?» → «12 500» → «На что?» → «плитка» →
/// «Записала 12 500 ₽ — плитка, статья „Отделка“. Потрачено 1,2 млн из 2 млн ₽.»
struct AddExpenseIntent: AppIntent {
    static let title: LocalizedStringResource = "Добавить трату"
    static let description = IntentDescription("Записывает трату в бюджет объекта и говорит, сколько уже потрачено.")
    /// Бюджет — личные деньги: на заблокированном iPhone Siri сначала попросит разблокировать.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Сумма") var amount: Double?
    @Parameter(title: "На что") var item: String?
    @Parameter(title: "Объект") var project: SmetaProjectEntity?

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        guard let amount, amount.isFinite, amount >= 1 else { throw $amount.needsValueError("Сколько потратили?") }
        let what = SiriText.lowerFirst(item ?? "")
        guard !what.isEmpty else { throw $item.needsValueError("На что потратили? Например: плитка или доставка") }
        let store = SmetaIntentStore.store()
        let id = try SmetaIntentStore.target($project, question: "В какой объект записать?", store: store)
        let sum = min(amount, 1_000_000_000).rounded()
        let expense = SmetaIntentStore.within(id, store: store) { () -> SiriExpense in
            // Трата — со словами «на что»: в «Потрачено» видно не только сумму.
            let article = store.spendArticle(for: what)
            store.addSpend(sum, what: what, article: article, source: .voice)
            // Как у чека: в журнале объекта видно, что это была за трата.
            store.addDiary(SiriReply.fill("Трата через Siri: %@ — %@ → «%@»".tr, [CalculationEngine.money(sum), what, article.tr]))
            return SiriExpense(amount: sum, item: what, article: article)
        }
        store.track("siri_expense")
        let budget = SmetaIntentStore.budget(id, store: store)
        let reply = SiriReply.expenseSaved(expense, budget: budget, language: SmetaIntentStore.language, symbol: SmetaIntentStore.symbol,
                                           tr: { $0.tr })
        return .result(dialog: "\(reply)", view: SmetaBudgetSnippet(budget: budget, expense: expense))
    }
}

/// «Сколько потрачено в СтройПлан 3D» → «„Дача“: потрачено 1,2 млн из 2 млн ₽. Осталось 800 тыс. ₽.»
struct BudgetStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Сколько потрачено"
    static let description = IntentDescription("Говорит, сколько потрачено по объекту, сколько осталось и где перерасход.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Объект") var project: SmetaProjectEntity?

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let store = SmetaIntentStore.store()
        let id = try SmetaIntentStore.target($project, question: "По какому объекту?", store: store)
        let budget = SmetaIntentStore.budget(id, store: store)
        store.track("siri_budget")
        let reply = SiriReply.status(budget, language: SmetaIntentStore.language, symbol: SmetaIntentStore.symbol, tr: { $0.tr })
        return .result(dialog: "\(reply)", view: SmetaBudgetSnippet(budget: budget))
    }
}

/// «Добавь задачу в СтройПлан 3D» → «Что нужно сделать?» → «Позвонить плиточнику». Со сроком — напоминание накануне.
struct AddProjectTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Добавить задачу"
    static let description = IntentDescription("Добавляет задачу в объект. Если указать срок, приложение напомнит о ней.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Что сделать") var text: String?
    @Parameter(title: "Срок") var due: Date?
    @Parameter(title: "Объект") var project: SmetaProjectEntity?

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        var title = SiriText.upperFirst(text ?? ""), date = due, spoken: NikaWhen?
        guard !title.isEmpty else { throw $text.needsValueError("Что нужно сделать?") }
        // «Позвонить плиточнику завтра в 9» — срок из самих слов, а не в названии задачи.
        if date == nil, let hit = NikaWhen.find(in: title, now: Date(), calendar: .current), !hit.rest.isEmpty {
            title = SiriText.upperFirst(hit.rest)
            spoken = hit.when
            date = hit.when.due(.current)
        }
        let store = SmetaIntentStore.store()
        let id = try SmetaIntentStore.target($project, question: "В какой объект добавить?", store: store)
        let result = SmetaIntentStore.within(id, store: store) { () -> (name: String, open: Int) in
            if let date {
                store.addProjectTask(title: title, assignee: "", dueDate: date, notes: "")
            } else {
                VoiceAction.task(title).apply(store: store)
            }
            return (store.projectDisplayName.tr, store.projectTasks.filter { $0.status != .done }.count)
        }
        store.track("siri_task")
        let day = date?.formatted(.dateTime.day().month(.wide))
        let when = spoken.map { NikaDeed.when($0, now: Date(), calendar: .current, tr: { $0.tr }, date: { $0.formatted(.dateTime.day().month(.wide)) }) }
        let reply = SiriReply.taskAdded(title: title, project: result.name, open: result.open, due: when ?? day, tr: { $0.tr })
        return .result(dialog: "\(reply)")
    }
}

/// Кнопка «Действие» и «Привет, Siri, запиши в СтройПлан 3D» → «Что записать?» → «купить ещё два мешка клея» → «Записала. В списке:
/// Клей — 2 мешка». Работает и на заблокированном iPhone: только добавляет своё, ничего из объекта не читает и денег не тратит.
struct TellNikaIntent: AppIntent {
    static let title: LocalizedStringResource = "Записать Нике"
    static let description = IntentDescription("Скажите — запишет задачу, покупку, замечание или заметку в открытый объект. Работает и с заблокированным экраном.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "Что записать", requestValueDialog: "Что записать?") var words: String

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = SmetaIntentStore.store()
        let male = HumanVoice.voiceSetting == "male"
        guard let heard = NikaPocket.read(words, context: SiriAssistant.context(store, said: words)) else { throw $words.needsValueError("Что записать?") }
        // Объект не спрашиваем: руки заняты. Пишем в открытый, а нет его — в работы без объекта, их видно в «Объектах».
        let id = store.activeProjectID ?? AppStore.looseWorkID
        let reply = SmetaIntentStore.within(id, store: store) { Self.write(heard, store: store, male: male) }
        store.track("siri_tell")
        return .result(dialog: "\(reply)")
    }

    @MainActor private static func write(_ heard: NikaPocket, store: AppStore, male: Bool) -> String {
        let project = store.activeProjectID
        if case .deed(let deed) = heard, case .go(let exact, _) = NikaDesk.ready(deed, store: store), let done = NikaDesk.perform(exact, store: store) {
            NikaDesk.installJournalUndo()
            AIActionLog.shared.record(source: .voice, tool: "nika." + NikaDesk.name(exact), title: done.title, said: "", project: project, undo: NikaDesk.journal(done.undo, project: project))
            return done.title
        }
        let text: String, money: Bool
        switch heard {
        case .note(let words, let spent): (text, money) = (words, spent)
        // Замечание без объекта и подобное: слова всё равно остаются.
        case .deed(let deed): (text, money) = (deed.words, false)
        }
        store.addDiary(text)
        guard money else { return String(format: (male ? "Записал в дневник: %@" : "Записала в дневник: %@").tr, text) }
        if let project { NikaPocket.keepSpend(text, project) }
        return (male ? "Записал в дневник. Трату подтвердите в приложении." : "Записала в дневник. Трату подтвердите в приложении.").tr
    }
}

// MARK: Любая просьба: тот же помощник, что в приложении

/// «Привет, Siri, спроси СтройПлан 3D» → «Слушаю. Что сделать?» → «посчитай ламинат на 20 метров» → Siri отвечает голосом:
/// сколько упаковок, подложки и сколько стоит работа. Вопросы по объекту («сколько я потратил на отделку»), траты,
/// задачи и расчёты — без открытия приложения; что нужно показать (студия, скан, функции) — приложение откроется,
/// и помощник продолжит там. Переспросил — Siri спросит и вернётся с ответом.
struct AskAssistantIntent: AppIntent, ForegroundContinuableIntent {
    static let title: LocalizedStringResource = "Спросить Нику"
    static let description = IntentDescription("Любая просьба своими словами: посчитать материалы и работу, ответить по бюджету и задачам, записать трату или задачу, открыть нужный экран.")
    /// Бюджет и задачи — личное: на заблокированном iPhone Siri сначала попросит разблокировать.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Просьба", requestValueDialog: "Слушаю. Что сделать?") var request: String

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        var said = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !said.isEmpty else { throw $request.needsValueError("Что сделать?") }
        let assistant = SiriAssistant.shared
        // Уточняющие вопросы — до трёх кругов в одном разговоре с Siri.
        for _ in 0..<3 {
            switch await assistant.handle(said) {
            case .answer(let text):
                return .result(dialog: "\(text)")
            case .question(let text):
                let answer: String = try await $request.requestValue("\(text)")
                said = answer.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !said.isEmpty else { return .result(dialog: "Хорошо. Если что — я рядом.") }
            case .openApp(let reply, let sent):
                let words = said
                throw needsToContinueInForegroundError("Это удобнее показать в приложении — открываю.") {
                    await VoiceAssistantModel.shared.continueFromSiri(said: words, reply: reply, request: sent)
                }
            case .consent(let words, let refusedAt):
                throw needsToContinueInForegroundError("Сначала нужно ваше согласие на обработку фраз нейросетью — открываю приложение.") {
                    await VoiceAssistantModel.shared.askFromSiri(said: words, refusedAt: refusedAt)
                }
            }
        }
        return .result(dialog: "Давайте продолжим в приложении — там я покажу всё на экране.")
    }
}

/// Помощник для Siri: та же голова, что у шара в приложении (сервер, сводка проектов, память о человеке), только без
/// экрана. Траты, задачи, заметки, бюджет и расчёты калькулятора делает сам; остальное — в открытом приложении.
@MainActor final class SiriAssistant {
    static let shared = SiriAssistant()

    enum Outcome {
        /// Готовый ответ — Siri прочитает его.
        case answer(String)
        /// Помощник переспросил — Siri спросит и вернётся с ответом человека.
        case question(String)
        /// Нужен экран: приложение откроется и выполнит ответ (`continueFromSiri`).
        case openApp(AssistantReply, AssistantRequest)
        /// Нет согласия на обработку нейросетью, а окно согласия есть только в открытом приложении: оно откроется, фраза
        /// уйдёт в панель помощника, и согласие спросят там (`askFromSiri`). `refusedAt` — Siri уже получила отказ.
        case consent(said: String, refusedAt: Date?)
    }

    /// Нить разговора с Siri: «посчитай плитку» → «какая площадь?» → «двадцать метров». Через 5 минут — заново.
    private var history: [AssistantTurn] = []
    private var lastAt = Date.distantPast
    /// Действие ответа: команда приложения или дело — запись в объект (`NikaDeed`).
    private struct Step {
        var action: AssistantAction
        var command: AssistantCommand?
        var deed: NikaDeed?

        var needsScreen: Bool { deed?.needsScreen ?? command.map(SiriAssistant.needsScreen) ?? false }
        var known: Bool { deed != nil || command != nil }
    }
    /// Трата, бюджет или оплата ждут «да», а «отметь клей» — какой именно (Siri переспросила): что сделать после ответа.
    private struct Held {
        var steps: [Step]
        var reply: AssistantReply
        var request: AssistantRequest
        /// Из чего выбрать: ответ решает, что делать первым шагом.
        var options: [NikaBook.Option] = []
        var at = Date()
    }
    private var held: Held?
    /// Просьба ждёт «да» на кредит за ответ (бесплатные вопросы кончились): после «да» — отвечаем на неё.
    private var heldPay: (said: String, price: Int, at: Date)?
    /// Как вернуть последнюю трату, бюджет, задачу или запись («Siri, спроси СтройПлан 3D» → «отмени»).
    private var lastUndo: AssistantDataUndo?
    /// Её строка в журнале «Что делал ИИ»: «отмени» через Siri отменяет через журнал. У дел (задача со сроком, отметка) — только она.
    private var lastUndoEntry: UUID?
    /// Для журнала: просьба, по которой Siri действует (после «да» — исходная, а не «да»).
    private var journalSaid = ""
    /// Слова о трате из этой просьбы: «отдал Артёму 20 тысяч за плитку».
    private var spendSaid = ""

    func handle(_ said: String) async -> Outcome {
        if Date().timeIntervalSince(lastAt) > 5 * 60 { history.removeAll(); lastUndo = nil; lastUndoEntry = nil }
        lastAt = Date()
        let store = SmetaIntentStore.store()
        // «Отмени» сразу после записи через Siri — без сервера.
        if lastUndo != nil || lastUndoEntry != nil, held == nil, AssistantSpeech.isUndo(said) {
            let undo = lastUndo, entry = lastUndoEntry
            lastUndo = nil
            lastUndoEntry = nil
            let ok = undo.map { $0.revert(entry: entry, store: store) } ?? entry.map { AIActionLog.shared.undo($0) } ?? false
            if ok { store.flush() }
            let words = ok ? (HumanVoice.voiceSetting == "male" ? "Вернул как было." : "Вернула как было.").tr : "Это уже поменяли — возвращать нечего".tr
            remember(said, words)
            return .answer(words)
        }
        // Ответ на «дальше 1 кредит за ответ, продолжить?»: «да» — отвечаем на ту просьбу, «нет» — ничего не тратим.
        if let waiting = heldPay {
            heldPay = nil
            if Date().timeIntervalSince(waiting.at) < VoiceAssistantModel.heldLimit {
                switch AssistantConfirm.answer(said) {
                case .yes:
                    NikaPay.shared.agree(waiting.price)
                    return await handle(waiting.said)
                case .no:
                    NikaPay.shared.decline()
                    return .answer(NikaPayText.declined)
                case .other:
                    break
                }
            }
        }
        // Ответ на «записать трату …?»: «да» — записываем, «нет» — ничего не трогаем; другая фраза — новая просьба.
        if let waiting = held {
            held = nil
            if Date().timeIntervalSince(waiting.at) < VoiceAssistantModel.heldLimit {
                // «Аванс или первый этап?» — «аванс», «первый».
                if !waiting.options.isEmpty, AssistantConfirm.answer(said) != .no, let one = NikaBook.pick(said, from: waiting.options) {
                    journalSaid = waiting.request.text
                    var steps = waiting.steps
                    steps[0].deed = one.deed
                    return await carry(steps, reply: waiting.reply, request: waiting.request, said: said, store: store)
                }
                switch AssistantConfirm.answer(said) {
                case .yes where !waiting.options.isEmpty: break
                case .yes:
                    journalSaid = waiting.request.text
                    return await run(waiting.steps, reply: waiting.reply, request: waiting.request, said: said, store: store)
                case .no:
                    let words = "Хорошо, ничего не меняю.".tr
                    remember(said, words)
                    return .answer(words)
                case .other:
                    break
                }
            }
        }
        // Нет согласия на обработку нейросетью — спросить его можно только в открытом приложении: туда и передаём фразу
        // (без попытки отсюда: отказ без окна на несколько секунд закрыл бы и окно в приложении).
        guard AIConsent.shared.isGranted else { return .consent(said: said, refusedAt: nil) }
        let request = makeRequest(said, store: store)
        journalSaid = said
        let reply: AssistantReply
        let started = Date()
        do {
            reply = try await AssistantClient.ask(request, pay: .agreedOnly)
        } catch let need as NikaPayNeeded {
            // Бесплатные вопросы кончились: окна у Siri нет — спрашиваем голосом. Недавно отказались — не переспрашиваем.
            guard !NikaPay.shared.declinedRecently else { return .answer(NikaPayText.declined) }
            heldPay = (said, need.price, Date())
            return .question(NikaPayText.spoken(price: need.price))
        } catch {
            // Согласие отозвали, пока Siri спрашивала. Окна не было (приложение не на экране) — спросим в приложении;
            // человек сам нажал «Не сейчас» — так и ответить.
            if error is AIConsentDeclined {
                if Date().timeIntervalSince(started) < AIConsentRefusal.unseenWithin { return .consent(said: said, refusedAt: Date()) }
                return .answer("Хорошо — без согласия ваши фразы нейросети не отправляю. Передумаете — спросите снова.".tr)
            }
            return .answer(Self.failure(error))
        }
        // У Siri спросить «Запомнить это?» негде: запоминается только то, что попросили запомнить.
        AssistantMemory.shared.learn(remember: reply.remember, forget: reply.forget, said: said)
        let context = Self.context(store, said: said)
        let steps = reply.actions.map { Step(action: $0, command: AssistantActionMapper.command($0, context: context), deed: AssistantActionMapper.deed($0, context: context)) }
        // Что‑то нужно показать — всё делает приложение (и то, что можно было бы сделать здесь: порядок важен).
        if steps.contains(where: \.needsScreen) {
            remember(said, reply.say)
            return .openApp(reply, request)
        }
        return await carry(steps, reply: reply, request: request, said: said, store: store)
    }

    /// Деньги (трата, бюджет, оплата) — только после «да», «какой клей?» — после ответа: то, что до них, — сразу.
    private func carry(_ steps: [Step], reply: AssistantReply, request: AssistantRequest, said: String, store: AppStore) async -> Outcome {
        var steps = steps
        for index in steps.indices {
            let ready = steps[index].deed.map { NikaDesk.ready($0, store: store) }
            var options: [NikaBook.Option] = [], question: String?
            switch ready {
            case .ask(let text, let list)?:
                question = text
                options = list
            case .go(let exact, _)?: steps[index].deed = exact
            default: break
            }
            var risk: AssistantRisk?
            if let ready {
                risk = NikaDesk.risk(ready)
            } else if let command = steps[index].command, let found = AssistantRisk.of(command), !found.isPaid {
                risk = found
            }
            guard question != nil || risk != nil else { continue }
            var done: [AssistantResult] = []
            for item in steps[..<index] { if let result = execute(item, store: store) { done.append(result) } }
            if !done.isEmpty { store.flush() }
            let rest = Array(steps[index...])
            held = Held(steps: rest, reply: reply, request: request, options: options)
            var asked: [AssistantRisk] = []
            if let risk { asked.append(risk) }
            for step in rest.dropFirst() where step.deed == nil {
                if let command = step.command, let next = AssistantRisk.of(command) { asked.append(next) }
            }
            let text = question ?? VoiceAssistantModel.question(for: asked, store: store)
            remember(said, text)
            return .question(text)
        }
        return await run(steps, reply: reply, request: request, said: said, store: store)
    }

    /// Сделать без экрана и сказать итог (второй круг — если считали или что‑то не вышло). said — последняя фраза
    /// человека (после вопроса — его «да»), она и ответ идут в нить разговора.
    private func run(_ steps: [Step], reply: AssistantReply, request: AssistantRequest, said: String, store: AppStore) async -> Outcome {
        var results: [AssistantResult] = []
        // Кому и за что заплатили — из слов просьбы; трат в ней несколько — не гадаем.
        let spends = steps.filter { if case .spend? = $0.command { return true } else { return false } }
        spendSaid = spends.count == 1 ? SpendPhrase.clause(journalSaid) : ""
        for item in steps {
            guard item.known else {
                results.append(AssistantResult(name: item.action.name, ok: false, text: "Это я пока не умею".tr))
                continue
            }
            if let result = execute(item, store: store) { results.append(result) }
        }
        if !results.isEmpty { store.flush() }
        // Посчитали, нашли в записях или что‑то не вышло — второй круг: помощник говорит итог по‑человечески.
        let told = reply.actions.contains { $0.name == "global.calculator" || AssistantToolCatalog.isQuery($0.name, in: request.tools) }
        if reply.reportsResults, !results.isEmpty, told || results.contains(where: { !$0.ok }) {
            var next = request
            next.results = AssistantLimits.results(results)
            next.spoken = reply.say
            next.app = AssistantKnowledge.snapshot(store)
            next.parentKey = request.requestKey
            next.requestKey = UUID().uuidString
            if let final = try? await AssistantClient.ask(next), !final.say.isEmpty {
                AssistantMemory.shared.learn(remember: final.remember, forget: final.forget, said: said)
                remember(said, final.say)
                return final.expectReply && final.actions.isEmpty ? .question(final.say) : .answer(final.say)
            }
            let text = Self.summary(results)
            remember(said, text)
            return .answer(text)
        }
        let failure = results.first { !$0.ok }
        let text = reply.say.isEmpty
            ? (failure.map { String(format: "Не всё получилось: %@.".tr, SiriText.lowerFirst($0.text)) } ?? "Готово.".tr)
            : reply.say
        remember(said, text)
        // Переспросил и ничего не сделал — Siri спросит и вернётся с ответом.
        return reply.expectReply && reply.actions.isEmpty ? .question(text) : .answer(text)
    }

    private func remember(_ said: String, _ answer: String) {
        history.append(AssistantTurn(role: "user", text: said))
        if !answer.isEmpty { history.append(AssistantTurn(role: "assistant", text: answer)) }
        if history.count > 12 { history.removeFirst(history.count - 12) }
        lastAt = Date()
    }

    private func makeRequest(_ said: String, store: AppStore) -> AssistantRequest {
        let context = Self.context(store, said: said)
        var tools: [AssistantTool] = []
        var names = Set<String>()
        for tool in AssistantToolCatalog.global(context: context) + AssistantToolCatalog.studio {
            guard tools.count < 90, names.insert(tool.name).inserted else { continue }
            tools.append(tool)
        }
        let details = [
            "Человек говорит с помощником через Siri: приложение закрыто, экрана нет, ответ Siri прочитает вслух.",
            "Калькулятор здесь не открывается: приложение само посчитает материалы и работу и вернёт итог.",
            "Траты, задачи, заметки, замечания, закупка, отметки и бюджет записываются без открытия приложения.",
            "Студия, скан, функции и звонки — приложение откроется само.",
        ].joined(separator: "\n")
        let screen = AssistantScreenInfo(id: "siri", title: "Siri", details: details)
        let memory = AssistantMemory.shared
        let persona = AssistantPersona(voice: HumanVoice.voiceSetting, name: memory.name, address: memory.addressCode)
        return AssistantRequest(text: String(said.prefix(1000)), history: Array(history.suffix(12)), memory: memory.promptFacts(),
                                screen: screen, tools: tools, persona: persona, language: HumanVoice.languageCode,
                                requestKey: UUID().uuidString, capabilities: AssistantSpeech.capabilities.filter { $0 != "ignore" },
                                app: AssistantKnowledge.snapshot(store))
    }

    static func context(_ store: AppStore, said: String = "") -> AssistantContext {
        let plans = store.floorPlans.map { $0.name.tr }
        var context = AssistantContext(screen: "Siri", roomNames: plans, projectNames: plans + store.objects.map(\.displayName), english: !AppLanguage.isRussian,
                                       features: AppGuide.names(whole: store.objectKind.wholeTitle) { $0.tr })
        context.imperial = Units.imperial
        context.assistantName = AssistantMemory.shared.name
        // Дела записывает само приложение, поэтому их инструменты уходят и в разговоре с Siri.
        context.deeds = true
        context.said = said
        return context
    }

    /// Без экрана — только данные и расчёт; остальное (вкладки, функции, студия, скан, звонки) — в приложении.
    static func needsScreen(_ command: AssistantCommand) -> Bool {
        switch command {
        case .budget, .spend, .task, .note, .objectKind, .calculator, .cancel: return false
        default: return true
        }
    }

    /// Сделать без экрана. nil — нечего докладывать (отмена).
    private func execute(_ step: Step, store: AppStore) -> AssistantResult? {
        let name = step.action.name
        guard let deed = step.deed else { return step.command.flatMap { execute($0, name: name, store: store) } }
        if case .recall(let query) = deed {
            let found = NikaDesk.recall(query, store: store)
            return AssistantResult(name: name, ok: found != nil, text: found ?? "В записях об этом ничего нет".tr)
        }
        switch NikaDesk.ready(deed, store: store) {
        case .no(let why): return AssistantResult(name: name, ok: false, text: why)
        case .ask(let question, _): return AssistantResult(name: name, ok: false, text: question)
        case .go(let exact, _):
            guard let done = NikaDesk.perform(exact, store: store) else { return AssistantResult(name: name, ok: false, text: "Это уже поменяли".tr) }
            NikaDesk.installJournalUndo()
            let undo = NikaDesk.journal(done.undo, project: store.activeProjectID)
            let entry = AIActionLog.shared.record(source: .voice, tool: name, title: done.title, said: journalSaid, project: store.activeProjectID, undo: undo)
            lastUndo = nil
            lastUndoEntry = undo == nil ? nil : entry.id
            return AssistantResult(name: name, ok: true, text: [done.title, done.detail ?? ""].filter { !$0.isEmpty }.joined(separator: ". "))
        }
    }

    private func execute(_ command: AssistantCommand, name: String, store: AppStore) -> AssistantResult? {
        let action: VoiceAction
        switch command {
        case .budget(let value): action = .budget(value)
        case .spend(let value, let item): action = .spend(value, item: item.map { store.ledger.article(like: $0) } ?? PurchaseArticle.other)
        case .task(let text): action = .task(text)
        case .note(let text): action = .note(text)
        case .objectKind(let kind, let floor): action = .kind(ProjectKind(rawValue: kind) ?? .house, floor: floor)
        case .calculator(let kind, let values): return Self.calculate(kind, values: values, store: store, name: name)
        default: return nil
        }
        var paid: String?
        if case .spend(let value, let item) = action {
            (lastUndo, paid) = store.addVoiceSpend(value, article: item, phrase: spendSaid)
        } else {
            lastUndo = AssistantDataUndo.apply(action, store: store)
        }
        store.track("siri_assistant_action")
        // «Что делал ИИ» (на этом iPhone): строка с «Отменить», как у голосовой панели.
        AssistantDataUndo.installJournalUndo()
        let entry = AIActionLog.shared.record(source: .voice, tool: AssistantJournal.tool(for: command) ?? name, title: action.title.tr,
                                              said: journalSaid, project: store.activeProjectID, undo: lastUndo?.journal)
        lastUndoEntry = lastUndo == nil ? nil : entry.id
        return AssistantResult(name: name, ok: true, text: [action.title.tr, paid ?? ""].filter { !$0.isEmpty }.joined(separator: ". "))
    }

    /// Расчёт калькулятора без экрана: названные величины; проёмов не назвали — их нет; расход, упаковка и толщина — как в прошлый раз или
    /// обычные. Не хватает размера, от которого зависит ответ, — спросить. Цена работы — из прайса работ (ваша цена → рынок города → ориентир).
    static func calculate(_ kind: String, values: [String: Double], store: AppStore, name: String) -> AssistantResult {
        guard let calc = CalculationKind(rawValue: kind) else {
            return AssistantResult(name: name, ok: false, text: "Не нашёл такой калькулятор".tr)
        }
        guard !values.isEmpty else {
            let fields = calc.fields.filter { $0.id != "price" && $0.id != "labor" }.prefix(3).map { $0.title.tr.lowercased() }
            return AssistantResult(name: name, ok: false, text: String(format: "Не хватает размеров: нужно знать %@".tr, fields.joined(separator: ", ")))
        }
        let named = values.mapValues { Int(exactly: $0).map(String.init) ?? String(format: "%.2f", $0) }  // 20 цифр голосом — не Int()
        let missing = CalculatorVoice.missing(calc, named: named).map { $0.title.tr.lowercased() }
        guard missing.isEmpty else {
            return AssistantResult(name: name, ok: false, text: String(format: "Не хватает размеров: нужно знать %@".tr, missing.joined(separator: ", ")))
        }
        let remembered = store.lastInputs[calc.rawValue] ?? [:]
        var input = CalculatorVoice.inputs(calc, named)
        for field in calc.fields where input[field.id] == nil {
            if let value = remembered[field.id], !value.trimmingCharacters(in: .whitespaces).isEmpty {
                input[field.id] = value
            } else if field.id != "price" && field.id != "labor" {
                input[field.id] = field.initial
            }
        }
        if (input["labor"] ?? "").isEmpty, let code = calc.laborCode {
            let guide = store.workPrice(code)
            if guide.value > 0 { input["labor"] = CalculationEngine.inputText(guide.value) }
        }
        do {
            let result = try CalculationEngine.calculate(calc, values: input)
            // На языке телефона: если второй круг не удастся, Siri прочитает этот текст как есть.
            var parts = [calc.title.tr + ":"]
            func list(_ fields: [FieldSpec]) -> String { fields.map { "\($0.title.tr.lowercased()) \(input[$0.id] ?? "") \($0.unit.tr)" }.joined(separator: ", ") }
            let given = calc.fields.filter { values[$0.id] != nil }, own = calc.sizeFields.filter { values[$0.id] == nil && !$0.allowsZero }
            if !given.isEmpty { parts.append(String(format: "по названным размерам (%@),".tr, list(given))) }
            parts.append(result.lines.prefix(8).map { "\($0.label.tr) — \($0.formatted)" }.joined(separator: "; ") + ".")
            if !own.isEmpty { parts.append(String(format: "Не назвали, взяли сами: %@.".tr, list(own))) }
            if let cost = result.cost {
                parts.append(String(format: "Материалы по вашей цене — %@.".tr, CalculationEngine.money(cost)))
            } else {
                parts.append("Цены материалов в расчёте нет.".tr)
            }
            if let labor = result.labor { parts.append(String(format: "Работа по прайсу — %@.".tr, CalculationEngine.money(labor))) }
            if let total = result.total, result.cost != nil, result.labor != nil { parts.append(String(format: "Всего — %@.".tr, CalculationEngine.money(total))) }
            store.track("siri_calculator_\(calc.rawValue)")
            return AssistantResult(name: name, ok: true, text: parts.joined(separator: " "))
        } catch {
            return AssistantResult(name: name, ok: false, text: (error as? CalculationFailure)?.text { $0.tr } ?? error.localizedDescription)
        }
    }

    /// Второй круг не удался — итог по делу.
    private static func summary(_ results: [AssistantResult]) -> String {
        if let failure = results.first(where: { !$0.ok }) {
            return String(format: "Не всё получилось: %@.".tr, SiriText.lowerFirst(failure.text))
        }
        return AssistantLimits.clip(results.map(\.text).filter { !$0.isEmpty }.joined(separator: " "), 600)
    }

    /// Нет связи, кончились кредиты, лимит — Siri скажет как есть.
    private static func failure(_ error: Error) -> String {
        if let refusal = VoiceAssistantModel.refusal(error) {
            return refusal.status == 402 && !refusal.message.lowercased().contains("приостановлен")
                ? "Кредиты закончились. Пополнить можно в приложении: справа вверху «Кредиты».".tr
                : refusal.message
        }
        if case .noServer? = error as? AssistantClientError { return "ИИ временно недоступен. Попробуйте позже.".tr }
        return "Не получилось связаться с сервером. Проверьте интернет и попробуйте ещё раз.".tr
    }
}

// MARK: Открыть приложение на нужном экране

struct OpenVoiceAssistantIntent: AppIntent {
    static let title: LocalizedStringResource = "Поговорить с Никой"
    static let description = IntentDescription("Открывает приложение и сразу слушает: трата, задача, скан, смета или вопрос.")
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        DeepLinkCenter.shared.open(.voice)
        return .result()
    }
}

struct ScanRoomIntent: AppIntent {
    static let title: LocalizedStringResource = "Скан комнаты"
    static let description = IntentDescription("Открывает скан комнаты: обойдите её с камерой — план готов за 2 минуты.")
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        DeepLinkCenter.shared.open(.scan(.room))
        return .result()
    }
}

struct OpenEstimateIntent: AppIntent {
    static let title: LocalizedStringResource = "Открыть смету"
    static let description = IntentDescription("Открывает смету объекта: работы и материалы по комнатам.")
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        DeepLinkCenter.shared.open(.estimate)
        return .result()
    }
}

struct OpenDemoHouseIntent: AppIntent {
    static let title: LocalizedStringResource = "Дом в соснах"
    static let description = IntentDescription("Открывает пример «Дом в соснах» в 3D‑студии: прогулка, мебель, отделка и смета.")
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        DeepLinkCenter.shared.open(.demo)
        return .result()
    }
}

struct OpenShoppingListIntent: AppIntent {
    static let title: LocalizedStringResource = "Закупка"
    static let description = IntentDescription("Открывает закупку: все материалы объекта одним списком.")
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        DeepLinkCenter.shared.open(.shopping)
        return .result()
    }
}

struct OpenProjectIntent: AppIntent {
    static let title: LocalizedStringResource = "Открыть объект"
    static let description = IntentDescription("Открывает объект: бюджет, задачи, этапы и фото.")
    static let openAppWhenRun = true

    @Parameter(title: "Объект") var project: SmetaProjectEntity

    @MainActor func perform() async throws -> some IntentResult {
        DeepLinkCenter.shared.open(.project(project.id))
        return .result()
    }
}

// MARK: Фразы Siri и плитки в «Командах» и Spotlight

struct SmetaProShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        // Первой: её ставят на кнопку «Действие».
        AppShortcut(intent: TellNikaIntent(), phrases: [
            "Запиши в \(.applicationName)",
            "Запомни в \(.applicationName)"
        ], shortTitle: "Записать Нике", systemImageName: "mic.badge.plus")
        AppShortcut(intent: AskAssistantIntent(), phrases: [
            "Спроси \(.applicationName)",
            "Попроси \(.applicationName)",
            "Посчитай в \(.applicationName)",
            "Вопрос в \(.applicationName)",
            "\(.applicationName), помоги"
        ], shortTitle: "Спросить Нику", systemImageName: "sparkles")
        AppShortcut(intent: AddExpenseIntent(), phrases: [
            "Добавь трату в \(.applicationName)",
            "Запиши трату в \(.applicationName)",
            "Новая трата в \(.applicationName)",
            "Трата в \(.applicationName)"
        ], shortTitle: "Добавить трату", systemImageName: "rublesign.circle.fill")
        AppShortcut(intent: BudgetStatusIntent(), phrases: [
            "Сколько потрачено в \(.applicationName)",
            "Сколько осталось в \(.applicationName)",
            "Бюджет в \(.applicationName)"
        ], shortTitle: "Сколько потрачено", systemImageName: "chart.pie.fill")
        AppShortcut(intent: OpenVoiceAssistantIntent(), phrases: [
            "Открой голосового помощника \(.applicationName)",
            "Голосовой помощник \(.applicationName)",
            "Помощник \(.applicationName)"
        ], shortTitle: "Поговорить с Никой", systemImageName: "waveform")
        AppShortcut(intent: AddProjectTaskIntent(), phrases: [
            "Добавь задачу в \(.applicationName)",
            "Новая задача в \(.applicationName)"
        ], shortTitle: "Новая задача", systemImageName: "checklist")
        AppShortcut(intent: ScanRoomIntent(), phrases: [
            "Сканируй комнату в \(.applicationName)",
            "Скан комнаты в \(.applicationName)",
            "Обмерь комнату в \(.applicationName)"
        ], shortTitle: "Скан комнаты", systemImageName: "camera.metering.matrix")
        AppShortcut(intent: OpenEstimateIntent(), phrases: [
            "Открой смету в \(.applicationName)",
            "Смета в \(.applicationName)"
        ], shortTitle: "Смета", systemImageName: "doc.text.fill")
        AppShortcut(intent: OpenShoppingListIntent(), phrases: [
            "Покажи закупку в \(.applicationName)",
            "Список покупок в \(.applicationName)"
        ], shortTitle: "Закупка", systemImageName: "cart.fill")
        AppShortcut(intent: OpenProjectIntent(), phrases: [
            "Открой объект в \(.applicationName)"
        ], shortTitle: "Открыть объект", systemImageName: "folder.fill")
    }
}

// MARK: - Карточка ответа Siri

/// Записанная трата и итог по бюджету (или только итог). Siri показывает карточку под ответом — поэтому вид сам
/// светлый и берёт всё из параметров, без хранилища приложения.
struct SmetaBudgetSnippet: View {
    let budget: SiriBudget
    var expense: SiriExpense? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            details
        }
        .background(Theme.panel)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 0.75))
        .environment(\.colorScheme, .light)
        .accessibilityElement(children: .combine)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: expense == nil ? "chart.pie.fill" : "checkmark.circle.fill")
                if expense == nil { Text("Бюджет объекта") } else { Text("Трата записана") }
                Spacer(minLength: 8)
                Text(verbatim: Brand.name).opacity(0.8)
            }
            .font(.footnote.weight(.bold))
            .foregroundStyle(Color.white.opacity(0.92))
            if let expense {
                Text(verbatim: CalculationEngine.money(expense.amount))
                    .font(.system(size: 34, weight: .heavy).monospacedDigit()).tracking(-0.8)
                    .foregroundStyle(Color.white).lineLimit(1).minimumScaleFactor(0.6)
                Text(verbatim: summary(expense))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Color.white.opacity(0.88)).lineLimit(2)
            } else {
                Text(verbatim: budget.project)
                    .maketFont(26, .heavy, relativeTo: .title).tracking(-0.6)
                    .foregroundStyle(Color.white).lineLimit(1).minimumScaleFactor(0.6)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.heroGradient)
    }

    /// «плитка · Отделка · Дача»
    private func summary(_ e: SiriExpense) -> String {
        var parts = [e.item]
        if !SiriText.same(e.item, e.article) && !SiriText.same(e.item, e.article.tr) { parts.append(e.article.tr) }
        parts.append(budget.project)
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            if budget.cap > 0 { bar }
            HStack(alignment: .firstTextBaseline) {
                metric("Потрачено", budget.spent, color: budget.isOver ? Theme.danger : Theme.ink, alignment: .leading)
                Spacer(minLength: 12)
                if budget.cap > 0 {
                    metric(budget.capIsLimit ? "Мой бюджет" : "Смета (план)", budget.cap, color: Theme.ink, alignment: .trailing)
                }
            }
            verdict
            if expense == nil && !budget.top.isEmpty { articles }
        }
        .padding(16)
    }

    private var bar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                MaketPlate().fill(Theme.panelRaised)
                MaketPlate().fill(budget.isOver ? AnyShapeStyle(Theme.danger) : AnyShapeStyle(Theme.accentGradient))
                    .frame(width: max(8, geo.size.width * min(1, budget.share)))
            }
        }
        .frame(height: 10)
        .accessibilityHidden(true)
    }

    private func metric(_ title: String, _ value: Double, color: Color, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(title.tr).font(.footnote.weight(.medium)).foregroundStyle(Theme.muted)
            Text(verbatim: CalculationEngine.money(value)).font(.headline.monospacedDigit()).foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    @ViewBuilder private var verdict: some View {
        if budget.cap <= 0 {
            Label("Бюджет не указан — задайте его в объекте", systemImage: "info.circle.fill")
                .font(.footnote.weight(.medium)).foregroundStyle(Theme.muted)
        } else if budget.isOver {
            Label("Перерасход \(CalculationEngine.money(budget.spent - budget.cap))", systemImage: "exclamationmark.triangle.fill")
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.danger)
        } else {
            Label("Осталось \(CalculationEngine.money(budget.remaining))", systemImage: "checkmark.seal.fill")
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.success)
        }
    }

    private var articles: some View {
        VStack(spacing: 7) {
            Rectangle().fill(Theme.hairline).frame(height: 1)
            ForEach(Array(budget.top.enumerated()), id: \.offset) { _, line in
                HStack(spacing: 8) {
                    Circle().fill(line.isOver ? Theme.danger : Theme.fill).frame(width: 7, height: 7)
                    Text(line.title.tr).font(.footnote.weight(.medium)).foregroundStyle(Theme.ink).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(verbatim: CalculationEngine.money(line.actual)).font(.footnote.weight(.semibold).monospacedDigit())
                        .foregroundStyle(line.isOver ? Theme.danger : Theme.ink)
                }
            }
        }
    }
}

extension SiriBudget {
    /// Пример для справки и снимков экрана: «Дом в соснах», 1,2 млн из 2 млн ₽, перерасход по отделке.
    static var smetaSample: SiriBudget {
        SiriBudget(project: "Дом в соснах".tr, spent: 1_212_500, planned: 1_850_000, limit: 2_000_000, lines: [
            SiriBudget.Line(title: "Отделка", planned: 600_000, actual: 655_000),
            SiriBudget.Line(title: "Кровля", planned: 420_000, actual: 310_000),
            SiriBudget.Line(title: "Фундамент", planned: 380_000, actual: 247_500),
            SiriBudget.Line(title: "Инженерия", planned: 450_000, actual: 0)
        ])
    }
}

extension SiriExpense {
    static var smetaSample: SiriExpense { SiriExpense(amount: 12_500, item: "плитка".tr, article: "Отделка") }
}

// MARK: - «Siri и виджеты»: что сказать, как ответит, как поставить виджеты

struct SmetaSiriGuideView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                hero.appearStagger(index: 0)
                phrases.appearStagger(index: 1)
                answer.appearStagger(index: 2)
                widgets.appearStagger(index: 3)
                actionButton.appearStagger(index: 4)
                ShortcutsLink()
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 12)
            }
            .padding(16)
            .readableWidth(720)
        }
        .screenBackground()
        .pageTitle(Text("Siri и виджеты"))
        .helperScreen("Siri и виджеты")
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                SmetaSiriOrb(size: 44)
                Text("Скажите Siri").font(.headline).foregroundStyle(Theme.onHeroMuted)
            }
            Text(verbatim: String(format: "«%@»".tr, SiriReply.fill("Добавь трату в %@".tr, [Brand.name])))
                .maketFont(26, .heavy, relativeTo: .title).tracking(-0.6).foregroundStyle(Theme.onHero)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: "Siri спросит сумму и на что, запишет трату в объект и скажет, сколько осталось. Приложение открывать не нужно.".tr)
                .font(.body).foregroundStyle(Theme.onHeroMuted)
                .wholeWords("Siri спросит сумму и на что, запишет трату в объект и скажет, сколько осталось. Приложение открывать не нужно.".tr)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .maketHero(padding: 18)
    }

    private var phrases: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Что сказать Siri")
            VStack(spacing: 0) {
                ForEach(Array(SmetaSiriPhrase.all.enumerated()), id: \.element.id) { index, phrase in
                    SmetaSiriPhraseRow(phrase: phrase)
                    if index < SmetaSiriPhrase.all.count - 1 { Divider().padding(.leading, 66) }
                }
            }
            .padding(.vertical, 4)
            .softCard()
        }
    }

    private var answer: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Siri ответит так")
            SmetaSiriBubble(text: SiriReply.expenseSaved(.smetaSample, budget: .smetaSample, language: SmetaIntentStore.language,
                                                         symbol: SmetaIntentStore.symbol, tr: { $0.tr }))
            SmetaBudgetSnippet(budget: .smetaSample, expense: .smetaSample)
        }
    }

    private var widgets: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Виджеты")
            SmetaWidgetPreview()
            VStack(alignment: .leading, spacing: 12) {
                SmetaGuideStep(number: 1, text: "Удерживайте палец на пустом месте экрана «Домой».")
                SmetaGuideStep(number: 2, text: "Нажмите «Изменить» → «Добавить виджет» (или «+» вверху).")
                SmetaGuideStep(number: 3, text: SiriReply.fill("Найдите «%@» и выберите «Быстрые действия».".tr, [Brand.name]))
                SmetaGuideStep(number: 4, text: "Экран блокировки: удерживайте его → «Настроить» → поле виджетов под часами.")
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .softCard()
        }
    }

    private var actionButton: some View {
        HStack(alignment: .top, spacing: 12) {
            GradientIconTile("hand.tap.fill", palette: .slate, size: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text("Кнопка действия").font(.headline).foregroundStyle(Theme.ink)
                Text("iPhone 15 Pro и новее: Настройки → Кнопка действия → «Команда» → «Записать Нике». Зажали, сказали — записано, даже если iPhone заблокирован.")
                    .font(.footnote).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }
}

// MARK: Детали справки

private struct SmetaSiriPhrase: Identifiable {
    let id: String
    let symbol: String
    let palette: IconPalette
    /// Фраза с «%@» на месте названия приложения — те же фразы, что в SmetaProShortcuts.
    let phrase: String
    let detail: String

    static let all: [SmetaSiriPhrase] = [
        SmetaSiriPhrase(id: "tell", symbol: "mic.badge.plus", palette: .violet, phrase: "Запиши в %@",
                        detail: "Задача, покупка или заметка. Работает и на заблокированном iPhone"),
        SmetaSiriPhrase(id: "ask", symbol: "sparkles", palette: .violet, phrase: "Спроси %@",
                        detail: "Siri спросит, что сделать: «посчитай ламинат на 20 метров», «сколько я потратил на отделку»"),
        SmetaSiriPhrase(id: "expense", symbol: "rublesign.circle.fill", palette: .green, phrase: "Добавь трату в %@",
                        detail: "Сумма и на что — трата в бюджете объекта"),
        SmetaSiriPhrase(id: "budget", symbol: "chart.pie.fill", palette: .teal, phrase: "Сколько потрачено в %@",
                        detail: "Потрачено, осталось и перерасход по статьям"),
        SmetaSiriPhrase(id: "task", symbol: "checklist", palette: .amber, phrase: "Добавь задачу в %@",
                        detail: "Задача в объект; со сроком — напомним"),
        SmetaSiriPhrase(id: "voice", symbol: "waveform", palette: .violet, phrase: "Открой голосового помощника %@",
                        detail: "Приложение откроется и сразу будет слушать"),
        SmetaSiriPhrase(id: "scan", symbol: "camera.metering.matrix", palette: .blue, phrase: "Сканируй комнату в %@",
                        detail: "Сразу камера — план комнаты за 2 минуты"),
        SmetaSiriPhrase(id: "estimate", symbol: "doc.text.fill", palette: .orange, phrase: "Открой смету в %@",
                        detail: "Работы и материалы по комнатам"),
        SmetaSiriPhrase(id: "shopping", symbol: "cart.fill", palette: .pink, phrase: "Покажи закупку в %@",
                        detail: "Все материалы одним списком")
    ]
}

private struct SmetaSiriPhraseRow: View {
    let phrase: SmetaSiriPhrase

    var body: some View {
        HStack(spacing: 12) {
            GradientIconTile(phrase.symbol, palette: phrase.palette, size: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: String(format: "«%@»".tr, SiriReply.fill(phrase.phrase.tr, [Brand.name])))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(phrase.detail.tr).font(.footnote).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

/// Ответ Siri «пузырём» — как он выглядит на экране.
private struct SmetaSiriBubble: View {
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            SmetaSiriOrb(size: 30)
            Text(verbatim: text).font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(14)
        .glassCard(radius: 20)
    }
}

/// Шаг инструкции: номер в изумрудном круге и текст.
private struct SmetaGuideStep: View {
    let number: Int
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: "\(number)").font(.footnote.weight(.heavy)).foregroundStyle(Theme.onAccent)
                .frame(width: 22, height: 22).background(Theme.accentGradient, in: MaketPlate())
            Text(text.tr).font(.subheadline).foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Как выглядят виджеты: «Быстрые действия» на экране «Домой» и строка на экране блокировки.
private struct SmetaWidgetPreview: View {
    var body: some View {
        VStack(spacing: 12) {
            home
            lock
        }
        .accessibilityElement(children: .combine)
    }

    private var home: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(verbatim: Brand.name).font(.footnote.weight(.heavy))
                Spacer()
                Text("Быстрые действия").font(.footnote.weight(.semibold)).opacity(0.85)
            }
            .foregroundStyle(Color.white)
            HStack(spacing: 8) {
                tile("mic.fill", "Ника", main: true)
                tile("camera.metering.matrix", "Скан комнаты")
                tile("doc.text.fill", "Смета")
                tile("house.lodge.fill", "Пример")
            }
        }
        .padding(14)
        .background(Theme.photoTag, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .shadow(color: Theme.cardShadow, radius: 5, x: 0, y: 2)
    }

    /// Плитка действия: главная — жёлтая с чёрным, остальные — графитовые карточки с белым (как в виджете).
    private func tile(_ symbol: String, _ title: String, main: Bool = false) -> some View {
        VStack(spacing: 7) {
            Image(systemName: symbol).font(.system(size: 22, weight: .bold))
                .foregroundStyle(main ? Theme.onAccent : Theme.sceneAccent)
                .frame(width: 36, height: 34)
            Text(title.tr).font(.footnote.weight(.bold)).foregroundStyle(main ? Theme.onAccent : Theme.onScene)
                .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, minHeight: 84)
        .padding(.horizontal, 2)
        .background(main ? Theme.fill : Theme.rgb(0x2B2D31), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var lock: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(Color.white.opacity(0.16))
                Image(systemName: "mic.fill").font(.system(size: 20, weight: .semibold)).foregroundStyle(Color.white)
            }
            .frame(width: 52, height: 52)
            HStack(spacing: 8) {
                Image(systemName: "waveform.circle.fill").font(.system(size: 28)).foregroundStyle(Color.white)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: SiriReply.fill("Сказать %@…".tr, [Brand.name])).font(.subheadline.weight(.bold))
                        .foregroundStyle(Color.white).lineLimit(1).minimumScaleFactor(0.7)
                    Text("Трата, задача, вопрос").font(.footnote).foregroundStyle(Color.white.opacity(0.7))
                }
            }
            .padding(.horizontal, 12).frame(height: 52)
            .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(
            LinearGradient(colors: [Theme.heroPanel, Theme.photoTag],
                           startPoint: .top, endPoint: .bottom),
            in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        )
    }
}

/// Маленький шар помощника: янтарный, с бликом и волнами (как шар в нижней панели).
private struct SmetaSiriOrb: View {
    var size: CGFloat = 44
    private let bars: [CGFloat] = [0.22, 0.38, 0.52, 0.38, 0.22]
    private let colors: [Color] = [Theme.rgb(0xFFE28A), Theme.rgb(0xFFC400), Theme.rgb(0xF58C0D),
                                   Theme.rgb(0xFFC400), Theme.rgb(0xFFE28A)]

    var body: some View {
        ZStack {
            Circle().fill(AngularGradient(colors: colors, center: .center))
            Circle().fill(LinearGradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0)], startPoint: .top, endPoint: .center))
                .padding(size * 0.06)
            HStack(spacing: size * 0.05) {
                ForEach(0..<bars.count, id: \.self) { i in
                    MaketPlate().fill(Theme.photoTag).frame(width: size * 0.06, height: size * bars[i])
                }
            }
        }
        .frame(width: size, height: size)
        .shadow(color: Theme.cardShadow, radius: size * 0.2, x: 0, y: size * 0.1)
        .accessibilityHidden(true)
    }
}

#if DEBUG
/// Снимки экрана: ответы Siri на примере «Дома в соснах» — трата, итог по бюджету и перерасход.
struct SmetaSiriSnippetGallery: View {
    private var over: SiriBudget {
        var b = SiriBudget.smetaSample
        b.spent = 2_150_000
        b.lines[0].actual = 1_592_500
        return b
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                SmetaSiriBubble(text: SiriReply.expenseSaved(.smetaSample, budget: .smetaSample, language: SmetaIntentStore.language,
                                                             symbol: SmetaIntentStore.symbol, tr: { $0.tr }))
                SmetaBudgetSnippet(budget: .smetaSample, expense: .smetaSample)
                SmetaSiriBubble(text: SiriReply.status(.smetaSample, language: SmetaIntentStore.language, symbol: SmetaIntentStore.symbol, tr: { $0.tr }))
                SmetaBudgetSnippet(budget: .smetaSample)
                SmetaSiriBubble(text: SiriReply.status(over, language: SmetaIntentStore.language, symbol: SmetaIntentStore.symbol, tr: { $0.tr }))
                SmetaBudgetSnippet(budget: over)
                SmetaWidgetPreview()
            }
            .padding(16)
            .readableWidth()
        }
        .screenBackground()
        .pageTitle(Text(verbatim: "Siri"))
    }
}
#endif
