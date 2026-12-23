import SwiftUI
import Speech
import AVFoundation
import Combine
import Network
import os

// MARK: - Голосовой помощник: живой разговор
//
// Одно касание шара — и помощник слушает. Разговор идёт по кругу, как с человеком:
// слушает → думает → отвечает голосом и одновременно делает (открывает функции, двигает мебель, считает) →
// снова слушает (если ждёт ответа или включено «Слушать дальше после ответа»). Разговор держится, пока панель открыта;
// «спасибо, всё», крестик или 3 минуты без обращений к помощнику — панель сворачивается, микрофон выключается.
// Пока помощник говорит, его можно перебить голосом или касанием шара. Шумно — можно написать (клавиатура в панели).
// Понимает фразу сервер (AssistantClient.ask): видит экран, сводку проектов, историю разговора и память о человеке и
// возвращает, что сказать и какие действия выполнить. Фраза не к помощнику (люди говорят между собой, телевизор) —
// он молчит. Действие «узнать» (что стоит в комнате) или неудача — второй круг: помощник докладывает итог своими словами.
// Нет связи — разбирают правила на устройстве (AssistantParser); кончились кредиты — так и говорит.
// Панель разговора и плавающий шар — Views/AssistantOverlay.swift (своё окно поверх всех экранов и листов).
//
// Голосовой режим (микрофон в листе Ники) — как звонок: слушает → конец фразы по паузе ~1,2 с → отвечает голосом →
// сразу снова слушает. Сам не выключается: ни тишина, ни «спасибо», ни ответ без вопроса, ни открытая функция его не
// закрывают — только кнопки «Чат» (та же беседа текстом) и «Завершить»; камера, «Поделиться» или системное окно прячут
// панель — звонок замирает и слушает дальше, когда она снова видна. Панель звонка — внизу, без затемнения, как у первой
// Ники: всё, что Ника открывает, видно над ней. Текста в ней нет — шар и «Слушаю / Думаю / Говорю»; реплики тихо копятся
// в беседе, «делаем?» — тоже голосом (карточка плана — только в чате). Речь
// распознаёт сервер Apple (русскую — гораздо лучше телефона), без интернета — телефон; в долгой тишине распознавание
// «дремлет» (микрофон меряет только громкость), голос будит его с последними 0,8 с звука. Ответы — обычной длины.
// Задержка «конец фразы → первый звук» — в журнале и в настройках помощника (`VoiceLatency`).

@MainActor final class VoiceAssistantModel: ObservableObject {
    static let shared = VoiceAssistantModel()

    enum Phase: Equatable { case idle, listening, thinking, speaking }

    @Published private(set) var phase: Phase = .idle { didSet { if phase != oldValue { orbMotionChanged() } } }
    /// Звонок ждёт в долгой тишине (распознавание задремало): большой шар движется реже, колец нет.
    @Published private(set) var resting = false
    /// Что человек говорит — живая подпись (последняя фраза остаётся, пока помощник отвечает). В звонке текста на экране
    /// нет: частичные результаты распознавания (несколько в секунду) лист не перерисовывают.
    private(set) var transcript: String {
        get { heard }
        set {
            guard newValue != heard else { return }
            if !voiceScreen { objectWillChange.send() }
            heard = newValue
        }
    }
    private var heard = ""
    /// Помощник выполняет действия (открывает, ставит, считает).
    @Published private(set) var working = false
    /// Итог последнего действия: для «Отменить» и «Показать в 3D».
    @Published private(set) var outcome: AssistantOutcome?
    /// В этом разговоре помощник работал в студии.
    @Published private(set) var usedStudio = false
    /// Что мешает слушать (нет разрешения, микрофон занят) — показывается и говорится вслух.
    @Published private(set) var problem: String?
    @Published private(set) var needsSettings = false
    /// Кончились кредиты — в панели кнопка «Пополнить баланс».
    @Published private(set) var needsTopUp = false { didSet { if !needsTopUp { paidShortfall = false } } }
    /// Кредитов не хватило на платное (рендер, кино‑прогулка), а не кончились совсем: помощник работает, статус — другой.
    @Published private(set) var paidShortfall = false
    /// Последний ответ — правилами на устройстве (сервер недоступен).
    @Published private(set) var offline = false
    /// Человек не дал согласия на обработку нейросетью (`AIConsentDeclined`): до конца разговора фразы не уходят с телефона —
    /// простые команды разбираем правилами на устройстве. «Дать согласие» (кнопка или голосом) или новый разговор — окно снова.
    @Published private(set) var noConsent = false
    /// Почему без согласия только простые команды и как передумать — уже сказали в этом разговоре: дальше коротко.
    private var noConsentExplained = false
    /// Когда отказали в согласии: несколько секунд после отказа окно не покажется (`AIConsent.quietAfterDecline`).
    private var consentRefusedAt: Date?
    /// Просьба, которую без согласия понять не удалось: после «Разрешить» помощник ответит на неё.
    private var consentPendingPhrase: String?
    private var consentPendingSource: AIActionSource = .voice
    /// Ход, для которого окно согласия уже открывается: второе нажатие в том же ходе не нужно. Новый ход (снова
    /// «даю согласие», кнопка, Siri) идёт сам — прежний, проснувшись, видит чужой ход и уходит.
    private var offeringTurn: Int?
    /// В этом разговоре человек уже что‑то сказал (иначе панель показывает подсказку «Скажите, например…»).
    @Published private(set) var heardSomething = false
    /// Панель разговора открыта.
    @Published private(set) var panelOpen = false
    /// Человек пишет, а не говорит (шумно, рядом люди): микрофон выключен, ответ — голосом и текстом.
    @Published private(set) var typing = false {
        didSet { if bus.assistantTyping != typing { bus.assistantTyping = typing } }
    }
    /// Вопрос «делаем?» перед тем, что трудно вернуть (удаление, стены, бюджет, траты): в панели — «Да» и «Не надо».
    @Published private(set) var confirmQuestion: String? { didSet { if confirmQuestion == nil { plan = [] } } }
    /// План отложенной просьбы («Поняла так: 1… 2…») с ценой шагов — карточкой, пока ждём «Выполнить».
    @Published private(set) var plan: [AssistantPlanStep] = []
    /// «Смотрю на: …» сброшено крестиком: до конца разговора помощник не опирается на открытый экран.
    @Published private(set) var focusCleared = false
    /// «Запомнить это?»: что помощник хочет запомнить — ждёт «Да» человека (не больше трёх фактов).
    @Published private(set) var memoryOffer: [String] = []
    /// Голосовой режим — звонок (шар, без текста): с микрофона и до кнопок «Чат» или «Завершить». Сам не кончается.
    @Published private(set) var voiceScreen = false {
        // Окно помощника убирает затемнение в звонке, не создавая модель на первом кадре: следит за копией в шине.
        didSet { if bus.assistantCall != voiceScreen { bus.assistantCall = voiceScreen } }
    }
    /// Голос в звонке не прозвучал (живой голос недоступен) — ответ ждёт в чате: одна строка под шаром.
    @Published private(set) var callNote: String?
    /// В звонке не хватило кредитов: «Чат» покажет кнопку «Пополнить баланс» (true — не хватило на платное, а не кончились).
    private var callTopUp: Bool?
    /// Последний замер «конец фразы → первый звук» (настройки помощника, отладка); читается при открытии, не при запуске.
    @Published private(set) var latency: VoiceLatency?

    /// «Слушать дальше после ответа» (настройки помощника), по умолчанию — да.
    nonisolated static let continuousKey = "assistant.continuous"
    static var continuous: Bool { UserDefaults.standard.object(forKey: continuousKey) as? Bool ?? true }

