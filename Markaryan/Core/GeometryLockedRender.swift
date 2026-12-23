import UIKit
import Combine

// MARK: - Общий конвейер рендера с замком геометрии
//
// Все функции рендера («Рендер комнаты», «Правка рендера», «Дизайн‑презентация», «Дом в 360°», «Фотореализм дома»,
// кино‑прогулка, «Живой рендер 360°», «Улица в 360°») идут одним путём:
// 1) точный эскиз из 3D (`SketchRig`: кадр, линии, классы, глубина) или картинка (фото, скан);
// 2) просьба по рецепту (`RenderRecipe`) — правила собирает сервер; образцы с ролями: линии, вид за окном,
//    одобренный кадр того же дома (якорь), товары клиента;
// 3) один движок на дом (закрепляется по первому кадру) и одно зерно — кадры дома в одной манере;
// 4) проверка геометрии на iPhone (`RenderVerifier`); не прошёл — перерисовка с точной подсказкой, что исправить
//    (не больше 2 повторов на кадр и `retryBudget` на задачу; повторы сервер рисует за свой счёт — `credits`);
// 5) лучшая попытка в мягких пределах — с пометкой, иначе точный 3D‑кадр (ИИ не показывает искажённый дом);
// 6) кадр совмещается с эскизом, вид за окном возвращается из эскиза (там уже фотореалистичный сад или вид с этажа).

/// Что нарисовать.
struct LockedRenderRequest {
    var sketch: SketchPasses
    var recipe: RenderRecipe
    /// Факты сцены по‑английски (`Room3DBuilder.facts`): размеры, материалы, что где стоит — без правил.
    var facts: String
    /// Товары и материалы клиента (картинки‑образцы после ролей).
    var products: [MaterialReference] = []
    /// Фотореалистичный вид снаружи (образец «outside»).
    var outsidePlate: UIImage? = nil
    /// Ключ задачи кадра («walk:<ключ>:3»): этапы на плашке, «Остановить», повтор без повторной оплаты.
    var requestKey: String? = nil
    /// Раздел «Мои файлы» для готового кадра (nil — не сохранять).
    var library: MyFiles.Section? = nil
    /// Вернуть вид за окном из эскиза поверх кадра ИИ (там уже фотореалистичный вид).
    var composeOutside = false
    /// Посылать одобренный кадр того же дома как образец манеры.
    var useAnchor = true
    /// Попыток на кадр (1…3).
    var maxAttempts = 3
    /// Общий срок кадра со всеми попытками, секунды (nil — срок каждой попытки `RenderPolicy.jobLimit`, как раньше).
    /// Вышел — новая попытка не начинается, идущая обрывается: берётся лучшая готовая, а без неё — ошибка
    /// `RenderStop.timedOut` (грань 360° тогда показывает точный 3D, и точка не ждёт одну грань десятки минут).
    var timeBudget: TimeInterval? = nil
    /// Запуск функции, к которому относится кадр (`RenderJobState.begin`): его запас перерисовок. nil — последний
    /// начатый запуск этого дома.
    var run: RenderRun? = nil
    /// Сдвиг зерна дома для этого кадра: перерисовка по просьбе человека («Перерисовать бесплатно») — новый вариант
    /// того же кадра, а не та же картинка (0 — зерно дома, как у всех кадров).
    var seedOffset = 0
    /// Подпись кадра в «Мои файлы» (название проекта); nil — «Визуализация» («Прогулка» у кадров прогулки).
    var libraryTitle: String? = nil

    init(sketch: SketchPasses, recipe: RenderRecipe, facts: String) {
        self.sketch = sketch
        self.recipe = recipe
        self.facts = facts
    }
}

/// Готовый кадр.
struct LockedRenderResult {
    let image: UIImage
    /// Прошёл строгую проверку геометрии.
    let verified: Bool
    /// ИИ исказил геометрию — показан точный 3D‑кадр (`GeometryLockedRender.fallbackNote`).
    let fallback: Bool
    let score: RenderScore?
    let engine: String?
    let attempts: Int
    /// Кредиты, которые сервер вернул за этот кадр: показан точный 3D, а не нарисованный ИИ (`RenderRefund`). 0 — не
    /// возвращал (кадр бесплатный, уже возвращали, прошло больше 30 минут, лимит суток или оплата выключена).
    var refundedCredits = 0
    /// Списано за кадр по ответам сервера — сумма всех попыток (перерисовки после проверки сервер не берёт, если
    /// `redrawsFree`). nil — хоть по одной попытке сервер суммы не сообщил, оплата выключена или кадр не рисовали.
    var chargedCredits: Int? = nil
    /// Сколько шёл кадр со всеми попытками, секунд («Готово за 42 с» под результатом).
    var seconds: Double? = nil
}

