import Foundation
#if canImport(Combine)
import Combine
#endif

// MARK: - Вопросы Нике: 20 в день бесплатно, дальше 1 кредит за ответ — и только после «да»
// Одно правило на голос, текст и «Помощь»: ответ и его голос — один вопрос. Здесь — счёт на сегодня, решение перед вопросом,
// согласие на день и все слова об этом (`NikaPayText`); экраны своих формулировок не заводят. Логика — без экрана и сети
// (Tests/Credits). Спрашивает `AssistantClient.ask` и `ServerAIClient` помощника — любой путь к Нике проходит здесь.
// Вопрос с фото — отдельно: он платный всегда, поэтому согласие — на каждый такой вопрос, а не на день.
//
// Вопрос человеку показывает `present`: карточка в чате, голос в звонке. Пока экран своего вопроса не поставил —
// системное окно (NikaPayGate.swift). «Не сейчас» — ничего не списано, `quietAfterDecline` не спрашиваем снова.

/// Сколько вопросов осталось сегодня и сколько стоит следующий (приходит с балансом и с каждым ответом).
struct NikaQuestions: Decodable, Equatable, Sendable {
    /// Бесплатно в день, если сервер числа не прислал.
    static let usualFree = 20

    var free: Int
    var used: Int
    var left: Int
    /// Кредитов за ответ, когда бесплатные кончились.
    var price: Int
    /// Голос ответа входит в вопрос. false — сервер прежний: новые фразы он считает отдельно.
    var voice: Bool
    /// Остаток кредитов после этого ответа.
    var balance: Int?

    init(free: Int, used: Int, left: Int, price: Int = 1, voice: Bool = true, balance: Int? = nil) {
        self.free = max(0, free)
        self.used = max(0, used)
        self.left = max(0, left)
        self.price = max(0, price)
        self.voice = voice
        self.balance = balance
    }

    private enum CodingKeys: String, CodingKey { case free, used, left, price, voice, balance }

    /// Терпимо: чего сервер не прислал — обычные значения.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let free = (try? c.decode(Int.self, forKey: .free)) ?? Self.usualFree
        let used = (try? c.decode(Int.self, forKey: .used)) ?? 0
        self.init(free: free, used: used, left: (try? c.decode(Int.self, forKey: .left)) ?? free - used,
                  price: (try? c.decode(Int.self, forKey: .price)) ?? 1, voice: (try? c.decode(Bool.self, forKey: .voice)) ?? true,
                  balance: try? c.decode(Int.self, forKey: .balance))
    }

    /// Новый день (UTC — как считает сервер): бесплатные снова все.
    var renewed: NikaQuestions { NikaQuestions(free: free, used: 0, left: free, price: price, voice: voice, balance: balance) }
}

/// Что делать перед вопросом.
enum NikaPayStep: Equatable, Sendable {
    /// Отправлять; `maxCredits` — на сколько кредитов за ответ человек согласился (0 — вопрос бесплатный или ещё не спрашивали).
    case send(maxCredits: Int)
    /// Бесплатные кончились, а «да» сегодня ещё не говорили.
    case ask(price: Int, balance: Int)
}

/// Согласие тратить кредиты на ответы — на один день и не дороже цены, с которой согласились.
struct NikaPayConsent: Codable, Equatable, Sendable {
    var day: String
    var credits: Int
}