    private let bus = AssistantBus.shared
    /// Голос — при первом обращении (замер «первый звук» подключается тут же).
    private lazy var voice: HumanVoice = {
        let voice = HumanVoice.shared
        voice.onFirstSound = { [weak self] in self?.firstSound() }
        return voice
    }()
    /// Аудио‑движок — при первом разговоре голосом, а не при запуске приложения: создание трогает звуковую систему.
    private var engineStorage: AVAudioEngine?
    private var engine: AVAudioEngine {
        if let engineStorage { return engineStorage }
        let created = AVAudioEngine()
        engineStorage = created
        // Наушники подключили или отключили, сменился маршрут звука: движок останавливается сам — поднимаем заново.
        observers.append(NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: created,
                                                                queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.engineConfigurationChanged() }
        })
        return created
    }
    private let tap = VoiceTap()
    private var engineRunning = false
    private var voiceProcessing = false
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var recognitionSerial = 0
    /// Номер реплики: всё, что пришло для прежней реплики (ответ сервера, конец речи), игнорируется.
    private var turn = 0
    private var listenID = 0
    private var listenStartedAt = Date()
    private var lastChangeAt = Date()
    private var lastLoudAt = Date.distantPast
    /// Сказанное до перезапуска распознавания (оно само обрывается примерно через минуту): длинная фраза не теряется.
    private var carried = ""
    /// Когда человек последний раз обращался к помощнику: разговор держится, пока панель открыта; 3 минуты без обращений
    /// (тишина или люди говорят между собой) — микрофон выключается.
    private var lastSpokeAt = Date()
    private var ambient = 0.2
    /// Звонок в долгой тишине: распознавание остановлено, микрофон меряет только громкость; голос — будит.
    private var dozing = false {
        didSet {
            guard dozing != oldValue else { return }
            resting = dozing
            orbMotionChanged()
        }
    }
    /// Звонок прерван (звонок телефона, Siri, приложение ушло в фон): микрофон отпущен, вернёмся — слушает снова.
    private var callSuspended = false
    /// Перебили голосом: новое распознавание получит и звук до срабатывания перебивания (первые слова не теряются).
    private var replayNextListen = false
    /// С какой секунды (systemUptime) отдать хвост звука при перебивании: с начала речи человека — без конца речи Ники.
    private var replaySince: TimeInterval?
    /// Замер задержки текущей фразы: когда человек замолчал, когда пауза засчитана концом фразы, когда пришёл ответ.
    private var pendingLatency: (spokeEnd: Date, detected: Date, reply: Date?)?
    /// Распознаватель для языка речи — один на разговор (создать заново — лишние миллисекунды на каждой фразе).
    private var recognizerCache: SFSpeechRecognizer?
    /// Текущее распознавание идёт на устройстве: слова приходят сразу (на сервере Apple — с запаздыванием, пауза длиннее).
    private var recognizingOnDevice = true
    private var watchdog: Task<Void, Never>?
    private var collapseTask: Task<Void, Never>?
    /// Нить текущего разговора: каждая реплика сохраняется в `conversations` (разговор можно продолжить, начать новый,
    /// удалить).
    @Published private(set) var history: [AssistantTurn] = [] { didSet { conversationChanged() } }
    /// С какой реплики лист Ники показывает переписку: с открытия листа (прежние — в «Разговорах»), у продолженного
    /// разговора — с начала.
    private var sheetFrom = 0
    private var keepSheetTurns = false

    /// Реплики для листа Ники.
    var sheetTurns: [AssistantTurn] { Array(history.dropFirst(min(sheetFrom, history.count))) }
    /// Сохранённые разговоры, последние сверху; хранятся только на этом iPhone.
    /// Читаются с диска в фоне после запуска (`AssistantConversation.loadInBackground`), не на главном потоке.
    @Published private(set) var conversations: [AssistantConversation] = []
    /// Сохранённые разговоры уже прочитаны с диска. До этого «Удалить» и «Забыть всё» запоминаются и применяются к ним.
    private var conversationsLoaded = false
    private var conversationsCleared = false
    private var conversationsDeleted: Set<UUID> = []
    /// Сеть, замер и прочее для разговора подготовлены (первое открытие Ники).
    private var prepared = false
    /// Какой из них идёт сейчас (nil — новый, ещё без реплик).
    @Published private(set) var currentConversation: UUID?
    private var lastActivity = Date.distantPast
    private var lastStudioOutcome: AssistantOutcome?
    private var outcomeSerial = 0
    private var subscriptions: Set<AnyCancellable> = []
    private var observers: [NSObjectProtocol] = []
    // Перебивание голосом, пока помощник говорит.
    private var echoFloor = 0.0
    private var loudSince: Date?
    private var speechStartedAt = Date.distantPast
    private var online = true
    private let pathMonitor = NWPathMonitor()
    /// Снимки экрана: образец без микрофона.
    private var sampleMode = false
    /// Помощник задал вопрос: короткое «да» или «нет» — ответ ему, а не шум.
    private var awaitingReply = false
    /// Подряд быстрых сбоев распознавания (нет сети, диктовка выключена): пауза перед новым растёт, после пяти — объясняем.
    private var quickFailures = 0
    /// В звонке под шаром строка «распознавание не отвечает» — до первого услышанного слова.
    private var deaf = false
    /// «Секунду…» уже звучит — ответ дождётся конца короткой фразы.
    private var fillerSpeaking = false
    /// Перезапуски микрофона после смены наушников и маршрута звука — не больше трёх за 10 секунд.
    private var engineRestarts: [Date] = []
    /// Подряд фраз не к помощнику (люди говорят между собой): после трёх микрофон отдыхает.
    private var ignoredInARow = 0
    /// Перебивать голосом можно: есть эхоподавление или звук в наушниках (иначе помощник «перебьёт» сам себя).
    private var bargeInAllowed = false
    /// Панель открыта, но её не видно (камера, системное окно) — невидимо не слушаем.
    private var panelIsHidden = false
    /// Сколько разговор держит микрофон без обращений к помощнику (тишина, посторонняя речь).
    static let idleLimit: TimeInterval = 180
    /// Ждёт «да»: что сделать и что сказать после. Не привязано к номеру реплики — «да» можно сказать, перебив вопрос.
    private struct Held {
        /// Ответ сервера: действия по порядку и его слова (они о сделанном — звучат только после «да»).
        var actions: [AssistantAction] = []
        var reply: AssistantReply?
        /// Запрос этой фразы — для второго круга (доклад итогов); nil — второго круга уже не будет.
        var request: AssistantRequest?
        /// Без сервера: шаги разбора на телефоне.
        var steps: [AssistantStep] = []
        var said: String
        var at = Date()
        /// В вопросе платный рендер по названной цене (0 — из пакета): после «да» студия не спросит второй раз.
        var renderCredits: Int?
        /// Кино‑прогулка, о которой спросил экран прогулки: «да» — экран начинает съёмку сам.
        var start: (() -> Void)?
        /// Что сказать на «нет», если спрашивали только о платном («Хорошо, не снимаю.»).
        var declined: String?
        /// Как дали просьбу (голосом или текстом) — для журнала «Что делал ИИ» после «да».
        var source: AIActionSource = .voice
    }
    private var held: Held?
    /// Вопрос «делаем?» снят ответом не «да» и не «нет» («да, убери ковёр в спальне»): если сервер на эту фразу вернёт
    /// ровно те же действия, это и есть согласие — делаем без второго вопроса, иначе Ника переспрашивала бы по кругу.
    private var droppedHeld: Held?
    /// Человек сказал «да» на рендер с ценой: при отправке рендера в студию — согласие на 10 с (`AssistantBus.confirmPaid`).
    private var paidAgreed: Int?
    /// Голос отправил кино‑прогулку: её экран спросит цену в панели (`askPaid`), а не своим окном.
    private var voiceCineAt: Date?
    /// Вопрос без ответа дольше двух минут — снят: «да» потом к нему не относится.
    static let heldLimit: TimeInterval = 120
    /// Как вернуть одно действие: трату, бюджет, задачу, запись журнала — со строкой журнала «Что делал ИИ» (отмена идёт через
    /// журнал) — или шаг студии.
    private enum UndoStep { case data(AssistantDataUndo, entry: UUID?), studio }
    /// Всё, что сделано по последней просьбе, по порядку: «отмени» и кнопка «Отменить» возвращают её целиком, а не последний шаг.
    private var undoSteps: [UndoStep] = []
    /// Для журнала: фраза, по которой помощник действует (после «да» — исходная просьба), и как её дали.
    private var journalSaid = ""
    private var journalSource: AIActionSource = .voice

    private init() {
        bus.studioDone.receive(on: DispatchQueue.main).sink { [weak self] outcome in
            MainActor.assumeIsolated {
                self?.lastStudioOutcome = outcome
                self?.outcomeSerial += 1
            }
        }.store(in: &subscriptions)
        // `assistantOpen = true` из любого места (справка, Siri, ссылка) — открыть и слушать; `false` — закончить разговор.
        bus.$assistantOpen.removeDuplicates().dropFirst().receive(on: DispatchQueue.main).sink { [weak self] open in
            MainActor.assumeIsolated {
                guard let self else { return }
                if open, !self.panelOpen { self.listen() } else if !open, self.panelOpen { self.endConversation() }
            }
        }.store(in: &subscriptions)
        tap.onLevel = { [weak self] level in
            Task { @MainActor in self?.receive(level: level) }
        }
        // Ника создаётся вместе с окном помощника, на первом кадре: здесь — только подписки. Разговоры — с диска в фоне,
        // аудио‑движок и голос — при первом разговоре, сеть и замер — при первом открытии (`prepare`).
        AssistantConversation.loadInBackground { [weak self] stored in self?.conversationsDidLoad(stored) }
        let center = NotificationCenter.default
        // В фоне не слушаем: звонок замирает (микрофон отпущен), вернулись — слушает снова; обычный разговор кончается.
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.interrupted() }
        })
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.resumeCall() }
        })
        // Звонок телефона, Siri, будильник: микрофон отпускаем; кончилось — звонок с Никой продолжается.
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            MainActor.assumeIsolated {
                if raw == AVAudioSession.InterruptionType.began.rawValue {
                    self?.interrupted()
                } else if UIApplication.shared.applicationState == .active {
                    self?.resumeCall()
                }
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.engineRunning = false
                self.voiceProcessing = false
                VoiceSession.shared.end(.call)
                // Прежний движок после сброса звука не годится — следующий разговор создаст новый.
                self.engineStorage = nil
                // Звук перезапустила система: звонок поднимает микрофон заново, обычный разговор кончается.
                self.interrupted()
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(600))
                    self?.resumeCall()
                }
            }
        })
    }

    private var store: AppStore? { HelperCenter.shared.store }

    // MARK: Разговор: начать, перебить, закончить

    /// Одно касание: открыть панель и сразу слушать. Говорит — замолкает и слушает. Думает — бросает старую фразу и слушает.
    func listen() {
        guard !sampleMode else { return }
        collapseTask?.cancel()
        openPanel()
        // Звонок начинается: соединение с сервером и распознаватель — заранее, пока человек только начинает говорить.
        // Баланс — тоже: цена рендера нужна к первой просьбе, иначе Ника ждёт его до 4 с и просит повторить.
        if !voiceScreen {
            AssistantClient.warmUp()
            _ = speechRecognizer()
            Haptics.selection()
            Task { await BillingCenter.shared.refresh() }
        }
        voiceScreen = true
        callSuspended = false
        callNote = nil
        callTopUp = nil
        ignoredInARow = 0
        needsTopUp = false
        if !bus.assistantOpen { bus.assistantOpen = true }
        typing = false
        lastSpokeAt = Date()
        turn += 1
        voice.stop()
        Task { await beginListening() }
    }

    /// Касание шара Ники: лист «Чем помочь?» без микрофона — голос включает кнопка микрофона в листе.
    func openSheet() {
        guard !sampleMode else { return }
        QAPerf.step("nika_sheet")
        Haptics.tap()
        collapseTask?.cancel()
        openPanel()
        voiceScreen = false
        if !bus.assistantOpen { bus.assistantOpen = true }
        Task { await BillingCenter.shared.refresh() }
    }

    /// «Спросить Нику про …» (поиск): панель открывается без микрофона, фраза уходит как написанная.
    func ask(_ text: String) {
        guard !sampleMode else { return }
        collapseTask?.cancel()
        openPanel()
        if !bus.assistantOpen { bus.assistantOpen = true }
        startTyping()
        send(typed: text)
    }

    /// Открыть панель: новый разговор после 15 минут тишины, прежние итоги и вопросы — прочь.
    private func openPanel() {
        prepare()
        if !panelOpen {
            panelOpen = true
            // Через 15 минут тишины — новый разговор (прежний сохранён); что помощник знает о человеке, остаётся в памяти.
            if Date().timeIntervalSince(lastActivity) > 15 * 60 { startFreshConversation() }
            if !keepSheetTurns { sheetFrom = history.count }
            keepSheetTurns = false
            outcome = nil
            usedStudio = false
            offline = false
            leaveNoConsent()
            heardSomething = false
            transcript = ""
            awaitingReply = false
            quickFailures = 0
            dropHeld()
            droppedHeld = nil
            warmUpVoice()
        }
    }

    /// Частые фразы — заранее живым голосом: звучат сразу и без связи.
    private func warmUpVoice() {
        let farewells = HumanVoice.voiceSetting == "male" ? Self.farewellsMale : Self.farewellsFemale
        voice.warmUp((Self.fillers + farewells + ["Готово."]).map(\.tr))
    }

    // MARK: Голос помощника: женский или мужской

    /// Сменить голос помощника ("female" / "male"). Имя по умолчанию меняется вместе с ним: «Ника» — «Макс».
    func chooseVoice(_ gender: String) {
        let next = gender == "male" ? "male" : "female"
        guard next != HumanVoice.voiceSetting else { return }
        // Имя помощника считается из голоса: шапка и подписи должны обновиться.
        AssistantMemory.shared.objectWillChange.send()
        UserDefaults.standard.set(next, forKey: HumanVoice.voiceKey)
        if panelOpen { warmUpVoice() }
    }

    /// «Говори мужским голосом» — сразу, без сервера помощника; отвечает уже новым голосом.
    private func changeVoiceSpoken(_ wish: AssistantSpeech.VoiceWish, said: String, turn myTurn: Int) async {
        switch wish {
        case .male: chooseVoice("male")
        case .female: chooseVoice("female")
        case .other: chooseVoice(HumanVoice.voiceSetting == "male" ? "female" : "male")
        }
        let words = (HumanVoice.voiceSetting == "male" ? "Готово, теперь говорю мужским голосом." : "Готово, теперь говорю женским голосом.").tr
        // «Отмени» после этого — не про прежнее действие (трату, задачу).
        outcome = nil
        remember(user: said, assistant: words)
        beginSpeaking()
        await voice.say(words, emotion: "good")
        guard turn == myTurn else { return }
        afterTurn(expectReply: false, turn: myTurn)
    }

    /// Ответ без сервера помощника: нет связи — только готовые фразы живым голосом (без ожидания сервера), остальное
    /// текстом; связь есть (отказ, нет согласия, ошибка разрешений) — обычный живой голос. Другим голосом — никогда.
    private func sayLocal(_ words: String, emotion: String?) async {
        if offline { await voice.sayOffline(words, emotion: emotion) } else { await voice.say(words, emotion: emotion) }
    }

    // MARK: Написать вместо голоса

    /// Клавиатура в панели: микрофон и речь — стоп, панель ждёт текст.
    func startTyping() {
        guard !sampleMode else { return }
        Haptics.tap()
        collapseTask?.cancel()
        turn += 1
        listenID += 1
        stopRecognition()
        voice.stop()
        stopAudio()
        problem = nil
        needsSettings = false
        needsTopUp = false
        // Из звонка, где не хватило кредитов: кнопка «Пополнить баланс» — здесь, в чате.
        if voiceScreen, let shortfall = callTopUp {
            needsTopUp = true
            paidShortfall = shortfall
        }
        callTopUp = nil
        phase = .idle
        typing = true
        voiceScreen = false
        lastSpokeAt = Date()
    }

    /// Снова голосом (кнопка микрофона в панели).
    func stopTyping() {
        guard typing else { return }
        listen()
    }

    /// Написанная фраза — как сказанная: помощник отвечает голосом и текстом и делает дело.
    func send(typed text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !sampleMode, panelOpen else { return }
        collapseTask?.cancel()
        turn += 1
        listenID += 1
        stopRecognition()
        voice.stop()
        typing = true
        problem = nil
        needsSettings = false
        needsTopUp = false
        heardSomething = true
        transcript = String(clean.prefix(AssistantLimits.text))
        lastSpokeAt = Date()
        phase = .thinking
        let said = transcript
        Task { await handle(said, typed: true) }
    }

    /// Siri: просьбе нужен экран (студия, скан, функция) — приложение открылось, помощник продолжает здесь: говорит
    /// ответ и делает, дальше — обычный разговор голосом. Ответ сервера уже есть: второй раз не спрашиваем.
    func continueFromSiri(said: String, reply: AssistantReply, request: AssistantRequest) {
        guard !sampleMode else { return }
        let myTurn = openForSiri(said: said)
        Task {
            // Приложение могло только запуститься: дать экранам и хранилищу появиться.
            _ = await waitUntil(seconds: 4, { HelperCenter.shared.store != nil })
            try? await Task.sleep(for: .milliseconds(400))
            guard turn == myTurn, panelOpen else { return }
            await perform(reply, said: said, request: request, turn: myTurn)
        }
    }

    /// Нет согласия на обработку нейросетью, а окно согласия есть только в открытом приложении: приложение открылось —
    /// фраза из Siri уходит в панель, как будто её сказали здесь, и окно согласия покажется над панелью.
    /// `refusedAt` — Siri уже получила отказ: ещё несколько секунд проверка отвечает «нет» без окна (`askServer`).
    func askFromSiri(said: String, refusedAt: Date?) {
        guard !sampleMode else { return }
        // Siri пообещала окно согласия: открытая панель без согласия забывает отказ (иначе фраза ушла бы в простые
        // команды), а недавний отказ — свой или Siri — пережидается один раз.
        let retry = [refusedAt, consentRefusedAt].compactMap { $0 }.max()
        let myTurn = openForSiri(said: said)
        leaveNoConsent()
        Task {
            _ = await waitUntil(seconds: 4, { HelperCenter.shared.store != nil })
            try? await Task.sleep(for: .milliseconds(400))
            guard turn == myTurn, panelOpen else { return }
            await handle(said, typed: true, source: .voice, consentRetry: retry)
        }
    }

    /// Панель для фразы из Siri: новая или продолженная беседа, фраза в панели, помощник «думает». Возвращает номер хода.
    private func openForSiri(said: String) -> Int {
        prepare()
        collapseTask?.cancel()
        if !panelOpen {
            panelOpen = true
            if Date().timeIntervalSince(lastActivity) > 15 * 60 { startFreshConversation() }
            if !keepSheetTurns { sheetFrom = history.count }
            keepSheetTurns = false
            outcome = nil
            usedStudio = false
            offline = false
            leaveNoConsent()
            awaitingReply = false
            quickFailures = 0
        }
        dropHeld()
        droppedHeld = nil
        // Siri получила ответ сервера — согласие уже есть: панель тоже выходит из «Без согласия».
        if noConsent, AIConsent.shared.isGranted { leaveNoConsent() }
        if !bus.assistantOpen { bus.assistantOpen = true }
        typing = false
        ignoredInARow = 0
        needsTopUp = false
        problem = nil
        needsSettings = false
        heardSomething = true
        transcript = String(said.prefix(AssistantLimits.text))
        journalSaid = said
        journalSource = .voice
        turn += 1
        listenID += 1
        stopRecognition()
        voice.stop()
        lastSpokeAt = Date()
        lastActivity = Date()
        phase = .thinking
        return turn
    }

    /// Касание шара в панели или на экране.
    func orbTapped() {
        QAPerf.step("nika_orb")
        Haptics.tap()
        guard panelOpen else { listen(); return }
        switch phase {
        case .listening:
            if transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                // Звонок кнопкой на шаре не кончается — только «Завершить».
                if !voiceScreen { endConversation() }
            } else {
                finishUtterance()
            }
        case .idle, .thinking, .speaking:
            listen()
        }
    }

    /// Закончить разговор: микрофон и речь — стоп, панель сворачивается. Начатые действия доделываются.
    func endConversation() {
        turn += 1
        listenID += 1
        collapseTask?.cancel()
        stopRecognition()
        voice.stop()
        stopAudio()
        phase = .idle
        panelOpen = false
        typing = false
        voiceScreen = false
        awaitingReply = false
        dropHeld()
        droppedHeld = nil
        paidAgreed = nil
        voiceCineAt = nil
        fillerSpeaking = false
        ignoredInARow = 0
        if bus.assistantOpen { bus.assistantOpen = false }
        transcript = ""
        problem = nil
        needsSettings = false
        needsTopUp = false
        focusCleared = false
        memoryOffer = []
        callSuspended = false
        callNote = nil
        callTopUp = nil
        dozing = false
        pendingLatency = nil
        recognizerCache = nil
    }

    // MARK: Звонок: «Чат», перерывы, возвращение

    /// Касание затемнения над листом закрывает лист — кроме звонка: его кончают только «Чат» и «Завершить».
    func scrimTapped() {
        guard !voiceScreen || typing else { return }
        endConversation()
    }

    /// Первое открытие Ники: следить за сетью (распознавание и ответы без связи) и прочитать последний замер скорости.
    private func prepare() {
        guard !prepared else { return }
        prepared = true
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let ok = path.status == .satisfied
            Task { @MainActor in self?.online = ok }
        }
        pathMonitor.start(queue: DispatchQueue(label: "assistant.network"))
        loadLatency()
    }

    /// Последний замер скорости — и для настроек помощника, если их открыли до первого разговора.
    func loadLatency() {
        if latency == nil { latency = VoiceLatency.history.last }
    }

    /// Шары Ники движутся, пока она слушает речь (или говорит — это `NikaMotion` узнаёт от голоса сам).
    private func orbMotionChanged() {
        NikaMotion.shared.setListening(phase == .listening && !dozing)
    }

    /// «Чат» в голосовом режиме: микрофон и речь — стоп, та же беседа перепиской (реплики звонка уже в ней).
    func switchToChat() {
        guard voiceScreen else { return }
        startTyping()
    }

    /// Идёт звонок: панель открыта голосом и не переключена на переписку.
    private var inCall: Bool { panelOpen && voiceScreen && !typing && !sampleMode }

    /// Приложение ушло в фон или звук забрала система (звонок, Siri): звонок замирает и отпускает микрофон, обычный
    /// разговор кончается, как раньше. Переписка остаётся открытой: ответ на отправленный вопрос не теряется.
    private func interrupted() {
        guard inCall else {
            if panelOpen, !engineRunning, typing || phase == .idle { voice.stop() } else { endConversation() }
            return
        }
        suspendCall()
    }

    /// Звонок замирает: микрофон и речь отпущены, круг прерван. Продолжит `resumeCall` — приложение снова на экране,
    /// перерыв звука кончился, панель снова видна.
    private func suspendCall() {
        turn += 1
        listenID += 1
        collapseTask?.cancel()
        stopRecognition()
        voice.stop()
        stopAudio()
        dozing = false
        pendingLatency = nil
        fillerSpeaking = false
        phase = .idle
        callSuspended = true
    }

    /// Перерыв кончился, приложение снова на экране: звонок слушает дальше (новые наушники, маршрут — микрофон заново).
    private func resumeCall() {
        guard callSuspended, inCall, !panelIsHidden else { return }
        guard UIApplication.shared.applicationState == .active else { return }
        callSuspended = false
        turn += 1
        lastSpokeAt = Date()
        Task { await beginListening() }
    }

    /// Первый звук ответа (не «Секунду…»): замер «конец фразы → первый звук» — в журнал и настройки.
    private func firstSound() {
        guard let pending = pendingLatency, !fillerSpeaking else { return }
        pendingLatency = nil
        let now = Date()
        let measured = VoiceLatency(pause: pending.detected.timeIntervalSince(pending.spokeEnd),
                                    server: pending.reply.map { $0.timeIntervalSince(pending.detected) },
                                    voice: now.timeIntervalSince(pending.reply ?? pending.detected),
                                    total: now.timeIntervalSince(pending.spokeEnd), at: now, call: voiceScreen)
        VoiceLatency.record(measured)
        latency = measured
    }

    /// Панель спрятана (экран камеры, «Поделиться», системное окно) или снова видна. Спрятана — микрофон не держим:
    /// слушает — сразу, говорит или думает — когда договорит (afterTurn). Звонок при этом замирает и, когда панель снова
    /// видна, слушает дальше: его кончают только «Чат» и «Завершить». Обычный разговор кончается.
    func panelHidden(_ hidden: Bool) {
        panelIsHidden = hidden
        guard panelOpen else { return }
        guard hidden else {
            resumeCall()
            return
        }
        guard phase == .listening || phase == .idle else { return }
        if inCall { suspendCall() } else { endConversation() }
    }

    /// «Забыть всё» в настройках: нить разговора тоже.
    func forgetConversation() {
        removeAllConversations()
        lastActivity = .distantPast
        dropHeld()
        droppedHeld = nil
        undoSteps = []
        journalSaid = ""
        memoryOffer = []
        // «Забыть всё»: и просьба, отложенная до согласия, — тоже.
        consentPendingPhrase = nil
        consentPendingSource = .voice
    }

    // MARK: Слушать

    private func beginListening() async {
        let myTurn = turn
        let replay = replayNextListen
        let replayFrom = replaySince
        replayNextListen = false
        replaySince = nil
        stopRecognition()
        dozing = false
        pendingLatency = nil
        problem = nil
        needsSettings = false
        needsTopUp = false
        guard !panelIsHidden else {
            if inCall { suspendCall() } else { endConversation() }
            return
        }
        guard await ensurePermissions(), turn == myTurn, panelOpen, !typing else { return }
        guard let recognizer = speechRecognizer() else {
            await explain("Распознавание речи на этом языке недоступно.", settings: false, turn: myTurn)
            return
        }
        let onDevice = recognizesOnDevice(recognizer)
        guard recognizer.isAvailable || onDevice else {
            await explain(online ? "Распознавание речи сейчас недоступно. Попробуйте через минуту." : "Нет интернета — без него я плохо слышу. Проверьте связь.",
                          settings: false, turn: myTurn)
            return
        }
        do { try startAudio() } catch {
            await explain("Микрофон сейчас занят другим приложением.", settings: false, turn: myTurn)
            return
        }
        guard turn == myTurn, panelOpen else { return }
        listenID += 1
        transcript = ""
        carried = ""
        listenStartedAt = Date()
        lastChangeAt = Date()
        lastLoudAt = .distantPast
        phase = .listening
        bus.assistantListening = true
        // В звонке круг повторяется после каждого ответа — вибрация только у обычного разговора.
        if !voiceScreen { Haptics.selection() }
        startRecognition(recognizer, onDevice: onDevice, replay: replay, from: replayFrom)
        startWatchdog(listenID)
    }

    /// Распознаватель языка речи: один на разговор (сменили язык приложения — новый).
    private func speechRecognizer() -> SFSpeechRecognizer? {
        let locale = Self.speechLocale
        if let cached = recognizerCache, cached.locale.identifier == locale.identifier { return cached }
        recognizerCache = SFSpeechRecognizer(locale: locale)
        return recognizerCache
    }

    /// Сервер Apple распознаёт русскую речь гораздо лучше телефона (на телефоне Ника чаще слышала не то и не открывала
    /// нужное) — на устройстве только без интернета. И в звонке тоже.
    private func recognizesOnDevice(_ recognizer: SFSpeechRecognizer) -> Bool {
        recognizer.supportsOnDeviceRecognition && !online
    }

    private func startRecognition(_ recognizer: SFSpeechRecognizer, onDevice: Bool, replay: Bool = false, from: TimeInterval? = nil) {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = onDevice
        recognizingOnDevice = onDevice
        request.addsPunctuation = true
        request.taskHint = .dictation
        request.contextualStrings = contextualStrings()
        recognitionSerial += 1
        let serial = recognitionSerial
        self.request = request
        tap.setRequest(request, replay: replay, from: from)
        recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let failed = error != nil
            Task { @MainActor in self?.recognized(text, final: isFinal, failed: failed, serial: serial) }
        }
    }

    private func recognized(_ text: String?, final isFinal: Bool, failed: Bool, serial: Int) {
        guard serial == recognitionSerial, phase == .listening else { return }
        if let text, !text.isEmpty {
            quickFailures = 0
            let full = carried.isEmpty ? text : carried + " " + text
            if deaf { deaf = false; callNote = nil }
            if full != transcript {
                transcript = full
                lastChangeAt = Date()
                heardSomething = true
            }
        }
        guard isFinal || failed else { return }
        let said = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        // Человек ещё говорит (распознавание оборвалось само, а пауза не кончилась) — слушаем дальше, сказанное копим.
        let stillTalking = !said.isEmpty
            && Date().timeIntervalSince(lastChangeAt) < AssistantPhraseEnd.pause(for: said, call: voiceScreen, onDevice: recognizingOnDevice,
                                                                                 expectingReply: awaitingReply)
        if !said.isEmpty && !stillTalking {
            finishUtterance()
            return
        }
        carried = said
        // Распознавание падает сразу (нет связи с сервисом Apple, диктовка выключена) — не крутим его без остановки:
        // пауза растёт (0,4 → 0,8 → 1,6 → 3,2 с), после пяти сбоев подряд помощник объясняет, что случилось.
        guard failed, said.isEmpty, Date().timeIntervalSince(listenStartedAt) < 1.5 else {
            restartRecognition()
            return
        }
        quickFailures += 1
        // Звонок сам не кончается: распознавание пробуем снова, не чаще раза в 3,2 с, — и пишем под шаром, почему тихо.
        if voiceScreen, quickFailures == 5 {
            deaf = true
            callNote = "Распознавание речи не отвечает. Можно написать — кнопка «Чат»".tr
        }
        guard quickFailures < 5 || voiceScreen else {
            quickFailures = 0
            let myTurn = turn
            let text = online ? "Не получается распознать речь — сервис распознавания не отвечает. Попробуйте через минуту или напишите мне: кнопка с клавиатурой вверху."
                              : "Нет интернета — без него я плохо слышу. Проверьте связь или напишите мне: кнопка с клавиатурой вверху."
            Task { await explain(text, settings: false, turn: myTurn) }
            return
        }
        restartRecognition(after: min(3.2, 0.4 * pow(2, Double(min(quickFailures, 5) - 1))))
    }

    /// Новое распознавание без остановки микрофона — тихо слушаем дальше (после сбоя — с паузой).
    private func restartRecognition(after delay: Double = 0) {
        guard let recognizer = speechRecognizer() else { return }
        tap.setRequest(nil)
        request?.endAudio()
        recognition?.cancel()
        listenStartedAt = Date()
        guard delay > 0 else {
            startRecognition(recognizer, onDevice: recognizesOnDevice(recognizer))
            return
        }
        // Пока пауза — старые ответы распознавания не принимаем.
        recognitionSerial += 1
        request = nil
        recognition = nil
        let id = listenID
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, self.listenID == id, self.phase == .listening, self.request == nil else { return }
            self.listenStartedAt = Date()
            self.startRecognition(recognizer, onDevice: self.recognizesOnDevice(recognizer))
        }
    }

    /// Конец фразы: пауза после последнего слова (дольше, если фраза оборвалась на «и», «в», «потом»). Молчание разговор не заканчивает.
    private func startWatchdog(_ id: Int) {
        watchdog?.cancel()
        // Звонок проверяет паузу чаще: 50 мс вместо 100 — конец фразы замечается раньше.
        let tick = voiceScreen ? 50 : 100
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(tick))
                guard let self, self.listenID == id, self.phase == .listening else { return }
                self.checkEndOfUtterance()
            }
        }
    }

    private func checkEndOfUtterance() {
        let now = Date()
        let said = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let quiet = now.timeIntervalSince(lastLoudAt)
        let waited = now.timeIntervalSince(listenStartedAt)
        if said.isEmpty {
            if voiceScreen {
                // Звонок: тишина его не кончает — Ника молча ждёт. 20 с без голоса — распознавание «дремлет»
                // (CPU почти ноль), микрофон меряет громкость; голос будит распознавание (`wake`). Не раньше: ответ
                // Нике обдумывают и дольше 8 с, и начало такой фразы не должно зависеть от пробуждения.
                if dozing { return }
                if waited > 15 && quiet > 20 && request != nil { doze(); return }
                if waited > 50 && quiet > 1.0 && request != nil { restartRecognition() }
                return
            }
            // Молчание не обрывает разговор сразу: панель открыта — слушаем. Распознавание живёт около минуты —
            // перезапускаем заранее. 3 минуты без обращений к помощнику — микрофон выключается, панель сворачивается.
            if now.timeIntervalSince(lastSpokeAt) > Self.idleLimit {
                Haptics.selection()
                endConversation()
                return
            }
            if waited > 50 && quiet > 1.0 && request != nil { restartRecognition() }
            return
        }
        if waited > 55 && now.timeIntervalSince(lastChangeAt) > 0.6 && request != nil { carried = said; restartRecognition(); return }
        // Звонок: ~1,2 с тишины после последнего слова — конец фразы (обрыв на «и», «в» — 2,0 с, одно слово — 1,8 с);
        // обычный разговор — 1,7–2,9 с. Правило и его проверки — `AssistantPhraseEnd` (Tests/AssistantBrain).
        if AssistantPhraseEnd.isEnd(said, call: voiceScreen, onDevice: recognizingOnDevice, expectingReply: awaitingReply,
                                    sinceChange: now.timeIntervalSince(lastChangeAt), quiet: quiet) {
            finishUtterance()
        }
    }

    /// Долгая тишина в звонке: распознавание останавливается, микрофон и громкость остаются.
    private func doze() {
        recognitionSerial += 1
        tap.setRequest(nil)
        request?.endAudio()
        recognition?.cancel()
        request = nil
        recognition = nil
        carried = ""
        dozing = true
        tap.keepRecent()
    }

    /// Человек заговорил в тишине: распознавание просыпается и сразу получает последние 0,8 с звука — первое слово
    /// не теряется.
    private func wake() {
        guard dozing, phase == .listening, let recognizer = speechRecognizer() else { return }
        dozing = false
        listenStartedAt = Date()
        lastChangeAt = Date()
        startRecognition(recognizer, onDevice: recognizesOnDevice(recognizer), replay: true)
    }

    private func finishUtterance() {
        let said = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        // Когда человек замолчал: последний громкий звук (если он был недавно), иначе последнее новое слово.
        let now = Date()
        let spokeEnd = now.timeIntervalSince(lastLoudAt) < 4 ? max(lastLoudAt, listenStartedAt) : lastChangeAt
        stopRecognition()
        guard !said.isEmpty else { phase = .idle; return }
        phase = .thinking
        pendingLatency = (spokeEnd: min(spokeEnd, now), detected: now, reply: nil)
        Task { await handle(said) }
    }

    private func stopRecognition() {
        watchdog?.cancel()
        watchdog = nil
        dozing = false
        recognitionSerial += 1
        tap.setRequest(nil)
        request?.endAudio()
        recognition?.cancel()
        request = nil
        recognition = nil
        if bus.assistantListening { bus.assistantListening = false }
        if bus.assistantLevel != 0 { bus.assistantLevel = 0 }
    }

    // MARK: Микрофон и звук

    /// Запись и речь — в одной сессии и в одном движке с эхоподавлением: помощник не слышит сам себя, человек может его
    /// перебить, а голос Ники весь звонок звучит одинаково.
    private func startAudio() throws {
        let sound = VoiceSession.shared
        sound.onBorrow = { [weak self] taken in self?.soundBorrowed(taken) }
        // Движок уже идёт — режим прежний, каким бы он ни был: сменить его посреди звонка — сменить громкость и тембр.
        try sound.begin(.call, processing: !engineRunning || voiceProcessing)
        guard !engineRunning else { return }
        do {
            try startEngine(processing: true)
        } catch {
            // Без эхоподавления режим звонка только убавляет громкость — обычный режим.
            try sound.begin(.call, processing: false)
            try startEngine(processing: false)
        }
        engineRunning = true
    }

    private func startEngine(processing: Bool) throws {
        let input = engine.inputNode
        if processing != voiceProcessing {
            do {
                try input.setVoiceProcessingEnabled(processing)
                voiceProcessing = processing
            } catch {
                if processing { throw error }
            }
            if voiceProcessing {
                // Музыку других приложений в разговоре приглушать как можно меньше: речь Ники — уже не «посторонний звук».
                var ducking = input.voiceProcessingOtherAudioDuckingConfiguration
                ducking.enableAdvancedDucking = false
                ducking.duckingLevel = .min
                input.voiceProcessingOtherAudioDuckingConfiguration = ducking
            }
        }
        // Речь Ники — в этом же движке, до его запуска. Формат выхода — какой сейчас у телефона: после наушников он другой.
        voice.join(engine)
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: nil)
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw VoiceError.noInput }
        let tap = self.tap
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in tap.consume(buffer) }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
    }

    /// Микрофон и речь замолкают сразу, а сам движок останавливается не на главном потоке: панель уходит без задержки.
    private func stopAudio() {
        voice.leave()
        if engineRunning { engine.inputNode.removeTap(onBus: 0) }
        VoiceSession.shared.end(.call, stopping: engineRunning ? engine : nil)
        engineRunning = false
    }

    /// Диктовка или видео со звуком взяли звук на время: звонок замирает и продолжается, когда они кончились.
    private func soundBorrowed(_ taken: Bool) {
        if taken {
            if inCall { suspendCall() } else { stopAudio() }
        } else {
            resumeCall()
        }
    }

    private enum VoiceError: Error { case noInput }

    private func ensurePermissions() async -> Bool {
        let myTurn = turn
        var speech = SFSpeechRecognizer.authorizationStatus()
        if speech == .notDetermined {
            speech = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
        }
        guard speech == .authorized else {
            await explain("Мне нужно разрешение на распознавание речи — включите его в Настройках, и поговорим.", settings: true, turn: myTurn)
            return false
        }
        var microphone = AVAudioApplication.shared.recordPermission == .granted
        if !microphone, AVAudioApplication.shared.recordPermission == .undetermined {
            microphone = await AVAudioApplication.requestRecordPermission()
        }
        guard microphone else {
            await explain("Мне нужен доступ к микрофону — включите его в Настройках, и поговорим.", settings: true, turn: myTurn)
            return false
        }
        return true
    }

    /// Помощник объясняет по‑человечески, что ему нужно, — подписью и голосом.
    private func explain(_ text: String, settings: Bool, turn myTurn: Int) async {
        guard turn == myTurn else { return }
        stopRecognition()
        problem = text.tr
        needsSettings = settings
        phase = .speaking
        Haptics.warning()
        await sayLocal(text.tr, emotion: "sorry")
        guard turn == myTurn else { return }
        phase = .idle
        stopAudio()
        // Звонок сам не закрывается: объяснение остаётся в чате, микрофон снова — кнопкой.
        if voiceScreen {
            voiceScreen = false
            return
        }
        scheduleCollapse(after: settings ? 14 : 8)
    }

    fileprivate func receive(level: Double) {
        switch phase {
        case .listening:
            // Шару хватает шага 0,05: в тишине громкость почти не меняется — и шар с полосой вкладок не перерисовываются
            // 20 раз в секунду.
            let shown = (level * 20).rounded() / 20
            if bus.assistantLevel != shown { bus.assistantLevel = shown }
            let threshold = max(0.38, ambient + 0.15)
            // Дремлющее распознавание будит и тихий голос (порог ниже): лишнее пробуждение (кашель, дверь) само
            // задремлет через 20 с, а пропущенное слово — потеря.
            if dozing, level > max(0.25, ambient + 0.08) { wake() }
            if level > threshold {
                lastLoudAt = Date()
            } else {
                ambient = ambient * 0.96 + level * 0.04
            }
        case .speaking where voice.isSpeaking && bargeInAllowed:
            bargeInCheck(level)
        default:
            break
        }
    }

    /// Человек заговорил поверх помощника (громче эха речи дольше 0,3 с) — помощник замолкает и слушает.
    private func bargeInCheck(_ level: Double) {
        let now = Date()
        let threshold = max(0.55, min(0.85, echoFloor + 0.2))
        guard now.timeIntervalSince(speechStartedAt) > 0.4 else {
            echoFloor = max(echoFloor * 0.9, level * 0.9)
            return
        }
        if level > threshold {
            if loudSince == nil { loudSince = now }
            if let since = loudSince, now.timeIntervalSince(since) >= 0.3 {
                loudSince = nil
                Haptics.tap()
                // Человек говорит уже 0,3 с: распознавание начнёт с его первых слов, а не с середины фразы, — и не с
                // хвоста речи Ники перед ними (с 0,15 с до начала громкого звука).
                replayNextListen = voiceScreen
                replaySince = ProcessInfo.processInfo.systemUptime - now.timeIntervalSince(since) - 0.15
                listen()
            }
        } else {
            loudSince = nil
            echoFloor = echoFloor * 0.92 + level * 0.08
        }
    }

    private static var speechLocale: Locale {
        Locale(identifier: HumanVoice.speechLocale(HumanVoice.languageCode))
    }

    // MARK: Думать и отвечать

    /// source — как дали фразу, для журнала «Что делал ИИ» (nil — по `typed`: текстом или голосом).
    private func handle(_ text: String, typed: Bool = false, source: AIActionSource? = nil, consentRetry: Date? = nil) async {
        let myTurn = turn
        lastActivity = Date()
        journalSaid = text
        journalSource = source ?? (typed ? .text : .voice)
        // Помощник спросил «делаем?»: «да» — делает, «нет» — ничего не трогает (без сервера и кредитов). Другая фраза —
        // новая просьба: вопрос снят, отложенное не делается.
        let answering = held != nil
        if let waiting = held {
            if Date().timeIntervalSince(waiting.at) > Self.heldLimit {
                dropHeld()
            } else {
                // Платное (рендер, кино‑прогулка) — только чистое «да»: «давай потом», «да, но дешевле» денег не тратят.
                switch AssistantConfirm.answer(text, strict: waiting.renderCredits != nil || waiting.start != nil, about: confirmQuestion) {
                case .yes:
                    lastSpokeAt = Date()
                    await confirmHeld(said: text, turn: myTurn)
                    return
                case .no:
                    lastSpokeAt = Date()
                    await declineHeld(said: text, turn: myTurn)
                    return
                case .other:
                    // «Э‑э», «ну» — не ответ: вопрос остаётся, слушаем дальше. Другая фраза — новая просьба.
                    if !typed, AssistantSpeech.isNoise(text, expectingReply: false) {
                        keepListening(turn: myTurn)
                        return
                    }
                    dropHeld()
                    droppedHeld = waiting
                }
            }
        }
        // Без согласия «好了，我同意» — согласие, а не «пока».
        if Self.isGoodbye(text), !(noConsent && AssistantSpeech.asksForConsent(text)) {
            lastSpokeAt = Date()
            await goodbye(turn: myTurn)
            return
        }
        // «Говори мужским голосом», «смени голос» — сразу, без сервера помощника.
        if let wish = AssistantSpeech.voiceWish(text) {
            lastSpokeAt = Date()
            await changeVoiceSpoken(wish, said: text, turn: myTurn)
            return
        }
        // «Отмени», «верни как было» после действия помощника — сразу, без сервера и кредитов.
        if canUndo, AssistantSpeech.isUndo(text) {
            lastSpokeAt = Date()
            await undoSpoken(said: text, turn: myTurn)
            return
        }
        // «Угу», «ну», «так», обрывок в одну букву — не просьба: молча слушаем дальше и не тратим кредиты.
        // На вопрос помощника короткое «да» или «нет» — ответ, его отправляем.
        if !typed, AssistantSpeech.isNoise(text, expectingReply: awaitingReply) {
            keepListening(turn: myTurn)
            return
        }
        // Согласия на обработку нейросетью нет — до конца разговора фраза не уходит с телефона: простые команды — сами.
        // Согласие уже дали (кнопкой в панели или в настройках) — снова обычный разговор.
        if noConsent, AIConsent.shared.isGranted { leaveNoConsent() }
        if noConsent {
            lastSpokeAt = Date()
            outcome = nil
            // «Даю согласие», «согласен» — окно согласия: «Разрешить» человек нажимает сам. «Добавь задачу получить
            // согласие соседей» — команда: её выполним сами. На вопрос помощника «согласна, но только пять тысяч» — ответ
            // на вопрос, а не про согласие: окно не навязываем.
            let onlyConsent = AssistantSpeech.isOnlyConsent(text)
            if AssistantSpeech.asksForConsent(text), deviceSteps(text).isEmpty, !answering || onlyConsent {
                // «Я согласен, посчитай смету» — кроме согласия есть просьба: после «Разрешить» её разберёт сервер.
                if !onlyConsent {
                    consentPendingPhrase = text
                    consentPendingSource = journalSource
                }
                await offerConsent(turn: myTurn)
                return
            }
            phase = .thinking
            await fallback(text, noConsent: true, turn: myTurn)
            return
        }
        phase = .thinking
        offline = false
        outcome = nil
        let request = makeRequest(text, typed: typed)
        let filler = startFiller(after: fillerDelay, turn: myTurn)
        do {
            let reply = try await askServer(request, consentRetry: consentRetry, turn: myTurn)
            filler.cancel()
            guard turn == myTurn else { return }
            if pendingLatency != nil { pendingLatency?.reply = Date() }
            if !reply.addressed, reply.actions.isEmpty {
                // Говорили не с помощником (между собой, по телефону, телевизор) — он молчит и слушает дальше.
                ignoredInARow += 1
                await letFillerFinish(turn: myTurn)
                keepListening(turn: myTurn)
                return
            }
            ignoredInARow = 0
            lastSpokeAt = Date()
            await letFillerFinish(turn: myTurn)
            guard turn == myTurn else { return }
            await perform(reply, said: text, request: request, turn: myTurn)
        } catch {
            filler.cancel()
            guard turn == myTurn else { return }
            lastSpokeAt = Date()
            await letFillerFinish(turn: myTurn)
            guard turn == myTurn else { return }
            // Не дали согласия на обработку нейросетью — тоже не «нет связи»: простые команды разберём сами.
            if error is AIConsentDeclined {
                consentRefusedAt = Date()
                await fallback(text, noConsent: true, turn: myTurn)
                return
            }
            // Кончились кредиты или дневной лимит — это не «нет связи»: простые команды выполним сами и скажем как есть.
            // Ошибка самого сервера при живой сети — тоже не «нет связи»: Ника говорит живым голосом, а не молчит.
            await fallback(text, refusal: Self.refusal(error), connectionLost: !online || Self.lostConnection(error), turn: myTurn)
        }
    }

    /// Запрос к серверу. `consentRetry` — фраза пришла из Siri, которая не смогла спросить согласие (окно — только в
    /// открытом приложении): несколько секунд после её отказа проверка согласия отвечает «нет» без окна. Отказ пришёл
    /// мгновенно (окна не было) — дождаться конца этих секунд и спросить ещё раз, уже с окном.
    private func askServer(_ request: AssistantRequest, consentRetry refusedAt: Date?, turn myTurn: Int) async throws -> AssistantReply {
        let started = Date()
        let reply: AssistantReply
        do {
            reply = try await AssistantClient.ask(request)
        } catch let error as AIConsentDeclined {
            guard let refusedAt, Date().timeIntervalSince(started) < AIConsentRefusal.unseenWithin else { throw error }
            let quiet = AIConsent.quietAfterDecline + 0.5
            let wait = refusedAt.addingTimeInterval(quiet).timeIntervalSinceNow
            guard wait > 0 else { throw error }
            try? await Task.sleep(for: .seconds(min(wait, quiet)))
            guard turn == myTurn, panelOpen else { throw error }
            reply = try await AssistantClient.ask(request)
        }
        // Сервер ответил — связь есть: дальше снова живой голос, а не голос iPhone работы без сервера.
        voice.serverAnswered()
        return reply
    }

    // MARK: Согласие на обработку нейросетью

    /// Новый разговор или согласие дали: снова обычный разговор с сервером.
    private func leaveNoConsent() {
        noConsent = false
        noConsentExplained = false
        consentRefusedAt = nil
        consentPendingPhrase = nil
    }

    /// Кнопка «Дать согласие» в панели (после отказа): окно согласия.
    func giveConsent() {
        guard noConsent, phase != .thinking else { return }
        Haptics.tap()
        collapseTask?.cancel()
        // Кнопка видна и пока помощник слушает: микрофон — стоп, дальше окно согласия (кнопка сразу прячется).
        turn += 1
        listenID += 1
        stopRecognition()
        voice.stop()
        transcript = ""
        lastSpokeAt = Date()
        lastActivity = Date()
        phase = .thinking
        let myTurn = turn
        Task { await offerConsent(turn: myTurn) }
    }

    /// Окно согласия по просьбе человека. «Разрешить» — помощник отвечает на просьбу, которую без согласия не понял, или
    /// слушает; «Не сейчас» — остаются простые команды. Голосом согласие не дают: в окне нужно нажать самому.
    private func offerConsent(turn myTurn: Int) async {
        guard offeringTurn != myTurn else { return }
        offeringTurn = myTurn
        defer { if offeringTurn == myTurn { offeringTurn = nil } }
        phase = .thinking
        // Только что отказали — несколько секунд проверка отвечает «нет» без окна: дождаться их конца.
        if let refused = consentRefusedAt {
            let quiet = AIConsent.quietAfterDecline + 0.3
            let wait = refused.addingTimeInterval(quiet).timeIntervalSinceNow
            if wait > 0 { try? await Task.sleep(for: .seconds(min(wait, quiet))) }
        }
        guard turn == myTurn, panelOpen else { return }
        let granted = await AIConsent.require(.voice)
        guard turn == myTurn, panelOpen else { return }
        guard granted else {
            consentRefusedAt = Date()
            afterTurn(expectReply: false, turn: myTurn)
            return
        }
        let phrase = consentPendingPhrase
        let source = consentPendingSource
        leaveNoConsent()
        if let phrase {
            transcript = phrase
            offeringTurn = nil
            await handle(phrase, typed: true, source: source)
            return
        }
        beginSpeaking()
        Haptics.success()
        await voice.say("Спасибо! Теперь я понимаю любые просьбы.".tr, emotion: "good")
        afterTurn(expectReply: true, turn: myTurn)
    }

    private static let fillers = ["Секунду…", "Так, сейчас посмотрю.", "Минутку."]

    /// Через сколько секунд раздумий сервера звучит «секунду»: обычно он отвечает за 2–3 с — раньше заполнитель лишь
    /// отодвинул бы ответ (он ждёт, пока «секунду» договорит). В звонке тишина заметнее — чуть раньше, чем в разговоре.
    private var fillerDelay: Double { voiceScreen ? 3.0 : 3.2 }

    /// Сервер думает дольше обычного — короткое «секунду», как сказал бы человек. Ответ его не ждёт (`letFillerFinish`).
    private func startFiller(after delay: Double, turn myTurn: Int) -> Task<Void, Never> {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            // Окно согласия на экране — человек читает: не перебиваем.
            guard let self, !Task.isCancelled, self.turn == myTurn, self.phase == .thinking, AIConsent.shared.asking == nil else { return }
            self.fillerSpeaking = true
            await self.voice.say((Self.fillers.randomElement() ?? "Секунду…").tr)
            self.fillerSpeaking = false
        }
    }

    /// Ответ пришёл, а «секунду» уже звучит — дать ей договорить (не дольше 0,8 с). Ещё не зазвучала (звук качается) —
    /// не ждём: речь ответа сама её остановит, и ответ не опаздывает из‑за заполнителя.
    private func letFillerFinish(turn myTurn: Int) async {
        let deadline = Date().addingTimeInterval(0.8)
        while fillerSpeaking, voice.isSounding, turn == myTurn, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        fillerSpeaking = false
    }

    /// Фраза была не к помощнику или это шум — слушаем дальше молча. Три таких подряд — люди говорят между собой:
    /// микрофон выключается, панель скоро свернётся (коснуться шара — снова слушает).
    private func keepListening(turn myTurn: Int) {
        guard turn == myTurn, panelOpen else { return }
        transcript = ""
        if typing {
            phase = .idle
            return
        }
        // Звонок не отдыхает: посторонняя речь — Ника молча слушает дальше.
        guard ignoredInARow < 3 || voiceScreen else {
            ignoredInARow = 0
            stopRecognition()
            phase = .idle
            stopAudio()
            scheduleCollapse(after: 8)
            return
        }
        Task { await beginListening() }
    }

    /// Связи с сервером нет на самом деле: телефон без сети, сервер недоступен по сети или не настроен в сборке. Долгий
    /// ответ ИИ, ошибка сервера, непонятный ответ — связь есть: живой голос работает.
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

    private func perform(_ reply: AssistantReply, said: String, request: AssistantRequest, turn myTurn: Int) async {
        learn(reply, said: said)
        // Удаление, стены, бюджет, траты — только после «да»: безопасное до них — сразу, остальное ждёт ответа.
        if let cut = firstHeld(reply.actions) {
            await hold(reply, at: cut, said: said, request: request, turn: myTurn)
            return
        }
        droppedHeld = nil
        remember(user: said, assistant: reply.say)
        await finish(reply, actions: reply.actions, said: said, request: request, turn: myTurn)
    }

    /// Сказать ответ и сделать действия; дальше — второй круг (если нужен) или следующий шаг разговора.
    /// request nil — второго круга не будет (это уже доклад итогов).
    private func finish(_ reply: AssistantReply, actions: [AssistantAction], said: String, request: AssistantRequest?, turn myTurn: Int) async {
        beginSpeaking()
        // Вопрос Ники — ответ ждём уже с первого слова: «да» или «3», сказанные поверх вопроса, — ответ, а не шум.
        let expects = AssistantSpeech.expectsReply(reply)
        awaitingReply = expects
        let words = reply.say
        let speech = Task { if !words.isEmpty { await self.voice.say(words, emotion: reply.emotion) } }
        let (results, ends) = await runActions(actions)
        await speech.value
        guard turn == myTurn, panelOpen else { return }
        if ends {
            endConversation()
            return
        }
        // «Узнать» (что стоит в комнате, какие размеры) или что‑то не вышло — второй круг: помощник говорит итог
        // своими словами («В спальне кровать, шкаф и комод», «Ковра там нет — может, в гостиной?»).
        let asked = request.map { request in actions.contains { AssistantToolCatalog.isQuery($0.name, in: request.tools) } } ?? false
        if let request, reply.reportsResults, !results.isEmpty, asked || results.contains(where: { !$0.ok }) {
            await report(results, spoken: words, said: said, request: request, turn: myTurn)
            return
        }
        if let failure = results.first(where: { !$0.ok }) {
            let failed = String(format: "Не всё получилось: %@.".tr, Self.lowerFirst(failure.text))
            appendAssistant(failed)
            await voice.say(failed, emotion: "sorry")
            guard turn == myTurn else { return }
        } else if words.isEmpty {
            await voice.say("Готово.".tr, emotion: "good")
            guard turn == myTurn else { return }
        }
        afterTurn(expectReply: expects, turn: myTurn)
    }

    /// Выполнить действия по порядку: итог каждого — для подписи, «Отменить» и второго круга.
    private func runActions(_ actions: [AssistantAction]) async -> (results: [AssistantResult], ends: Bool) {
        guard !actions.isEmpty else { return ([], false) }
        working = true
        var results: [AssistantResult] = []
        var ends = false
        var steps: [UndoStep] = []
        // Фраза и способ — этого ответа: пока идут долгие шаги, человек может сказать следующее.
        let said = journalSaid, source = journalSource
        for action in actions {
            // Имя для журнала — до действия: экран может закрыться (план сохранён).
            let journalTool = journalName(action)
            let done = await run(action)
            let entry = journalTool.flatMap { journal($0, done, said: said, source: source) }
            switch done {
            case .done(let result, let undo):
                if let result {
                    outcome = result
                    if let undo { steps.append(.data(undo, entry: entry)) } else if result.undoable { steps.append(.studio) }
                    undoSteps = steps
                }
                let text = [result?.title, result?.detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". ")
                results.append(AssistantResult(name: action.name, ok: true, text: text))
            case .failed(let message):
                results.append(AssistantResult(name: action.name, ok: false, text: message))
            case .ended:
                ends = true
            }
            if ends { break }
        }
        working = false
        if results.allSatisfy(\.ok) { Haptics.success() } else { Haptics.warning() }
        return (results, ends)
    }

    /// Второй круг: что вышло с действиями — помощник докладывает итог по‑человечески. Новых кругов из него не бывает.
    private func report(_ results: [AssistantResult], spoken: String, said: String, request: AssistantRequest, turn myTurn: Int) async {
        var next = request
        next.capabilities = AssistantSpeech.capabilities.filter { $0 != "ignore" }
        next.results = AssistantLimits.results(results)
        next.spoken = spoken
        // Одна фраза — одно списание: сервер узнаёт второй круг по ключу первого; у самого второго круга свой ключ (для повтора).
        next.parentKey = request.requestKey
        next.requestKey = UUID().uuidString
        phase = .thinking
        // Первый круг ничего не сказал («узнать» с пустой фразой) — пока думает второй, короткое «сейчас посмотрю».
        let filler = startFiller(after: spoken.isEmpty ? 0.6 : fillerDelay, turn: myTurn)
        do {
            let reply = try await AssistantClient.ask(next)
            filler.cancel()
            guard turn == myTurn, panelOpen else { return }
            await letFillerFinish(turn: myTurn)
            guard turn == myTurn, panelOpen else { return }
            learn(reply, said: said)
            // Доклад предлагает удалить или записать — тоже только после «да» (третьего круга не будет).
            if let cut = firstHeld(reply.actions) {
                await hold(reply, at: cut, said: said, request: nil, turn: myTurn)
                return
            }
            appendAssistant(reply.say)
            beginSpeaking()
            let expects = AssistantSpeech.expectsReply(reply)
            awaitingReply = expects
            let words = reply.say
            let speech = Task { if !words.isEmpty { await self.voice.say(words, emotion: reply.emotion) } }
            let (more, ends) = await runActions(reply.actions)
            await speech.value
            guard turn == myTurn, panelOpen else { return }
            if ends {
                endConversation()
                return
            }
            if let failure = more.first(where: { !$0.ok }) {
                let failed = String(format: "Не всё получилось: %@.".tr, Self.lowerFirst(failure.text))
                appendAssistant(failed)
                await voice.say(failed, emotion: "sorry")
                guard turn == myTurn else { return }
            }
            afterTurn(expectReply: expects, turn: myTurn)
        } catch {
            filler.cancel()
            guard turn == myTurn, panelOpen else { return }
            await letFillerFinish(turn: myTurn)
            guard turn == myTurn, panelOpen else { return }
            // Второй круг не удался — итог по делу: что не вышло или что узнали.
            let failed = results.first { !$0.ok }
            let words = failed.map { String(format: "Не всё получилось: %@.".tr, Self.lowerFirst($0.text)) }
                ?? AssistantLimits.clip(results.map(\.text).filter { !$0.isEmpty }.joined(separator: ". "), 400)
            beginSpeaking()
            if !words.isEmpty {
                appendAssistant(words)
                await voice.say(words, emotion: failed == nil ? "neutral" : "sorry")
            }
            guard turn == myTurn else { return }
            afterTurn(expectReply: false, turn: myTurn)
        }
    }

    // MARK: «Делаем?» — то, что трудно вернуть

    /// Первое действие, которое делается только после «да». Без загруженного баланса платное не запускается вовсе
    /// (`paidBlocked`).
    private func firstHeld(_ actions: [AssistantAction]) -> Int? {
        let context = context()
        return actions.firstIndex { Self.needsYes(AssistantRisk.of($0, context: context)) }
    }

    /// Спросить «делаем?» перед этим: удаление, стены, бюджет, траты и платный рендер (вопрос с ценой). Кино‑прогулку
    /// спрашивает её экран, когда прогулка построена и цена известна, — голосом через панель (`askPaid`).
    private static func needsYes(_ risk: AssistantRisk?) -> Bool {
        guard let risk else { return false }
        switch risk {
        case .render: return renderPrice() != .free
        case .cineTour: return false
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
    private enum PaidGate { case ask(renderCredits: Int?), stop(String) }

    private func paidGate(_ risks: [AssistantRisk]) async -> PaidGate {
        guard risks.contains(.render) else { return .ask(renderCredits: nil) }
        if let blocked = paidWithoutProject { return .stop(blocked) }
        if Self.renderPrice() == .loading, let blocked = await paidBlocked() { return .stop(blocked) }
        switch Self.renderPrice() {
        case .credits(let need):
            if let balance = BillingCenter.shared.me?.credits, balance < need {
                needsTopUp = true
                paidShortfall = true
                return .stop(String(format: "На рендер HD нужно %@, а на балансе %@. Пополнить можно кнопкой ниже.".tr,
                                    CreditsText.count(need), CreditsText.count(balance)))
            }
            return .ask(renderCredits: need)
        case .pack:
            return .ask(renderCredits: 0)
        case .free, .loading:
            return .ask(renderCredits: nil)
        }
    }

    /// Платное не спросили (баланс не загрузился, не хватает кредитов): сказать почему — и ничего не делать.
    private func sayPaidStop(_ words: String, firstRound: Bool, said: String, onDevice: Bool = false, turn myTurn: Int) async {
        if firstRound { remember(user: said, assistant: words) } else { appendAssistant(words) }
        beginSpeaking()
        Haptics.warning()
        if onDevice { await sayLocal(words, emotion: "sorry") } else { await voice.say(words, emotion: "sorry") }
        guard turn == myTurn else { return }
        afterPaidStop(turn: myTurn)
    }

    /// После «не хватает кредитов» панель ждёт с кнопкой «Пополнить баланс» (новое слушание её бы убрало);
    /// иначе — обычный следующий шаг разговора.
    private func afterPaidStop(turn myTurn: Int) {
        guard needsTopUp else { afterTurn(expectReply: false, turn: myTurn); return }
        guard turn == myTurn, panelOpen else { return }
        awaitingReply = false
        lastSpokeAt = Date()
        phase = .idle
        guard !typing else { return }
        noteTopUpInCall()
        stopAudio()
        scheduleCollapse(after: 20)
    }

    /// Кредитов не хватило в звонке: текста и кнопок там нет, а голос без кредитов может молчать — строка под шаром, куда нажать.
    private func noteTopUpInCall() {
        guard voiceScreen, needsTopUp else { return }
        callTopUp = paidShortfall
        callNote = "Нужны кредиты — нажмите «Чат», чтобы пополнить".tr
    }

    /// Только рендер в вопросе — на «нет» так и сказать.
    private static func declinedWords(_ risks: [AssistantRisk]) -> String? {
        !risks.isEmpty && risks.allSatisfy { $0 == .render } ? "Хорошо, без рендера.".tr : nil
    }

    /// В ответе есть то, что трудно вернуть: безопасное до него (открыть студию) — сразу, остальное — после «да».
    /// request nil — это доклад итогов (второй круг): фраза человека уже в разговоре, третьего круга не будет.
    private func hold(_ reply: AssistantReply, at cut: Int, said: String, request: AssistantRequest?, turn myTurn: Int) async {
        let safe = Array(reply.actions[..<cut])
        let rest = Array(reply.actions[cut...])
        if !safe.isEmpty {
            let (results, ends) = await runActions(safe)
            guard turn == myTurn, panelOpen else { return }
            if ends {
                if request != nil { remember(user: said, assistant: "") }
                endConversation()
                return
            }
            if let failure = results.first(where: { !$0.ok }) {
                // Не открылась студия, не нашлась комната — дальше не спрашиваем, говорим как есть.
                let words = String(format: "Не всё получилось: %@.".tr, Self.lowerFirst(failure.text))
                if request != nil { remember(user: said, assistant: words) } else { appendAssistant(words) }
                beginSpeaking()
                await voice.say(words, emotion: "sorry")
                guard turn == myTurn else { return }
                afterTurn(expectReply: false, turn: myTurn)
                return
            }
        }
        let context = context()
        let risks = rest.compactMap { AssistantRisk.of($0, context: context) }
        // На «делаем?» человек ответил своими словами, а сервер вернул ровно те же действия — это согласие: делаем без
        // второго вопроса. Платное — только после «да» на вопрос с ценой.
        let repeated = droppedHeld.map { dropped in
            Date().timeIntervalSince(dropped.at) <= Self.heldLimit
                && AssistantRisk.same(dropped.actions.compactMap { AssistantRisk.of($0, context: context) }, risks)
        } ?? false
        droppedHeld = nil
        if repeated, !risks.contains(where: \.isPaid) {
            if request != nil { remember(user: said, assistant: reply.say) } else { appendAssistant(reply.say) }
            await finish(reply, actions: rest, said: said, request: request, turn: myTurn)
            return
        }
        switch await paidGate(risks) {
        case .stop(let words):
            guard turn == myTurn, panelOpen else { return }
            await sayPaidStop(words, firstRound: request != nil, said: said, turn: myTurn)
        case .ask(let credits):
            guard turn == myTurn, panelOpen else { return }
            let question = Self.question(for: risks, store: store, renderCredits: credits)
            await ask(question, held: Held(actions: rest, reply: reply, request: request, said: said, renderCredits: credits,
                                           declined: Self.declinedWords(risks), source: journalSource),
                      firstRound: request != nil, turn: myTurn)
        }
    }

    /// Спросить «делаем?»: вопрос голосом и в панели («Да», «Не надо»); ответ — голосом, текстом или кнопкой.
    private func ask(_ question: String, held next: Held, firstRound: Bool, turn myTurn: Int) async {
        held = next
        confirmQuestion = question
        plan = planSteps(next)
        // Ответ ждём сразу: «да», сказанное поверх вопроса, — тоже ответ.
        awaitingReply = true
        if firstRound { remember(user: next.said, assistant: question) } else { appendAssistant(question) }
        beginSpeaking()
        await voice.say(question, emotion: "neutral")
        guard turn == myTurn else { return }
        afterTurn(expectReply: true, turn: myTurn)
    }

    /// «Да»: делаем отложенное и говорим, что сделали (слова помощника уже готовы — они о сделанном).
    private func confirmHeld(said: String, turn myTurn: Int) async {
        guard let waiting = held else { return }
        dropHeld()
        if !noConsent { history.append(AssistantTurn(role: "user", text: said)) }
        // В журнал «Что делал ИИ» — исходная просьба, а не «да», и как её дали.
        journalSaid = waiting.said
        journalSource = waiting.source
        outcome = nil
        // Кино‑прогулка: съёмку начинает её экран; ход виден там и на плашке задач.
        if let start = waiting.start {
            start()
            Haptics.success()
            let words = "Снимаю видеоролик прогулки — это 2–3 минуты, можно свернуть.".tr
            appendAssistant(words)
            beginSpeaking()
            await voice.say(words, emotion: "good")
            guard turn == myTurn else { return }
            afterTurn(expectReply: false, turn: myTurn)
            return
        }
        // «Да» на рендер с ценой: студия получит согласие вместе с командой и не спросит второй раз.
        paidAgreed = waiting.renderCredits
        defer { paidAgreed = nil }
        if let reply = waiting.reply {
            appendAssistant(reply.say)
            await finish(reply, actions: waiting.actions, said: waiting.said, request: waiting.request, turn: myTurn)
        } else {
            await runSteps(waiting.steps, turn: myTurn)
        }
    }

    /// «Нет»: ничего не трогаем.
    private func declineHeld(said: String, turn myTurn: Int) async {
        let declined = held?.declined
        dropHeld()
        let words = declined ?? "Хорошо, ничего не меняю.".tr
        remember(user: said, assistant: words)
        beginSpeaking()
        await voice.say(words, emotion: "neutral")
        guard turn == myTurn else { return }
        afterTurn(expectReply: false, turn: myTurn)
    }

    private func dropHeld() {
        held = nil
        confirmQuestion = nil
    }

    /// Кнопки «Да» и «Не надо» в панели — как сказанные слова.
    func confirmTapped() { answerTapped(yes: true) }
    func declineTapped() { answerTapped(yes: false) }

    private func answerTapped(yes: Bool) {
        guard held != nil, !sampleMode else { return }
        Haptics.tap()
        collapseTask?.cancel()
        turn += 1
        listenID += 1
        stopRecognition()
        voice.stop()
        transcript = ""
        lastSpokeAt = Date()
        lastActivity = Date()
        let myTurn = turn
        let said = (yes ? "Да, сделать" : "Не надо").tr
        Task { if yes { await confirmHeld(said: said, turn: myTurn) } else { await declineHeld(said: said, turn: myTurn) } }
    }

    /// «Убрать “ковёр” и стену 3?», «Записать трату 4 500 ₽ — “Плитка”?», «Рендер HD — 4 кредита. Делаем?» — что именно
    /// будет сделано. renderCredits — цена рендера в вопросе (0 — из пакета, nil — бесплатно).
    static func question(for risks: [AssistantRisk], store: AppStore?, renderCredits: Int? = nil) -> String {
        if !risks.isEmpty, risks.allSatisfy({ $0 == .render }), let credits = renderCredits {
            return credits > 0 ? String(format: "Рендер HD — %@. Делаем?".tr, CreditsText.count(credits)) : "Рендер HD — из пакета. Делаем?".tr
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
            let title = item ?? store?.budgetItems.first?.title ?? "Отделка"
            return String(format: "записать трату %@ — «%@»".tr, CalculationEngine.money(value), title.tr)
        case .removeItem(let name):
            guard let name, !name.isEmpty else { return "удалить выбранный предмет".tr }
            return String(format: "убрать «%@»".tr, name)
        case .deleteRoom(let room):
            guard let room, !room.isEmpty else { return "удалить текущую комнату".tr }
            return String(format: "удалить комнату «%@»".tr, room)
        case .removeWall(let number):
            guard let number else { return "убрать выбранную стену с её дверями и окнами".tr }
            return String(format: "убрать стену %lld с её дверями и окнами".tr, number)
        case .wallLength(let number, let meters):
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
            return String(format: "%@ на стене %lld".tr, what, wall)
        case .shopRemove(let name):
            return String(format: "убрать «%@» из списка покупок".tr, name)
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
            guard let credits = renderCredits else { return "сделать рендер HD".tr }
            return credits > 0 ? String(format: "сделать рендер HD за %@".tr, CreditsText.count(credits)) : "сделать рендер HD из пакета".tr
        case .cineTour:
            return "снять видеоролик прогулки".tr
        }
    }

    static func upperFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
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

    /// Экран кино‑прогулки, открытой голосом, спрашивает цену здесь: «Кино‑прогулка — 24 кредита. Снимаем?»; «да» —
    /// `start`. Бесплатно — сразу `start`. Не хватает кредитов — говорим и кнопка «Пополнить баланс». false — спросит
    /// сам экран: открыли касанием, панель закрыта или занята, цена или баланс неизвестны.
    func askPaid(_ paid: AssistantPaid, credits: Int?, start: @escaping () -> Void) -> Bool {
        guard paid == .cineTour, let at = voiceCineAt, Date().timeIntervalSince(at) < 90 else { return false }
        voiceCineAt = nil
        guard panelOpen, !sampleMode, held == nil, !working, phase != .thinking,
              phase != .listening || transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let billing = BillingCenter.shared
        if AIServerConfig.marketURL == nil || billing.me?.enabled == false || credits == 0 {
            start()
            return true
        }
        guard let me = billing.me, let credits else { return false }
        collapseTask?.cancel()
        turn += 1
        listenID += 1
        stopRecognition()
        transcript = ""
        lastActivity = Date()
        let myTurn = turn
        let words: String
        if me.credits < credits {
            needsTopUp = true
            paidShortfall = true
            words = String(format: "На видеоролик прогулки нужно %@, а на балансе %@. Пополнить можно кнопкой ниже.".tr,
                           CreditsText.count(credits), CreditsText.count(me.credits))
            appendAssistant(words)
        } else {
            words = String(format: "Видеоролик прогулки — %@. Снимаем?".tr, CreditsText.count(credits))
            held = Held(said: "", start: start, declined: "Хорошо, не снимаю.".tr)
            confirmQuestion = words
            awaitingReply = true
            appendAssistant(words)
        }
        let asking = held != nil
        Task {
            // Договорить начатое («Открываю кино‑прогулку») — потом вопрос.
            _ = await waitUntil(seconds: 6) { !self.voice.isSpeaking }
            guard turn == myTurn, panelOpen else { return }
            beginSpeaking()
            if !asking { Haptics.warning() }
            await voice.say(words, emotion: asking ? "neutral" : "sorry")
            guard turn == myTurn else { return }
            if asking { afterTurn(expectReply: true, turn: myTurn) } else { afterPaidStop(turn: myTurn) }
        }
        return true
    }

    /// Ответ — и что дальше: ждёт ответа или «слушать дальше» — снова слушает; иначе панель скоро свернётся.
    /// Человек пишет — ждём следующую фразу, микрофон не включаем.
    private func afterTurn(expectReply: Bool, turn myTurn: Int) {
        guard turn == myTurn, panelOpen else { return }
        if panelIsHidden {
            if inCall { suspendCall() } else { endConversation() }
            return
        }
        awaitingReply = expectReply
        lastSpokeAt = Date()
        if typing {
            phase = .idle
            return
        }
        // Звонок: сразу снова слушает, что бы ни стояло в «Слушать дальше». Голос не прозвучал — ответ ждёт в чате.
        if voiceScreen {
            callTopUp = nil
            deaf = false
            if !HumanVoice.speaksAnswers {
                // «Отвечать голосом» выключено: в звонке нет текста — иначе непонятно, почему тихо.
                callNote = "Ответы голосом выключены — ответ в чате".tr
            } else if voice.silentReason != nil {
                callNote = "Голос не ответил — ответ в чате".tr
            } else {
                // Без связи новые фразы не звучат (готовые — звучат): пусть будет видно, почему Ника промолчала.
                callNote = offline && voice.unspoken ? "Нет связи — ответ в чате".tr : nil
            }
            Task { await beginListening() }
            return
        }
        if expectReply || Self.continuous {
            Task { await beginListening() }
        } else {
            phase = .idle
            stopAudio()
            // Открывается видеоролик прогулки — панель ждёт его вопроса о цене («Видеоролик прогулки — 24 кредита. Снимаем?»).
            let cineComing = voiceCineAt.map { Date().timeIntervalSince($0) < 60 } ?? false
            scheduleCollapse(after: cineComing ? 30 : (noConsent ? 15 : (canUndo || usedStudio ? 12 : 7)))
        }
    }

    private func beginSpeaking() {
        // Звонок: движок мог остановиться, пока Ника думала, — речь звучит в нём.
        if voiceScreen, !typing, !engineRunning { try? startAudio() }
        phase = .speaking
        speechStartedAt = Date()
        echoFloor = 0
        loudSince = nil
        // Без эхоподавления динамик слышен в микрофоне — перебивать голосом можно только в наушниках.
        bargeInAllowed = !typing && engineRunning && (voiceProcessing || Self.headphonesConnected())
        // Звонок: пока Ника говорит, микрофон копит последние 0,8 с — перебили, и первые слова человека не теряются.
        if voiceScreen, bargeInAllowed, request == nil { tap.keepRecent() }
    }

    private static func headphonesConnected() -> Bool {
        let ports: Set<AVAudioSession.Port> = [.headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .carAudio, .usbAudio]
        return AVAudioSession.sharedInstance().currentRoute.outputs.contains { ports.contains($0.portType) }
    }

    /// Сменился маршрут звука (наушники, AirPods, машина): движок останавливается сам — поднимаем его заново,
    /// не чаще трёх раз за 10 секунд (иначе — объясняем). Начатая фраза не теряется: уходит помощнику как есть.
    private func engineConfigurationChanged() {
        guard engineRunning, !engine.isRunning else { return }
        engineRunning = false
        bargeInAllowed = false
        guard panelOpen, !typing, phase != .idle else { return }
        let now = Date()
        engineRestarts = engineRestarts.filter { now.timeIntervalSince($0) < 10 } + [now]
        let myTurn = turn
        // Думает или говорит: движок — сразу снова, речь продолжается с того же места.
        if phase != .listening, engineRestarts.count <= 3, (try? startAudio()) != nil {
            voice.revive()
            if phase == .speaking { bargeInAllowed = voiceProcessing || Self.headphonesConnected() }
            return
        }
        guard phase == .listening else { return }
        guard engineRestarts.count <= 3 else {
            Task { await explain("Микрофон то появляется, то пропадает. Проверьте наушники и коснитесь шара ещё раз.", settings: false, turn: myTurn) }
            return
        }
        if transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Task { await beginListening() }
        } else {
            finishUtterance()
        }
    }

    private func remember(user: String, assistant: String) {
        // Звонок продолжается без текста: реплики тихо копятся в беседе — в «Чате» она видна целиком.
        // Без согласия на обработку нейросетью реплики не копятся в нити: она уходит на сервер с будущими запросами.
        if noConsent {
            lastActivity = Date()
            return
        }
        history.append(AssistantTurn(role: "user", text: user))
        appendAssistant(assistant)
    }

    /// Слова помощника — в нить разговора (второй круг дописывает итог к той же реплике человека).
    private func appendAssistant(_ text: String) {
        if !text.isEmpty, !noConsent { history.append(AssistantTurn(role: "assistant", text: text)) }
        if history.count > 100 {
            let extra = history.count - 100
            history.removeFirst(extra)
            sheetFrom = max(0, sheetFrom - extra)
        }
        lastActivity = Date()
    }

    private func goodbye(turn myTurn: Int) async {
        beginSpeaking()
        let male = HumanVoice.voiceSetting == "male"
        let phrases = male ? Self.farewellsMale : Self.farewellsFemale
        await voice.say((phrases.randomElement() ?? "Хорошо.").tr, emotion: "good")
        guard turn == myTurn else { return }
        // «Спасибо, всё» в звонке — попрощалась и молча ждёт: звонок кончают только кнопки «Чат» и «Завершить».
        if voiceScreen {
            afterTurn(expectReply: false, turn: myTurn)
            return
        }
        endConversation()
    }

    private static let farewellsFemale = ["Пожалуйста! Если что — я рядом.", "Хорошо. Я рядом, если понадоблюсь.", "Всегда рада помочь!"]
    private static let farewellsMale = ["Пожалуйста! Если что — я рядом.", "Хорошо. Я рядом, если понадоблюсь.", "Всегда рад помочь!"]

    /// «Спасибо», «всё», «пока», «хватит» — вся фраза прощальная (а не «спасибо, а теперь убери ковёр»).
    static func isGoodbye(_ text: String) -> Bool {
        let lower = text.lowercased().replacingOccurrences(of: "ё", with: "е")
        if ["谢谢", "再见", "好了", "就这样"].contains(where: { lower.contains($0) }), lower.count <= 8 { return true }
        let words = lower.split { !$0.isLetter }.map(String.init)
        guard !words.isEmpty, words.count <= 6 else { return false }
        let strong: Set<String> = ["спасибо", "спасибочки", "пока", "все", "хватит", "достаточно", "отбой", "стоп", "thanks", "thank", "bye",
                                   "goodbye", "stop", "gracias", "adios", "adiós", "basta"]
        let soft: Set<String> = ["ну", "ладно", "окей", "ок", "хорошо", "большое", "тебе", "вам", "на", "этом", "сейчас", "это", "пожалуйста",
                                 "да", "нет", "пока", "you", "that", "s", "all", "ok", "okay", "for", "now", "muchas", "nada", "eso", "es", "todo", "por", "ahora"]
        return words.contains { strong.contains($0) } && words.allSatisfy { strong.contains($0) || soft.contains($0) }
    }

    // MARK: Запрос к серверу

    private func makeRequest(_ text: String, typed: Bool) -> AssistantRequest {
        let context = context()
        // «Смотрю на» сброшено — ни описания экрана, ни его инструментов: вопрос ко всему приложению.
        let top = focusCleared ? nil : AssistantScreens.shared.top
        let screen: AssistantScreenInfo
        if focusCleared {
            screen = AssistantScreenInfo(id: "app", title: "Всё приложение", details: "")
        } else if let top {
            // Выключенное в «Что видит Ника» (деньги) не уходит и с экраном.
            let details = AssistantMemory.shared.access.screenDetails(id: top.id, details: top.details())
            screen = AssistantScreenInfo(id: top.id, title: top.title, details: Self.clip(details, 3900))
        } else {
            let helper = HelperCenter.shared
            // На экранах сметы в описании — суммы: деньги в «Что видит» выключены — описание не уходит.
            let details = AssistantMemory.shared.access.money ? helper.screenDetails : ""
            screen = AssistantScreenInfo(id: "app", title: helper.screen, details: Self.clip(details, 3900))
        }
        // Инструменты экрана, общие и студии (студию помощник откроет сам, если нужно), без повторов, не больше 90.
        var tools: [AssistantTool] = []
        var names = Set<String>()
        for tool in (top?.tools ?? []) + AssistantToolCatalog.global(context: context) + AssistantToolCatalog.studio {
            guard tools.count < 90, names.insert(tool.name).inserted else { continue }
            tools.append(tool)
        }
        let turns = history.suffix(12).map { AssistantTurn(role: $0.role, text: String($0.text.prefix(500))) }
        let memory = AssistantMemory.shared
        let persona = AssistantPersona(voice: HumanVoice.voiceSetting, name: memory.name, address: memory.addressCode)
        // Написанное — всегда к помощнику: «посторонняя речь» только для голоса. Голосом — тоже к ней, когда Ника только
        // что спросила (это ответ ей) или её назвали по имени: такую фразу сервер не должен молча отбросить.
        // Ответы в звонке — обычной длины, как у первой Ники: обрезанные до одной‑двух фраз звучали глупее и непонятнее.
        let toNika = typed || awaitingReply || AssistantSpeech.names(memory.name, in: text)
        let capabilities = toNika ? AssistantSpeech.capabilities.filter { $0 != "ignore" } : AssistantSpeech.capabilities
        return AssistantRequest(text: String(text.prefix(1000)), history: Array(turns), memory: memory.promptFacts(), screen: screen,
                                tools: tools, persona: persona, language: HumanVoice.languageCode, requestKey: UUID().uuidString,
                                capabilities: capabilities, app: store.map { AssistantKnowledge.snapshot($0) } ?? "")
    }

    private static func clip(_ text: String, _ limit: Int) -> String {
        text.count > limit ? String(text.prefix(limit - 1)) + "…" : text
    }

    /// Факты из ответа: забыть — сразу, запомнить — карточкой «Запомнить это?» (или сразу, если просили «запомни»).
    private func learn(_ reply: AssistantReply, said: String) {
        let memory = AssistantMemory.shared
        let offer = memory.learn(remember: reply.remember, forget: reply.forget, said: said)
        guard !offer.isEmpty else { return }
        memoryOffer = AssistantMemoryOffer.offer(offer, pending: memoryOffer, known: memory.memory.facts.map(\.text))
    }

    /// «Да» на «Запомнить это?».
    func acceptMemory() {
        guard !memoryOffer.isEmpty else { return }
        AssistantMemory.shared.apply(remember: memoryOffer, forget: [])
        memoryOffer = []
        Haptics.success()
    }

    /// «Не надо» на «Запомнить это?».
    func declineMemory() {
        memoryOffer = []
        Haptics.tap()
    }

    private func context() -> AssistantContext {
        let plans = store?.floorPlans.map(\.name) ?? []
        var context = AssistantContext(screen: AssistantScreens.shared.top?.title ?? HelperCenter.shared.screen,
                                studioOpen: bus.studioMode != nil,
                                studioMode: bus.studioMode,
                                currentRoom: bus.studioRoom,
                                roomNames: bus.studioRooms.isEmpty ? plans : bus.studioRooms,
                                projectNames: plans,
                                english: !AppLanguage.isRussian,
                                features: Dictionary(ShowcaseItem.all.map { ($0.id, $0.name.tr) }, uniquingKeysWith: { first, _ in first }))
        context.imperial = Units.imperial
        return context
    }

    /// Подсказки распознаванию: комнаты, проекты, функции и частые слова ремонта — их речь узнаёт точнее.
    private func contextualStrings() -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        func add(_ raw: String) {
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard text.count >= 2, text.count <= 40, out.count < 100, seen.insert(text.lowercased()).inserted else { return }
            out.append(text)
        }
        bus.studioRooms.forEach(add)
        store?.floorPlans.prefix(20).forEach { add($0.name) }
        add(AssistantMemory.shared.name)
        (HumanVoice.languageCode == "ru" ? Self.russianWords : Self.englishWords).forEach(add)
        ShowcaseItem.all.forEach { add($0.name.tr) }
        return out
    }

    private static let russianWords = [
        "убери ковёр", "добавь стену", "поставь диван", "сдвинь к окну", "покажи в 3D", "отмени", "студия", "смета", "калькулятор",
        "гостиная", "спальня", "кухня", "ванная", "санузел", "прихожая", "детская", "кабинет", "балкон", "гардеробная",
        "ковёр", "диван", "кровать", "шкаф", "комод", "тумба", "стеллаж", "стол", "стул", "кресло", "холодильник", "посудомойка",
        "ламинат", "паркет", "плитка", "обои", "краска", "потолок", "плинтус", "подоконник", "радиатор", "розетка", "короб", "ниша",
        "балка", "арка", "проём", "стена", "окно", "дверь", "прораб", "оператор", "ёлочкой", "сантиметров", "метра",
    ]
    private static let englishWords = [
        "remove the rug", "add a wall", "move the sofa", "show in 3D", "undo", "studio", "estimate", "living room", "bedroom", "kitchen",
        "bathroom", "hallway", "rug", "sofa", "bed", "wardrobe", "laminate", "tiles", "wallpaper", "ceiling", "skirting", "window", "door",
    ]

    // MARK: Действия

    private enum ActionResult {
        /// undo — как вернуть именно это действие (трата, бюджет, задача, запись): приходит с итогом, а не через общее
        /// состояние — пока ждали студию, другой ход мог сделать своё.
        case done(AssistantOutcome?, undo: AssistantDataUndo? = nil)
        case failed(String)
        /// Действие уводит из разговора (поддержка, экскурсия, камера, «отмена»).
        case ended
    }

    private func run(_ action: AssistantAction) async -> ActionResult {
        let risk = AssistantRisk.of(action, context: context())
        if risk?.isPaid == true {
            if let blocked = paidWithoutProject { return .failed(blocked) }
            if let blocked = await paidBlocked() { return .failed(blocked) }
        }
        armPaid(risk)
        let screens = AssistantScreens.shared
        if screens.handles(action.name) {
            let inStudio = screens.top?.id == "studio"
            if inStudio { usedStudio = true }
            // Правка экрана (объект, деньги, работы, смета, закупка): снимок до — чтобы «Вернуть» после любого действия.
            let edits = !inStudio && AssistantJournal.recordsScreenAction(action.name, tools: screens.top?.tools ?? [])
            let before = edits ? AssistantScreenSnapshot.take(screens.top, store: store) : nil
            guard var result = await screens.perform(action) else { return .failed("Это на этом экране не получилось".tr) }
            guard result.ok else { return .failed(result.title) }
            if inStudio { return .done(result) }
            result.undoable = false
            // Что‑то поменялось — «Вернуть»: только изменённое и только если его с тех пор не трогали.
            if let before, let undo = before.finish(store: store) {
                result.undoable = true
                return .done(result, undo: .snapshot(project: store?.activeProjectID, id: undo))
            }
            return .done(result)
        }
        guard let command = AssistantActionMapper.command(action, context: context()) else {
            return .failed("Это я пока не умею".tr)
        }
        return await execute(command)
    }

    /// Имя действия для журнала «Что делал ИИ»; nil — переход, вид, вопрос или платное (`AssistantJournal`).
    private func journalName(_ action: AssistantAction) -> String? {
        let screens = AssistantScreens.shared
        // Открытая студия — тоже экран, но её правки те же, что и без неё: имя — по команде.
        if screens.handles(action.name), screens.top?.id != "studio" {
            return AssistantJournal.recordsScreenAction(action.name, tools: screens.top?.tools ?? []) ? action.name : nil
        }
        return AssistantActionMapper.command(action, context: context()).flatMap { AssistantJournal.tool(for: $0) }
    }

    /// Записать действие в журнал (на этом iPhone): что сделано или почему не вышло, фраза, объект и как вернуть.
    /// Возвращает строку, если её можно отменить.
    @discardableResult
    private func journal(_ tool: String, _ done: ActionResult, said: String, source: AIActionSource, title fallback: String? = nil) -> UUID? {
        // Пример «Дом в соснах» — не объект человека и не сохраняется.
        if tool.hasPrefix("studio."), bus.studioIsDemo { return nil }
        AssistantDataUndo.installJournalUndo()
        let log = AIActionLog.shared
        let project = store?.activeProjectID
        switch done {
        case .done(let result, let change):
            guard let title = [result?.title, fallback].compactMap({ $0 }).first(where: { !$0.isEmpty }) else { return nil }
            // «Купленного в списке нет», «Правок нет — сохранять нечего» — ничего не поменялось.
            if AssistantJournal.isUnchanged(title, tr: { $0.tr }) { return nil }
            let undo = change?.journal
            let entry = log.record(source: source, tool: tool, title: title, said: said, project: project, undo: undo)
            return undo == nil ? nil : entry.id
        case .failed(let message):
            log.record(source: source, tool: tool, title: message, said: said, ok: false, project: project)
            return nil
        case .ended:
            return nil
        }
    }

    private func execute(_ command: AssistantCommand) async -> ActionResult {
        switch command {
        case .openTab(let tab):
            guard let store else { return .failed("Не получилось открыть раздел".tr) }
            await clearModals()
            switch tab {
            case .home: store.tab = 0
            case .estimate: MoneyHubSection.estimate.open(in: store)
            case .design: store.tab = 2
            case .project: store.tab = 3
            case .profile: store.tab = 4
            case .objects: store.tab = 5
            }
            return .done(nil)
        case .openFeature(let id):
            guard ShowcaseItem.all.contains(where: { $0.id == id }) else { return .failed("Такой функции пока нет".tr) }
            await openFeature(id)
            // Человек ушёл в функцию — разговор заканчивается, когда помощник договорит. Звонок остаётся панелью над
            // функцией, как у первой Ники (камера прячет панель — звонок замирает и продолжается, когда она закрыта).
            return inCall ? .done(nil) : .ended
        case .openStudio(let project, let mode):
            var named = project
            // Назвали проект или комнату: такой нет — говорим, а не открываем пример как свой; студия открыта на другом — переходим.
            if let project, !project.trimmingCharacters(in: .whitespaces).isEmpty, store?.floorPlans.isEmpty == false,
               !(bus.studioMode != nil && AssistantScreenText.match(project, in: bus.studioRooms) != nil) {
                if matchingPlan(project) != nil {
                    if bus.studioMode != nil { await clearModals() }
                } else if let store, AssistantScreenText.match(project, in: [store.projectDisplayName]) == nil {
                    // Не комната и не открытый объект — может быть, другой объект: «открой проект Дача».
                    let others = store.objects.filter { $0.id != store.activeProjectID }
                    guard let index = AssistantScreenText.match(project, in: others.map(\.displayName)) else {
                        return .failed(String(format: "Не нашёл проект «%@»".tr, project))
                    }
                    if bus.studioMode != nil { await clearModals() }
                    store.selectProject(others[index].id)
                    guard !store.floorPlans.isEmpty else { return .failed("В этом проекте нет комнат".tr) }
                    named = nil
                } else {
                    named = nil
                }
            }
            usedStudio = true
            if bus.studioMode != nil {
                if let mode { _ = await sendStudio(.mode(mode)) }
                return .done(nil)
            }
            return await ensureStudio(project: named, mode: mode) ? .done(nil) : .failed("Студия не открылась".tr)
        case .studio(let studioCommand):
            usedStudio = true
            guard await ensureStudio(project: nil, mode: nil) else { return .failed("Студия не открылась".tr) }
            guard let result = await sendStudio(studioCommand) else { return .failed("Студия не ответила".tr) }
            return result.ok ? .done(result) : .failed(result.title)
        case .scan(let kind):
            guard let store else { return .failed("Не получилось открыть скан".tr) }
            if kind == .photo {
                await openFeature("photoScan")
                return inCall ? .done(nil) : .ended
            }
            await clearModals()
            switch kind {
            case .room: store.showRoomScan = true
            case .house: store.showHouseScan = true
            case .ar: store.showAR = true
            case .photo: break
            }
            // Камера на весь экран — разговор заканчивается, когда помощник договорит; звонок замирает, пока камера
            // прячет панель, и слушает дальше, когда скан закрыт.
            return inCall ? .done(nil) : .ended
        case .calculator(let kind, let values):
            guard let calc = CalculationKind(rawValue: kind) else { return .failed("Не нашёл такой калькулятор".tr) }
            bus.presentCalculator(calc, values: values.mapValues(Self.number))
            return .done(nil)
        case .openDemo:
            usedStudio = true
            if bus.studioMode == nil || !bus.studioIsDemo {
                await clearModals()
                bus.openStudio(demo: true)
                guard await waitUntil(seconds: 8, { self.bus.studioMode != nil }) else { return .failed("Студия не открылась".tr) }
            }
            return .done(nil)
        case .budget(let value):
            return apply(.budget(value))
        case .spend(let value, let item):
            return apply(.spend(value, item: item ?? store?.budgetItems.first?.title ?? "Отделка"))
        case .task(let text):
            return apply(.task(text))
        case .note(let text):
            return apply(.note(text))
        case .objectKind(let kind, let floor):
            return apply(.kind(ProjectKind(rawValue: kind) ?? .house, floor: floor))
        case .contact, .stores:
            bus.perform(command)
            return .done(nil)
        case .help(let topic):
            if let topic, !topic.isEmpty { return .failed("Без связи с сервером на вопросы не отвечу".tr) }
            await clearModals()
            HelperCenter.shared.startTour()
            return .ended
        case .ask:
            return .failed("Без связи с сервером на вопросы не отвечу".tr)
        case .support(let toOperator):
            // Помощник поддержки (текстовый чат) или сразу форма оператору; чат уже открыт — без второго листа.
            await clearModals(keepHelper: true)
            if toOperator { SupportCenter.shared.callOperator() } else { HelperCenter.shared.open() }
            return .ended
        case .tour:
            await clearModals()
            HelperCenter.shared.startTour()
            return .ended
        case .cancel:
            voice.stop()
            // «Стоп» в звонке — замолчать и слушать дальше: звонок кончают только кнопки.
            return voiceScreen ? .done(nil) : .ended
        }
    }

    private func apply(_ action: VoiceAction) -> ActionResult {
        guard let store else { return .failed("Не получилось сохранить".tr) }
        let undo = AssistantDataUndo.apply(action, store: store)
        return .done(AssistantOutcome(title: action.title.tr, detail: nil, ok: true, undoable: undo != nil), undo: undo)
    }

    /// Функция витрины: её открывает Главная через `HelperCenter.pendingFeature`.
    private func openFeature(_ id: String) async {
        await clearModals()
        store?.tab = 0
        try? await Task.sleep(for: .milliseconds(350))
        HelperCenter.shared.pendingFeature = id
    }

    /// Убрать то, что закроет переход: текстовый чат, листы помощника, профиль‑лист на iPhone и (если нужно) студию.
    private func clearModals(keepStudio: Bool = false, keepHelper: Bool = false) async {
        var waited = false
        if !keepHelper, HelperCenter.shared.isOpen {
            HelperCenter.shared.isOpen = false
            waited = true
        }
        if bus.dismissAssistantSheets() { waited = true }
        if !keepStudio, bus.studioMode != nil || bus.studioRequest != nil {
            bus.studioRequest = nil
            _ = await waitUntil(seconds: 2, { self.bus.studioMode == nil })
            waited = true
        }
        if UIDevice.current.userInterfaceIdiom == .phone, let store, store.tab == 4 {
            store.tab = 0
            waited = true
        }
        if waited { try? await Task.sleep(for: .milliseconds(450)) }
    }

    private func matchingPlan(_ project: String?) -> UUID? {
        guard let plans = store?.floorPlans, !plans.isEmpty else { return nil }
        guard let project = project?.trimmingCharacters(in: .whitespaces), !project.isEmpty else { return plans.first?.id }
        // Комната или квартира целиком, в любом падеже: «открой спальню», «открой дачу».
        if let index = AssistantScreenText.match(project, in: plans.map { $0.name.tr }) { return plans[index].id }
        return AssistantScreenText.match(project, in: plans.map { $0.apartmentName ?? "" }).map { plans[$0].id }
    }

    /// Открыть студию, если она закрыта, и дождаться, пока она опубликует режим.
    private func ensureStudio(project: String?, mode: AssistantStudioMode?) async -> Bool {
        if bus.studioMode != nil { return true }
        await clearModals(keepStudio: true)
        let planID = matchingPlan(project)
        bus.openStudio(planID: planID, demo: planID == nil, mode: mode)
        return await waitUntil(seconds: 8, { self.bus.studioMode != nil })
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

    // MARK: Без сервера: правила на устройстве

    /// Сервер не ответил (нет связи) или отказал (кредиты, лимит), или нет согласия на обработку нейросетью (`noConsent`):
    /// простые команды разбираем правилами на устройстве.
    private func fallback(_ text: String, refusal: (status: Int, message: String)? = nil, noConsent: Bool = false, connectionLost: Bool = true,
                          turn myTurn: Int) async {
        offline = refusal == nil && !noConsent && connectionLost
        if noConsent {
            self.noConsent = true
            consentPendingPhrase = nil
        }
        let steps = deviceSteps(text)
        remember(user: text, assistant: "")
        guard !steps.isEmpty else {
            if let refusal {
                await refuse(refusal, turn: myTurn)
                return
            }
            beginSpeaking()
            // «Купил 20 мешков цемента» — количество не сумма: спросить, сколько заплатили, и сразу слушать ответ.
            if AssistantParser.spendWithoutAmount(text) {
                let question = "Сколько заплатили? Скажите вместе с суммой, например: «потратил 4500 на цемент».".tr
                appendAssistant(question)
                await sayLocal(question, emotion: "neutral")
                guard turn == myTurn else { return }
                afterTurn(expectReply: true, turn: myTurn)
                return
            }
            let words: String
            if !noConsent {
                words = "Не получается связаться с сервером, поэтому сейчас я понимаю только простые команды. Например: «открой смету» или «покажи в 3D».".tr
            } else if noConsentExplained {
                consentPendingPhrase = text
                consentPendingSource = journalSource
                words = "Без согласия на обработку нейросетью понимаю только простые команды — например, «открой смету».".tr
            } else {
                consentPendingPhrase = text
                consentPendingSource = journalSource
                noConsentExplained = true
                words = "Без согласия на обработку нейросетью я понимаю только простые команды — например, «открой смету». Передумаете — скажите «даю согласие» или нажмите кнопку ниже.".tr
            }
            // И текстом: в чате ответ должен быть виден, даже если голос не прозвучал или выключен.
            appendAssistant(words)
            await sayLocal(words, emotion: "sorry")
            afterTurn(expectReply: false, turn: myTurn)
            return
        }
        // Удаление, бюджет, траты, платный рендер — и без сервера только после «да»: безопасное до них — сразу.
        if let cut = steps.firstIndex(where: { Self.needsYes(AssistantRisk.of($0.command)) }) {
            let safe = Array(steps[..<cut])
            if !safe.isEmpty {
                let done = await executeSteps(safe)
                guard turn == myTurn, panelOpen else { return }
                if done.ends { endConversation(); return }
                if let failure = done.failure {
                    let words = String(format: "Не получилось: %@.".tr, Self.lowerFirst(failure))
                    appendAssistant(words)
                    beginSpeaking()
                    await sayLocal(words, emotion: "sorry")
                    afterTurn(expectReply: false, turn: myTurn)
                    return
                }
            }
            let rest = Array(steps[cut...])
            let risks = rest.compactMap { AssistantRisk.of($0.command) }
            let credits: Int?
            switch await paidGate(risks) {
            case .stop(let words):
                guard turn == myTurn, panelOpen else { return }
                await sayPaidStop(words, firstRound: false, said: text, onDevice: true, turn: myTurn)
                return
            case .ask(let price):
                guard turn == myTurn, panelOpen else { return }
                credits = price
            }
            let question = Self.question(for: risks, store: store, renderCredits: credits)
            held = Held(steps: rest, said: text, renderCredits: credits, declined: Self.declinedWords(risks), source: journalSource)
            confirmQuestion = question
            awaitingReply = true
            appendAssistant(question)
            beginSpeaking()
            await sayLocal(question, emotion: "neutral")
            guard turn == myTurn else { return }
            afterTurn(expectReply: true, turn: myTurn)
            return
        }
        await runSteps(steps, turn: myTurn)
    }

    /// Что из фразы выполнят правила на устройстве: вопрос и справка по теме — не в счёт (на них нужен сервер).
    private func deviceSteps(_ text: String) -> [AssistantStep] {
        let plan = AssistantParser.parse(text, context: context())
        guard plan.confidence >= 0.5 else { return [] }
        return plan.steps.filter {
            switch $0.command {
            case .ask: return false
            case .help(let topic): return topic == nil || topic?.isEmpty == true
            default: return true
            }
        }
    }

    /// Шаги разбора на телефоне по порядку — и короткий итог голосом устройства.
    private func runSteps(_ steps: [AssistantStep], turn myTurn: Int) async {
        beginSpeaking()
        let done = await executeSteps(steps)
        guard turn == myTurn else { return }
        if done.failure == nil { Haptics.success() } else { Haptics.warning() }
        let title = done.last?.title ?? steps.last.map { $0.title.tr } ?? ""
        let words: String
        if let failure = done.failure {
            words = String(format: "Не получилось: %@.".tr, Self.lowerFirst(failure))
        } else if title.isEmpty {
            words = "Готово.".tr
        } else {
            words = String(format: "Готово: %@.".tr, Self.lowerFirst(title))
        }
        appendAssistant(words)
        await sayLocal(words, emotion: done.failure == nil ? "good" : "sorry")
        guard turn == myTurn else { return }
        if done.ends { endConversation(); return }
        afterTurn(expectReply: false, turn: myTurn)
    }

    /// Выполнить шаги до первой неудачи или до шага, который уводит из разговора.
    private func executeSteps(_ steps: [AssistantStep]) async -> (last: AssistantOutcome?, failure: String?, ends: Bool) {
        working = true
        defer { working = false }
        var last: AssistantOutcome?
        var made: [UndoStep] = []
        let said = journalSaid, source = journalSource
        for step in steps {
            let risk = AssistantRisk.of(step.command)
            if risk?.isPaid == true {
                if let blocked = paidWithoutProject { return (last, blocked, false) }
                if let blocked = await paidBlocked() { return (last, blocked, false) }
            }
            armPaid(risk)
            let done = await execute(step.command)
            let entry = AssistantJournal.tool(for: step.command).flatMap { journal($0, done, said: said, source: source, title: step.title.tr) }
            switch done {
            case .done(let result, let undo):
                if let result {
                    last = result
                    outcome = result
                    if let undo { made.append(.data(undo, entry: entry)) } else if result.undoable { made.append(.studio) }
                    undoSteps = made
                }
            case .failed(let message):
                return (last, message, false)
            case .ended:
                return (last, nil, true)
            }
        }
        return (last, nil, false)
    }

    /// Кредиты кончились или лимит на сегодня: говорим как есть, в панели — текст и кнопка «Пополнить баланс».
    private func refuse(_ refusal: (status: Int, message: String), turn myTurn: Int) async {
        let credits = refusal.status == 402 && !refusal.message.lowercased().contains("приостановлен")
        let words = credits
            ? "Кредиты на балансе закончились, а без них я понимаю только простые команды — например, «открой смету». Пополнить баланс можно кнопкой ниже.".tr
            : refusal.message + " " + "Простые команды — например, «открой смету» — понимаю и так.".tr
        problem = refusal.message
        needsTopUp = credits
        paidShortfall = false
        // В звонке текста нет: слова останутся в беседе — их видно в «Чате».
        if voiceScreen { appendAssistant(words) }
        beginSpeaking()
        Haptics.warning()
        await sayLocal(words, emotion: "sorry")
        guard turn == myTurn, panelOpen else { return }
        awaitingReply = false
        lastSpokeAt = Date()
        phase = .idle
        // Пишет — панель не сворачиваем посреди фразы.
        guard !typing else { return }
        if voiceScreen, !credits, voice.silentReason != nil { callNote = "Голос не ответил — ответ в чате".tr }
        noteTopUpInCall()
        stopAudio()
        scheduleCollapse(after: credits ? 20 : 12)
    }

    // MARK: План просьбы

    /// Шаги отложенного: действия сервера (с ценой рендера) или шаги разбора на телефоне.
    private func planSteps(_ held: Held) -> [AssistantPlanStep] {
        guard !held.actions.isEmpty else {
            return held.steps.map { AssistantPlanStep(title: $0.title, credits: nil, byAI: false) }
        }
        let tools = held.request?.tools ?? AssistantScreens.shared.top?.tools ?? []
        return AssistantStepPlan.steps(held.actions, context: context(), tools: tools, renderCredits: held.renderCredits) {
            Self.phrase($0, store: self.store, renderCredits: held.renderCredits)
        }
    }

    /// Карточка плана вместо простого вопроса: шагов больше одного или есть работа нейросети.
    var showsPlan: Bool { confirmQuestion != nil && AssistantStepPlan.showsCard(plan) }

    /// Кредитов на балансе (nil — не загрузился).
    var creditBalance: Int? { BillingCenter.shared.me?.credits }

    // MARK: На что смотрит помощник

    /// «Смотрю на: …» — комната студии, экран с инструментами или раздел приложения; nil — сброшено.
    var focusTitle: String? {
        guard !focusCleared else { return nil }
        if bus.studioMode != nil, let room = bus.studioRoom, !room.isEmpty { return room }
        if let top = AssistantScreens.shared.top, !top.title.isEmpty { return top.title.tr }
        let screen = HelperCenter.shared.screen
        return screen.isEmpty ? nil : screen.tr
    }

    /// Крестик у «Смотрю на»: дальше в этом разговоре — без привязки к экрану.
    func clearFocus() {
        Haptics.tap()
        focusCleared = true
    }

    /// «Разговоры»: сохранённые разговоры листом поверх приложения — продолжить, начать новый, удалить.
    func openConversations() {
        Haptics.tap()
        endConversation()
        guard let top = AssistantOverlay.shared.appTopController() else { return }
        let holder = PresentedSheetHolder()
        let sheet = UIHostingController(rootView: AssistantConversationsView { holder.controller?.dismiss(animated: true) }.tint(Theme.accent))
        holder.controller = sheet
        top.present(sheet, animated: true)
    }

    /// «Пополнить баланс»: «Тарифы и баланс» листом поверх приложения (в окне помощника касания уходили бы мимо).
    func openBilling() {
        Haptics.tap()
        endConversation()
        guard let store, let top = AssistantOverlay.shared.appTopController() else { return }
        // Данные приложения — тем же объектом: «История списаний» внутри читает их и без него падала.
        let sheet = UIHostingController(rootView: NavigationStack { BillingView() }.tint(Theme.accent).environmentObject(store))
        top.present(sheet, animated: true)
    }

    /// «Что помнит и что видит» (кнопка в шапке листа Ники): листом поверх приложения.
    func openMemory() {
        Haptics.tap()
        endConversation()
        guard let top = AssistantOverlay.shared.appTopController() else { return }
        // «Что помнит и что видит» по макету; голос, имя и приватность — в его меню «Ещё».
        let holder = PresentedSheetHolder()
        let sheet = UIHostingController(rootView: NavigationStack {
            NikaMemoryView { holder.controller?.dismiss(animated: true) }
        }.tint(Theme.accent))
        holder.controller = sheet
        top.present(sheet, animated: true)
    }

    /// «Позвать человека»: «Поддержка» листом поверх приложения.
    func openSupport() {
        Haptics.tap()
        endConversation()
        guard let top = AssistantOverlay.shared.appTopController() else { return }
        let sheet = UIHostingController(rootView: NavigationStack { SupportView() }.tint(Theme.accent))
        top.present(sheet, animated: true)
    }

    // MARK: Кнопки панели

    /// Можно отменить последнее действие в студии.
    /// Можно отменить последнее действие помощника: трату, бюджет, задачу, запись журнала или шаг в студии.
    var canUndo: Bool {
        guard outcome != nil, let last = undoSteps.last else { return false }
        if case .studio = last { return bus.studioMode != nil }
        return true
    }

    func undoLast() {
        Haptics.tap()
        collapseTask?.cancel()
        Task {
            guard let result = await revertLast(said: nil) else { return }
            if phase == .idle || phase == .listening {
                if phase == .listening { stopRecognition() }
                beginSpeaking()
                let myTurn = turn
                await voice.say(Self.undoWords(result), emotion: result.ok ? "good" : "sorry")
                afterTurn(expectReply: false, turn: myTurn)
            }
        }
    }

    /// «Отмени», «верни как было» — без сервера: последнее действие помощника возвращается сразу.
    private func undoSpoken(said: String, turn myTurn: Int) async {
        guard let result = await revertLast(said: said) else { return }
        let words = Self.undoWords(result)
        remember(user: said, assistant: words)
        beginSpeaking()
        await voice.say(words, emotion: result.ok ? "good" : "sorry")
        guard turn == myTurn else { return }
        afterTurn(expectReply: false, turn: myTurn)
    }

    /// Вернуть последнее: трату, бюджет, задачу, запись — точечно (правки человека после неё не трогаем); иначе — шаг
    /// назад в студии. nil — возвращать нечего.
    /// said — «отмени» голосом или текстом; nil — кнопка «Отменить».
    private func revertLast(said: String?) async -> AssistantOutcome? {
        let steps = undoSteps
        undoSteps = []
        // Просьба из нескольких дел: с последнего к первому. Шаги студии — пока она открыта.
        if steps.count > 1 {
            guard let store else { return nil }
            var reverted = 0
            for step in steps.reversed() {
                switch step {
                case .data(let undo, let entry):
                    if undo.revert(entry: entry, store: store) { reverted += 1 }
                case .studio:
                    guard bus.studioMode != nil, let studio = await sendStudio(.undo), studio.ok else { continue }
                    journal("studio.undo", .done(studio), said: said ?? "", source: said == nil ? (typing ? .text : .voice) : journalSource)
                    reverted += 1
                }
            }
            let ok = reverted == steps.count
            let title = ok ? "" : (reverted == 0 ? "Это уже поменяли — возвращать нечего".tr
                                   : String(format: "Вернулось не всё: %lld из %lld — остальное уже поменяли".tr, reverted, steps.count))
            let result = AssistantOutcome(title: title, detail: nil, ok: ok, undoable: false)
            outcome = result
            return result
        }
        if case .data(let undo, let entry)? = steps.first {
            guard let store else { return nil }
            let ok = undo.revert(entry: entry, store: store)
            let result = AssistantOutcome(title: ok ? "" : "Это уже поменяли — возвращать нечего".tr, detail: nil, ok: ok, undoable: false)
            outcome = result
            return result
        }
        guard bus.studioMode != nil, let studio = await sendStudio(.undo) else { return nil }
        let result = AssistantOutcome(title: studio.title, detail: studio.detail, ok: studio.ok, undoable: false)
        // Шаг студии вернули — в журнале строка «Отменено», как когда «отмени» разбирает сервер.
        journal("studio.undo", studio.ok ? .done(result) : .failed(studio.title), said: said ?? "",
                source: said == nil ? (typing ? .text : .voice) : journalSource)
        outcome = result
        return result
    }

    private static func undoWords(_ result: AssistantOutcome) -> String {
        guard result.ok else { return result.title }
        return (HumanVoice.voiceSetting == "male" ? "Вернул как было." : "Вернула как было.").tr
    }

    func showIn3D() {
        Haptics.tap()
        collapseTask?.cancel()
        Task {
            if bus.studioMode == nil {
                _ = await ensureStudio(project: nil, mode: .inside)
            } else {
                _ = await sendStudio(.mode(.inside))
            }
            if phase == .idle { scheduleCollapse(after: 6) }
        }
    }

    func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
        endConversation()
    }

    private func scheduleCollapse(after seconds: Double) {
        collapseTask?.cancel()
        // Звонок сам не сворачивается: сказала, что могла (нет кредитов, отказ), — и снова слушает.
        if voiceScreen, panelOpen, !typing, !sampleMode {
            if phase == .idle { Task { await beginListening() } }
            return
        }
        let myTurn = turn
        collapseTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, !Task.isCancelled, self.turn == myTurn, self.phase == .idle, !self.voice.isSpeaking, !self.working else { return }
            self.endConversation()
        }
    }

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

    #if DEBUG
    /// Снимки экрана: помощник делает (`running = true`) или уже сделал, без микрофона и студии.
    func showSample(running: Bool) {
        endConversation()
        sampleMode = true
        panelOpen = true
        transcript = "Поставь диван у окна в гостиной и покажи в 3D".tr
        heardSomething = true
        usedStudio = true
        working = running
        outcome = running ? nil : AssistantOutcome(title: "диван у окна в гостиной".tr, detail: "+54 900 ₽ в смете".tr, ok: true, undoable: true)
        phase = running ? .speaking : .idle
        voice.showSample((running ? "Ставлю диван у окна в гостиной и открываю 3D." : "Готово: диван у окна в гостиной.").tr)
    }

    /// Снимки экрана: «Скорость ответа» с примером замеров (последний 2,1 с, обычно 2,1 с).
    func showLatencySample() {
        let now = Date()
        for total in [1.9, 2.4, 2.1] {
            VoiceLatency.record(VoiceLatency(pause: 0.8, server: total - 1.2, voice: 0.4, total: total, at: now, call: true))
        }
        latency = VoiceLatency.history.last
    }

    /// Снимки экрана: голосовой режим (звонок) без микрофона — шар и «Слушаю».
    func showCallSample() {
        endConversation()
        sampleMode = true
        panelOpen = true
        voiceScreen = true
        heardSomething = true
        phase = .listening
    }
    #endif
}