extension LockedRenderResult {
    /// Пометка к точному 3D‑кадру, уже переведённая: «ИИ исказил геометрию…» и, если сервер вернул кредиты за кадр,
    /// «Кредиты за кадр возвращены: N». Для плашки хода — через « · », для подписи под кадром — с новой строки.
    func fallbackMessage(_ separator: String = "\n") -> String {
        [GeometryLockedRender.fallbackNote.tr, RenderRefund.note(refundedCredits), chargeNote].compactMap { $0 }.joined(separator: separator)
    }

    /// «Списано: 4 кредита» или nil (`RenderCharge.note`).
    var chargeNote: String? { RenderCharge.note(charged: chargedCredits, refunded: refundedCredits) }

    /// Итог для плашки хода: «Рендер готов · Списано: 4 кредита» или пометка точного 3D (с возвратом и списанием).
    func doneMessage(_ separator: String = " · ") -> String {
        fallback ? fallbackMessage(separator) : ["Рендер готов".tr, chargeNote].compactMap { $0 }.joined(separator: separator)
    }
}

/// Сколько кадр стоил на деле — по чеку сервера (`RenderedImage.chargedCredits`), за вычетом возврата.
enum RenderCharge {
    /// «Списано: 4 кредита» — только когда сервер правда списал. Ноль в чеке не значит «бесплатно»: так приходит и
    /// повтор запроса из кэша (кадр оплачен первым запросом), и кадр из пакета — поэтому при нуле строки нет вовсе;
    /// бесплатная перерисовка и так подписана «бесплатно» на кнопке. nil — сервер суммы не сообщил.
    static func note(charged: Int?, refunded: Int) -> String? {
        guard let charged else { return nil }
        let net = max(0, charged - refunded)
        return net > 0 ? String(format: "Списано: %@".tr, CreditsText.count(net)) : nil
    }
}

/// Возврат кредитов за кадр, где ИИ ни в одной попытке не удержал геометрию и показан точный 3D‑кадр.
/// Сервер возвращает за оплаченную попытку кадра («…:a1»; ключ перерисовки он сам сводит к ней) один раз на кадр,
/// не позже 30 минут после оплаты и не больше 5 раз в сутки; бесплатный кадр и повторный возврат узнаёт сам (`reason`).
enum RenderRefund {
    struct Result: Equatable {
        let refunded: Int
        let balance: Int?
        let reason: String?
    }

    /// nil — сервера нет или он не ответил вовремя: тогда кадр остаётся как есть, возврата просто нет.
    static func reject(requestKey: String) async -> Result? {
        guard let base = AIServerConfig.baseURL else { return nil }
        var request = AIServerConfig.request(base, "v1/ai/render/reject", method: "POST", timeout: 10)
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["requestKey": requestKey, "reason": "geometry"])
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            return Result(refunded: max(0, (json["refundedCredits"] as? NSNumber)?.intValue ?? 0),
                          balance: (json["balance"] as? NSNumber)?.intValue,
                          reason: json["reason"] as? String)
        } catch {
            return nil
        }
    }

    /// «Кредиты за кадр возвращены: 4» (nil — возвращено не было).
    static func note(_ credits: Int) -> String? {
        credits > 0 ? String(format: "Кредиты за кадр возвращены: %d".tr, credits) : nil
    }
}

/// Один запуск функции рендера (`RenderJobState.begin`): сколько кадров он рисует и сколько перерисовок ещё может
/// оплатить. Свой у каждого запуска: две функции одного дома (дом в 360° и фото дома) не пополняют запас друг друга,
/// и запуск не списывает больше `frames + retryBudget(frames)` кадров — цены, показанной на экране.
@MainActor final class RenderRun {
    let frames: Int
    private(set) var retriesLeft: Int

    init(frames: Int) {
        self.frames = max(1, frames)
        retriesLeft = GeometryLockedRender.retryBudget(frames: frames)
    }

    /// Взять одну перерисовку из запаса запуска.
    func useRetry() -> Bool {
        guard retriesLeft > 0 else { return false }
        retriesLeft -= 1
        return true
    }
}

/// Общее для всех кадров одного дома (ключ облика `lookKey`): закреплённый движок, зерно, якоря манеры и запас повторов.
/// Только в памяти на время работы приложения: на диск ничего не пишет (удаление объекта не должно оставлять следов).
/// После перезапуска функция восстанавливает движок и якоря из своих сохранённых кадров (`restore`).
@MainActor final class RenderJobState: ObservableObject {
    private static var registry: [String: RenderJobState] = [:]

