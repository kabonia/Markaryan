import Foundation

// MARK: - Долгие рендеры ИИ (кадры прогулки, ракурсы дома, панорамы «Живой рендер 360°»): сроки, повторы, ход по этапам.
//
// Почему это отдельно: раньше кадр мог ждать бесконечно — запрос в пути терялся, пока приложение было свёрнуто,
// повторы складывали по 5 минут ожидания, а ход задачи двигался только когда готова целая комната («63 %» часами).
// Теперь у каждого кадра — общий срок активного времени (в фоне не считается), понятная ошибка «Повторить»
// и ход по этапам: что сейчас делается и сколько идёт. Чистая логика без UIKit — проверяется на Linux (Tests/Render).

enum RenderPolicy {
    /// Общий срок одного кадра или панорамы на iPhone — активного времени (пока приложение свёрнуто, не считается).
    /// 10 минут: панорама 4K по мобильной сети — это отправка эскиза, до 4 минут на сервере и загрузка 4K обратно,
    /// а повтор после обрыва ждёт тот же рендер по ключу задачи. При 5 минутах один повтор уже не помещался — рендер обрывался.
    static let jobLimit: TimeInterval = 600
    /// Дорисовка пола под мебелью — необязательная: без неё пол берётся из 3D, ждать её долго незачем.
    static let floorLimit: TimeInterval = 180
    /// Ожидание ответа сервера на один запрос: дольше срока сервера (240 с) с запасом на отправку и загрузку по мобильной сети.
    static let requestTimeout: TimeInterval = 330
    /// Столько секунд в фоне — и запрос в пути считаем потерянным: вернулись в приложение — сразу повтор
    /// (сервер отдаёт готовый кадр по ключу задачи бесплатно или ждёт тот же рендер).
    static let resumeAfterBackground: TimeInterval = 20
    /// Попыток при обрыве связи (возврат из фона попыткой не считается — он ограничен общим сроком).
    static let attempts = 3
    /// Общий срок одного кадра со всеми перерисовками после проверки геометрии (`GeometryLockedRender`): без него
    /// кадр мог идти до трёх попыток по 10 минут — полчаса на кадр, час на несколько кадров без единого результата.
    static let frameLimit: TimeInterval = 900
    /// Меньше этого остатка срока кадра — перерисовку «точнее» не начинаем: отдаём лучший готовый кадр.
    static let minFixWindow: TimeInterval = 150

    /// Срок следующей попытки кадра; nil — новую попытку не начинать (готовый кадр уже есть, а времени мало).
    /// `spent` — сколько кадр уже идёт, `hasResult` — есть ли нарисованный кадр, который можно отдать.
    static func attemptLimit(spent: TimeInterval, hasResult: Bool, frameLimit: TimeInterval = frameLimit) -> TimeInterval? {
        let left = frameLimit - max(0, spent)
        if hasResult, left < minFixWindow { return nil }
        return min(jobLimit, max(left, minFixWindow))
    }

    /// Чем кончилась попытка.
    enum Failure: Equatable {
        /// Обрыв связи, сеть пропала, запрос не дошёл.
        case transport
        /// Приложение долго было свёрнуто — запрос в пути, скорее всего, потерян.
        case lostInBackground
        /// Сервер ответил ошибкой (он сам уже перебрал движки) — повтор не поможет, нужен человек.
        case server
        /// Остановили вручную.
        case cancelled
        /// Вышел общий срок.
        case timedOut
    }

    enum Decision: Equatable {
        case retry(after: TimeInterval)
        case giveUp
    }

    /// Пауза перед повтором после обрыва: 1,5 с, 4 с, 8 с…
    static func backoff(_ attempt: Int) -> TimeInterval { min(8, 1.5 * pow(2.5, Double(max(0, attempt)))) }

    /// Повторять ли: `attempt` — номер неудачной попытки с нуля (возвраты из фона не в счёт), `active` — сколько активного
    /// времени уже ушло, `limit` — общий срок.
    static func decide(_ failure: Failure, attempt: Int, attempts: Int = attempts, active: TimeInterval, limit: TimeInterval = jobLimit) -> Decision {
        switch failure {
        case .cancelled, .timedOut, .server: return .giveUp
        case .lostInBackground: return active < limit ? .retry(after: 0) : .giveUp
        case .transport:
            let pause = backoff(attempt)
            return attempt + 1 < attempts && active + pause < limit ? .retry(after: pause) : .giveUp
        }
    }
}

