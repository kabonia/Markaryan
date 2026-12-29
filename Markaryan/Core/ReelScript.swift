import Foundation

// MARK: - «Видео для клиента»: сценарий ролика 9:16 (Reels, Shorts) или 16:9 (YouTube)
// Титр → 3–8 кадров с медленным наездом или панорамой (Ken Burns) → смета → «Смета и дизайн — СтройПлан 3D».
// Текст озвучки, субтитры по две строки с таймингом по темпу речи, длина ролика 15–45 с.
// Только Foundation: сценарий собирается и проверяется тестами на Linux (Tests/Reel). Рисует и озвучивает ReelComposer.

/// Формат ролика.
enum ReelFormat: String, Codable, CaseIterable, Hashable {
    /// Reels, Shorts, TikTok: 1080 × 1920.
    case vertical
    /// YouTube и презентация на экране: 1920 × 1080.
    case horizontal
    /// Лента и объявления: 1080 × 1080.
    case square

    /// Русский ключ — на кнопке и в имени файла.
    var title: String {
        switch self {
        case .vertical: return "Сторис"
        case .square: return "Пост"
        case .horizontal: return "Телевизор"
        }
    }

    var width: Int { self == .horizontal ? 1920 : 1080 }
    var height: Int { self == .vertical ? 1920 : 1080 }
    /// Ширина / высота кадра.
    var aspect: Double { Double(width) / Double(height) }
    /// Сколько знаков помещается в строку субтитров.
    var captionLineLimit: Int { self == .horizontal ? 44 : 28 }
}

/// Язык озвучки и субтитров.
enum ReelLanguage: String, Codable, CaseIterable, Hashable {
    case ru, en, es, zh

    /// Голос синтезатора по умолчанию.
    var voiceCode: String {
        switch self { case .ru: "ru-RU"; case .en: "en-US"; case .es: "es-ES"; case .zh: "zh-CN" }
    }
    /// Темп обычного голоса iPhone: слов средней длины в секунду.
    var wordsPerSecond: Double { self == .ru ? 2.3 : 2.6 }
    /// Название приложения в ролике (как на экране «Домой» на этом языке).
    var brand: String {
        switch self { case .ru: "СтройПлан 3D"; case .en: "BuildPlan 3D"; case .es: "PlanObra 3D"; case .zh: "建筑规划 3D" }
    }
    /// Как язык называет себя сам.
    var title: String {
        switch self { case .ru: "Русский"; case .en: "English"; case .es: "Español"; case .zh: "中文" }
    }

    /// Язык приложения: ролик по умолчанию на нём.
    static func app(_ code: String) -> ReelLanguage {
        ReelLanguage(rawValue: String(code.prefix(2)).lowercased()) ?? .en
    }

    /// Один и тот же текст на языке ролика.
    func pick<T>(_ ru: T, _ en: T, _ es: T, _ zh: T) -> T {
        switch self { case .ru: ru; case .en: en; case .es: es; case .zh: zh }
    }
}

/// Что известно о проекте: из этого собирается текст ролика.
struct ReelFacts: Equatable {
    enum Kind: String, Codable { case house, apartment, room, project }

    /// Раздел сметы: «Кровля и фасад» — 6 400 000.
    struct Section: Equatable {
        var title: String
        var amount: Double
    }

    var name: String
    var kind: Kind = .project
    /// Площадь, м².
    var area: Double? = nil
    var rooms: Int? = nil
    var floors: Int? = nil
    var style: String? = nil
    var estimateTotal: Double? = nil
    var sections: [Section] = []
    /// Срок работ, недель.
    var durationWeeks: Int? = nil
    var currency = "₽"
    var company: String? = nil
    var phone: String? = nil
    var website: String? = nil

    /// Демо‑проект «Дом в соснах»: двухэтажная вилла, 19 комнат (площади — по плану дома), смета под ключ разделами.
    static func pineHouse(_ language: ReelLanguage) -> ReelFacts {
        let ru = language == .ru
        return ReelFacts(name: ru ? "Дом в соснах" : "House in the Pines", kind: .house, area: 432, rooms: 19, floors: 2,
                         style: ru ? "Современный" : "Modern", estimateTotal: 31_400_000,
                         sections: [Section(title: ru ? "Фундамент и коробка" : "Foundation and shell", amount: 11_200_000),
                                    Section(title: ru ? "Кровля и фасад" : "Roof and facade", amount: 6_400_000),
                                    Section(title: ru ? "Отделка" : "Finishing", amount: 5_300_000),
                                    Section(title: ru ? "Инженерные системы" : "Utilities", amount: 4_600_000),
                                    Section(title: ru ? "Окна и двери" : "Windows and doors", amount: 3_900_000)],
                         durationWeeks: 52)
    }

    var hasEstimate: Bool { (estimateTotal ?? 0) >= 1 }
    /// Контакты для финальной карточки: компания, телефон, сайт — то, что заполнено.
    var contactLines: [String] {
        [company, phone, website].compactMap { value -> String? in
            let clean = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? nil : clean
        }
    }
    var hasContacts: Bool { !contactLines.isEmpty }
}

/// Картинка ролика: рендер, фото объекта, кадр прогулки.
struct ReelStill: Equatable {
    enum Kind: String, Codable { case exterior, interior, photo, walk, plan }

    var id: String
    /// Подпись кадра: «Гостиная», «Фасад». Пусто — без подписи.
    var title: String = ""
    var kind: Kind = .interior
    /// Ширина / высота картинки.
    var aspect: Double = 4.0 / 3.0
    /// Главное на картинке, 0…1: узкий и квадратный кадр вырезают вокруг него.
    var focusX = 0.5
    var focusY = 0.5
    /// Что известно о комнате на картинке: рассказ говорит о ней, а не общими словами.
    var note: ReelRoomNote? = nil
}

/// Комната своими словами: площадь, пол, стены, что стоит. Названия уже на языке ролика.
struct ReelRoomNote: Equatable {
    var area: Double? = nil
    var floor = ""
    var walls = ""
    var things: [String] = []
}

/// Что включено в ролик.
struct ReelOptions: Equatable {
    var format: ReelFormat = .vertical
    var language: ReelLanguage = .ru
    var voiceOver = true
    var captions = true
    var showEstimate = true
    var showContacts = true
    /// Площадь в квадратных футах.
    var imperial = false
    /// Свои слова вместо готовых: ключ сцены (`ReelScene.key`) → текст. Пустая строка — сцена молчит.
    var words: [String: String] = [:]
}

// MARK: - Движение камеры по картинке (Ken Burns)

/// Центр взгляда (0…1 по ширине и высоте картинки) и увеличение (1 — картинка ровно заполняет кадр).
struct ReelFocus: Equatable {
    var x: Double
    var y: Double
    var zoom: Double
}

/// Прямоугольник внутри картинки в долях: x, y — левый верхний угол.
struct ReelRect: Equatable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double
}

/// Медленный наезд или панорама за время сцены.
struct ReelMove: Equatable {
    var from: ReelFocus
    var to: ReelFocus