    static func shared(_ lookKey: String) -> RenderJobState {
        if let existing = registry[lookKey] { return existing }
        let state = RenderJobState(lookKey: lookKey)
        registry[lookKey] = state
        return state
    }

    let lookKey: String
    private(set) var engine: String?
    /// Зерно дома: FNV‑1a ключа облика по модулю 2^31 — одинаковое после перезапуска.
    let seed: Int
    private var anchors: [RenderView: UIImage] = [:]
    /// Последний начатый запуск (кадры без своего `LockedRenderRequest.run` берут перерисовки из него).
    private(set) var run: RenderRun?
    /// Этап кадра, который рисуется сейчас (рисуем, проверяем геометрию, исправляем; nil — ничего не рисуется):
    /// подпись на маленькой плашке хода рендера в студии. Кадры, идущие параллельно, пишут сюда по очереди.
    @Published private(set) var step: RenderStep?

    private init(lookKey: String) {
        self.lookKey = lookKey
        self.seed = Self.seed(for: lookKey)
    }

    nonisolated static func seed(for lookKey: String) -> Int {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in lookKey.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        return Int(hash % 2_147_483_648)
    }

    /// Одобренный кадр этого дома для вида изнутри или снаружи.
    func anchor(_ view: RenderView) -> UIImage? { anchors[view] }

    /// После перезапуска: движок (если ещё не закреплён) и недостающие якоря — из сохранённых кадров функции.
    func restore(engine: String?, anchors: [RenderView: UIImage]) {
        if self.engine == nil, let engine, !engine.isEmpty { self.engine = engine }
        for (view, image) in anchors where self.anchors[view] == nil { self.anchors[view] = image }
    }

    /// Начало задачи из `frames` кадров: свой запуск с запасом `GeometryLockedRender.retryBudget(frames:)` перерисовок.
    /// Запуск, начатый раньше (другая функция того же дома ещё рисует), свой запас сохраняет, если его кадры несут
    /// свой `run`; иначе они берут перерисовки из нового запуска, но общий счёт не растёт сверх показанных цен.
    @discardableResult
    func begin(frames: Int) -> RenderRun {
        let started = RenderRun(frames: frames)
        run = started
        return started
    }

    var retriesLeft: Int { run?.retriesLeft ?? 0 }

    /// Забыть движок, якоря и запуск (новый облик дома).
    func reset() {
        engine = nil
        anchors = [:]
        run = nil
    }

    // MARK: Для конвейера

    func pin(_ engine: String) {
        guard self.engine == nil, !engine.isEmpty else { return }
        self.engine = engine
    }

    func unpin() { engine = nil }

    /// Этап кадра для подписи хода (`step`).
    func report(_ value: RenderStep?) {
        if step != value { step = value }
    }

    func keepAnchor(_ image: UIImage, for view: RenderView) {
        if anchors[view] == nil { anchors[view] = image }
    }

    /// Взять одну перерисовку из запаса последнего запуска (без начатого запуска — запуск на один кадр).
    func useRetry() -> Bool {
        (run ?? begin(frames: 1)).useRetry()
    }
}

/// Подготовка эскиза к проверке — один раз на кадр, а не на каждую попытку: карта классов (у вида снаружи фасад
/// проверяется как геометрия) и карта рёбер эскиза из одной картинки (`GeometryCheck`). Создаётся вне главного потока.
private struct LockedVerifyPrep: Sendable {
    let classes: [UInt8]?
    let geometry: GeometryCheck.Reference?
}

@MainActor enum GeometryLockedRender {
    /// Запас на перерисовки — четверть кадров задачи: цена на экране подтверждения включает его.
    nonisolated static let retryShare = 0.25
    /// Меньше этого на попытку не остаётся смысла: кадр 2K у движков — 10–95 с плюс отправка и проверка.
    nonisolated static let minAttemptTime: TimeInterval = 30
    /// Пометка у кадра, где показан точный 3D (экран показывает через .tr).
    static let fallbackNote: String = "ИИ исказил геометрию — показан точный 3D‑кадр"

    /// Перерисовок на задачу из `frames` кадров: четверть кадров, округлённая вверх, но не меньше одной.
    /// Тот же запас и в цене (`credits`), и в работе (`RenderJobState.begin`) — списать больше показанного нельзя.
    nonisolated static func retryBudget(frames: Int) -> Int {
        max(1, Int((Double(max(1, frames)) * retryShare).rounded(.up)))
    }

