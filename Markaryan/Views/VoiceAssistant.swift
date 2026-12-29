import SwiftUI
import Combine
import os

// MARK: - Ника: разговор
//
// Размер, микрофон и подпись решает одна таблица — Core/NikaStage.swift: сюда приходит всё, что случилось (`send`), отсюда её
// действия выполняются по порядку. Среди них нет ни одного про экраны, поэтому ни «Свернуть», ни крестик, ни «закройся» увести
// человека с нужного экрана не могут. Экран меняет только дверь — Views/NikaDoor.swift, и только по просьбе открыть.
// Слышит Core/NikaEar.swift, говорит Core/HumanVoice.swift. Окно — Views/AssistantOverlay.swift: шар, плашка, панель, переписка.
//
// Ход просьбы: фраза → ответ на вопрос («да», «второе») → просьба к самой Нике («сверни», «назад») → голос → «отмени» → сервер.
// Сервер видит экран, сводку объекта, историю разговора и память о человеке и отвечает словами и действиями. Удаление, деньги и
// платное — только после «да»; «Отменить» живёт 10 секунд кнопкой и весь разговор — словом. Нет связи или согласия — простые
// просьбы разбирает телефон (AssistantParser). Дело объекта — задача, замечание, покупка, отметка — пишет NikaDesk с любого экрана.

@MainActor final class VoiceAssistantModel: ObservableObject {
    static let shared = VoiceAssistantModel()
    /// Модель уже создана: окно Ники не создаёт её на первом кадре приложения.
    private(set) static var isReady = false

    // MARK: Что видно

    /// Размер, микрофон, чем занята. Меняется только в `send`.
    @Published private(set) var stage = NikaStage()
    /// Подпись и кнопки — одни на плашку, панель и VoiceOver.
    @Published private(set) var line = NikaCall.Line(title: "")
    /// Делает действия (открывает, ставит, считает).
    @Published private(set) var working = false
    /// Последний ответ — правилами на телефоне: сервер недоступен.
    @Published private(set) var offline = false
    /// Согласия на ИИ нет: до конца разговора фразы не уходят с телефона, понятны простые просьбы.
    @Published private(set) var noConsent = false
    /// Вопрос «делаем?» словами — для переписки; на плашке он короче.
    @Published private(set) var question: String?
    /// Шаги отложенной просьбы с ценой — карточкой в переписке.
    @Published private(set) var plan: [AssistantPlanStep] = []
    /// Написанная или сказанная фраза, пока ответа ещё нет.
    @Published private(set) var transcript = ""
    /// Ответ по снимку приходит по словам: пока пишется — отдельно от сохранённого разговора.
    @Published private(set) var writing = ""
    /// Реплики, которые не уходят на сервер: разговор без согласия на ИИ.
    @Published private(set) var aside: [AssistantTurn] = []
    /// Последний замер «конец фразы → первый звук»; читается при открытии, не при запуске.
    @Published private(set) var latency: VoiceLatency?
    /// Несколько дел за одну просьбу — списком: у каждого своё «Отменить».
    @Published private(set) var made: [MadeDeed] = []
    /// Что Ника хочет запомнить — ждёт «да» (не больше трёх фактов).
    @Published private(set) var memoryOffer: [String] = []

    /// Нить текущего разговора: сохраняется в `conversations` — её можно продолжить, начать новую, удалить.
    @Published private(set) var history: [AssistantTurn] = [] { didSet { conversationChanged() } }
    /// Сохранённые разговоры, последние сверху; хранятся только на этом iPhone. Читаются с диска в фоне.
    @Published private(set) var conversations: [AssistantConversation] = []
    /// До чтения с диска «Удалить» и «Забыть всё» запоминаются и применяются потом.
    private var conversationsLoaded = false
    private var conversationsCleared = false
    private var conversationsDeleted: Set<UUID> = []
    /// Какой из них идёт сейчас (nil — новый, ещё без реплик).
    @Published private(set) var currentConversation: UUID?

    // MARK: Соседи

    private let bus = AssistantBus.shared
    private let ear = NikaEar.shared
    private var door: NikaDoor { .shared }
    private var store: AppStore? { HelperCenter.shared.store }
    /// Голос — при первом обращении.
    private lazy var voice: HumanVoice = {
        let voice = HumanVoice.shared
        voice.onFirstSound = { [weak self] in self?.firstSound() }
        return voice
    }()
    private var male: Bool { HumanVoice.voiceSetting == "male" }
    /// Время таблицы: часы процессора стоят, пока телефон спит.
    private var now: TimeInterval { Date().timeIntervalSinceReferenceDate }

    private var subscriptions: Set<AnyCancellable> = []
    private var observers: [NSObjectProtocol] = []
    private var ticker: Task<Void, Never>?
    /// Снимки экрана: образец без микрофона.
    private var sampleMode = false

    // MARK: Просьба

    /// Номер просьбы: всё, что пришло для прежней (ответ сервера, конец речи), не в счёт.
    private var turn = 0
    /// Просьба, которую человек договаривает после паузы: она придёт целиком, её обрывок разговору не нужен.
    private var continued = 0
    /// Последняя просьба к приложению — для «Продолжим?» и вопроса о кредитах.
    private struct Asked { var text: String; var typed: Bool }
    private var lastAsked: Asked?
    /// Что сделает «Повторить»: та же фраза или та же кнопка.
    private var retry: (() -> Void)?
    /// Последние слова Ники — «повтори».
    private var lastWords = ""
    /// Ника спросила: короткое «да» или «3» — ответ ей, а не шум.
    private var awaitingReply = false
    /// Её голос сейчас — ответ в разговоре, а не «Послушать» в настройках и не ролик.
    private var saying = 0
    /// «Секунду…» уже звучит — ответ дождётся конца короткой фразы.
    private var fillerSpeaking = false
    /// Где посмотреть сделанное: кнопка «Показать».
    private var lastPlace: AppPlace?
    /// Не хватило кредитов: какая просьба ждёт и сколько было на балансе.
    private struct Unpaid { var title: String; var balance: Int; var act: () -> Void }
    private var unpaid: Unpaid?
    /// Для журнала «Что делал ИИ»: исходная фраза и как её дали.
    private var journalSaid = ""
    private var journalSource: AIActionSource = .voice
    /// Замер задержки фразы: когда человек замолчал, когда фраза засчитана, когда пришёл ответ.
    private var pendingLatency: (spokeEnd: Date, detected: Date, reply: Date?)?
    private var lastStudioOutcome: AssistantOutcome?
    private var outcomeSerial = 0

    // Согласие на ИИ
    /// Почему понимаем только простое — уже сказали в этом разговоре: дальше коротко.
    private var noConsentExplained = false
    /// Когда отказали: несколько секунд после отказа окно не покажется (`AIConsent.quietAfterDecline`).
    private var consentRefusedAt: Date?
    /// Просьба, которую без согласия не поняли: после «Разрешить» Ника ответит на неё.
    private var consentPending: (phrase: String, source: AIActionSource)?

    /// Одно дело просьбы: действие из ответа сервера или шаг разбора на телефоне.
    private struct Work {
        var action: AssistantAction?
        var command: AssistantCommand?
        var deed: NikaDeed?
        /// Подпись шага, разобранного на телефоне.
        var title = ""
        /// Человек уже сказал «да».
        var agreed = false
    }

    /// Ждёт «да»: что сделать и что сказать после. К номеру просьбы не привязано: вопрос остаётся, пока говорят о другом.
    private struct Held {
        var works: [Work] = []
        /// Слова о сделанном — звучат только после «да».
        var reply: AssistantReply?
        /// Запрос этой фразы — для второго круга; nil — второго круга не будет.
        var request: AssistantRequest?
        var said = ""
        var source: AIActionSource = .voice
        var at = Date()
        /// Платный рендер по названной цене (0 — из пакета): студия не спросит второй раз.
        var renderCredits: Int?
        /// Вопрос с ценой: начинает только чистое «да» или кнопка.
        var paid = false
        /// Своё действие вместо дел: съёмка прогулки, голос, память, «Продолжим?».
        var act: (@MainActor () async -> Void)?
        /// «Что из этого?» — готовое дело на каждый ответ.
        var options: [NikaBook.Option] = []
        /// Что сказать на «нет».
        var declined: String?
        /// «Да» голосом опоздало: дальше только кнопкой.
        var buttonOnly = false
        /// Спросила сама («Запомнить это?»): после «нет» тишина, а не «Хорошо, ничего не меняю».
        var quiet = false
        var refused: (() -> Void)?
    }
    private var held: Held?
    /// Вопрос с фразой голоса и видом на плашке.
    private struct Question { var spoken: String; var state: NikaCall.State; var held: Held }

    /// Человек сказал «да» на рендер с ценой: при отправке в студию — согласие на 10 с (`AssistantBus.confirmPaid`).
    private var paidAgreed: Int?
    /// Голос отправил съёмку прогулки: её экран спросит цену у нас (`askPaid`), а не своим окном.
    private var voiceCineAt: Date?
    /// Вопрос без ответа дольше двух минут — снят (Siri сверяется с этим же сроком).
    static let heldLimit: TimeInterval = NikaStage.askSeconds

    /// Как вернуть одно действие: запись — строкой журнала «Что делал ИИ» — или шаг студии.
    private enum UndoStep {
        case data(AssistantDataUndo, entry: UUID?), deed(NikaUndo, entry: UUID?), studio
        /// Снимок, приложенный к замечанию.
        case photo(UUID)

        func with(entry: UUID?) -> UndoStep {
            switch self {
            case .data(let undo, _): return .data(undo, entry: entry)
            case .deed(let undo, _): return .deed(undo, entry: entry)
            case .studio, .photo: return self
            }
        }

        @MainActor func journal(project: UUID?) -> AIUndo? {
            switch self {
            case .data(let undo, _): return undo.journal
            case .deed(let undo, _): return NikaDesk.journal(undo, project: project)
            case .studio, .photo: return nil
            }
        }
    }
    /// Всё, что сделано по последней просьбе, по порядку: «отмени» возвращает её целиком. Живёт весь разговор.
    private var undoSteps: [UndoStep] = []
    /// Что вернётся: «20 000 ₽», «Позвонить плиточнику».
    private var undoName = ""
    /// Строка списка сделанного; как вернуть её одну — в `madeSteps`.
    struct MadeDeed: Identifiable {
        let id = UUID()
        let title: String
        var detail: String
        var undone = false
    }
    private var madeSteps: [UUID: UndoStep] = [:]

    /// Задачи разным людям одной просьбой: каждому своё сообщение. Одному человеку пишут из самой задачи.
    var madeLetters: [PersonLetter] {
        guard let store else { return [] }
        let ids = made.filter { !$0.undone }.flatMap { deed -> [UUID] in
            guard case .deed(let undo, _)? = madeSteps[deed.id] else { return [] }
            return undo.steps.compactMap { if case .task(let id) = $0 { return id } else { return nil } }
        }
        let letters = store.taskLetters(store.projectTasks.filter { ids.contains($0.id) })
        return letters.count > 1 ? letters : []
    }