// MARK: - Часы задачи: считают только активное время и замечают возврат из фона

struct RenderClock {
    enum Event: Equatable { case running, expired, resumed }

    let limit: TimeInterval
    var resumeAfter: TimeInterval = RenderPolicy.resumeAfterBackground
    /// Шаг часов дольше этого — iOS приостанавливала приложение: это время фона, не работы.
    var suspendGap: TimeInterval = 3
    private(set) var active: TimeInterval = 0
    private(set) var pause: TimeInterval = 0

    init(limit: TimeInterval, resumeAfter: TimeInterval = RenderPolicy.resumeAfterBackground) {
        self.limit = limit
        self.resumeAfter = resumeAfter
    }

    var remaining: TimeInterval { max(0, limit - active) }

    /// Прошло `dt` секунд по часам; `appActive` — приложение на экране сейчас.
    mutating func tick(_ dt: TimeInterval, appActive: Bool) -> Event {
        let step = max(0, dt)
        guard appActive else { pause += step; return .running }
        var paused = pause
        var worked = step
        if step > suspendGap { paused += step - 1; worked = 1 }
        pause = 0
        active += worked
        if active >= limit { return .expired }
        return paused >= resumeAfter ? .resumed : .running
    }
}

// MARK: - Ключ задачи: связывает запросы ИИ с плашкой задачи (ход, «Остановить»)

/// Запросы рендера несут ключ задачи («live360:<ключ>:<точка>:pano», «walk:<ключ>:<кадр>», «house:<ключ>:<ракурс>»),
/// плашка задачи — номер «<вид>-<ключ>» («live360-…», «street360-…», «house360-…», «walk-…», «housephotos-…», «render-…»,
/// «design-…» — дизайн‑презентация: её кадры тоже идут через общий конвейер рендера с ключом задачи).
/// По общему <ключу> этап кадра попадает на нужную плашку, а «Остановить» на плашке останавливает его запросы.
enum RenderJobKey {
    /// Задачи, все запросы которых несут ключ задачи, — их можно остановить с плашки.
    static let stoppableKinds: Set<String> = ["live360", "street360", "house360", "walk", "housephotos", "render", "design"]

    static func job(requestKey: String) -> String? {
        let parts = requestKey.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count >= 3, !parts[1].isEmpty else { return nil }
        return String(parts[1])
    }

    /// Кадр или точка внутри задачи — третья часть ключа целиком («3», «3-9F2A1C» с меткой запуска, «2» у «…:2:pano»).
    static func item(requestKey: String) -> String? {
        let parts = requestKey.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count >= 3, !parts[2].isEmpty else { return nil }
        return String(parts[2])
    }

    /// Номер кадра в части ключа: ведущие цифры («3», «3-9F2A1C» → 3; «front» → nil).
    static func index(item: String) -> Int? {
        let digits = item.prefix { $0.isASCII && $0.isNumber }
        guard !digits.isEmpty, digits.count == item.count || item[digits.endIndex] == "-" else { return nil }
        return Int(digits)
    }

    /// Метка запуска «-XXXXXX» к части кадра в ключе: каждая постройка, перестройка и «Перерисовать», начатые
    /// человеком, получают свежий ключ — кэш сервера (3 ч) не вернёт прежний кадр. Повторы внутри запуска
    /// (суффиксы «:aN») ключ не меняют.
    static func nonce() -> String { "-" + String(UUID().uuidString.prefix(6)) }

    static func kind(taskID: String) -> String? {
        guard let dash = taskID.firstIndex(of: "-") else { return nil }
        return String(taskID[..<dash])
    }

    static func job(taskID: String) -> String? {
        guard let dash = taskID.firstIndex(of: "-") else { return nil }
        let rest = taskID[taskID.index(after: dash)...]
        return rest.isEmpty ? nil : String(rest)
    }

    static func matches(taskID: String, job: String) -> Bool { self.job(taskID: taskID) == job }

    static func stoppable(taskID: String) -> Bool { kind(taskID: taskID).map(stoppableKinds.contains) ?? false }
}

