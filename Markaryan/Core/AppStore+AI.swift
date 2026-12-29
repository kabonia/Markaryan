import SwiftUI
import CoreImage
import Combine
import UIKit

// ИИ: движки, помощник, дизайн‑концепция, фотореалистичные картинки — часть AppStore.
extension AppStore {
    // MARK: Claude

    var usesClaude: Bool { aiPreference != .server && hasClaudeKey }
    var aiEngineTitle: String {
        guard usesClaude && AIServerConfig.baseURL == nil else { return "Сервер приложения" }
        let model = claudeModel.title.components(separatedBy: " — ").first ?? "Claude"
        return OpenRouterImageClient.isConfigured ? "\(model) через OpenRouter" : model
    }
    /// The AI the app talks to: the app's AI server when its address is set; otherwise the user's own key
    /// (Anthropic or OpenRouter) from the Keychain of this iPhone. Keys from files in the app — only in debug builds.
    var claudeClient: (any AIEngine)? {
        if let base = AIServerConfig.baseURL { return ServerAIClient(base: base) }
        guard usesClaude, let key = ClaudeClient.currentKey else { return nil }
        return ClaudeClient(apiKey: key, model: claudeModel.rawValue, workspaceID: ClaudeClient.isOpenRouterKey(key) ? nil : ClaudeClient.currentWorkspaceID)
    }
    /// The helper's AI: the server's cheap fast model; with the owner's own key — Claude Haiku.
    var helperEngine: (any AIEngine)? {
        if let base = AIServerConfig.baseURL { return ServerAIClient(base: base, tier: "helper") }
        guard usesClaude, let key = ClaudeClient.currentKey else { return nil }
        return ClaudeClient(apiKey: key, model: ClaudeModel.haiku.rawValue, workspaceID: ClaudeClient.isOpenRouterKey(key) ? nil : ClaudeClient.currentWorkspaceID)
    }
    /// The AI for the concept and the layout: the same engine as `claudeClient`, with the model picked on the
    /// «Дизайн» step first and the other models behind it. A key of Anthropic itself runs Claude models only.
    private var designEngine: (any AIEngine)? {
        // Сервер сам ставит первой лучшую модель для дизайна и держит запасные.
        if let base = AIServerConfig.baseURL { return ServerAIClient(base: base) }
        guard usesClaude, let key = ClaudeClient.currentKey else { return nil }
        if ClaudeClient.isOpenRouterKey(key) {
            return ClaudeClient(apiKey: key, model: designModel.rawValue, workspaceID: nil, fallbacks: designModel.fallbacks)
        }
        return ClaudeClient(apiKey: key, model: designModel.anthropicID ?? claudeModel.rawValue, workspaceID: ClaudeClient.currentWorkspaceID)
    }

    /// Some AI answers now: the server or a key on this iPhone.
    var aiAvailable: Bool { claudeClient != nil }
    var usesAIServer: Bool { AIServerConfig.baseURL != nil }

    /// Возможности сервера ИИ: при возврате в приложение — не чаще раза в 10 минут (`force` — сразу, например после смены сервера).
    func refreshAICapabilities(force: Bool = false) async {
        if !force, let last = AICapabilitiesThrottle.last, Date().timeIntervalSince(last) < 10 * 60 { return }
        AICapabilitiesThrottle.last = Date()
        guard let base = AIServerConfig.baseURL, let caps = try? await ServerAIClient(base: base).capabilities() else {
            AICapabilitiesThrottle.last = nil
            return
        }
        aiCapabilities = caps
        AIFeatures.shared.update(caps.features)
        SpeechCache.update(caps.voice, language: AssistantRequest.deviceLanguage)
    }
    func testClaude() async -> String {
        guard let claude = claudeClient else { return "ИИ не подключён: впишите OPENROUTER_API_KEY в AIServer.plist и пересоберите приложение." }
        do {
            let answer = try await claude.complete(system: "Отвечай одним коротким предложением по-русски.", turns: [ClaudeTurn(role: .user, text: "Скажи, что ты готов помогать.")], maxTokens: 60)
            return String(localized: "Работает: \(answer)")
        } catch { return error.localizedDescription }
    }
    static func turns(history: [(question: String, answer: String)], question: String, image: UIImage?) -> [ClaudeTurn] {
        var turns: [ClaudeTurn] = []
        for pair in history.suffix(8) {
            turns.append(ClaudeTurn(role: .user, text: pair.question))
            turns.append(ClaudeTurn(role: .assistant, text: pair.answer))
        }
        turns.append(ClaudeTurn(role: .user, text: question, image: image))
        return turns
    }
    /// Streaming answer from Claude, or nil when the server engine is used.
    func streamAssistant(question: String, context: AIAssistantContext, history: [(question: String, answer: String)], image: UIImage?) -> AsyncThrowingStream<String, Error>? {
        guard let claude = usesAIServer ? helperEngine : claudeClient else { return nil }
        track("assistant_stream")
        return claude.stream(system: ClaudePrompts.assistantSystem(context: context), turns: Self.turns(history: history, question: question, image: image), maxTokens: 2500)
    }