enum NikaPayRules {
    /// День квоты — UTC, как на сервере («2026-12-22»).
    static func day(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// На сколько кредитов за ответ человек согласился сегодня.
    static func agreed(_ consent: NikaPayConsent?, now: Date) -> Int {
        guard let consent, consent.day == day(now) else { return 0 }
        return max(0, consent.credits)
    }

    /// Решение по тому, что известно на iPhone. Новый сервер без согласия и сам не спишет (`maxCredits`), поэтому неизвестное
    /// — отправляем. Прежний спишет молча: при нуле бесплатных спрашиваем до отправки.
    /// - Parameters:
    ///   - questions: счёт из баланса; nil — оплата выключена или баланс не загружен.
    ///   - at: когда этот счёт получен (вчерашний — бесплатные уже вернулись).
    ///   - packed: вопросы оплачены купленным пакетом.
    static func step(_ questions: NikaQuestions?, at: Date, packed: Bool = false, consent: NikaPayConsent?, now: Date) -> NikaPayStep {
        let agreed = agreed(consent, now: now)
        guard var q = questions, q.price > 0 else { return .send(maxCredits: agreed) }
        if day(at) != day(now) { q = q.renewed }
        if q.left > 0 || packed || agreed >= q.price { return .send(maxCredits: agreed) }
        // Кредитов нет — соглашаться не на что: сервер ответит «не хватает», и человеку предложат пополнить.
        if let balance = q.balance, balance < q.price { return .send(maxCredits: agreed) }
        return .ask(price: q.price, balance: q.balance ?? 0)
    }

    /// Прежний сервер считает и фразы голоса, а о счёте узнаём только из баланса: под конец бесплатных — переспросить баланс.
    static func needsFreshCount(_ questions: NikaQuestions?, at: Date, now: Date) -> Bool {
        guard let q = questions, !q.voice, q.price > 0 else { return false }
        return day(at) != day(now) || q.left <= 4 && now.timeIntervalSince(at) > 5
    }

    /// Можно ли просить у сервера голос ответа. Прежний сервер берёт за новую фразу отдельно: когда бесплатные кончились —
    /// ответ текстом, лишнего не списываем (обещали кредит за ответ, а не за фразу).
    static func voiceIsFree(_ questions: NikaQuestions?, at: Date, now: Date) -> Bool {
        guard let q = questions, !q.voice, q.price > 0 else { return true }
        return day(at) != day(now) || q.left > 0
    }
}

/// Как быть, если за ответ нужен кредит, а согласия сегодня ещё не было.
enum NikaPayMode: Equatable, Sendable {
    /// Спросить человека: карточка в чате, голос или окно.
    case ask
    /// Спросить негде (Siri): согласились раньше — отвечаем, нет — `NikaPayNeeded`, спросит тот, кто вызвал.
    case agreedOnly
    /// Мелочь, о которой человек не просил (перевод пожеланий к картинке): только бесплатно, даже после «да».
    case freeOnly
}

/// Человек не согласился тратить кредиты: ничего не отправлено и не списано.
struct NikaPayDeclined: LocalizedError, Equatable {
    var photo = false
    var errorDescription: String? { photo ? NikaPayText.photoDeclined : NikaPayText.declined }
}

/// Нужно согласие, а спросить здесь негде: кто вызвал, спросит сам.
struct NikaPayNeeded: LocalizedError, Equatable {
    var price: Int
    var balance: Int
    var errorDescription: String? { NikaPayText.spoken(price: price) }
}

/// О чём спрашиваем: цена ответа и сколько кредитов на балансе.
struct NikaPayQuestion: Equatable, Sendable {
    var price: Int
    var balance: Int
    /// Вопрос с фото: согласие — только на него, на день не запоминается.
    var photo = false
}

// MARK: - Слова

/// Все слова о цене вопросов — отсюда: «Кредиты», «Помощь», настройки Ники, подпись в чате, вопрос и отказ.
enum NikaPayText {
    /// «20 вопросов в день бесплатно, дальше 1 кредит за ответ» — одна строка на все экраны.
    static func rule(_ q: NikaQuestions?) -> String {
        rule(free: q?.free ?? NikaQuestions.usualFree, price: q?.price ?? 1)
    }

    static func rule(free: Int, price: Int) -> String {
        guard price > 0 else { return "Вопросы Нике — бесплатно".tr }
        return String(format: "%@ в день бесплатно, дальше %@ за ответ".tr, questions(free), CreditsText.count(price))
    }