// MARK: - Этапы одного кадра и общий ход задачи

enum RenderStep: Int, Equatable {
    case snapshot, drawing, waiting, retrying, floor, saving, done
    /// Конвейер рендера с проверкой геометрии (`GeometryLockedRender`): проверка кадра, перерисовка точнее,
    /// склейка граней 360°. Добавлены после `.done`, чтобы прежние номера этапов не менялись.
    case checking, fixing, stitching

    /// Доля кадра, сделанная к началу этапа.
    var fraction: Double {
        switch self {
        case .snapshot: return 0.05
        case .drawing, .waiting, .retrying: return 0.15
        case .floor: return 0.8
        case .saving: return 0.95
        case .done: return 1
        case .checking: return 0.7
        case .fixing: return 0.3
        case .stitching: return 0.88
        }
    }

    /// Что делается (русский текст; на экране — через перевод).
    var title: String {
        switch self {
        case .snapshot: return "Снимаем 3D в 360°"
        case .drawing: return "ИИ рисует фотореализм"
        case .waiting: return "Ждём возвращения в приложение"
        case .retrying: return "Связь прервалась — продолжаем"
        case .floor: return "Дорисовываем пол"
        case .saving: return "Сохраняем"
        case .done: return "Готово"
        case .checking: return "Проверяем геометрию"
        case .fixing: return "Перерисовываем точнее"
        case .stitching: return "Склеиваем 360°"
        }
    }
}

/// Ход задачи из нескольких кадров: готовые (их считает экран задачи) + этапы кадров, которые рисуются сейчас.
struct RenderBatch {
    struct Entry: Equatable {
        var step: RenderStep
        var fraction: Double
        var title: String
        var order: Int
    }

    /// Сколько всего кадров (nil — неизвестно: тогда ход меняет только экран задачи, этапы — только текст).
    var total: Int?
    /// Доля готового по экрану задачи (готовые / все).
    private(set) var base: Double = 0
    private(set) var items: [String: Entry] = [:]
    private var counter = 0

    init(total: Int?) { self.total = total.flatMap { $0 > 0 ? $0 : nil } }

    /// Этап кадра `item`; nil — кадр больше не рисуется (ошибка, отмена). Доля кадра не уменьшается при повторе.
    mutating func set(_ item: String, title: String, step: RenderStep?) {
        guard let step else { items[item] = nil; return }
        counter += 1
        let fraction = max(items[item]?.fraction ?? 0, step.fraction)
        items[item] = Entry(step: step, fraction: fraction, title: title, order: counter)
    }

    /// Экран задачи прислал новый ход (готовый кадр учтён у него) — готовые кадры из этапов убираем.
    mutating func caller(progress: Double) {
        base = min(1, max(0, progress))
        items = items.filter { $0.value.step != .done }
    }

    var fraction: Double {
        guard let total, base < 1 else { return base }
        let extra = items.values.reduce(0) { $0 + $1.fraction } / Double(total)
        return min(0.99, base + extra)
    }

    /// Кадры в работе (не готовые).
    var active: [Entry] { items.values.filter { $0.step != .done }.sorted { $0.order < $1.order } }

    /// Самый свежий этап — его и показываем.
    var latest: Entry? { active.last }
}

// MARK: - Скорость рендеров: быстрый движок, параллельность по памяти, размер кадра, меньше перерисовок
//
// Замер движков 14.12 (OpenRouter, кадр 2K с 2 образцами): Nano Banana 3 — 12,5 с, GPT Image 2.6 — 17 с,
// Nano Banana Pro — 31 с, FLUX 3 — 61 с, Seedream 5.0 Pro — 95 с. Сервер по умолчанию ставил первым Nano Banana Pro (31 с);
// теперь приложение просит первым самый быстрый движок из тех, что сервер предлагает (`prefer`), а медленные —
// только по выбору «Максимум качества». Чистая логика — проверяется на Linux (Tests/Render).

