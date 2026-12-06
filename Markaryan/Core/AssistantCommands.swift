import Foundation

// MARK: - Голосовой помощник: фраза → план шагов
// Чистый Foundation (без SwiftUI/UIKit/Combine): разбор проверяется тестами на Linux (Tests/Assistant).
// Выполняет план экран помощника (Views/VoiceAssistant.swift); студийные шаги идут в открытую студию через AssistantBus.

/// Вкладка внизу экрана.
enum AssistantTab: String, Equatable, Sendable { case home, estimate, design, project, profile }

/// Что отсканировать.
enum AssistantScan: String, Equatable, Sendable { case room, house, ar, photo }

/// Поверхность для отделки в студии.
enum AssistantSurface: String, Equatable, Sendable { case floor, walls, ceiling, skirting }

/// Режим студии: план 2D, комната в 3D, дом снаружи.
enum AssistantStudioMode: String, Equatable, Sendable { case plan, inside, outside }

/// Ракурс камеры в 3D.
enum AssistantCamera: String, Equatable, Sendable { case top, corner, door }

/// Команды для открытой 2D/3D‑студии.
enum StudioCommand: Equatable, Sendable {
    case mode(AssistantStudioMode)
    /// kind — вид мебели из каталога: "sofa", "bed", "table", "chair", "storage", "kitchen", "appliance", "toilet", "sink",
    /// "shower", "bathtub", "washer", "mirror", "decor", "plant", "light", "desk", "tv";
    /// room — часть названия комнаты («гостин», «спальн»), nil — текущая; near — у чего: "window", "door", "wall", "center".
    case add(kind: String, room: String?, near: String?)
    case deleteSelected
    case duplicateSelected
    case rotateSelected(degrees: Double)
    /// query — слово про материал или цвет: «дуб», «мрамор», «серый», «бетон».
    case finish(surface: AssistantSurface, query: String, room: String?)
    /// Время суток для света в 3D, часы 0…24.
    case daylight(hour: Double)
    case camera(AssistantCamera)
    /// Этаж, с 1.
    case level(Int)
    case undo
    case redo
    case measure
    case render
    case walk
    case cineTour
}

/// Один шаг плана помощника.
enum AssistantCommand: Equatable, Sendable {
    case openTab(AssistantTab)
    /// Функция из витрины по ShowcaseItem.id: "scan", "photoRoom", "house", "ar", "photoScan", "parcel", "apartment", "design",
    /// "roomDesign", "studio", "live360", "walk", "finish", "facade", "materials", "docs" и остальные id из ShowcaseItem.all.
    case openFeature(String)
    /// Открыть студию: project — часть названия проекта или комнаты, nil — текущий проект или демо «Дом в соснах».
    case openStudio(project: String?, mode: AssistantStudioMode?)
    case studio(StudioCommand)
    case scan(AssistantScan)
    /// Калькулятор: kind = CalculationKind.rawValue ("tiles", "paint", "screed", "plaster", "slab", …);
    /// values — названные величины: "area", "length", "width", "height", "thickness", "count".
    case calculator(kind: String, values: [String: Double])
    /// Демо‑проект «Дом в соснах»: прогулка, мебель, отделка, смета — бесплатно.
    case openDemo
    case budget(Double)
    /// Трата: item — статья бюджета, если названа.
    case spend(Double, item: String?)
    case task(String)
    case note(String)
    /// Тип объекта: kind — "apartment" / "house" / "premises", floor — этаж, если назван.
    case objectKind(kind: String, floor: Int?)
    /// Справка: topic — о чём («скан», «смета»), nil — центр помощи.
    case help(String?)
    /// Вопрос, а не команда: ответит помощник (сервер), ответ читается вслух.
    case ask(String)
    case cancel
}

struct AssistantStep: Equatable, Sendable {
    var command: AssistantCommand
    /// Подпись шага на экране: «Открываю гостиную», «Ставлю диван у окна».
    var title: String
}

struct AssistantPlan: Equatable, Sendable {
    var said: String
    var steps: [AssistantStep]
    /// 0…1: ниже 0,5 — переспросить или отдать фразу помощнику.
    var confidence: Double

    var isEmpty: Bool { steps.isEmpty }
}

/// Что сейчас на экране — чтобы понимать «здесь», «эту комнату», «сюда».
struct AssistantContext: Equatable, Sendable {
    var screen: String
    var studioOpen: Bool
    var studioMode: AssistantStudioMode?
    var currentRoom: String?
    var roomNames: [String]
    var projectNames: [String]
    var english: Bool

    init(screen: String = "", studioOpen: Bool = false, studioMode: AssistantStudioMode? = nil, currentRoom: String? = nil,
         roomNames: [String] = [], projectNames: [String] = [], english: Bool = false) {
        self.screen = screen
        self.studioOpen = studioOpen
        self.studioMode = studioMode
        self.currentRoom = currentRoom
        self.roomNames = roomNames
        self.projectNames = projectNames
        self.english = english
    }
}


enum AssistantParser {
    /// Разобрать фразу в план. Непонятное — один шаг `.ask` с низкой уверенностью (ответит помощник).
    /// Многошаговые фразы («поставь диван у окна в гостиной и покажи в 3D») делятся на шаги по «и», «потом», «затем», запятым;
    /// студийные шаги при закрытой студии идут после `.openStudio`.
    static func parse(_ text: String, context: AssistantContext = AssistantContext()) -> AssistantPlan {
        var plan = parseSteps(text, context: context)
        // «сири и виджеты» — одна функция, а не два одинаковых шага подряд.
        var steps: [AssistantStep] = []
        for step in plan.steps where steps.last?.command != step.command { steps.append(step) }
        plan.steps = steps
        return plan
    }

    private static func parseSteps(_ text: String, context: AssistantContext) -> AssistantPlan {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return AssistantPlan(said: text, steps: [], confidence: 0) }
        let en = context.english
        let normalized = AssistantText.normalize(clean)
        let all = AssistantWords(AssistantText.tokens(normalized).filter { $0 != "," })
        func single(_ command: AssistantCommand, _ confidence: Double) -> AssistantPlan {
            AssistantPlan(said: clean, steps: [AssistantStep(command: command, title: AssistantTitles.title(command, en: en))], confidence: confidence)
        }
        if all.t.isEmpty { return single(.ask(clean), 0.3) }
        if AssistantRules.isCancel(all) || !context.studioOpen && (all.t == ["отмени"] || all.t == ["undo"]) { return single(.cancel, 0.95) }
        if let objects = AssistantRules.objects(clean, all, normalized: normalized), !objects.isEmpty {
            if objects.count == 1 { return single(objects[0], 0.9) }
            return AssistantPlan(said: clean, steps: objects.map { AssistantStep(command: $0, title: AssistantTitles.title($0, en: en)) }, confidence: 0.9)
        }
        if let topic = AssistantRules.help(all) { return single(.help(topic), 0.9) }
        if let special = AssistantRules.questionFeature(all) { return single(.openFeature(special), 0.85) }
        if AssistantRules.isQuestion(all) { return single(.ask(clean), 0.3) }

        // Деление на части; часть, которая сама по себе не команда, приклеивается к предыдущей.
        let parts = AssistantText.split(normalized)
        var groups: [AssistantGroup] = []
        var state = AssistantState(studioActive: context.studioOpen)
        var pending = ""
        for part in parts {
            let text = pending.isEmpty ? part : pending + " " + part
            if let result = AssistantRules.segment(AssistantWords(AssistantText.tokens(text)), context, state) {
                groups.append(AssistantGroup(text: text, before: state, result: result)); state = result.after; pending = ""
            } else if let last = groups.last, let repeated = AssistantRules.repeatInRoom(AssistantWords(AssistantText.tokens(part)), last, context) {
                // «Положи паркет в гостиной и в кабинете» — тот же шаг для другой комнаты.
                groups.append(repeated); state = repeated.result.after
            } else if let last = groups.last {
                let merged = last.text + " и " + part
                if let result = AssistantRules.segment(AssistantWords(AssistantText.tokens(merged)), context, last.before) {
                    groups[groups.count - 1] = AssistantGroup(text: merged, before: last.before, result: result); state = result.after
                }
            } else {
                pending = text
            }
        }
        if groups.isEmpty {
            if let task = AssistantRules.fallbackTask(clean, all) { return single(task, 0.7) }
            return single(.ask(clean), AssistantRules.looksLikeQuestion(all, raw: clean) ? 0.3 : 0.2)
        }
        var commands = groups.flatMap { $0.result.commands }
        let confidence = groups.map { $0.result.confidence }.min() ?? 0.3
        commands = AssistantRules.finish(commands, context)
        let steps = commands.map { AssistantStep(command: $0, title: AssistantTitles.title($0, en: en)) }
        return AssistantPlan(said: clean, steps: steps, confidence: confidence)
    }
}

// MARK: - Состояние разбора между частями фразы

private struct AssistantState {
    var studioActive: Bool
    var lastVerb: String? = nil
    var lastRoom: String? = nil
}

private struct AssistantGroup {
    var text: String
    var before: AssistantState
    var result: AssistantSegment
}

private struct AssistantSegment {
    var commands: [AssistantCommand]
    var confidence: Double
    var after: AssistantState
}

// MARK: - Слова фразы

private struct AssistantWords {
    let t: [String]
    init(_ t: [String]) { self.t = t }

    var text: String { t.joined(separator: " ") }
    func has(_ prefixes: [String]) -> Bool { t.contains { w in prefixes.contains { w.hasPrefix($0) } } }
    func word(_ list: [String]) -> Bool { t.contains { list.contains($0) } }
    func index(_ prefixes: [String], from: Int = 0) -> Int? {
        guard from < t.count else { return nil }
        return (from..<t.count).first { i in prefixes.contains { t[i].hasPrefix($0) } }
    }
    func wordIndex(_ list: [String]) -> Int? { t.firstIndex { list.contains($0) } }
    /// Все префиксы встречаются во фразе (порядок любой).
    func all(_ prefixes: [String]) -> Bool { prefixes.allSatisfy { p in t.contains { $0.hasPrefix(p) } } }
    func phrase(_ p: String) -> Bool { (" " + text + " ").contains(" " + p + " ") }
    func starts(_ p: String) -> Bool { (text + " ").hasPrefix(p + " ") }
}

// MARK: - Нормализация, числа, основы слов