    private init() {
        Self.isReady = true
        bus.studioDone.receive(on: DispatchQueue.main).sink { [weak self] outcome in
            MainActor.assumeIsolated {
                self?.lastStudioOutcome = outcome
                self?.outcomeSerial += 1
            }
        }.store(in: &subscriptions)
        ear.report = { [weak self] news in self?.heard(news) }
        // Разговоры — с диска в фоне, движок и голос — при первом разговоре.
        AssistantConversation.loadInBackground { [weak self] stored in self?.conversationsDidLoad(stored) }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.send(.away(.background)) }
        })
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.send(.back(.background))
                self?.pocketAsked = ""
                self?.askPocket()
            }
        })
        // Пополнили — та же просьба ждёт «Продолжим?».
        BillingCenter.shared.$me.receive(on: DispatchQueue.main).sink { [weak self] me in
            MainActor.assumeIsolated { self?.balanceChanged(me?.credits) }
        }.store(in: &subscriptions)
        for away in AssistantOverlay.shared.aways { send(.away(away)) }
        refreshLine()
        Task { [weak self] in
            // Приложение только запустилось: сначала экран, потом вопрос о трате с закрытого телефона.
            try? await Task.sleep(for: .seconds(2))
            self?.askPocket()
        }
    }

    // MARK: - Единственный вход

    /// Что случилось → таблица → действия по порядку. Больше размер, микрофон и речь не меняет никто.
    func send(_ event: NikaStage.Event) {
        guard !sampleMode else { return }
        let was = stage
        var next = stage
        let effects = next.on(event, at: now)
        if next != stage { stage = next }
        NikaDiary.shared.note(event, from: was, to: next, at: now) { self.door.here?.key ?? "—" }
        for effect in effects { run(effect) }
        stageChanged(from: was)
    }

    private func run(_ effect: NikaStage.Effect) {
        switch effect {
        case .shield: AssistantOverlay.shared.shieldOldPlace()
        case .startMic: startMic()
        case .listen: ear.listen(NikaEar.Hints(names: hintNames(), expectsReply: awaitingReply || held != nil))
        case .finishPhrase: ear.finish()
        case .stopMic: ear.stop()
        case .stopVoice, .dropRequest:
            turn += 1
            voice.stop()
        case .decline: dropHeld()
        case .newTalk: startFreshConversation()
        case .cue(let cue):
            if cue == .listen { Haptics.tap() } else if cue == .error { Haptics.warning() }
            voice.cue(cue)
        }
    }

    private func stageChanged(from was: NikaStage) {
        refreshLine()
        if bus.nika != stage.size { bus.nika = stage.size }
        let watching = stage.micOn && !ear.dozing && (stage.busy == .no || stage.busy == .hearing)
        NikaMotion.shared.setListening(watching)
        if was.size != stage.size {
            if stage.size == .orb { closed() } else if was.size == .orb { opened() }
            if stage.size == .pill, was.size == .panel || was.size == .chat { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
        }
        if case .opening? = stage.news?.state {
            // «Открываю…» показываем, только если экран едет дольше 0,6 с.
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(650))
                self?.refreshLine()
            }
        }
        keepAwake()
        tick()
    }

    private func refreshLine() {
        let next = stage.line(at: now, name: AssistantMemory.shared.name, male: male)
        guard next != line else { return }
        let title = line.title
        line = next
        // Микрофон выключен — перемены словами; включён — только звуками, иначе Ника услышит VoiceOver.
        guard UIAccessibility.isVoiceOverRunning, stage.size != .orb, !stage.hearing, next.title != title else { return }
        let words = next.text { $0.tr }
        UIAccessibility.post(notification: .announcement, argument: words.detail.isEmpty ? words.title : words.title + ". " + words.detail)
    }

    /// Раз в секунду, пока Ника не шар: сроки подписей, «Связь слабая», три минуты тишины.
    private func tick() {
        guard stage.size != .orb else {
            ticker?.cancel()
            ticker = nil
            return
        }
        guard ticker == nil else { return }
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                self.send(.tick)
                self.offerLater()
            }
        }
    }

    /// Экран не гаснет, пока она слушает, думает или говорит.
    private func keepAwake() { ScreenAwake.hold("nika", stage.keepsAwake) }

    /// Шар → разговор: прежние отказы забыты, частые фразы — заранее живым голосом.
    private func opened() {
        QAPerf.step("nika_open")
        leaveNoConsent()
        offline = false
        loadLatency()
        warmUpVoice()
        Task { await BillingCenter.shared.refresh() }
    }

    /// Закрыли: на экране — шар. О разговоре помним 15 минут; начатая запись доделается.
    private func closed() {
        awaitingReply = false
        paidAgreed = nil
        voiceCineAt = nil
        fillerSpeaking = false
        transcript = ""
        pendingLatency = nil
        writing = ""
        dropHeld()
    }

    // MARK: Кнопки и касания

    /// Шар на экране, тело плашки. Прежние имена остались: их зовут чужие экраны.
    func orbTapped() {
        Haptics.tap()
        send(.tapped)
    }
    func openSheet() { orbTapped() }

    /// «Говорить», «Спросить голосом», ссылка, виджет.
    func listen() {
        Haptics.selection()
        dropKeyboard()
        send(.talk)
    }

    func endConversation() { send(.close) }

    /// «Спросить Нику про …» (поиск): переписка, фраза уходит как написанная.
    func ask(_ text: String) {
        dropKeyboard()
        send(typed: text)
    }

    /// Написали: ответ — текстом, микрофон выключен.
    func send(typed text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !sampleMode else { return }
        if stage.size != .chat { send(.chat) }
        begin(String(clean.prefix(AssistantLimits.text)), typed: true)
    }

    /// Чужая клавиатура прячет Нику: позвали кнопкой рядом с полем — клавиатура уходит, Ника появляется.
    private func dropKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        if stage.away.contains(.keyboard) { send(.back(.keyboard)) }
    }

    /// Кнопка плашки, панели или переписки — одни и те же.
    func press(_ button: NikaCall.Button) {
        Haptics.tap()
        switch button {
        case .yes: answerTapped(yes: true)
        case .no: answerTapped(yes: false)
        case .pick(let index, _): pickTapped(index)
        case .undo, .undoAll: undoLast()
        case .show: showLast()
        case .topUp: topUp()
        case .turnOnAI: giveConsent()
        case .again: if let retry { retry() } else { send(.talk) }
        case .write, .read: send(.chat)
        case .allowMic: openSettings()
        }
    }

    func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    private func showLast() { if let lastPlace { go(lastPlace) } }

    private func topUp() { go(.credits) }

    /// Открыть по кнопке самой Ники: «Показать», «Пополнить», «Память».
    private func go(_ place: AppPlace) {
        guard stage.size != .orb, !sampleMode else { return }
        retry = { [weak self] in self?.go(place) }
        Task {
            switch await open(place) {
            case .made(let made): send(.did(.shown, made.outcome.title, detail: "", undo: false))
            case .failed(let why, let card): send(.message(card ?? .failed(Self.lowerFirst(why))))
            }
        }
    }

    /// Касание примера в панели — как сказанная фраза.
    func sayExample(_ phrase: String) {
        guard stage.size != .orb, !sampleMode else { return }
        Haptics.tap()
        begin(phrase, typed: false)
    }

    /// «Озвучить» под ответом в переписке; ещё раз — замолчать. Микрофон не включается. Ждёт ответа — его не обрываем.
    func readAloud(_ text: String) {
        guard !sampleMode, stage.busy != .thinking else { return }
        turn += 1
        let mine = turn
        if stage.busy == .speaking {
            voice.stop()
            replied(mine)
            return
        }
        Task {
            saying += 1
            await voice.read(text)
            saying -= 1
            replied(mine)
            // Попросили прочитать, а в ответ тишина — почему, и «Ещё раз».
            guard turn == mine, voice.unspoken else { return }
            retry = { [weak self] in self?.readAloud(text) }
            send(.message(.failed(voice.silentReason ?? "голос не ответил")))
        }
    }

    /// VoiceOver, двойное касание двумя пальцами: пауза и продолжить.
    func magicTap() {
        Haptics.tap()
        send(stage.size == .orb || stage.size == .chat ? .talk : .mic)
    }

    /// «Память» и «Позвать человека» — из переписки: она сворачивается, черновик цел.
    func openMemory() { go(.nikaSettings) }
    func openSupport() {
        guard stage.size != .orb, !sampleMode else { return }
        Task { if case .failed(let why, let card) = await execute(.support(operator: true)) { send(.message(card ?? .failed(Self.lowerFirst(why)))) } }
    }

    /// «Разговоры»: листом поверх приложения — продолжить, начать новый, удалить.
    func openConversations() {
        guard !sampleMode, let top = AssistantOverlay.shared.appTopController() else { return }
        send(.fold)
        let holder = PresentedSheetHolder()
        let sheet = UIHostingController(rootView: AssistantConversationsView { holder.controller?.dismiss(animated: true) }.tint(Theme.accent))
        holder.controller = sheet
        top.present(sheet, animated: true)
    }

    // MARK: - Слух

    /// Микрофон: сначала одно окно согласия на ИИ, потом вопросы iPhone. Закрыли, пока спрашивали, — не включаем.
    private func startMic() {
        AssistantClient.warmUp()
        ear.warmUp()
        guard AIConsent.shared.record == nil else {
            ear.start()
            return
        }
        Task {
            if await AIConsent.require(.voice) == false { refusedConsent() }
            guard stage.ear == .opening else { return }
            ear.start()
        }
    }

    private func heard(_ news: NikaEar.News) {
        switch news {
        case .on: send(.micOn)
        case .failed(let why): send(.micFailed(Self.refusal(why)))
        case .heard:
            // Ответ уже пришёл, и дело делается: слова человека — следующая просьба, а не продолжение этой.
            guard !working else { return }
            if stage.busy == .thinking { continued = turn }
            // Экран читаем, пока человек говорит: просьба этого уже не ждёт.
            if !noConsent, AIConsent.shared.isGranted { NikaEyes.shared.look() }
            send(.heard)
        case .phrase(let text, let ended):
            pendingLatency = (spokeEnd: min(ended, Date()), detected: Date(), reply: nil)
            begin(text, typed: false)
        case .unclear: send(.unclear)
        case .away(let why): send(.away(why))
        case .back(let why): send(.back(why))
        }
    }

    private static func refusal(_ why: NikaEar.Refusal) -> NikaCall.State {
        switch why {
        case .denied: return .micDenied
        case .busy: return .micBusy
        case .noNetwork: return .failed("нет интернета")
        case .unavailable: return .failed("распознавание молчит")
        }
    }

    /// Имена, которые распознаванию полезно знать: комнаты, объекты, места приложения (первые 50 — главные).
    private func hintNames() -> [String] {
        var out = bus.studioRooms.map(\.tr)
        if let store {
            out += store.floorPlans.prefix(20).map { $0.name.tr }
            out += store.listedObjects.prefix(10).map(\.displayName)
            out += store.projectTeam.prefix(10).map(\.name)
        }
        out += AppGuide.places.map { $0.ru.tr }
        return out
    }

    // MARK: - Фраза

    /// Новая фраза — сказанная или написанная.
    private func begin(_ text: String, typed: Bool, source: AIActionSource? = nil, consentRetry: Date? = nil) {
        send(.asked)
        turn += 1
        readsScreen = false
        caution = nil
        made = []
        transcript = text
        lastActivity = Date()
        retry = { [weak self] in self?.begin(text, typed: typed) }
        journalSaid = text
        journalSource = source ?? (typed ? .text : .voice)
        let mine = turn
        Task { await handle(text, typed: typed, consentRetry: consentRetry, turn: mine) }
    }
    private(set) var lastActivity = Date.distantPast

    /// Порядок один: ответ на вопрос → просьба к самой Нике → голос → «отмени» → шум → сервер или телефон.
    private func handle(_ text: String, typed: Bool, consentRetry: Date? = nil, turn mine: Int) async {
        if await answered(text, typed: typed, turn: mine) { return }
        if let wish = wish(text) {
            await obey(wish, turn: mine)
            return
        }
        if let wish = AssistantSpeech.voiceWish(text) {
            await askVoice(wish, said: text, turn: mine)
            return
        }
        if !undoSteps.isEmpty, AssistantSpeech.isUndo(text) {
            await undoSpoken(said: text, turn: mine)
            return
        }
        // «Посмотри на фото»: камера, а потом — вопрос с ценой на кнопке.
        if AssistantSpeech.wantsPhoto(text), !NikaEyes.shared.hasPicture {
            replied(mine)
            send(.chat)
            NikaPhotoPicker.shared.camera()
            return
        }
        // «Угу», «ну», обрывок в одну букву — не просьба: молча слушаем дальше и не тратим кредиты.
        if !typed, AssistantSpeech.isNoise(text, expectingReply: awaitingReply) {
            replied(mine)
            return
        }
        if noConsent, AIConsent.shared.isGranted { leaveNoConsent() }
        if noConsent {
            await handleAlone(text, turn: mine)
            return
        }
        lastAsked = Asked(text: text, typed: typed)
        offline = false
        var request = makeRequest(text, typed: typed)
        let talk = currentConversation, filler = startFiller(after: Self.fillerDelay, turn: mine)
        let sight = await NikaEyes.shared.sight(for: text, access: AssistantMemory.shared.access)
        guard turn == mine else { filler.cancel(); return }
        request.sight = sight.words
        request.picture = sight.picture
        do {
            let reply = try await askServer(request, consentRetry: consentRetry, turn: mine)
            filler.cancel()
            guard turn == mine else {
                // Закрыли или спросили другое: вопрос с ответом остаётся в своём разговоре. Дела не делаем — и не говорим, что сделали.
                if continued != mine, reply.addressed, reply.actions.isEmpty { keep(reply.say, to: text, in: talk) }
                return
            }
            ear.answered()
            pendingLatency?.reply = Date()
            await letFillerFinish(turn: mine)
            guard turn == mine else { return }
            // Говорили не с ней (между собой, по телефону, телевизор) — молчит и слушает дальше.
            if !reply.addressed, reply.actions.isEmpty {
                transcript = ""
                send(.notForMe)
                return
            }
            learn(reply, said: text)
            await carryOut(works(of: reply), reply: reply, said: text, request: request, turn: mine)
        } catch {
            filler.cancel()
            guard turn == mine else { return }
            ear.answered()
            await letFillerFinish(turn: mine)
            guard turn == mine else { return }
            await answerAlone(text, error: error, turn: mine)
        }
    }

    // MARK: Просьба к самой Нике

    private func wish(_ text: String) -> NikaWish? {
        let screen = AssistantScreens.shared.top?.title ?? HelperCenter.shared.screen
        let editing = bus.studioMode != nil || AssistantScreens.shared.top?.id == "plan"
        return NikaWish.parse(text, name: AssistantMemory.shared.name, screen: screen.tr, editing: editing,
                              compact: stage.size == .pill, asked: awaitingReply)
    }

    private func obey(_ wish: NikaWish, turn mine: Int) async {
        ear.answered()
        transcript = ""
        send(.wish(wish))
        switch wish {
        case .thanks:
            await say(Self.farewell(male))
            replied(mine)
        case .again:
            await say(lastWords)
            replied(mine)
        case .back: tell(door.back(), nowhere: "Вы в начале раздела")
        case .closeScreen(let name):
            guard let id = AppGuide.id(named: name) ?? AppGuide.id(named: HelperCenter.shared.screen), let place = AppGuide.destination(id) else {
                tell(door.back(), nowhere: "Уже закрыто")
                return
            }
            tell(door.close(place), nowhere: "Уже закрыто")
        case .fold, .close, .mute, .hush, .unfold: break
        }
    }

    private func tell(_ left: NikaDoor.Left, nowhere: String) {
        switch left {
        case .done: break
        case .busy: send(.message(.busy))
        case .nowhere: send(.did(.told, nowhere.tr, detail: "", undo: false))
        }
    }

    // MARK: Голос Ники: сменить — только после «да»

    private func askVoice(_ wish: AssistantSpeech.VoiceWish, said: String, turn mine: Int) async {
        ear.answered()
        let next: String
        switch wish {
        case .male: next = "male"
        case .female: next = "female"
        case .other: next = male ? "female" : "male"
        }
        guard next != HumanVoice.voiceSetting else {
            let words = (male ? "Я и так говорю мужским голосом." : "Я и так говорю женским голосом.").tr
            remember(user: said, assistant: words)
            await say(words)
            replied(mine)
            return
        }
        let words = (next == "male" ? "Говорить мужским голосом?" : "Говорить женским голосом?").tr
        let held = Held(said: said, act: { [weak self] in await self?.changeVoice(next) })
        await ask(Question(spoken: words, state: .confirm(words, yes: "Сменить"), held: held), noted: false, turn: mine)
    }

    private func changeVoice(_ next: String) async {
        HumanVoice.choose(next)
        warmUpVoice()
        refreshLine()
        let mine = turn
        let words = (next == "male" ? "Готово, теперь говорю мужским голосом." : "Готово, теперь говорю женским голосом.").tr
        appendAssistant(words)
        await say(words)
        replied(mine)
    }

    // MARK: Говорить

    /// Ответ целиком одним куском: вслух — в разговоре, текстом — в переписке и в перерыве.
    private func say(_ words: String) async {
        guard !words.isEmpty else { return }
        lastWords = words
        guard stage.aloud, stage.size != .orb else { return }
        saying += 1
        if offline { await voice.sayOffline(words) } else { await voice.say(words) }
        saying -= 1
    }

    /// И договорила, и доделала — один раз за просьбу. Перебили или закрыли — не шлём.
    private func replied(_ mine: Int, spoken: Bool = false) {
        guard turn == mine else { return }
        transcript = ""
        let silent = spoken && stage.aloud && voice.unspoken && held == nil && stage.news == nil
        send(.replied)
        if readsScreen {
            readsScreen = false
            door.readScreen()
        }
        if silent {
            send(.message(.silent(voice.silentReason ?? "голос не ответил")))
        }
    }

    /// Первый звук: «Говорю» — только когда и правда слышно. «Секунду…» — не ответ.
    private func firstSound() {
        guard saying > 0, !fillerSpeaking else { return }
        send(.sounded)
        guard let pending = pendingLatency else { return }
        pendingLatency = nil
        let at = Date()
        let measured = VoiceLatency(pause: pending.detected.timeIntervalSince(pending.spokeEnd),
                                    server: pending.reply.map { $0.timeIntervalSince(pending.detected) },
                                    voice: at.timeIntervalSince(pending.reply ?? pending.detected),
                                    total: at.timeIntervalSince(pending.spokeEnd), at: at, call: true)
        VoiceLatency.record(measured)
        latency = measured
    }

    /// Последний замер скорости — и для настроек, если их открыли до первого разговора.
    func loadLatency() {
        if latency == nil { latency = VoiceLatency.history.last }
    }

    /// Частые фразы — заранее живым голосом: звучат сразу и без связи.
    private func warmUpVoice() {
        voice.warmUp((Self.fillers + Self.farewells(male) + ["Готово."]).map(\.tr))
    }

    private static let fillers = ["Секунду…", "Так, сейчас посмотрю.", "Минутку."]
    /// Сервер обычно отвечает за 2–3 с: раньше заполнитель лишь отодвинул бы ответ.
    private static let fillerDelay = 3.0
    private static func farewells(_ male: Bool) -> [String] {
        ["Пожалуйста! Если что — я рядом.", "Хорошо. Я рядом, если понадоблюсь.", male ? "Всегда рад помочь!" : "Всегда рада помочь!"]
    }
    private static func farewell(_ male: Bool) -> String { (farewells(male).randomElement() ?? "Пожалуйста!").tr }

    /// Сервер думает дольше обычного — короткое «секунду», как сказал бы человек.
    private func startFiller(after delay: Double, turn mine: Int) -> Task<Void, Never> {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            // Окно согласия на экране — человек читает: не перебиваем.
            guard let self, !Task.isCancelled, self.turn == mine, self.stage.busy == .thinking, self.stage.aloud, AIConsent.shared.asking == nil else { return }
            self.fillerSpeaking = true
            await self.voice.fill((Self.fillers.randomElement() ?? "Секунду…").tr)
            self.fillerSpeaking = false
        }
    }

    /// Ответ пришёл, а «секунду» уже звучит — дать договорить, но не дольше 0,8 с.
    private func letFillerFinish(turn mine: Int) async {
        let deadline = Date().addingTimeInterval(0.8)
        while fillerSpeaking, voice.isSounding, turn == mine, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        fillerSpeaking = false
    }

    // MARK: - Ответ на вопрос Ники

    /// «Да» — делает, «нет» — ничего не трогает, «второе» — выбирает. Другая фраза — новая просьба: вопрос остаётся на месте.
    private func answered(_ text: String, typed: Bool, turn mine: Int) async -> Bool {
        guard let waiting = held else { return false }
        if !waiting.options.isEmpty {
            if AssistantConfirm.answer(text) == .no {
                await decline(said: text, aloud: true, turn: mine)
                return true
            }
            guard let option = NikaBook.pick(text, from: waiting.options) else { return false }
            note(user: text)
            await choose(option, turn: mine)
            return true
        }
        // Платное — только чистое «да»: «давай потом», «да, но дешевле» денег не тратят.
        switch AssistantConfirm.answer(text, strict: waiting.paid, about: question) {
        case .yes:
            // Спросили давно — «да» могло быть кому‑то ещё: дальше только кнопкой.
            guard typed || !waiting.buttonOnly && stage.hearsYes(at: now) else {
                held?.buttonOnly = true
                await say("Подтвердите кнопкой.".tr)
                replied(mine)
                return true
            }
            await confirm(said: text, turn: mine)
            return true
        case .no:
            await decline(said: text, aloud: true, turn: mine)
            return true
        case .other:
            guard !typed, AssistantSpeech.isNoise(text, expectingReply: false) else { return false }
            replied(mine)
            return true
        }
    }

    private func answerTapped(yes: Bool) {
        guard held != nil, !sampleMode else { return }
        // Вопрос мог ещё звучать: сначала таблица (она замолчит и сменит номер просьбы), потом — номер.
        send(.answered(yes))
        turn += 1
        voice.stop()
        let mine = turn, said = (yes ? "Да, сделать" : "Не надо").tr
        Task { if yes { await confirm(said: said, turn: mine) } else { await decline(said: said, aloud: false, turn: mine) } }
    }

    private func pickTapped(_ index: Int) {
        guard let options = held?.options, options.indices.contains(index), !sampleMode else { return }
        send(.answered(true))
        turn += 1
        voice.stop()
        let mine = turn
        note(user: options[index].title)
        Task { await choose(options[index], turn: mine) }
    }

    /// Выбрали, о какой вещи речь, — дальше обычным путём: перед деньгами всё равно спросит.
    private func choose(_ option: NikaBook.Option, turn mine: Int) async {
        guard let waiting = held else { return }
        ear.answered()
        dropHeld()
        send(.answered(true))
        journalSaid = waiting.said
        journalSource = waiting.source
        let works = [Work(deed: option.deed)] + waiting.works
        await carryOut(works, reply: nil, said: waiting.said, request: nil, noted: true, turn: mine)
    }

    /// «Да»: делаем отложенное. Слова помощника уже готовы — они о сделанном.
    private func confirm(said: String, turn mine: Int) async {
        guard let waiting = held else { return }
        ear.answered()
        dropHeld()
        send(.answered(true))
        note(user: said)
        // В журнал — исходная просьба, а не «да».
        journalSaid = waiting.said
        journalSource = waiting.source
        if let act = waiting.act {
            await act()
            // Своё действие без слов: просьба кончилась здесь.
            if turn == mine, stage.busy == .thinking { replied(mine) }
            return
        }
        paidAgreed = waiting.renderCredits
        defer { paidAgreed = nil }
        let works = waiting.works.map { work in
            var work = work
            work.agreed = true
            return work
        }
        await finish(works, reply: waiting.reply, said: waiting.said, request: waiting.request, noted: true, turn: mine)
    }

    /// «Нет»: ничего не трогаем. Кнопкой — молча, голосом — двумя словами.
    private func decline(said: String, aloud: Bool, turn mine: Int) async {
        guard let waiting = held else { return }
        ear.answered()
        dropHeld()
        waiting.refused?()
        send(.answered(false))
        let words = waiting.quiet ? "" : waiting.declined ?? "Хорошо, ничего не меняю.".tr
        remember(user: said, assistant: words)
        guard aloud, !words.isEmpty else {
            transcript = ""
            return
        }
        await say(words)
        replied(mine)
    }

    private func dropHeld() {
        held = nil
        question = nil
        plan = []
    }

    /// Спросить: вопрос голосом, на плашке и в переписке. `noted` — фраза человека уже в разговоре.
    private func ask(_ next: Question, noted: Bool, turn mine: Int) async {
        held = next.held
        question = next.spoken
        plan = planSteps(next.held)
        awaitingReply = true
        if noted { appendAssistant(next.spoken) } else { remember(user: next.held.said, assistant: next.spoken) }
        send(.question(next.state))
        guard held != nil else { return }
        await say(next.spoken)
        replied(mine)
    }

    // MARK: - Просьба целиком

    private func works(of reply: AssistantReply) -> [Work] {
        let context = context(), screens = AssistantScreens.shared
        return reply.actions.map { action in
            // Открытый экран умеет это сам («Закупка», смета, студия) — делает он: у него свой список и своя отмена.
            guard !screens.handles(action.name) else { return Work(action: action) }
            return Work(action: action, command: AssistantActionMapper.command(action, context: context), deed: AssistantActionMapper.deed(action, context: context))
        }
    }

    /// Что мешает сделать сразу: открыт занятый экран, нет ни одной комнаты, непонятно о чём речь, деньги и удаление.
    private enum Stop { case busy, room, deed(NikaDeed), risk }

    private func stop(_ work: Work) -> Stop? {
        let place = work.deed == nil ? work.command.flatMap { self.place(of: $0) } : nil
        // Пока думала, человек открыл выбор файла, «Поделиться» или камеру: закрыть их ради просьбы нельзя.
        let occupied = AppNavigator.shared.busy || stage.away.contains(.system) || stage.away.contains(.camera)
        if occupied, place != nil || opensSheet(work) { return .busy }
        if let place, door.needsRoom(place) { return .room }
        guard !work.agreed else { return nil }
        if let deed = work.deed { return asks(deed) ? .deed(deed) : nil }
        return Self.needsYes(risk(work)) ? .risk : nil
    }

    private func asks(_ deed: NikaDeed) -> Bool {
        guard let store else { return false }
        guard deed.writes else { return false }
        let ready = NikaDesk.ready(deed, store: store)
        if case .ask = ready { return true }
        return NikaDesk.risk(ready) != nil
    }

    private func risk(_ work: Work) -> AssistantRisk? {
        guard work.deed == nil else { return nil }
        if let action = work.action { return AssistantRisk.of(action, context: context()) }
        return work.command.flatMap { AssistantRisk.of($0) }
    }

    /// Безопасное — сразу; дошли до того, о чём надо спросить, — спрашиваем, остальное ждёт «да».
    private func carryOut(_ works: [Work], reply: AssistantReply?, said: String, request: AssistantRequest?, noted: Bool = false, turn mine: Int) async {
        guard let cut = works.firstIndex(where: { stop($0) != nil }) else {
            await finish(works, reply: reply, said: said, request: request, noted: noted, turn: mine)
            return
        }
        if cut > 0 {
            let done = await runAll(Array(works[..<cut]), turn: mine)
            guard turn == mine else { return }
            if let failure = done.failure {
                let left = done.left + works[cut...], source = journalSource
                retry = { [weak self] in self?.again(left, said: said, source: source) }
                await tellFailure(failure, said: said, noted: noted, turn: mine)
                return
            }
        }
        let rest = Array(works[cut...])
        // Пока делали первое, второе могло стать ясным: студия открылась, комната появилась.
        guard let why = stop(rest[0]) else {
            await carryOut(rest, reply: reply, said: said, request: request, noted: noted, turn: mine)
            return
        }
        let base = Held(works: rest, reply: reply, request: request, said: said, source: journalSource)
        // Сделанное раньше «Повторить» не трогает.
        retry = { [weak self] in self?.again(rest, said: said, source: base.source) }
        switch why {
        case .busy:
            let words = "Сначала закончите здесь".tr
            if noted { appendAssistant(words) } else { remember(user: said, assistant: words) }
            send(.message(.busy))
            await say(words)
            replied(mine)
        case .room: await ask(roomFirst(base), noted: noted, turn: mine)
        case .deed(let deed): await askDeed(deed, base, noted: noted, turn: mine)
        case .risk: await askRisk(base, noted: noted, turn: mine)
        }
    }

    /// «Повторить»: то, что не вышло, и всё за ним — без сервера. Платное снова спросит цену.
    private func again(_ works: [Work], said: String, source: AIActionSource, noted: Bool = true) {
        send(.asked)
        turn += 1
        made = []
        lastActivity = Date()
        journalSaid = said
        journalSource = source
        let mine = turn
        let next = works.map { work in
            var work = work
            if let risk = risk(work), risk.isPaid || risk == .task { work.agreed = false }
            return work
        }
        Task { await carryOut(next, reply: nil, said: said, request: nil, noted: noted, turn: mine) }
    }

    /// Ни одной комнаты, а просят её дизайн, 3D или прогулку: чужой пример вместо своей комнаты не показываем.
    private func roomFirst(_ base: Held) -> Question {
        var held = Held(said: base.said, source: base.source, act: { [weak self] in _ = await self?.open(.addRoom) })
        held.declined = "Хорошо.".tr
        let words = "Сначала нужна комната".tr
        return Question(spoken: words + ". " + "Добавить?".tr, state: .confirm(words, yes: "Добавить комнату"), held: held)
    }

    /// «Что из этого: Аванс или Первый этап?» · «Отметить оплату: Аванс, 40 000 ₽?»
    private func askDeed(_ deed: NikaDeed, _ base: Held, noted: Bool, turn mine: Int) async {
        guard let store else { return }
        var held = base
        let ready = NikaDesk.ready(deed, store: store)
        switch ready {
        case .ask(let words, let options):
            held.options = options
            held.works.removeFirst()
            await ask(Question(spoken: words, state: .choice(words, options.map(\.title)), held: held), noted: noted, turn: mine)
        case .go(let exact, let amount):
            held.works[0].deed = exact
            guard let risk = NikaDesk.risk(ready) else { return }
            let words = Self.question(for: [risk], store: store)
            let title = String(format: "Отметить %@?".tr, CalculationEngine.money(amount ?? 0))
            var name = ""
            if case .mark(let mark) = exact { name = (mark.name ?? "").tr }
            await ask(Question(spoken: words, state: .confirm(title, detail: name, yes: risk.yes), held: held), noted: noted, turn: mine)
        case .no(let why): await tellFailure(why, said: base.said, noted: noted, turn: mine)
        }
    }

    /// Удаление, стены, бюджет, траты, платный рендер.
    private func askRisk(_ base: Held, noted: Bool, turn mine: Int) async {
        var next = base
        let risks = base.works.compactMap { risk($0) }
        // На «делаем?» ответили своими словами, а сервер вернул ровно те же действия — это согласие. Платное — только «да».
        if let waiting = held, Date().timeIntervalSince(waiting.at) <= Self.heldLimit, !risks.contains(where: { $0.isPaid || $0 == .task }),
           AssistantRisk.same(waiting.works.compactMap { risk($0) }, risks) {
            dropHeld()
            send(.answered(true))
            next.works = next.works.map { work in var work = work; work.agreed = true; return work }
            await finish(next.works, reply: base.reply, said: base.said, request: base.request, noted: noted, turn: mine)
            return
        }
        switch await paidGate(risks) {
        case .stop(let words, let need):
            guard turn == mine else { return }
            if noted { appendAssistant(words) } else { remember(user: base.said, assistant: words) }
            if let need {
                let balance = BillingCenter.shared.me?.credits ?? 0
                unpaid = Unpaid(title: base.said, balance: balance) { [weak self] in self?.again(base.works, said: base.said, source: base.source) }
                send(.message(.credits(need: CreditsText.count(need), have: balance)))
            } else {
                send(.message(.failed("")))
            }
            await say(words)
            replied(mine)
        case .ask(let credits):
            guard turn == mine else { return }
            next.renderCredits = credits
            next.paid = credits != nil || risks.contains(.task)
            next.declined = Self.declinedWords(risks)
            let words = Self.question(for: risks, store: store, renderCredits: credits)
            await ask(Question(spoken: words, state: Self.card(risks, words: words, credits: credits, store: store), held: next), noted: noted, turn: mine)
        }
    }

    /// Вопрос на плашке: коротко, что случится, и слово на кнопке — о том же.
    private static func card(_ risks: [AssistantRisk], words: String, credits: Int?, store: AppStore?) -> NikaCall.State {
        if !risks.isEmpty, risks.allSatisfy({ $0 == .render }), let credits, credits > 0 {
            let price = CreditsText.count(credits)
            return .price("Рендер".tr + " · " + price, button: "Сделать".tr + " · " + price)
        }
        guard risks.count == 1, let risk = risks.first else { return .confirm(words, yes: "Сделать") }
        switch risk {
        case .spend(let value, let item):
            let article = item.map { store?.ledger.article(like: $0) ?? $0 } ?? PurchaseArticle.other
            let title = String(format: "Записать %@?".tr, CalculationEngine.money(value))
            return .confirm(title, detail: String(format: "статья «%@»".tr, article.tr), yes: risk.yes)
        case .deleteRoom: return .erase(words)
        case .render, .cineTour: return .confirm(words, yes: "Сделать")
        default: return .confirm(words, yes: risk.yes)
        }
    }

    /// Сделать и сказать: речь и дела идут вместе, итог — на плашке.
    private func finish(_ works: [Work], reply: AssistantReply?, said: String, request: AssistantRequest?, noted: Bool, turn mine: Int) async {
        guard let reply else {
            let done = await runAll(works, turn: mine)
            var words = "Готово.".tr
            if let failure = done.failure { words = Self.failed(failure) } else if let last = done.said { words = last }
            if let warning = caution { words += " " + warning }
            caution = nil
            // Закрыли посередине: начатое доделано, итог остаётся в разговоре.
            if noted { appendAssistant(words) } else { remember(user: said, assistant: words) }
            guard turn == mine else { return }
            if done.failure != nil { Haptics.warning() } else { Haptics.success() }
            await say(words)
            replied(mine, spoken: true)
            return
        }
        // Вопрос Ники — ответ ждём уже с первого слова: «да» или «3» поверх вопроса — ответ, а не шум.
        let expects = AssistantSpeech.expectsReply(reply), words = reply.say
        awaitingReply = expects
        if noted { appendAssistant(words) } else { remember(user: said, assistant: words) }
        // Только ответила — число на виду: «412 000 ₽».
        if works.isEmpty, let figure = NikaCall.figure(words, tr: { $0.tr }) {
            send(.did(.told, figure.title, detail: figure.detail, undo: false))
        }
        let speech = Task { await self.say(words) }
        let done = await runAll(works, turn: mine)
        await speech.value
        guard turn == mine else { return }
        // «Узнать» (что стоит в комнате) или неудача — второй круг: Ника говорит итог своими словами.
        let queried = request.map { request in works.contains { work in work.action.map { AssistantToolCatalog.isQuery($0.name, in: request.tools) } ?? false } } ?? false
        if let request, reply.reportsResults, !done.results.isEmpty, queried || done.failure != nil {
            await report(done.results, spoken: words, said: said, request: request, turn: mine)
            return
        }
        if let failure = done.failure {
            let failed = Self.failed(failure)
            appendAssistant(failed)
            await say(failed)
        } else if words.isEmpty {
            guard !works.isEmpty else {
                send(.unclear)
                return
            }
            await say(done.said ?? "Готово.".tr)
        }
        if let warning = caution {
            caution = nil
            appendAssistant(warning)
            await say(warning)
        }
        replied(mine, spoken: true)
    }

    private static func failed(_ why: String) -> String { String(format: "Не получилось: %@.".tr, lowerFirst(why)) }

    private func tellFailure(_ why: String, said: String, noted: Bool, turn mine: Int) async {
        let words = Self.failed(why)
        if noted { appendAssistant(words) } else { remember(user: said, assistant: words) }
        send(.message(.failed(Self.lowerFirst(why))))
        Haptics.warning()
        await say(words)
        replied(mine)
    }

    // MARK: Дела по порядку

    /// Что вышло. `did` nil — на экране ничего не поменялось (вопрос к данным, вид): плашку не трогаем.
    private struct Made {
        var outcome: AssistantOutcome
        var did: NikaStage.Did?
        var undo: UndoStep?
        var place: AppPlace?
        /// Что вернётся по «Отменить».
        var name = ""
    }
    private enum ActionResult {
        case made(Made)
        /// Почему не вышло; `card` — своя плашка («Сначала закончите здесь»), nil — «Не получилось» и причина.
        case failed(String, card: NikaCall.State? = nil)
    }

    private struct Done {
        var results: [AssistantResult] = []
        var failure: String?
        /// Итог словами — для просьбы, которую разобрал телефон.
        var said: String?
        /// Что осталось после неудачи: она сама и всё за ней.
        var left: [Work] = []
    }

    /// Слова о трате, которую сейчас записываем: «отдал Артёму 20 тысяч за плитку».
    private var spendSaid = ""

    /// Дела по порядку до первой неудачи. Закрыли или заговорили о другом: записи доделываем, экраны больше не открываем.
    private func runAll(_ works: [Work], turn mine: Int) async -> Done {
        var out = Done()
        guard !works.isEmpty else { return out }
        working = true
        var steps: [UndoStep] = [], list: [MadeDeed] = [], back: [UUID: UndoStep] = [:]
        // Фраза и способ — этой просьбы: пока идут долгие шаги, человек может сказать следующее.
        let said = journalSaid, source = journalSource
        // Кому и за что заплатили — из слов просьбы; трат в ней несколько — чьё имя к какой, не гадаем.
        let spends = works.filter { if case .spend? = $0.command { return true } else { return false } }
        spendSaid = spends.count == 1 ? SpendPhrase.clause(said) : ""
        for (index, work) in works.enumerated() {
            if turn != mine, work.deed == nil, work.command.flatMap({ place(of: $0) }) != nil || opensSheet(work) { break }
            // Имя для журнала — до действия: экран может закрыться (план сохранён).
            let tool = journalName(work)
            let result = await run(work)
            let entry = tool.flatMap { journal($0, result, said: said, source: source, title: work.title.tr) }
            let name = work.action?.name ?? ""
            switch result {
            case .made(let made):
                if let undo = made.undo {
                    steps.append(undo.with(entry: entry))
                    let deed = MadeDeed(title: made.outcome.title, detail: made.outcome.detail ?? "")
                    list.append(deed)
                    back[deed.id] = undo.with(entry: entry)
                    undoSteps = steps
                    undoName = steps.count == 1 ? made.name : ""
                }
                if made.place != nil { lastPlace = made.place }
                let title = made.outcome.title, detail = made.outcome.detail ?? ""
                if let did = made.did {
                    let text = NikaCall.split(title)
                    send(.did(did, text.title, detail: text.detail.isEmpty ? detail : text.detail, undo: !steps.isEmpty, show: made.place != nil))
                }
                if !title.isEmpty { out.said = title.last?.isPunctuation == true ? title : title + "." }
                let whole = [title, detail].filter { !$0.isEmpty }.joined(separator: ". ")
                out.results.append(AssistantResult(name: name, ok: true, text: whole))
            case .failed(let why, let card):
                out.results.append(AssistantResult(name: name, ok: false, text: why))
                out.failure = why
                let left = Array(works[index...])
                out.left = left
                guard turn == mine else { break }
                retry = { [weak self] in self?.again(left, said: said, source: source) }
                send(.message(card ?? .failed(Self.lowerFirst(why))))
            }
            if out.failure != nil { break }
        }
        working = false
        self.made = list.count > 1 ? list : []
        madeSteps = back
        if list.count > 1, out.failure == nil, turn == mine {
            send(.did(.many, String(format: "Сделано дел: %lld".tr, list.count), detail: "каждое можно отменить".tr, undo: true))
        }
        return out
    }

    private func run(_ work: Work) async -> ActionResult {
        if let deed = work.deed {
            if case .photo(let query) = deed { return await findPhoto(query) }
            // Открытая студия держит комнату у себя: отделку меняет она, и отменяет тоже она.
            if case .like(let from, let room, let surfaces) = deed, bus.studioMode != nil { return await likeInStudio(from, room: room, surfaces: surfaces) }
            return perform(deed)
        }
        let risk = risk(work)
        if risk?.isPaid == true {
            if let blocked = paidWithoutProject { return .failed(blocked) }
            if let blocked = await paidBlocked() { return .failed(blocked) }
        }
        armPaid(risk)
        let screens = AssistantScreens.shared
        if let action = work.action, screens.handles(action.name) { return await run(action, on: screens) }
        guard let command = work.command else { return .failed("Это я пока не умею".tr) }
        return await execute(command)
    }

    /// Действие открытого экрана: студия возвращает своим «назад», остальные — снимком «до».
    private func run(_ action: AssistantAction, on screens: AssistantScreens) async -> ActionResult {
        let studio = screens.top?.id == "studio", tools = screens.top?.tools ?? []
        let edits = !studio && !AITaskDesk.shared.handles(action.name) && AssistantJournal.recordsScreenAction(action.name, tools: tools)
        let before = edits ? AssistantScreenSnapshot.take(screens.top, store: store) : nil
        let task = AITaskDesk.shared.handles(action.name)
        guard let result = await screens.perform(action) else { return .failed("Это на этом экране не получилось".tr) }
        guard result.ok else { return .failed(result.title) }
        if task { return .made(Made(outcome: result, did: .shown)) }
        let quiet = AssistantToolCatalog.isQuery(action.name, in: tools)
        if studio { return .made(Made(outcome: result, did: quiet ? nil : .shown, undo: result.undoable ? .studio : nil, name: result.title)) }
        if let before, let undo = before.finish(store: store) {
            return .made(Made(outcome: result, did: .shown, undo: .data(.snapshot(project: store?.activeProjectID, id: undo), entry: nil), name: NikaCall.split(result.title).title))
        }
        return .made(Made(outcome: result, did: quiet ? nil : .shown))
    }

    // MARK: Дело объекта — с любого экрана

    private func perform(_ deed: NikaDeed) -> ActionResult {
        guard let store else { return .failed("Не получилось сохранить".tr) }
        if case .reach(let reach) = deed { return self.reach(reach) }
        if case .recall(let query) = deed {
            guard let found = NikaDesk.recall(query, store: store) else { return .failed("В записях об этом ничего нет".tr) }
            return .made(Made(outcome: AssistantOutcome(title: found, detail: nil, ok: true, undoable: false)))
        }
        switch NikaDesk.ready(deed, store: store) {
        case .no(let why): return .failed(why)
        // Спросить надо было раньше (`stop`): сюда доходит только ясное дело.
        case .ask(let words, _): return .failed(words)
        case .go(let exact, _):
            guard let done = NikaDesk.perform(exact, store: store) else { return .failed("Это уже поменяли".tr) }
            let place = done.room.map { AppPlace.room($0, .design) } ?? done.place.flatMap { AppGuide.destination($0) }
            let name = NikaCall.split(done.title).detail
            let outcome = AssistantOutcome(title: done.title, detail: done.detail, ok: true, undoable: true)
            return .made(Made(outcome: outcome, did: .saved, undo: .deed(done.undo, entry: nil), place: place, name: name.isEmpty ? done.title : name))
        }
    }

    /// «Покажи трубы в гостиной до штукатурки»: «Фото и файлы» сразу с найденным.
    private func findPhoto(_ query: String) async -> ActionResult {
        PhotoSearchDesk.shared.ask(query)
        let result = await open(.files, opening: "Ищу фото".tr, opened: "Вот что нашлось".tr)
        if case .failed = result { PhotoSearchDesk.shared.wanted = nil }
        return result
    }

    /// То же «как в спальне» в открытой студии — её же командой отделки: шаг ложится в её «назад».
    private func likeInStudio(_ from: String, room: String?, surfaces: [AssistantSurface]) async -> ActionResult {
        guard let store, !bus.studioIsDemo, let index = AssistantNames.best(from, in: store.floorPlans.map { $0.name.tr }).first else { return .failed(String(format: "Нет комнаты «%@»".tr, from)) }
        let sample = store.floorPlans[index], look = sample.chosenProposal.map { FinishLook($0) }
        guard let look, !look.isEmpty else { return .failed(String(format: "В комнате «%@» отделка ещё не выбрана".tr, sample.name.tr)) }
        let all: [(AssistantSurface, DesignFinish)] = [(.walls, look.walls), (.floor, look.floor), (.ceiling, look.ceiling)]
        var last: AssistantOutcome?
        for (surface, finish) in all where surfaces.isEmpty || surfaces.contains(surface) {
            let words = finish.material.isEmpty ? finish.color : finish.material
            guard !words.isEmpty, let done = await sendStudio(.finish(surface: surface, query: words, room: room)) else { continue }
            if done.ok || last == nil { last = done }
        }
        guard let last else { return .failed("Студия не ответила".tr) }
        guard last.ok else { return .failed(last.title) }
        return .made(Made(outcome: last, did: .shown, undo: last.undoable ? .studio : nil, name: last.title))
    }

    /// Позвонить и написать: карточка человека. Набирает и отправляет он сам.
    private func reach(_ reach: NikaReach) -> ActionResult {
        guard let store else { return .failed("Не получилось открыть раздел".tr) }
        let who = reach.name.map(NikaPeople.title) ?? VoiceContactMatcher.whoText(role: reach.role, trade: reach.trade)
        let people = NikaDesk.people(reach, store: store)
        // Карточка — листом: Ника сначала маленькая, иначе легла бы на него.
        send(.opening("Открываю…".tr))
        guard bus.contact(reach) else { return .failed("Не получилось открыть раздел".tr) }
        AssistantOverlay.shared.look()
        let lost = male ? "Не нашёл: %@" : "Не нашла: %@"
        let title = people.isEmpty ? String(format: lost.tr, who) : String(format: "Вот: %@".tr, people.count == 1 ? people[0].name : who)
        return .made(Made(outcome: AssistantOutcome(title: title, detail: nil, ok: true, undoable: false), did: .shown))
    }

    // MARK: Открыть

    /// Место команды; nil — экрана она не меняет или открывает его внутри студии.
    private func place(of command: AssistantCommand) -> AppPlace? {
        switch command {
        case .openTab(let tab): return AppGuide.destination(AppGuide.tabID(tab))
        case .openFeature(let id): return AppGuide.id(named: id).flatMap { AppGuide.destination($0) }
        case .openRoom: return .allRooms
        case .openStudio, .studio: return bus.studioMode == nil ? .studio : nil
        case .openDemo: return bus.studioMode != nil && bus.studioIsDemo ? nil : .example
        case .scan(let kind):
            switch kind {
            case .house: return .houseOutside
            case .ar: return .ruler
            case .photo: return .item3D
            default: return .scanRoom
            }
        case .help(let topic): return topic?.isEmpty ?? true ? .help : nil
        case .support: return .support
        case .stores(let query): return query?.isEmpty ?? true ? .stores : nil
        case .tour: return .tab(.home)
        case .point(let id): return AppGuide.destination(id)
        default: return nil
        }
    }

    /// Свой лист поверх открытого экрана: калькулятор с числами, человек, магазины по запросу.
    private func opensSheet(_ work: Work) -> Bool {
        if case .reach? = work.deed { return true }
        if case .photo? = work.deed { return true }
        guard work.deed == nil else { return false }
        switch work.command {
        case .calculator, .contact, .stores: return true
        default: return false
        }
    }

    /// Открыть: сначала Ника маленькая, потом экран. Закрыли её, пока думала, — просьбы больше нет.
    @discardableResult private func open(_ place: AppPlace, opening: String? = nil, opened: String? = nil) async -> ActionResult {
        guard stage.size != .orb else { return .failed("") }
        let name = AppGuide.places.first { AppGuide.destination($0.id)?.key == place.key }?.ru
        let going = opening ?? name.map { AppGuide.opening($0) { $0.tr } } ?? "Открываю…".tr
        let done = opened ?? name.map { AppGuide.opened($0, male: male) { $0.tr } } ?? "Готово".tr
        // Съёмка дома выключена на сервере: снять его сейчас нельзя — говорим сразу, а не ведём к кнопке, которая откажет.
        if place == .houseOutside, let house = AppCatalog.function(place), house.isOff {
            return .failed("«" + house.title.tr + "»: " + "временно не работает".tr)
        }
        send(.opening(going))
        let result = await door.open(place)
        // Экран сменился: место шара, плашки и закреплённых кнопок — сразу, а не со следующим опросом.
        AssistantOverlay.shared.look()
        switch result {
        case .shown:
            readsScreen = true
            caution = Self.warns(place, said: journalSaid)
            return .made(Made(outcome: AssistantOutcome(title: done, detail: nil, ok: true, undoable: false), did: .shown))
        case .busy: return .failed("Сначала закончите здесь".tr, card: .busy)
        case .needsCamera: return .failed("Нужен доступ к камере".tr)
        case .failed: return .failed("Экран не открылся".tr)
        }
    }
    /// Договорила «Открыла…» — VoiceOver читает новый экран с заголовка.
    private var readsScreen = false
    /// Спросили, где нельзя сверлить: после ответа — обязательно про детектор, чьими бы словами ни был ответ.
    private var caution: String?

    private static func warns(_ place: AppPlace, said: String) -> String? {
        guard place.key == AppPlace.networks.key else { return nil }
        let words = said.lowercased()
        let drills = ["сверл", "штроб", "drill", "taladr", "钻"].contains { words.contains($0) }
        return drills ? "Это расчёт, а не снимок стены. Перед сверлением проверьте детектором.".tr : nil
    }

    private func execute(_ command: AssistantCommand) async -> ActionResult {
        let done = AppGuide.opened(command, male: male) { $0.tr }
        switch command {
        case .openTab, .openFeature, .scan, .openDemo, .help(nil):
            guard let place = place(of: command) else {
                if case .openDemo = command { return .made(Made(outcome: AssistantOutcome(title: done ?? "", detail: nil, ok: true, undoable: false), did: .shown)) }
                return .failed("Такой функции пока нет".tr)
            }
            if place == .nika {
                send(.wish(.unfold))
                return .made(Made(outcome: AssistantOutcome(title: "", detail: nil, ok: true, undoable: false)))
            }
            return await open(place, opened: done)
        case .openRoom(let name, let part):
            guard let store else { return .failed("Не получилось открыть раздел".tr) }
            let found = AppGuide.roomPlace(name, part: part, in: store)
            guard let place = found.place else { return .failed(found.trouble ?? "Не получилось открыть раздел".tr) }
            let title = AssistantVocabulary.roomTitle(name) ?? name
            return await open(place, opening: "Открываю: %@".tr.replacingOccurrences(of: "%@", with: title), opened: done)
        case .openStudio(let project, let mode): return await openStudio(project, mode: mode)
        case .studio(let studioCommand):
            if bus.studioMode == nil {
                let opened = await openStudio(nil, mode: nil)
                if case .failed = opened { return opened }
            }
            guard let result = await sendStudio(studioCommand) else { return .failed("Студия не ответила".tr) }
            guard result.ok else { return .failed(result.title) }
            return .made(Made(outcome: result, did: .shown, undo: result.undoable ? .studio : nil, name: result.title))
        case .calculator(let kind, let values):
            guard let calc = CalculationKind(rawValue: kind) else { return .failed("Такого калькулятора нет".tr) }
            let named = values.mapValues(Self.number)
            // Он уже открыт: меняем размер в нём, остальные остаются — и сразу новый ответ.
            if CalculatorView.open == calc, !values.isEmpty, let outcome = await recount(calc, values) {
                return .made(Made(outcome: outcome, did: .shown))
            }
            let answer = CalculatorVoice.answer(calc, named: named)
            send(.opening(AppGuide.opening("Калькуляторы") { $0.tr }))
            bus.presentCalculator(calc, values: CalculatorVoice.inputs(calc, named))
            return .made(Made(outcome: AssistantOutcome(title: answer ?? done ?? "", detail: nil, ok: true, undoable: false), did: .shown))
        case .contact(let role, let trade, let message):
            return reach(NikaReach(name: nil, role: role, trade: trade, message: message, text: nil))
        case .stores:
            if let place = place(of: command) { return await open(place, opened: done) }
            guard bus.perform(command) else { return .failed("Не получилось открыть раздел".tr) }
            return .made(Made(outcome: AssistantOutcome(title: done ?? "", detail: nil, ok: true, undoable: false), did: done == nil ? nil : .shown))
        case .budget(let value): return apply(.budget(value))
        case .spend(let value, let item): return apply(.spend(value, item: item.map { store?.ledger.article(like: $0) ?? $0 } ?? PurchaseArticle.other))
        case .task(let text): return perform(.task(text, when: nil, who: nil))
        case .note(let text): return apply(.note(text))
        case .objectKind(let kind, let floor): return apply(.kind(ProjectKind(rawValue: kind) ?? .house, floor: floor))
        case .help, .ask: return .failed("Без связи с сервером на вопросы не отвечу".tr)
        case .support(let toOperator):
            let opened = await open(.support, opened: done)
            if toOperator, case .made = opened { SupportCenter.shared.callOperator() }
            return opened
        case .tour:
            guard await AppNavigator.shared.closeWindows() else { return .failed("Сначала закончите здесь".tr, card: .busy) }
            HelperCenter.shared.startTour()
            return .made(Made(outcome: AssistantOutcome(title: "", detail: nil, ok: true, undoable: false)))
        case .point(let id):
            guard let place = AppGuide.destination(id) else { return .failed("Такой функции пока нет".tr) }
            guard await FingerCenter.shared.start(place) else {
                return AppNavigator.shared.busy ? .failed("Сначала закончите здесь".tr, card: .busy) : await open(place, opened: done)
            }
            send(.wish(.fold))
            return .made(Made(outcome: AssistantOutcome(title: "", detail: nil, ok: true, undoable: false)))
        case .cancel:
            // Сервер понял просьбу свернуться или замолчать: о ней самой, экран не меняем.
            send(.wish(.fold))
            return .made(Made(outcome: AssistantOutcome(title: "", detail: nil, ok: true, undoable: false)))
        }
    }

    /// Студия на названной комнате или на последней; открыта — перейти к комнате и виду, а не закрывать.
    private func openStudio(_ project: String?, mode: AssistantStudioMode?) async -> ActionResult {
        let name = project?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let shown = Made(outcome: AssistantOutcome(title: "Вот студия".tr, detail: nil, ok: true, undoable: false), did: .shown)
        if bus.studioMode != nil, name.isEmpty || AssistantScreenText.match(name, in: bus.studioRooms) != nil {
            if let mode { _ = await sendStudio(.mode(mode)) }
            return .made(shown)
        }
        var room: UUID?
        if !name.isEmpty, let store {
            if let found = matchingPlan(name) {
                room = found
            } else if AssistantScreenText.match(name, in: [store.projectDisplayName]) == nil {
                // Не комната и не открытый объект — может быть, другой: «открой проект Дача».
                let others = store.listedObjects.filter { $0.id != store.activeProjectID }
                guard let index = AssistantScreenText.match(name, in: others.map(\.displayName)) else { return .failed(String(format: "Комнаты или объекта «%@» нет".tr, name)) }
                store.selectProject(others[index].id)
                guard !store.floorPlans.isEmpty else { return .failed("В этом объекте пока нет комнат".tr) }
            }
        }
        let place = room.map { AppPlace.studioRoom($0) } ?? .studio
        let result = await open(place, opening: "Открываю студию".tr, opened: "Вот студия".tr)
        if case .made = result, let mode { _ = await sendStudio(.mode(mode)) }
        return result
    }

    private func matchingPlan(_ name: String) -> UUID? {
        guard let plans = store?.floorPlans, !plans.isEmpty else { return nil }
        // Комната или квартира целиком, в любом падеже: «открой спальню», «открой дачу».
        if let index = AssistantScreenText.match(name, in: plans.map { $0.name.tr }) { return plans[index].id }
        return AssistantScreenText.match(name, in: plans.map { $0.apartmentName ?? "" }).map { plans[$0].id }
    }

    private func sendStudio(_ command: StudioCommand) async -> AssistantOutcome? {
        let serial = outcomeSerial
        bus.studio.send(command)
        let answered = await waitUntil(seconds: 6, { self.outcomeSerial != serial })
        return answered ? lastStudioOutcome : nil
    }

    private func waitUntil(seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            if Date() > deadline { return false }
            try? await Task.sleep(for: .milliseconds(120))
        }
        return true
    }

    /// Трата, бюджет, запись в дневник, тип объекта.
    private func apply(_ action: VoiceAction) -> ActionResult {
        guard let store else { return .failed("Не получилось сохранить".tr) }
        var undo: AssistantDataUndo?, paid: String?
        // «Отдал Артёму 20 тысяч»: кому и за что — в самой фразе.
        if case .spend(let value, let item) = action {
            (undo, paid) = store.addVoiceSpend(value, article: item, phrase: spendSaid)
        } else {
            undo = AssistantDataUndo.apply(action, store: store)
        }
        var title = action.title.tr, detail: String?, name = NikaCall.split(title).detail, place: AppPlace?
        switch action {
        case .spend(let value, let item):
            name = CalculationEngine.money(value)
            title = String(format: (male ? "Записал %@" : "Записала %@").tr, name)
            detail = paid ?? item.tr
            place = .spending
        case .budget: place = .tab(.money)
        case .note: place = .diary
        case .task: place = .tasks
        case .kind: place = nil
        }
        let outcome = AssistantOutcome(title: title, detail: detail, ok: true, undoable: undo != nil)
        return .made(Made(outcome: outcome, did: .saved, undo: undo.map { .data($0, entry: nil) }, place: place, name: name.isEmpty ? title : name))
    }

    // MARK: - Второй круг: что вышло — своими словами

    /// «В спальне кровать, шкаф и комод», «Ковра там нет — может, в гостиной?». Новых кругов из него не бывает.
    private func report(_ results: [AssistantResult], spoken: String, said: String, request: AssistantRequest, turn mine: Int) async {
        var next = request
        next.capabilities = AssistantSpeech.capabilities.filter { $0 != "ignore" }
        next.results = AssistantLimits.results(results)
        next.spoken = spoken
        // Картинку она уже видела в первом круге.
        next.picture = nil
        // Одна фраза — одно списание: сервер узнаёт второй круг по ключу первого; у него самого свой ключ (для повтора).
        next.parentKey = request.requestKey
        next.requestKey = UUID().uuidString
        let filler = startFiller(after: spoken.isEmpty ? 0.6 : Self.fillerDelay, turn: mine)
        do {
            let reply = try await AssistantClient.ask(next)
            filler.cancel()
            await letFillerFinish(turn: mine)
            guard turn == mine else { return }
            learn(reply, said: said)
            await carryOut(works(of: reply), reply: reply, said: said, request: nil, noted: true, turn: mine)
        } catch {
            filler.cancel()
            await letFillerFinish(turn: mine)
            guard turn == mine else { return }
            // Второй круг не удался — итог по делу: что не вышло или что узнали.
            let failure = results.first { !$0.ok }
            let known = AssistantLimits.clip(results.map(\.text).filter { !$0.isEmpty }.joined(separator: ". "), 400)
            let words = failure.map { Self.failed($0.text) } ?? known
            appendAssistant(words)
            await say(words)
            replied(mine, spoken: true)
        }
    }

    // MARK: - Без сервера: правила на телефоне

    /// Сервер не ответил, отказал или не дали согласия: простые просьбы — сами, иначе — честно, почему.
    private func answerAlone(_ text: String, error: Error, turn mine: Int) async {
        if let need = error as? NikaPayNeeded {
            await askCredit(need, said: text, turn: mine)
            return
        }
        if error is AIConsentDeclined {
            refusedConsent()
            await handleAlone(text, turn: mine)
            return
        }
        let refusal = Self.refusal(error)
        offline = refusal == nil && (!AppNetwork.shared.online || Self.lostConnection(error))
        let works = deviceWorks(text)
        guard works.isEmpty else {
            await carryOut(works, reply: nil, said: text, request: nil, turn: mine)
            return
        }
        if AssistantParser.spendWithoutAmount(text) {
            await askAmount(said: text, turn: mine)
            return
        }
        let words: String, card: NikaCall.State
        if let refusal {
            let credits = refusal.status == 402 && !refusal.message.lowercased().contains("приостановлен")
            let balance = BillingCenter.shared.me?.credits ?? 0
            if credits {
                unpaid = lastAsked.map(waiting)
                words = "Кредиты на балансе закончились, а без них я понимаю только простые просьбы — например, «открой смету».".tr
                card = .credits(need: nil, have: balance)
            } else {
                words = refusal.message + " " + "Простые просьбы — например, «открой смету» — понимаю и так.".tr
                card = .failed("лимит на сегодня")
            }
        } else if offline {
            words = "Нет связи с сервером, поэтому сейчас я понимаю только простые просьбы. Например: «открой смету» или «покажи в 3D».".tr
            card = .offline
        } else {
            words = "Сервер не ответил. Повторите через минуту — простые просьбы понимаю и так.".tr
            card = .failed("сервер не ответил")
        }
        remember(user: text, assistant: words)
        send(.message(card))
        await say(words)
        replied(mine)
    }

    /// Разговор без согласия на ИИ: фраза не уходит с телефона.
    private func handleAlone(_ text: String, turn mine: Int) async {
        ear.answered()
        let works = deviceWorks(text)
        // «Даю согласие» — окно: «Разрешить» человек нажимает сам. «Я согласен, посчитай смету» — кроме согласия есть просьба.
        if works.isEmpty, AssistantSpeech.asksForConsent(text) {
            if !AssistantSpeech.isOnlyConsent(text) { consentPending = (text, journalSource) }
            await offerConsent(turn: mine)
            return
        }
        lastAsked = Asked(text: text, typed: stage.typing)
        guard works.isEmpty else {
            await carryOut(works, reply: nil, said: text, request: nil, turn: mine)
            return
        }
        if AssistantParser.spendWithoutAmount(text) {
            await askAmount(said: text, turn: mine)
            return
        }
        consentPending = (text, journalSource)
        let short = "Без согласия на ИИ понимаю только простые просьбы — например, «открой смету».".tr
        let words = noConsentExplained ? short : short + " " + "Передумаете — нажмите «Включить».".tr
        noConsentExplained = true
        remember(user: text, assistant: words)
        send(.message(.aiOff))
        await say(words)
        replied(mine)
    }

    /// «Купил 20 мешков цемента» — количество не сумма: спросить, сколько заплатили, и сразу слушать ответ.
    private func askAmount(said: String, turn mine: Int) async {
        let words = "Сколько заплатили? Скажите вместе с суммой, например: «потратил 4500 на цемент».".tr
        remember(user: said, assistant: words)
        awaitingReply = true
        await say(words)
        replied(mine)
    }

    /// Что из фразы выполнит телефон: вопрос и справка по теме — не в счёт, на них нужен сервер.
    private func deviceWorks(_ text: String) -> [Work] {
        // «Артём завтра плитка, а Самвел пусть привезёт клей» — каждому своя задача.
        let shared = TaskPhrase.deeds(text, people: store?.projectTeam.map(\.name) ?? [])
        if shared.count > 1 { return shared.map { Work(deed: $0) } }
        let plan = AssistantParser.parse(text, context: context())
        guard plan.confidence >= 0.5 else { return [] }
        var out: [Work] = []
        for step in plan.steps {
            if step.deed == nil {
                if case .ask = step.command { continue }
                if case .help(let topic?) = step.command, !topic.isEmpty { continue }
            }
            out.append(Work(command: step.command, deed: step.deed, title: step.title))
        }
        return out
    }

    /// Связи с сервером нет на самом деле. Долгий ответ, ошибка сервера, непонятный ответ — связь есть.
    static func lostConnection(_ error: Error) -> Bool {
        if case .noServer? = error as? AssistantClientError { return true }
        guard let error = error as? URLError else { return false }
        let lost: [URLError.Code] = [.notConnectedToInternet, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost,
                                     .dnsLookupFailed, .internationalRoamingOff, .dataNotAllowed, .callIsActive]
        return lost.contains(error.code)
    }

    /// 402 (кончились кредиты) и 429 (дневной лимит, слишком часто) — понятный текст сервера.
    static func refusal(_ error: Error) -> (status: Int, message: String)? {
        guard case .server(let status, let message)? = error as? AssistantClientError, status == 402 || status == 429 else { return nil }
        return (status, message)
    }

    // MARK: Согласие на ИИ

    private func refusedConsent() {
        noConsent = true
        consentRefusedAt = Date()
    }

    /// Согласие дали или разговор новый: снова обычный.
    private func leaveNoConsent() {
        noConsent = false
        noConsentExplained = false
        consentRefusedAt = nil
        consentPending = nil
        aside = []
    }

    /// «Включить» на плашке и в переписке.
    func giveConsent() {
        guard !sampleMode else { return }
        turn += 1
        voice.stop()
        let mine = turn
        Task { await offerConsent(turn: mine) }
    }

    /// Окно согласия по просьбе человека: «Разрешить» — Ника отвечает на просьбу, которую без согласия не поняла.
    private func offerConsent(turn mine: Int) async {
        let granted = await AIConsent.require(.voice, askAgain: true)
        guard turn == mine else { return }
        guard granted else {
            refusedConsent()
            replied(mine)
            return
        }
        let pending = consentPending
        leaveNoConsent()
        if let pending {
            begin(pending.phrase, typed: stage.typing, source: pending.source)
            return
        }
        Haptics.success()
        let words = "Спасибо! Теперь я понимаю любые просьбы.".tr
        appendAssistant(words)
        send(.did(.told, "Готово".tr, detail: "", undo: false))
        await say(words)
        replied(mine)
    }

    // MARK: Запрос к серверу

    /// `consentRetry` — фраза пришла из Siri, которая не смогла показать окно согласия: дождаться конца её отказа и спросить.
    private func askServer(_ request: AssistantRequest, consentRetry refusedAt: Date?, turn mine: Int) async throws -> AssistantReply {
        let started = Date()
        let reply: AssistantReply
        do {
            reply = try await AssistantClient.ask(request, pay: .agreedOnly)
        } catch let error as AIConsentDeclined {
            guard let refusedAt, Date().timeIntervalSince(started) < AIConsentRefusal.unseenWithin else { throw error }
            let quiet = AIConsent.quietAfterDecline + 0.5
            let wait = refusedAt.addingTimeInterval(quiet).timeIntervalSinceNow
            guard wait > 0 else { throw error }
            try? await Task.sleep(for: .seconds(min(wait, quiet)))
            guard turn == mine else { throw error }
            reply = try await AssistantClient.ask(request, pay: .agreedOnly)
        }
        // Сервер ответил — связь есть: дальше снова живой голос.
        voice.serverAnswered()
        return reply
    }

    private func makeRequest(_ text: String, typed: Bool) -> AssistantRequest {
        let context = context(), memory = AssistantMemory.shared
        let top = AssistantScreens.shared.top
        let screen: AssistantScreenInfo
        // Вещь на экране — с её ценой и сроком: «сколько это стоит?» — о ней, называть её не нужно.
        let subject = store.map { AssistantKnowledge.subject(bus.studioMode == nil ? door.here : nil, store: $0) } ?? ""
        func details(_ id: String?, _ own: String) -> String {
            let whole = [subject, own].filter { !$0.isEmpty }.joined(separator: "\n")
            return Self.clip(memory.access.screenDetails(id: id, details: whole), 3900)
        }
        // Выключенное в «Что видит Ника» (деньги) не уходит и с экраном.
        if let top {
            screen = AssistantScreenInfo(id: top.id, title: top.title, details: details(top.id, top.details()))
        } else {
            let helper = HelperCenter.shared
            screen = AssistantScreenInfo(id: "app", title: helper.screen, details: details(nil, helper.screenDetails))
        }
        // Инструменты экрана, общие и студии (студию Ника откроет сама), без повторов, не больше 90.
        var tools: [AssistantTool] = []
        var names = Set<String>()
        for tool in AITaskDesk.shared.tools + (top?.tools ?? []) + AssistantToolCatalog.global(context: context) + AssistantToolCatalog.studio {
            guard tools.count < 90, names.insert(tool.name).inserted else { continue }
            tools.append(tool)
        }
        let turns = history.suffix(12).map { AssistantTurn(role: $0.role, text: String($0.text.prefix(500))) }
        let persona = AssistantPersona(voice: HumanVoice.voiceSetting, name: memory.name, address: memory.addressCode)
        // Написанное, ответ на её вопрос и фраза с именем — всегда ей: «посторонней речью» сервер их не сочтёт.
        let toNika = typed || awaitingReply || AssistantSpeech.names(memory.name, in: text)
        let capabilities = toNika ? AssistantSpeech.capabilities.filter { $0 != "ignore" } : AssistantSpeech.capabilities
        return AssistantRequest(text: String(text.prefix(1000)), history: Array(turns), memory: memory.promptFacts(), screen: screen,
                                tools: tools, persona: persona, language: HumanVoice.languageCode, requestKey: UUID().uuidString,
                                capabilities: capabilities, app: store.map { AssistantKnowledge.snapshot($0) } ?? "")
    }

    /// Открыта страница комнаты: «здесь», «это» и «как в спальне» — о ней.
    private var pageRoom: String? {
        guard bus.studioMode == nil, let here = door.here, let store else { return nil }
        let room: UUID
        switch here {
        case .room(let id, _), .wall(let id, _), .materialsRoom(let id), .priceRoom(let id), .drawingsRoom(let id), .networksRoom(let id): room = id
        default: return nil
        }
        return store.floorPlans.first { $0.id == room }?.name.tr
    }

    private static func clip(_ text: String, _ limit: Int) -> String {
        text.count > limit ? String(text.prefix(limit - 1)) + "…" : text
    }

    /// Новые размеры — в открытый калькулятор; ответ — последним.
    private func recount(_ kind: CalculationKind, _ values: [String: Double]) async -> AssistantOutcome? {
        var last: AssistantOutcome?
        for field in kind.fields {
            guard let value = values[field.id] else { continue }
            last = await AssistantScreens.shared.perform(AssistantAction("calc.set", args: ["field": .string(field.id), "value": .number(value)]))
        }
        return last?.ok == true ? last : nil
    }

    private func context() -> AssistantContext {
        // Комнаты — как на экране: «bedroom» в английском приложении, а не «Спальня».
        let plans = store?.floorPlans.map { $0.name.tr } ?? [], studio = bus.studioRooms.map(\.tr)
        let objects = store?.listedObjects.map(\.displayName) ?? []
        var context = AssistantContext(screen: AssistantScreens.shared.top?.title ?? HelperCenter.shared.screen,
                                       studioOpen: bus.studioMode != nil, studioMode: bus.studioMode, currentRoom: bus.studioRoom?.tr ?? pageRoom,
                                       roomNames: studio.isEmpty ? plans : studio, projectNames: plans + objects,
                                       english: !AppLanguage.isRussian,
                                       features: AppGuide.names(whole: store?.objectKind.wholeTitle) { $0.tr })
        context.imperial = Units.imperial
        context.calculator = CalculatorView.open?.rawValue
        context.deeds = true
        context.said = journalSaid
        context.assistantName = AssistantMemory.shared.name
        return context
    }

    // MARK: - Деньги: вопрос о кредите и платное

    /// Бесплатные вопросы на сегодня кончились: спросить один раз в день, до «да» ничего не списывается.
    private func askCredit(_ need: NikaPayNeeded, said: String, turn mine: Int) async {
        guard !NikaPay.shared.declinedRecently else {
            let works = deviceWorks(said)
            if !works.isEmpty {
                await carryOut(works, reply: nil, said: said, request: nil, turn: mine)
                return
            }
            remember(user: said, assistant: NikaPayText.declined)
            await say(NikaPayText.declined)
            replied(mine)
            return
        }
        let typed = stage.typing
        var held = Held(said: said, source: journalSource, act: { [weak self] in
            NikaPay.shared.agree(need.price)
            self?.begin(said, typed: typed)
        })
        held.declined = NikaPayText.declined
        let detail = String(format: "дальше %@ за ответ".tr, CreditsText.count(need.price))
        let state = NikaCall.State.confirm("Бесплатные вопросы кончились", detail: detail, yes: "Продолжить", no: "Не сейчас")
        await ask(Question(spoken: NikaPayText.spoken(price: need.price), state: state, held: held), noted: false, turn: mine)
    }

    /// Баланс вырос, а просьба ждала кредитов: «Продолжим?».
    private func balanceChanged(_ credits: Int?) {
        guard let credits, let waiting = unpaid, credits > waiting.balance else { return }
        unpaid = nil
        resume = waiting
    }
    /// Просьба, которую можно продолжить: спрашиваем, когда на плашке ничего важного.
    private var resume: Unpaid?

    private func waiting(_ asked: Asked) -> Unpaid {
        Unpaid(title: asked.text, balance: BillingCenter.shared.me?.credits ?? 0) { [weak self] in self?.begin(asked.text, typed: asked.typed) }
    }

    /// Раз в секунду: «Продолжим?» и «Запомнить это?» — когда Ника свободна, а «Отменить» уже ушло.
    private func offerLater() {
        guard held == nil, stage.busy == .no, stage.visible, stage.size != .orb else { return }
        // «Кредиты кончились» ещё на плашке, а баланс уже вырос — вопрос встаёт на его место.
        var short = false
        if case .credits? = stage.news?.state { short = resume != nil }
        guard stage.news == nil || short else { return }
        if let asked = resume {
            resume = nil
            offer(NikaCall.State.confirm("Продолжим?", detail: asked.title, yes: "Продолжить"), words: "Продолжим?".tr, act: { asked.act() })
        } else if !memoryOffer.isEmpty, !awaitingReply {
            let facts = memoryOffer
            let text = facts.joined(separator: "; ")
            let act: @MainActor () async -> Void = { [weak self] in
                AssistantMemory.shared.apply(remember: facts, forget: [])
                self?.memoryOffer = []
                Haptics.success()
                self?.send(.did(.told, (self?.male == true ? "Запомнил" : "Запомнила").tr, detail: text, undo: false))
            }
            offer(NikaCall.State.confirm("Запомнить это?", detail: text, yes: "Запомнить"), words: "Запомнить это?".tr, act: act)
            held?.refused = { [weak self] in self?.memoryOffer = [] }
        } else {
            askPocket()
        }
    }

    /// Вопрос без голоса: человек ничего не просил, говорить поверх тишины незачем.
    private func offer(_ state: NikaCall.State, words: String, act: @escaping @MainActor () async -> Void) {
        held = Held(source: .voice, act: act, quiet: true)
        question = words
        send(.question(state))
        send(.replied)
    }

    /// Спросить «делаем?» перед этим: удаление, стены, бюджет, траты и платный рендер (вопрос с ценой). Кино‑прогулку
    /// спрашивает её экран, когда прогулка построена и цена известна, — голосом через панель (`askPaid`).
    private static func needsYes(_ risk: AssistantRisk?) -> Bool {
        guard let risk else { return false }
        switch risk {
        case .render: return renderPrice() != .free
        case .cineTour: return false
        // Бесплатное начинаем сразу; нельзя начать или уже идёт — скажет сам экран, спрашивать не о чем.
        case .task:
            guard let task = AITaskDesk.shared.top, task.blocked == nil, !task.running else { return false }
            switch task.price {
            case .credits, .pack: return true
            default: return false
            }
        default: return true
        }
    }

    /// Цена платного до запуска: как на кнопке студии.
    enum PaidPrice: Equatable { case loading, free, credits(Int), pack }

    /// Цена рендера HD — по тем же правилам, что и кнопка студии («Рендер HD»: `renderCredits`, `renderFromPack`):
    /// кадр по движку сервера с запасом проверочных перерисовок (`GeometryLockedRender.credits`), рендеры в пакете —
    /// «из пакета», оплата выключена — бесплатно. Баланс ещё не пришёл — `.loading`: платное не запускаем.
    static func renderPrice() -> PaidPrice {
        let billing = BillingCenter.shared
        guard let me = billing.me else { return AIServerConfig.marketURL == nil ? .free : .loading }
        guard me.enabled else { return .free }
        if (me.packs?[BillingView.packKey("imageEdit")] ?? 0) > 0 { return .pack }
        guard let credits = GeometryLockedRender.credits(frames: 1) ?? billing.credits(for: "imageEdit"), credits > 0 else { return .free }
        return .credits(credits)
    }

    /// Перед вопросом о рендере: баланс не загрузился — не спрашиваем и не запускаем; кредитов не хватает — говорим,
    /// сколько нужно, и кнопка «Пополнить баланс». `.ask` — цена для вопроса (nil — рендера в вопросе нет или он бесплатный).
    private enum PaidGate { case ask(renderCredits: Int?), stop(String, need: Int? = nil) }

    private func paidGate(_ risks: [AssistantRisk]) async -> PaidGate {
        guard risks.contains(.render) else { return .ask(renderCredits: nil) }
        if let blocked = paidWithoutProject { return .stop(blocked) }
        if Self.renderPrice() == .loading, let blocked = await paidBlocked() { return .stop(blocked) }
        switch Self.renderPrice() {
        case .credits(let need):
            if let balance = BillingCenter.shared.me?.credits, balance < need {
                let words = String(format: "На рендер нужно %@, а на балансе %@.".tr, CreditsText.count(need), CreditsText.count(balance))
                return .stop(words, need: need)
            }
            return .ask(renderCredits: need)
        case .pack:
            return .ask(renderCredits: 0)
        case .free, .loading:
            return .ask(renderCredits: nil)
        }
    }

    /// Только рендер в вопросе — на «нет» так и сказать.
    private static func declinedWords(_ risks: [AssistantRisk]) -> String? {
        !risks.isEmpty && risks.allSatisfy { $0 == .render } ? "Хорошо, без рендера.".tr : nil
    }

    /// «Убрать “ковёр” и стену 3?», «Записать трату 4 500 ₽ — “Плитка”?», «Рендер — 4 кредита. Делаем?» — что именно
    /// будет сделано. renderCredits — цена рендера в вопросе (0 — из пакета, nil — бесплатно).
    static func question(for risks: [AssistantRisk], store: AppStore?, renderCredits: Int? = nil) -> String {
        if !risks.isEmpty, risks.allSatisfy({ $0 == .render }), let credits = renderCredits {
            return credits > 0 ? String(format: "Рендер — %@. Делаем?".tr, CreditsText.count(credits)) : "Рендер — из пакета. Делаем?".tr
        }
        var phrases: [String] = []
        for risk in risks {
            let phrase = Self.phrase(risk, store: store, renderCredits: renderCredits)
            if !phrases.contains(phrase) { phrases.append(phrase) }
        }
        guard let first = phrases.first else { return "Делаем?".tr }
        var text = first
        if phrases.count == 2 {
            text = String(format: "%@ и %@".tr, first, phrases[1])
        } else if phrases.count > 2 {
            let shown = phrases.prefix(2).joined(separator: ", ")
            text = String(format: "%@ и ещё %lld".tr, shown, phrases.count - 2)
        }
        return String(format: "%@?".tr, Self.upperFirst(text))
    }

    /// Что будет сделано — со строчной буквы: «убрать “ковёр”», «записать трату 4 500 ₽ — “Плитка”».
    static func phrase(_ risk: AssistantRisk, store: AppStore?, renderCredits: Int? = nil) -> String {
        switch risk {
        case .budget(let value):
            return String(format: "поставить бюджет объекта %@".tr, CalculationEngine.money(value))
        case .spend(let value, let item):
            let title = item.map { store?.ledger.article(like: $0) ?? $0 } ?? PurchaseArticle.other
            return String(format: "записать трату %@ — «%@»".tr, CalculationEngine.money(value), title.tr)
        case .removeItem(let name):
            guard let name, !name.isEmpty else { return "удалить выбранный предмет".tr }
            return String(format: "убрать «%@»".tr, name)
        case .deleteRoom(let room):
            guard let room, !room.isEmpty else { return "удалить текущую комнату".tr }
            return String(format: "удалить комнату «%@»".tr, room)
        case .removeWall(let number):
            guard let number else { return "убрать выбранную стену с её дверями и окнами".tr }
            if number >= WallLetters.base {
                let letter = MaketWalls.letter(number - WallLetters.base)
                return String(format: "убрать стену %@ с её дверями и окнами".tr, letter)
            }
            return String(format: "убрать стену %lld с её дверями и окнами".tr, number)
        case .wallLength(let number, let meters):
            if number >= WallLetters.base {
                let letter = MaketWalls.letter(number - WallLetters.base)
                return String(format: "сделать стену %@ длиной %@".tr, letter, Units.length(meters))
            }
            return String(format: "сделать стену %lld длиной %@".tr, number, Units.length(meters))
        case .removeOpening(let kind, let wall):
            let what: String
            switch kind?.lowercased() {
            case "door": what = "убрать дверь".tr
            case "window": what = "убрать окно".tr
            case "arch": what = "убрать арку".tr
            default: what = "убрать проём".tr
            }
            guard let wall else { return what }
            if wall >= WallLetters.base { return String(format: "%@ на стене %@".tr, what, MaketWalls.letter(wall - WallLetters.base)) }
            return String(format: "%@ на стене %lld".tr, what, wall)
        case .shopRemove(let name):
            return String(format: "убрать «%@» из закупки".tr, name)
        case .shopClearDone:
            return "убрать из списка всё купленное".tr
        case .payStage(let stage, let amount):
            guard let amount else { return String(format: "отметить оплату этапа «%@»".tr, stage) }
            return String(format: "отметить оплату этапа «%@» — %@".tr, stage, CalculationEngine.money(amount))
        case .unpayStage(let stage):
            return String(format: "снять отметку оплаты этапа «%@»".tr, stage)
        case .resetCalculator:
            return "сбросить поля калькулятора".tr
        case .render:
            guard let credits = renderCredits else { return "сделать рендер".tr }
            return credits > 0 ? String(format: "сделать рендер за %@".tr, CreditsText.count(credits)) : "сделать рендер из пакета".tr
        case .cineTour:
            return "снять видеоролик прогулки".tr
        case .task:
            let task = AITaskDesk.shared.top, title = task?.title ?? ""
            guard let price = task?.priceText else { return String(format: "начать: %@".tr, title) }
            return String(format: "начать: %@ — %@".tr, title, price)
        }
    }

    /// Платное (рендер, кино‑прогулка) — только когда баланс известен: без него цену не знает никто. Пару секунд ждём
    /// баланс, не пришёл — просим повторить. Сборка без сервера оплаты — бесплатно. nil — можно.
    private func paidBlocked() async -> String? {
        guard AIServerConfig.marketURL != nil else { return nil }
        let billing = BillingCenter.shared
        if billing.me == nil {
            let refresh = Task { await billing.refresh() }
            _ = await waitUntil(seconds: 4) { billing.me != nil }
            refresh.cancel()
        }
        return billing.me == nil ? "Баланс ещё загружается — скажите ещё раз через пару секунд".tr : nil
    }

    /// Своих проектов нет, а студия закрыта или в ней пример (его откроет и сам ответ — «открой студию и сделай рендер»):
    /// голосом кредиты на чужой дом не тратим. Кнопка рендера в студии — как раньше, со своим вопросом.
    private var paidWithoutProject: String? {
        guard bus.studioMode == nil || bus.studioIsDemo, store?.floorPlans.isEmpty ?? true else { return nil }
        return "Рендер и видеоролик прогулки делаются по вашему проекту — сначала создайте его в 3D‑студии".tr
    }

    /// Перед отправкой платного: «да» на рендер с ценой — согласие студии на 10 с (второго вопроса не будет);
    /// кино‑прогулку цену спросит экран прогулки — через панель (`askPaid`).
    private func armPaid(_ risk: AssistantRisk?) {
        switch risk {
        case .render?:
            if let credits = paidAgreed {
                paidAgreed = nil
                bus.confirmPaid(.render, credits: credits)
            }
        case .cineTour?:
            voiceCineAt = Date()
        default:
            break
        }
    }

    /// Экран съёмки прогулки, открытый голосом, спрашивает цену здесь: «Видеоролик прогулки — 24 кредита. Снимаем?»; «да» — `start`.
    /// Бесплатно — сразу. false — спросит сам экран: открыли касанием, Ника закрыта или занята, цена неизвестна.
    func askPaid(_ paid: AssistantPaid, credits: Int?, start: @escaping () -> Void) -> Bool {
        guard paid == .cineTour, let at = voiceCineAt, Date().timeIntervalSince(at) < 90 else { return false }
        voiceCineAt = nil
        guard stage.size != .orb, !sampleMode, held == nil else { return false }
        let billing = BillingCenter.shared
        if AIServerConfig.marketURL == nil || billing.me?.enabled == false || credits == 0 {
            start()
            return true
        }
        guard let me = billing.me, let credits else { return false }
        Task { await askCine(credits: credits, balance: me.credits, start: start) }
        return true
    }

    private func askCine(credits: Int, balance: Int, start: @escaping () -> Void) async {
        // Договорить начатое («Открываю съёмку») — потом вопрос.
        _ = await waitUntil(seconds: 6) { self.stage.busy == .no }
        guard stage.size != .orb, held == nil else { return }
        let mine = turn, price = CreditsText.count(credits)
        guard balance >= credits else {
            let words = String(format: "На видеоролик прогулки нужно %@, а на балансе %@.".tr, price, CreditsText.count(balance))
            appendAssistant(words)
            send(.message(.credits(need: price, have: balance)))
            await say(words)
            replied(mine)
            return
        }
        let words = String(format: "Видеоролик прогулки — %@. Снимаем?".tr, price)
        var held = Held(act: { [weak self] in
            start()
            await self?.filming()
        })
        held.paid = true
        held.declined = "Хорошо, не снимаю.".tr
        let state = NikaCall.State.price("Видеоролик".tr + " · " + price, button: "Сделать".tr + " · " + price)
        await ask(Question(spoken: words, state: state, held: held), noted: true, turn: mine)
    }

    /// Функция на экране прочитала загруженное и ответила, как поняла задание: Ника говорит это вслух и спрашивает, начинать ли.
    /// Её закрыли — человек читает то же самое на экране сам. `detail` — цена, строкой под вопросом.
    func askTask(_ words: String, detail: String, start: @escaping () -> Void) {
        guard stage.size != .orb, !sampleMode, held == nil else { return }
        Task { await askingTask(words, detail: detail, start: start) }
    }

    private func askingTask(_ words: String, detail: String, start: @escaping () -> Void) async {
        _ = await waitUntil(seconds: 6) { self.stage.busy == .no }
        guard stage.size != .orb, held == nil else { return }
        let mine = turn
        var held = Held(act: { [weak self] in
            start()
            await self?.begun()
        })
        held.paid = true
        held.declined = "Хорошо, не начинаю. Скажите, что поправить.".tr
        let state = NikaCall.State.confirm("Начинаем?", detail: detail, yes: "Начать")
        await ask(Question(spoken: words + " " + "Начинаем?".tr, state: state, held: held), noted: true, turn: mine)
    }

    private func begun() async {
        let mine = turn, words = "Начинаю расчёт".tr
        Haptics.success()
        appendAssistant(words)
        send(.did(.shown, words, detail: "", undo: false))
        await say(words)
        replied(mine)
    }

    /// Съёмку начал её экран; ход виден там и на плашке задач.
    private func filming() async {
        let mine = turn
        Haptics.success()
        // Сколько ждать и можно ли свернуть — одни слова на всё приложение.
        let wait = AIWait.walkVideo.text { $0.tr }
        let words = "Снимаю видеоролик".tr + ". " + wait.time + " " + wait.app
        appendAssistant(words)
        send(.did(.shown, "Снимаю видеоролик".tr, detail: "", undo: false))
        await say(words)
        replied(mine)
    }

    // MARK: - Вопрос с фото

    /// «Спросить · 3 кредита»: цену показала сама кнопка, нажатие и есть согласие на неё.
    func ask(_ text: String, photo: UIImage) {
        guard !sampleMode else { return }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let question = clean.isEmpty ? "Что на этом фото?".tr : String(clean.prefix(AssistantLimits.text))
        if stage.size != .chat { send(.chat) }
        look(question, photo: photo, launch: AILaunch(.photoQuestion, price: BillingCenter.shared.price(.photoQuestion)), again: false)
    }

    /// `again` — «Повторить»: тем же запуском, поэтому готовый ответ сервер отдаст без второй оплаты.
    private func look(_ question: String, photo: UIImage, launch: AILaunch, again: Bool) {
        send(.asked)
        turn += 1
        let mine = turn
        retry = { [weak self] in self?.look(question, photo: photo, launch: launch, again: true) }
        Task { await looking(question, photo: photo, launch: launch, again: again, turn: mine) }
    }

    private func looking(_ question: String, photo: UIImage, launch: AILaunch, again: Bool, turn mine: Int) async {
        guard await AIConsent.require(.photo) else {
            // Ничего не ушло: вопрос и снимок — снова в поле.
            NikaDraft.shared.text = question
            NikaDraft.shared.photo = photo
            guard turn == mine else { return }
            replied(mine)
            send(.message(.aiOff))
            return
        }
        guard let store else { return }
        if noConsent { leaveNoConsent() }
        let previous = questionsAndAnswers
        if !again {
            history.append(AssistantTurn(role: "user", text: question))
            if let talk = currentConversation, let name = NikaPhotos.save(photo, in: talk) { history[history.count - 1].photo = name }
        }
        let talk = currentConversation, context = AIAssistantContext.general.withCity(store.projectCityOrNil ?? "не выбран")
        let words = "Смотрю на снимок".tr
        send(.looking(words))
        var answer = "", shown = Date.distantPast, beat = Date()
        do {
            guard let stream = await launch.run({ store.streamAssistant(question: question, context: context, history: previous, image: photo) }) else {
                throw AssistantClientError.noServer
            }
            for try await chunk in stream {
                answer += chunk
                guard turn == mine else { continue }
                if Date().timeIntervalSince(shown) > 0.1 {
                    writing = answer
                    shown = Date()
                }
                if Date().timeIntervalSince(beat) > 20 {
                    beat = Date()
                    send(.looking(words))
                }
            }
            if turn == mine { writing = "" }
            // Закрыли или спросили другое: ответ оплачен — он всё равно ложится в свой разговор.
            keep(answer, in: talk)
            guard turn == mine else { return }
            if answer.isEmpty { send(.message(.failed("сервер не ответил"))) }
            replied(mine)
        } catch {
            guard turn == mine else { return }
            writing = ""
            replied(mine)
            send(.message(photoTrouble(error, question: question, photo: photo, launch: launch)))
        }
    }

    private func photoTrouble(_ error: Error, question: String, photo: UIImage, launch: AILaunch) -> NikaCall.State {
        if error is AIConsentDeclined { return .aiOff }
        if error is NikaPayDeclined { return .failed("цена изменилась, кредиты целы") }
        if case .server(let status, _)? = error as? AssistantClientError, status == 402 {
            let balance = BillingCenter.shared.me?.credits ?? 0
            unpaid = Unpaid(title: question, balance: balance) { [weak self] in self?.look(question, photo: photo, launch: launch, again: true) }
            return .credits(need: BillingCenter.shared.price(.photoQuestion).credits.map { CreditsText.count($0) }, have: balance)
        }
        let lost = !AppNetwork.shared.online || Self.lostConnection(error)
        return .failed(lost ? "нет интернета" : "сервер не ответил")
    }

    /// `question` — если его в разговоре ещё нет; `talk` nil — разговор тогда только начинался.
    private func keep(_ answer: String, to question: String? = nil, in talk: UUID?) {
        guard !answer.isEmpty else { return }
        let asked = question.map { [AssistantTurn(role: "user", text: $0)] } ?? []
        if talk == nil || talk == currentConversation {
            history += asked
            appendAssistant(answer)
        } else if let at = conversations.firstIndex(where: { $0.id == talk }) {
            conversations[at].turns += asked + [AssistantTurn(role: "assistant", text: answer)]
            conversations[at].updated = Date()
            AssistantConversation.save(conversations)
        }
    }

    /// Прежние вопросы с ответами — чтобы «а тут?» было понятно.
    private var questionsAndAnswers: [(question: String, answer: String)] {
        var out: [(question: String, answer: String)] = [], question: String?
        for turn in history.suffix(16) {
            if turn.role == "user" {
                question = turn.text
            } else if let asked = question {
                out.append((question: asked, answer: turn.text))
                question = nil
            }
        }
        return out
    }

    /// «Записать замечанием»: снимок и слова ответа. «Показать» откроет его, «Отменить» уберёт вместе со снимком.
    func remark(_ answer: String, photo name: String) {
        guard let store, !sampleMode, let talk = currentConversation, let image = NikaPhotos.image(name, in: talk) else { return }
        let words = NikaBook.remarkWords(answer)
        var room: FloorPlan?
        if case .room(let id, _)? = door.here { room = store.floorPlans.first { $0.id == id } }
        let result = perform(.remark(words.title, room: room?.name))
        switch result {
        case .failed(let why, let card): send(.message(card ?? .failed(Self.lowerFirst(why))))
        case .made(let made):
            guard case .deed(let undo, _)? = made.undo, case .remark(let id)? = undo.steps.first else { return }
            let entry = journal("nika.remark", result, said: words.title, source: .text, title: made.outcome.title)
            let photo = try? store.addProjectPhoto(image, caption: words.title, roomID: room?.id, wall: nil, hidden: nil)
            store.updateWorks { works in
                guard let index = works.remarks.firstIndex(where: { $0.id == id }) else { return }
                works.remarks[index].beforePhoto = photo
                works.remarks[index].detail = words.rest
            }
            undoSteps = (photo.map { [.photo($0)] } ?? []) + [.deed(undo, entry: entry)]
            undoName = made.name
            lastPlace = made.place
            Haptics.success()
            let title = NikaCall.split(made.outcome.title)
            send(.did(.saved, title.title, detail: title.detail, undo: true, show: made.place != nil))
        }
    }

    /// «Отправить» под ответом: слова, а у вопроса с фото — и снимок.
    func share(_ answer: String, photo name: String?) {
        var items: [Any] = []
        if let name, let talk = currentConversation, let image = NikaPhotos.image(name, in: talk) { items.append(image) }
        items.append(answer)
        ContactActions.share(items)
    }

    // MARK: - Отменить

    /// Кнопка на плашке — 10 секунд; в переписке — под последним ответом.
    var canUndo: Bool {
        guard let last = undoSteps.last else { return false }
        if case .studio = last { return bus.studioMode != nil }
        return true
    }

    func undoLast() {
        Task {
            guard let words = await revertLast(said: nil) else { return }
            send(.did(.told, NikaCall.split(words).title, detail: NikaCall.split(words).detail, undo: false))
        }
    }

    /// «Отмени», «верни как было» — без сервера, весь разговор: называет, что вернула.
    private func undoSpoken(said: String, turn mine: Int) async {
        ear.answered()
        guard let words = await revertLast(said: said) else {
            replied(mine)
            return
        }
        remember(user: said, assistant: words)
        let shown = NikaCall.split(words)
        send(.did(.told, shown.title, detail: shown.detail, undo: false))
        await say(words)
        replied(mine)
    }

    /// Вернуть последнюю просьбу целиком, с последнего шага к первому: только своё — правки человека после неё не трогаем.
    private func revertLast(said: String?) async -> String? {
        let steps = undoSteps, name = undoName
        undoSteps = []
        made = []
        guard !steps.isEmpty, store != nil else { return nil }
        var reverted = 0
        for step in steps.reversed() { if await revert(step, said: said) { reverted += 1 } }
        if reverted == 0 { return "Это уже поменяли — возвращать нечего".tr }
        guard reverted == steps.count else {
            return String(format: "Вернулось не всё: %lld из %lld — остальное уже поменяли".tr, reverted, steps.count)
        }
        guard !name.isEmpty else { return (male ? "Вернул как было" : "Вернула как было").tr }
        return String(format: (male ? "Вернул: %@" : "Вернула: %@").tr, name)
    }

    private func revert(_ step: UndoStep, said: String?) async -> Bool {
        guard let store else { return false }
        switch step {
        case .data(let undo, let entry): return undo.revert(entry: entry, store: store)
        case .deed(let undo, let entry):
            return entry.map { AIActionLog.shared.entry($0) == nil ? NikaDesk.revert(undo, store: store) : AIActionLog.shared.undo($0) } ?? NikaDesk.revert(undo, store: store)
        case .photo(let id):
            store.deleteProjectPhoto(file: "project-\(id.uuidString).jpg")
            return true
        case .studio:
            guard bus.studioMode != nil, let studio = await sendStudio(.undo), studio.ok else { return false }
            AIActionLog.shared.record(source: said == nil ? .text : journalSource, tool: "studio.undo", title: studio.title, said: said ?? "",
                                      project: store.activeProjectID, undo: nil)
            return true
        }
    }

    /// «Отменить» у одной строки списка: остальное остаётся. Правка студии возвращается только последней — её «назад» идёт по порядку.
    func undoMade(_ id: UUID) {
        guard let at = made.firstIndex(where: { $0.id == id }), !made[at].undone, !sampleMode else { return }
        Haptics.tap()
        Task {
            var done = false
            if let step = madeSteps[id] { done = await revert(step, said: nil) }
            guard let now = made.firstIndex(where: { $0.id == id }) else { return }
            let gone = "Это уже поменяли — возвращать нечего".tr
            if done {
                made[now].undone = true
                Haptics.success()
            } else {
                // Возвращать нечего — так и написано в самой строке, кнопки на ней больше нет.
                madeSteps[id] = nil
                made[now].detail = gone
                Haptics.warning()
            }
            undoSteps = made.filter { !$0.undone }.compactMap { madeSteps[$0.id] }
            undoName = ""
            guard undoSteps.isEmpty else { return }
            made = []
            send(.did(.told, done ? (male ? "Вернул как было" : "Вернула как было").tr : gone, detail: "", undo: false))
        }
    }
    /// Студия возвращает только последнее.
    func canUndo(_ deed: MadeDeed) -> Bool {
        guard !deed.undone, let step = madeSteps[deed.id] else { return false }
        if case .studio = step { return deed.id == made.last { !$0.undone }?.id }
        return true
    }

    // MARK: Журнал «Что делал ИИ»

    /// Имя действия для журнала; nil — переход, вид, вопрос или платное (`AssistantJournal`).
    private func journalName(_ work: Work) -> String? {
        if let deed = work.deed {
            guard deed.writes else { return nil }
            return "nika." + NikaDesk.name(deed)
        }
        let screens = AssistantScreens.shared
        // Открытая студия — тоже экран, но её правки те же, что и без неё: имя — по команде.
        if let action = work.action, screens.handles(action.name) {
            if screens.top?.id != "studio" { return AssistantJournal.recordsScreenAction(action.name, tools: screens.top?.tools ?? []) ? action.name : nil }
            return AssistantActionMapper.command(action, context: context()).flatMap { AssistantJournal.tool(for: $0) }
        }
        return work.command.flatMap { AssistantJournal.tool(for: $0) }
    }

    /// Что сделано или почему не вышло, фраза, объект и как вернуть — на этом iPhone. Возвращает строку, если её можно отменить.
    private func journal(_ tool: String, _ result: ActionResult, said: String, source: AIActionSource, title fallback: String) -> UUID? {
        // Пример — не объект человека и не сохраняется.
        if tool.hasPrefix("studio."), bus.studioIsDemo { return nil }
        AssistantDataUndo.installJournalUndo()
        NikaDesk.installJournalUndo()
        let log = AIActionLog.shared, project = store?.activeProjectID
        switch result {
        case .made(let made):
            let title = made.outcome.title.isEmpty ? fallback : made.outcome.title
            // «Купленного в списке нет», «Правок нет — сохранять нечего» — ничего не поменялось.
            guard !title.isEmpty, !AssistantJournal.isUnchanged(title, tr: { $0.tr }) else { return nil }
            let undo = made.undo?.journal(project: project)
            let entry = log.record(source: source, tool: tool, title: title, said: said, project: project, undo: undo)
            return undo == nil ? nil : entry.id
        case .failed(let message, _):
            log.record(source: source, tool: tool, title: message, said: said, ok: false, project: project)
            return nil
        }
    }

    // MARK: Память

    /// Факты из ответа: забыть — сразу, запомнить — вопросом «Запомнить это?» (или сразу, если просили «запомни»).
    private func learn(_ reply: AssistantReply, said: String) {
        let memory = AssistantMemory.shared
        let offer = memory.learn(remember: reply.remember, forget: reply.forget, said: said)
        guard !offer.isEmpty else { return }
        memoryOffer = AssistantMemoryOffer.offer(offer, pending: memoryOffer, known: memory.memory.facts.map(\.text))
    }

    /// «Забыть всё» в настройках: нить разговора и отложенное — тоже.
    func forgetConversation() {
        removeAllConversations()
        lastActivity = .distantPast
        dropHeld()
        undoSteps = []
        journalSaid = ""
        lastWords = ""
        lastAsked = nil
        memoryOffer = []
        consentPending = nil
    }

    // MARK: План просьбы

    /// Шаги отложенного: действия сервера (с ценой рендера) или шаги разбора на телефоне.
    private func planSteps(_ held: Held) -> [AssistantPlanStep] {
        guard held.act == nil, held.options.isEmpty else { return [] }
        let actions = held.works.compactMap(\.action)
        guard !actions.isEmpty else { return held.works.map { AssistantPlanStep(title: $0.title.tr, credits: nil, byAI: false) } }
        let tools = held.request?.tools ?? AssistantScreens.shared.top?.tools ?? []
        return AssistantStepPlan.steps(actions, context: context(), tools: tools, renderCredits: held.renderCredits) {
            Self.phrase($0, store: self.store, renderCredits: held.renderCredits)
        }
    }

    /// Карточка плана вместо простого вопроса: шагов больше одного или есть работа ИИ.
    var showsPlan: Bool { question != nil && AssistantStepPlan.showsCard(plan) }

    /// «Вижу: Кухня» — комната студии; на других экранах не пишем.
    var focusRoom: String? {
        guard bus.studioMode != nil, let room = bus.studioRoom, !room.isEmpty else { return nil }
        return room
    }

    // MARK: - Нить разговора

    private func note(user text: String) {
        lastActivity = Date()
        if noConsent { aside.append(AssistantTurn(role: "user", text: text)) } else { history.append(AssistantTurn(role: "user", text: text)) }
    }

    private func remember(user: String, assistant: String) {
        if !user.isEmpty { note(user: user) }
        transcript = ""
        appendAssistant(assistant)
    }

    /// Слова помощника — в нить (второй круг дописывает итог к той же реплике человека). Без согласия на ИИ нить не копится:
    /// она уходит на сервер с будущими запросами, — реплики остаются рядом, только на экране.
    private func appendAssistant(_ text: String) {
        lastActivity = Date()
        guard !text.isEmpty else { return }
        let reply = AssistantTurn(role: "assistant", text: text)
        guard !noConsent else {
            aside = aside.suffix(20) + [reply]
            return
        }
        history.append(reply)
        if history.count > 100 { history.removeFirst(history.count - 100) }
    }

    // MARK: - Siri

    /// Siri: просьбе нужен экран — приложение открылось, Ника продолжает здесь плашкой. Микрофон сам не включается: человек
    /// говорил с Siri. Ответ сервера уже есть, второй раз не спрашиваем.
    func continueFromSiri(said: String, reply: AssistantReply, request: AssistantRequest) {
        guard !sampleMode else { return }
        let mine = fromSiri(said)
        Task {
            // Приложение могло только запуститься: дать экранам и хранилищу появиться.
            _ = await waitUntil(seconds: 4, { HelperCenter.shared.store != nil })
            try? await Task.sleep(for: .milliseconds(400))
            guard turn == mine else { return }
            learn(reply, said: said)
            await carryOut(works(of: reply), reply: reply, said: said, request: request, turn: mine)
        }
    }

    /// Нет согласия на ИИ, а окно согласия есть только в открытом приложении: фраза из Siri идёт сюда, как сказанная здесь.
    /// `refusedAt` — Siri уже получила отказ: ещё несколько секунд проверка отвечает «нет» без окна (`askServer`).
    func askFromSiri(said: String, refusedAt: Date?) {
        guard !sampleMode else { return }
        let retry = [refusedAt, consentRefusedAt].compactMap { $0 }.max()
        let mine = fromSiri(said)
        leaveNoConsent()
        Task {
            _ = await waitUntil(seconds: 4, { HelperCenter.shared.store != nil })
            try? await Task.sleep(for: .milliseconds(400))
            guard turn == mine else { return }
            await handle(said, typed: true, consentRetry: retry, turn: mine)
        }
    }

    private func fromSiri(_ said: String) -> Int {
        send(.siri)
        dropHeld()
        turn += 1
        transcript = String(said.prefix(AssistantLimits.text))
        journalSaid = said
        journalSource = .voice
        lastActivity = Date()
        return turn
    }

    // MARK: - Трата с закрытого телефона

    /// «Потратил 4 500 на краску» сказали кнопкой «Действие»: денег оттуда не трогаем, спрашиваем здесь, когда приложение открыли, — молча,
    /// на плашке. Разбирает телефон, без сети и кредитов; не ответили — спросит в следующий раз.
    private func askPocket() {
        guard !sampleMode, held == nil, stage.busy == .no, stage.visible, let object = store?.activeProjectID, let said = NikaPocket.spend(object), said != pocketAsked else { return }
        pocketAsked = said
        journalSaid = said
        let works = deviceWorks(said).filter { risk($0) != nil }, risks = works.compactMap { risk($0) }
        guard !risks.isEmpty else { NikaPocket.dropSpend(object); return }
        if stage.size == .orb { send(.siri) }
        let words = Self.question(for: risks, store: store)
        offer(Self.card(risks, words: words, credits: nil, store: store), words: words) { [weak self] in
            NikaPocket.dropSpend(object)
            self?.again(works.map { work in var work = work; work.agreed = true; return work }, said: said, source: .voice, noted: false)
        }
        held?.refused = { NikaPocket.dropSpend(object) }
    }
    /// О чём уже спросили, пока приложение открыто: не ответили — не повторяем.
    private var pocketAsked = ""

    // MARK: Мелочи

    nonisolated private static func number(_ value: Double) -> String {
        if value.rounded() == value, abs(value) < 1e12 { return String(Int(value)) }
        return String(format: "%.2f", value)
    }

    /// «Не нашёл ковёр» → «не нашёл ковёр» (в середине фразы); аббревиатуры не трогаем.
    static func lowerFirst(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard let first = trimmed.first, first.isUppercase else { return trimmed }
        if let second = trimmed.dropFirst().first, second.isUppercase { return trimmed }
        return first.lowercased() + trimmed.dropFirst()
    }

    static func upperFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }

    #if DEBUG
    /// Снимки экрана: Ника в нужном виде без микрофона, речи и сети.
    func showSample(_ events: [NikaStage.Event], turns: [AssistantTurn] = []) {
        sampleMode = false
        var sample = NikaStage()
        for event in events { _ = sample.on(event, at: now) }
        stage = sample
        line = sample.line(at: now + 1, name: AssistantMemory.shared.name, male: male)
        bus.nika = sample.size
        if !turns.isEmpty { history = turns }
        sampleMode = true
    }

    /// Снимки экрана: «Скорость ответа» с примером замеров.
    func showLatencySample() {
        let now = Date()
        for total in [1.9, 2.4, 2.1] {
            VoiceLatency.record(VoiceLatency(pause: 0.8, server: total - 1.2, voice: 0.4, total: total, at: now, call: true))
        }
        latency = VoiceLatency.history.last
    }
    #endif
}