enum RenderSpeed {
    /// Быстрые движки по скорости: Nano Banana 3 (12,5 с, $0,064 за 2K — дешевле Pro), затем GPT Image 2.6 (17 с).
    static let fastEngines = ["openrouter:google/gemini-nano-banana-3", "openrouter:openai/gpt-image-2.6-sunburst"]
    /// «Максимум качества»: Nano Banana Pro (31 с), затем GPT Image 2.6.
    static let qualityEngines = ["openrouter:google/gemini-3-pro-image", "openrouter:openai/gpt-image-2.6-sunburst"]
    /// Где хранится выбор «Максимум качества» (по умолчанию выключен — быстрый движок).
    static let maxQualityKey = "renderMaxQuality"

    static var maxQuality: Bool { UserDefaults.standard.bool(forKey: maxQualityKey) }

    /// Движок, который сервер поставит первым (`prefer`; остальные — запасные по порядку сервера).
    /// `offered` — движки сервера (imageEngines + renderModels); пусто (список ещё не пришёл) — первый из быстрых:
    /// незнакомый `prefer` сервер просто пропускает.
    static func preferred(maxQuality: Bool, offered: [String]) -> String? {
        let wanted = maxQuality ? qualityEngines : fastEngines
        guard !offered.isEmpty else { return wanted.first }
        let set = Set(offered)
        return wanted.first(where: set.contains)
    }

    /// Закреплённый за домом движок: медленный движок (закреплён в прошлых запусках) без «Максимума качества»
    /// не держим — кадр идёт быстрым движком (`prefer`). nil — движки сервера по порядку.
    static func pinned(_ engine: String?, maxQuality: Bool) -> String? {
        guard let engine, !engine.isEmpty else { return nil }
        if maxQuality || fastEngines.contains(engine) { return engine }
        return isSlow(engine) ? nil : engine
    }

    /// Медленнее 25 с на кадр по замеру 14.12.
    static func isSlow(_ engine: String) -> Bool {
        let id = engine.lowercased()
        return ["gemini-3-pro-image", "flux-3-image", "seedream"].contains { id.contains($0) }
    }

    /// Разрешение граней 360°: вид из окна виден только через стекло — 1K не отличим и рисуется быстрее и дешевле;
    /// комнаты и улица смотрятся во весь экран (грань 1536 px на 90°) — 2K.
    static func faceResolution(_ feature: RenderFeature) -> String { feature == .windowPlate ? "1K" : "2K" }

    /// Память на одну точку 360° в работе: 6 эскизов граней 2K (картинка, линии, классы, серый) и ответы ИИ.
    static let pointMemory: UInt64 = 450 << 20
    /// Память на один кадр кино‑прогулки в работе (эскиз 2048×1152 и ответ ИИ).
    static let walkFrameMemory: UInt64 = 90 << 20
    /// Запас памяти, который рендер не трогает (SceneKit, интерфейс).
    static let memoryReserve: UInt64 = 600 << 20

    /// Сколько точек 360° (комнаты, улица) рисовать одновременно: 2–3 по свободной памяти, не меньше одной.
    /// `availableMemory` — `os_proc_available_memory()`; 0 — неизвестно (тогда по одной).
    static func pointsInFlight(availableMemory: UInt64) -> Int {
        guard availableMemory > memoryReserve else { return 1 }
        return max(1, min(3, Int((availableMemory - memoryReserve) / pointMemory)))
    }

    /// Сколько кадров кино‑прогулки рисовать одновременно: 6–8 по свободной памяти; мало памяти — 4, как раньше.
    static func walkInFlight(availableMemory: UInt64) -> Int {
        guard availableMemory > memoryReserve else { return 4 }
        let fit = Int((availableMemory - memoryReserve) / walkFrameMemory)
        return fit < 6 ? 4 : min(8, fit)
    }

    /// Почти строгая проверка: отличие от строгой мелкое (пара пикселей сдвига, чуть меньше совпавших рёбер) —
    /// кадр принимается без полной перерисовки (она стоила бы ещё 15–30 с и кредиты из запаса запуска).
    static let near = RenderVerifier.Limits(recall: 0.74, invented: 0.025, glare: 0.006, shift: 5, scale: 0.03, outside: 0.40)

    /// Перерисовывать ли кадр после проверки: нет, если он прошёл строгую или почти строгую проверку.
    static func needsRedraw(_ score: RenderScore) -> Bool {
        !RenderVerifier.passes(score, .strict) && !RenderVerifier.passes(score, near)
    }
}
