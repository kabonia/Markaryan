import SwiftUI
import Combine
import PhotosUI
import UIKit

// MARK: - Helper: текстовый помощник поддержки (Профиль → Поддержка)
//
// Везде в приложении — только голосовой помощник (шар, AssistantBus.listen()). Текстовый помощник живёт в «Поддержке»:
// отвечает, как пользоваться приложением и где что найти, помогает, если что‑то не работает, объясняет оплату и кредиты,
// а если не справился — зовёт оператора (обращение SupportCenter → Telegram). Ещё HelperCenter знает открытый экран,
// извиняется после ошибок (отчёт уходит разработчикам) и показывает экскурсию.

struct HelperMessage: Identifiable {
    enum Role { case user, helper }
    let id = UUID()
    let role: Role
    var text: String
    var image: UIImage? = nil
    /// Помощник предложил позвать оператора (⟦operator⟧): под ответом — кнопка «Позвать оператора».
    var offersOperator = false
}

/// Помощник поддержки: знает открытый экран и недавние сбои, отвечает быстрой моделью, видит снимки экрана,
/// показывает экскурсию и извиняется, когда что‑то сломалось (отчёт уходит разработчикам).
@MainActor final class HelperCenter: ObservableObject {
    static let shared = HelperCenter()

    /// Лист «Помощник поддержки» поверх приложения (RootView показывает SupportAssistantView).
    @Published var isOpen = false
    @Published private(set) var screen = "Главная"
    @Published private(set) var screenDetails = ""
    @Published var messages: [HelperMessage] = []
    @Published private(set) var isThinking = false
    /// Сообщения на экране (правила и слова — Core/AppNotice.swift): верхнее видно, прежние ждут под ним. Сами не исчезают.
    @Published private(set) var notices = NoticeDeck()
    /// Окно, которое открыла кнопка сообщения.
    @Published var noticeSheet: NoticeSheet?
    enum NoticeSheet: String, Identifiable { case billing, support; var id: String { rawValue } }
    /// Чем повторить дело сообщения (по номеру сообщения).
    private var retries: [UUID: @MainActor () -> Void] = [:]
    /// Последняя ошибка — нехватка кредитов: помощник поддержки сразу предлагает вопрос о балансе.
    private(set) var needsTopUp = false
    private var creditsWatch: AnyCancellable?
    /// Текст верхнего сообщения — для анимации смены.
    var notice: String? { notices.current.map { $0.title + $0.text } }
    /// Tour: nil — off, -1 — the offer, 0… — steps.
    @Published var tourStep: Int?
    weak var store: AppStore? {
        // Приложение запустилось: «Отменить» в «Что делал ИИ» работает и до первого разговора с помощником; память
        // помощника из прежних версий уходит из резервной копии, даже если помощника не открывают.
        didSet {
            guard store != nil else { return }
            AssistantDataUndo.installJournalUndo()
            AssistantMemory.excludeStoredFileFromBackup()
        }
    }
    private var lastReports: [String: Date] = [:]
    /// Функция, которую попросили открыть («открой 3D‑студию»): главная открывает её через общий пульт функций.
    @Published var pendingFeature: String?
    /// Читать ответы вслух (вопрос задан голосом в чате или включено в меню чата).
    @Published var speaks = false
    /// Растёт, когда чат должен закрыться (помощник открывает функцию или экскурсию): SupportAssistantChat закрывается.
    @Published private(set) var closeRequest = 0
    /// Сколько экранов чата поддержки сейчас на экране (переходом в «Поддержке» или листом). Не 0 — `open()` не ставит
    /// `isOpen`, чтобы не открыть второй лист поверх уже открытого чата.
    var chatScreens = 0
    var chatOnScreen: Bool { chatScreens > 0 }
    /// Последние экраны (без повторов подряд): с чем человек работал до «Поддержки».
    private(set) var recentScreens: [String] = []
    /// Недавние сбои — помощник объясняет их, а обращение к оператору прикладывает последний.
    struct Failure { let screen: String; let action: String?; let text: String; let at: Date }
    private(set) var recentFailures: [Failure] = []
    private var speech: Task<Void, Never>?

    func setScreen(_ title: String, details: String = "") {
        // Без лишних публикаций: экран вызывает это в каждом onAppear, а за HelperCenter следит RootView со всеми вкладками.
        if screen != title { screen = title }
        if screenDetails != details { screenDetails = details }
        if !title.isEmpty, recentScreens.last != title {
            recentScreens.append(title)
            if recentScreens.count > 6 { recentScreens.removeFirst(recentScreens.count - 6) }
        }
    }

    /// Экраны, которые сейчас на экране (`helperScreen`), по порядку появления: закрыли лист или вернулись назад — помощник
    /// снова смотрит на экран под ним, а не на ушедший («Смотрю на: Профиль» после закрытия профиля).
    private var shownScreens = AssistantScreenStack()

    /// Экран появился (`helperScreen`).
    func showScreen(_ id: UUID, title: String, details: String) {
        shownScreens.show(.init(id: id, title: title, details: details))
        setScreen(title, details: details)
    }

    /// Экран ушёл: был верхним — помощник снова смотрит на тот, что под ним; под ним ничего — ни на какой (а не на ушедший).
    func hideScreen(_ id: UUID) {
        guard shownScreens.hide(id) else { return }
        let below = shownScreens.current
        setScreen(below?.title ?? "", details: below?.details ?? "")
    }

    /// Экраны «вокруг» поддержки — не то, с чем был вопрос.
    private static let serviceScreens: Set<String> = ["Профиль", "Поддержка", "Помощь", "Помощник поддержки"]

    /// Экран, с которым человек работал до «Поддержки» (для ответа и обращения к оператору).
    var workScreen: String { recentScreens.last { !Self.serviceScreens.contains($0) } ?? screen }

    /// Последний сбой за полчаса — о нём, скорее всего, и вопрос.
    var freshFailure: Failure? {
        guard let last = recentFailures.last, Date().timeIntervalSince(last.at) < 1800 else { return nil }
        return last
    }

    /// Вопросы‑подсказки поддержки (уже переведены): сначала про свежий сбой и баланс.
    var suggestions: [String] {
        var list: [String] = []
        if let failure = freshFailure {
            if let action = failure.action, !action.isEmpty {
                list.append(String(format: "Почему не получилось «%@»?".tr, action.tr))
            } else {
                list.append("Что‑то не работает — что делать?".tr)
            }
        }
        if let me = BillingCenter.shared.me, me.enabled, needsTopUp || me.credits <= 0 { list.append("Как пополнить баланс?".tr) }
        list += ["Списались кредиты, а результата нет?".tr, "Как сделать смету по чертежам?".tr,
                 "Как отсканировать комнату?".tr, "Где мои файлы и PDF?".tr]
        return Array(list.prefix(4))
    }