    /// Наибольшая цена задачи из `frames` кадров (nil — оплата выключена, 0 — рисовать нечего). Больше этого задача
    /// не списывает. Перерисовки после проверки геометрии сервер делает за свой счёт (`redrawsFree`): цена — только
    /// кадры. Сервер без этого (старый) берёт за перерисовку как за кадр — тогда в цене и запас `retryBudget`.
    static func credits(frames: Int, resolution: String = "2K", engine: String? = nil) -> Int? {
        guard let frame = BillingCenter.shared.frameCredits(resolution: resolution, engine: engine) else { return nil }
        guard frames > 0 else { return 0 }
        let count = BillingCenter.shared.me?.pricing?.redrawsFree == true ? frames : frames + retryBudget(frames: frames)
        // Верхняя граница: сервер берёт за кадр не больше его целой цены, а дробь кредита копится между кадрами,
        // поэтому обычно выходит меньше. Точная цена (`frameCreditsExact`) — только как «≈», не как «до/не больше»:
        // если ответил запасной движок, кадры честно стоят дороже оценки, и «до N» по точной цене было бы превышено.
        return count * frame
    }

    /// Ожидаемая цена той же задачи по точной цене кадра (дробь кредита копится между кадрами) — для «≈ N».
    /// nil — точной цены нет или она не меньше верхней границы (тогда показываем только «до M»).
    static func approxCredits(frames: Int, resolution: String = "2K", engine: String? = nil) -> Int? {
        guard frames > 0, let top = credits(frames: frames, resolution: resolution, engine: engine),
              let exact = BillingCenter.shared.frameCreditsExact(resolution: resolution, engine: engine), exact > 0 else { return nil }
        let count = BillingCenter.shared.me?.pricing?.redrawsFree == true ? frames : frames + retryBudget(frames: frames)
        let approx = max(1, Int((Double(count) * exact - 1e-6).rounded(.up)))
        return approx < top ? approx : nil
    }

    /// Проверка одной попытки.
    private struct Verdict {
        let score: RenderScore
        let strict: Bool
        let soft: Bool
        let quality: Double
        /// Что исправить в следующей попытке.
        let fix: String?
    }

    private struct Attempt {
        let image: UIImage
        let engine: String
        let verdict: Verdict
    }

    /// Что уходит на сервер в одной попытке кадра.
    private struct Call {
        var recipe: RenderRecipe
        var references: [(role: RenderRole, image: UIImage)]
        var products: [MaterialReference]
        var engine: String?
        var seed: Int
    }

    private static func call(_ request: LockedRenderRequest, attempt: Int, fix: String?, useAuto: Bool, job: RenderJobState, store: AppStore) -> Call {
        var recipe = request.recipe
        recipe.attempt = attempt
        recipe.fix = fix
        var references: [(role: RenderRole, image: UIImage)] = []
        if let lines = request.sketch.lines { references.append((role: .lines, image: lines)) }
        if let plate = request.outsidePlate { references.append((role: .outside, image: plate)) }
        if request.useAnchor, let anchor = job.anchor(recipe.view) { references.append((role: .anchor, image: anchor)) }
        let products = Array(request.products.filter { $0.ready }.prefix(max(0, 8 - references.count)))
        recipe.roles = references.map { $0.role } + products.map { _ in RenderRole.product }
        // Медленный движок, закреплённый в прошлых запусках, без «Максимума качества» не держим (`RenderSpeed.pinned`).
        let engine = useAuto ? nil : RenderSpeed.pinned(job.engine, maxQuality: RenderSpeed.maxQuality, prefer: store.renderPrefer)
        let seed = (job.seed + max(0, request.seedOffset) + attempt - 1) % 2_147_483_648
        return Call(recipe: recipe, references: references, products: products, engine: engine, seed: seed)
    }

    /// Первая попытка кадра — готовым запросом на диск: свернут приложение, и его отправит сама iOS (Core/FrameQueue.swift).
    /// `render` потом получит тот же ответ по тому же ключу. `title` — имя работы для уведомления.
    static func enlist(_ request: LockedRenderRequest, title: String, job: RenderJobState, store: AppStore) async {
        guard let baseKey = paidKey(request, store: store), let base = AIServerConfig.baseURL, !store.aiCapabilities.imageEngines.isEmpty else { return }
        defer { RecipeImageCache.shared.drop(sketch: request.sketch.beauty) }
        let call = Self.call(request, attempt: 1, fix: nil, useAuto: false, job: job, store: store)
        guard let body = try? await ServerAIClient(base: base).recipeBody(request.sketch.beauty, recipe: call.recipe, facts: request.facts,
                                                                          references: call.references, products: call.products,
                                                                          engine: call.engine ?? "auto", prefer: call.engine == nil ? store.renderPrefer : nil,
                                                                          seed: call.seed, requestKey: baseKey + ":a1"),
              !Task.isCancelled else { return }
        let box = HouseBuildBox(value: body), pace = store.renderPace
        await Task.detached(priority: .utility) {
            guard let data = try? JSONSerialization.data(withJSONObject: box.value) else { return }
            FrameCourier.shared.enlist(key: baseKey + ":a1", title: title, body: data, pace: pace)
        }.value
    }