    // MARK: Pictures: photoreal render of the exact 3D model, pictures by description

    /// Picture engines on the server, in its order (the first answers when no engine is chosen),
    /// and the render models it offers — so the owner's comparison covers the three choices too.
    var imageEngines: [ImageEngine] {
        let engines = aiCapabilities.imageEngines
        return engines + aiCapabilities.renderModels.filter { choice in !engines.contains { $0.id == choice.id } }
    }

    /// Движки рендера, которые предлагает сервер (его порядок и выбор на шаге «Дизайн»), — ids «провайдер:модель».
    var offeredRenderEngines: [String] { (aiCapabilities.imageEngines + aiCapabilities.renderModels).map(\.id) }

    /// Движок, который сервер поставит первым для кадра по рецепту: быстрый (Nano Banana 3), с «Максимумом качества» —
    /// Nano Banana Pro; nil — сервер не предлагает ни того ни другого (тогда его порядок).
    var renderPrefer: String? { RenderSpeed.preferred(maxQuality: RenderSpeed.maxQuality, offered: offeredRenderEngines) }

    /// Кадры нарисует быстрый движок (он есть на сервере, «Максимум качества» выключен) — для оценок времени на экране.
    var renderFast: Bool { RenderSpeed.fast(maxQuality: RenderSpeed.maxQuality, offered: offeredRenderEngines) }

    /// Кадров рендера в минуту (`RenderSpeed.pace`) — по пределу сервера для этой установки (с оплатой предел выше).
    var renderPace: Int {
        let billed = BillingCenter.shared.me?.enabled == true
        let reported = billed ? aiCapabilities.rate.perMinutePaid : aiCapabilities.rate.perMinute
        return RenderSpeed.pace(serverPerMinute: RenderSpeed.serverPerMinute(billed: billed, reported: reported))
    }

    /// Something can turn the exact 3D render into a photo: the server, or a key in the owner's debug build.
    var photorealAvailable: Bool {
        !aiCapabilities.imageEngines.isEmpty || !aiCapabilities.imageEdit.isEmpty || OpenRouterImageClient.isConfigured || FluxClient.isConfigured || OpenAIImageClient.isConfigured
    }