// MARK: - Замер: конец фразы → первый звук ответа

/// Сколько человек ждал ответа: пауза конца фразы (замолчал → фраза засчитана), сервер (фраза → ответ), голос (ответ →
/// первый звук) и всё вместе. Последние 20 замеров — в UserDefaults (настройки помощника показывают последний и медиану),
/// каждый — в журнал (Console.app, подсистема приложения, категория «voice»).
struct VoiceLatency: Codable, Equatable {
    var pause: Double
    /// nil — ответ без сервера (правила на устройстве, «да»/«нет», «отмени»).
    var server: Double?
    var voice: Double
    var total: Double
    var at: Date
    /// Замер в голосовом режиме (звонок), а не в чате.
    var call: Bool

    static let key = "assistant.latency"
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Markaryan", category: "voice")

    static var history: [VoiceLatency] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([VoiceLatency].self, from: data)) ?? []
    }

    static func record(_ value: VoiceLatency) {
        let list = Array((history + [value]).suffix(20))
        if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: key) }
        let server = value.server.map { String(format: "%.2f", $0) } ?? "-"
        perfLog(kind: "voice", seconds: value.total,
                details: ["pause": value.pause, "server": value.server ?? -1, "voice": value.voice, "call": value.call ? 1 : 0])
        log.notice("voice latency total=\(value.total, format: .fixed(precision: 2))s pause=\(value.pause, format: .fixed(precision: 2))s server=\(server, privacy: .public)s voice=\(value.voice, format: .fixed(precision: 2))s call=\(value.call)")
    }

    /// Прослойка к общему журналу замеров приложения (`PerfLog`, вид «voice»): пока журнала в этой ветке нет — ничего
    /// не делает; при слиянии сюда встаёт вызов `PerfLog.record(kind:seconds:…)`.
    static func perfLog(kind: String, seconds: Double, details: [String: Double]) {}

    /// Медиана «всего» по последним замерам (nil — замеров нет).
    static func median(_ list: [VoiceLatency]) -> Double? {
        let sorted = list.map(\.total).sorted()
        guard !sorted.isEmpty else { return nil }
        let middle = sorted.count / 2
        return sorted.count % 2 == 0 ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    /// «1,4 с» по языку приложения.
    static func seconds(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.minimumFractionDigits = 1
        formatter.maximumFractionDigits = 1
        formatter.minimumIntegerDigits = 1
        return String(format: "%@ с".tr, formatter.string(from: NSNumber(value: max(0, value))) ?? "0")
    }
}