    /// Видимая часть картинки на доле сцены `progress`: всегда в пропорциях кадра и внутри картинки.
    func crop(imageAspect: Double, frameAspect: Double, progress: Double) -> ReelRect {
        let p = min(max(progress, 0), 1)
        let zoom = max(1, from.zoom + (to.zoom - from.zoom) * p)
        let image = max(imageAspect, 0.01), frame = max(frameAspect, 0.01)
        let width = min(1, frame / image) / zoom
        let height = min(1, image / frame) / zoom
        let cx = min(max(from.x + (to.x - from.x) * p, width / 2), 1 - width / 2)
        let cy = min(max(from.y + (to.y - from.y) * p, height / 2), 1 - height / 2)
        return ReelRect(x: cx - width / 2, y: cy - height / 2, width: width, height: height)
    }

    /// То же движение, но главное ни на миг не уходит из кадра: центр взгляда не дальше от него, чем позволяет ширина окна.
    func keeping(x: Double, y: Double, imageAspect: Double, frameAspect: Double) -> ReelMove {
        func hold(_ f: ReelFocus) -> ReelFocus {
            let image = max(imageAspect, 0.01), frame = max(frameAspect, 0.01), zoom = max(1, f.zoom)
            let half = min(1, frame / image) / zoom / 2 * 0.62, tall = min(1, image / frame) / zoom / 2 * 0.62
            return ReelFocus(x: min(x + half, max(x - half, f.x)), y: min(y + tall, max(y - tall, f.y)), zoom: f.zoom)
        }
        return ReelMove(from: hold(from), to: hold(to))
    }

    static func pick(_ n: Int, still: ReelStill, frameAspect: Double) -> ReelMove {
        pick(n, imageAspect: still.aspect, frameAspect: frameAspect)
            .keeping(x: still.focusX, y: still.focusY, imageAspect: still.aspect, frameAspect: frameAspect)
    }

    /// Движение для n‑го кадра. Широкая картинка в узком кадре — панорама (видна вся комната), иначе — наезд или отъезд.
    static func pick(_ n: Int, imageAspect: Double, frameAspect: Double) -> ReelMove {
        let visible = min(1, frameAspect / max(imageAspect, 0.01))
        let step = ((n % 4) + 4) % 4
        if visible < 0.75 {
            let reach = (1 - visible) / 2 * 0.9
            let left = 0.5 - reach, right = 0.5 + reach
            switch step {
            case 0: return ReelMove(from: ReelFocus(x: left, y: 0.5, zoom: 1.04), to: ReelFocus(x: right, y: 0.5, zoom: 1.10))
            case 1: return ReelMove(from: ReelFocus(x: right, y: 0.5, zoom: 1.10), to: ReelFocus(x: left, y: 0.5, zoom: 1.04))
            case 2: return ReelMove(from: ReelFocus(x: 0.5 - reach * 0.6, y: 0.55, zoom: 1.0), to: ReelFocus(x: 0.5 + reach * 0.4, y: 0.45, zoom: 1.22))
            default: return ReelMove(from: ReelFocus(x: 0.5 + reach * 0.5, y: 0.45, zoom: 1.2), to: ReelFocus(x: 0.5 - reach * 0.5, y: 0.55, zoom: 1.02))
            }
        }
        switch step {
        case 0: return ReelMove(from: ReelFocus(x: 0.5, y: 0.52, zoom: 1.0), to: ReelFocus(x: 0.54, y: 0.46, zoom: 1.16))
        case 1: return ReelMove(from: ReelFocus(x: 0.46, y: 0.5, zoom: 1.18), to: ReelFocus(x: 0.52, y: 0.5, zoom: 1.03))
        case 2: return ReelMove(from: ReelFocus(x: 0.42, y: 0.55, zoom: 1.08), to: ReelFocus(x: 0.58, y: 0.5, zoom: 1.12))
        default: return ReelMove(from: ReelFocus(x: 0.56, y: 0.45, zoom: 1.04), to: ReelFocus(x: 0.48, y: 0.55, zoom: 1.17))
        }
    }
}

// MARK: - Сцены и субтитры

enum ReelSceneKind: String, Codable {
    case title, image, estimate, cta
    /// «Было и стало»: обе картинки одного места и шторка между ними.
    case compare
}

/// Строка карточки сметы: раздел, сумма и длина полосы (0…1 от самого большого раздела).
struct ReelRow: Equatable {
    var title: String
    var amount: String
    var share: Double
}

struct ReelScene: Equatable {
    /// Постоянный номер: по нему озвучка находит свою сцену после пересчёта времени.
    var id: Int
    var kind: ReelSceneKind
    /// Имя сцены, которое не меняется, когда меняют порядок кадров: к нему привязаны свои слова.
    var key = ""
    /// Вторая картинка сцены «было и стало».
    var other: Int? = nil
    /// Номер картинки в `ReelScript.stills` (фон титра, кадр, размытый фон сметы).
    var still: Int? = nil
    var move: ReelMove? = nil
    /// Надпись над заголовком капсом: «ПРОЕКТ ДОМА», «СМЕТА».
    var kicker = ""
    /// Главная надпись: название, подпись кадра, сумма сметы, «Смета и дизайн — СтройПлан 3D».
    var headline = ""
    /// Строка под главной: срок работ.
    var detail = ""
    /// Капсулы титра (площадь, комнаты, этажи, стиль) или строки контактов финальной карточки.
    var items: [String] = []
    /// Разделы сметы.
    var rows: [ReelRow] = []
    /// Текст озвучки.
    var narration = ""
    /// Длительность речи, с: оценка по темпу или измеренная после озвучки.
    var speech: Double = 0
    var start: Double = 0
    var duration: Double = 0

    var end: Double { start + duration }
    /// Речь начинается чуть позже начала сцены — после наплыва.
    static let speechLead = 0.35
    var speechStart: Double { start + Self.speechLead }
    var speechEnd: Double { speechStart + speech }
}

/// Субтитр: одна или две строки и время показа.
struct ReelCaption: Equatable {
    var lines: [String]
    var start: Double
    var end: Double
    /// `ReelScene.id` сцены, чью речь он показывает.
    var scene: Int
}

/// Видимая сцена в момент времени: номер, прозрачность наплыва и доля пройденной сцены.
struct ReelVisibleScene: Equatable {
    var index: Int
    var alpha: Double
    var progress: Double
}

/// Готовый сценарий ролика.
struct ReelScript: Equatable {
    var options: ReelOptions
    var facts: ReelFacts
    var stills: [ReelStill]
    var scenes: [ReelScene]
    var captions: [ReelCaption] = []
    /// Длина задана («10 секунд») — под речь не растягивается.
    var fixed = false

    /// Наплыв между сценами, с.
    static let fade = 0.5
    static let minDuration = 15.0
    static let maxDuration = 45.0

    var format: ReelFormat { options.format }
    var language: ReelLanguage { options.language }
    var duration: Double { scenes.last?.end ?? 0 }
    var imageScenes: Int { scenes.filter { $0.kind == .image }.count }