    /// Image models understand English best: the AI translates the brief when it is available.
    func englishPrompt(_ text: String) async -> String {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.range(of: "[А-Яа-яЁё]", options: .regularExpression) != nil, var claude = helperEngine else { return clean }
        // Перевод — часть рендера, а не вопрос Нике. Прежний сервер считает его вопросом: бесплатные кончились — рендер идёт с русским
        // текстом, кредит молча не тратим.
        if var server = claude as? ServerAIClient { server.pay = .freeOnly; server.purpose = "prompt"; claude = server }
        let translator = claude
        // Перевод — подготовка к рендеру, а не рендер: медленный сервер не держит человека минутами до начала кадра.
        // Не успел за 30 секунд — идёт русский текст (модели картинок его понимают, хоть и хуже).
        let translated = await withTaskGroup(of: String?.self) { group -> String? in
            group.addTask {
                try? await translator.complete(system: "Translate the user's text into a concise English prompt for a photorealistic image model. Output only the prompt, no quotes.", turns: [ClaudeTurn(role: .user, text: clean)], maxTokens: 300)
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: Self.translateLimit)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        let english = translated?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return english.isEmpty ? clean : english
    }

    /// Срок перевода пожеланий перед рендером (наносекунды).
    nonisolated static let translateLimit: UInt64 = 5_000_000_000

    /// Сервер приложения рисует картинки — его адрес. Возможности сервера ещё не пришли (запуск без сети, рендер
    /// в первые секунды после запуска) — спросить сейчас; сервер не ответил — ошибка связи (её повторит `RenderRetry`),
    /// а не «впишите ключ в AIServer.plist». nil — сервера в сборке нет: свои ключи на iPhone.
    private func imageServer() async throws -> URL? {
        guard let base = AIServerConfig.baseURL else { return nil }
        func ready() -> Bool { !aiCapabilities.imageEngines.isEmpty || !aiCapabilities.imageEdit.isEmpty || !aiCapabilities.renderModels.isEmpty }
        if ready() { return base }
        await refreshAICapabilities(force: true)
        if ready() { return base }
        // Сервер ответил, но картинок не рисует — тогда свои ключи (если есть); иначе — нет связи с сервером.
        if OpenRouterImageClient.configuredKey != nil || FluxClient.configuredKey != nil || OpenAIImageClient.configuredKey != nil { return nil }
        throw URLError(.cannotConnectToHost)
    }

    /// Photoreal version of an image (the exact 3D render or a photo of the site).
    /// `engine`: nil — the render model picked on the «Дизайн» step first, the next engine when it fails;
    /// an engine id — only that engine (owner comparison).
    /// `library` — раздел «Мои файлы», куда кадр ляжет сам (оплаченное не теряется, даже если его не сохранили).
    func photorealRender(_ image: UIImage, prompt: String, engine: String? = nil, references: [MaterialReference] = [],
                         library: MyFiles.Section = .renders, requestKey: String? = nil) async throws -> RenderedImage {
        try Self.beginKeyedRender(requestKey)
        if let base = try await imageServer() {
            // A server before 1.3 knows only "flux" and "gpt".
            let chosen = engine ?? (aiCapabilities.imageEngines.isEmpty && aiCapabilities.renderModels.isEmpty ? aiCapabilities.imageEdit.first ?? "auto" : "auto")
            let result = try await ServerAIClient(base: base).editImage(image, prompt: prompt, engine: chosen, prefer: nil, references: references, requestKey: requestKey)
            track("photoreal_server")
            registerMeaningfulAction()
            let picture = result.image, title = library == .walks ? "Прогулка".tr : "Рендер".tr
            Task.detached(priority: .utility) { MyFiles.add(picture, to: library, title: title) }
            return result
        }
        // The user's own OpenRouter key on this iPhone: the picked model first.
        if let key = OpenRouterImageClient.configuredKey {
            // A given engine (owner comparison) runs alone; otherwise the picked model, then the others.
            let order = engine.map { [$0.hasPrefix("openrouter:") ? String($0.dropFirst("openrouter:".count)) : $0] } ?? renderModel.order
            let result = try await OpenRouterImageClient(apiKey: key).render(prompt: prompt, reference: image, models: order)
            track("photoreal_openrouter")
            registerMeaningfulAction()
            return result
        }
        // Owner's debug builds with keys in the app.
        if let key = FluxClient.configuredKey {
            let picture = try await FluxClient(apiKey: key, model: .max).edit(image, prompt: prompt)
            track("flux_render")
            registerMeaningfulAction()
            return RenderedImage(image: picture, engine: "local:flux-kontext-max", title: "FLUX Kontext Max")
        }
        if let key = OpenAIImageClient.configuredKey {
            let picture = try await OpenAIImageClient(apiKey: key).edit(image, prompt: prompt)
            track("gpt_render")
            registerMeaningfulAction()
            return RenderedImage(image: picture, engine: "local:gpt-image", title: "GPT Image")
        }
        throw ClaudeError.api("Картинки ИИ не подключены: впишите OPENROUTER_API_KEY в AIServer.plist.")
    }

    /// Рендер по рецепту — общий путь всех функций рендера (через `GeometryLockedRender`, он же проверяет геометрию).
    /// Сервер приложения: эскиз + образцы с ролями + рецепт, правила собирает сервер. Свой ключ OpenRouter и ключи
    /// в отладочной сборке: те же правила готовым текстом (`fallbackPrompt`), без образцов.
    /// `engine` — закреплённый за домом движок (nil — по порядку сервера), `seed` — для моделей, которые его понимают.
    /// `library` — раздел «Мои файлы», куда кадр ляжет сам (nil — не сохранять: конвейер сохранит итог сам).
    func recipeRender(_ image: UIImage, recipe: RenderRecipe, facts: String, references: [(role: RenderRole, image: UIImage)] = [],
                      products: [MaterialReference] = [], engine: String? = nil, seed: Int? = nil, library: MyFiles.Section? = nil,
                      requestKey: String? = nil) async throws -> RenderedImage {
        try Self.beginKeyedRender(requestKey)
        // Без образцов роли в тексте не упоминаются: картинка одна.
        var plain = recipe
        plain.roles = []
        let result: RenderedImage
        if let base = try await imageServer() {
            // Не чаще предела сервера в минуту: грани точек 360° и кадры прогулки идут параллельно (`RenderPacer`).
            try await RenderPacer.shared.acquire(limit: renderPace)
            // Без закреплённого движка — первым быстрый движок сервера (медленный — по «Максимуму качества»).
            result = try await ServerAIClient(base: base).editRecipe(image, recipe: recipe, facts: facts, references: references, products: products,
                                                                     engine: engine ?? "auto", prefer: engine == nil ? renderPrefer : nil,
                                                                     seed: seed, requestKey: requestKey)
            track("recipe_server")
        } else if let key = OpenRouterImageClient.configuredKey {
            let order = engine.map { [$0.hasPrefix("openrouter:") ? String($0.dropFirst("openrouter:".count)) : $0] } ?? renderModel.order
            result = try await OpenRouterImageClient(apiKey: key).render(prompt: plain.fallbackPrompt(facts: facts), reference: image, models: order)
            track("recipe_openrouter")
        } else if let key = FluxClient.configuredKey {
            let picture = try await FluxClient(apiKey: key, model: .max).edit(image, prompt: plain.fallbackPrompt(facts: facts))
            track("flux_render")
            result = RenderedImage(image: picture, engine: "local:flux-kontext-max", title: "FLUX Kontext Max")
        } else if let key = OpenAIImageClient.configuredKey {
            let picture = try await OpenAIImageClient(apiKey: key).edit(image, prompt: plain.fallbackPrompt(facts: facts))
            track("gpt_render")
            result = RenderedImage(image: picture, engine: "local:gpt-image", title: "GPT Image")
        } else {
            throw ClaudeError.api("Картинки ИИ не подключены: впишите OPENROUTER_API_KEY в AIServer.plist.")
        }
        registerMeaningfulAction()
        if let library {
            let picture = result.image, title = library == .walks ? "Прогулка".tr : "Рендер".tr
            Task.detached(priority: .utility) { MyFiles.add(picture, to: library, title: title) }
        }
        return result
    }

    /// Кадр с ключом задачи внутри `RenderRetry`: сообщить сторожу задачу и кадр (для «Остановить» и этапов на плашке),
    /// остановленную задачу не начинать.
    static func beginKeyedRender(_ requestKey: String?, step: RenderStep = .drawing) throws {
        guard let requestKey, let context = RenderContext.current else { return }
        context.adopt(requestKey: requestKey)
        if RenderJobs.isStopped(context.job) { throw RenderStop.cancelled }
        RenderJobs.report(context, step)
    }

    /// «Живой рендер 360°»: фотореалистичная панорама по точному эскизу 21:9 — только через сервер приложения.
    /// Возвращается уменьшенной до 4096 px по ширине (чётко и без лишней памяти на iPhone).
    func panoramaRender(_ guide: UIImage, prompt: String, references: [MaterialReference] = [], requestKey: String? = nil) async throws -> UIImage {
        guard let base = AIServerConfig.baseURL else { throw ClaudeError.api("Рендер 360° делает сервер приложения — проверьте интернет и попробуйте ещё раз.") }
        try Self.beginKeyedRender(requestKey)
        let result = try await ServerAIClient(base: base).editPanorama(guide, prompt: prompt, references: references, requestKey: requestKey)
        PerfTrack.answer(requestKey: requestKey, engine: result.title, credits: result.chargedCredits)
        track("live360_pano")
        registerMeaningfulAction()
        let raw = result.image, title = "Рендер 360°".tr
        // Резкость и уменьшение 4K‑панорамы — не на главном потоке (раньше прогулка на это время замирала).
        let (picture, fitted) = await Task.detached(priority: .userInitiated) { RenderImages.panoramaFinish(raw) }.value
        Task.detached(priority: .utility) { MyFiles.add(picture, to: .walks, title: title) }
        return fitted
    }

    /// Дорисовка невидимого на текстуре (пол «сверху»): ИИ закрашивает только пурпурные места.
    func textureFill(_ image: UIImage, prompt: String, requestKey: String? = nil) async throws -> UIImage {
        guard let base = AIServerConfig.baseURL else { throw ClaudeError.api("Нужен сервер приложения.") }
        try Self.beginKeyedRender(requestKey, step: .floor)
        return try await ServerAIClient(base: base).editImage(image, prompt: prompt, engine: "auto", requestKey: requestKey).image
    }

    /// Photoreal pictures by description: the server's picture engines, or a FLUX key in the owner's debug build.
    var picturesByDescriptionAvailable: Bool { !aiCapabilities.imageEngines.isEmpty || OpenRouterImageClient.isConfigured || FluxClient.isConfigured }

    /// Picture by description, without a source photo: the server's picture engines (or Kandinsky / Alice AI ART);
    /// FLUX.2 with a key in the owner's debug build. `requestKey` — повтор после обрыва связи заберёт готовое без второй оплаты.
    func pictureByDescription(_ prompt: String, aspectRatio: String? = nil, requestKey: String? = nil) async throws -> UIImage {
        if let base = AIServerConfig.baseURL, aiCapabilities.imageGenerate || !aiCapabilities.imageEngines.isEmpty {
            let picture = try await ServerAIClient(base: base).generateImage(prompt: prompt, aspectRatio: aspectRatio, requestKey: requestKey)
            track("picture_server")
            registerMeaningfulAction()
            let title = "Картинка".tr
            Task.detached(priority: .utility) { MyFiles.add(picture, to: .renders, title: title) }
            return picture
        }
        if let key = OpenRouterImageClient.configuredKey {
            let result = try await OpenRouterImageClient(apiKey: key).render(prompt: prompt, reference: nil, models: renderModel.order)
            track("picture_openrouter")
            registerMeaningfulAction()
            return result.image
        }
        guard let key = FluxClient.configuredKey else { throw ClaudeError.api("Картинки ИИ не подключены: впишите OPENROUTER_API_KEY в AIServer.plist.") }
        let picture = try await FluxClient(apiKey: key).generate(prompt: prompt)
        track("flux_generate")
        registerMeaningfulAction()
        return picture
    }

    /// AI interior concept for a plan: the AI (app server, or Claude directly in the owner's debug builds) chooses
    /// the items, their real sizes and where they belong (wall, corner, next to what) and writes the finishes;
    /// `LayoutEngine` places everything by the rules. Without a working AI the built‑in designer does the same on the iPhone.
    /// `allowOffline: false` — правки словами: встроенный дизайнер их не понимает, честнее показать ошибку.
    func generateDesign(for plan: FloorPlan, planImage: UIImage?, style: String, purpose: String, wishes: String, allowOffline: Bool = true) async throws -> DesignProposal {
        let room = DesignComposer.room(plan: plan, purpose: purpose)
        let request = """
        Помещение: \(purpose). Стиль: \(style).
        \(room.rulesRussian)
        Пожелания клиента: \(wishes.isEmpty ? "нет, предложи лучший вариант" : wishes)
        План помещения (JSON): \(PlanWalls.aiDescription(plan))
        На картинке — тот же план сверху, номера стен в кружках. Выбери состав мебели и оборудования с реальными размерами и привязками к стенам и друг к другу — координаты не нужны, расстановку по правилам сделает приложение.
        """
        // Without a working AI (no key, disabled account, no internet) the built‑in designer makes the project on the iPhone.
        func offline() throws -> DesignProposal {
            guard let proposal = OfflineDesigner.propose(plan: plan, style: style, purpose: purpose, wishes: wishes) else {
                throw ClaudeError.api("Не удалось расставить предметы в этом помещении. Проверьте скан.")
            }
            track("design_offline")
            registerMeaningfulAction()
            return proposal
        }
        guard claudeClient != nil else {
            guard allowOffline else { throw ClaudeError.noKey }
            return try offline()
        }
        do { return try await aiDesign(for: plan, planImage: planImage, purpose: purpose, request: request) }
        catch {
            // Цена вышла выше той, что на кнопке, — решает человек, а не встроенный дизайнер.
            if !allowOffline || error is CancellationError || error is AIPayNeeded { throw error }
            return try offline()
        }
    }

    private func aiDesign(for plan: FloorPlan, planImage: UIImage?, purpose: String, request: String) async throws -> DesignProposal {
        guard let claude = designEngine else { throw ClaudeError.noKey }
        // Ключ оплаченного запроса: по нему сервер делает бесплатный второй заход и возвращает кредиты.
        let paid = AILaunch.current?.requestKey(["design_proposal", request]) ?? UUID().uuidString
        /// nil — ответ пришёл, а дизайна в нём нет: ни один предмет не встал в комнату.
        func ask(_ text: String, again: Bool = false) async throws -> DesignProposal? {
            var engine = claude
            if var server = claude as? ServerAIClient {
                server.requestKey = again ? paid + "-2" : paid
                server.redoOf = again ? paid : nil
                // Чья это комната: приложение закроют раньше ответа — вариант всё равно ляжет к ней (PaidDelivery).
                server.owner = PaidOwner(object: activeProjectID, plan: plan.id, note: purpose)
                engine = server
            }
            let answer = try await engine.structuredAnswer(system: ClaudePrompts.designPrompt(city: userRegion?.city), turns: [ClaudeTurn(role: .user, text: text, image: planImage)], toolName: "design_proposal", toolDescription: "Концепция дизайна: мебель и оборудование с привязками к стенам, отделка, свет и бюджет", schema: ClaudePrompts.designSchema, maxTokens: 16000)
            guard var proposal = try? DesignComposer.proposal(from: answer.data, plan: plan, purpose: purpose), !proposal.furniture.isEmpty else { return nil }
            // Which model made it: the one that answered, or the picked one when the engine does not say.
            proposal.designModel = answer.model
            return proposal
        }
        var proposal = try await ask(request)
        if proposal == nil {
            // An empty layout gives an empty plan and an empty 3D model: ask once more, explicitly. За дизайн платят один раз:
            // второй заход — за счёт сервера, а прежний сервер списал бы ещё раз — его не просим.
            let retry = request + "\n\nВАЖНО: в прошлом ответе не было предметов или ни один не поместился. Обязательно заполни items реальными предметами с размерами в метрах, которые помещаются в эту комнату."
            let me = BillingCenter.shared.me
            if !(claude is ServerAIClient) || me?.question != nil || me?.enabled == false { proposal = try? await ask(retry, again: true) }
        }
        guard let proposal else {
            var back = 0
            if claude is ServerAIClient, BillingCenter.shared.me?.enabled == true, let refund = await RenderRefund.reject(requestKey: PaidAnswers.shared.sentKey(paid), design: true) {
                back = refund.refunded
                if let balance = refund.balance { BillingCenter.shared.setBalance(balance) }
            }
            throw ClaudeError.api(back > 0 ? "ИИ не смог расставить мебель, кредиты вернулись. Попробуйте ещё раз." : "ИИ не смог расставить мебель. Попробуйте ещё раз.")
        }
        track("design_ai")
        registerMeaningfulAction()
        return proposal
    }

    func createVisualization(style: String, brief: String, source: UIImage?) async throws -> UIImage {
        // Старый адрес тоже рисует нейросетью по фото и описанию — то же согласие, что у /v1/ai/*.
        guard await AIConsent.require(source == nil ? .text : .photo) else { throw AIConsentDeclined() }
        guard let url = serverURL("/v1/public/visualization") else { throw VisualizationError.serverAddress }
        var values: [String: AnyEncodable] = ["style": AnyEncodable(style), "brief": AnyEncodable(brief)]
        if let source { values["imageBase64"] = AnyEncodable(try Self.compactJPEG(source, maxDimension: 1600, quality: 0.78, limit: 5_000_000, failure: VisualizationError.imagePreparation).base64EncodedString()) }
        let (data, http) = try await postJSON(url, body: try JSONEncoder().encode(values), timeout: 120)
        guard let http else { throw VisualizationError.server }
        guard (200...299).contains(http.statusCode) else {
            throw Self.serverMessage(data).map { VisualizationError.message($0) } ?? VisualizationError.server
        }
        let result = try JSONDecoder().decode(VisualizationResponse.self, from: data)
        guard let generated = Data(base64Encoded: result.imageBase64), let image = UIImage(data: generated) else { throw VisualizationError.imageDecoding }
        return image
    }

    private static func compactJPEG(_ image: UIImage, maxDimension: CGFloat, quality: CGFloat, limit: Int, failure: Error) throws -> Data {
        let scale = min(1, maxDimension / max(image.size.width, image.size.height))
        let size = CGSize(width: max(1, image.size.width * scale), height: max(1, image.size.height * scale))
        let format = UIGraphicsImageRendererFormat.default(); format.scale = 1
        let normalized = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        guard let data = normalized.jpegData(compressionQuality: quality), data.count <= limit else { throw failure }
        return data
    }
}

/// Обработка готовых рендеров вне главного потока (без привязки к AppStore).
enum RenderImages {
    private static let sharpenContext = CIContext()