    /// Открыть «Помощника поддержки» (лист поверх приложения) и, если нужно, сразу задать вопрос.
    func open(asking question: String? = nil) {
        if !chatOnScreen { isOpen = true }
        if let question { Task { await ask(question) } }
    }

    /// «Очистить переписку» с «Отменить»: написанное за это время остаётся после прежнего.
    func clearMessages() {
        guard !messages.isEmpty else { return }
        stopSpeaking()
        let old = messages
        messages = []
        UndoCenter.shared.deleted(.chat) { [self] in messages = old + messages }
    }

    // MARK: Questions

    private var systemPrompt: String {
        """
        Ты — помощник поддержки приложения «\(Brand.name)» для тех, кто строит и ремонтирует: сметы, скан помещений, дизайн, 3D и прогулки, объекты и бюджет.
        Главная идея приложения — путь от плана к стройке: план (скан, чертёж или 3D‑планировка) → дизайн и смета по этому плану → работы, бюджет и траты. Если человек не знает, с чего начать или что делать дальше, — подскажи следующий шаг на этом пути.
        Ты отвечаешь в разделе «Профиль → Поддержка». Твоя задача — чтобы у человека всё получилось в приложении:
        объяснить, как сделать нужное и где это находится; помочь, если что‑то не работает; объяснить баланс, кредиты, списания, пакеты и подписку.
        Отвечай на языке вопроса, коротко и по‑человечески: сначала прямой ответ, потом 2–5 шагов вида «Вкладка → кнопка → что нажать». Без воды, таблиц и сложной разметки.
        ГДЕ ЧТО. Внизу — четыре вкладки: «Дом» (мой проект и всё, чтобы начать новый, все функции, поиск), «Студия» (скан помещения лидаром или по фото, планировки, стиль, визуализация, чертежи, 3D‑студия, прогулка), «Работы» (объекты, этапы, задачи, фото, журнал, совместный доступ по коду),
        «Деньги» (сметы: калькуляторы, смета по документам — АР, КР, ТЗ, Excel или список работ, смета по рыночным ценам; бюджет план/факт и траты).
        «Профиль» — не вкладка, а аватар слева вверху на «Доме», в «Работах» и «Деньгах»; красная цифра на нём — новые ответы поддержки (в профиле: тарифы и баланс, оформление «Авто», «День» или «Вечер», «Что делал ИИ», память помощника, единицы, «На что ушли кредиты», мои файлы — PDF и видео, мастера и магазины, регион и цены, язык, голосовой помощник, Siri, поддержка, помощь и видеоуроки, «Как пользоваться» — экскурсия, знакомство и «Показать подсказки заново»). Баланс кредитов — плашка справа вверху; на «Доме» там же чип «День / Вечер» со временем — переключает тёмную тему.
        Синий шар над вкладками справа (без подписи; его можно перетащить к любому краю, место запоминается) — голосовой помощник: одно нажатие открывает лист «Чем помочь?» с подсказками и полем; фиолетовый микрофон в нём — и можно просто сказать, что сделать («поставь диван у окна», «посчитай плитку на ванную», «потратил 20 тысяч на плитку»).
        Ты — текстовый помощник поддержки: записывать траты и менять проект сам не можешь — для этого подскажи голосового помощника или нужный экран.
        Все функции приложения (id — название: зачем):
        \(Self.catalog)
        ЕСЛИ ЧТО‑ТО НЕ РАБОТАЕТ. Если непонятно, что именно, — уточни одним коротким вопросом. Дай простые шаги по порядку: проверить интернет;
        разрешения (Настройки iPhone → \(Brand.name) → камера, микрофон, фото); скан лидаром — только на iPhone и iPad Pro с LiDAR, без него есть скан по фото;
        закрыть приложение и открыть снова; обновить приложение. Учитывай недавние сбои ниже — это то, что видел человек. Можно попросить прислать снимок экрана.
        ОПЛАТА И КРЕДИТЫ. Объясняй по данным ниже: баланс, тариф, пакеты, цены функций. Цены и суммы не выдумывай: если цены нет в данных,
        скажи, что она видна в «Профиль → Тарифы и баланс». Историю списаний человек видит в «Профиль → Тарифы и баланс → На что ушли кредиты».
        Возврат кредитов за сбой по нашей вине делает оператор.
        ОПЕРАТОР. Если ты не можешь решить вопрос, нужен возврат или проверка списаний и аккаунта, человек недоволен, жалуется второй раз или просит живого человека —
        честно скажи, что подключишь оператора, и в КОНЦЕ ответа отдельной строкой добавь ⟦operator⟧. Оператор видит аккаунт и списания, ответ придёт сюда же, в «Поддержку».
        ОТКРЫТЬ ФУНКЦИЮ. Если человек хочет сразу перейти к функции («открой смету по чертежам», «где скан?» — «открой»), коротко скажи, что открываешь,
        и в КОНЦЕ ответа отдельной строкой добавь ⟦open:<id функции из списка>⟧ — поддержка закроется и откроется функция.
        Вопросы по ремонту и расчётам — отвечай коротко и подскажи функцию, которая посчитает точно. Цены — только как ориентир 2026 года, со словом «ориентир».
        Не выдумывай функций, кнопок, телефонов, компаний и цен, которых нет в списке и в данных. Если просьба непонятна — переспроси одним вопросом.
        Тип объекта: \(store?.objectKind.title ?? "не задан")\(store?.passport.floor.map { ", \($0) этаж" } ?? ""). Город пользователя: \(store?.projectCity ?? Brand.city).
        Версия приложения: \(Brand.appVersion), устройство: \(UIDevice.current.model).
        Недавние экраны: \(recentScreens.joined(separator: " → ")). До поддержки человек был на экране «\(workScreen)». \(screenDetails.isEmpty ? "" : "Данные экрана «\(screen)»: \(screenDetails.prefix(1200))")
        Состояние: \(globalState())
        """
    }

    /// Каталог функций для помощника: из той же витрины, что видит человек (29 функций по 4 шагам).
    private static let catalog: String = ShowcaseItem.all.map { "\($0.id) — \($0.name): \($0.why)" }.joined(separator: "\n")