    /// Сцены, видимые в момент t (одна или две во время наплыва; вторая — поверх с прозрачностью).
    func visible(at t: Double) -> [ReelVisibleScene] {
        guard let last = scenes.last else { return [] }
        if t >= last.end { return [ReelVisibleScene(index: scenes.count - 1, alpha: 1, progress: 1)] }
        var out: [ReelVisibleScene] = []
        for (index, scene) in scenes.enumerated() where t >= scene.start && t < scene.end {
            let fadeIn = index == 0 ? 1 : ReelEase.smooth((t - scene.start) / Self.fade)
            out.append(ReelVisibleScene(index: index, alpha: fadeIn, progress: (t - scene.start) / max(scene.duration, 0.001)))
        }
        if out.isEmpty { out.append(ReelVisibleScene(index: 0, alpha: 1, progress: 0)) }
        return out
    }

    /// Субтитр в момент t и его прозрачность (мягкое появление и исчезание).
    func caption(at t: Double) -> (caption: ReelCaption, alpha: Double)? {
        guard let caption = captions.first(where: { t >= $0.start && t < $0.end }) else { return nil }
        let edge = 0.12
        let alpha = min(1, (t - caption.start) / edge, (caption.end - t) / edge)
        return (caption, max(0, alpha))
    }

    /// Тот же сценарий под настоящую длину речи (номер сцены → секунды): сцены и субтитры подстраиваются под голос.
    func retimed(speech measured: [Int: Double]) -> ReelScript {
        var copy = self
        for index in copy.scenes.indices {
            if let seconds = measured[copy.scenes[index].id], seconds > 0 { copy.scenes[index].speech = seconds }
        }
        guard !fixed else {
            if options.captions { copy.captions = ReelScriptBuilder.captions(copy.scenes, format: format, language: language) }
            return copy
        }
        return ReelScriptBuilder.layout(copy)
    }
}

/// Шторка «было и стало»: доля кадра, где уже «стало», в момент `t` сцены длиной `duration`.
enum ReelWipe {
    static func after(at t: Double, duration: Double) -> Double {
        let u = max(0, min(1, t / max(duration, 0.1)))
        // Смотрим «было», шторка открывает «стало», чуть возвращается — сравнить — и уходит совсем.
        let keys: [(Double, Double)] = [(0, 0), (0.24, 0), (0.5, 1), (0.6, 1), (0.74, 0.38), (0.88, 1), (1, 1)]
        for (a, b) in zip(keys, keys.dropFirst()) where u <= b.0 {
            return a.1 + (b.1 - a.1) * ReelEase.smooth((u - a.0) / max(b.0 - a.0, 0.001))
        }
        return 1
    }
}

enum ReelEase {
    /// Плавный старт и финиш (0…1).
    static func smooth(_ x: Double) -> Double {
        let t = min(max(x, 0), 1)
        return t * t * (3 - 2 * t)
    }
    /// Небольшой перелёт и возврат — «выпрыгивание» знака.
    static func back(_ x: Double) -> Double {
        let t = min(max(x, 0), 1) - 1
        let k = 1.70158
        return 1 + t * t * ((k + 1) * t + k)
    }
    /// Быстрый старт, мягкая остановка — для появления надписей.
    static func out(_ x: Double) -> Double {
        let t = min(max(x, 0), 1)
        return 1 - pow(1 - t, 3)
    }
    /// Появление на отрезке [start, start + length] локального времени сцены.
    static func appear(_ time: Double, start: Double, length: Double) -> Double {
        out((time - start) / max(length, 0.001))
    }
}

// MARK: - Сборка сценария

enum ReelScriptBuilder {
    /// Наименьшая длительность сцены (картинке нужно время, чтобы её разглядеть).
    static func minimum(_ kind: ReelSceneKind) -> Double {
        switch kind {
        case .title: return 3.2
        case .image: return 3.0
        case .estimate: return 4.6
        case .cta: return 3.4
        case .compare: return 6
        }
    }

