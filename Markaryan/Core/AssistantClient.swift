import Foundation

// MARK: - Голосовой помощник 2.0: связь с сервером
// POST /v1/ai/assistant — понять фразу (с экраном, историей, памятью и каталогом действий) и ответить;
// POST /v1/ai/tts — живой голос для ответа. Заголовки и продление подлинности — как у остальных запросов
// к серверу приложения (`ServerAIClient.send`). Данные уходят только на наш сервер.

/// Экран, с которого спрашивают: id и название экрана, что на нём сейчас (кратко, до 4000 знаков).
struct AssistantScreenInfo: Codable, Hashable, Sendable {
    var id: String
    var title: String
    var details: String

    init(id: String, title: String, details: String = "") {
        self.id = id
        self.title = title
        self.details = details
    }
}

/// Каким помощник должен быть: голос ("female" / "male"), имя, обращение ("ty" — на ты, "vy" — на вы, nil — как пойдёт).
struct AssistantPersona: Codable, Hashable, Sendable {
    var voice: String
    var name: String
    var address: String?

    init(voice: String = "female", name: String = "", address: String? = nil) {
        self.voice = voice
        self.name = name
        self.address = address
    }

    private enum CodingKeys: String, CodingKey { case voice, name, address }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        voice = (try? c.decode(String.self, forKey: .voice)) ?? "female"
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        address = try? c.decodeIfPresent(String.self, forKey: .address)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(voice == "male" ? "male" : "female", forKey: .voice)
        try c.encode(AssistantLimits.clip(name, 40), forKey: .name)
        if let address, address == "ty" || address == "vy" { try c.encode(address, forKey: .address) } else { try c.encodeNil(forKey: .address) }
    }
}

/// Запрос к помощнику. Пределы сервера (длина текста, история, память, инструменты) применяются при кодировании.
struct AssistantRequest: Encodable, Sendable {
    var text: String
    var history: [AssistantTurn]
    var memory: [String]
    var screen: AssistantScreenInfo
    var tools: [AssistantTool]
    var persona: AssistantPersona
    /// "ru", "en", "es", "zh".
    var language: String
    /// Ключ запроса: повтор с тем же ключом после обрыва связи вернёт тот же ответ без второго списания.
    var requestKey: String?
    /// Второй круг: requestKey первого круга — одна фраза, одно списание (у второго круга свой новый requestKey).
    var parentKey: String?
    /// Что приложение умеет (`AssistantSpeech.capabilities`): посторонняя речь, второй круг, сводка проектов.
    /// Пусто — прежний договор (сервер ведёт себя как раньше).
    var capabilities: [String]
    /// Сводка проектов человека (AssistantKnowledge): объект, бюджет, задачи, этапы, планы — до 3000 знаков.
    var app: String
    /// Что видно на экране: загруженное с содержимым, функция и её задание, надписи — до 9000 знаков (`NikaSight`).
    var sight: String = ""
    /// Загруженное фото или сам экран — JPEG; только с просьбой, которой это нужно.
    var picture: Data?
    /// Второй круг: что вышло с действиями прошлого ответа.
    var results: [AssistantResult]
    /// Второй круг: что помощник уже сказал вслух.
    var spoken: String
    /// "imperial" — в профиле выбраны футы: говорить в футах и дюймах; аргументы действий всё равно в метрах.
    var units: String = AssistantRequest.deviceUnits
    /// Название приложения, как на экране «Домой» (`Brand.name`): помощник называет приложение им, прежнее узнаёт.
    var appName: String = Brand.name
    /// На сколько кредитов за этот ответ человек согласился (`NikaPay`); без согласия сервер не спишет, а спросит.
    var maxCredits: Int?

    init(text: String, history: [AssistantTurn] = [], memory: [String] = [], screen: AssistantScreenInfo, tools: [AssistantTool] = [],
         persona: AssistantPersona = AssistantPersona(), language: String = AssistantRequest.deviceLanguage, requestKey: String? = nil,
         capabilities: [String] = [], app: String = "", results: [AssistantResult] = [], spoken: String = "", parentKey: String? = nil) {
        self.text = text
        self.history = history
        self.memory = memory
        self.screen = screen
        self.tools = tools
        self.persona = persona
        self.language = language
        self.requestKey = requestKey
        self.capabilities = capabilities
        self.app = app
        self.results = results
        self.spoken = spoken
        self.parentKey = parentKey
    }

    /// Язык интерфейса приложения в виде, который понимает сервер.
    static var deviceLanguage: String { AssistantLimits.language(AppLanguage.code) }
    /// Единицы из профиля: "metric" или "imperial".
    static var deviceUnits: String { Units.imperial ? "imperial" : "metric" }