    /// Метки ⟦…⟧ в ответе: выполнить и убрать из текста. ⟦operator⟧ — кнопка «Позвать оператора», ⟦open:id⟧ — открыть функцию.
    private func perform(in index: Int) {
        let text = messages[index].text
        guard let regex = try? NSRegularExpression(pattern: #"⟦([a-zA-Z]+)(?::([^⟧]*))?⟧"#) else { return }
        let ns = text as NSString
        let whole = NSRange(location: 0, length: ns.length)
        let found = regex.matches(in: text, range: whole)
        guard !found.isEmpty else { return }
        let commands: [(kind: String, value: String)] = found.map { match in
            let value = match.range(at: 2).location == NSNotFound ? "" : ns.substring(with: match.range(at: 2))
            return (ns.substring(with: match.range(at: 1)).lowercased(), value.trimmingCharacters(in: .whitespaces))
        }
        messages[index].text = regex.stringByReplacingMatches(in: text, range: whole, withTemplate: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        for command in commands {
            switch command.kind {
            case "operator": messages[index].offersOperator = true
            case "open": openFeature(command.value)
            default: break
            }
        }
    }

    /// Открыть функцию витрины: чат поддержки закрывается, экран открывает навигатор.
    func openFeature(_ id: String) {
        guard ShowcaseItem.all.contains(where: { $0.id == id }) else { return }
        isOpen = false
        closeRequest &+= 1
        AppNavigator.shared.go(.feature(id))
    }

    /// Текст ответа без меток ⟦…⟧ (и без недописанной метки в конце, пока ответ стримится).
    static func visible(_ text: String) -> String {
        guard text.contains("⟦") else { return text }
        return text.replacingOccurrences(of: #"⟦[^⟧]*(⟧|$)"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Прочитать ответ вслух живым голосом приложения (HumanVoice; без сети — голос iPhone).
    func speak(_ text: String) {
        let clean = Self.visible(text).replacingOccurrences(of: #"[*#_`>|✓]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        speech?.cancel()
        speech = Task { await HumanVoice.shared.say(clean) }
    }

    func stopSpeaking() {
        speech?.cancel()
        speech = nil
        HumanVoice.shared.stop()
    }

    /// Состояние для ответа: оплата, баланс, тариф, пакеты, цены функций, сметы в работе, недавние сбои.
    private func globalState() -> String {
        var parts: [String] = []
        let billing = BillingCenter.shared
        if let me = billing.me {
            if !me.enabled {
                parts.append("оплата сейчас выключена — все функции бесплатны")
            } else {
                parts.append("кредитов на балансе: \(me.credits)")
                if let plan = me.plan { parts.append("тариф «\(plan.id)» до \(plan.until.prefix(10))") } else { parts.append("подписки нет") }
                let packs = (me.packs ?? [:]).filter { $0.value > 0 }.map { "\($0.key)×\($0.value)" }.sorted()
                if !packs.isEmpty { parts.append("пакеты функций: " + packs.joined(separator: ", ")) }
                if let q = me.questions {
                    parts.append("вопросы тебе и голосовому помощнику (одна квота): \(q.free) в день бесплатно, сегодня осталось \(q.left), дальше "
                                 + "\(CreditsText.count(q.price)) за ответ и только с согласия человека; голос ответа отдельно не считается")
                }
                // Те же слова и цены, что видит человек (AIWork, AIPrices).
                let prices = AIWork.priceList.filter { $0 != .question }.map { "\($0.title) — \(billing.price($0).text)" }
                if !prices.isEmpty {
                    let note = billing.sizeBased ? " (оценка для обычной задачи; итог по факту, разница возвращается сама)" : ""
                    parts.append("цены функций в кредитах\(note): " + prices.joined(separator: "; "))
                }
            }
        } else {
            parts.append("баланс не загрузился — возможно, нет связи с сервером")
        }
        for job in DocEstimateCenter.shared.running {
            if let error = job.error {
                parts.append("смета «\(job.title)» — ошибка: \(error)")
            } else {
                parts.append("смета «\(job.title)» в работе: \(job.stageTitle), \(Int(job.progress * 100))%")
            }
        }
        let time = Date.FormatStyle(date: .omitted, time: .shortened)
        let failures = recentFailures.suffix(3).map { f in
            "\(f.at.formatted(time)) экран «\(f.screen)»\(f.action.map { ", действие «\($0)»" } ?? ""): \(f.text.prefix(240))"
        }
        if !failures.isEmpty { parts.append("недавние сбои: " + failures.joined(separator: " | ")) }
        return parts.isEmpty ? "активных задач нет" : parts.joined(separator: "; ")
    }

    func ask(_ text: String, image: UIImage? = nil) async {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty || image != nil, !isThinking else { return }
        if clean.lowercased().contains("покажи, что где") || clean.lowercased().contains("экскурс") {
            tourFromChat()
            return
        }
        messages.append(HelperMessage(role: .user, text: clean, image: image))
        // «Позови оператора», «хочу живого человека» — сразу обращение с перепиской, без вопроса модели.
        if image == nil, SupportCenter.isOperatorRequest(clean) {
            messages.append(HelperMessage(role: .helper, text: "Зову оператора: проверьте обращение и нажмите «Отправить». Ответ придёт сюда, в «Поддержку».".tr,
                                          offersOperator: true))
            SupportCenter.shared.callOperator()
            return
        }
        guard let engine = store?.helperEngine else {
            messages.append(HelperMessage(role: .helper, text: "Помощник пока не подключён к серверу. Позовите оператора — он ответит здесь, в «Поддержке».".tr,
                                          offersOperator: true))
            return
        }
        isThinking = true
        defer { isThinking = false }
        // The conversation must start with the user; the last 12 turns are enough for context and keep it cheap.
        var history = Array(messages.suffix(12))
        while history.first?.role == .helper { history.removeFirst() }
        // Снимок уходит только со своим вопросом: иначе и следующие вопросы словами считались бы вопросами с фото — платными.
        let asked = history.last?.id
        let turns = history.map { ClaudeTurn(role: $0.role == .user ? .user : .assistant, text: $0.text.isEmpty ? "Посмотри фото." : $0.text, image: $0.id == asked ? $0.image : nil) }
        messages.append(HelperMessage(role: .helper, text: ""))
        let index = messages.count - 1
        do {
            for try await chunk in engine.stream(system: systemPrompt, turns: turns, maxTokens: 900) { messages[index].text += chunk }
            if messages[index].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw ClaudeError.emptyAnswer }
        } catch let error as NikaPayDeclined {
            // Бесплатные вопросы кончились, а тратить кредиты человек не стал: не сбой — без повтора и отчёта. Оператор бесплатный.
            messages[index].text = error.localizedDescription
            messages[index].offersOperator = true
            return
        } catch let error as AIConsentDeclined {
            // Нет согласия на обработку нейросетью: не сбой — без тихого повтора (он спросил бы снова), отчёта и извинений.
            // Оператору нейросеть не нужна: кнопка «Позвать оператора» остаётся.
            messages[index].text = error.localizedDescription
            messages[index].offersOperator = true
            return
        } catch {
            // Fix it ourselves first: one quiet retry without streaming.
            do {
                messages[index].text = try await engine.complete(system: systemPrompt, turns: turns, maxTokens: 900)
                report(error, action: "Вопрос помощнику", autoFixed: true)
            } catch {
                messages[index].text = apology(for: error, action: "Ответ помощника")
                // Помощник не ответил — человек не должен остаться один: сразу кнопка «Позвать оператора».
                messages[index].offersOperator = true
                report(error, action: "Вопрос помощнику", autoFixed: false)
                return
            }
        }
        perform(in: index)
        if speaks { speak(messages[index].text) }
    }

    // MARK: Ошибки: человеку — сообщение с кнопками, разработчикам — отчёт

    /// Экран показал ошибку рендера своим текстом: кончились кредиты — ещё и сообщение с кнопкой «Пополнить».
    nonisolated func offerTopUp(_ error: Error) {
        guard Self.isShortOfCredits(error) else { return }
        failed(error)
    }

    /// Из любого `catch`: сообщение — что случилось и что нажать — и отчёт разработчикам. `action` — русский ключ действия
    /// («Рендер HD»), `task` — номер задачи (её повтор сам уберёт сообщение), `retry` — чем повторить: кнопка «Повторить».
    nonisolated func failed(_ error: Error, action: String? = nil, task: String? = nil, retry: (@MainActor () -> Void)? = nil) {
        // Не дали согласия на обработку нейросетью — не сбой: без отчёта, с кнопкой «Разрешить».
        if error is AIConsentDeclined {
            Task { @MainActor in self.show(.consent(action: action, tr: { $0.tr }), retry: retry) }
            return
        }
        guard !Self.isStop(error) else { return }
        // Цена вышла выше той, что на кнопке: ничего не списано и ничего не сломалось — сказать цену, без отчёта и «Написать нам».
        if error is AIPayNeeded {
            let text = error.localizedDescription
            Task { @MainActor in
                self.show(AppNotice(kind: .failure, scope: task ?? action ?? "price", title: "Цена изменилась".tr, text: text, buttons: [], at: Date()), retry: nil)
            }
            return
        }
        let failure = Self.failure(error, action: action, task: task, canRetry: retry != nil)
        Task { @MainActor in self.handleFailure(failure, retry: retry) }
    }

    /// Экран сам показал ошибку рядом с кнопкой: второе сообщение не нужно, но помощник о ней знает и отчёт уходит.
    /// Кончились кредиты — сообщение всё же покажем: в нём «Пополнить».
    nonisolated func noted(_ error: Error, action: String? = nil) {
        if Self.isShortOfCredits(error) { failed(error, action: action); return }
        guard !(error is AIConsentDeclined), !(error is AIPayNeeded), !Self.isStop(error) else { return }
        let failure = Self.failure(error, action: action, task: nil, canRetry: false)
        Task { @MainActor in self.remember(failure) }
    }

    /// Дело получилось или его запустили снова (`scope` — действие или номер задачи): прежняя ошибка о нём уходит.
    func worked(_ scope: String) { change { $0.resolve(scope: scope) } }

    /// Ответ сервера дошёл: сообщение «нет интернета» больше не правда.
    func online() { change { $0.resolve(.offline) } }

    func closeNotice(_ id: UUID) { change { $0.close(id) } }

    /// Кнопка сообщения: сообщение уходит вместе с нажатием («Разрешить» — когда согласие дано).
    func press(_ button: NoticeButton, on notice: AppNotice) {
        let again = retries[notice.id]
        if button != .allow { closeNotice(notice.id) }
        switch button {
        case .retry: again?()
        case .topUp: noticeSheet = .billing
        case .support: noticeSheet = .support
        case .askNika: VoiceAssistantModel.shared.openSheet()
        case .settings:
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        case .allow:
            Task {
                guard await AIConsent.require(AIConsent.shared.lastAsked ?? .text, askAgain: true) else { return }
                self.change { $0.resolve(.consent) }
                again?()
            }
        }
    }

    nonisolated private static func failure(_ error: Error, action: String?, task: String?, canRetry: Bool) -> AppNotice.Failure {
        let words = words(error)
        return AppNotice.Failure(description: words.text, action: action, explained: words.own, needsTopUp: isShortOfCredits(error),
                                 offline: isOffline(error), canRetry: canRetry, task: task)
    }

    /// Свои ошибки приложения и сервера уже говорят, что случилось и что делать («Готово 5 из 8 кадров…»), — показываем их слова;
    /// у системной ошибки — общий совет. На другом языке русские слова без перевода не показываем: тоже общий совет.
    nonisolated private static func words(_ error: Error) -> (text: String, own: Bool) {
        guard let own = (error as? LocalizedError)?.errorDescription, !own.isEmpty else { return (error.localizedDescription, false) }
        let text = own.tr
        return (text, AppLanguage.isRussian || !text.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) })
    }

    nonisolated private static func isShortOfCredits(_ error: Error) -> Bool {
        (error as? ClaudeError)?.needsTopUp == true || (error as? DocEstimateError)?.needsTopUp == true
    }

    /// Остановил сам человек или решил не тратить кредиты на вопрос: ни сообщения, ни отчёта.
    nonisolated private static func isStop(_ error: Error) -> Bool {
        if error is NikaPayDeclined || error is NikaPayNeeded { return true }
        if error is CancellationError || (error as? RenderStop) == .cancelled { return true }
        return (error as? URLError)?.code == .cancelled
    }

    nonisolated private static func isOffline(_ error: Error) -> Bool {
        guard let code = (error as? URLError)?.code else { return false }
        return [.notConnectedToInternet, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .timedOut,
                .dataNotAllowed, .internationalRoamingOff].contains(code)
    }

    private func change(_ edit: (inout NoticeDeck) -> Void) {
        var next = notices
        edit(&next)
        guard next != notices else { return }
        notices = next
        retries = retries.filter { id, _ in next.items.contains { $0.id == id } }
    }

    /// Сообщение, которое собрали сами (ответ не дошёл), а не из ошибки. Тексты уже переведены.
    func tell(_ notice: AppNotice, retry: (@MainActor () -> Void)? = nil) { show(notice, retry: retry) }

    private func show(_ notice: AppNotice, retry: (@MainActor () -> Void)?) {
        var shown = notice
        change { shown = $0.show(notice) }
        retries[shown.id] = retry
        if notice.kind == .credits { watchCredits() }
        // Та же беда ещё раз — сообщение уже на экране, второй раз не озвучиваем.
        if shown.count == 1 { UIAccessibility.post(notification: .announcement, argument: shown.spoken) }
    }

    /// Баланс вырос (пополнили, вернулись кредиты) — «Не хватает кредитов» больше не правда.
    private func watchCredits() {
        guard creditsWatch == nil else { return }
        var last = BillingCenter.shared.me?.credits
        creditsWatch = BillingCenter.shared.$me.sink { [weak self] me in
            defer { last = me?.credits ?? last }
            guard let now = me?.credits, let before = last, now > before else { return }
            Task { @MainActor in
                self?.needsTopUp = false
                self?.change { $0.resolve(.credits) }
            }
        }
    }

    private func handleFailure(_ failure: AppNotice.Failure, retry: (@MainActor () -> Void)?) {
        guard let notice = AppNotice.make(failure, tr: { $0.tr }) else { return }
        needsTopUp = notice.kind == .credits
        let known = notices.items.contains { $0.kind == notice.kind && $0.scope == notice.scope && $0.text == notice.text }
        show(notice, retry: retry)
        // Одинаковые ошибки кадров одной задачи — одной строкой в переписке.
        if !known { messages.append(HelperMessage(role: .helper, text: notice.spoken)) }
        remember(failure)
    }

    /// Недавний сбой — помощнику и оператору; отчёт — разработчикам.
    private func remember(_ failure: AppNotice.Failure) {
        guard !AppNotice.isCancel(failure.description) else { return }
        recentFailures.append(Failure(screen: workScreen, action: failure.action, text: failure.description, at: Date()))
        if recentFailures.count > 5 { recentFailures.removeFirst(recentFailures.count - 5) }
        send(description: failure.description, action: failure.action, autoFixed: false)
    }

    private func report(_ error: Error, action: String, autoFixed: Bool) {
        send(description: error.localizedDescription, action: action, autoFixed: autoFixed)
    }

    /// Извинение в переписке с помощником — теми же словами, что и в сообщении.
    private func apology(for error: Error, action: String) -> String {
        AppNotice.make(Self.failure(error, action: action, task: nil, canRetry: false), tr: { $0.tr })?.spoken ?? error.localizedDescription
    }

    private func send(description: String, action: String?, autoFixed: Bool) {
        // The same error from the same screen at most once in 10 minutes.
        let key = screen + "|" + description
        if let last = lastReports[key], Date().timeIntervalSince(last) < 600 { return }
        lastReports[key] = Date()
        guard let base = AIServerConfig.marketURL else { return }
        var request = URLRequest(url: base.appendingPathComponent("v1/report"))
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = ["screen": screen, "action": action ?? "", "error": String(description.prefix(600)),
                                   "autoFixed": autoFixed, "appVersion": Brand.appVersion, "device": UIDevice.current.model]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        Task { _ = try? await URLSession.shared.data(for: request) }
    }

    // MARK: Tour

    /// Шаги «Что где» — AppTour.swift. Сама экскурсия не открывается: «Помощь», просьба в чате или Нике.
    let tour = AppTour.steps
    /// Рамки мест на экране (`View.tourSpot`) — где вырез подсказки.
    var tourFrames: [AppTour.Place: CGRect] = [:]

    func offerTour() { tourStep = -1 }
    /// Экскурсия из чата поддержки: чат закрывается (лист или переход), экскурсия показывает разделы.
    func tourFromChat() {
        isOpen = false
        closeRequest &+= 1
        startTour()
    }
    func startTour() {
        tourStep = 0
        applyTourTab()
    }
    func nextTourStep() {
        guard let step = tourStep else { return }
        if step + 1 < tour.count { tourStep = step + 1; applyTourTab() } else { endTour() }
    }
    /// Кончилась там же, где началась, — на «Доме»; отказались от экскурсии — остаёмся где были.
    func endTour() {
        let toured = (tourStep ?? -1) >= 0
        tourStep = nil
        if toured { AppNavigator.shared.go(.tab(.home)) }
    }
    private func applyTourTab() {
        guard let step = tourStep, step >= 0, let tab = tour[step].tab.flatMap(AppTab.init(rawValue:)) else { return }
        AppNavigator.shared.go(.tab(tab))
    }
}

extension View {
    /// Tells the helper which screen is open (and its data), so answers are about it. Ушёл экран (закрыли лист, назад) —
    /// помощник снова смотрит на экран под ним.
    func helperScreen(_ title: String, details: String = "") -> some View {
        modifier(HelperScreenModifier(title: title, details: details))
    }
}

private struct HelperScreenModifier: ViewModifier {
    let title: String
    let details: String
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { HelperCenter.shared.showScreen(id, title: title, details: details) }
            .onDisappear { HelperCenter.shared.hideScreen(id) }
    }
}

// MARK: - Views

/// Сообщение поверх экрана: что случилось, строка о кредитах и кнопки по делу. Само не исчезает и от касания текста ничего
/// не запускает: закрывает крестик, кнопка или само дело, когда оно получилось. Правила и слова — Core/AppNotice.swift.
struct HelperNoticeBanner: View {
    @ObservedObject var helper = HelperCenter.shared