    /// «Было и стало» за 10 секунд: два снимка одного места, шторка между ними и подпись в конце. `before` и `after` — первые две картинки.
    static func compare(facts: ReelFacts, before: ReelStill, after: ReelStill, options: ReelOptions, seconds: Double = 10) -> ReelScript {
        let phrases = ReelPhrases(language: options.language), last = 2.4
        let own = (options.words["compare"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // Оба кадра едут одинаково: шторка сравнивает одно и то же место.
        let x = (before.focusX + after.focusX) / 2, y = (before.focusY + after.focusY) / 2
        let move = ReelMove(from: ReelFocus(x: x, y: y, zoom: 1.0), to: ReelFocus(x: x, y: y, zoom: 1.1))
        var main = ReelScene(id: 0, kind: .compare, key: "compare", other: 1, still: 0, move: move, kicker: phrases.before, headline: phrases.after,
                             detail: phrases.usable(facts.name), narration: own)
        main.speech = ReelText.speechSeconds(own, language: options.language)
        main.duration = seconds - last + ReelScript.fade
        let contacts = options.showContacts ? facts.contactLines : []
        var end = ReelScene(id: 1, kind: .cta, key: "cta", headline: phrases.ctaHeadline, items: contacts)
        end.start = main.duration - ReelScript.fade
        end.duration = last
        var script = ReelScript(options: options, facts: facts, stills: [before, after], scenes: [main, end])
        script.fixed = true
        if options.captions { script.captions = captions(script.scenes, format: options.format, language: options.language) }
        return script
    }

    /// Сценарий из фактов о проекте и выбранных картинок (в порядке показа).
    static func build(facts: ReelFacts, stills: [ReelStill], options: ReelOptions) -> ReelScript {
        let language = options.language
        let phrases = ReelPhrases(language: language)
        var scenes: [ReelScene] = []
        var nextID = 0
        func add(_ scene: ReelScene) {
            var scene = scene
            scene.id = nextID
            nextID += 1
            if let own = options.words[scene.key] { scene.narration = own.trimmingCharacters(in: .whitespacesAndNewlines) }
            scene.speech = ReelText.speechSeconds(scene.narration, language: language)
            scenes.append(scene)
        }

        // Титр на первой картинке, кадры — со второй. 1–3 картинки повторяются с другим движением (не подряд),
        // чтобы кадров было не меньше трёх.
        let usable = Array(stills.prefix(9))
        let order = imageOrder(count: usable.count)
        let titleMove: ReelMove? = usable.first.map { still in
            let visible = min(1, options.format.aspect / max(still.aspect, 0.01))
            guard visible >= 0.75 else { return ReelMove.pick(1, still: still, frameAspect: options.format.aspect) }
            return ReelMove(from: ReelFocus(x: 0.5, y: 0.5, zoom: 1.0), to: ReelFocus(x: 0.5, y: 0.47, zoom: 1.12))
                .keeping(x: still.focusX, y: still.focusY, imageAspect: still.aspect, frameAspect: options.format.aspect)
        }

        add(ReelScene(id: 0, kind: .title, key: "title", still: usable.isEmpty ? nil : 0, move: titleMove,
                      kicker: phrases.kicker(facts.kind), headline: facts.name,
                      items: phrases.titleChips(facts, imperial: options.imperial), narration: phrases.title(facts, imperial: options.imperial)))

        var styleSaid = false
        var seen: Set<Int> = []
        var used: [ReelStill.Kind: Int] = [:]
        for (n, stillIndex) in order.enumerated() {
            let still = usable[stillIndex]
            let label = phrases.usable(still.title)
            let count = used[still.kind, default: 0]
            used[still.kind] = count + 1
            let room = seen.contains(stillIndex) ? nil : still.note.flatMap { phrases.room($0, title: label, imperial: options.imperial) }
            var line = room ?? phrases.image(still.kind, title: label, occurrence: count)
            if room == nil, !styleSaid, still.kind == .interior || still.kind == .exterior, let style = facts.style.flatMap(phrases.usable), !style.isEmpty {
                line = phrases.styleLine(title: label, style: style)
                styleSaid = true
            }
            let key = "image-" + still.id + (seen.contains(stillIndex) ? "-\(n)" : "")
            seen.insert(stillIndex)
            add(ReelScene(id: 0, kind: .image, key: key, still: stillIndex,
                          move: ReelMove.pick(n, still: still, frameAspect: options.format.aspect),
                          headline: label, narration: line))
        }

        if options.showEstimate, facts.hasEstimate, let total = facts.estimateTotal {
            add(ReelScene(id: 0, kind: .estimate, key: "estimate", still: order.last ?? (usable.isEmpty ? nil : 0),
                          kicker: phrases.estimateKicker, headline: ReelText.money(total, currency: facts.currency, language: language),
                          detail: facts.durationWeeks.map { phrases.durationDetail($0) } ?? "",
                          rows: rows(facts, language: language),
                          narration: phrases.estimate(total: total, currency: facts.currency, weeks: facts.durationWeeks)))
        }

        let contacts = options.showContacts ? facts.contactLines : []
        add(ReelScene(id: 0, kind: .cta, key: "cta", headline: phrases.ctaHeadline, items: contacts,
                      narration: phrases.cta(company: options.showContacts ? facts.company : nil)))

        return layout(ReelScript(options: options, facts: facts, stills: usable, scenes: scenes))
    }

    /// Порядок картинок в кадрах: со второй по девятую; если их меньше трёх — повторы с другим движением, не подряд.
    static func imageOrder(count: Int) -> [Int] {
        guard count > 0 else { return [] }
        if count == 1 { return [0, 0, 0] }
        var order = Array(Array(1..<count).prefix(8))
        var k = 0
        while order.count < 3 {
            let candidate = k % count
            if candidate != order.last { order.append(candidate) }
            k += 1
        }
        return order
    }

    /// Разделы сметы для карточки: до 4 самых крупных, остальное — «Прочее».
    static func rows(_ facts: ReelFacts, language: ReelLanguage) -> [ReelRow] {
        let sections = facts.sections.filter { $0.amount >= 1 }.sorted { $0.amount > $1.amount }
        guard !sections.isEmpty else { return [] }
        var shown = Array(sections.prefix(sections.count > 5 ? 4 : 5))
        if sections.count > 5 {
            let rest = sections.dropFirst(4).reduce(0) { $0 + $1.amount }
            shown.append(ReelFacts.Section(title: ReelPhrases(language: language).otherSection, amount: rest))
        }
        let top = shown.map(\.amount).max() ?? 1
        return shown.map { ReelRow(title: $0.title, amount: ReelText.compactMoney($0.amount, currency: facts.currency, language: language),
                                   share: min(1, max(0.04, $0.amount / max(top, 1)))) }
    }

    /// Длительности, укладка в 15–45 с, начало каждой сцены и субтитры. Можно вызывать повторно (после озвучки).
    static func layout(_ script: ReelScript) -> ReelScript {
        var copy = script
        var scenes = copy.scenes
        for index in scenes.indices {
            let scene = scenes[index]
            scenes[index].duration = max(minimum(scene.kind), scene.speech + 0.9)
        }
        func total(_ list: [ReelScene]) -> Double {
            list.reduce(0) { $0 + $1.duration } - ReelScript.fade * Double(max(0, list.count - 1))
        }
        // Длиннее 45 с — убираем последние кадры (не меньше трёх).
        while total(scenes) > ReelScript.maxDuration + 0.001,
              scenes.filter({ $0.kind == .image }).count > 3,
              let last = scenes.lastIndex(where: { $0.kind == .image }) {
            scenes.remove(at: last)
        }
        // Короче 15 с — растягиваем кадры (или карточки, если кадров нет).
        let missing = ReelScript.minDuration - total(scenes)
        if missing > 0 {
            let stretch = scenes.indices.filter { scenes[$0].kind == .image }
            let targets = stretch.isEmpty ? Array(scenes.indices) : stretch
            for index in targets { scenes[index].duration += missing / Double(max(1, targets.count)) }
        }
        var start = 0.0
        for index in scenes.indices {
            scenes[index].start = start
            start = scenes[index].end - ReelScript.fade
        }
        copy.scenes = scenes
        copy.captions = copy.options.captions ? captions(scenes, format: copy.format, language: copy.language) : []
        return copy
    }

    /// Субтитры кадров: речь сцены делится на куски по 1–2 строки, время — по весу слов.
    /// Титр, смета и финал свой текст показывают крупно — там субтитров нет.
    static func captions(_ scenes: [ReelScene], format: ReelFormat, language: ReelLanguage) -> [ReelCaption] {
        var out: [ReelCaption] = []
        for (index, scene) in scenes.enumerated() where (scene.kind == .image || scene.kind == .compare) && !scene.narration.isEmpty {
            let chunks = ReelText.captionChunks(scene.narration, lineLimit: format.captionLineLimit)
            guard !chunks.isEmpty else { continue }
            let weights = chunks.map { max(0.2, ReelText.speechSeconds($0.joined(separator: " "), language: language)) }
            let sum = weights.reduce(0, +)
            let speech = max(scene.speech, 0.6)
            let nextSpeech = index + 1 < scenes.count ? scenes[index + 1].speechStart : scene.end
            let limit = min(scene.end - ReelScript.fade * 0.5, nextSpeech - 0.05)
            var t = scene.speechStart
            for (chunk, weight) in zip(chunks, weights) {
                let length = speech * weight / sum
                out.append(ReelCaption(lines: chunk, start: t, end: t + length, scene: scene.id))
                t += length
            }
            // Последний кусок держится чуть дольше голоса, но не заходит на следующую речь.
            if let last = out.indices.last {
                out[last].end = max(out[last].start + 0.3, min(out[last].end + 0.35, limit))
            }
        }
        return out
    }
}

// MARK: - Тексты ролика на языке озвучки

struct ReelPhrases {
    let language: ReelLanguage

    /// Подпись или стиль годятся для этого языка (в ролике не по‑русски — без русских слов).
    func usable(_ text: String) -> String {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if language != .ru && ReelText.hasCyrillic(clean) { return "" }
        return clean
    }

    var before: String { language.pick("Было", "Before", "Antes", "改造前") }
    var after: String { language.pick("Стало", "After", "Después", "改造后") }

    func kicker(_ kind: ReelFacts.Kind) -> String {
        switch kind {
        case .house: return language.pick("ПРОЕКТ ДОМА", "HOUSE PROJECT", "PROYECTO DE CASA", "房屋项目")
        case .apartment: return language.pick("ДИЗАЙН КВАРТИРЫ", "APARTMENT DESIGN", "DISEÑO DEL PISO", "公寓设计")
        case .room: return language.pick("ДИЗАЙН КОМНАТЫ", "ROOM DESIGN", "DISEÑO DE LA HABITACIÓN", "房间设计")
        case .project: return language.pick("ПРОЕКТ", "PROJECT", "PROYECTO", "项目")
        }
    }

    /// Капсулы титра: «457 м²», «18 комнат», «2 этажа», «Современный».
    func titleChips(_ facts: ReelFacts, imperial: Bool) -> [String] {
        var chips: [String] = []
        if let area = facts.area, area >= 1 { chips.append(ReelText.area(area, language: language, imperial: imperial)) }
        if let rooms = facts.rooms, rooms > 0 { chips.append(ReelText.rooms(rooms, language: language)) }
        if let floors = facts.floors, floors > 1 { chips.append(ReelText.floors(floors, language: language)) }
        if let style = facts.style.map(usable), !style.isEmpty { chips.append(style) }
        return chips
    }

    func title(_ facts: ReelFacts, imperial: Bool) -> String {
        var parts: [String] = []
        if let floors = facts.floors, floors > 1 { parts.append(ReelText.floors(floors, language: language)) }
        if let area = facts.area, area >= 1 { parts.append(ReelText.spokenArea(area, language: language, imperial: imperial)) }
        if let rooms = facts.rooms, rooms > 0 { parts.append(ReelText.rooms(rooms, language: language)) }
        let name = usable(facts.name)
        let head = ReelText.sentence(name.isEmpty ? language.pick("Наш проект", "Our project", "Nuestro proyecto", "我们的项目") : name, language: language)
        if parts.isEmpty {
            let tail: String
            switch facts.kind {
            case .house: tail = language.pick("Проект дома.", "A house project.", "Un proyecto de casa.", "房屋项目。")
            case .apartment, .room: tail = language.pick("Дизайн‑проект.", "A design project.", "Un proyecto de diseño.", "设计项目。")
            case .project: tail = language.pick("Смета и дизайн.", "Estimate and design.", "Presupuesto y diseño.", "预算与设计。")
            }
            return join(head, tail)
        }
        let list = ReelText.capitalizedFirst(parts.joined(separator: language == .zh ? "，" : ", "))
        return join(head, ReelText.sentence(list, language: language))
    }

    /// Два предложения рядом: по‑китайски — без пробела.
    private func join(_ a: String, _ b: String) -> String { language == .zh ? a + b : a + " " + b }

    func styleLine(title: String, style: String) -> String {
        let lower = style.lowercased()
        let line = language.pick("Стиль — \(lower).", "Style: \(lower).", "Estilo: \(lower).", "风格：\(lower)。")
        return title.isEmpty ? line : join(ReelText.sentence(title, language: language), line)
    }

    /// Рассказ о самой комнате: площадь, пол и стены, что стоит. nil — сказать о ней нечего.
    func room(_ note: ReelRoomNote, title: String, imperial: Bool) -> String? {
        var facts: [String] = []
        let floor = usable(note.floor).lowercased(), walls = usable(note.walls).lowercased()
        if !floor.isEmpty { facts.append(language.pick("пол — \(floor)", "the floor is \(floor)", "el suelo es \(floor)", "地面是\(floor)")) }
        if !walls.isEmpty { facts.append(language.pick("стены — \(walls)", "the walls are \(walls)", "las paredes, \(walls)", "墙面是\(walls)")) }
        let things = note.things.map(usable).filter { !$0.isEmpty }.prefix(3).map { $0.lowercased() }
        let area = note.area.flatMap { $0 >= 1 ? ReelText.spokenArea($0, language: language, imperial: imperial) : nil }
        guard area != nil || !facts.isEmpty || things.count > 1 else { return nil }
        var head = title.isEmpty ? language.pick("Комната", "The room", "La habitación", "房间") : title
        if let area { head += (language == .zh ? "，" : ", ") + area }
        var out = ReelText.sentence(head, language: language)
        if !facts.isEmpty {
            out = join(out, ReelText.sentence(ReelText.capitalizedFirst(facts.joined(separator: language == .zh ? "，" : ", ")), language: language))
        } else if things.count > 1 {
            let list = things.joined(separator: language == .zh ? "、" : ", ")
            out = join(out, language.pick("Здесь \(list).", "Here: \(list).", "Aquí: \(list).", "这里有\(list)。"))
        }
        return out
    }

    /// Строка озвучки кадра: по виду картинки и её подписи, без повторов подряд.
    func image(_ kind: ReelStill.Kind, title: String, occurrence: Int) -> String {
        let titled = !title.isEmpty
        let pool: [String]
        switch kind {
        case .interior where titled:
            pool = language.pick(["\(title): свет, материалы и мебель — как в жизни.", "\(title) — каждый размер по точному обмеру.",
                                  "\(title): отделку и мебель легко поменять.", "\(title) — уютно и продуманно до мелочей.", "\(title): место для всего, что нужно."],
                                 ["\(title): light, materials and furniture, true to life.", "\(title), every size from a precise scan.",
                                  "\(title): finishes and furniture are easy to change.", "\(title): cozy and thought through.", "\(title): room for everything you need."],
                                 ["\(title): luz, materiales y muebles, como en la vida real.", "\(title), con medidas exactas.",
                                  "\(title): los acabados y los muebles se cambian fácilmente.", "\(title): acogedor y pensado al detalle.", "\(title): sitio para todo lo necesario."],
                                 ["\(title)：光线、材料和家具，如同实景。", "\(title)，每个尺寸都来自精确测量。",
                                  "\(title)：饰面和家具都可以轻松更换。", "\(title)：温馨且考虑周到。", "\(title)：需要的一切都有位置。"])
        case .interior:
            pool = language.pick(["Свет, материалы и мебель — как в жизни.", "Каждый размер — по точному обмеру.", "Отделку и мебель легко поменять.",
                                  "Продумано до мелочей.", "Всё на своих местах."],
                                 ["Light, materials and furniture, true to life.", "Every size from a precise scan.", "Finishes and furniture are easy to change.",
                                  "Thought through to the details.", "Everything in its place."],
                                 ["Luz, materiales y muebles, como en la vida real.", "Cada medida, exacta.", "Los acabados y los muebles se cambian fácilmente.",
                                  "Pensado hasta el último detalle.", "Todo en su sitio."],
                                 ["光线、材料和家具，如同实景。", "每个尺寸都来自精确测量。", "饰面和家具都可以轻松更换。", "细节都已考虑周到。", "一切各就其位。"])
        case .exterior:
            pool = language.pick(["Фасад и участок — таким дом будет после стройки.", "Терраса, свет и сад — всё продумано заранее.", "Вид на дом с участка."],
                                 ["The facade and the plot, as the house will look when built.", "Terrace, lights and garden, all planned ahead.", "The house seen from the garden."],
                                 ["La fachada y la parcela: así será la casa terminada.", "Terraza, luces y jardín, todo pensado de antemano.", "La casa vista desde el jardín."],
                                 ["外立面和庭院：这就是房子建成后的样子。", "露台、灯光和花园，都已提前规划。", "从庭院看房子。"])
        case .photo:
            pool = language.pick(["Так идут работы на объекте.", "Каждый этап — на фото.", "Работы — под контролем."],
                                 ["This is how the work is going on site.", "Every stage on camera.", "The work stays under control."],
                                 ["Así avanza la obra.", "Cada etapa, en fotos.", "La obra, bajo control."],
                                 ["这是施工现场的进展。", "每个阶段都有照片。", "施工尽在掌握。"])
        case .walk:
            pool = language.pick(["Прогулка по проекту — ещё до ремонта.", "Можно пройтись по комнатам заранее."],
                                 ["Walk through the project before the renovation.", "Step into the rooms in advance."],
                                 ["Un paseo por el proyecto antes de la reforma.", "Puede recorrer las habitaciones de antemano."],
                                 ["装修之前，先在方案里走一走。", "可以提前走进每个房间。"])
        case .plan:
            pool = language.pick(["План с размерами — основа сметы."], ["A plan with exact sizes is the basis of the estimate."],
                                 ["Un plano con medidas es la base del presupuesto."], ["带尺寸的平面图是预算的基础。"])
        }
        return pool[((occurrence % pool.count) + pool.count) % pool.count]
    }

    var estimateKicker: String { language.pick("СМЕТА", "ESTIMATE", "PRESUPUESTO", "预算") }
    var otherSection: String { language.pick("Прочее", "Other", "Otros", "其他") }

    func durationDetail(_ weeks: Int) -> String {
        let time = ReelText.duration(weeks: weeks, language: language)
        return language.pick("Срок — \(time)", "Timeline: \(time)", "Plazo: \(time)", "工期：\(time)")
    }

    func estimate(total: Double, currency: String, weeks: Int?) -> String {
        let money = ReelText.spokenMoney(total, currency: currency, language: language)
        let line = language.pick("Смета — \(money).", "The estimate is \(money).", "El presupuesto es de \(money).", "预算为\(money)。")
        guard let weeks, weeks > 0 else { return line }
        return join(line, ReelText.sentence(durationDetail(weeks), language: language))
    }

    var ctaHeadline: String {
        let brand = language.brand
        return language.pick("Смета и дизайн — \(brand)", "Estimates and design — \(brand)", "Presupuesto y diseño — \(brand)", "预算与设计 — \(brand)")
    }

    func cta(company: String?) -> String {
        let name = (company ?? "").trimmingCharacters(in: .whitespacesAndNewlines), brand = language.brand
        if !name.isEmpty {
            return join(ReelText.sentence(name, language: language), language.pick("Обсудим ваш проект!", "Let’s talk about your project!", "¡Hablemos de su proyecto!", "欢迎聊聊您的项目！"))
        }
        return language.pick("Смета и дизайн — в приложении \(brand).", "Estimates and design, in the \(brand) app.",
                             "Presupuesto y diseño, en la aplicación \(brand).", "预算与设计，尽在\(brand)。")
    }
}

// MARK: - Числа, деньги, переносы, темп речи

enum ReelText {
    static let nbsp = "\u{00A0}"

    /// Русское множественное число: 1 комната, 2 комнаты, 5 комнат.
    static func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let value = abs(n) % 100, last = value % 10
        if value >= 11 && value <= 14 { return many }
        if last == 1 { return one }
        if last >= 2 && last <= 4 { return few }
        return many
    }

    /// Целое с разрядами: «4 850 000» или «4,850,000».
    static func grouped(_ value: Int, language: ReelLanguage) -> String {
        let separator: Character = language.pick("\u{00A0}", ",", ".", ",")
        let digits = String(abs(value))
        var out: [Character] = []
        for (index, char) in digits.reversed().enumerated() {
            if index > 0 && index % 3 == 0 { out.append(separator) }
            out.append(char)
        }
        return (value < 0 ? "-" : "") + String(out.reversed())
    }

    /// Дробное с запятой или точкой, без лишних нулей: «11,2», «4.85».
    static func decimal(_ value: Double, digits: Int, language: ReelLanguage) -> String {
        let factor = pow(10, Double(max(0, digits)))
        let rounded = (value * factor).rounded() / factor
        let whole = Int(rounded)
        var fraction = Int(((rounded - Double(whole)) * factor).rounded())
        var places = digits
        while places > 0 && fraction % 10 == 0 && fraction != 0 { fraction /= 10; places -= 1 }
        guard fraction != 0 else { return grouped(whole, language: language) }
        var text = String(fraction)
        while text.count < places { text = "0" + text }
        return grouped(whole, language: language) + language.pick(",", ".", ",", ".") + text
    }

    private static func symbolFirst(_ currency: String, _ language: ReelLanguage) -> Bool {
        (language == .en || language == .zh) && ["$", "€", "£", "US$"].contains(currency)
    }

    /// Сумма на карточке: «31 400 000 ₽», «$31,400,000».
    static func money(_ value: Double, currency: String, language: ReelLanguage) -> String {
        let number = grouped(Int(value.rounded()), language: language)
        if currency.isEmpty { return number }
        return symbolFirst(currency, language) ? currency + number : number + nbsp + currency
    }

    /// Коротко: «11,2 млн ₽», «850 тыс. ₽», «$4.85M».
    static func compactMoney(_ value: Double, currency: String, language: ReelLanguage) -> String {
        let number: String
        if language == .zh, value >= 10_000 {
            // По‑китайски считают десятками тысяч.
            number = decimal(value / 10_000, digits: value >= 1_000_000 ? 0 : 1, language: .zh) + "万"
        } else if value >= 1_000_000 {
            let digits = value >= 100_000_000 ? 0 : 1
            number = decimal(value / 1_000_000, digits: digits, language: language) + language.pick(nbsp + "млн", "M", nbsp + "M", "M")
        } else if value >= 1_000 {
            number = grouped(Int((value / 1_000).rounded()), language: language) + language.pick(nbsp + "тыс.", "K", nbsp + "mil", "K")
        } else {
            number = grouped(Int(value.rounded()), language: language)
        }
        if currency.isEmpty { return number }
        return symbolFirst(currency, language) ? currency + number : number + nbsp + currency
    }

    private static func currencyWords(_ currency: String, _ language: ReelLanguage) -> (one: String, few: String, many: String)? {
        switch (currency, language) {
        case ("₽", .ru), ("руб.", .ru), ("RUB", .ru): return ("рубль", "рубля", "рублей")
        case ("$", .ru), ("US$", .ru): return ("доллар", "доллара", "долларов")
        case ("€", .ru): return ("евро", "евро", "евро")
        case ("₽", .en), ("RUB", .en): return ("ruble", "rubles", "rubles")
        case ("$", .en), ("US$", .en): return ("dollar", "dollars", "dollars")
        case ("€", .en): return ("euro", "euros", "euros")
        case ("£", .en): return ("pound", "pounds", "pounds")
        case ("₽", .es), ("RUB", .es): return ("rublo", "rublos", "rublos")
        case ("$", .es), ("US$", .es): return ("dólar", "dólares", "dólares")
        case ("€", .es): return ("euro", "euros", "euros")
        case ("₽", .zh), ("RUB", .zh): return ("卢布", "卢布", "卢布")
        case ("$", .zh), ("US$", .zh): return ("美元", "美元", "美元")
        case ("€", .zh): return ("欧元", "欧元", "欧元")
        default: return nil
        }
    }

    /// Сумма для голоса: «4 миллиона 850 тысяч рублей», «4.85 million rubles». Без разрядных пробелов — синтезатор читает число целиком.
    static func spokenMoney(_ value: Double, currency: String, language: ReelLanguage) -> String {
        let amount = max(0, value)
        let words = currencyWords(currency, language)
        if language == .ru {
            var text: String
            var noun: String
            if amount >= 1_000_000 {
                let rounded = Int((amount / 10_000).rounded()) * 10_000
                let millions = rounded / 1_000_000, thousands = (rounded % 1_000_000) / 1_000
                text = "\(millions) " + plural(millions, "миллион", "миллиона", "миллионов")
                if thousands > 0 { text += " \(thousands) " + plural(thousands, "тысяча", "тысячи", "тысяч") }
                noun = words?.many ?? ""
            } else if amount >= 1_000 {
                let thousands = Int((amount / 1_000).rounded())
                text = "\(thousands) " + plural(thousands, "тысяча", "тысячи", "тысяч")
                noun = words?.many ?? ""
            } else {
                let whole = Int(amount.rounded())
                text = "\(whole)"
                noun = words.map { plural(whole, $0.one, $0.few, $0.many) } ?? ""
            }
            return noun.isEmpty ? text : text + " " + noun
        }
        if language == .zh {
            let number = amount >= 10_000 ? decimal(amount / 10_000, digits: amount >= 1_000_000 ? 0 : 1, language: .zh).replacingOccurrences(of: ",", with: "") + "万" : "\(Int(amount.rounded()))"
            return number + (words?.many ?? "")
        }
        if language == .es {
            var text: String
            if amount >= 1_000_000 {
                let millions = decimal(amount / 1_000_000, digits: 2, language: .es)
                // «un millón de rublos», но «850 mil rublos».
                text = millions + (millions == "1" ? " millón" : " millones") + (words == nil ? "" : " de")
            } else {
                text = amount >= 1_000 ? "\(Int((amount / 1_000).rounded())) mil" : "\(Int(amount.rounded()))"
            }
            if let words { text += " " + (Int(amount.rounded()) == 1 ? words.one : words.many) }
            return text
        }
        var text: String
        if amount >= 1_000_000 {
            text = decimal(amount / 1_000_000, digits: 2, language: .en).replacingOccurrences(of: ",", with: "") + " million"
        } else if amount >= 1_000 {
            text = "\(Int((amount / 1_000).rounded())) thousand"
        } else {
            text = "\(Int(amount.rounded()))"
        }
        let single = amount < 1_000 && Int(amount.rounded()) == 1
        if let words { text += " " + (single ? words.one : words.many) }
        return text
    }

    /// Площадь на экране: «457 м²» или «4,919 sq ft».
    static func area(_ squareMeters: Double, language: ReelLanguage, imperial: Bool) -> String {
        if imperial { return grouped(Int((squareMeters * 10.7639).rounded()), language: language) + nbsp + "sq ft" }
        let digits = squareMeters < 100 && squareMeters.rounded() != squareMeters ? 1 : 0
        return decimal(squareMeters, digits: digits, language: language) + (language == .zh ? "" : nbsp) + (language == .ru ? "м²" : "m²")
    }

    /// Площадь для голоса: «457 квадратных метров», «4919 square feet».
    static func spokenArea(_ squareMeters: Double, language: ReelLanguage, imperial: Bool) -> String {
        if imperial {
            let feet = Int((squareMeters * 10.7639).rounded())
            return language.pick("\(feet) " + plural(feet, "квадратный фут", "квадратных фута", "квадратных футов"), "\(feet) square feet", "\(feet) pies cuadrados", "\(feet)平方英尺")
        }
        let whole = max(1, Int(squareMeters.rounded()))
        return language.pick("\(whole) " + plural(whole, "квадратный метр", "квадратных метра", "квадратных метров"),
                             "\(whole) square " + (whole == 1 ? "meter" : "meters"),
                             "\(whole) " + (whole == 1 ? "metro cuadrado" : "metros cuadrados"), "\(whole)平方米")
    }

    static func rooms(_ n: Int, language: ReelLanguage) -> String {
        language.pick("\(n) " + plural(n, "комната", "комнаты", "комнат"), "\(n) " + (n == 1 ? "room" : "rooms"),
                      "\(n) " + (n == 1 ? "habitación" : "habitaciones"), "\(n)个房间")
    }

    static func floors(_ n: Int, language: ReelLanguage) -> String {
        language.pick("\(n) " + plural(n, "этаж", "этажа", "этажей"), "\(n) " + (n == 1 ? "floor" : "floors"),
                      "\(n) " + (n == 1 ? "planta" : "plantas"), "\(n)层")
    }

    /// Срок: до 8 недель — неделями, дальше — месяцами.
    static func duration(weeks: Int, language: ReelLanguage) -> String {
        let weeks = max(1, weeks)
        if weeks <= 8 {
            return language.pick("\(weeks) " + plural(weeks, "неделя", "недели", "недель"), "\(weeks) " + (weeks == 1 ? "week" : "weeks"),
                                 "\(weeks) " + (weeks == 1 ? "semana" : "semanas"), "\(weeks)周")
        }
        let months = max(2, Int((Double(weeks) / 4.345).rounded()))
        return language.pick("\(months) " + plural(months, "месяц", "месяца", "месяцев"), "\(months) months", "\(months) meses", "\(months)个月")
    }

    static func hasCyrillic(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
    }

    /// Первая буква — заглавная.
    static func capitalizedFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return String(first).uppercased() + text.dropFirst()
    }