// MARK: - Отмена трат, бюджета, задач и записей, сделанных голосом

/// Как вернуть трату, бюджет, задачу или запись журнала, сделанные помощником: точечно — только своё действие и только
/// в том же объекте; что человек поменял потом сам, не трогаем.
enum AssistantDataUndo {
    case budget(project: UUID, previous: Double, set: Double)
    case spend(project: UUID?, itemID: String, amount: Double, created: Bool)
    case task(project: UUID?, id: UUID)
    case note(project: UUID?, id: UUID)
    /// Правка экрана по снимку «до» (`AssistantScreenSnapshot`): возвращается, пока приложение не перезапускали.
    case snapshot(project: UUID?, id: UUID)

    /// Сделать действие и запомнить, как его вернуть (тип объекта не возвращается — nil).
    @MainActor static func apply(_ action: VoiceAction, store: AppStore) -> AssistantDataUndo? {
        let project = store.activeProjectID
        switch action {
        case .budget:
            let previous = store.budgetLimit(for: project)
            action.apply(store: store)
            guard let project else { return nil }
            return .budget(project: project, previous: previous, set: store.budgetLimit(for: project))
        case .spend(let value, let item): return store.addVoiceSpend(value, article: item)
        case .task:
            guard let id = action.apply(store: store) else { return nil }
            return .task(project: project, id: id)
        case .note:
            guard let id = action.apply(store: store) else { return nil }
            return .note(project: project, id: id)
        case .kind:
            action.apply(store: store)
            return nil
        }
    }