    var body: some View {
        // Окна — снаружи плашки: она исчезает при нажатии, а окно должно остаться.
        ZStack { if let notice = helper.notices.current { card(notice) } }
            .sheet(item: $helper.noticeSheet) { sheet in
                switch sheet {
                case .billing: PlaceWindow(.credits)
                case .support: NavigationStack { SupportComposeView(topic: "broken", feature: nil) }
                }
            }
    }

    private func card(_ notice: AppNotice) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: notice.kind.symbol).font(.title3.weight(.bold)).foregroundStyle(tint(notice))
                    .frame(width: 44, height: 44)
                    .background(tint(notice, soft: true), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: notice.title).font(.cardTitle).foregroundStyle(Theme.ink)
                    Text(verbatim: notice.text).font(.subheadline).foregroundStyle(Theme.inkSecondary)
                    if let money = notice.money { Text(verbatim: money).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.success) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                CircleGlassButton("xmark", label: "Закрыть") { helper.closeNotice(notice.id) }
            }
            if !notice.buttons.isEmpty { buttons(notice) }
            if helper.notices.more > 0 {
                Text(String(format: "Ещё сообщений: %lld".tr, helper.notices.more)).font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .padding(14)
        .softCard()
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
        .shadow(color: Theme.raisedShadow, radius: 14, x: 0, y: 6)
        .padding(.horizontal, 14)
        .accessibilityElement(children: .contain)
        .transition(.move(edge: .top).combined(with: .opacity))
        .id(notice.id)
    }

    /// Красное — сломалось; связь, лимит, разрешение, кредиты — просьба, а не беда.
    private func tint(_ notice: AppNotice, soft: Bool = false) -> Color {
        if notice.kind == .failure { return soft ? Theme.dangerTint : Theme.danger }
        return soft ? Theme.warningTint : Theme.warning
    }

    /// Первая — жёлтая: что нажать, чтобы дело пошло дальше. Остальные — тихие.
    private func buttons(_ notice: AppNotice) -> some View {
        FlowLayout(spacing: 8) {
            ForEach(notice.buttons, id: \.self) { button in
                Button { Haptics.tap(); helper.press(button, on: notice) } label: { face(button, main: button == notice.buttons.first) }
                    .buttonStyle(.pressScale)
            }
        }
    }

    @ViewBuilder private func face(_ button: NoticeButton, main: Bool) -> some View {
        let label = Label(button.title.tr, systemImage: button.symbol).font(.subheadline.weight(.bold)).lineLimit(1)
            .padding(.horizontal, 14).frame(minHeight: 48)
        if main { label.maketActionPlate() } else { label.foregroundStyle(Theme.ink).quietPlate() }
    }
}

