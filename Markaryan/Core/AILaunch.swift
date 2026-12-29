import Foundation

// MARK: - Запуск платной работы ИИ: цена с кнопки, комната и ключ — вместе
// Экран делает `AILaunch` в момент нажатия, держит до результата и запускает работу через `run`:
// • дороже цены с кнопки сервер не спишет, а спросит (`AIPayNeeded`);
// • «Повторить» после обрыва — тем же запуском: ключ тот же, готовый ответ сервер отдаёт без второй оплаты;
// • комната запоминается под ключом: «На что ушли кредиты» пишет её второй строкой и открывает.
// Без экрана и сети — Tests/Credits.

struct AILaunch: Equatable, Sendable {
    let work: AIWork
    /// Сколько кредитов человек разрешил, нажав кнопку с ценой; nil — точной цены не показывали.
    let maxCredits: Int?
    let place: AIPlace?
    let key: String
    /// Задание человека — голосом или словами, до запуска («только электрика», «ищи подешевле»): уходит к ИИ со всеми запросами запуска.
    let wish: String

    /// - Parameter price: цена с кнопки (`AIGate.price`). «От N», «цену покажем до запуска» и незагруженная — не потолок.
    init(_ work: AIWork, price: AIPrice? = nil, place: AIPlace? = nil, key: String = UUID().uuidString, wish: String = "") {
        self.work = work
        self.place = place
        self.key = key
        self.wish = wish.trimmingCharacters(in: .whitespacesAndNewlines)
        switch price {
        case .credits(let n, .exact), .credits(let n, .upTo): maxCredits = n
        case .free, .pack: maxCredits = 0
        case .credits(_, .from), .atLaunch, .loading, .failed, nil: maxCredits = nil
        }
    }

    private static let local = TaskLocal<AILaunch?>(wrappedValue: nil)
    /// Запуск, внутри которого идёт работа (и её дочерние задачи): его читает `ServerAIClient`.
    static var current: AILaunch? { local.get() }

    /// Выполнить работу этим запуском — все её запросы несут его цену, комнату и ключ.
    func run<T>(_ work: () async throws -> T) async rethrows -> T {
        try await Self.local.withValue(self) { try await work() }
    }

    /// Чем повторить после ошибки. Оборвалась связь — тем же запуском: готовый ответ сервер отдаёт без второй оплаты. Цена вышла
    /// выше, чем на кнопке, — ничего не списано: тот же ключ и названная цена. Иначе ответ был и не подошёл — новый запуск.
    func next(after error: Error) -> AILaunch {
        if let need = error as? AIPayNeeded { return AILaunch(work, price: .credits(need.price), place: place, key: key, wish: wish) }
        if error is URLError { return self }
        return AILaunch(work, maxCredits: maxCredits, place: place, key: UUID().uuidString, wish: wish)
    }

    private init(_ work: AIWork, maxCredits: Int?, place: AIPlace?, key: String, wish: String) {
        self.work = work
        self.wish = wish
        self.maxCredits = maxCredits
        self.place = place
        self.key = key
    }

    /// Ключ запроса внутри запуска: у повтора того же содержания — тот же, у другого — свой (сервер по ключу отдаёт прежний
    /// ответ, что бы в запросе ни лежало).
    func requestKey(_ content: [String]) -> String { key + "-" + Self.mark(content) }
    /// То же — по телу запроса целиком: у кого своего ключа нет.
    func requestKey(_ body: [String: Any]) -> String {
        let data = try? JSONSerialization.data(withJSONObject: body, options: .sortedKeys)
        return requestKey([data.map { String(decoding: $0, as: UTF8.self) } ?? ""])
    }

    /// Запрос от имени этого запуска: цена с кнопки — потолком (дороже сервер не спишет, а спросит), ключ повтора — у кого его
    /// нет, комната — под этим ключом, для «На что ушли кредиты». Так подписан каждый платный запрос приложения.
    func signed(_ body: [String: Any], log: UserDefaults = .standard) -> [String: Any] {
        var signed = body
        let own = body["requestKey"] as? String ?? requestKey(body)
        signed["requestKey"] = own
        if body["maxCredits"] == nil, let maxCredits { signed["maxCredits"] = maxCredits }
        AILaunchLog.remember(own, self, defaults: log)
        return signed
    }

    /// Короткая метка содержания: одинаковая на всех запусках приложения (в отличие от `hashValue`).
    static func mark(_ parts: [String]) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for part in parts {
            for byte in part.utf8 { hash = (hash ^ UInt64(byte)) &* 1_099_511_628_211 }
            hash = (hash ^ 0xFF) &* 1_099_511_628_211 // граница частей: «аб» + «в» — не то же, что «а» + «бв»
        }
        return String(hash, radix: 36)
    }
}

// MARK: - Что и где делали: память для «На что ушли кредиты»

/// Ключ запроса → работа и комната. Только на этом iPhone: серверу названия комнат не нужны. Нет записи (другой iPhone, старая
/// сборка) — история показывает то, что знает сервер.
enum AILaunchLog {
    typealias Entry = AILaunchEntry

    static let storageKey = "ai.launches"
    /// Помним столько последних запросов — это месяцы работы и десятки килобайт.
    static let limit = 400
    /// Картинки одной задачи идут по несколько сразу: без очереди одна запись затёрла бы другую.
    private static let queue = NSLock()

    static func entries(_ defaults: UserDefaults = .standard) -> [Entry] {
        defaults.data(forKey: storageKey).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    /// Запомнить запрос; тот же ключ (повтор) — без второй записи.
    static func remember(_ key: String, _ launch: AILaunch, at now: Date = Date(), defaults: UserDefaults = .standard) {
        guard !key.isEmpty else { return }
        queue.lock()
        defer { queue.unlock() }
        var all = entries(defaults).filter { $0.key != key }
        all.append(Entry(key: key, work: launch.work.rawValue, place: launch.place, at: now))
        if let data = try? JSONEncoder().encode(Array(all.suffix(limit))) { defaults.set(data, forKey: storageKey) }
    }
}