    /// Нарисовать кадр по эскизу с проверкой геометрии. Сам ведёт этапы кадра на плашке задачи (по ключу запроса)
    /// и сам повторяет при обрыве связи (`RenderRetry`) — оборачивать вызов в `RenderRetry.run` не нужно.
    static func render(_ request: LockedRenderRequest, job: RenderJobState, store: AppStore, report: ((RenderStep?) -> Void)? = nil) async throws -> LockedRenderResult {
        let sketch = request.sketch
        // Прошлый раз за этот кадр заплатили, а увидеть не успели (приложение закрыли) — просим его прежним ключом (FrameKeys).
        // Ход на плашке и «Остановить» — всегда по ключу этого запуска.
        let baseKey = paidKey(request, store: store)
        let jobID = request.requestKey.flatMap { RenderJobKey.job(requestKey: $0) }
        let item = request.requestKey.flatMap { RenderJobKey.item(requestKey: $0) }
        let context = RenderContext(job: jobID, item: item, title: "")
        context.adopt(requestKey: request.requestKey)
        func step(_ value: RenderStep?) {
            RenderJobs.report(context, value)
            job.report(value)
            report?(value)
        }

        let maxAttempts = max(1, min(3, request.maxAttempts))
        // Перерисовки — из запаса своего запуска (без начатого запуска — только этот кадр с запасом одного кадра).
        let run = request.run ?? job.run ?? RenderRun(frames: 1)
        // Вид за окном сверяется, только если он не возвращается из эскиза целиком.
        let checkOutside = request.recipe.outside == .sketch && !(request.composeOutside && sketch.outsideMask != nil)
        var best: Attempt? = nil
        var accepted: Attempt? = nil
        var fix: String? = nil
        var made = 0
        // Чек сервера по попыткам (`chargedCredits`): только при включённой оплате — иначе строки «Списано» нет.
        let billed = BillingCenter.shared.me?.enabled == true
        var charged: Int? = nil
        // Хоть одна попытка без суммы в чеке — итог неизвестен: лучше без строки, чем заниженное «Списано».
        var chargeUnknown = false
        var engineRetried = false
        // Этот кадр идёт движками сервера по порядку, не закреплённым (сбой закреплённого или два его промаха подряд).
        var useAuto = false
        var pinnedMisses = 0
        // Подготовка эскиза к проверке — при первой проверке, дальше та же (`LockedVerifyPrep`).
        var prep: LockedVerifyPrep? = nil
        // Сжатые эскиз и образцы держатся для повторов этого кадра — после кадра не нужны (`RecipeImageCache`).
        defer { RecipeImageCache.shared.drop(sketch: sketch.beauty) }
        var attempt = 1
        // Общий срок кадра на все попытки (`RenderPolicy.frameLimit`): перерисовки не растягивают кадр на полчаса.
        let started = Date()
        // Журнал скорости: когда пришёл первый ответ ИИ.
        var firstAnswer: Date?
        func perf(_ outcome: PerfOutcome, engine: String?) {
            // Движок — названием («Seedream 4»), как в списке моделей, а не номером сервера.
            let title = engine.map { id in store.imageEngines.first { $0.id == id }?.title ?? id }
            PerfTrack.frameFinished(job: jobID, feature: request.recipe.feature, started: started, firstAnswer: firstAnswer, attempts: made,
                                    engine: title, credits: chargeUnknown ? nil : charged, outcome: outcome)
        }
        step(.drawing)
        do {
            attempts: while attempt <= maxAttempts {
                if RenderJobs.isStopped(jobID) { throw RenderStop.cancelled }
                // Срок кадра: на новую попытку нужно хоть полминуты; не хватает — лучшая готовая или ошибка срока.
                var attemptLimit = RenderPolicy.jobLimit
                if let budget = request.timeBudget {
                    let remaining = budget - Date().timeIntervalSince(started)
                    if remaining < Self.minAttemptTime {
                        if best != nil { break attempts }
                        if attempt > 1 || remaining <= 0 { throw RenderStop.timedOut }
                    }
                    attemptLimit = min(attemptLimit, max(Self.minAttemptTime, remaining))
                }
                try Task.checkCancellation()
                guard let limit = RenderPolicy.attemptLimit(spent: Date().timeIntervalSince(started), hasResult: best != nil) else { break attempts }
                attemptLimit = min(attemptLimit, limit)
                let call = Self.call(request, attempt: attempt, fix: fix, useAuto: useAuto, job: job, store: store)
                let recipe = call.recipe, references = call.references, products = call.products, engine = call.engine, seed = call.seed
                let key = baseKey.map { "\($0):a\(attempt)" }
                let sent = recipe, roles = references, beauty = sketch.beauty, facts = request.facts
                let rendered: RenderedImage
                do {
                    rendered = try await RenderRetry.run(limit: attemptLimit, job: jobID, item: item, title: context.title, track: false) {
                        try await store.recipeRender(beauty, recipe: sent, facts: facts, references: roles, products: products,
                                                     engine: engine, seed: seed, library: nil, requestKey: key)
                    }
                } catch {
                    if Self.isStop(error) { throw error }
                    // Закреплённый движок отверг запрос или временно недоступен — повторить ту же попытку движками
                    // сервера по порядку (с подстраховкой). Отказ насовсем (движка нет на сервере) снимает закрепление дома.
                    if let rejected = error as? RenderEngineRejected, engine != nil, !engineRetried {
                        if !rejected.transient { job.unpin() }
                        useAuto = true
                        engineRetried = true
                        continue attempts
                    }
                    // Уже есть кадр — берём лучший из готовых; иначе ошибка к человеку.
                    if best != nil { break attempts }
                    throw error
                }
                made += 1
                if firstAnswer == nil { firstAnswer = Date() }
                if billed {
                    if let cost = rendered.chargedCredits { charged = (charged ?? 0) + max(0, cost) } else { chargeUnknown = true }
                }
                step(.checking)
                let ready: LockedVerifyPrep
                if let prep { ready = prep } else {
                    ready = await prepareCheck(sketch, view: request.recipe.view)
                    prep = ready
                }
                let verdict = await verify(rendered.image, sketch: sketch, prep: ready, checkOutside: checkOutside, view: request.recipe.view)
                let current = Attempt(image: rendered.image, engine: rendered.engine, verdict: verdict)
                // Движок дома закрепляется только по кадру, прошедшему строгую проверку: запасной движок, нарисовавший
                // после сбоя первого (часто тот, что сильнее всех перекраивает кадр), облик дома не задаёт.
                if verdict.strict {
                    job.pin(rendered.engine)
                    accepted = current
                    break attempts
                }
                // Закреплённый движок дважды не удержал геометрию этого кадра — последняя попытка идёт движками по порядку.
                if engine != nil {
                    pinnedMisses += 1
                    if pinnedMisses >= 2 { useAuto = true }
                }
                if best.map({ verdict.quality > $0.verdict.quality }) ?? true { best = current }
                fix = verdict.fix ?? RenderVerifier.fixText(verdict.score)
                guard attempt < maxAttempts, run.useRetry() else { break attempts }
                step(.fixing)
                attempt += 1
            }
        } catch {
            step(nil)
            perf(Self.isStop(error) ? .stopped : .failed, engine: nil)
            // Обрыв, «Остановить», отказ на перерисовке — кадр мог быть уже оплачен: ключ остаётся, повтор отдаст его бесплатно.
            // Негодный ответ сервер отдал бы и второй раз — следующий кадр с новым ключом.
            if case ClaudeError.badResponse = error { FrameKeys.shared.done(baseKey) }
            throw error
        }
        FrameKeys.shared.done(baseKey)

        let chosen = accepted ?? best.flatMap { $0.verdict.soft ? $0 : nil }
        guard let chosen else {
            // Ни одна попытка не удержала геометрию — точный 3D‑кадр, а не искажённый дом. За оплаченную попытку
            // сервер возвращает кредиты (один раз на кадр): спрашиваем, только если кадр рисовали и оплата включена.
            var refunded = 0
            if made > 0, let baseKey, BillingCenter.shared.me?.enabled == true,
               let refund = await RenderRefund.reject(requestKey: "\(baseKey):a1") {
                refunded = refund.refunded
                // Остаток из ответа — сразу на экран; сервер без него — перечитать баланс.
                if let balance = refund.balance { BillingCenter.shared.setBalance(balance) }
                else if refunded > 0 { Task { await BillingCenter.shared.refresh() } }
            }
            step(.done)
            perf(.best, engine: best?.engine)
            return LockedRenderResult(image: sketch.beauty, verified: false, fallback: true, score: best?.verdict.score,
                                      engine: nil, attempts: made, refundedCredits: refunded, chargedCredits: chargeUnknown ? nil : charged,
                                      seconds: Date().timeIntervalSince(started))
        }
        // Якорь манеры — только у кадров, что его посылают (`useAnchor`), и только дневной/закатный: вечерний кадр
        // передал бы сумерки дневным кадрам дома. Хранится сжатым (JPEG до 1536 px — столько и уходит образцом),
        // а не полным снимком: реестр задач живёт до выхода из приложения.
        let keepsAnchor = chosen.verdict.strict && request.useAnchor && request.recipe.light != .evening
            && job.anchor(request.recipe.view) == nil
        let finished = await finish(chosen.image, request: request, score: chosen.verdict.score, anchor: keepsAnchor)
        let image = finished.image
        if keepsAnchor, let anchor = finished.anchor { job.keepAnchor(anchor, for: request.recipe.view) }
        if let library = request.library {
            let title = request.libraryTitle ?? (library == .walks ? "Прогулка".tr : "Рендер".tr)
            let task = request.requestKey.flatMap(RenderJobKey.job(requestKey:))
            Task.detached(priority: .utility) {
                guard let file = MyFiles.add(image, to: library, title: title), let task else { return }
                // «Смотреть» на плашке готового — к этой картинке.
                await TaskCenter.shared.attach(ResultAddress(.file, id: MyFileKey.from(file)), job: task)
            }
        }
        step(.done)
        perf(chosen.verdict.strict ? .done : .best, engine: chosen.engine)
        return LockedRenderResult(image: image, verified: chosen.verdict.strict, fallback: false, score: chosen.verdict.score,
                                  engine: chosen.engine, attempts: made, chargedCredits: chargeUnknown ? nil : charged,
                                  seconds: Date().timeIntervalSince(started))
    }