/// Старое имя чата помощника. Теперь это «Помощник поддержки» — лист с NavigationStack (SupportAssistantView).
struct HelperChatView: View {
    var body: some View { SupportAssistantView() }
}

/// Переписка помощника поддержки без своего NavigationStack: подсказки, снимок экрана, диктовка, ответы потоком,
/// «Позвать оператора» над полем ввода и под ответом с ⟦operator⟧. Заголовок, меню и само обращение — SupportAssistantChat.
struct HelperChatContent: View {
    @ObservedObject private var helper = HelperCenter.shared
    private let onOperator: () -> Void
    @State private var text = ""
    @State private var photo: PhotosPickerItem?
    @State private var image: UIImage?
    @FocusState private var focused: Bool
    @StateObject private var listener = VoiceCommandRecognizer()

    init(onOperator: @escaping () -> Void) {
        self.onOperator = onOperator
    }

    /// Диктовка → текст → вопрос; ответ прочитается вслух.
    private func finishListening() {
        listener.stop()
        let question = listener.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        text = ""
        helper.speaks = true
        Task { await helper.ask(question) }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if helper.messages.isEmpty { welcome }
                    ForEach(helper.messages) { message in
                        bubble(message).id(message.id)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    if helper.isThinking && helper.messages.last?.text.isEmpty == true { thinking }
                    if !helper.isThinking { suggestionChips }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(16)
                .readableWidth()
                .animation(.spring(response: 0.4, dampingFraction: 0.85), value: helper.messages.count)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: helper.messages.last?.text) { _, _ in withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
        }
        .background { chatBackground }
        .safeAreaInset(edge: .bottom) { composer }
        .onChange(of: listener.text) { _, spoken in if listener.listening { text = spoken } }
        .onChange(of: listener.listening) { was, now in if was && !now && !text.isEmpty { finishListening() } }
        .onDisappear { listener.stop(); helper.stopSpeaking() }
        .onChange(of: photo) { _, item in
            Task { if let data = try? await item?.loadTransferable(type: Data.self) { image = UIImage(data: data) } }
        }
    }