    private enum CodingKeys: String, CodingKey {
        case text, history, memory, screen, tools, persona, language, requestKey, parentKey, capabilities, app, results, spoken, units, appName, maxCredits, sight, picture
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(AssistantLimits.clip(text, AssistantLimits.text), forKey: .text)
        try c.encode(AssistantLimits.history(history), forKey: .history)
        try c.encode(AssistantLimits.memory(memory), forKey: .memory)
        let info = AssistantScreenInfo(id: AssistantLimits.clip(screen.id, 80), title: AssistantLimits.clip(screen.title, 120),
                                       details: AssistantLimits.clip(screen.details, AssistantLimits.details))
        try c.encode(info, forKey: .screen)
        try c.encode(AssistantLimits.tools(tools), forKey: .tools)
        try c.encode(persona, forKey: .persona)
        try c.encode(AssistantLimits.language(language), forKey: .language)
        if let requestKey, !requestKey.isEmpty { try c.encode(AssistantLimits.clip(requestKey, 80), forKey: .requestKey) }
        if let parentKey, !parentKey.isEmpty { try c.encode(AssistantLimits.clip(parentKey, 80), forKey: .parentKey) }
        if units == "imperial" { try c.encode(units, forKey: .units) }
        if !appName.isEmpty { try c.encode(AssistantLimits.clip(appName, 40), forKey: .appName) }
        try c.encodeIfPresent(maxCredits, forKey: .maxCredits)
        let known = capabilities.filter { AssistantSpeech.known.contains($0) }
        guard !known.isEmpty else { return }
        try c.encode(known, forKey: .capabilities)
        if known.contains("app"), !app.isEmpty { try c.encode(AssistantLimits.clip(app, AssistantLimits.app), forKey: .app) }
        if known.contains("sight") {
            if !sight.isEmpty { try c.encode(AssistantLimits.clip(sight, AssistantLimits.sight), forKey: .sight) }
            if let picture { try c.encode(picture.base64EncodedString(), forKey: .picture) }
        }
        if known.contains("results"), !results.isEmpty {
            try c.encode(AssistantLimits.results(results), forKey: .results)
            try c.encode(AssistantLimits.clip(spoken, AssistantLimits.say), forKey: .spoken)
        }
    }
}

enum AssistantClientError: LocalizedError, Equatable {
    /// Сервер приложения не настроен в этой сборке.
    case noServer
    /// Сервер ответил ошибкой; message — уже понятный человеку текст.
    case server(status: Int, message: String)
    /// Ответ не разобрать или в нём ничего нет.
    case badReply
    /// Вместо звука пришло что‑то другое.
    case notAudio

    var errorDescription: String? {
        switch self {
        case .noServer: return "Умный помощник сейчас недоступен — работаю без сети.".tr
        case .server(_, let message): return message
        case .badReply: return "Помощник ответил непонятно. Попробуйте ещё раз.".tr
        case .notAudio: return "Живой голос не успел — ответ текстом".tr
        }
    }

    var status: Int? {
        if case .server(let status, _) = self { return status }
        return nil
    }
}

enum AssistantClient {
    static let askTimeout: TimeInterval = 25
    static let speechTimeout: TimeInterval = 15

    @MainActor private static var warmedAt = Date.distantPast

    /// Голосовой режим начинается: соединение с сервером помощника и голоса — заранее, не чаще раза в 20 с.
    @MainActor static func warmUp() {
        guard let base = AIServerConfig.baseURL, Date().timeIntervalSince(warmedAt) > 20 else { return }
        warmedAt = Date()
        Task.detached(priority: .utility) {
            // Заодно — метки голоса: сменился голос — прежние готовые фразы не прозвучат ни разу.
            let labels = await ServerAIClient.warmUp(base)
            SpeechCache.update(labels, language: AssistantRequest.deviceLanguage)
        }
    }

    /// Понять фразу и ответить. Действия — только из присланных инструментов (имена приводятся к именам каталога).
    /// Ошибка — приложение разбирает фразу своими правилами (AssistantParser).
    ///
    /// Бесплатные вопросы кончились — сначала согласие (`NikaPayGate`), без «да» ничего не списывается: ошибка со словами
    /// «кредиты не трачу» (как дневной лимит — простые команды работают). `pay` == .agreedOnly (Siri: окна нет) —
    /// `NikaPayNeeded`, спросит тот, кто вызвал.
    static func ask(_ request: AssistantRequest, pay: NikaPayMode = .ask) async throws -> AssistantReply {
        guard let base = AIServerConfig.baseURL else { throw AssistantClientError.noServer }
        // Ключ повтора: связь оборвалась после списания — повтор вернёт тот же ответ, второй раз не спишем.
        var keyed = request
        if keyed.requestKey?.isEmpty ?? true { keyed.requestKey = UUID().uuidString }
        let data: Data
        if request.parentKey?.isEmpty ?? true {
            let asked = keyed
            do {
                data = try await NikaPayGate.question(pay) { maxCredits in
                    var agreed = asked
                    agreed.maxCredits = maxCredits
                    return try await answer(base, agreed)
                }
            } catch let declined as NikaPayDeclined {
                throw AssistantClientError.server(status: 429, message: declined.localizedDescription)
            }
        } else {
            // Второй круг — часть того же вопроса: о цене не спрашиваем и сверх согласия не платим.
            keyed.maxCredits = await NikaPay.shared.agreedCredits
            data = try await answer(base, keyed)
        }
        await NikaPayGate.answered(data)
        guard let decoded = try? JSONDecoder().decode(AssistantReply.self, from: data) else { throw AssistantClientError.badReply }
        let reply = decoded.limited(to: AssistantLimits.tools(request.tools))
        // Фраза была не к помощнику (только если приложение само попросило так отвечать) — пустой ответ и есть ответ.
        if !reply.addressed, reply.actions.isEmpty, request.capabilities.contains("ignore") { return reply }
        guard !reply.say.isEmpty || !reply.actions.isEmpty || !reply.remember.isEmpty || !reply.forget.isEmpty else {
            throw AssistantClientError.badReply
        }
        return reply
    }