    /// Вернуть как было. false — возвращать уже нечего: человек сам удалил или поменял, открыт другой объект.
    @MainActor func revert(store: AppStore) -> Bool {
        switch self {
        case .budget(let project, let previous, let set):
            guard store.budgetLimit(for: project) == set else { return false }
            store.setBudgetLimit(previous, for: project)
            return true
        case .spend(let project, let itemID, let amount, let created):
            return store.activeProjectID == project && store.undoVoiceSpend(itemID, amount: amount, created: created)
        case .task(let project, let id):
            guard store.activeProjectID == project, let i = store.projectTasks.firstIndex(where: { $0.id == id }) else { return false }
            store.projectTasks.remove(at: i)
            return true
        case .note(let project, let id):
            guard store.activeProjectID == project, let i = store.diary.firstIndex(where: { $0.id == id }) else { return false }
            store.diary.remove(at: i)
            return true
        case .snapshot(let project, let id):
            guard store.activeProjectID == project else { return false }
            return AssistantScreenSnapshot.revert(id, store: store)
        }
    }
}

// MARK: - «Что делал ИИ»: отмена из журнала

extension AssistantDataUndo {
    /// Объект, в котором действие сделано.
    var project: UUID? {
        switch self {
        case .budget(let project, _, _): return project
        case .spend(let project, _, _, _), .task(let project, _), .note(let project, _), .snapshot(let project, _): return project
        }
    }