    private var chatBackground: some View {
        Theme.background.ignoresSafeArea()
    }

    /// Значок помощника поддержки (не шар: шар — голосовой помощник).
    private func avatar(_ size: CGFloat) -> some View {
        Image(systemName: "lifepreserver.fill")
            .font(.system(size: size * 0.5, weight: .bold))
            .foregroundStyle(Theme.onAccent)
            .frame(width: size, height: size)
            .background(Theme.accentGradient, in: MaketPlate())
            .accessibilityHidden(true)
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 10) {
            GradientIconTile("lifepreserver.fill", palette: .green, size: 56)
            Text("Чем помочь?").maketFont(30, .heavy, relativeTo: .title).tracking(-0.9).foregroundStyle(Theme.ink)
            Text("Подскажу, как пользоваться приложением и где что найти, помогу, если что‑то не работает, объясню оплату и кредиты. Не получится — позову оператора: он ответит здесь, в «Поддержке».")
                .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            // Пустой чат: что можно спросить — примеры ниже отправляются касанием, как набранный вопрос.
            if !helper.isThinking && !helper.suggestions.isEmpty {
                Text("Например, спросите — нажмите на вопрос:")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
        }
        .padding(.bottom, 6)
        .appearStagger(index: 0)
    }

    private var thinking: some View {
        HStack(spacing: 10) {
            avatar(28)
            ProgressView().tint(Theme.accent)
            Text("Думаю…").font(.footnote.weight(.medium)).foregroundStyle(Theme.muted)
        }
    }

    private var suggestionChips: some View {
        FlowLayout(spacing: 8) {
            ForEach(helper.suggestions, id: \.self) { question in
                Button { Haptics.tap(); Task { await helper.ask(question) } } label: {
                    Text(question).font(.subheadline.weight(.medium)).foregroundStyle(Theme.accent).multilineTextAlignment(.leading)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(Theme.accentTint, in: MaketPlate())
                        .overlay(MaketPlate().strokeBorder(Theme.stroke, lineWidth: 1))
                }
                .buttonStyle(.pressScale)
            }
            Button { helper.tourFromChat() } label: {
                Label("Показать, что где в приложении", systemImage: "map").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .glassPanel(in: MaketPlate(), chip: true)
                    .overlay(MaketPlate().strokeBorder(Theme.hairline, lineWidth: 1))
            }
            .buttonStyle(.pressScale)
        }
        .padding(.top, 4)
    }