// MARK: - Сводка проектов для помощника
//
// С каждой фразой помощник получает краткую сводку открытого объекта: на «сколько я уже потратил», «что у меня
// по задачам», «какая площадь спальни» он отвечает по данным человека, с любого экрана. Без адреса, имён и телефонов.

@MainActor enum AssistantKnowledge {
    static func snapshot(_ store: AppStore) -> String {
        var lines: [String] = []
        let passport = store.passport
        // «Что видит Ника» (Профиль → Помощник): выключенное в сводку не попадает.
        let access = AssistantMemory.shared.access

        var facts: [String] = []
        if let kind = passport.kind { facts.append(kind.title.lowercased()) }
        if let city = store.projectCityOrNil { facts.append("город \(city)") }
        let area = passport.area.trimmingCharacters(in: .whitespacesAndNewlines)
        if !area.isEmpty { facts.append("площадь \(area)" + (area.allSatisfy { $0.isNumber || $0 == "." || $0 == "," } ? " м²" : "")) }
        if let floor = passport.floor, passport.kind?.inBuilding == true { facts.append("этаж \(floor)") }
        let stage = passport.stage.trimmingCharacters(in: .whitespacesAndNewlines)
        if !stage.isEmpty { facts.append("стадия «\(stage)»") }
        lines.append("Открытый объект: «\(store.projectDisplayName)»" + (facts.isEmpty ? "" : " — " + facts.joined(separator: ", ")))
        let others = store.projectWorkspaces.filter { $0.id != store.activeProjectID }.map { name($0.passport.name) }
        if !others.isEmpty {
            lines.append("Другие объекты: " + others.prefix(8).map { "«\($0)»" }.joined(separator: ", ") + (others.count > 8 ? " и ещё \(others.count - 8)" : ""))
        }

        // Бюджет: мой бюджет, план по статьям, потрачено; что вышло за план.
        if access.money { budget(store, into: &lines) }

        // Задачи: открытые со сроками (просроченные — отмечены), сколько сделано.
        let open = store.projectTasks.filter { $0.status != .done }
        let done = store.projectTasks.count - open.count
        if !store.projectTasks.isEmpty {
            lines.append("Задачи: открыто \(open.count), сделано \(done)")
            let today = Calendar.current.startOfDay(for: Date())
            let sorted = open.sorted { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }
            for task in sorted.prefix(8) {
                var notes = [task.status == .inProgress ? "в работе" : "к выполнению"]
                if let due = task.dueDate {
                    notes.append("срок \(due.formatted(.dateTime.day().month(.abbreviated)))")
                    if due < today { notes.append("просрочена") }
                }
                lines.append("- \(clip(task.title, 80)) (\(notes.joined(separator: ", ")))")
            }
        }

        // Этапы.
        if !store.milestones.isEmpty {
            let completed = store.milestones.filter(\.completed).count
            var line = "Этапы: пройдено \(completed) из \(store.milestones.count)"
            if let next = store.milestones.first(where: { !$0.completed }) { line += ", следующий — «\(next.title)»" }
            lines.append(line)
        }

        // Планы и комнаты с площадями.
        if !store.floorPlans.isEmpty {
            let rooms = store.floorPlans.prefix(12).map { plan in
                plan.area > 0.5 ? "\(name(plan.name)) \(plan.area.formatted(.number.precision(.fractionLength(0...1)))) м²" : name(plan.name)
            }
            lines.append("Планы и комнаты (\(store.floorPlans.count)): " + rooms.joined(separator: ", "))
        }

        // Последние расчёты.
        let calculations = store.calculations.sorted { $0.date > $1.date }.prefix(5)
        if !calculations.isEmpty {
            lines.append("Последние расчёты: " + calculations.map { calc in
                let object = calc.object.trimmingCharacters(in: .whitespacesAndNewlines)
                return calc.kind.title + (object.isEmpty ? "" : " — \(clip(object, 40))") + " (\(calc.date.formatted(.dateTime.day().month(.abbreviated))))"
            }.joined(separator: "; "))
        }

        // Фото объекта: сколько и подписи последних.
        if access.photos, !store.projectPhotos.isEmpty {
            let captions = store.projectPhotos.sorted { $0.createdAt > $1.createdAt }
                .map { $0.caption.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.prefix(5)
            lines.append("Фото объекта: \(store.projectPhotos.count)" + (captions.isEmpty ? "" : " — последние: " + captions.map { "«\(clip($0, 40))»" }.joined(separator: ", ")))
        }

        // Дневник: последняя запись.
        if access.team, let entry = store.diary.max(by: { $0.date < $1.date }) {
            lines.append("Последняя запись в дневнике (\(entry.date.formatted(.dateTime.day().month(.abbreviated)))): \(clip(entry.text, 160))")
        }

        // Команда — только роли (имена и телефоны остаются в приложении).
        if access.team, !store.projectTeam.isEmpty {
            var counts: [String: Int] = [:]
            var order: [String] = []
            for member in store.projectTeam {
                let role = (ContactRole(rawValue: member.role)?.title ?? member.role).lowercased()
                if counts[role] == nil { order.append(role) }
                counts[role, default: 0] += 1
            }
            lines.append("Команда: " + order.map { counts[$0, default: 0] > 1 ? "\($0) ×\(counts[$0, default: 0])" : $0 }.joined(separator: ", "))
        }
        if let hidden = access.hiddenNote { lines.append(hidden) }
        return AssistantLimits.clip(lines.joined(separator: "\n"), AssistantLimits.app)
    }

    private static func budget(_ store: AppStore, into lines: inout [String]) {
        let money = CalculationEngine.money
        let limit = store.budgetLimit(for: store.activeProjectID)
        let planned = store.budgetPlanned
        let actual = store.budgetActual
        var budget: [String] = []
        if limit > 0 { budget.append("мой бюджет \(money(limit))") }
        if planned > 0 { budget.append("по плану \(money(planned))") }
        budget.append("потрачено \(money(actual))")
        if limit > 0 { budget.append(actual > limit ? "перерасход \(money(actual - limit))" : "осталось \(money(limit - actual))") }
        lines.append("Бюджет: " + budget.joined(separator: ", "))
        let items = store.budgetItems.filter { $0.included && ($0.planned > 0 || $0.actual > 0) }
        for item in items.prefix(12) {
            var line = "- \(item.title): план \(money(item.planned)), потрачено \(money(item.actual))"
            if item.planned > 0, item.actual > item.planned { line += " (больше плана на \(money(item.actual - item.planned)))" }
            lines.append(line)
        }
    }

    private static func name(_ text: String) -> String {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return clip(clean.isEmpty ? "Без названия" : clean, 40)
    }

    private static func clip(_ text: String, _ limit: Int) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return flat.count > limit ? String(flat.prefix(limit - 1)) + "…" : flat
    }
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

// MARK: - Микрофон на аудиопотоке: буферы — распознаванию, громкость — шару и перебиванию

final class VoiceTap: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var lastLevelAt: TimeInterval = 0
    private var monoFormat: AVAudioFormat?
    /// Последние ~0,8 с звука (и когда записан, systemUptime), пока распознавание «дремлет» (звонок в тишине) или
    /// говорит Ника: проснулось или её перебили — получает их первыми.
    private var recent: [(buffer: AVAudioPCMBuffer, at: TimeInterval)] = []
    private var recentFrames: AVAudioFrameCount = 0
    private var keepsRecent = false
    /// Громкость 0…1 не чаще 20 раз в секунду (ставится один раз до запуска микрофона).
    var onLevel: (@Sendable (Double) -> Void)?