    /// С каким ключом кадр уходит на самом деле: за него могли уже заплатить, а увидеть не успеть (FrameKeys). Отправить кадр можно
    /// по‑разному — сейчас или фоном, когда приложение свёрнуто, — а ключ у него один: с двумя его оплатили бы дважды.
    static func paidKey(_ request: LockedRenderRequest, store: AppStore) -> String? {
        request.requestKey.map { FrameKeys.shared.begin($0, mark: frameMark(request, engine: store.renderPrefer)) }
    }

    /// Какой это кадр: рецепт, факты сцены, товары и грубый отпечаток эскиза. Включили «Максимум качества» или сменили размер —
    /// уже другой: по прежнему ключу сервер отдал бы прежнюю картинку.
    private static func frameMark(_ request: LockedRenderRequest, engine: String?) -> String {
        let recipe = (try? JSONSerialization.data(withJSONObject: request.recipe.json, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? ""
        let pixels = RenderSketch.rgba(request.sketch.beauty, width: 12, height: 9) ?? []
        let goods = request.products.map { $0.title + " " + $0.english }
        let look = [recipe, request.recipe.aspect, request.recipe.resolution, engine ?? ""]
        return FrameKeyBook.mark(words: look + [request.facts, String(request.seedOffset)] + goods, pixels: pixels)
    }

    private static func isStop(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let stop = error as? RenderStop, stop == .cancelled { return true }
        if let url = error as? URLError, url.code == .cancelled { return true }
        return false
    }

    // MARK: Проверка

    private static func prepareCheck(_ sketch: SketchPasses, view: RenderView) async -> LockedVerifyPrep {
        let rawClasses = sketch.classes, beauty = sketch.beauty, exterior = view == .exterior
        return await Task.detached(priority: .userInitiated) {
            LockedVerifyPrep(classes: exterior ? rawClasses.map { RenderVerifier.exteriorClasses($0) } : rawClasses,
                       geometry: rawClasses == nil ? GeometryCheck.reference(beauty) : nil)
        }.value
    }

    /// Проверка кадра ИИ против эскиза (вне главного потока).
    /// Вид снаружи: фасад, крыша и двери дома проверяются как геометрия (блики, выдуманное), природа и небо — как мир снаружи.
    private static func verify(_ image: UIImage, sketch: SketchPasses, prep: LockedVerifyPrep, checkOutside: Bool, view: RenderView) async -> Verdict {
        let reference = sketch.reference, sketchGray = sketch.sketchGray, rawClasses = sketch.classes, classes = prep.classes
        let exterior = view == .exterior
        let w = reference.width, h = reference.height
        let failed = RenderScore(recall: 0, invented: 1, glare: 1, outsideMatch: nil, dx: 0, dy: 0, scale: 1, density: 0)
        // Пиксели кадра ИИ и вся проверка — вне главного потока.
        let measured = await Task.detached(priority: .userInitiated) { () -> RenderScore? in
            guard w > 0, h > 0, let pixels = RenderSketch.rgba(image, width: w * 2, height: h * 2) else { return nil }
            let candidate = RenderVerifier.luminance(rgba: pixels, width: w * 2, height: h * 2, longSide: max(w, h))
            return RenderVerifier.score(reference: reference, sketch: sketchGray, candidate: candidate, classes: classes,
                                        checkOutside: checkOutside, exterior: exterior)
        }.value
        guard let score = measured else {
            return Verdict(score: failed, strict: false, soft: false, quality: -100, fix: RenderVerifier.fixText(failed))
        }
        if rawClasses != nil {
            return Verdict(score: score, strict: RenderVerifier.passes(score, .strict), soft: RenderVerifier.passes(score, .soft),
                           quality: RenderVerifier.quality(score), fix: RenderVerifier.fixText(score))
        }
        // Эскиз из одной картинки (фото, скан): геометрию сверяет `GeometryCheck` по картам рёбер,
        // блики и сдвиг кадра — пределы `RenderVerifier`.
        let edges = prep.geometry
        let geometry = await Task.detached(priority: .userInitiated) { edges.map { GeometryCheck.score($0, candidate: image) } ?? 0 }.value
        func within(_ limits: RenderVerifier.Limits, _ threshold: Double) -> Bool {
            geometry >= threshold && score.glare <= limits.glare && abs(score.dx) <= limits.shift && abs(score.dy) <= limits.shift
                && abs(score.scale - 1) <= limits.scale + 1e-9
        }
        var forFix = score
        forFix.recall = geometry >= GeometryCheck.threshold ? 1 : 0
        forFix.invented = 0
        forFix.outsideMatch = nil
        return Verdict(score: score, strict: within(.strict, GeometryCheck.threshold), soft: within(.soft, GeometryCheck.softThreshold),
                       quality: geometry - 20 * score.glare, fix: RenderVerifier.fixText(forFix))
    }

    // MARK: Итог

    /// Наибольшая сторона якоря манеры: образцы уходят на сервер не больше 1536 px (`ServerAIClient.recipeImages`).
    nonisolated static let anchorMaxSide: CGFloat = 1536

    /// Совместить кадр ИИ с эскизом и вернуть вид за окном из эскиза. `anchor` — ещё и сжатая копия кадра для якоря
    /// манеры (JPEG до `anchorMaxSide`, раскрывается по требованию: около 1 МБ вместо 12–17 МБ полного снимка).
    private static func finish(_ image: UIImage, request: LockedRenderRequest, score: RenderScore,
                               anchor: Bool = false) async -> (image: UIImage, anchor: UIImage?) {
        let sketch = request.sketch
        let size = CGSize(width: sketch.beauty.size.width * sketch.beauty.scale, height: sketch.beauty.size.height * sketch.beauty.scale)
        let dx = score.dx, dy = score.dy, scale = score.scale
        let compose = request.composeOutside ? sketch.outsideMask : nil
        let beauty = sketch.beauty
        let maxSide = anchorMaxSide
        return await Task.detached(priority: .userInitiated) { () -> (image: UIImage, anchor: UIImage?) in
            var result = RenderSketch.register(image, to: size, dx: dx, dy: dy, scale: scale)
            if let compose { result = RenderSketch.composite(base: result, over: beauty, mask: compose, matchGain: true) }
            let kept = anchor ? ServerAIClient.jpeg(result, maxSide: maxSide, quality: 0.9).flatMap { UIImage(data: $0) } : nil
            return (result, kept)
        }.value
    }
}

extension FrameKeys {
    /// «Правка рендера» идёт мимо `GeometryLockedRender`: ту же правку той же картинки (`picture` — до отметки, `place` — доли
    /// ширины и высоты), за которую уже могли заплатить, просим прежним ключом. Дошла или ответ негодный — `done(ключ)`.
    func beginEdit(_ key: String, of picture: UIImage, text: String, at place: CGPoint, goods: [String] = [], engine: String?) -> String {
        let pixels = RenderSketch.rgba(picture, width: 12, height: 9) ?? []
        return begin(key, mark: FrameKeyBook.edit(text: text, at: place, goods: goods, engine: engine, pixels: pixels))
    }
}