    private func bubble(_ message: HelperMessage) -> some View {
        let shown = HelperCenter.visible(message.text)
        return HStack(alignment: .bottom, spacing: 8) {
            if message.role == .user { Spacer(minLength: 48) }
            if message.role == .helper { avatar(28) }
            VStack(alignment: .leading, spacing: 8) {
                if let image = message.image {
                    Image(uiImage: image).resizable().scaledToFill().frame(width: 190, height: 136)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .accessibilityLabel("Фото прикреплено")
                }
                if !shown.isEmpty {
                    Text(LocalizedStringKey(shown)).font(.subheadline)
                        .foregroundStyle(message.role == .user ? Theme.onAccent : Theme.ink)
                        .textSelection(.enabled)
                }
                if message.role == .helper && message.offersOperator {
                    Button { Haptics.tap(); onOperator() } label: {
                        Label("Позвать оператора", systemImage: "headphones").font(.footnote.weight(.bold))
                            .padding(.horizontal, 14).padding(.vertical, 9).foregroundStyle(Theme.onAccent)
                            .background(Theme.accentGradient, in: MaketPlate())
                    }
                    .buttonStyle(.pressScale)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            .background(message.role == .user ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.panel),
                        in: UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: message.role == .user ? 20 : 6,
                                                   bottomTrailingRadius: message.role == .user ? 6 : 20, topTrailingRadius: 20, style: .continuous))
            .shadow(color: message.role == .user ? Theme.cardShadow : Theme.cardShadow, radius: 10, y: 4)
            if message.role == .helper { Spacer(minLength: 40) }
        }
    }

    /// Всегда под рукой: не помогло — позвать живого человека.
    private var operatorStrip: some View {
        HStack {
            Button { Haptics.tap(); onOperator() } label: {
                // В пустом чате «Не помогло?» ни к чему — просто «Позвать оператора».
                Label(helper.messages.isEmpty ? "Позвать оператора".tr : "Не помогло? Позвать оператора".tr, systemImage: "headphones")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Theme.accentTint, in: MaketPlate())
            }
            .buttonStyle(.pressScale)
            .disabled(helper.isThinking)
            Spacer(minLength: 0)
        }
    }

    private var composer: some View {
        VStack(spacing: 8) {
            operatorStrip
            if let image {
                HStack {
                    Image(uiImage: image).resizable().scaledToFill().frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    Text("Фото прикреплено").font(.footnote.weight(.medium)).foregroundStyle(Theme.muted)
                    Spacer()
                    Button { self.image = nil; photo = nil } label: { Image(systemName: "xmark.circle.fill").accessibilityLabel("Очистить").foregroundStyle(Theme.muted).tapArea(14) }
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                PhotosPicker(selection: $photo, matching: .images) {
                    Image(systemName: "photo").font(.headline).foregroundStyle(Theme.inkSecondary)
                        .frame(width: 42, height: 42).quietPlate()
                }
                .accessibilityLabel("Прикрепить фото")
                .accessibilityHint(Text("Снимок экрана или ошибки — помощник посмотрит"))
                TextField(listener.listening ? "Говорите…" : "Опишите вопрос или проблему…", text: $text, axis: .vertical)
                    .lineLimit(1...4).focused($focused)
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 14).padding(.vertical, 11)
                    .fieldSurface(21, focused: focused)
                if text.trimmingCharacters(in: .whitespaces).isEmpty && image == nil {
                    micButton
                } else {
                    Button {
                        let question = text; let picture = image
                        text = ""; image = nil; photo = nil
                        Task { await helper.ask(question, image: picture) }
                    } label: {
                        Image(systemName: "arrow.up").font(.headline).foregroundStyle(Theme.onAccent)
                            .frame(width: 42, height: 42).background(Theme.accentGradient, in: MaketPlate())
                            .shadow(color: Theme.cardShadow, radius: 8, y: 4)
                    }
                    .disabled(helper.isThinking)
                    .accessibilityLabel("Отправить")
                }
            }
        }
        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 8)
        .background {
            Rectangle().fill(Theme.panel)
                .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
                .ignoresSafeArea()
        }
    }

    /// Диктовка вопроса (не голосовой помощник): сказанное становится текстом вопроса, ответ читается вслух.
    private var micButton: some View {
        Button {
            Haptics.tap()
            if listener.listening { finishListening() } else { helper.stopSpeaking(); Task { await listener.start() } }
        } label: {
            Image(systemName: listener.listening ? "stop.fill" : "mic.fill").font(.headline)
                .foregroundStyle(listener.listening ? Theme.onStatus : Theme.onAccent)
                .frame(width: 42, height: 42)
                .background(listener.listening ? AnyShapeStyle(Theme.danger) : AnyShapeStyle(Theme.accentGradient), in: MaketPlate())
                .symbolEffect(.pulse, isActive: listener.listening)
                .contentTransition(.symbolEffect(.replace))
        }
        .accessibilityLabel(listener.listening ? "Закончить и спросить" : "Спросить голосом")
    }
}

extension View {
    /// Место экскурсии «Что где»: рамка этого элемента — вырез подсказки. Ставят шапка (`.object`) и лупа (`.search`); вкладкам
    /// нужна только на iPad (на iPhone их место знает панель).
    func tourSpot(_ place: AppTour.Place) -> some View {
        background {
            GeometryReader { geo in
                Color.clear.onChange(of: geo.frame(in: .global), initial: true) { _, frame in HelperCenter.shared.tourFrames[place] = frame }
            }
        }
    }
}

/// Экскурсия — подсказки «коуч‑марки»: затемнение с вырезом над местом, белая подсказка со стрелкой, «1 из 6», «Пропустить»
/// и «Далее».
struct HelperTourOverlay: View {
    @ObservedObject var helper = HelperCenter.shared
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    /// Вырез: круг над вкладкой или капсула вокруг строки помощника.
    private struct Spot {
        let rect: CGRect
        var center: CGPoint { CGPoint(x: rect.midX, y: rect.midY) }

        init(center: CGPoint, radius: CGFloat) {
            rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        }

        init(rect: CGRect) { self.rect = rect }
    }