    /// `replay` — сначала отдать новому распознаванию звук последних ~0,8 с (первое слово после тишины или перебивания не
    /// теряется); `from` — только записанный с этой секунды (перебили: с начала речи человека, без хвоста речи Ники).
    /// Новое распознавание всегда начинает хвост заново; остановка (nil) его не трогает — его заберёт следующее.
    func setRequest(_ request: SFSpeechAudioBufferRecognitionRequest?, replay: Bool = false, from: TimeInterval? = nil) {
        lock.lock()
        self.request = request
        if let request {
            if replay { for kept in recent where kept.at >= (from ?? 0) { request.append(kept.buffer) } }
            recent = []
            recentFrames = 0
            keepsRecent = false
        }
        lock.unlock()
    }

    /// Распознавание задремало или Ника заговорила в звонке: с этой минуты копить хвост звука (до следующего распознавания).
    func keepRecent() {
        lock.lock()
        keepsRecent = true
        lock.unlock()
    }

    func consume(_ buffer: AVAudioPCMBuffer) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        let target = request
        let keeping = keepsRecent
        lock.unlock()
        if let target {
            target.append(mono(buffer))
        } else if keeping, let copy = Self.copy(mono(buffer)) {
            // Распознавания нет — копим короткий хвост звука для пробуждения.
            lock.lock()
            recent.append((copy, now))
            recentFrames += copy.frameLength
            let keep = AVAudioFrameCount(copy.format.sampleRate * 0.8)
            while recentFrames > keep, recent.count > 1 {
                recentFrames -= recent.removeFirst().buffer.frameLength
            }
            lock.unlock()
        }
        guard now - lastLevelAt >= 0.05 else { return }
        lastLevelAt = now
        onLevel?(Self.level(of: buffer))
    }

    /// С эхоподавлением на некоторых iPhone вход многоканальный — распознаванию отдаём первый канал.
    private func mono(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer {
        let format = buffer.format
        guard format.channelCount > 1, format.commonFormat == .pcmFormatFloat32, !format.isInterleaved,
              let source = buffer.floatChannelData else { return buffer }
        if monoFormat?.sampleRate != format.sampleRate {
            monoFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: format.sampleRate, channels: 1, interleaved: false)
        }
        guard let monoFormat, let out = AVAudioPCMBuffer(pcmFormat: monoFormat, frameCapacity: buffer.frameLength),
              let destination = out.floatChannelData else { return buffer }
        out.frameLength = buffer.frameLength
        destination[0].update(from: source[0], count: Int(buffer.frameLength))
        return out
    }

    /// Копия буфера: движок может переиспользовать память буфера после обратного вызова.
    private static func copy(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let format = buffer.format
        guard format.commonFormat == .pcmFormatFloat32, let source = buffer.floatChannelData,
              let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength),
              let destination = out.floatChannelData else { return nil }
        out.frameLength = buffer.frameLength
        let channels = format.isInterleaved ? 1 : Int(format.channelCount)
        let samples = Int(buffer.frameLength) * (format.isInterleaved ? Int(format.channelCount) : 1)
        for channel in 0..<channels { destination[channel].update(from: source[channel], count: samples) }
        return out
    }

    static func level(of buffer: AVAudioPCMBuffer) -> Double {
        guard let data = buffer.floatChannelData?[0] else { return 0 }
        let count = Int(buffer.frameLength)
        guard count > 0 else { return 0 }
        var sum: Float = 0
        var samples = 0
        var i = 0
        while i < count { sum += data[i] * data[i]; samples += 1; i += 4 }
        let rms = (sum / Float(max(samples, 1))).squareRoot()
        let db = 20 * log10(max(rms, 0.000_01))
        return Double(min(max((db + 50) / 40, 0), 1))
    }
}