private enum AssistantText {
    static func re(_ s: String, _ pattern: String, _ template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return s }
        return regex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
    }

    static let fillers: [String] = [
        "пожалуйста", "слушай", "слушайте", "а можешь", "можешь", "можете", "не мог бы ты", "не могла бы ты",
        "мне нужно", "мне надо", "я хочу", "хочу", "хочется", "давай", "давайте", "ну", "эй", "окей", "ок", "короче", "так",
        "будь добр", "будь добра", "привет", "здравствуй", "здравствуйте", "добрый день", "добрый вечер", "доброе утро",
        "please", "can you", "could you", "would you", "i want to", "i'd like to", "i would like to", "let's", "lets",
        "hey", "ok", "okay", "pls", "i want", "for me", "ой", "вообще", "ка",
    ]
    /// Частицы в начале фразы, которые ничего не меняют: «а покажи…», «и сколько…», «ой нет, отмена».
    static let leading: Set<String> = ["а", "и", "ой", "вот", "ну", "ах", "so", "and", "oh", ","]

    /// Частые ошибки распознавания речи и слитные написания.
    static let slips: [String: String] = [
        "гостинная": "гостиная", "гостинной": "гостиной", "гостинную": "гостиную", "гостинои": "гостиной",
        "сметту": "смету", "сметта": "смета", "сметы": "сметы", "отскануй": "отсканируй", "отсканирую": "отсканируй",
        "отсканировать": "отсканируй", "сканирнуть": "сканируй", "кравать": "кровать", "кравате": "кровать", "дивон": "диван",
        "калкулятор": "калькулятор", "кулькулятор": "калькулятор", "стяшка": "стяжка", "стяшку": "стяжку", "ламенат": "ламинат",
        "студио": "студия", "студея": "студия", "рендр": "рендер", "рендор": "рендер", "этож": "этаж",
        "этажь": "этаж", "егэрн": "егрн", "егрэн": "егрн", "покаж": "покажи", "постав": "поставь", "поставте": "поставь",
        "поставьте": "поставь", "добавте": "добавь", "добавьте": "добавь", "откройте": "открой", "открои": "открой",
        "посчитаите": "посчитай", "посчитаи": "посчитай", "посчитайте": "посчитай", "рассчитайте": "рассчитай", "расчитай": "рассчитай",
        "щитай": "считай", "плидку": "плитку", "плидка": "плитка", "шкав": "шкаф", "холодилник": "холодильник",
        "телик": "телевизор", "телек": "телевизор", "стиралку": "стиралка", "стиралки": "стиралка", "ванную": "ванную",
        "туалетe": "туалете", "сасуз": "санузел", "обьем": "объем", "обем": "объем", "кино-тур": "кинотур",
        "триде": "3d", "тридэ": "3d", "3д": "3d", "2д": "2d", "3-d": "3d", "дизаин": "дизайн", "дезайн": "дизайн",
        "колькулятор": "калькулятор", "прогуляйсь": "прогуляйся", "рулетко": "рулетка",
    ]

    static func normalize(_ raw: String) -> String {
        var s = raw.lowercased().replacingOccurrences(of: "ё", with: "е").replacingOccurrences(of: "\u{00a0}", with: " ")
        s = clockTimes(s)
        s = s.replacingOccurrences(of: "²", with: "2").replacingOccurrences(of: "³", with: "3")
        for dash in ["‑", "–", "—", "-", "‐", "_", "/"] { s = s.replacingOccurrences(of: dash, with: " ") }
        s = s.replacingOccurrences(of: "°", with: " градусов ").replacingOccurrences(of: "%", with: " процентов ")
            .replacingOccurrences(of: "₽", with: " руб ").replacingOccurrences(of: "’", with: "'")
        s = re(s, #"(\d)[,](\d)"#, "$1.$2")
        s = re(s, #"(\d)\s*[xх×\*]\s*(\d)"#, "$1 на $2")
        s = re(s, #"(\d)([^\d\s.,])"#, "$1 $2")
        s = re(s, #"([^\d\s.,])(\d)"#, "$1 $2")
        s = re(s, #"(?<!\d)\.|\.(?!\d)"#, " ")
        s = s.replacingOccurrences(of: ",", with: " , ")
        s = re(s, #"[!?;:()«»"„“”\[\]{}…+=#@*]"#, " ")
        s = re(s, #"\s+"#, " ").trimmingCharacters(in: .whitespaces)
        var padded = " " + s + " "
        let phrases: [(String, String)] = [
            ("3 d", "3d"), ("3 д", "3d"), ("три д", "3d"), ("тре д", "3d"), ("три de", "3d"), ("2 d", "2d"), ("2 д", "2d"), ("два д", "2d"),
            ("кв м", "м2"), ("кв метров", "м2"), ("кв метра", "м2"), ("кв метр", "м2"), ("квадратных метров", "м2"),
            ("квадратных метра", "м2"), ("квадратный метр", "м2"), ("метров квадратных", "м2"), ("метра квадратных", "м2"),
            ("м 2", "м2"), ("m 2", "м2"), ("м кв", "м2"), ("square meters", "м2"), ("square metres", "м2"), ("square meter", "м2"),
            ("sq m", "м2"), ("sq meters", "м2"), ("sqm", "м2"), ("м 3", "м3"), ("m 3", "м3"), ("кубических метров", "м3"),
            ("кубических метра", "м3"), ("кубометров", "м3"), ("кубометра", "м3"), ("кубометр", "м3"), ("кубов", "м3"),
            ("куба", "м3"), ("куб", "м3"), ("cubic meters", "м3"), ("cubic metres", "м3"),
            ("кино тур", "кинотур"), ("кино прогулка", "кинопрогулка"), ("кино прогулку", "кинопрогулка"), ("кино прогулки", "кинопрогулка"),
            ("фасад и участок", "фасадиучасток"), ("а также", "и"), ("а еще", "и"), ("и еще", "и"), ("после этого", "потом"),
            ("и потом", "потом"), ("а потом", "потом"), ("and then", "then"), ("after that", "then"),
            ("o'clock", "oclock"), ("т в", "тв"),
        ]
        for (from, to) in phrases { padded = padded.replacingOccurrences(of: " " + from + " ", with: " " + to + " ") }
        for filler in fillers.sorted(by: { $0.count > $1.count }) {
            while padded.contains(" " + filler + " ") { padded = padded.replacingOccurrences(of: " " + filler + " ", with: " ") }
        }
        var words = padded.split(separator: " ").map { slips[String($0)] ?? String($0) }
        while words.count > 1, leading.contains(words[0]) { words.removeFirst() }
        return words.joined(separator: " ")
    }

    /// «14:00» → «14 часов», «7:30» → «7.5 часов» (время суток, а не два числа).
    static func clockTimes(_ s: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"(?<![\d.,:])(\d{1,2}):(\d{2})(?![\d:])"#) else { return s }
        let out = NSMutableString(string: s)
        for m in regex.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
            guard let h = Double(out.substring(with: m.range(at: 1))), let mins = Double(out.substring(with: m.range(at: 2))), h <= 24, mins < 60 else { continue }
            let value = h + mins / 60
            let text = value.rounded() == value ? String(Int(value)) : String(format: "%.2f", value).replacingOccurrences(of: "0+$", with: "", options: .regularExpression)
            out.replaceCharacters(in: m.range, with: " " + text + " часов ")
        }
        return out as String
    }

    static func tokens(_ s: String) -> [String] { s.split(separator: " ").map(String.init).filter { !$0.isEmpty } }

    /// Делит на части по «и», «потом», «затем», запятой (и английским and / then).
    static func split(_ s: String) -> [String] {
        let separators: Set<String> = [",", "и", "потом", "затем", "then", "and", "плюс"]
        var parts: [String] = [], current: [String] = []
        for w in tokens(s) {
            if separators.contains(w) { if !current.isEmpty { parts.append(current.joined(separator: " ")); current = [] } }
            else { current.append(w) }
        }
        if !current.isEmpty { parts.append(current.joined(separator: " ")) }
        return parts
    }

    /// Основа русского слова: «гостиной» → «гостин», «диваном» → «диван».
    static func stem(_ w: String) -> String {
        let ends = ["иями", "ями", "ами", "ого", "его", "ому", "ему", "ыми", "ими", "ой", "ей", "ую", "юю", "ая", "яя", "ое", "ее", "ые",
                    "ие", "ый", "ий", "ом", "ем", "ам", "ям", "ах", "ях", "ов", "ев", "ью", "а", "я", "о", "е", "у", "ю", "ы", "и", "ь", "й"]
        for e in ends where w.hasSuffix(e) && w.count - e.count >= 3 { return String(w.dropLast(e.count)) }
        return w
    }

    // Числа словами
    static let small: [String: Double] = {
        var map: [String: Double] = [
            "ноль": 0, "нуль": 0, "один": 1, "одна": 1, "одно": 1, "одну": 1, "одного": 1, "одной": 1, "два": 2, "две": 2, "двух": 2,
            "три": 3, "трех": 3, "четыре": 4, "четырех": 4, "пять": 5, "пяти": 5, "шесть": 6, "шести": 6, "семь": 7, "семи": 7,
            "восемь": 8, "восьми": 8, "девять": 9, "девяти": 9, "десять": 10, "десяти": 10, "одиннадцать": 11, "двенадцать": 12,
            "тринадцать": 13, "четырнадцать": 14, "пятнадцать": 15, "шестнадцать": 16, "семнадцать": 17, "восемнадцать": 18,
            "девятнадцать": 19, "двадцать": 20, "двадцати": 20, "тридцать": 30, "тридцати": 30, "сорок": 40, "сорока": 40,
            "пятьдесят": 50, "пятидесяти": 50, "шестьдесят": 60, "шестидесяти": 60, "семьдесят": 70, "семидесяти": 70,
            "восемьдесят": 80, "восьмидесяти": 80, "девяносто": 90, "сто": 100, "ста": 100, "двести": 200, "двухсот": 200,
            "триста": 300, "трехсот": 300, "четыреста": 400, "пятьсот": 500, "шестьсот": 600, "семьсот": 700, "восемьсот": 800,
            "девятьсот": 900, "полтора": 1.5, "полторы": 1.5, "полутора": 1.5,
            "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
            "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18,
            "nineteen": 19, "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
        ]
        for (w, v) in map where w.hasSuffix("надцать") { map[String(w.dropLast(1)) + "и"] = v }
        return map
    }()
    static let multipliers: [String: Double] = [
        "тысяча": 1000, "тысячи": 1000, "тысяч": 1000, "тысячу": 1000, "тыс": 1000, "тыщ": 1000, "тыщи": 1000, "тысячами": 1000,
        "thousand": 1000, "thousands": 1000, "миллион": 1_000_000, "миллиона": 1_000_000, "миллионов": 1_000_000, "млн": 1_000_000,
        "million": 1_000_000, "millions": 1_000_000, "лям": 1_000_000, "ляма": 1_000_000,
    ]

    static func isDigits(_ w: String) -> Bool { w.first?.isNumber == true && Double(w) != nil }

    /// Читает число с позиции i: «20», «20 000», «двадцать пять», «полтора миллиона», «две с половиной тысячи», «20 к».
    static func readNumber(_ t: [String], _ i: Int) -> (value: Double, next: Int)? {
        var j = i, total = 0.0, current = 0.0, any = false, lastDigits = 0, lastMultiplier = 0.0
        while j < t.count {
            let w = t[j]
            if isDigits(w), let d = Double(w) {
                if any {
                    if lastDigits > 0 && lastDigits <= 3 && w.count == 3 && !w.contains(".") { current = current * 1000 + d; lastDigits = 3; j += 1; continue }
                    // «7 тыщ 500» — хвост после множителя.
                    if lastDigits == 0, current == 0, lastMultiplier > 0, d < lastMultiplier, d.rounded() == d {
                        current = d; lastDigits = w.count; j += 1; continue
                    }
                    break
                }
                current = d; any = true; lastDigits = w.contains(".") ? 99 : w.count; j += 1; continue
            }
            if let v = small[w] {
                if any && (lastDigits > 0 || (current.truncatingRemainder(dividingBy: 10) != 0 && v < 10) || v >= 100 && current >= 100) { break }
                current += v; any = true; lastDigits = 0; j += 1; continue
            }
            if w == "hundred" && any { current = max(current, 1) * 100; lastDigits = 0; j += 1; continue }
            if let m = multipliers[w] ?? ((w == "к" || w == "k") && lastDigits > 0 ? 1000 : nil) {
                if !any && (w == "к" || w == "k") { break }
                if lastMultiplier > 0, m >= lastMultiplier { break }
                total += (current == 0 ? 1 : current) * m; current = 0; any = true; lastDigits = 0; lastMultiplier = m; j += 1; continue
            }
            if any, w == "с" || w == "and", j + 1 < t.count {
                if t[j + 1].hasPrefix("половин") { current += 0.5; j += 2; continue }
                if w == "and", j + 2 < t.count, t[j + 1] == "a", t[j + 2] == "half" { current += 0.5; j += 3; continue }
            }
            break
        }
        // «миллион двести» — в разговоре это 1,2 млн (тысячи подразумеваются).
        if lastMultiplier >= 1_000_000, current > 0, current < 1000 { current *= 1000 }
        return any ? (total + current, j) : nil
    }

    static func unit(_ w: String) -> String? {
        switch w {
        case "м", "м.", "метр", "метра", "метров", "метре", "метрах", "метрами", "m", "meter", "meters", "metre", "metres": return "m"
        case "м2", "квадрат", "квадрата", "квадратов", "квадратах", "квадратами", "квадратных", "квадратные", "кв", "square": return "m2"
        case "м3", "кубы", "кубах", "кубами", "cubic": return "m3"
        case "см", "сантиметр", "сантиметра", "сантиметров", "cm", "centimeter", "centimeters", "centimetres": return "cm"
        case "мм", "миллиметр", "миллиметра", "миллиметров", "mm", "millimeter", "millimeters", "millimetres": return "mm"
        case "л", "литр", "литра", "литров", "liter", "liters", "litre", "litres", "l": return "l"
        case "градус", "градуса", "градусов", "degree", "degrees", "deg": return "deg"
        case "час", "часа", "часов", "hour", "hours", "oclock", "h": return "hour"
        case "шт", "штук", "штуки", "штука", "pcs", "pieces", "piece", "свай", "сваи", "сваю", "стержней", "стержня", "стержень",
             "прутков", "прутка", "pile", "piles", "bars", "bar": return "pcs"
        case "слой", "слоя", "слоев", "слоях", "layer", "layers", "coat", "coats": return "layer"
        case "руб", "рубль", "рубля", "рублей", "р", "rub", "rubles", "roubles": return "rub"
        case "процентов", "процента", "процент", "percent": return "pct"
        default: return nil
        }
    }

    static func label(_ w: String) -> String? {
        let map: [(String, String)] = [("длин", "length"), ("length", "length"), ("long", "length"), ("ширин", "width"), ("width", "width"),
                                       ("wide", "width"), ("высот", "height"), ("height", "height"), ("high", "height"), ("tall", "height"),
                                       ("толщин", "thickness"), ("толщ", "thickness"), ("thick", "thickness"), ("диаметр", "diameter"),
                                       ("diameter", "diameter"), ("угол", "angle"), ("угл", "angle"), ("уклон", "angle"), ("наклон", "angle"),
                                       ("angle", "angle"), ("pitch", "angle"), ("площад", "area"), ("area", "area"), ("объем", "volume"),
                                       ("volume", "volume")]
        return map.first { w.hasPrefix($0.0) }?.1
    }

    struct Quantity {
        var value: Double
        var unit: String?
        var label: String?
        var second: Double?
        var start: Int
        var end: Int
    }

    static func quantities(_ t: [String]) -> [Quantity] {
        var result: [Quantity] = []
        var i = 0
        while i < t.count {
            guard let (value, next) = readNumber(t, i) else { i += 1; continue }
            var q = Quantity(value: value, unit: nil, label: nil, second: nil, start: i, end: next)
            var j = next
            if j < t.count, let u = unit(t[j]) {
                q.unit = u; j += 1
                if u == "m", j < t.count, unit(t[j]) == "m2" { q.unit = "m2"; j += 1 }
            }
            if j + 1 < t.count, ["на", "x", "х", "by"].contains(t[j]), let (v2, n2) = readNumber(t, j + 1) {
                q.second = v2; j = n2
                if j < t.count, let u = unit(t[j]) { if q.unit == nil { q.unit = u }; j += 1 }
            }
            for back in [i - 1, i - 2, i - 3] where back >= 0 {
                if let l = label(t[back]) { q.label = l; break }
                if !["в", "на", "с", "of", "is", "в", "по", "-", "for", "about", "около", "примерно", "где", "то"].contains(t[back]) && unit(t[back]) == nil { break }
            }
            if q.label == nil, j < t.count, let l = label(t[j]), j + 1 >= t.count || readNumber(t, j + 1) == nil { q.label = l; j += 1 }
            q.end = j
            result.append(q)
            i = max(j, i + 1)
        }
        return result
    }

    static func money(_ v: Double, en: Bool) -> String {
        let n = number(v, en: en)
        return en ? "₽\(n)" : "\(n) ₽"
    }

    static func number(_ v: Double, en: Bool) -> String {
        if v.rounded() == v, abs(v) < 1e15 {
            let digits = String(Int(abs(v)))
            var out = ""
            for (k, ch) in digits.enumerated() {
                if k > 0 && (digits.count - k) % 3 == 0 { out.append(en ? "," : " ") }
                out.append(ch)
            }
            return (v < 0 ? "-" : "") + out
        }
        var s = String(format: "%.2f", v)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return en ? s : s.replacingOccurrences(of: ".", with: ",")
    }
}

// MARK: - Правила

private enum AssistantRules {
    // Глаголы и словари
    static let openVerbs = ["открой", "открыть", "откро", "покажи", "показать", "перейди", "перейти", "зайди", "зайти", "иди", "запусти",
                            "запустить", "включи", "давай", "вернись", "вернуться", "переключи", "open", "show", "go", "launch", "start", "switch"]
    static let addVerbs = ["поставь", "постави", "добав", "размест", "положи", "повес", "установ", "постав", "вставь", "put", "add", "place", "insert"]
    static let calcVerbs = ["посчита", "подсчита", "рассчита", "просчита", "сосчита", "расчет", "расчит", "калькулятор", "сколько", "считай",
                            "calculat", "compute", "estimate", "how"]

    static func isCancel(_ w: AssistantWords) -> Bool {
        let vocabulary: Set<String> = ["стоп", "отмена", "хватит", "не", "надо", "нужно", "все", "прекрати", "останови", "остановись", "замолчи",
                                       "stop", "cancel", "never", "mind", "nevermind", "enough", "quit", "забудь", "отбой", "передумал", "передумала", "нет", "no"]
        guard w.t.count <= 3, w.t.allSatisfy({ vocabulary.contains($0) }) else { return false }
        return w.word(["стоп", "отмена", "хватит", "прекрати", "останови", "остановись", "замолчи", "stop", "cancel", "never", "nevermind",
                       "enough", "quit", "забудь", "отбой", "передумал", "передумала"]) || w.text == "не надо" || w.text == "не нужно"
    }

    // MARK: Объект: бюджет, трата, задача, запись (как VoiceAction)

    static let spendItems: [(String, [String])] = [
        ("Отделка", ["плитк", "клей", "краск", "обо", "ламинат", "штукатур", "отделк", "шпакл", "tile", "paint", "wallpaper", "laminate"]),
        ("Кровля", ["кровл", "крыш", "черепиц", "roof"]), ("Фундамент", ["фундамент", "бетон", "арматур", "concrete", "foundation", "rebar"]),
        ("Инженерия", ["электрик", "кабел", "труб", "сантех", "котел", "wiring", "plumb", "pipe", "boiler"]), ("Фасад", ["фасад", "сайдинг", "facade", "siding"]),
        ("Коробка", ["коробк", "кирпич", "газобетон", "блок", "брус", "brick", "block", "timber"]),
        ("Доставка и техника", ["доставк", "техник", "кран", "экскаватор", "delivery", "crane", "excavator"]),
    ]

    static let spendVerbs = ["потрат", "оплатил", "заплатил", "купил", "отдал", "отдали", "spent", "paid"]

    static func moneyAmounts(_ w: AssistantWords) -> [AssistantText.Quantity] {
        AssistantText.quantities(w.t).filter { ($0.unit == nil || $0.unit == "rub") && $0.value > 0 }
    }

    static func spendItem(_ w: AssistantWords) -> String? { spendItems.first { _, stems in w.has(stems) }?.0 }

    /// «Потратил 20 тысяч на плитку и 5 тысяч на клей» — по трате на каждую часть, где есть своя сумма.
    static func objects(_ raw: String, _ w: AssistantWords, normalized: String) -> [AssistantCommand]? {
        if w.has(spendVerbs), !w.has(["бюджет", "budget"]) {
            let parts = AssistantText.split(normalized).map { AssistantWords(AssistantText.tokens($0)) }
            if parts.count > 1, parts.allSatisfy({ !moneyAmounts($0).isEmpty }) {
                return parts.compactMap { part in moneyAmounts(part).first.map { .spend($0.value, item: spendItem(part) ?? spendItem(w)) } }
            }
        }
        return object(raw, w).map { [$0] }
    }

    /// «Это квартира на 7 этаже», «у меня дом», «это офис», «this is an apartment on the 7th floor» — тип объекта.
    /// Тип строкой (apartment / house / premises): тест помощника собирает только этот файл.
    static func objectKind(_ w: AssistantWords) -> AssistantCommand? {
        let t = w.t
        guard !t.isEmpty, t.count <= 10 else { return nil }
        let names: [(String, Set<String>)] = [
            ("apartment", ["квартира", "однушка", "двушка", "трешка", "студия", "apartment", "flat", "condo"]),
            ("house", ["дом", "дача", "коттедж", "таунхаус", "дуплекс", "house", "cottage", "townhouse"]),
            ("premises", ["офис", "магазин", "кафе", "помещение", "салон", "ресторан", "office", "shop", "store", "cafe", "premises"])
        ]
        guard let at = t.firstIndex(where: { token in names.contains { $0.1.contains(token) } }),
              let kind = names.first(where: { $0.1.contains(t[at]) })?.0 else { return nil }
        let ordinals: [(String, Int)] = [
            ("одиннадцат", 11), ("двенадцат", 12), ("тринадцат", 13), ("четырнадцат", 14), ("пятнадцат", 15), ("шестнадцат", 16),
            ("семнадцат", 17), ("восемнадцат", 18), ("девятнадцат", 19), ("двадцат", 20), ("перв", 1), ("втор", 2), ("трет", 3),
            ("четверт", 4), ("пят", 5), ("шест", 6), ("седьм", 7), ("восьм", 8), ("девят", 9), ("десят", 10),
            ("first", 1), ("second", 2), ("third", 3), ("fourth", 4), ("fifth", 5), ("sixth", 6), ("seventh", 7), ("eighth", 8),
            ("ninth", 9), ("tenth", 10), ("ground", 1)
        ]
        var floor: Int? = nil
        if let f = t.firstIndex(where: { $0.hasPrefix("этаж") || $0 == "floor" }) {
            for back in 1...2 where f - back >= 0 && floor == nil {
                let word = t[f - back]
                if let n = Int(word), n >= 0, n < 200 { floor = n } else if let hit = ordinals.first(where: { word.hasPrefix($0.0) }) { floor = hit.1 }
            }
        }
        let lead: Set<String> = ["это", "у", "объект", "мой", "моя", "мое", "наш", "наша", "тип", "this", "it", "it's", "its", "my", "our"]
        guard (lead.contains(t[0]) && at <= 4) || (at == 0 && floor != nil) else { return nil }
        // Вся фраза — про тип и этаж: «мой дом в 3d», «наш дом снаружи» — не тип.
        let filler: Set<String> = lead.union(["меня", "is", "s", "a", "an", "on", "the", "на", "в", "этаж", "этаже", "этажа", "floor",
                                              "th", "st", "nd", "rd", "м", "й", "ом", "доме", "здании", "building", "многоэтажке", "новостройке"])
        for (index, token) in t.enumerated() where index != at {
            guard filler.contains(token) || Int(token) != nil || ordinals.contains(where: { token.hasPrefix($0.0) }) else { return nil }
        }
        // «Дом 5» — номер здания.
        if kind == "house", at + 1 < t.count, Int(t[at + 1]) != nil { return nil }
        return .objectKind(kind: kind, floor: kind == "house" ? nil : floor)
    }

    static func object(_ raw: String, _ w: AssistantWords) -> AssistantCommand? {
        if let kind = objectKind(w) { return kind }
        let numbers = moneyAmounts(w)
        if w.has(["бюджет", "budget"]), !w.has(["потрат", "spent"]), let q = numbers.first { return .budget(q.value) }
        if w.has(spendVerbs), let q = numbers.first {
            return .spend(q.value, item: spendItem(w))
        }
        if w.t.starts(with: ["не", "забыть"]) || w.t.starts(with: ["не", "забудь"]), w.t.count >= 3 {
            return .task(rest(raw, skipping: [], keepTrigger: true))
        }
        let taskTriggers: [[String]] = [["добавь", "в", "задачи"], ["добавь", "в", "список", "задач"], ["запиши", "в", "задачи"], ["в", "задачи"],
                                        ["add", "to", "tasks"], ["добавь", "задачу"], ["добавить", "задачу"], ["создай", "задачу"], ["новая", "задача"], ["задача"], ["задачу"],
                                        ["напомни"], ["напомнить"], ["add", "a", "task"], ["add", "task"], ["new", "task"], ["task"], ["remind", "me", "to"],
                                        ["remind", "me"], ["todo"]]
        for trigger in taskTriggers where w.t.starts(with: trigger) {
            return .task(rest(raw, skipping: trigger, keepTrigger: false))
        }
        for verb in ["купить", "позвонить", "заказать", "вызвать", "привезти", "оплатить", "проверить", "buy", "call", "order"] where w.t.first == verb && w.t.count >= 2 {
            return .task(rest(raw, skipping: [], keepTrigger: true))
        }
        let noteTriggers: [[String]] = [["запиши", "в", "журнал"], ["запись", "в", "журнал"], ["добавь", "в", "журнал"], ["в", "журнал"], ["запиши"],
                                        ["запись"], ["заметка"], ["отметь"], ["журнал"], ["note"], ["log"], ["write", "down"]]
        for trigger in noteTriggers where w.t.starts(with: trigger) && w.t.count > trigger.count {
            return .note(rest(raw, skipping: trigger, keepTrigger: false))
        }
        return nil
    }

    /// «Надо купить клей», «нужно вызвать электрика» — задача, если это не команда.
    static func fallbackTask(_ raw: String, _ w: AssistantWords) -> AssistantCommand? {
        guard let first = w.t.first, ["надо", "нужно", "need"].contains(first), w.t.count >= 2 else { return nil }
        return .task(rest(raw, skipping: [], keepTrigger: true))
    }

    /// Текст задачи или записи из исходной фразы (регистр сохраняется), без вежливых слов и слова‑команды.
    static func rest(_ raw: String, skipping trigger: [String], keepTrigger: Bool) -> String {
        let original = raw.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
        func fold(_ s: String) -> String {
            s.lowercased().replacingOccurrences(of: "ё", with: "е").trimmingCharacters(in: .punctuationCharacters.union(.symbols))
        }
        let skip: Set<String> = ["пожалуйста", "ну", "слушай", "давай", "а", "можешь", "please", "hey", "ok", "окей", "эй", "мне", "так"]
        var i = 0
        while i < original.count, skip.contains(fold(original[i])) { i += 1 }
        if !keepTrigger {
            var k = 0
            while i < original.count, k < trigger.count, fold(original[i]) == trigger[k] { i += 1; k += 1 }
        }
        var text = original[i...].joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        if text.isEmpty { text = raw.trimmingCharacters(in: .whitespacesAndNewlines) }
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    // MARK: Справка и вопросы

    static func helpTopic(_ w: AssistantWords) -> String? {
        let topics: [(String, [String])] = [("скан", ["скан", "сканир", "отсканир", "лидар", "lidar", "обмер", "scan"]), ("рулетка", ["рулетк", "измер", "мерит", "tape", "measur"]),
                                            ("студия", ["студи", "studio", "мебел", "furniture"]), ("смета", ["смет", "estimate", "quote"]),
                                            ("дизайн", ["дизайн", "design", "рендер", "render"]), ("калькулятор", ["калькулятор", "посчита", "расч", "calculat"]),
                                            ("бюджет", ["бюджет", "трат", "budget", "spend"]), ("голос", ["голос", "помощник", "voice", "assistant"]),
                                            ("дом", ["дом", "house"])]
        return topics.first { _, stems in w.has(stems) }?.0
    }

    static func help(_ w: AssistantWords) -> String?? {
        if w.has(["помощь", "справк", "инструкц", "научи", "обучени", "подсказк", "туториал", "tutorial", "instruction", "guide", "faq"])
            || w.word(["help", "помоги", "помогите"]) && w.t.count <= 3 {
            return .some(helpTopic(w))
        }
        if w.phrase("что ты умеешь") || w.phrase("что умеешь") || w.phrase("что ты можешь") || w.phrase("what can you do") || w.phrase("what do you do") {
            return .some(nil)
        }
        let first = w.t.first ?? ""
        if first == "как" || first == "how" {
            let actions = ["скан", "сканир", "отсканир", "пользова", "работа", "измер", "мерит", "начат", "открыть", "открою", "найти", "поставить",
                           "scan", "use", "measure", "start", "open", "find"]
            if w.t.count <= 6, w.has(actions), !w.has(["выбра", "лучше", "choose", "better", "стоит", "cost"]) {
                let rest = AssistantWords(Array(w.t.dropFirst()))
                return .some(helpTopic(rest) ?? helpTopic(w))
            }
        }
        return nil
    }

    /// Фразы‑вопросы, которые на самом деле — функции приложения.
    static func questionFeature(_ w: AssistantWords) -> String? {
        if w.all(["сколько", "стоит", "дизайн"]) || w.all(["how", "much", "design"]) { return "market" }
        if w.all(["можно", "строит"]) && w.has(["участ", "земл", "дом"]) || w.all(["can", "build"]) && w.has(["plot", "land", "parcel"]) { return "parcel" }
        return nil
    }

    static func looksLikeQuestion(_ w: AssistantWords, raw: String) -> Bool { raw.contains("?") || isQuestion(w) }

    static func isQuestion(_ w: AssistantWords) -> Bool {
        guard let first = w.t.first else { return false }
        let second = w.t.count > 1 ? w.t[1] : ""
        let costWords = ["стоит", "стоят", "стоить", "стоимост", "цена", "cost", "price"]
        if first == "сколько" || (first == "how" && ["much", "many"].contains(second)) {
            if w.has(costWords) || w.has(["сохнет", "времени", "дней", "длится", "ждать", "long", "time"]) { return true }
            let hasKind = calcKind(w) != nil
            let hasAmount = !AssistantText.quantities(Array(w.t.dropFirst())).isEmpty || w.has(["нужн", "надо", "уйдет", "купить", "расход", "мешк", "банк", "упаков", "need"])
            return !(hasKind && hasAmount)
        }
        let ru = ["почему", "зачем", "какой", "какая", "какое", "какие", "каких", "каким", "какую", "где", "когда", "кто", "чем", "что", "чего", "отчего",
                  "куда", "откуда", "сколько"]
        let enq = ["what", "how", "why", "which", "where", "when", "who", "is", "are", "should", "does", "do", "will", "whats", "what's", "can", "could"]
        if ru.contains(first) || enq.contains(first) { return true }
        if first == "как" { return true }
        if ["можно", "нужно", "надо", "стоит", "правда", "реально", "есть"].contains(first) && second == "ли" { return true }
        if second == "ли" { return true }
        if w.word(["лучше", "better"]) && w.word(["или", "or"]) { return true }
        return false
    }

    // MARK: Части фразы

    /// Часть фразы — только комната («и в кабинете»): повторить последний шаг «поставь» или отделку для неё.
    static func repeatInRoom(_ w: AssistantWords, _ last: AssistantGroup, _ ctx: AssistantContext) -> AssistantGroup? {
        let glue: Set<String> = ["в", "во", "на", "для", "тоже", "также", "еще", "и", "in", "the", "to", "too", "also"]
        let words = w.t.filter { !glue.contains($0) }
        guard !words.isEmpty, words.count <= 2, let room = AssistantRules.room(AssistantWords(words), ctx, exclude: []),
              words.allSatisfy({ AssistantRules.room(AssistantWords([$0]), ctx, exclude: []) != nil }),
              let previous = last.result.commands.last else { return nil }
        let command: AssistantCommand
        switch previous {
        case .studio(.finish(let surface, let query, let r)) where r != nil && r != room: command = .studio(.finish(surface: surface, query: query, room: room))
        case .studio(.add(let kind, let r, let near)) where r != nil && r != room: command = .studio(.add(kind: kind, room: room, near: near))
        default: return nil
        }
        var after = last.result.after
        if case .studio(.add) = command { after.lastRoom = room }
        return AssistantGroup(text: w.text, before: last.result.after, result: AssistantSegment(commands: [command], confidence: last.result.confidence, after: after))
    }

    static func segment(_ w: AssistantWords, _ ctx: AssistantContext, _ state: AssistantState) -> AssistantSegment? {
        guard !w.t.isEmpty else { return nil }
        var after = state
        func done(_ c: AssistantCommand, _ conf: Double, verb: String? = nil, also extra: [AssistantCommand] = []) -> AssistantSegment {
            after.lastVerb = verb
            for c in [c] + extra {
                if case .studio = c { after.studioActive = true }
                if case .openStudio = c { after.studioActive = true }
                if case .studio(.add(_, let room, _)) = c { after.lastVerb = "add"; if let room { after.lastRoom = room } }
            }
            return AssistantSegment(commands: [c] + extra, confidence: conf, after: after)
        }
        if isDemo(w) { return done(.openDemo, 0.9) }
        if let id = featureA(w) { return done(.openFeature(id), 0.9) }
        if let scanned = AssistantRules.scan(w, studioActive: state.studioActive) { return done(scanned, 0.9) }
        if let calc = calculator(w) { return done(calc.0, calc.1) }
        if let studio = studioCommand(w, ctx, state) {
            // «Покажи третий этаж в 3D», «поставь диван на второй этаж» — этаж и ещё одна команда в одной части.
            if case .level = studio.0, let used = levelWords(w) {
                let restWords = AssistantWords(w.t.enumerated().filter { !used.contains($0.offset) }.map { $0.element })
                if let second = studioCommand(restWords, ctx, state), second.0 != studio.0 {
                    return done(.studio(studio.0), min(studio.1, second.1), verb: second.2, also: [.studio(second.0)])
                }
                if let spokenMode = mode(restWords) { return done(.studio(studio.0), studio.1, also: [.studio(.mode(spokenMode))]) }
            }
            return done(.studio(studio.0), studio.1, verb: studio.2)
        }
        if let open = studioOpen(w, ctx) { return done(open, 0.85) }
        if w.has(["студи", "studio"]) { return done(.openFeature("studio"), 0.9) }
        if let spokenMode = AssistantRules.mode(w) { return done(.studio(.mode(spokenMode)), w.t.count <= 4 ? 0.9 : 0.75) }
        if let spokenTab = AssistantRules.tab(w) { return done(.openTab(spokenTab), 0.9) }
        if let id = featureB(w) { return done(.openFeature(id), 0.85) }
        return nil
    }

    static func isDemo(_ w: AssistantWords) -> Bool {
        w.word(["пример", "примеры", "примера", "примером", "демо", "демку", "демка", "демонстрацию", "demo", "example", "sample", "showcase"])
            || w.phrase("дом в соснах") || w.has(["сосн"]) && w.has(["дом"]) || w.phrase("house in the pines") || w.phrase("pines house")
    }

    static let featuresA: [(String, [[String]])] = [
        ("houseRooms", [["собер", "дом"], ["собра", "дом"], ["дом", "из", "комнат"], ["объедин", "комнат"], ["сосканир", "комнат", "дом"],
                        ["house", "from", "rooms"], ["assemble", "house"], ["merge", "rooms"]]),
        ("docs", [["чертеж"], ["смет", "документ"], ["смет", "pdf"], ["blueprint"], ["drawing"], ["estimate", "document"]]),
        ("houseEstimate", [["смет", "дом"], ["дом", "под", "ключ"], ["house", "estimate"], ["estimate", "house"], ["turnkey"]]),
        ("fullEstimate", [["типов", "смет"], ["смет", "площад"], ["примерн", "смет"], ["rough", "estimate"], ["estimate", "area"]]),
        ("quoteCheck", [["провер", "смет"], ["смет", "подрядчик"], ["переплат"], ["check", "quote"], ["quote", "check"], ["contractor", "quote"]]),
        ("metal", [["металл"], ["навес"], ["ангар"], ["каркас"], ["metal"], ["carport"], ["hangar"]]),
        ("market", [["цен", "дизайн"], ["стоимост", "дизайн"], ["price", "design"], ["design", "cost"]]),
        ("roomMaterials", [["материал", "комнат"], ["materials", "room"]]),
        ("count", [["счет", "фото"], ["посчита", "фото"], ["сосчита", "фото"], ["сколько", "пачк"], ["торц"], ["count", "photo"]]),
        ("lidarAcceptance", [["приемк", "лидар"], ["приемк", "lidar"], ["приемк", "скан"], ["свер", "проект"], ["отклонен", "проект"], ["as", "built"], ["lidar", "acceptance"]]),
        ("reel", [["видео", "клиент"], ["ролик", "клиент"], ["сделай", "ролик"], ["ролик", "рилс"], ["видео", "рилс"], ["reels"], ["client", "video"]]),
        ("siri", [["сири"], ["siri"], ["виджет"], ["widget"], ["быстр", "команд"], ["shortcut"]]),
        ("purchase", [["закупк"], ["список", "покуп"], ["штрихкод"], ["штрих", "код"], ["barcode"], ["shopping"], ["purchas"]]),
        ("receipt", [["чек"], ["receipt"]]),
        ("acceptance", [["приемк"], ["прием", "ремонт"], ["принять", "ремонт"], ["дефект"], ["ровност"], ["acceptance"], ["inspection"], ["defect"]]),
        ("design", [["дизайн", "фото"], ["стил", "комнат"], ["нов", "стил"], ["редизайн"], ["design", "photo"], ["restyle"], ["redesign"]]),
        ("roomDesign", [["дизайн", "скан"], ["дизайн", "проект"], ["design", "project"], ["design", "scan"]]),
        ("photoRoom", [["размер", "фото"], ["комнат", "по", "фото"], ["обмер", "фото"], ["нет", "iphone"], ["без", "лидар"], ["room", "photo"], ["measure", "photo"]]),
        ("apartment", [["квартир", "целик"], ["вс", "квартир"], ["план", "квартир"], ["whole", "apartment"], ["apartment", "plan"], ["all", "rooms"]]),
        ("facade", [["фасадиучасток"], ["фасад", "фото"], ["визуализ", "дом"], ["ландшафт"], ["facade", "photo"], ["landscap"], ["exterior", "render"]]),
        ("parcel", [["участ"], ["егрн"], ["кадастр"], ["parcel"], ["plot"], ["land", "registry"]]),
        ("live360", [["360"], ["панорам"], ["живой", "рендер"], ["живого", "рендер"], ["panoram"], ["live", "render"]]),
        ("walk", [["кинопрогулк"], ["кинопрогул"], ["фильм", "квартир"], ["cinematic", "walk"], ["movie", "walk"], ["film", "walk"]]),
        ("finish", [["примерк"], ["примерь"], ["примерит"], ["примерять"], ["обо", "фото"], ["краск", "фото"], ["отделк", "фото"], ["try", "finish"],
                    ["try", "paint"], ["try", "wallpaper"], ["try", "on"]]),
        ("materials", [["сво", "материал"], ["мои", "материал"], ["мой", "материал"], ["сво", "товар"], ["usdz"], ["glb"], ["my", "material"], ["own", "material"]]),
        ("project", [["этап", "ремонт"], ["этапы"], ["stages"]]),
    ]

    static func featureA(_ w: AssistantWords) -> String? {
        for (id, alternatives) in featuresA where alternatives.contains(where: { w.all($0) }) {
            if id == "receipt", !w.word(["чек", "чека", "чеки", "чеком", "чеков", "чеку", "receipt", "receipts"]) { continue }
            if id == "live360", w.has(["поверн", "разверн", "rotate", "turn"]) { continue }
            return id
        }
        return nil
    }

    static func featureB(_ w: AssistantWords) -> String? {
        if w.has(["студи", "studio"]) { return "studio" }
        if w.has(["калькулятор", "calculator"]) { return "calculators" }
        if w.has(["помощник", "assistant", "гермес", "hermes"]) && w.t.count <= 3 { return "helper" }
        if w.word(["скан", "сканер"]) { return "scan" }
        return nil
    }

    // MARK: Скан и рулетка

    static func scan(_ w: AssistantWords, studioActive: Bool) -> AssistantCommand? {
        let scanVerbs = ["скан", "сканир", "отскан", "проскан", "лидар", "обмер", "обойди", "обойти", "scan", "lidar"]
        if w.all(["3d", "фото"]) || w.has(["фотоскан", "фото3d"]) || w.all(["объем", "куч"]) || w.has(["предмет"]) && w.has(["3d", "скан", "сканир", "отсканир", "фото"])
            || w.all(["photo", "3d"]) || w.all(["object", "scan"]) || w.all(["3d", "копи"]) || w.all(["3d", "copy"]) {
            return .scan(.photo)
        }
        if w.has(scanVerbs) || w.phrase("3d обмер") {
            if w.has(["дом", "house", "крыш", "кровл", "roof", "здани", "building", "коттедж"]) { return .scan(.house) }
            if w.has(["рулетк", "tape"]) { return .scan(.ar) }
            if w.has(["предмет", "object", "мебел"]) { return .scan(.photo) }
            if w.has(["дизайн", "design"]) { return nil }
            return .scan(.room)
        }
        if !studioActive, w.has(["рулетк", "измер", "замер", "померь", "померя", "померить", "линейк", "tape", "measur", "ruler"]) || w.phrase("ar рулетка") {
            if w.has(["площад", "сколько", "посчита"]) && calcKind(w) != nil { return nil }
            return .scan(.ar)
        }
        return nil
    }

    // MARK: Калькуляторы

    static let calcKinds: [(String, [String])] = [
        ("tiles", ["плитк", "плиточн", "кафел", "керамогранит", "мозаик", "tile", "tiles", "tiling"]),
        ("screed", ["стяжк", "наливн", "наливного", "screed", "self-level"]),
        ("plaster", ["штукатур", "plaster"]),
        ("paint", ["краск", "покрас", "окрас", "краси", "paint"]),
        ("drywall", ["гипсокартон", "гкл", "гипсокартона", "drywall", "plasterboard", "gypsum"]),
        ("insulation", ["утепл", "минват", "пенопласт", "пеноплекс", "insulat", "минеральн"]),
        ("strip", ["ленточн", "ленту", "лента", "ленты", "strip"]),
        ("piles", ["сва", "pile", "piles"]),
        ("slab", ["фундаментн", "монолитн", "slab"]),
        ("rebar", ["арматур", "rebar", "reinforc"]),
        ("masonry", ["кладк", "блок", "кирпич", "газобетон", "газоблок", "пеноблок", "brick", "block", "masonry"]),
        ("roof", ["кровл", "крыш", "черепиц", "металлочерепиц", "roof"]),
        ("fence", ["забор", "профнастил", "огражден", "fence"]),
        ("concreteMix", ["бетон", "цемент", "замес", "concrete", "cement"]),
    ]

    static func calcKind(_ w: AssistantWords) -> String? {
        for (kind, stems) in calcKinds {
            if kind == "piles" { if w.word(["свая", "сваи", "свай", "сваю", "сваями", "сваях", "pile", "piles"]) { return kind } else { continue } }
            if kind == "strip" { if w.has(["ленточн", "strip"]) || w.has(["лент"]) && w.has(["фундамент", "foundation"]) { return kind } else { continue } }
            if w.has(stems) { return kind }
            if kind == "slab", w.word(["плита", "плиту", "плиты", "плитой", "плиты"]) && w.has(["фундамент", "бетон", "монолит"]) || w.all(["slab"]) { return kind }
        }
        if w.has(["фундамент", "foundation"]) { return "slab" }
        if w.word(["плита", "плиту", "плиты"]) { return "slab" }
        return nil
    }

    /// Поля калькуляторов — ровно как в CalculationKind.fields (Core/Calculator.swift), с единицами этих полей.
    static let calcFields: [String: [(key: String, unit: String)]] = [
        "slab": [("length", "m"), ("width", "m"), ("thickness", "mm")],
        "strip": [("length", "m"), ("width", "mm"), ("height", "mm")],
        "piles": [("count", "pcs"), ("height", "m"), ("diameter", "mm")],
        "masonry": [("length", "m"), ("height", "m")],
        "screed": [("area", "m2"), ("thickness", "mm")],
        "plaster": [("area", "m2"), ("thickness", "mm")],
        "paint": [("area", "m2"), ("layers", "layer")],
        "tiles": [("area", "m2")],
        "rebar": [("count", "pcs"), ("length", "m"), ("diameter", "mm")],
        "roof": [("length", "m"), ("width", "m"), ("angle", "deg")],
        "concreteMix": [("volume", "m3")],
        "drywall": [("area", "m2"), ("layers", "layer")],
        "insulation": [("area", "m2"), ("thickness", "mm")],
        "fence": [("length", "m"), ("height", "m")],
    ]
    static let areaKinds: Set<String> = ["tiles", "paint", "screed", "plaster", "drywall", "insulation"]
    /// В этих калькуляторах «толщина 5» без единиц — сантиметры.
    static let centimeterKinds: Set<String> = ["screed", "slab", "insulation", "strip"]

    static func convert(_ value: Double, from unit: String?, to target: String, kind: String, key: String) -> Double {
        switch target {
        case "mm":
            switch unit {
            case "mm": return value
            case "cm": return value * 10
            case "m": return value * 1000
            default:
                // «ширина 0,4», «высота 1,5» без единиц — метры; целое до 60 в «сантиметровых» калькуляторах — сантиметры.
                if value < 1 || value < 3 && value.rounded() != value && key != "thickness" && key != "diameter" { return value * 1000 }
                return centimeterKinds.contains(kind) && key != "diameter" && value <= 60 ? value * 10 : value
            }
        case "m":
            switch unit {
            case "cm": return value / 100
            case "mm": return value / 1000
            default: return value
            }
        default: return value
        }
    }

    static func calculator(_ w: AssistantWords) -> (AssistantCommand, Double)? {
        guard let kind = calcKind(w), let fields = calcFields[kind] else { return nil }
        let quantities = AssistantText.quantities(w.t).filter { !["rub", "pct", "hour", "l"].contains($0.unit ?? "") }
        let hasVerb = w.has(calcVerbs) || w.has(["нужно", "надо", "need"])
        guard hasVerb || !quantities.isEmpty else { return nil }
        if w.has(addVerbs) && !hasVerb { return nil }
        // «Сделай пол из плитки 60 на 60» — отделка поверхности, а не расчёт.
        if !hasVerb, surface(w) != nil, finishQuery(w) != nil, w.has(finishVerbs) { return nil }
        var values: [String: Double] = [:]
        let units = Dictionary(fields.map { ($0.key, $0.unit) }, uniquingKeysWith: { a, _ in a })
        var used = Set<Int>()
        func put(_ key: String, _ value: Double, _ unit: String?) {
            guard let target = units[key], values[key] == nil else { return }
            values[key] = convert(value, from: unit, to: target, kind: kind, key: key)
        }
        // 1. «3 на 4»
        for (n, q) in quantities.enumerated() {
            guard let second = q.second else { continue }
            if areaKinds.contains(kind) {
                let a = convert(q.value, from: q.unit == "m2" ? "m" : q.unit, to: "m", kind: kind, key: "length")
                let b = convert(second, from: q.unit == "m2" ? "m" : q.unit, to: "m", kind: kind, key: "length")
                if values["area"] == nil { values["area"] = a * b; used.insert(n) }
            } else {
                let keys = fields.map(\.key).filter { units[$0] == "m" }
                if keys.count >= 2 { put(keys[0], q.value, q.unit); put(keys[1], second, q.unit); used.insert(n) }
            }
        }
        // 2. Подписанные: «толщиной 5 см», «длина 10»
        for (n, q) in quantities.enumerated() where !used.contains(n) {
            guard var label = q.label else { continue }
            if kind == "piles", label == "length" { label = "height" }
            guard units[label] != nil else { continue }
            put(label, q.value, q.unit); used.insert(n)
        }
        // 3. По единице: м², м³, градусы, штуки, слои; мм и см — в первое поле в миллиметрах.
        for (n, q) in quantities.enumerated() where !used.contains(n) {
            let byUnit: String?
            switch q.unit {
            case "m2": byUnit = units["area"] != nil ? "area" : nil
            case "m3": byUnit = units["volume"] != nil ? "volume" : nil
            case "deg": byUnit = units["angle"] != nil ? "angle" : nil
            case "pcs": byUnit = units["count"] != nil ? "count" : nil
            case "layer": byUnit = units["layers"] != nil ? "layers" : nil
            case "mm", "cm":
                byUnit = kind == "rebar" && q.unit == "mm" ? "diameter" : fields.first { $0.unit == "mm" && values[$0.key] == nil }?.key
            default: byUnit = nil
            }
            if let key = byUnit, values[key] == nil { put(key, q.value, q.unit); used.insert(n) }
        }
        // 4. Остальное — по порядку главных полей калькулятора.
        for (n, q) in quantities.enumerated() where !used.contains(n) {
            if areaKinds.contains(kind), values["area"] == nil, q.unit == "m" || q.unit == nil || q.unit == "m2" { values["area"] = q.value; continue }
            let free = fields.filter { values[$0.key] == nil }
            let field: (key: String, unit: String)?
            switch q.unit {
            case "m": field = free.first { $0.unit == "m" }
            case "cm", "mm": field = free.first { $0.unit == "mm" } ?? free.first { $0.unit == "m" }
            case nil: field = free.first { !($0.unit == "pcs" && q.value.rounded() != q.value) && $0.unit != "layer" }
            default: field = nil
            }
            if let field { put(field.key, q.value, q.unit) }
        }
        values = values.filter { $0.value > 0 }
        return (.calculator(kind: kind, values: values), hasVerb || !values.isEmpty ? 0.9 : 0.75)
    }

    // MARK: Студия

    static let furniture: [(String, [String], Bool)] = [ // kind, слова, true — точное слово (иначе префикс)
        ("desk", ["рабочий стол", "рабочего стола", "письменный стол", "компьютерный стол", "рабочее место", "desk", "workstation"], true),
        ("washer", ["стиральн", "стиралк", "washer", "washing"], false),
        ("appliance", ["посудомо", "холодильник", "духовк", "микроволн", "fridge", "refrigerator", "stove", "oven", "dishwasher", "cooker"], false),
        ("appliance", ["плита", "плиту", "плиты", "плитой", "варочную", "варочная"], true),
        ("sofa", ["диван", "софа", "софу", "sofa", "couch"], false),
        ("bed", ["кроват", "кроватк", "bed"], false),
        ("chair", ["стул", "кресл", "табурет", "chair", "armchair", "stool"], false),
        ("table", ["стол", "стола", "столу", "столом", "столе", "столы", "столик", "столика", "столиком", "table", "tables"], true),
        ("storage", ["шкаф", "комод", "стеллаж", "полк", "тумб", "гардероб", "wardrobe", "shelf", "shelves", "cabinet", "dresser", "closet", "bookcase"], false),
        ("toilet", ["унитаз", "toilet"], false),
        ("sink", ["раковин", "умывальник", "мойк", "sink", "basin"], false),
        ("shower", ["душ", "душевую", "душевая", "душевой", "душем", "shower"], true),
        ("bathtub", ["ванна", "ванну", "ванночку", "bathtub", "bath", "tub"], true),
        ("mirror", ["зеркал", "mirror"], false),
        ("plant", ["растени", "цветок", "цветы", "фикус", "пальм", "plant", "plants"], false),
        ("light", ["ламп", "люстр", "светильник", "торшер", "lamp", "chandelier", "sconce"], false),
        ("light", ["бра"], true),
        ("tv", ["телевизор", "тв", "tv", "television", "телик"], false),
        ("decor", ["ковер", "ковр", "картин", "ваз", "декор", "подушк", "rug", "carpet", "painting", "decor", "vase", "picture"], false),
        ("kitchen", ["кухонный гарнитур", "кухонного гарнитура", "гарнитур", "кухню", "кухня", "kitchen"], true),
    ]

    /// Вид мебели и номера слов, которые его назвали.
    static func furnitureKind(_ w: AssistantWords) -> (String, Set<Int>)? {
        for (kind, words, exact) in furniture {
            for word in words {
                let parts = word.split(separator: " ").map(String.init)
                if parts.count > 1 {
                    for i in 0..<max(0, w.t.count - parts.count + 1) where (0..<parts.count).allSatisfy({ w.t[i + $0] == parts[$0] }) {
                        return (kind, Set(i..<(i + parts.count)))
                    }
                    continue
                }
                for (i, t) in w.t.enumerated() {
                    let latin = word.unicodeScalars.first.map { $0.isASCII } ?? false
                    let hit = exact ? t == word : latin ? (t == word || t == word + "s" || t == word + "es") : t.hasPrefix(word)
                    guard hit else { continue }
                    if kind == "kitchen" || kind == "bathtub" {
                        if i > 0, ["в", "на", "во", "in", "the"].contains(w.t[i - 1]) && !(kind == "kitchen" && w.t[i - 1] == "the" && w.has(addVerbs)) { continue }
                        if kind == "kitchen", !w.has(addVerbs) { continue }
                    }
                    if kind == "table", t == "столе", i > 0, ["на"].contains(w.t[i - 1]) { continue }
                    return (kind, [i])
                }
            }
        }
        return nil
    }

    static let roomStems: [(String, [String])] = [
        ("гостин", ["гостин"]), ("спальн", ["спальн"]), ("кухн", ["кухн"]), ("ванн", ["ванн"]), ("туалет", ["туалет"]), ("санузел", ["санузел", "санузл"]),
        ("прихож", ["прихож"]), ("коридор", ["коридор"]), ("детск", ["детск"]), ("кабинет", ["кабинет"]), ("балкон", ["балкон"]), ("лоджи", ["лоджи"]),
        ("столов", ["столов"]), ("гардеробн", ["гардеробн"]), ("холл", ["холл"]), ("мансард", ["мансард"]), ("террас", ["террас"]), ("веранд", ["веранд"]),
        ("прачечн", ["прачечн"]),
        ("living", ["living", "lounge"]), ("bedroom", ["bedroom"]), ("kitchen", ["kitchen"]), ("bathroom", ["bathroom", "washroom"]),
        ("hall", ["hall", "hallway", "corridor"]), ("kids", ["kids", "nursery"]), ("office", ["office", "study"]), ("dining", ["dining"]),
    ]

    /// Комната: «здесь» — текущая; иначе из названий комнат проекта (по основе), иначе основа известного слова.
    static func room(_ w: AssistantWords, _ ctx: AssistantContext, exclude: Set<Int>) -> String? {
        if w.word(["здесь", "тут", "сюда", "here"]) || w.phrase("этой комнате") || w.phrase("эту комнату") || w.phrase("этой комнаты")
            || w.phrase("this room") || w.phrase("текущей комнате") {
            return ctx.currentRoom
        }
        let candidates = w.t.enumerated().filter { !exclude.contains($0.offset) && $0.element.count >= 3 }
        for name in ctx.roomNames {
            let stems = AssistantText.tokens(AssistantText.normalize(name)).filter { $0.count >= 3 }.map(AssistantText.stem)
            for (_, t) in candidates where !isNoiseForNames(t) {
                let s = AssistantText.stem(t)
                if stems.contains(where: { $0 == s || ($0.count >= 4 && s.count >= 4 && ($0.hasPrefix(s) || s.hasPrefix($0))) }) { return name }
            }
        }
        for (i, t) in w.t.enumerated() where !exclude.contains(i) {
            if ["зал", "зале", "зала", "залу", "залом"].contains(t) { return "зал" }
            for (canonical, stems) in roomStems where stems.contains(where: { t.hasPrefix($0) }) {
                if canonical == "столов", t.hasPrefix("столовую") == false && t.hasPrefix("столов") == false { continue }
                return canonical
            }
        }
        return nil
    }

    static func isNoiseForNames(_ t: String) -> Bool {
        ["поставь", "добавь", "открой", "покажи", "комнат", "комната", "комнату", "комнате", "room", "stand"].contains(t) || t.hasPrefix("комнат")
    }

    static func anchor(_ w: AssistantWords) -> String? {
        if w.has(["окн", "окош", "window"]) { return "window" }
        if w.has(["двер", "вход", "door", "entrance"]) { return "door" }
        if w.has(["центр", "середин", "посередин", "center", "centre", "middle"]) { return "center" }
        if w.has(["стен", "wall"]) { return "wall" }
        return nil
    }

    static let surfaces: [(AssistantSurface, [String], Bool)] = [
        (.skirting, ["плинтус", "skirting", "baseboard"], false),
        (.ceiling, ["потол", "ceiling"], false),
        (.floor, ["пол", "пола", "полу", "полом", "полы", "полов", "полах", "floor", "floors", "flooring"], true),
        (.walls, ["стен", "wall"], false),
    ]

    static let materials: [(String, String)] = [
        ("микроцемент", "микроцемент"), ("керамогранит", "керамогранит"), ("дуб", "дуб"), ("ясен", "ясень"), ("орех", "орех"), ("сосн", "сосна"),
        ("мрамор", "мрамор"), ("бетон", "бетон"), ("плитк", "плитка"), ("кафел", "плитка"), ("ламинат", "ламинат"), ("паркет", "паркет"),
        ("дерев", "дерево"), ("камен", "камень"), ("кирпич", "кирпич"), ("штукатур", "штукатурка"), ("линолеум", "линолеум"), ("винил", "винил"),
        ("ковролин", "ковролин"), ("краск", "краска"), ("гранит", "гранит"), ("травертин", "травертин"), ("терраццо", "терраццо"),
        ("oak", "oak"), ("walnut", "walnut"), ("marble", "marble"), ("concrete", "concrete"), ("tile", "tile"), ("wood", "wood"),
        ("laminate", "laminate"), ("parquet", "parquet"), ("stone", "stone"), ("brick", "brick"), ("wallpaper", "wallpaper"), ("plaster", "plaster"),
    ]
    static let colors: [(String, String)] = [
        ("бел", "белый"), ("серы", "серый"), ("сера", "серый"), ("серо", "серый"), ("серу", "серый"), ("черн", "черный"), ("беж", "бежевый"),
        ("зелен", "зеленый"), ("син", "синий"), ("голуб", "голубой"), ("красн", "красный"), ("желт", "желтый"), ("корич", "коричневый"),
        ("розов", "розовый"), ("оливк", "оливковый"), ("графит", "графит"), ("терракот", "терракотовый"), ("мятн", "мятный"), ("песочн", "песочный"),
        ("white", "white"), ("grey", "grey"), ("gray", "grey"), ("black", "black"), ("beige", "beige"), ("green", "green"), ("blue", "blue"),
        ("red", "red"), ("yellow", "yellow"), ("brown", "brown"), ("pink", "pink"), ("olive", "olive"),
    ]
    static let finishVerbs = ["покрас", "перекрас", "окрас", "сделай", "сделать", "поменя", "смени", "замени", "положи", "постели", "оклей", "отдела",
                              "выложи", "застели", "постелить", "paint", "make", "change", "set", "lay", "use", "switch", "pick", "выбери", "хочу"]

    static func surface(_ w: AssistantWords) -> AssistantSurface? {
        for (surface, words, exact) in surfaces where exact ? w.word(words) : w.has(words) { return surface }
        if w.has(["ламинат", "паркет", "линолеум", "ковролин", "laminate", "parquet"]) { return .floor }
        if w.word(["обои", "обоями", "обоев", "wallpaper"]) { return .walls }
        return nil
    }

    static func finishQuery(_ w: AssistantWords) -> String? {
        if w.word(["обои", "обоями", "обоев"]) { return "обои" }
        for (stem, canonical) in materials where w.has([stem]) {
            if stem == "дуб", !w.t.contains(where: { $0.hasPrefix("дуб") && !$0.hasPrefix("дубл") }) { continue }
            return canonical
        }
        for (stem, canonical) in colors {
            if stem == "син", !w.t.contains(where: { $0.hasPrefix("син") && $0.count <= 7 }) { continue }
            if stem == "бел", !w.t.contains(where: { $0.hasPrefix("бел") && $0.count <= 7 }) { continue }
            if w.has([stem]) { return canonical }
        }
        return nil
    }

    /// Слова, которыми назван этаж («на второй этаж», «на 2 этаже»), — чтобы разобрать остаток части.
    static func levelWords(_ w: AssistantWords) -> Set<Int>? {
        guard level(w) != nil, let i = w.index(["этаж", "floor", "level", "storey", "story"]) else { return nil }
        var used: Set<Int> = [i]
        for k in [i - 1, i + 1, i - 2, i + 2] where k >= 0 && k < w.t.count {
            if AssistantText.readNumber(w.t, k) != nil || ["перв", "втор", "трет", "четверт", "пят", "first", "second", "third", "fourth", "fifth", "ground", "upper",
                                                          "цокол", "нижн", "верхн"].contains(where: { w.t[k].hasPrefix($0) }) {
                used.insert(k)
                if k > 0, ["на", "в", "во", "on", "to", "the"].contains(w.t[k - 1]) { used.insert(k - 1) }
                if k > 1, w.t[k - 1] == "the", ["on", "to"].contains(w.t[k - 2]) { used.insert(k - 2) }
                break
            }
        }
        return used
    }

    static func level(_ w: AssistantWords) -> Int? {
        guard let i = w.index(["этаж", "floor", "level", "storey", "story"]) else { return nil }
        let ordinals: [(String, Int)] = [("перв", 1), ("втор", 2), ("трет", 3), ("четверт", 4), ("пят", 5), ("first", 1), ("ground", 1), ("second", 2),
                                         ("upper", 2), ("third", 3), ("fourth", 4), ("fifth", 5), ("цокол", 1), ("нижн", 1), ("верхн", 2)]
        for k in [i - 1, i + 1, i - 2, i + 2] where k >= 0 && k < w.t.count {
            if let o = ordinals.first(where: { w.t[k].hasPrefix($0.0) }) { return o.1 }
            if let (v, _) = AssistantText.readNumber(w.t, k), v >= 1, v <= 20, v.rounded() == v { return Int(v) }
        }
        if w.t[i] == "floor" { return nil }
        return nil
    }

    static func daylight(_ w: AssistantWords) -> Double? {
        let quantities = AssistantText.quantities(w.t)
        for q in quantities where q.second == nil {
            let nextWord = q.end < w.t.count ? w.t[q.end] : ""
            let after = q.unit == "hour" ? nextWord : (q.end < w.t.count ? w.t[q.end] : "")
            let hasHour = q.unit == "hour" || ["вечера", "дня", "утра", "ночи", "pm", "am"].contains(after)
            guard hasHour, q.value >= 0, q.value <= 24 else { continue }
            var hour = q.value
            if ["вечера", "дня", "pm"].contains(after), hour < 12 { hour += 12 }
            if after == "ночи", hour == 12 { hour = 0 }
            return hour
        }
        let named: [([String], Double, Bool)] = [
            (["рассвет", "sunrise", "dawn"], 6, false), (["закат", "sunset", "dusk"], 18, false), (["полдень", "полдня", "noon", "midday"], 12, true),
            (["вечер", "evening"], 19, false), (["утр", "morning"], 9, false), (["ночь", "ночью", "ночной", "ночное", "night"], 22, true),
            (["день", "днем", "дневной", "дневное", "дневного", "daytime", "day"], 13, true),
        ]
        for (words, hour, exact) in named where exact ? w.word(words) : w.has(words) {
            if words.first == "утр", !w.t.contains(where: { ["утро", "утром", "утренний", "утреннее", "утреннего", "утреннем"].contains($0) }) { continue }
            return hour
        }
        return nil
    }

    static func camera(_ w: AssistantWords) -> AssistantCamera? {
        if w.word(["сверху", "свысока", "top", "above", "overhead"]) || w.phrase("вид сверху") || w.phrase("bird's eye") || w.phrase("birds eye") { return .top }
        if w.phrase("от двери") || w.phrase("от входа") || w.phrase("из двери") || w.phrase("с порога") || w.phrase("от порога") || w.phrase("из прихожей")
            || w.phrase("from the door") || w.phrase("from the entrance") || w.phrase("from the doorway") { return .door }
        if w.word(["угол", "угла", "углу", "угловой", "угловую", "угловой", "corner"]) { return .corner }
        return nil
    }

    static func mode(_ w: AssistantWords) -> AssistantStudioMode? {
        if w.has(["снаружи", "фасад", "экстерьер", "outside", "exterior", "outdoor"]) || w.phrase("дом целиком") { return .outside }
        if w.word(["план", "плана", "плане", "планом", "планировку", "планировка", "2d", "plan", "чертежом", "схему", "схема"]) || w.phrase("floor plan") { return .plan }
        if w.word(["3d", "объеме", "объемно", "объемный", "внутри", "изнутри", "inside", "interior", "3д"]) { return .inside }
        return nil
    }

    static func studioCommand(_ w: AssistantWords, _ ctx: AssistantContext, _ state: AssistantState) -> (StudioCommand, Double, String?)? {
        let kind = furnitureKind(w)
        // Отмена и возврат
        if w.has(["отмени", "отменить", "отмените", "откати", "undo"]) || w.phrase("шаг назад") || w.phrase("верни как было") || w.phrase("как было") {
            return (.undo, state.studioActive ? 0.9 : 0.7, nil)
        }
        if w.word(["верни", "вернуть", "повтори", "повторить", "redo", "верните"]) && kind == nil && !w.has(["главн", "назад", "home"]) {
            return (.redo, state.studioActive ? 0.9 : 0.7, nil)
        }
        if let n = level(w) { return (.level(n), 0.9, nil) }
        if kind == nil, let hour = daylight(w) { return (.daylight(hour: hour), 0.9, nil) }
        if kind == nil, let view = AssistantRules.camera(w), !w.has(["рендер", "render"]) { return (.camera(view), w.has(["камер", "ракурс", "вид", "camera", "view", "покажи", "посмотр", "show", "look"]) ? 0.9 : 0.75, nil) }
        if w.has(["рендер", "отрендер", "фотореал", "сфотографир", "render", "snapshot"]) || w.has(["сделай", "сними", "take", "make"]) && w.has(["фото", "снимок", "кадр", "картинк", "photo", "picture", "shot"]) {
            return (.render, 0.9, nil)
        }
        if w.has(["кинотур", "видео", "ролик", "video", "movie", "film", "cinematic"]) || w.word(["кино"]) { return (.cineTour, 0.9, nil) }
        if w.has(["прогул", "пройд", "пройт", "погуля", "прогуля", "walk", "stroll"]) { return (.walk, 0.9, nil) }
        if w.has(["рулетк", "измер", "замер", "померь", "померя", "померить", "measur", "tape", "ruler", "линейк"]) { return (.measure, 0.9, nil) }
        if w.has(["поверн", "разверн", "поверт", "крутан", "крутни", "покрут", "rotate", "turn", "spin"]) {
            var degrees = AssistantText.quantities(w.t).first?.value ?? 90
            if w.has(["против", "налево", "влево", "left", "counter"]) || w.word(["минус", "minus"]) { degrees = -abs(degrees) }
            return (.rotateSelected(degrees: degrees), 0.9, nil)
        }
        if w.has(["удали", "удалить", "убери", "убрать", "delete", "remove"]) { return (.deleteSelected, 0.9, nil) }
        if w.has(["дублир", "продублир", "копи", "скопир", "дубликат", "duplicat", "copy", "clone"]) || w.phrase("еще такой же") || w.phrase("еще один такой") {
            return (.duplicateSelected, 0.9, nil)
        }
        let hasAdd = w.has(addVerbs)
        let spokenSurface = AssistantRules.surface(w)
        if let (furnitureKind, used) = kind, !(spokenSurface != nil && !hasAdd && finishQuery(w) != nil && furnitureKind == "decor") {
            var spokenRoom = AssistantRules.room(w, ctx, exclude: used)
            if spokenRoom == nil, state.lastVerb == "add" { spokenRoom = state.lastRoom }
            let near = anchor(AssistantWords(w.t.enumerated().filter { !used.contains($0.offset) }.map { $0.element }))
            let confidence = hasAdd || state.lastVerb == "add" ? 0.9 : 0.65
            return (.add(kind: furnitureKind, room: spokenRoom, near: near), confidence, "add")
        }
        if let spokenSurface {
            let query = finishQuery(w)
            let hasVerb = w.has(finishVerbs)
            guard query != nil || hasVerb else { return nil }
            let spokenRoom = AssistantRules.room(w, ctx, exclude: [])
            let skip: Set<String> = ["в", "на", "пол", "полы", "стены", "стену", "потолок", "плинтус", "the", "to", "floor", "walls", "ceiling", "make", "a", "it"]
            let text = query ?? w.t.filter { t in !finishVerbs.contains { t.hasPrefix($0) } && !skip.contains(t) && AssistantRules.room(AssistantWords([t]), ctx, exclude: []) == nil }
                .joined(separator: " ")
            return (.finish(surface: spokenSurface, query: text, room: spokenRoom), query != nil ? 0.9 : 0.65, "finish")
        }
        return nil
    }

    /// «Открой студию», «открой проект Дача», «покажи гостиную в 3D».
    static func studioOpen(_ w: AssistantWords, _ ctx: AssistantContext) -> AssistantCommand? {
        let explicitMode = mode(AssistantWords(w.t.filter { !$0.hasPrefix("студи") }))
        for name in ctx.projectNames {
            let stems = AssistantText.tokens(AssistantText.normalize(name)).filter { $0.count >= 3 }.map(AssistantText.stem)
            let hit = w.t.contains { t in
                guard t.count >= 3, !isNoiseForNames(t), !["проект", "проекта", "project", "студию", "студия", "studio"].contains(t) else { return false }
                let s = AssistantText.stem(t)
                return stems.contains { $0 == s || ($0.count >= 4 && s.count >= 4 && ($0.hasPrefix(s) || s.hasPrefix($0))) }
            }
            if hit { return .openStudio(project: name, mode: explicitMode) }
        }
        let opening = w.has(openVerbs) || w.has(["студи", "studio"])
        if opening, w.has(["студи", "studio"]) || w.has(["покажи", "show", "открой", "open", "перейди", "go"]),
           let spokenRoom = AssistantRules.room(w, ctx, exclude: []), !w.word(["здесь", "тут", "here"]) || w.has(["студи", "studio"]) {
            return .openStudio(project: spokenRoom, mode: explicitMode)
        }
        return nil
    }

    static func tab(_ w: AssistantWords) -> AssistantTab? {
        let ignorable: Set<String> = ["открой", "открыть", "покажи", "показать", "перейди", "перейти", "зайди", "зайти", "иди", "вкладку", "вкладка", "раздел",
                                      "экран", "страницу", "страница", "на", "в", "во", "мой", "мою", "мои", "назад", "вернись", "вернуться", "обратно",
                                      "open", "show", "go", "to", "the", "tab", "my", "back", "screen", "page", "me", "мне", "к", "домашний", "домашнюю"]
        let rest = w.t.filter { !ignorable.contains($0) }
        guard !rest.isEmpty, rest.count <= 2 else {
            if rest.isEmpty, w.has(["назад", "back"]) { return .home }
            return nil
        }
        let r = AssistantWords(rest)
        if r.has(["главн", "домой", "home", "main", "start"]) { return .home }
        if r.has(["смет", "estimate", "quote"]) { return .estimate }
        if r.word(["дизайн", "дизайна", "design"]) { return .design }
        if r.has(["объект", "проект", "project", "site", "ремонт"]) { return .project }
        if r.has(["профил", "настройк", "profile", "settings", "account", "аккаунт"]) || r.phrase("личный кабинет") { return .profile }
        return nil
    }

    // MARK: Итог: студия открывается до первого студийного шага, комнаты делятся между соседними шагами

    static func bestMode(_ commands: [AssistantCommand]) -> AssistantStudioMode? {
        for c in commands { if case .studio(.mode(let m)) = c { return m } }
        for c in commands {
            guard case .studio(let s) = c else { continue }
            switch s {
            case .level, .add, .deleteSelected, .duplicateSelected, .rotateSelected, .undo, .redo: return .plan
            case .measure: return .plan
            default: return .inside
            }
        }
        return nil
    }

    static func finish(_ input: [AssistantCommand], _ ctx: AssistantContext) -> [AssistantCommand] {
        var commands = input
        let hasStudioStep = commands.contains { if case .studio = $0 { return true }; return false }
        // «Открой 3D‑студию и поставь диван» — функция «студия» превращается в открытие студии.
        if hasStudioStep, let i = commands.firstIndex(of: .openFeature("studio")) {
            commands[i] = .openStudio(project: nil, mode: nil)
        }
        // Комната общая для соседних «поставь»: «поставь диван и кресло в спальне».
        var i = commands.count - 1
        while i > 0 {
            if case .studio(.add(let k, let r, let n)) = commands[i - 1], r == nil, case .studio(.add(_, let room?, _)) = commands[i] {
                commands[i - 1] = .studio(.add(kind: k, room: room, near: n))
            }
            i -= 1
        }
        guard hasStudioStep, let first = commands.firstIndex(where: { if case .studio = $0 { return true }; return false }) else { return commands }
        let best = bestMode(commands)
        if let open = commands[..<first].lastIndex(where: { if case .openStudio = $0 { return true }; return false }) {
            if case .openStudio(let project, let m) = commands[open], m == nil { commands[open] = .openStudio(project: project, mode: best) }
        } else if !ctx.studioOpen {
            commands.insert(.openStudio(project: nil, mode: best), at: first)
        } else {
            return commands
        }
        // Первый шаг «режим» совпадает с режимом открытия — лишний.
        if let open = commands.firstIndex(where: { if case .openStudio = $0 { return true }; return false }), open + 1 < commands.count,
           case .openStudio(_, let m?) = commands[open], commands[open + 1] == .studio(.mode(m)) {
            commands.remove(at: open + 1)
        }
        return commands
    }
}

// MARK: - Подписи шагов

private enum AssistantTitles {
    static let featureNames: [String: (String, String)] = [
        "scan": ("Скан комнаты", "Room scan"), "photoRoom": ("Размеры по фото", "Size from photos"), "house": ("3D‑обмер дома", "3D house survey"),
        "ar": ("AR‑рулетка", "AR tape"), "photoScan": ("Фото‑3D скан", "Photo 3D scan"), "parcel": ("Участок по ЕГРН", "Land plot check"),
        "houseRooms": ("Дом из комнат", "House from rooms"),
        "apartment": ("Квартира целиком", "Whole apartment"), "design": ("Дизайн по фото", "Design from photo"), "roomDesign": ("Дизайн по скану", "Design from scan"),
        "studio": ("3D‑студия", "3D studio"), "live360": ("Живой рендер 360°", "Live 360° render"), "walk": ("Кино‑прогулка", "Cinematic walk"),
        "finish": ("Примерка отделки", "Try on finishes"), "facade": ("Фасад и участок", "Facade and plot"), "materials": ("Свои материалы", "My materials"),
        "docs": ("Смета по документам", "Estimate from drawings"), "houseEstimate": ("Смета дома", "House estimate"), "fullEstimate": ("Типовая смета", "Estimate by area"),
        "metal": ("Металлоконструкции", "Steel structures"), "market": ("Цены дизайн‑проекта", "Design prices"), "calculators": ("Калькуляторы", "Calculators"),
        "roomMaterials": ("Материалы комнаты", "Room materials"), "count": ("Счёт по фото", "Count from photo"), "purchase": ("Закупка", "Shopping list"),
        "project": ("Мой объект", "My site"), "receipt": ("Чек → в бюджет", "Receipt → budget"), "quoteCheck": ("Проверка сметы", "Quote check"),
        "acceptance": ("Приёмка без приёмщика", "DIY acceptance"), "lidarAcceptance": ("Приёмка по LiDAR", "LiDAR acceptance"), "reel": ("Видео для клиента", "Client video"), "siri": ("Siri и виджеты", "Siri & widgets"), "helper": ("Помощник", "Assistant"),
    ]
    static let calcNames: [String: (String, String)] = [
        "slab": ("Фундаментная плита", "Slab foundation"), "strip": ("Ленточный фундамент", "Strip foundation"), "piles": ("Бетонные сваи", "Concrete piles"),
        "masonry": ("Кладка блоков", "Block masonry"), "screed": ("Стяжка пола", "Floor screed"), "plaster": ("Штукатурка", "Plaster"), "paint": ("Покраска", "Painting"),
        "tiles": ("Плитка", "Tiles"), "rebar": ("Арматура", "Rebar"), "roof": ("Двускатная кровля", "Gable roof"), "concreteMix": ("Бетон своими руками", "Concrete mix"),
        "drywall": ("Гипсокартон", "Drywall"), "insulation": ("Утеплитель", "Insulation"), "fence": ("Забор из профнастила", "Fence"),
    ]
    static let kindNames: [String: (String, String)] = [
        "sofa": ("диван", "a sofa"), "bed": ("кровать", "a bed"), "table": ("стол", "a table"), "chair": ("стул", "a chair"), "storage": ("шкаф", "storage"),
        "kitchen": ("кухню", "a kitchen"), "appliance": ("технику", "an appliance"), "toilet": ("унитаз", "a toilet"), "sink": ("раковину", "a sink"),
        "shower": ("душ", "a shower"), "bathtub": ("ванну", "a bathtub"), "washer": ("стиральную машину", "a washer"), "mirror": ("зеркало", "a mirror"),
        "decor": ("декор", "decor"), "plant": ("растение", "a plant"), "light": ("светильник", "a light"), "desk": ("рабочий стол", "a desk"), "tv": ("телевизор", "a TV"),
    ]
    /// Комната в предложном и винительном падежах и по‑английски.
    static let roomForms: [String: (String, String, String)] = [
        "гостин": ("гостиной", "гостиную", "the living room"), "спальн": ("спальне", "спальню", "the bedroom"), "кухн": ("кухне", "кухню", "the kitchen"),
        "ванн": ("ванной", "ванную", "the bathroom"), "детск": ("детской", "детскую", "the kids' room"), "коридор": ("коридоре", "коридор", "the hallway"),
        "прихож": ("прихожей", "прихожую", "the hallway"), "кабинет": ("кабинете", "кабинет", "the study"), "балкон": ("балконе", "балкон", "the balcony"),
        "туалет": ("туалете", "туалет", "the toilet"), "санузел": ("санузле", "санузел", "the bathroom"), "зал": ("зале", "зал", "the hall"),
        "столов": ("столовой", "столовую", "the dining room"), "лоджи": ("лоджии", "лоджию", "the loggia"), "гардеробн": ("гардеробной", "гардеробную", "the walk-in closet"),
        "living": ("гостиной", "гостиную", "the living room"), "bedroom": ("спальне", "спальню", "the bedroom"), "kitchen": ("кухне", "кухню", "the kitchen"),
        "bathroom": ("ванной", "ванную", "the bathroom"), "hall": ("коридоре", "коридор", "the hallway"), "kids": ("детской", "детскую", "the kids' room"),
        "office": ("кабинете", "кабинет", "the office"), "dining": ("столовой", "столовую", "the dining room"),
    ]

    static func inRoom(_ room: String?, en: Bool) -> String {
        guard let room, !room.isEmpty else { return "" }
        if let forms = roomForms[room] { return en ? " in \(forms.2)" : " в \(forms.0)" }
        return en ? " in «\(room)»" : " в комнате «\(room)»"
    }

    static func modeName(_ m: AssistantStudioMode, en: Bool) -> String {
        switch m {
        case .plan: return en ? "plan" : "план"
        case .inside: return "3D"
        case .outside: return en ? "outside view" : "вид снаружи"
        }
    }

    static func title(_ c: AssistantCommand, en: Bool) -> String {
        let n = { (v: Double) in AssistantText.number(v, en: en) }
        switch c {
        case .openTab(let tab):
            let names: [AssistantTab: (String, String)] = [.home: ("главную", "Home"), .estimate: ("смету", "Estimate"), .design: ("дизайн", "Design"),
                                                          .project: ("объект", "Project"), .profile: ("профиль", "Profile")]
            let name = names[tab] ?? ("", "")
            return en ? "Opening \(name.1)" : "Открываю \(name.0)"
        case .openFeature(let id):
            let name = featureNames[id] ?? (id, id)
            return en ? "Opening \(name.1)" : "Открываю «\(name.0)»"
        case .openStudio(let project, let mode):
            var base: String
            if let project, let forms = roomForms[project] { base = en ? "Opening \(forms.2)" : "Открываю \(forms.1)" }
            else if let project { base = en ? "Opening «\(project)»" : "Открываю «\(project)»" }
            else { base = en ? "Opening the 3D studio" : "Открываю 3D‑студию" }
            if let mode, project != nil || mode != .inside { base += en ? " (\(modeName(mode, en: en)))" : " (\(modeName(mode, en: en)))" }
            return base
        case .studio(let s): return studioTitle(s, en: en)
        case .scan(let scan):
            switch scan {
            case .room: return en ? "Starting a room scan" : "Запускаю скан комнаты"
            case .house: return en ? "Starting a 3D house survey" : "Запускаю 3D‑обмер дома"
            case .ar: return en ? "Opening the AR tape" : "Открываю AR‑рулетку"
            case .photo: return en ? "Starting a photo 3D scan" : "Запускаю фото‑3D скан"
            }
        case .calculator(let kind, let values):
            let name = calcNames[kind] ?? (kind, kind)
            if let area = values["area"] { return en ? "Calculating \(name.1.lowercased()): \(n(area)) m²" : "Считаю: \(name.0.lowercased()), \(n(area)) м²" }
            return en ? "Opening the \(name.1.lowercased()) calculator" : "Открываю калькулятор «\(name.0)»"
        case .openDemo: return en ? "Opening the demo «House in the Pines»" : "Открываю пример «Дом в соснах»"
        case .budget(let v): return en ? "Setting the budget to \(AssistantText.money(v, en: en))" : "Ставлю бюджет \(AssistantText.money(v, en: en))"
        case .spend(let v, let item):
            let money = AssistantText.money(v, en: en)
            if let item { return en ? "Recording \(money) → «\(item)»" : "Записываю трату \(money) → «\(item)»" }
            return en ? "Recording a \(money) expense" : "Записываю трату \(money)"
        case .task(let t): return en ? "Adding a task: \(t)" : "Добавляю задачу: \(t)"
        case .note(let t): return en ? "Adding to the log: \(t)" : "Записываю в журнал: \(t)"
        case .objectKind(let kind, let floor):
            let ru = ["apartment": "квартира", "house": "дом", "premises": "помещение"][kind] ?? kind
            let english = ["apartment": "an apartment", "house": "a house", "premises": "commercial premises"][kind] ?? kind
            if let floor { return en ? "Got it: \(english), floor \(floor)" : "Запомнил: \(ru), \(floor) этаж" }
            return en ? "Got it: \(english)" : "Запомнил: \(ru)"
        case .help(let topic):
            if let topic { return en ? "Opening help: \(topic)" : "Открываю инструкцию: \(topic)" }
            return en ? "Opening help" : "Открываю помощь"
        case .ask: return en ? "Asking the assistant" : "Спрашиваю помощника"
        case .cancel: return en ? "Stopping" : "Останавливаю"
        }
    }

    static func studioTitle(_ s: StudioCommand, en: Bool) -> String {
        switch s {
        case .mode(let m):
            switch m {
            case .plan: return en ? "Showing the plan" : "Показываю план"
            case .inside: return en ? "Showing in 3D" : "Показываю в 3D"
            case .outside: return en ? "Showing the house outside" : "Показываю дом снаружи"
            }
        case .add(let kind, let room, let near):
            let name = kindNames[kind] ?? (kind, kind)
            let nearText: [String: (String, String)] = ["window": (" у окна", " by the window"), "door": (" у двери", " by the door"),
                                                        "wall": (" у стены", " against the wall"), "center": (" по центру", " in the center")]
            let anchor = near.flatMap { nearText[$0] }.map { en ? $0.1 : $0.0 } ?? ""
            return en ? "Placing \(name.1)\(anchor)\(inRoom(room, en: en))" : "Ставлю \(name.0)\(anchor)\(inRoom(room, en: en))"
        case .deleteSelected: return en ? "Deleting the selection" : "Удаляю выбранное"
        case .duplicateSelected: return en ? "Duplicating the selection" : "Дублирую выбранное"
        case .rotateSelected(let d): return en ? "Rotating by \(AssistantText.number(d, en: en))°" : "Поворачиваю на \(AssistantText.number(d, en: en))°"
        case .finish(let surface, let query, let room):
            let names: [AssistantSurface: (String, String)] = [.floor: ("Пол", "Floor"), .walls: ("Стены", "Walls"), .ceiling: ("Потолок", "Ceiling"),
                                                               .skirting: ("Плинтус", "Skirting")]
            let name = names[surface] ?? ("", "")
            let q = query.isEmpty ? (en ? "new finish" : "новая отделка") : query
            return en ? "\(name.1): \(q)\(inRoom(room, en: en))" : "\(name.0): \(q)\(inRoom(room, en: en))"
        case .daylight(let hour):
            let h = Int(hour.rounded(.down)), m = Int(((hour - hour.rounded(.down)) * 60).rounded())
            let time = String(format: "%d:%02d", h, m)
            return en ? "Setting the light to \(time)" : "Ставлю свет на \(time)"
        case .camera(let c):
            switch c {
            case .top: return en ? "Camera from above" : "Камера сверху"
            case .corner: return en ? "Camera from the corner" : "Камера из угла"
            case .door: return en ? "Camera from the door" : "Камера от двери"
            }
        case .level(let l): return en ? "Going to floor \(l)" : "Перехожу на \(l)‑й этаж"
        case .undo: return en ? "Undoing the last step" : "Отменяю последнее"
        case .redo: return en ? "Redoing" : "Возвращаю"
        case .measure: return en ? "Turning on the tape" : "Включаю рулетку"
        case .render: return en ? "Rendering this view" : "Делаю рендер этого вида"
        case .walk: return en ? "Starting a walk" : "Начинаю прогулку"
        case .cineTour: return en ? "Making a cinematic tour" : "Снимаю кино‑тур"
        }
    }
}