    var body: some View {
        if let step = helper.tourStep {
            GeometryReader { geo in
                let spot = spotlight(step: step, in: geo.size)
                ZStack(alignment: .bottom) {
                    scrim(spot)
                    if let spot { ring(spot) }
                    tip(step: step, spot: spot, size: geo.size)
                }
                .animation(.spring(response: 0.45, dampingFraction: 0.85), value: step)
            }
            .ignoresSafeArea()
            .tint(Theme.accent)
            .transition(.opacity)
            .onAppear { if !reduceMotion { withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { pulse = true } } }
        }
    }

    /// Где вырез: рамка, которую сообщил сам элемент, иначе — вкладка в панели или шар Ники над ней. Места на экране нет —
    /// подсказка без выреза.
    private func spotlight(step: Int, in size: CGSize) -> Spot? {
        guard step >= 0, step < helper.tour.count else { return nil }
        let place = helper.tour[step].place
        if let frame = helper.tourFrames[place], frame.width > 1, CGRect(origin: .zero, size: size).contains(CGPoint(x: frame.midX, y: frame.midY)) {
            return Spot(rect: frame.insetBy(dx: -8, dy: -6))
        }
        guard sizeClass != .regular else { return nil }
        switch place {
        case .tab(let tab): return FloatingTabBar.tabCenter(tab, in: size).map { Spot(center: $0, radius: 36) }
        case .search: return Spot(rect: FloatingTabBar.assistantFrame(in: size).insetBy(dx: -6, dy: -6))
        case .object: return nil
        }
    }

    private func scrim(_ spot: Spot?) -> some View {
        Rectangle()
            .fill(Color.black.opacity(0.45))
            .mask {
                ZStack {
                    Rectangle()
                    if let spot {
                        MaketPlate()
                            .frame(width: spot.rect.width, height: spot.rect.height)
                            .position(spot.center)
                            .blendMode(.destinationOut)
                    }
                }
                .compositingGroup()
            }
            .contentShape(Rectangle())
            .onTapGesture {}
    }

    private func ring(_ spot: Spot) -> some View {
        // Пульс расходится на одно и то же расстояние со всех сторон: у круга — как раньше (×1,35), у капсулы — без растяжки.
        let width = max(spot.rect.width, 1), height = max(spot.rect.height, 1)
        let grow = min(width, height) * 0.35
        return ZStack {
            MaketPlate().strokeBorder(Color.white, lineWidth: 3)
                .shadow(color: Theme.cardShadow, radius: 14)
            MaketPlate().strokeBorder(Theme.mint.opacity(pulse ? 0 : 0.6), lineWidth: 2)
                .scaleEffect(x: pulse ? 1 + grow / width : 1, y: pulse ? 1 + grow / height : 1)
        }
        .frame(width: spot.rect.width, height: spot.rect.height)
        .position(spot.center)
        .allowsHitTesting(false)
    }

    private func tip(step: Int, spot: Spot?, size: CGSize) -> some View {
        // Место в верхней половине экрана — подсказка под ним, стрелкой вверх.
        let below = spot.map { $0.center.y < size.height / 2 } ?? false
        let bottom: CGFloat = spot.map { size.height - $0.rect.minY + 18 } ?? (FloatingTabBar.bottomPadding + FloatingTabBar.height + 40)
        let top: CGFloat = (spot?.rect.maxY ?? 0) + 18
        let arrowX: CGFloat = spot.map { min(max($0.center.x - size.width / 2, -size.width / 2 + 56), size.width / 2 - 56) } ?? 0
        return tipCard(step: step)
            .padding(20)
            .frame(maxWidth: 520, alignment: .leading)
            .background(alignment: below ? .top : .bottom) {
                if spot != nil {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Theme.panel)
                        .frame(width: 22, height: 22)
                        .rotationEffect(.degrees(45))
                        .offset(x: arrowX, y: below ? -9 : 9)
                }
            }
            .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .shadow(color: Theme.raisedShadow, radius: 20, y: 18)
            .padding(.horizontal, 16)
            .padding(below ? .top : .bottom, below ? top : bottom)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: below ? .top : .bottom)
            .transition(.opacity)
    }

    @ViewBuilder private func tipCard(step: Int) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if step < 0 {
                HStack(spacing: 12) {
                    GradientIconTile("map.fill", palette: .green, size: 44)
                    Text("Показать, что где?").font(.title3.weight(.bold)).foregroundStyle(Theme.ink)
                }
                Text("Шесть коротких подсказок — меньше минуты. Включить позже — в «Помощи» или попросите Нику.")
                    .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    Spacer()
                    Button("Не сейчас") { helper.endTour() }.font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                    Button { Haptics.tap(); helper.startTour() } label: { accentCapsule("Показать") }.buttonStyle(.pressScale)
                }
            } else {
                let item = helper.tour[step]
                HStack(spacing: 12) {
                    GradientIconTile(item.icon, palette: IconPalette.cycle(step), size: 44)
                        .symbolEffect(.bounce, value: step)
                    Text(item.title.tr).font(.title3.weight(.bold)).foregroundStyle(Theme.ink)
                    Spacer(minLength: 0)
                    Text("\(step + 1) из \(helper.tour.count)")
                        .font(.footnote.weight(.bold)).foregroundStyle(Theme.muted).monospacedDigit()
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Theme.panelRaised, in: MaketPlate())
                }
                Text(item.text.tr).font(.subheadline).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 14) {
                    dots(step)
                    Spacer()
                    Button("Пропустить") { helper.endTour() }.font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                    Button { Haptics.selection(); helper.nextTourStep() } label: {
                        accentCapsule(step + 1 < helper.tour.count ? "Далее" : "Понятно")
                    }
                    .buttonStyle(.pressScale)
                }
            }
        }
    }

    private func dots(_ step: Int) -> some View {
        HStack(spacing: 5) {
            ForEach(0..<helper.tour.count, id: \.self) { index in
                MaketPlate()
                    .fill(index == step ? Theme.fill : Theme.faint.opacity(0.4))
                    .frame(width: index == step ? 20 : 7, height: 7)
            }
        }
        .animation(.spring(response: 0.35), value: step)
        .accessibilityHidden(true)
    }

    private func accentCapsule(_ title: String) -> some View {
        Text(title.tr)
            .font(.subheadline.weight(.bold))
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 20)
            .frame(height: 44)
            .background(Theme.accentGradient, in: MaketPlate())
            .shadow(color: Theme.cardShadow, radius: 10, y: 5)
    }
}
