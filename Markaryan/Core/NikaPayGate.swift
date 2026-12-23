import UIKit

// MARK: - Проход к Нике: согласие до отправки, счёт вопросов после ответа
// Один на голос, текст, Siri и «Помощь» (`AssistantClient.ask`, `ServerAIClient` помощника). Правила и слова — NikaPay.swift.

@MainActor enum NikaPayGate {
    /// Отправить вопрос: `send` получает, на сколько кредитов за ответ человек согласился. Нужно согласие (по счёту на iPhone
    /// или по ответу сервера) — спросить и отправить тем же ключом. `NikaPayDeclined` — не согласился, ничего не списано;
    /// спрашивать нельзя (`mode`) — `NikaPayNeeded`: спросит тот, кто вызвал, или обойдётся. `photo` — вопрос с фото.
    static func question<T>(_ mode: NikaPayMode = .ask, photo: Bool = false, _ send: (_ maxCredits: Int) async throws -> T) async throws -> T {
        let first = try await before(mode, photo: photo)
        do {
            return try await send(first)
        } catch let need as AIPayNeeded {
            return try await send(try await ask(NikaPayQuestion(price: need.price, balance: need.balance, photo: photo), mode))
        }
    }

    private static func before(_ mode: NikaPayMode, photo: Bool) async throws -> Int {
        let billing = BillingCenter.shared
        // Без сети баланс не придёт — вопрос не держим: ответит запасной разбор на iPhone.
        if MaketNetwork.shared.online, billing.me == nil || NikaPayRules.needsFreshCount(billing.me?.questions, at: billing.loadedAt, now: Date()) {
            await billing.refreshBalance(waiting: 2)
        }
        if photo { return try await beforePhoto(mode) }
        // Пакет с вопросами: новый сервер берёт единицу пакета сам, соглашаться не на что.
        let packed = billing.me?.question != nil && (billing.me?.packLeft("helper") ?? 0) > 0
        let consent = mode == .freeOnly ? nil : NikaPay.shared.consent
        switch NikaPayRules.step(billing.me?.questions, at: billing.loadedAt, packed: packed, consent: consent, now: Date()) {
        case .send(let maxCredits): return maxCredits
        case .ask(let price, let balance): return try await ask(NikaPayQuestion(price: price, balance: balance), mode)
        }
    }

    /// Вопрос с фото платный всегда. Цену показала сама кнопка (`AILaunch`) — нажатие и есть согласие; из пакета или кредитов
    /// не хватает — спрашивать не о чем (сервер скажет, сколько нужно).
    private static func beforePhoto(_ mode: NikaPayMode) async throws -> Int {
        let shown = AILaunch.current?.maxCredits ?? 0
        guard let me = BillingCenter.shared.me, let price = me.price(.photoQuestion).credits else { return shown }
        if shown >= price { return shown }
        guard me.credits >= price else { return price }
        return try await ask(NikaPayQuestion(price: price, balance: me.credits, photo: true), mode)
    }

    private static func ask(_ question: NikaPayQuestion, _ mode: NikaPayMode) async throws -> Int {
        let pay = NikaPay.shared
        if !question.photo, mode != .freeOnly, pay.agreedCredits >= question.price { return pay.agreedCredits }
        guard mode == .ask else { throw NikaPayNeeded(price: question.price, balance: question.balance) }
        NikaPayAlert.install()
        guard await pay.require(question) else { throw NikaPayDeclined(photo: question.photo) }
        return question.photo ? question.price : pay.agreedCredits
    }

    /// Ответ пришёл: счёт и остаток — сразу на экран. Прежний сервер их не присылает — спросить баланс.
    static func answered(_ json: Data) {
        struct Count: Decodable { var question: NikaQuestions? }
        guard let count = (try? JSONDecoder().decode(Count.self, from: json))?.question else {
            Task { await BillingCenter.shared.refreshBalance(waiting: 10) }
            return
        }
        BillingCenter.shared.apply(count)
    }

    /// Можно ли озвучивать новую фразу, не списав за неё отдельно (`NikaPayRules.voiceIsFree`).
    static var voiceIsFree: Bool {
        NikaPayRules.voiceIsFree(BillingCenter.shared.me?.questions, at: BillingCenter.shared.loadedAt, now: Date())
    }
}

// MARK: - Вопрос системным окном

/// Пока экран Ники не задаёт вопрос сам (`NikaPay.shared.present` — карточка в чате, голос в звонке), его задаёт это окно:
/// в своём UIWindow поверх листов и панели помощника, как окно согласия на ИИ.
@MainActor enum NikaPayAlert {
    private static var window: UIWindow?
    private static weak var previousKey: UIWindow?

    static func install() {
        let pay = NikaPay.shared
        guard pay.present == nil else { return }
        pay.present = { show($0, prompt: $1) }
        pay.close = { close() }
    }

    private static func show(_ question: NikaPayQuestion, prompt id: Int) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        // Приложение не на экране — спросить негде: ничего не тратим, но это не «Не сейчас».
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) else {
            NikaPay.shared.unshown(prompt: id)
            return
        }
        let root = NikaPayAlertRoot(question: question, prompt: id)
        let window = UIWindow(windowScene: scene)
        window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 100)
        window.backgroundColor = .clear
        window.overrideUserInterfaceStyle = scene.windows.first { $0.windowLevel == .normal }?.overrideUserInterfaceStyle ?? .unspecified
        window.rootViewController = root
        previousKey = scene.windows.first { $0.isKeyWindow }
        window.makeKeyAndVisible()
        self.window = window
    }

    private static func close() {
        guard let window else { return }
        self.window = nil
        window.isHidden = true
        previousKey?.makeKey()
        previousKey = nil
    }
}

private final class NikaPayAlertRoot: UIViewController {
    private let question: NikaPayQuestion
    private let prompt: Int
    private var shown = false

    init(question: NikaPayQuestion, prompt: Int) {
        self.question = question
        self.prompt = prompt
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !shown else { return }
        shown = true
        let id = prompt
        let alert = UIAlertController(title: NikaPayText.askTitle(question), message: NikaPayText.askMessage(question), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: NikaPayText.askNo, style: .cancel) { _ in NikaPay.shared.answer(false, prompt: id) })
        let yes = UIAlertAction(title: NikaPayText.askYes, style: .default) { _ in NikaPay.shared.answer(true, prompt: id) }
        alert.addAction(yes)
        alert.preferredAction = yes
        present(alert, animated: true)
    }
}
