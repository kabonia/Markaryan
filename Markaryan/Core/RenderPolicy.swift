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
        /// Сервер просит подождать (429: слишком много запросов в минуту или движки заняты) — пауза и повтор тем же ключом.
        case busy
    }

    enum Decision: Equatable {
        case retry(after: TimeInterval)
        case giveUp
    }

    /// Пауза перед повтором после обрыва: 1,5 с, 4 с, 8 с…
    static func backoff(_ attempt: Int) -> TimeInterval { min(8, 1.5 * pow(2.5, Double(max(0, attempt)))) }

    /// Пауза перед повтором, когда сервер занят (429): окно счёта запросов на сервере — минута, треть её хватает,
    /// чтобы освободилось место (`RenderPacer` и так держит темп ниже предела сервера).
    static let busyPause: TimeInterval = 20
    /// Повторов «сервер занят» на попытку кадра: не больше ~2 минут ожидания. Без предела быстрый ответ 429 почти не
    /// двигал часы кадра (сторож считает раз в секунду, паузы не считались) — грань повторяла запрос часами
    /// и висела на «ИИ рисует фотореализм» с 0 %.
    static let busyAttempts = 6

    /// Повторять ли: `attempt` — номер неудачной попытки с нуля (возвраты из фона не в счёт), `active` — сколько активного
    /// времени уже ушло, `limit` — общий срок.
    static func decide(_ failure: Failure, attempt: Int, attempts: Int = attempts, active: TimeInterval, limit: TimeInterval = jobLimit) -> Decision {
        switch failure {
        case .cancelled, .timedOut, .server: return .giveUp
        case .lostInBackground: return active < limit ? .retry(after: 0) : .giveUp
        // Попытку не тратит (кадр не рисовался), ограничен общим сроком кадра.
        case .busy: return attempt + 1 < busyAttempts && active + busyPause < limit ? .retry(after: busyPause) : .giveUp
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

    /// Пауза перед повтором (приложение на экране) — тоже время кадра: иначе повторы без конца не упирались бы в срок.
    mutating func spend(_ seconds: TimeInterval) { active += max(0, seconds) }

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

// MARK: - Скорость рендеров: быстрый движок, параллельность по памяти и темпу сервера, меньше перерисовок
//
// Замер движков 14.12 (OpenRouter, кадр 2K с 2 образцами): Nano Banana 3 — 12,5 с, GPT Image 2.6 — 17 с,
// Nano Banana Pro — 31 с, FLUX 3 — 61 с, Seedream 5.0 Pro — 95 с. Качество: в Design Arena (каталог OpenRouter, 15.12)
// Nano Banana 3 — первое место в правке картинок (Elo 1371), Nano Banana Pro — шестое (1277); в генерации — 1370 против 1286.
// Поэтому первым — Nano Banana 3: быстрее и не хуже. GPT Image в «быстрые» не входит: через OpenRouter у него нет выбора
// разрешения (грань 360° могла прийти меньше 2K), и он чаще перекраивает кадр. Nano Banana Pro — по выбору
// «Максимум качества». Чистая логика — проверяется на Linux (Tests/Render).

enum RenderSpeed {
    /// Быстрые движки: Nano Banana 3 (12,5 с, $0,064 за 2K — вдвое дешевле Pro).
    static let fastEngines = ["openrouter:google/gemini-nano-banana-3"]
    /// «Максимум качества»: Nano Banana Pro (31 с).
    static let qualityEngines = ["openrouter:google/gemini-3-pro-image"]
    /// Где хранится выбор «Максимум качества» (по умолчанию выключен — быстрый движок).
    static let maxQualityKey = "renderMaxQuality"

    static var maxQuality: Bool { UserDefaults.standard.bool(forKey: maxQualityKey) }

    /// Движок, который сервер поставит первым (`prefer`; остальные — запасные по порядку сервера).
    /// `offered` — движки сервера (imageEngines + renderModels); пусто (список ещё не пришёл) — первый из нужных:
    /// незнакомый `prefer` сервер просто пропускает. nil — сервер не предлагает ни одного: его порядок.
    static func preferred(maxQuality: Bool, offered: [String]) -> String? {
        let wanted = maxQuality ? qualityEngines : fastEngines
        guard !offered.isEmpty else { return wanted.first }
        let set = Set(offered)
        return wanted.first(where: set.contains)
    }

    /// Сервер предлагает и быстрый, и качественный движок — переключатель «Максимум качества» что‑то меняет.
    static func hasChoice(offered: [String]) -> Bool {
        let set = Set(offered)
        return fastEngines.contains(where: set.contains) && qualityEngines.contains(where: set.contains)
    }

    /// Кадр пойдёт быстрым движком: он есть на сервере и «Максимум качества» выключен.
    static func fast(maxQuality: Bool, offered: [String]) -> Bool {
        !maxQuality && Set(offered).contains(where: fastEngines.contains)
    }

    /// Закреплённый за домом движок (`RenderJobState.engine`) против выбора человека сейчас (`prefer`):
    /// без «Максимума качества» медленный движок не держим, с ним — не держим быстрый; иначе облик дома важнее.
    /// nil — кадр идёт движками сервера по порядку с `prefer` первым.
    static func pinned(_ engine: String?, maxQuality: Bool, prefer: String?) -> String? {
        guard let engine, !engine.isEmpty else { return nil }
        guard let prefer, prefer != engine else { return engine }
        if maxQuality { return fastEngines.contains(engine) ? nil : engine }
        return isSlow(engine) ? nil : engine
    }

    /// Медленнее 25 с на кадр по замеру 14.12.
    static func isSlow(_ engine: String) -> Bool {
        let id = engine.lowercased()
        return ["gemini-3-pro-image", "flux-3-image", "seedream"].contains { id.contains($0) }
    }

    // MARK: Параллельность по памяти

    /// Память на одну точку 360° в работе: 6 эскизов граней 2K (кадр, линии, маска окна, глубина) и ответы ИИ.
    static let pointMemory: UInt64 = 450 << 20
    /// Память на один кадр кино‑прогулки в работе (эскиз 2048×1152 и ответ ИИ).
    static let walkFrameMemory: UInt64 = 90 << 20
    /// Запас памяти, который рендер не трогает (SceneKit, интерфейс).
    static let memoryReserve: UInt64 = 600 << 20
    static let maxPoints = 3
    static let maxWalkFrames = 8

    /// Сколько точек 360° (комнаты, улица, дом) рисовать одновременно: 2–3 по свободной памяти, не меньше одной.
    /// `availableMemory` — `os_proc_available_memory()`; 0 — неизвестно (тогда по одной).
    static func pointsInFlight(availableMemory: UInt64) -> Int {
        guard availableMemory > memoryReserve else { return 1 }
        return max(1, min(maxPoints, Int((availableMemory - memoryReserve) / pointMemory)))
    }

    /// Сколько кадров кино‑прогулки рисовать одновременно: 6–8 по свободной памяти; мало памяти — 4, как раньше.
    static func walkInFlight(availableMemory: UInt64) -> Int {
        guard availableMemory > memoryReserve else { return 4 }
        let fit = Int((availableMemory - memoryReserve) / walkFrameMemory)
        return fit < 6 ? 4 : min(maxWalkFrames, fit)
    }

    /// Начинать ли ещё одну точку или кадр сейчас: первый — всегда; дальше — пока не больше `lanes` в работе и свободной
    /// памяти хватает ещё на один (`perItem`) сверх запаса. Память меряется перед каждым запуском: другие задачи
    /// приложения могли её занять.
    static func canStart(running: Int, lanes: Int, availableMemory: UInt64, perItem: UInt64) -> Bool {
        if running <= 0 { return true }
        guard running < lanes else { return false }
        return availableMemory >= memoryReserve + perItem
    }

    /// Разгон: пока у дома нет «образца манеры» (якоря — первый строго проверенный кадр), первая точка или кадр идут
    /// одни — иначе первая волна (до 18 граней или 8 кадров) рисуется без образца и выходит в разной манере.
    /// Образец уже есть или первый готов — все `lanes`.
    static func lanes(_ lanes: Int, anchored: Bool, finished: Int) -> Int {
        anchored || finished > 0 ? max(1, lanes) : 1
    }

    // MARK: Темп запросов: не упираться в предел сервера «запросов в минуту с установки»

    /// Предел сервера в минуту с одной установки (`LIMIT_PER_MINUTE` 20 без оплаты, `LIMIT_PER_MINUTE_PAID` 60 с оплатой),
    /// если сервер его не прислал (`/v1/ai/capabilities` → `rate`).
    static func serverPerMinute(billed: Bool, reported: Int?) -> Int {
        if let reported, reported > 0 { return reported }
        return billed ? 60 : 20
    }

    /// Сколько кадров рендера начинать в минуту: предел сервера с запасом ~15 % (помощник, чат и другие запросы
    /// установки идут в тот же счёт). Без него 3 точки 360° (18 граней) и 8 кадров прогулки упирались бы в 429,
    /// а 429 раньше превращал грань в точный 3D.
    static func pace(serverPerMinute: Int) -> Int { max(1, serverPerMinute - max(2, serverPerMinute * 15 / 100)) }

    /// Сколько ждать до старта запроса: `starts` — моменты стартов (секунды), `now` — сейчас, `limit` — запросов в минуту.
    /// 0 — можно сразу.
    static func pacerWait(starts: [TimeInterval], now: TimeInterval, limit: Int) -> TimeInterval {
        let recent = starts.filter { now - $0 < 60 }.sorted()
        guard recent.count >= max(1, limit) else { return 0 }
        // Место освободится, когда из окна выйдет самый ранний из тех, что сверх предела.
        let oldest = recent[recent.count - max(1, limit)]
        return max(0, 60 - (now - oldest)) + 0.05
    }

    // MARK: Сколько ждать (оценки на экране и плашке задачи)

    /// Рендер HD с проверкой геометрии: быстрым движком ≈ 20 с, медленным ≈ 45 с.
    static func hdSeconds(fast: Bool) -> TimeInterval { fast ? 20 : 45 }

    /// Точка 360° (6 граней параллельно, проверка, перерисовка части граней, склейка): быстрым движком ≈ 45 с,
    /// медленным ≈ 96 с (прежняя оценка «1,6 мин на точку»).
    static func pointSeconds(fast: Bool) -> TimeInterval { fast ? 45 : 96 }

    /// Точки 360°: первая — одна (разгон), остальные — по `lanes`, но не быстрее темпа сервера
    /// (`pace` запросов в минуту, ≈ 8 запросов на точку: 6 граней и перерисовки).
    static func seconds360(points: Int, fast: Bool, lanes: Int, pace: Int) -> TimeInterval {
        guard points > 0 else { return 0 }
        let point = pointSeconds(fast: fast)
        let byLanes = point + Double(points - 1) * point / Double(max(1, lanes))
        let byPace = Double(points) * 8 * 60 / Double(max(1, pace))
        return max(byLanes, byPace)
    }

    /// Кадры кино‑прогулки: первый — один (разгон), остальные — волнами по `lanes` (кадр быстрым движком ≈ 30 с,
    /// медленным ≈ 75 с), не быстрее темпа сервера (≈ 1,3 запроса на кадр), плюс минута на сборку видео.
    static func walkSeconds(frames: Int, fast: Bool, lanes: Int, pace: Int) -> TimeInterval {
        guard frames > 0 else { return 0 }
        let frame: TimeInterval = fast ? 30 : 75
        let lanes = max(1, lanes)
        let waves = (frames - 1 + lanes - 1) / lanes
        let byLanes = frame + Double(waves) * frame
        let byPace = Double(frames) * 1.3 * 60 / Double(max(1, pace))
        return max(byLanes, byPace) + 60
    }

    /// Минуты для текста «займёт около N мин»: вверх, не меньше двух.
    static func minutes(_ seconds: TimeInterval) -> Int { max(2, Int((seconds / 60).rounded(.up))) }

    // MARK: Меньше перерисовок

    /// Почти строгая проверка: отличие от строгой мелкое — на месте чуть меньше рёбер (75 % вместо 78 %) или кадр
    /// сдвинут на 5 точек проверки вместо 4 (сдвиг и так снимает совмещение `RenderSketch.register`). Блики,
    /// выдуманные предметы и вид за окном — как в строгой: это видно на кадре. Такой кадр принимается без полной
    /// перерисовки (она стоила бы ещё 15–30 с и кредиты из запаса запуска).
    static let near = RenderVerifier.Limits(recall: 0.75, invented: 0.02, glare: 0.004, shift: 5, scale: 0.03, outside: 0.45)
    /// То же для эскиза из одной картинки (фото, скан): доля от строгого порога `GeometryCheck`.
    static let nearGeometryShare = 0.95

    /// Перерисовывать ли кадр после проверки: нет, если он прошёл строгую или почти строгую проверку.
    static func needsRedraw(_ score: RenderScore) -> Bool {
        !RenderVerifier.passes(score, .strict) && !RenderVerifier.passes(score, near)
    }
}