    /// Как вернуть — в виде строки журнала (AIUndo): вид, что было до действия, и объект.
    var journal: AIUndo {
        var undo: AIUndo
        switch self {
        case .budget(let project, let previous, let set):
            return .budget(project: project, previous: previous > 0 ? previous : nil, value: set)
        case .spend(_, let itemID, let amount, let created): undo = .spend(item: itemID, amount: amount, created: created)
        case .task(_, let id): undo = .task(id)
        case .note(_, let id): undo = .note(id)
        case .snapshot(_, let id): undo = AIUndo(kind: "snapshot", values: ["id": id.uuidString])
        }
        if let project { undo.values["project"] = project.uuidString }
        return undo
    }

    init?(journal undo: AIUndo) {
        let project = undo.uuid("project")
        switch undo.kind {
        case "budget":
            guard let project, let value = undo.number("value") else { return nil }
            self = .budget(project: project, previous: undo.number("previous") ?? 0, set: value)
        case "spend":
            guard let item = undo["item"], let amount = undo.number("amount") else { return nil }
            self = .spend(project: project, itemID: item, amount: amount, created: undo.flag("created"))
        case "task":
            guard let id = undo.uuid("id") else { return nil }
            self = .task(project: project, id: id)
        case "note":
            guard let id = undo.uuid("id") else { return nil }
            self = .note(project: project, id: id)
        case "snapshot":
            guard let id = undo.uuid("id") else { return nil }
            self = .snapshot(project: project, id: id)
        default:
            return nil
        }
    }