    static func sharpened(_ image: UIImage, amount: Double = 0.55) -> UIImage {
        guard let cg = image.cgImage else { return image }
        let input = CIImage(cgImage: cg)
        guard let output = CIFilter(name: "CISharpenLuminance", parameters: [kCIInputImageKey: input, kCIInputSharpnessKey: amount])?.outputImage,
              let result = sharpenContext.createCGImage(output, from: input.extent) else { return image }
        return UIImage(cgImage: result)
    }

    /// Лёгкая резкость по яркости (панорама растянута на всю комнату — без неё предметы вблизи мягкие) и уменьшение
    /// до 4096 px по ширине: чётко и без лишней памяти на iPhone. Возвращает (для «Моих файлов», для прогулки).
    static func panoramaFinish(_ image: UIImage) -> (UIImage, UIImage) {
        // 0,15 вместо 0,55: сильная резкость давала ореолы по контурам панорам v1.
        let picture = sharpened(image, amount: 0.15)
        let width = picture.size.width * picture.scale
        guard width > 4096 else { return (picture, picture) }
        let size = CGSize(width: 4096, height: (picture.size.height * picture.scale * 4096 / width).rounded())
        let format = UIGraphicsImageRendererFormat.default(); format.scale = 1
        return (picture, UIGraphicsImageRenderer(size: size, format: format).image { _ in picture.draw(in: CGRect(origin: .zero, size: size)) })
    }
}

@MainActor enum AICapabilitiesThrottle {
    static var last: Date?
}