    /// Голос отдельно не считается.
    static var voiceIncluded: String { "Ответ вслух входит в вопрос — отдельно голос не считается.".tr }

    /// Подпись в чате: «Бесплатно сегодня: 14 из 20» или «Бесплатные на сегодня закончились · дальше 1 кредит».
    static func footer(_ q: NikaQuestions?) -> String {
        guard let q, q.price > 0 else { return "Вопросы Нике — бесплатно".tr }
        if q.left > 0 { return String(format: "Бесплатно сегодня: %lld из %lld".tr, q.left, q.free) }
        return String(format: "Бесплатные на сегодня закончились · дальше %@".tr, CreditsText.count(q.price))
    }

    /// Вопрос: заголовок окна или карточки.
    static func askTitle(_ q: NikaPayQuestion) -> String {
        q.photo ? String(format: "Вопрос с фото — %@".tr, CreditsText.count(q.price)) : "Бесплатные вопросы на сегодня закончились".tr
    }
    /// Вопрос: что будет дальше.
    static func askMessage(_ q: NikaPayQuestion) -> String {
        if q.photo { return String(format: "Ника посмотрит на снимок и ответит. На балансе %@.".tr, CreditsText.count(q.balance)) }
        return String(format: "Дальше %@ за ответ, ответ вслух входит. На балансе %@.".tr, CreditsText.count(q.price), CreditsText.count(q.balance))
    }
    static var askYes: String { "Да, продолжить".tr }
    static var askNo: String { "Не сейчас".tr }

    /// То же голосом — в звонке и через Siri; ждём «да» или «нет».
    static func spoken(price: Int) -> String {
        String(format: "Бесплатные вопросы на сегодня закончились. Дальше %@ за ответ. Продолжить?".tr, CreditsText.count(price))
    }
    /// «Да» сказали.
    static var agreed: String { "Хорошо, продолжаем.".tr }
    /// «Нет»: ничего не тратим, завтра бесплатные вернутся.
    static var declined: String { "Хорошо, кредиты не трачу. Бесплатные вопросы вернутся завтра.".tr }
    /// «Нет» на вопрос с фото: снимок не ушёл.
    static var photoDeclined: String { "Хорошо, фото не отправлено и кредиты не списаны. Можно спросить словами.".tr }

    /// «20 вопросов», «1 вопрос».
    static func questions(_ n: Int) -> String {
        if AppLanguage.isRussian { return "\(n) " + CreditsText.plural(n, "вопрос", "вопроса", "вопросов") }
        return String(format: "%lld вопросов".tr, n)
    }
}

// MARK: - Спросить и запомнить

@MainActor
final class NikaPay {
    static let shared = NikaPay()
    static let storageKey = "nika.payConsent"
    /// Сколько не спрашиваем снова после «Не сейчас»: разговор идёт дальше без вопроса о кредитах на каждой фразе.
    static let quietAfterDecline: TimeInterval = 10 * 60

    #if canImport(Combine)
    let objectWillChange = ObservableObjectPublisher()
    #endif

    private let defaults: UserDefaults
    private let now: () -> Date
    private var waiters: [CheckedContinuation<Bool, Never>] = []
    /// Ждут, пока с экрана уйдёт чужой вопрос.
    private var turns: [CheckedContinuation<Void, Never>] = []
    private var declinedAt: Date?

    /// Согласие, которое помним (на день).
    private(set) var consent: NikaPayConsent?
    /// Вопрос сейчас на экране.
    private(set) var asking: NikaPayQuestion?
    /// Номер вопроса: ответ старого окна новое не трогает.
    private(set) var prompt = 0
    /// Показать вопрос номер `prompt`; ответ — `answer(_:prompt:)` или, если показать не удалось, `unshown(prompt:)`.
    /// nil — спросить негде: кредиты не тратим.
    var present: ((NikaPayQuestion, Int) -> Void)?
    /// Убрать вопрос: ответ получен.
    var close: () -> Void = {}

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = { Date() }) {
        self.defaults = defaults
        self.now = now
        consent = defaults.data(forKey: Self.storageKey).flatMap { try? JSONDecoder().decode(NikaPayConsent.self, from: $0) }
    }