    /// Законченное предложение: точка в конце, если её нет.
    static func sentence(_ text: String, language: ReelLanguage = .ru) -> String {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = clean.last else { return clean }
        return ".!?…。！？".contains(last) ? clean : clean + (language == .zh ? "。" : ".")
    }

    /// Сколько секунд синтезатор будет читать текст: слова (длинные — дольше, цифры — по‑одной), паузы на знаках препинания.
    static func speechSeconds(_ text: String, language: ReelLanguage) -> Double {
        if language == .zh {
            // Иероглиф — слог: около четырёх с половиной в секунду.
            return text.reduce(0.0) { sum, char in
                if "。！？".contains(char) { return sum + 0.4 }
                if "，、：；".contains(char) { return sum + 0.2 }
                return sum + (char.isLetter || char.isNumber ? 0.22 : 0)
            }
        }
        var words = 0.0, pauses = 0.0
        for token in text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\u{00A0}" }) {
            var letters = 0, digits = 0
            for char in token {
                if char.isNumber { digits += 1 } else if char.isLetter { letters += 1 }
            }
            if digits > 0 { words += Double(digits) * 0.8 }
            if letters > 0 { words += 0.35 + Double(letters) * 0.1 }
            if let last = token.last {
                if ".!?…".contains(last) { pauses += 0.35 } else if ",:;".contains(last) { pauses += 0.15 }
            }
            if token == "—" || token == "–" { pauses += 0.12 }
        }
        return words / language.wordsPerSecond + pauses
    }

    /// Предложения текста (знак в конце остаётся).
    static func sentences(_ text: String) -> [String] {
        var out: [String] = []
        var current = ""
        let chars = Array(text)
        for (index, char) in chars.enumerated() {
            current.append(char)
            let next = index + 1 < chars.count ? chars[index + 1] : " "
            if ".!?…".contains(char) && next == " " || "。！？".contains(char) {
                let clean = current.trimmingCharacters(in: .whitespaces)
                if !clean.isEmpty { out.append(clean) }
                current = ""
            }
        }
        let rest = current.trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty { out.append(rest) }
        return out
    }

    /// Короткие слова, которые не оставляем в конце строки: «в», «и», «на»…
    static let hanging: Set<String> = ["в", "во", "и", "а", "но", "на", "с", "со", "к", "ко", "по", "о", "об", "у", "за", "из", "от", "до",
                                       "не", "для", "без", "над", "под", "при", "про", "a", "an", "the", "and", "or", "of", "to", "in", "on",
                                       "at", "for", "with", "by"]

    /// Перенос по словам в строки до `limit` знаков. Тире не начинает строку, предлог не висит в конце.
    static func wrap(_ text: String, limit: Int) -> [String] {
        // Без пробелов (китайский) — по знакам; знак препинания строку не начинает.
        // Иероглиф вдвое шире буквы.
        let width = max(6, limit / 2)
        if !text.contains(" "), text.count > width, text.contains(where: { ("\u{4E00}"..."\u{9FFF}").contains($0) }) {
            var lines: [String] = [], line = ""
            for char in text {
                if line.count >= width, !"，。、！？：；".contains(char) { lines.append(line); line = "" }
                line.append(char)
            }
            if !line.isEmpty { lines.append(line) }
            return lines
        }
        var tokens: [String] = []
        for word in text.split(separator: " ").map(String.init) {
            if (word == "—" || word == "–"), let last = tokens.popLast() { tokens.append(last + nbsp + word) } else { tokens.append(word) }
        }
        var lines: [String] = []
        var current = ""
        for word in tokens {
            if current.isEmpty { current = word; continue }
            if current.count + 1 + word.count <= limit { current += " " + word; continue }
            var words = current.split(separator: " ").map(String.init)
            if words.count >= 2, let tail = words.last, hanging.contains(tail.lowercased()) {
                words.removeLast()
                lines.append(words.joined(separator: " "))
                current = tail + " " + word
            } else {
                lines.append(current)
                current = word
            }
        }
        if !current.isEmpty { lines.append(current) }
        return lines.map { $0.replacingOccurrences(of: nbsp + "—", with: " —").replacingOccurrences(of: nbsp + "–", with: " –") }
    }

    /// Субтитры: каждое предложение отдельно, по две строки на показ.
    static func captionChunks(_ text: String, lineLimit: Int) -> [[String]] {
        var chunks: [[String]] = []
        for sentence in sentences(text) {
            let lines = wrap(sentence, limit: lineLimit)
            var index = 0
            while index < lines.count {
                chunks.append(Array(lines[index..<min(index + 2, lines.count)]))
                index += 2
            }
        }
        return chunks
    }
}