// MARK: - Панель отдельным экраном (снимки экрана; в приложении панель живёт в окне AssistantOverlay)

struct VoiceAssistantSheet: View {
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                Theme.background.ignoresSafeArea()
                NikaSheet(maxHeight: max(220, geo.size.height - 16))
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
            }
        }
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
        case .spend(let value, let item):
            let existing = store.budgetItems.first { $0.title == item }?.id
            action.apply(store: store)
            guard let id = existing ?? store.budgetItems.last(where: { $0.title == item })?.id else { return nil }
            return .spend(project: project, itemID: id, amount: value.rounded(), created: existing == nil)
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
            guard store.activeProjectID == project, let i = store.budgetItems.firstIndex(where: { $0.id == itemID }),
                  store.budgetItems[i].actual >= amount else { return false }
            let item = store.budgetItems[i]
            if created, item.actual == amount, item.planned == 0 {
                store.budgetItems.remove(at: i)
            } else {
                store.budgetItems[i].actual = item.actual - amount
            }
            return true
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

    static func load() -> [AssistantConversation] {
        guard let data = try? Data(contentsOf: UserDataPaths.assistantConversations),
              let list = try? JSONDecoder().decode([AssistantConversation].self, from: data) else { return [] }
        return list
    }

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
    }

    /// «Новый разговор».
    func newConversation() {
        Haptics.tap()
        startFreshConversation()
        outcome = nil
        lastActivity = Date()
    }

    /// «Продолжить»: помощник снова помнит этот разговор.
    func continueConversation(_ id: UUID) {
        guard let saved = conversations.first(where: { $0.id == id }) else { return }
        Haptics.tap()
        currentConversation = id
        history = Array(saved.turns.suffix(100))
        sheetFrom = 0
        keepSheetTurns = true
        outcome = nil
        lastActivity = Date()
    }

    func deleteConversation(_ id: UUID) {
        if currentConversation == id { startFreshConversation() }
        conversations.removeAll { $0.id == id }
        if !conversationsLoaded { conversationsDeleted.insert(id) }
        AssistantConversation.save(conversations)
    }

    func removeAllConversations() {
        startFreshConversation()
        conversations.removeAll()
        if !conversationsLoaded { conversationsCleared = true }
        AssistantConversation.save(conversations)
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