    /// На сколько кредитов за ответ согласились сегодня (0 — не спрашивали или отказались).
    var agreedCredits: Int { NikaPayRules.agreed(consent, now: now()) }

    /// Недавно ответили «Не сейчас» — в чате вместо нового вопроса кнопка «Продолжить» (`require(askAgain: true)`).
    var declinedRecently: Bool { declinedAt.map { now().timeIntervalSince($0) < Self.quietAfterDecline } ?? false }

    /// Новый разговор — «Не сейчас» прошлого уже не действует.
    func newConversation() { declinedAt = nil }

    /// Спросить, если ещё не согласились на такую цену. true — можно тратить `question.price` за ответ до конца дня (вопрос с
    /// фото — только за него). `askAgain` — человек сам нажал «Продолжить»: спросить и сразу после «Не сейчас».
    func require(_ question: NikaPayQuestion, askAgain: Bool = false) async -> Bool {
        // На экране вопрос о другом: у каждого снимка согласие своё, «да» на день его не заменяет. Дождаться и спросить своё.
        while let shown = asking, shown.photo || question.photo {
            await withCheckedContinuation { turns.append($0) }
        }
        if !question.photo {
            if agreedCredits >= question.price { return true }
            if !askAgain, declinedRecently { return false }
        }
        guard let present else { return false }
        let yes = await withCheckedContinuation { continuation in
            waiters.append(continuation)
            // Один вопрос на все запросы, что ждут ответа.
            guard asking == nil else { return }
            asking = question
            prompt += 1
            changed()
            present(question, prompt)
        }
        return yes && (question.photo || agreedCredits >= question.price)
    }

    /// Ответ человека: «Продолжить» — до конца дня не спрашиваем; «Не сейчас» — ничего не списано. Вопрос с фото — ни то ни
    /// другое не запоминается: следующий снимок спросит снова.
    func answer(_ yes: Bool, prompt id: Int? = nil) {
        // Ответили вслед за другим окном или уже никто не ждёт — ни согласия на день, ни «Не сейчас» из этого не выходит.
        guard let question = asking, id == nil || id == prompt else { return }
        if question.photo { finish(yes, declined: false); return }
        if yes { agree(question.price) } else { finish(false, declined: true) }
    }

    /// Согласиться без окна: кнопка в чате, «да» голосом или Siri.
    func agree(_ credits: Int) {
        declinedAt = nil
        let value = NikaPayConsent(day: NikaPayRules.day(now()), credits: max(agreedCredits, credits))
        consent = value
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: Self.storageKey) }
        finish(true, declined: false)
        changed()
    }

    /// «Нет» без окна (голосом, Siri).
    func decline() {
        declinedAt = now()
        finish(false, declined: true)
        changed()
    }

    /// Окно не показалось или его убрала система без ответа — ждущие получают отказ, но это не «Не сейчас».
    func unshown(prompt id: Int) {
        guard id == prompt else { return }
        finish(false, declined: false)
    }

    private func finish(_ yes: Bool, declined: Bool) {
        guard asking != nil || !waiters.isEmpty else { return }
        if declined { declinedAt = now() }
        asking = nil
        changed()
        let waiting = waiters
        waiters.removeAll()
        for waiter in waiting { waiter.resume(returning: yes) }
        close()
        let next = turns
        turns.removeAll()
        for turn in next { turn.resume() }
    }

    private func changed() {
        #if canImport(Combine)
        objectWillChange.send()
        #endif
    }
}

#if canImport(Combine)
extension NikaPay: ObservableObject {}
#endif