// MARK: - Лучшие кадры

/// Ролик начинается с лучшего кадра, дальше — разные места: резкие, светлые, без повторов одного и того же.
enum ReelPick {
    struct Shot: Equatable {
        var id: String
        /// Резкость (`PhotoQuality.measure`) и средняя яркость 0…1.
        var sharpness: Double
        var light: Double
        /// Серый отпечаток 16 × 16.
        var print: [UInt8] = []
        /// Комната или подпись: два кадра одной комнаты — хуже, чем две комнаты.
        var place = ""
        /// Фото со стройки — после рендеров.
        var photo = false
    }

    static func best(_ shots: [Shot], limit: Int = 6) -> [String] {
        guard !shots.isEmpty, limit > 0 else { return [] }
        let sorted = shots.map(\.sharpness).sorted(), usual = max(1e-6, sorted[sorted.count / 2])
        func own(_ shot: Shot) -> Double {
            var score = min(1.4, shot.sharpness / usual)
            // Смаз и темнота — в последнюю очередь.
            if shot.sharpness < usual * 0.3 { score -= 0.8 }
            if shot.light < 0.18 { score -= 0.7 } else if shot.light > 0.9 { score -= 0.4 }
            return shot.photo ? score - 0.5 : score
        }
        var left = Array(shots.enumerated()), taken: [(offset: Int, element: Shot)] = []
        while taken.count < limit, !left.isEmpty {
            var best = 0, top = -Double.infinity
            for (index, item) in left.enumerated() {
                var score = own(item.element)
                for other in taken {
                    if !item.element.place.isEmpty, item.element.place == other.element.place { score -= 0.45 }
                    if likeness(item.element.print, other.element.print) > 0.93 { score -= 0.8 }
                }
                if score > top { top = score; best = index }
            }
            // Хуже почти всех и повтор — лучше короче ролик.
            if taken.count >= 3, top < -0.6 { break }
            taken.append(left.remove(at: best))
        }
        guard let first = taken.first else { return [] }
        return [first.element.id] + taken.dropFirst().sorted { $0.offset < $1.offset }.map(\.element.id)
    }

    /// Чья картинка: номер комнаты, чьё имя стоит в подписи (`names` — по‑русски и на языке приложения). Самое длинное из подходящих,
    /// и дальше в подписи не буква и не номер: «Комната 12» — не «Комната 1», «Спальня 2» — не «Спальня».
    static func room(on title: String, names: [[String]]) -> Int? {
        func fits(_ name: String) -> Bool {
            guard !name.isEmpty, let found = title.range(of: name, options: .caseInsensitive) else { return false }
            let rest = title[found.upperBound...]
            return rest.first?.isLetter != true && rest.first { !$0.isWhitespace }?.isNumber != true
        }
        return names.indices.compactMap { index in names[index].filter(fits).map(\.count).max().map { (index: index, size: $0) } }
            .max { $0.size < $1.size }?.index
    }

    /// Насколько похожи два отпечатка: 1 — одно и то же.
    static func likeness(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        let sum = zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
        return 1 - Double(sum) / Double(a.count * 255)
    }
}