    /// Один запрос к серверу помощника; связь оборвалась — ещё раз тем же ключом.
    private static func answer(_ base: URL, _ request: AssistantRequest) async throws -> Data {
        let body = try JSONEncoder().encode(request)
        let (data, response): (data: Data, response: HTTPURLResponse)
        let started = Date()
        do {
            (data, response) = try await ServerAIClient.send(base, "v1/ai/assistant", body: body, timeout: askTimeout)
        } catch let error as URLError where error.code == .networkConnectionLost && Date().timeIntervalSince(started) < 10 {
            // Связь оборвалась быстро (сменилась сеть) — ещё раз тем же ключом. Долгий ответ (.timedOut) не повторяем:
            // ещё столько же ожидания — это «думает» почти минуту; дальше — правила телефона, как у первой Ники.
            (data, response) = try await ServerAIClient.send(base, "v1/ai/assistant", body: body, timeout: askTimeout)
        }
        guard (200...299).contains(response.statusCode) else {
            if let need = AIPayNeeded(data, status: response.statusCode) { throw need }
            throw AssistantClientError.server(status: response.statusCode, message: AIErrorText.server(data, status: response.statusCode))
        }
        return data
    }

    /// Голос для текста (до 700 знаков) по мере готовности: звук начинается через доли секунды, а не когда готова вся фраза.
    /// Старый сервер поля `stream` не знает и отдаёт фразу целиком — читается так же, только позже.
    static func speech(text: String, voice: String, speed: Double, timeout: TimeInterval = speechTimeout) async throws -> AssistantSpeechAudio {
        guard let base = AIServerConfig.baseURL else { throw AssistantClientError.noServer }
        guard !text.isEmpty else { throw AssistantClientError.notAudio }
        // Обещали кредит за ответ, а не за фразу: прежний сервер берёт за голос отдельно — тогда ответ текстом.
        guard await NikaPayGate.voiceIsFree else {
            throw AssistantClientError.server(status: 429, message: "Живой голос на сегодня исчерпан — отвечаю текстом".tr)
        }
        let payload: [String: Any] = [
            "text": text,
            "voice": voice == "male" ? "male" : "female",
            "speed": min(1.3, max(0.8, speed.isFinite ? speed : 1)),
            "language": AssistantRequest.deviceLanguage,
            "stream": true,
            // Только голос помощника — для сервера, который ещё умеет запасной.
            "lock": true,
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        let (bytes, failure, response) = try await ServerAIClient.open(base, "v1/ai/tts", body: body, timeout: timeout, accept: "audio/mpeg")
        guard let bytes else {
            throw AssistantClientError.server(status: response.statusCode, message: AIErrorText.server(failure, status: response.statusCode))
        }
        func header(_ name: String) -> String { response.value(forHTTPHeaderField: name)?.trimmingCharacters(in: .whitespaces) ?? "" }
        guard header("Content-Type").lowercased().hasPrefix("audio/") else { throw AssistantClientError.notAudio }
        let tag = header("X-TTS-Voice")
        return AssistantSpeechAudio(voice: tag.isEmpty ? nil : tag, fallback: header("X-TTS-Fallback") == "1",
                                    keep: header("X-TTS-Cache") != "once", marked: header("X-TTS-End") == "TAG", chunks: chunks(bytes))
    }

    /// Байты ответа → куски по 1 КБ (≈0,06 с звука). Обрыв связи или сервера — ошибка: оборванный звук не считается целым.
    private static func chunks(_ bytes: URLSession.AsyncBytes) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { out in
            let reading = Task.detached(priority: .userInitiated) {
                do {
                    var part = Data()
                    for try await byte in bytes {
                        part.append(byte)
                        if part.count >= 1_024 {
                            out.yield(part)
                            part = Data()
                        }
                    }
                    if !part.isEmpty { out.yield(part) }
                    out.finish()
                } catch { out.finish(throwing: error) }
            }
            out.onTermination = { _ in reading.cancel() }
        }
    }
}

/// Звук фразы с сервера: метка голоса (X-TTS-Voice; nil — сервер её не прислал), чужой ли это голос (X-TTS-Fallback, только у
/// старого сервера: такой звук не играем), хранить ли фразу и сам звук mp3 по мере прихода.
struct AssistantSpeechAudio: Sendable {
    let voice: String?
    let fallback: Bool
    var keep = true
    /// Целая фраза кончается пустой меткой ID3 (X-TTS-End): нет её — звук оборван, даже если соединение закрылось как обычно.
    var marked = false
    let chunks: AsyncThrowingStream<Data, Error>
}