    @MainActor private static var journalInstalled = false

    /// «Отменить» в «Истории кредитов» → «ИИ» для трат, бюджета, задач и записей помощника. Панель и Siri отменяют
    /// через тот же журнал — строка там помечается «Отменено». Ставится при запуске (AppStore → HelperCenter.store).
    @MainActor static func installJournalUndo() {
        guard !journalInstalled else { return }
        journalInstalled = true
        for kind in ["budget", "spend", "task", "note", "snapshot"] {
            // Журнал зовёт отмену на том же потоке, что и кнопку, — главном.
            AIActionLog.shared.handleUndo(kind) { undo in MainActor.assumeIsolated { Self.revert(journal: undo) } }
        }
    }

    /// Вернуть по строке журнала — в своём объекте: если открыт другой, он на миг открывается, как у Siri (и правку
    /// отмечают для соавторов, как обычную). false — возвращать уже нечего (поменяли руками, удалили, объекта нет).
    @MainActor static func revert(journal undo: AIUndo) -> Bool {
        guard let change = AssistantDataUndo(journal: undo) else { return false }
        let store = SmetaIntentStore.store()
        guard let project = change.project, project != store.activeProjectID else { return change.revert(store: store) }
        guard store.projectWorkspaces.contains(where: { $0.id == project }) else { return false }
        return SmetaIntentStore.within(project, store: store) { change.revert(store: store) }
    }
}

extension AssistantDataUndo {
    /// «Отмени» в панели или у Siri: через журнал — строка в «Истории кредитов» станет «Отменено», а уже отменённое там
    /// второй раз не вернётся. Строки нет (журнал стёрли) — напрямую.
    @MainActor func revert(entry: UUID?, store: AppStore) -> Bool {
        Self.installJournalUndo()
        if let entry, AIActionLog.shared.entry(entry) != nil { return AIActionLog.shared.undo(entry) }
        return revert(store: store)
    }
}


// MARK: - Сохранённые разговоры

/// Разговор с помощником: реплики человека и помощника по порядку.
struct AssistantConversation: Codable, Identifiable, Hashable {
    var id = UUID()
    var started = Date()
    var updated = Date()
    var turns: [AssistantTurn] = []

    /// Заголовок — первая просьба человека.
    var title: String { turns.first { $0.role == "user" }?.text ?? "Разговор".tr }

    private static let disk = DispatchQueue(label: "assistant.conversations", qos: .utility)

    static func load() -> [AssistantConversation] { StoreFiles.list(AssistantConversation.self, at: UserDataPaths.assistantConversations) }

    /// Прочитать с диска не на главном потоке — на очереди записи: чтение встаёт в очередь раньше любой записи этого
    /// запуска, поэтому ни одна запись не попадёт в файл до него. Готово — на главном потоке.
    static func loadInBackground(_ done: @escaping @MainActor ([AssistantConversation]) -> Void) {
        disk.async {
            let list = load()
            DispatchQueue.main.async { MainActor.assumeIsolated { done(list) } }
        }
    }

    /// Записи по очереди; файл не попадает в резервную копию (как память помощника).
    static func save(_ list: [AssistantConversation]) {
        let url = UserDataPaths.assistantConversations
        guard let data = try? JSONEncoder().encode(list) else { return }
        disk.async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var target = url
            try? target.setResourceValues(values)
        }
    }
}

extension VoiceAssistantModel {
    /// Разговоры прочитаны с диска: к ним — то, что появилось за эти миллисекунды (новые — сверху), без удалённых и без
    /// всего, если успели «Забыть всё». Что-то менялось до чтения — список записывается заново целиком.
    fileprivate func conversationsDidLoad(_ stored: [AssistantConversation]) {
        let changed = !conversations.isEmpty || conversationsCleared || !conversationsDeleted.isEmpty
        let known = Set(conversations.map(\.id))
        let kept = conversationsCleared ? [] : stored.filter { !known.contains($0.id) && !conversationsDeleted.contains($0.id) }
        conversationsLoaded = true
        conversationsCleared = false
        conversationsDeleted = []
        conversations = Array((conversations + kept).prefix(50))
        if changed { AssistantConversation.save(conversations) }
        NikaPhotos.sweep(keeping: conversations.map(\.id))
    }

    /// Нить поменялась — в сохранённый разговор (первая реплика начинает новый); не больше 50 разговоров.
    private func conversationChanged() {
        guard !history.isEmpty else { return }
        if let id = currentConversation, let at = conversations.firstIndex(where: { $0.id == id }) {
            var saved = conversations.remove(at: at)
            saved.turns = history
            saved.updated = Date()
            conversations.insert(saved, at: 0)
        } else {
            let saved = AssistantConversation(turns: history)
            currentConversation = saved.id
            conversations.insert(saved, at: 0)
        }
        if conversations.count > 50 { conversations.removeLast(conversations.count - 50) }
        AssistantConversation.save(conversations)
    }

    /// Следующая реплика начнёт новый разговор; прежний остаётся в сохранённых.
    private func startFreshConversation() {
        currentConversation = nil
        history.removeAll()
        aside = []
        undoSteps = []
        made = []
        lastPlace = nil
        unpaid = nil
        resume = nil
    }

    /// «Новый разговор».
    func newConversation() {
        Haptics.tap()
        send(.chat)
        startFreshConversation()
        lastActivity = Date()
    }

    /// «Продолжить»: помощник снова помнит этот разговор.
    func continueConversation(_ id: UUID) {
        guard let saved = conversations.first(where: { $0.id == id }) else { return }
        Haptics.tap()
        send(.chat)
        currentConversation = id
        history = Array(saved.turns.suffix(100))
        lastActivity = Date()
    }

    func deleteConversation(_ id: UUID) {
        let index = conversations.firstIndex { $0.id == id } ?? 0
        let gone = conversations.first { $0.id == id }
        if currentConversation == id { startFreshConversation() }
        conversations.removeAll { $0.id == id }
        if !conversationsLoaded { conversationsDeleted.insert(id) }
        AssistantConversation.save(conversations)
        guard let gone else { return }
        UndoCenter.shared.deleted(.conversation, gone: { NikaPhotos.remove(id) }) { [self] in
            conversationsDeleted.remove(id)
            conversations.putBack(gone, at: index)
            AssistantConversation.save(conversations)
        }
    }

    func removeAllConversations() {
        startFreshConversation()
        let gone = conversations
        conversations.removeAll()
        if !conversationsLoaded { conversationsCleared = true }
        AssistantConversation.save(conversations)
        // Снимки из разговоров — насовсем, когда вернуть уже нельзя; начатый за эти секунды разговор остаётся со своими.
        UndoCenter.shared.deleted("Разговоры удалены".tr, gone: { [self] in NikaPhotos.sweep(keeping: conversations.map(\.id)) }) { [self] in
            conversationsCleared = false
            let here = Set(conversations.map(\.id))
            conversations += gone.filter { !here.contains($0.id) }
            AssistantConversation.save(conversations)
        }
    }
}


// MARK: - «Вернуть» после правки любого экрана

/// Снимок данных до действия помощника на экране: экран со своим снимком (закупка, смета) — его; иначе — данные объекта
/// в AppStore (паспорт, бюджет, траты, задачи, журнал, этапы, чек‑лист, команда). После действия
/// `finish` оставляет только поменявшееся; «Вернуть» кладёт прежнее, если его с тех пор не трогали.
@MainActor final class AssistantScreenSnapshot {
    private struct Part {
        let key: String
        let read: @MainActor (AppStore) -> Data?
        let write: @MainActor (AppStore, Data) -> Bool
    }

    private struct Change {
        let key: String
        let before: Data
        let after: Data
    }

    private static func part<T: Codable>(_ key: String, _ path: ReferenceWritableKeyPath<AppStore, T>) -> Part {
        Part(key: key, read: { store in Self.encode(store[keyPath: path]) }, write: { store, data in
            guard let value = try? JSONDecoder().decode(T.self, from: data) else { return false }
            store[keyPath: path] = value
            return true
        })
    }

    private static func encode<T: Encodable>(_ value: T) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(value)
    }

    private static var parts: [Part] {
        [
            // Планы, фото и расчёты экраны объекта не правят (у плана своя отмена) — их не кодируем на каждый шаг.
            part("passport", \.passport), part("diary", \.diary), part("milestones", \.milestones),
            part("budgetItems", \.budgetItems), part("projectTasks", \.projectTasks), part("projectTeam", \.projectTeam),
            // Множество — по порядку, иначе одинаковое сравнивалось бы как разное.
            Part(key: "checklistDone", read: { Self.encode($0.checklistDone.sorted()) }, write: { store, data in
                guard let list = try? JSONDecoder().decode([String].self, from: data) else { return false }
                store.checklistDone = Set(list)
                return true
            }),
            Part(key: "budgetLimit", read: { Self.encode($0.budgetLimit(for: $0.activeProjectID)) }, write: { store, data in
                guard let value = try? JSONDecoder().decode(Double.self, from: data) else { return false }
                store.setBudgetLimit(value, for: store.activeProjectID)
                return true
            }),
        ]
    }

    private let screen: AssistantScreens.Entry?
    private let project: UUID?
    private let screenBefore: Data?
    private let storeBefore: [String: Data]

    private init(screen: AssistantScreens.Entry?, project: UUID?, screenBefore: Data?, storeBefore: [String: Data]) {
        self.screen = screen
        self.project = project
        self.screenBefore = screenBefore
        self.storeBefore = storeBefore
    }

    static func take(_ screen: AssistantScreens.Entry?, store: AppStore?) -> AssistantScreenSnapshot? {
        if let screen, let snapshot = screen.snapshot, let data = snapshot() {
            return AssistantScreenSnapshot(screen: screen, project: store?.activeProjectID, screenBefore: data, storeBefore: [:])
        }
        guard let store else { return nil }
        var before: [String: Data] = [:]
        for part in parts { before[part.key] = part.read(store) }
        return AssistantScreenSnapshot(screen: nil, project: store.activeProjectID, screenBefore: nil, storeBefore: before)
    }

    /// Как вернуть: id для `revert`; nil — ничего не поменялось (или объект сменился).
    func finish(store: AppStore?) -> UUID? {
        if let screenBefore, let screen, let after = screen.snapshot?(), after != screenBefore {
            let id = UUID()
            Self.saved[id] = .screen(screen, before: screenBefore, after: after)
            Self.trim()
            return id
        }
        guard screenBefore == nil, let store, store.activeProjectID == project else { return nil }
        var changes: [Change] = []
        for part in Self.parts {
            guard let before = storeBefore[part.key], let after = part.read(store), after != before else { continue }
            changes.append(Change(key: part.key, before: before, after: after))
        }
        guard !changes.isEmpty else { return nil }
        let id = UUID()
        Self.saved[id] = .store(project: project, changes: changes)
        Self.trim()
        return id
    }

    private enum Saved {
        case screen(AssistantScreens.Entry, before: Data, after: Data)
        case store(project: UUID?, changes: [Change])
    }

    private static var saved: [UUID: Saved] = [:]
    private static var order: [UUID] = []

    /// Не больше 30 последних правок в памяти.
    private static func trim() {
        order = Array((order + saved.keys.filter { !order.contains($0) }).suffix(30))
        saved = saved.filter { order.contains($0.key) }
    }

    /// Вернуть как было. false — возвращать нечего: поменяли руками, экран закрыт, приложение перезапускали.
    static func revert(_ id: UUID, store: AppStore) -> Bool {
        guard let entry = saved[id] else { return false }
        switch entry {
        case .screen(let screen, let before, let after):
            guard AssistantScreens.shared.isShown(screen), screen.snapshot?() == after, let restore = screen.restore else { return false }
            guard restore(before) else { return false }
        case .store(let project, let changes):
            guard store.activeProjectID == project else { return false }
            let parts = Dictionary(uniqueKeysWithValues: Self.parts.map { ($0.key, $0) })
            // Всё поменявшееся ещё такое, каким его оставил помощник, — иначе не трогаем ничего.
            guard changes.allSatisfy({ parts[$0.key]?.read(store) == $0.after }) else { return false }
            for change in changes { _ = parts[change.key]?.write(store, change.before) }
        }
        saved[id] = nil
        return true
    }
}
