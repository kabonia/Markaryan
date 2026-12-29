import Foundation

// MARK: - Голосовой помощник 2.0: общие типы «мозга»
// Сервер (/v1/ai/assistant) понимает фразу человека с учётом экрана, истории разговора и памяти о человеке
// и возвращает `AssistantReply`: что сказать вслух и какие действия выполнить в приложении.
// Действия — из каталога `AssistantTool`, который приложение присылает вместе с фразой (общие + инструменты экрана).
// Только Foundation — проверяется тестами (Tests/AssistantBrain).

/// Значение аргумента действия: строка, число или да/нет.
enum AssistantValue: Codable, Hashable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) { self = .bool(b); return }
        if let n = try? c.decode(Double.self) { self = .number(n); return }
        if let s = try? c.decode(String.self) { self = .string(s); return }
        self = .string("")
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        }
    }

    var string: String? {
        switch self {
        case .string(let s): return s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : s
        case .number(let n): return Int(exactly: n).map(String.init) ?? String(n)
        case .bool(let b): return b ? "true" : "false"
        }
    }

    /// Число: из числа или из строки («2,5», «2.5 м», «20,000», «1 500 000»).
    var number: Double? {
        switch self {
        case .number(let n): return n.isFinite ? n : nil
        case .bool: return nil
        case .string(let s): return AssistantNumber.parse(s)
        }
    }

    var bool: Bool? {
        switch self {
        case .bool(let b): return b
        case .number(let n): return n != 0
        case .string(let s):
            switch s.lowercased() {
            case "true", "yes", "да", "1": return true
            case "false", "no", "нет", "0": return false
            default: return nil
            }
        }
    }
}

/// Инструмент, который помощник может вызвать. `name` — «область.действие» (global.openTab, studio.removeItem,
/// calc.set…), `args` — имя аргумента → короткое описание с типом («string — что убрать: ковёр, диван…»; «number? — метры»).
struct AssistantTool: Codable, Hashable, Sendable {
    var name: String
    var description: String
    var args: [String: String]

    init(_ name: String, _ description: String, args: [String: String] = [:]) {
        self.name = name
        self.description = description
        self.args = args
    }
}

/// Действие из ответа сервера.
struct AssistantAction: Codable, Hashable, Sendable {
    var name: String
    var args: [String: AssistantValue]

    init(_ name: String, args: [String: AssistantValue] = [:]) {
        self.name = name
        self.args = args
    }

    /// Терпимо к форме: имя — в name/tool/action/function, аргументы — в args/arguments/parameters/params/input,
    /// словарём или JSON‑строкой; действие строкой ("studio.undo") — без аргументов.
    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(), let text = try? single.decode(String.self) {
            name = text.trimmingCharacters(in: .whitespacesAndNewlines)
            args = [:]
            return
        }
        let c = try decoder.container(keyedBy: AssistantAnyKey.self)
        name = AssistantAnyKey.string(c, ["name", "tool", "action", "function"])?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var found: [String: AssistantValue] = [:]
        for key in ["args", "arguments", "parameters", "params", "input"] {
            let k = AssistantAnyKey(key)
            if let dict = try? c.decode([String: AssistantValue].self, forKey: k) { found = dict; break }
            if let text = try? c.decode(String.self, forKey: k), let data = text.data(using: .utf8),
               let dict = try? JSONDecoder().decode([String: AssistantValue].self, from: data) {
                found = dict
                break
            }
        }
        args = found
    }

    func string(_ key: String) -> String? { args[key]?.string }
    func number(_ key: String) -> Double? { args[key]?.number }
    func int(_ key: String) -> Int? { number(key).flatMap { abs($0) < 1e9 ? Int($0.rounded()) : nil } }
    func bool(_ key: String) -> Bool? { args[key]?.bool }
}

/// Ответ сервера помощника.
struct AssistantReply: Codable, Hashable, Sendable {
    /// Что сказать вслух — живой разговорной речью, без разметки.
    var say: String
    var actions: [AssistantAction]
    /// Что запомнить о человеке (имя, обращение, предпочтения, объект) и что забыть.
    var remember: [String]
    var forget: [String]
    /// Помощник задал вопрос и ждёт ответа — микрофон включается сам.
    var expectReply: Bool
    /// Интонация: neutral, good, sorry, excited.
    var emotion: String
    /// false — фраза была не к помощнику (люди говорят между собой, телевизор): он молчит и слушает дальше.
    var addressed: Bool
    /// Что из `AssistantSpeech.capabilities` сервер понял (пусто — старый сервер: второго круга не будет).
    var capabilities: [String]

    init(say: String, actions: [AssistantAction] = [], remember: [String] = [], forget: [String] = [],
         expectReply: Bool = false, emotion: String = "neutral", addressed: Bool = true, capabilities: [String] = []) {
        self.say = say
        self.actions = actions
        self.remember = remember
        self.forget = forget
        self.expectReply = expectReply
        self.emotion = emotion
        self.addressed = addressed
        self.capabilities = capabilities
    }

    /// Сервер умеет второй круг: итоги действий он примет как итоги, а не как новую просьбу.
    var reportsResults: Bool { capabilities.contains("results") }

    /// Ответ стоит выполнять: фраза к помощнику и в ответе есть что сказать или сделать.
    var isMeaningful: Bool { addressed && (!say.isEmpty || !actions.isEmpty || !remember.isEmpty || !forget.isEmpty) }

    static let emotions: Set<String> = ["neutral", "good", "sorry", "excited"]

    /// Терпимо к форме ответа: текст — в say/text/reply/answer/message; actions — массив (битые элементы пропускаются)
    /// или одно действие; remember/forget — массив или строка; expectReply — да/нет, строкой или числом.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AssistantAnyKey.self)
        say = AssistantAnyKey.string(c, ["say", "text", "reply", "answer", "message"]) ?? ""
        if let list = try? c.decode([AssistantLossy<AssistantAction>].self, forKey: AssistantAnyKey("actions")) {
            actions = list.compactMap { $0.value }.filter { !$0.name.isEmpty }
        } else if let one = try? c.decode(AssistantAction.self, forKey: AssistantAnyKey("actions")), !one.name.isEmpty {
            actions = [one]
        } else {
            actions = []
        }
        remember = AssistantAnyKey.strings(c, "remember")
        forget = AssistantAnyKey.strings(c, "forget")
        let expect = (try? c.decode(AssistantValue.self, forKey: AssistantAnyKey("expectReply")))
            ?? (try? c.decode(AssistantValue.self, forKey: AssistantAnyKey("expect_reply")))
        expectReply = expect?.bool ?? false
        let mood = (AssistantAnyKey.string(c, ["emotion", "mood"]) ?? "neutral").lowercased()
        emotion = Self.emotions.contains(mood) ? mood : "neutral"
        // Нет поля (старый сервер) — фраза к помощнику.
        addressed = (try? c.decode(AssistantValue.self, forKey: AssistantAnyKey("addressed")))?.bool ?? true
        capabilities = AssistantAnyKey.strings(c, "capabilities").filter { AssistantSpeech.known.contains($0) }
    }
}

/// Что вышло с действием — для второго круга: помощник докладывает итог своими словами.
struct AssistantResult: Codable, Hashable, Sendable {
    var name: String
    var ok: Bool
    /// Что получилось или почему нет: «В спальне: кровать, шкаф, комод», «Не нашла ковёр».
    var text: String

    init(name: String, ok: Bool, text: String) {
        self.name = name
        self.ok = ok
        self.text = text
    }
}

// MARK: - Речь, которую не нужно отправлять

enum AssistantSpeech {
    /// Что новое приложение умеет — сервер включает распознавание посторонней речи, второй круг и сводку проектов. `places` —
    /// первой строкой сводки идёт, где что лежит в этой версии приложения (`AppGuide.layout`): описание вкладок у сервера — для
    /// прежних версий.
    /// `sight` — Ника видит загруженное и сам экран (`NikaSight`).
    static let capabilities = ["ignore", "results", "app", "places", "sight"]
    /// Голосовой режим (звонок): ответ — одно‑два коротких предложения. Шлётся только из звонка.
    static let brief = "brief"
    /// Всё, что приложение может прислать и понять в ответе.
    static let known = capabilities + [brief]

    /// Междометия и «да/нет», когда помощник ничего не спрашивал, обрывок в одну букву — не к помощнику:
    /// на сервер не уходит (и не тратит кредиты), помощник слушает дальше. Одна цифра — ответ на вопрос («Сколько
    /// комнат?» — «3»), без вопроса — обрывок.
    static func isNoise(_ text: String, expectingReply: Bool) -> Bool {
        let lower = text.lowercased().replacingOccurrences(of: "ё", with: "е")
        let words = lower.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard !words.isEmpty else { return true }
        // Китайский: один иероглиф бывает целой просьбой («停») — по длине не судим.
        let cjk = lower.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
        let joined = words.joined()
        if !cjk, joined.count < 2 { return !(expectingReply && joined.allSatisfy(\.isNumber)) }
        if expectingReply { return false }
        return words.count <= 2 && words.allSatisfy { interjections.contains($0) }
    }

    /// Ника ждёт ответа: сервер так сказал (`expectReply`) или её фраза кончается вопросом («Какой бюджет?») — тогда
    /// «да», «нет», «3» после неё — ответ, а не шум. Ставится до речи: ответ поверх вопроса — тоже ответ.
    static func expectsReply(_ reply: AssistantReply) -> Bool {
        let said = reply.say.trimmingCharacters(in: .whitespacesAndNewlines)
        return reply.expectReply || said.hasSuffix("?") || said.hasSuffix("？")
    }

    /// Фраза обращена к Нике по имени («Ника, открой смету»; «Ники», «Нике» — тоже): такую фразу сервер не
    /// отбрасывает как разговор не с ней.
    static func names(_ name: String, in text: String) -> Bool {
        let name = name.lowercased().replacingOccurrences(of: "ё", with: "е").trimmingCharacters(in: .whitespaces)
        guard name.count >= 3 else { return false }
        let stem = String(name.dropLast())
        return text.lowercased().replacingOccurrences(of: "ё", with: "е").split { !$0.isLetter }.contains { word in
            word == name || word.count <= name.count + 1 && word.hasPrefix(stem)
        }
    }

    /// «Даю согласие», «ладно, согласен», «разрешаю», «я не против», «I agree», «acepto», «我同意»: после отказа в согласии
    /// на обработку нейросетью человек передумал — помощник покажет окно согласия («Разрешить» нажимает сам человек).
    /// С отрицанием («не согласен», «не разрешаю», «I don't agree», «我不同意») и «согласуй смету» — нет.
    static func asksForConsent(_ text: String) -> Bool {
        let lower = text.lowercased().replacingOccurrences(of: "ё", with: "е")
        // «没问题» — «без проблем»: согласие, хоть в нём и «没».
        let chinese = lower.replacingOccurrences(of: "没问题", with: "")
        if ["不", "别", "没"].contains(where: chinese.contains) { return false }
        if chinese != lower || ["同意", "允许", "授权"].contains(where: chinese.contains) { return true }
        let words = lower.split { !$0.isLetter }.map(String.init)
        guard !words.isEmpty, words.count <= 8 else { return false }
        // «Я не против», «без проблем», “no problem” — согласие с «не», «без», “no”: отрицание ищем в остальном.
        let rest = consentRest(words)
        if rest.contains(where: consentNegations.contains) { return false }
        return rest.count < words.count || rest.contains(where: consentWords.contains)
    }

    /// Во фразе согласия нет другой просьбы: «даю согласие», «хорошо, я согласна на обработку нейросетью». В «согласна,
    /// но только пять тысяч» — есть: после «Разрешить» её разберёт сервер.
    static func isOnlyConsent(_ text: String) -> Bool {
        let lower = text.lowercased().replacingOccurrences(of: "ё", with: "е")
        var chinese = lower.filter { !$0.isWhitespace && !$0.isPunctuation && !$0.isSymbol }
        if chinese.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }) {
            for part in ["没问题", "同意", "允许", "授权", "人工智能", "处理", "可以", "我", "好", "的", "了", "吧", "是", "对", "嗯"] {
                chinese = chinese.replacingOccurrences(of: part, with: "")
            }
            return chinese.allSatisfy { !$0.isLetter }
        }
        let words = lower.split { !$0.isLetter }.map(String.init)
        return consentRest(words).allSatisfy { consentWords.contains($0) || consentFillers.contains($0) }
    }

    /// Слова фразы без оборотов согласия («не против», «без проблем»).
    private static func consentRest(_ words: [String]) -> [String] {
        let phrase = consentPhrases.reduce(" \(words.joined(separator: " ")) ") { $0.replacingOccurrences(of: " \($1) ", with: " ") }
        return phrase.split(separator: " ").map(String.init)
    }

    private static let consentPhrases = ["не против", "не возражаю", "не возражаем", "без проблем", "без вопросов", "no problem",
                                         "sin problema", "no hay problema"]
    private static let consentNegations: Set<String> = ["не", "нет", "ни", "без", "no", "not", "dont", "don", "never", "nunca", "sin"]
    private static let consentWords: Set<String> = [
        "согласие", "согласия", "согласен", "согласна", "согласны", "соглашаюсь", "согласиться", "согласимся",
        "разрешаю", "разрешить", "разреши", "разрешите", "разрешаем", "разрешение",
        "consent", "agree", "agreed", "allow", "accept", "permission",
        "consiento", "consentimiento", "acepto", "permito", "autorizo", "permiso", "acuerdo",
    ]
    /// Что ещё говорят вместе с согласием: «я», «даю», «на обработку нейросетью», «хорошо», “you have my”.
    private static let consentFillers: Set<String> = [
        "я", "мы", "даю", "дать", "даем", "мое", "свое", "на", "обработку", "обработка", "нейросетью", "нейросети", "нейросеть",
        "ии", "данных", "ну", "так", "вот", "да", "ок", "окей", "хорошо", "ладно", "ага", "конечно", "пожалуйста", "теперь", "уже",
        "тогда", "все", "i", "we", "give", "my", "you", "have", "to", "the", "it", "ok", "okay", "yes", "sure", "fine", "now", "then",
        "please", "ai", "processing", "data", "yo", "doy", "mi", "te", "lo", "el", "la", "de", "estoy", "si", "sí", "vale", "bueno",
        "ahora", "por", "favor", "ia", "procesamiento", "datos",
    ]

    /// «Отмени», «верни как было», «undo» — вся фраза про отмену последнего действия (а не «отмени встречу в пятницу»).
    static func isUndo(_ text: String) -> Bool {
        let lower = text.lowercased().replacingOccurrences(of: "ё", with: "е")
        let compact = lower.filter { !$0.isWhitespace && !$0.isPunctuation }
        if ["撤销", "撤回", "撤销上一步", "恢复原样", "还原"].contains(compact) { return true }
        let words = lower.split { !$0.isLetter }.map(String.init)
        guard !words.isEmpty, words.count <= 5 else { return false }
        let strong: Set<String> = ["отмени", "отменить", "отмените", "верни", "вернуть", "верните", "undo", "revert", "deshaz", "deshacer"]
        let soft: Set<String> = ["как", "было", "последнее", "последнюю", "последний", "это", "все", "назад", "пожалуйста", "ну", "давай",
                                 "трату", "запись", "задачу", "бюджет", "действие", "that", "it", "last", "please", "the", "change", "lo", "eso",
                                 "ultimo", "último", "por", "favor", "cambio"]
        return words.contains(where: strong.contains) && words.allSatisfy { strong.contains($0) || soft.contains($0) }
    }

    /// «Посмотри на фото», «сфотографируй и скажи, что это», «look at a photo» — вся фраза про снимок к вопросу: открыть камеру.
    /// «Сфотографируй чек», «сними замечание» — нет: у чека и замечания своя камера.
    static func wantsPhoto(_ text: String) -> Bool {
        let lower = text.lowercased().replacingOccurrences(of: "ё", with: "е")
        let compact = lower.filter { !$0.isWhitespace && !$0.isPunctuation }
        if ["看照片", "看看照片", "看一下照片", "看看这张照片", "拍照问你", "拍张照片给你看"].contains(compact) { return true }
        let words = lower.split { !$0.isLetter }.map(String.init)
        guard words.count >= 2, words.count <= 8 else { return false }
        let photo: Set<String> = ["фото", "фотографию", "фотку", "снимок", "картинку", "photo", "picture", "foto"]
        let look: Set<String> = ["посмотри", "посмотрите", "глянь", "взгляни", "покажу", "look", "mira"]
        let shoot: Set<String> = ["сфотографируй", "сфотографирую", "сниму"]
        let soft: Set<String> = ["на", "и", "скажи", "ответь", "что", "это", "там", "такое", "тебе", "мое", "мою", "вот", "ну", "давай", "пожалуйста", "я",
                                 "at", "a", "the", "my", "this", "and", "tell", "me", "what", "is", "it", "please", "la", "una", "mi", "esta", "y", "dime", "que", "qué", "es"]
        let asks = words.contains(where: look.contains) && words.contains(where: photo.contains) || words.contains(where: shoot.contains) && words.contains { ["скажи", "ответь"].contains($0) }
        return asks && words.allSatisfy { photo.contains($0) || look.contains($0) || shoot.contains($0) || soft.contains($0) }
    }

    /// Какой голос просят у помощника.
    enum VoiceWish: Equatable { case female, male, other }

    /// «Говори мужским голосом», «включи женский голос», «смени голос» — вся фраза про голос помощника (а не «запиши голосом»
    /// и не «мужской голос в ролике»). nil — фраза о другом.
    static func voiceWish(_ text: String) -> VoiceWish? {
        let lower = text.lowercased().replacingOccurrences(of: "ё", with: "е")
        let compact = lower.filter { !$0.isWhitespace && !$0.isPunctuation }
        if compact.count <= 12, !compact.contains("不") {
            if compact.contains("男声") { return .male }
            if compact.contains("女声") { return .female }
            if compact.contains("声音"), compact.contains("男") != compact.contains("女") { return compact.contains("男") ? .male : .female }
            if ["换声音", "换个声音", "换一个声音"].contains(compact) { return .other }
        }
        let words = lower.split { !$0.isLetter }.map(String.init)
        guard !words.isEmpty, words.count <= 8 else { return nil }
        let voice: Set<String> = ["голос", "голосом", "голоса", "voice", "voz"]
        let male: Set<String> = ["мужской", "мужским", "мужского", "male", "man", "masculina", "masculino", "hombre"]
        let female: Set<String> = ["женский", "женским", "женского", "female", "woman", "femenina", "femenino", "mujer"]
        let change: Set<String> = ["смени", "сменить", "смените", "поменяй", "поменять", "поменяйте", "измени", "изменить", "переключи",
                                   "переключить", "переключись", "change", "switch", "cambia", "cambiar"]
        // «Говори другим голосом», «хочу другой голос» — то же, что «смени голос».
        let another: Set<String> = ["другой", "другим", "другого", "another", "different", "otra"]
        let ask: Set<String> = ["говори", "говорите", "поговори", "отвечай", "отвечайте", "включи", "включить", "включите", "поставь",
                                "поставить", "поставьте", "выбери", "верни", "вернуть", "сделай", "хочу", "можно", "можешь", "можете", "давай", "use", "speak",
                                "talk", "set", "want", "usa", "usar", "pon", "habla", "quiero"]
        let soft: Set<String> = ["на", "с", "со", "мне", "ты", "теперь", "пожалуйста", "свой", "помощника", "помощнику", "для",
                                 "твой", "а", "и", "ну", "to", "a", "an", "the", "in", "with", "your", "please", "i", "s",
                                 "now", "me", "la", "una", "un", "de", "con", "tu", "por", "favor"]
        guard words.contains(where: voice.contains) else { return nil }
        guard words.allSatisfy({ voice.contains($0) || male.contains($0) || female.contains($0) || change.contains($0) || ask.contains($0)
            || another.contains($0) || soft.contains($0) }) else { return nil }
        let wantsMale = words.contains(where: male.contains), wantsFemale = words.contains(where: female.contains)
        // «Смени мужской голос на женский» — последний названный.
        if wantsMale, wantsFemale {
            guard let last = words.last(where: { male.contains($0) || female.contains($0) }) else { return nil }
            return male.contains(last) ? .male : .female
        }
        if wantsMale { return .male }
        if wantsFemale { return .female }
        // «Голос другой» — жалоба, а не просьба: меняем, только когда просят («смени голос», «говори другим голосом»).
        let asked = words.contains(where: change.contains) || words.contains(where: another.contains) && words.contains(where: ask.contains)
        return asked ? .other : nil
    }

    private static let interjections: Set<String> = [
        "а", "о", "э", "эм", "эээ", "ммм", "мм", "м", "угу", "ага", "ну", "ой", "ах", "ох", "эх", "хм", "да", "нет", "так", "вот",
        "uh", "um", "uhm", "hmm", "mm", "oh", "ah", "yeah", "yes", "no", "ok", "okay", "eh", "mhm",
        "si", "sí", "pues", "bueno", "vale", "嗯", "啊", "哦", "呃", "对", "是",
    ]
}

// MARK: - Конец фразы: сколько ждать тишины

/// Когда фраза кончилась. Обычный разговор ждёт 1,7–2,9 с тишины после последнего слова. Голосовой режим (звонок) —
/// 1,2 с: короче — человек не успевает подумать посреди фразы («открой… смету кухни»), и Ника отвечает на обрывок.
/// Дольше — на обрыве («и», «в», «потом») и на одном слове («открой»), короче — когда распознавание поставило точку или
/// вопрос. Без интернета распознаёт телефон — слова приходят сразу, паузы на 0,2 с короче.
enum AssistantPhraseEnd {
    /// Сколько секунд ждать тишины после последнего слова. `expectingReply` — Ника задала вопрос: «да», «нет» —
    /// законченный ответ, а не начало фразы.
    static func pause(for text: String, call: Bool, onDevice: Bool = false, expectingReply: Bool = false) -> Double {
        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }
        let hanging = words.last.map { hangingWords.contains(String($0)) } ?? false
        if call {
            let quick = onDevice ? 0.2 : 0
            if hanging { return 2.0 - quick }
            if words.count == 1, !expectingReply { return 1.8 - quick }
            if let end = text.last, ".?!".contains(end) { return 1.0 - quick }
            return 1.2 - quick
        }
        guard !words.isEmpty else { return 2.0 }
        if hanging { return 2.9 }
        if words.count <= 2 { return 2.2 }
        if let end = text.last, ".?!".contains(end) { return 1.7 }
        return 2.0
    }

    /// Фраза кончилась: распознавание не меняло текст `pause` секунд и громкость ниже речи (звонок — 0,6 паузы, обычный
    /// разговор — 0,45 с); или текст не меняется заметно дольше — шумно (телевизор, улица), тишины не дождаться.
    /// `sinceChange` — секунд без новых слов, `quiet` — секунд без громкого звука.
    static func isEnd(_ text: String, call: Bool, onDevice: Bool = false, expectingReply: Bool = false,
                      sinceChange: Double, quiet: Double) -> Bool {
        let wait = pause(for: text, call: call, onDevice: onDevice, expectingReply: expectingReply)
        if call { return (sinceChange >= wait && quiet >= wait * 0.6) || sinceChange >= wait + 1.0 }
        return (sinceChange >= wait && quiet >= 0.45) || sinceChange >= wait + 1.3
    }

    /// Фраза оборвалась на них — человек, скорее всего, ещё говорит.
    static let hangingWords: Set<String> = [
        "и", "в", "во", "на", "к", "ко", "с", "со", "у", "за", "по", "а", "но", "или", "потом", "затем", "ещё", "еще", "чтобы", "что",
        "из", "от", "до", "для", "про", "над", "под", "это", "эту", "этот", "мне", "где", "как", "and", "to", "in", "on", "the", "a",
        "of", "with", "or", "then", "y", "de", "en", "con", "para", "el", "la", "que",
    ]
}

// MARK: - На какой экран смотрит помощник

/// Экраны, которые сейчас открыты (`helperScreen`), по порядку появления. Ушёл верхний (закрыли лист, вернулись назад) —
/// текущим снова становится экран под ним; ушёл экран под листом — текущий не меняется.
struct AssistantScreenStack {
    struct Entry: Equatable {
        var id: UUID
        var title: String
        var details: String
    }

    /// Экран, ушедший без onDisappear, не копится бесконечно.
    static let limit = 40
    private(set) var entries: [Entry] = []

    /// Текущий экран (nil — ни одного).
    var current: Entry? { entries.last }

    /// Экран появился — он текущий (тот же экран ещё раз — наверх, без повтора).
    mutating func show(_ entry: Entry) {
        entries.removeAll { $0.id == entry.id }
        entries.append(entry)
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
    }

    /// Экран тот же, а на нём другое. true — он текущий: помощнику — новые данные.
    @discardableResult mutating func update(_ entry: Entry) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return false }
        entries[index] = entry
        return index == entries.count - 1
    }

    /// Экран ушёл. true — ушёл текущий: теперь текущий — экран под ним (`current`, nil — экранов не осталось).
    @discardableResult mutating func hide(_ id: UUID) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return false }
        entries.remove(at: index)
        return index == entries.count
    }
}

// MARK: - «Да» или «нет» на вопрос «делаем?»

/// Ответ на подтверждение (трата, бюджет, удаление, платное) — разбирается на телефоне, без сервера и кредитов.
/// «Да, давай», «да, удали стену» — да; «нет», «не надо», «да нет», «не удаляй стену», «стоп» — нет; уточнение или новая
/// просьба («да, только пять тысяч», «нет, убери стол», «да, и ещё задачу») — ни то ни другое: подтверждение снимается,
/// фраза уходит помощнику как обычно. Ошибка в сторону «нет» или «другое» безопасна — ничего не делается без «да».
enum AssistantConfirm {
    enum Answer: Equatable { case yes, no, other }

    /// strict — вопрос о платном (рендер, кино‑прогулка): «да» засчитывается только чистое («да», «да, делаем», «конечно»),
    /// без правила «да + та же просьба своими словами». `question` — заданный вопрос: «да + просьба» засчитывается, только
    /// если просьба о том же («да, убери стол» на «Убрать „ковёр“?» — новая просьба, ковёр не трогаем).
    static func answer(_ text: String, strict: Bool = false, about question: String? = nil) -> Answer {
        let lower = text.lowercased().replacingOccurrences(of: "ё", with: "е")
        // Китайский пишется без пробелов: «好的», «不要» — целиком.
        let compact = lower.filter { !$0.isWhitespace && !$0.isPunctuation && !$0.isSymbol }
        if chineseNo.contains(compact) { return .no }
        if chineseYes.contains(compact) { return .yes }
        let words = lower.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard !words.isEmpty, words.count <= 6 else { return .other }
        let phrase = words.joined(separator: " ")
        // «Не надо», «не удаляй стену», «не» — отказ, о чём бы ни шла речь дальше.
        if words == ["не"] || noPhrases.contains(where: { phrase == $0 || phrase.hasPrefix($0 + " ") }) { return .no }
        if words.contains(where: noWords.contains) || noPhrases.contains(where: { contains(phrase, $0) }) {
            // Чистое «нет» («да нет, не надо», «я передумал», «нет, без видеоролика», «нет, может потом») — отказ;
            // «нет, убери стол» — новая просьба.
            let negation = Set(noPhrases.filter { contains(phrase, $0) }.flatMap { $0.split(separator: " ").map(String.init) })
            let rest = words.filter { w in
                !noWords.contains(w) && !negation.contains(w) && !yesWords.contains(w) && !fillers.contains(w) && !declineWords.contains(w)
                    && !declineObjects.contains(w) && !softWords.contains(w) && !declineStems.contains { w.hasPrefix($0) }
            }
            return rest.isEmpty ? .no : .other
        }
        // «Давай отменим», «хорошо, без рендера», «давай потом», «я подумаю», “okay, skip it” — отказ, хоть и начинается
        // с согласия; «давай отменим и поставь диван» — новая просьба.
        let agreeing = yesPhrases.contains { contains(phrase, $0) }
        let declines = { (w: String) in declineStems.contains { w.hasPrefix($0) } || !agreeing && declineWords.contains(w) }
        if words.contains(where: declines) {
            let rest = words.filter { !declines($0) && !yesWords.contains($0) && !fillers.contains($0) && !softWords.contains($0) && !declineObjects.contains($0) }
            return rest.isEmpty ? .no : .other
        }
        // «Да», «да, давай», «конечно, записывай», «sí, de acuerdo» — только согласие и вежливые слова.
        let agreed = words.contains(where: yesWords.contains) || agreeing
        // «Sure, go ahead», «да, без проблем» — фраза согласия целиком тоже не «остаток».
        let unphrased = yesPhrases.reduce(" \(phrase) ") { $0.replacingOccurrences(of: " \($1) ", with: " ") }
        let rest = unphrased.split(separator: " ").map(String.init).filter { !yesWords.contains($0) && !fillers.contains($0) }
        if agreed, rest.isEmpty { return .yes }
        // «Убирай», «удали его», «давай, ставь» — голое повелительное (с «его», «это», вежливыми словами) — тоже «да»:
        // человек отвечает на вопрос, а не просит новое; иначе Ника переспрашивала бы по кругу. «Убери стол» — уже
        // просьба (.other): на «Убрать „ковёр“?» она ковёр не тронет. О платном — «давай рендер», «сделай видеоролик».
        let bare = words.filter { !fillers.contains($0) && !pronouns.contains($0) }
        let allowed = { (w: String) in imperatives.contains(w) || yesWords.contains(w) || strict && paidObjects.contains(w) }
        if !bare.isEmpty, bare.allSatisfy(allowed), bare.contains(where: imperatives.contains) || strict && bare.contains(where: yesWords.contains) {
            return .yes
        }
        guard !strict else { return .other }
        // «Да, удали стену» — согласие и та же просьба своими словами. Числа, «только», «но», «и ещё», «на кухне» —
        // уточнение или новая просьба, «можно дешевле?» — вопрос: пусть разберётся помощник.
        if let lead = words.first(where: { !fillers.contains($0) }), yesWords.contains(lead),
           !rest.contains(where: { w in w.contains(where: \.isNumber) || numberWords.contains(w) || hedges.contains(w) || doubtStems.contains { w.hasPrefix($0) } }),
           question.map({ q in rest.allSatisfy { imperatives.contains($0) || pronouns.contains($0) || mentions(q, $0) } }) ?? true {
            return .yes
        }
        return .other
    }

    /// Слово ответа есть в вопросе с точностью до окончания: «стену» — в «Удалить стену 3?», «плитку» — в «„Плитка“».
    private static func mentions(_ question: String, _ word: String) -> Bool {
        let stem = String(word.prefix(max(3, word.count - 2)))
        return question.lowercased().replacingOccurrences(of: "ё", with: "е").split { !$0.isLetter && !$0.isNumber }
            .contains { $0.hasPrefix(stem) }
    }

    /// Целое слово или фраза из слов: «не надо» в «нет не надо» — да, «нет» в «нетрудно» — нет.
    private static func contains(_ phrase: String, _ part: String) -> Bool {
        " \(phrase) ".contains(" \(part) ")
    }

    private static let yesWords: Set<String> = [
        "да", "ага", "угу", "давай", "давайте", "конечно", "подтверждаю", "верно", "точно", "согласен", "согласна", "делай",
        "делайте", "делаем", "запускай", "запускайте", "записывай", "записывайте", "удаляй", "удаляйте", "ок", "окей", "хорошо",
        "можно", "поехали", "правильно", "именно", "го", "заказывай", "снимай", "снимайте", "снимаем", "рисуй", "рисуйте", "рисуем",
        "начинаем", "начинайте", "приступай", "приступаем",
        "yes", "yeah", "yep", "yup", "sure", "ok", "okay", "confirm", "confirmed", "correct", "right", "go", "proceed",
        "si", "sí", "vale", "claro", "adelante", "hazlo", "correcto", "confirmo", "dale", "empieza", "empiece", "empezamos", "comienza",
    ]
    /// Повелительное на вопрос «делаем?» — согласие, если кроме него только «его», «это» и вежливые слова.
    private static let imperatives: Set<String> = [
        "убери", "убирай", "уберите", "убирайте", "удали", "удалите", "сделай", "сделайте", "выполни", "выполняй", "выполните",
        "запиши", "запишите", "поставь", "ставь", "поставьте", "ставьте", "поменяй", "меняй", "меняйте", "измени", "отметь",
        "отмечай", "добавь", "добавляй", "добавьте", "снеси", "сноси", "оплати", "сохрани", "запусти", "начинай", "начни",
        "remove", "delete", "add", "save", "start", "run", "change",
        "quita", "quitalo", "quítalo", "borra", "borralo", "bórralo", "elimina", "eliminalo", "elimínalo", "haz", "pon", "ponlo",
        "cambia", "guarda", "guardalo", "guárdalo", "añade", "anade",
    ]
    /// «Удали его», «убирай уже», «quítalo ya» — к повелительному можно только это.
    private static let pronouns: Set<String> = ["его", "ее", "их", "эту", "этот", "уже", "скорее", "сейчас", "тогда", "them", "lo", "la",
                                                "los", "las", "ya"]
    /// О чём спросили в платном вопросе: «давай рендер», «снимай видео».
    private static let paidObjects: Set<String> = ["рендер", "видео", "видеоролик", "ролик", "прогулку", "кинопрогулку", "render", "video",
                                                   "vídeo"]
    private static let yesPhrases = ["do it", "go ahead", "of course", "de acuerdo", "por supuesto", "так и есть", "все верно",
                                     "без проблем", "без вопросов", "не против", "не возражаю", "no problem", "sin problema"]
    /// Отказ после «да»: «отменим», «передумал», «потом», «позже», «подумаю», «откажусь», “skip”, “later”.
    private static let declineStems = ["отмен", "передума", "подума", "потом", "позже", "попозже", "отказ", "откажу", "skip", "later",
                                       "cancel", "luego", "despues", "después"]
    /// «Без рендера», “without it”, «sin eso» — отказ (но «без проблем» — согласие).
    private static let declineWords: Set<String> = ["без", "without", "sin"]
    /// От чего отказываются: «без рендера», «давай без него», “skip it”.
    private static let declineObjects: Set<String> = ["рендер", "рендера", "него", "нее", "этого", "съемки", "съемок", "кино", "прогулки",
                                                      "кинопрогулки", "видео", "видеоролика", "ролика", "снимать", "render", "video",
                                                      "vídeo", "eso", "esto"]
    /// Смягчение отказа: «может, потом», «лучше позже», “maybe later”.
    private static let softWords: Set<String> = ["может", "быть", "наверное", "пока", "лучше", "тогда", "maybe", "perhaps", "then",
                                                 "quizas", "quizás", "mejor", "tal", "vez"]
    /// Сомнение или вопрос о цене после «да»: «можно дешевле?», «а почему так дорого» — не согласие.
    private static let doubtStems = ["дешев", "дорог", "сколько", "почему", "зачем", "cheap", "expensive", "why", "how", "cuanto",
                                     "cuánto", "caro", "barat"]
    /// Вежливые и пустые слова: в «ну да, пожалуйста» и «нет, спасибо» смысла не меняют.
    private static let fillers: Set<String> = [
        "ну", "так", "вот", "же", "уж", "пожалуйста", "спасибо", "я", "это", "все", "последнее",
        "please", "do", "it", "the", "thanks", "thank", "you", "i", "that", "this", "por", "favor", "gracias", "eso",
    ]
    private static let noWords: Set<String> = [
        "нет", "неа", "отмена", "отмени", "отменить", "стоп", "стой", "погоди", "подожди", "передумал", "передумала", "отбой",
        "no", "nope", "nah", "cancel", "stop", "wait",
        "cancela", "cancelar", "espera",
    ]
    private static let noPhrases = [
        "не надо", "не нужно", "не делай", "не записывай", "не удаляй", "не убирай", "не запускай", "не стоит", "не сейчас", "не хочу",
        "не снимай", "не снимаем", "не будем",
        "don t", "do not", "not now", "never mind", "no lo hagas", "ahora no",
    ]
    /// После «да» — уточнение или новая просьба, а не повтор той же.
    private static let hedges: Set<String> = [
        "но", "только", "а", "и", "еще", "лучше", "на", "в", "во", "к", "для", "по", "за", "вместо", "не",
        "but", "only", "and", "also", "instead", "for", "to", "in", "at", "on", "not",
        "pero", "solo", "sólo", "y", "también", "para", "en", "a", "con",
    ]
    private static let numberWords: Set<String> = [
        "ноль", "один", "одну", "одна", "два", "две", "три", "четыре", "пять", "шесть", "семь", "восемь", "девять", "десять",
        "сто", "двести", "тысяча", "тысячи", "тысяч", "миллион", "миллиона", "миллионов", "полтора", "половину",
        "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "hundred", "thousand", "million",
        "uno", "dos", "tres", "cuatro", "cinco", "seis", "siete", "ocho", "nueve", "diez", "cien", "mil",
    ]
    private static let chineseYes: Set<String> = ["是", "是的", "好", "好的", "对", "对的", "确认", "可以", "行", "嗯好", "好吧", "没问题", "开始", "开始吧", "好开始"]
    private static let chineseNo: Set<String> = ["不", "不要", "不用", "取消", "算了", "别", "不是", "不行", "等等", "停"]
}

// MARK: - Нет согласия на обработку нейросетью

/// Человек не дал согласия на обработку нейросетью («Не сейчас» в окне согласия, `AIConsentDeclined`): запрос не ушёл,
/// кредиты целы. Это не сбой и не «нет связи».
enum AIConsentRefusal {
    /// Отказ пришёл быстрее — окна не было: спросить было негде (приложение не на экране) или отказ ещё «свежий»
    /// (`AIConsent.quietAfterDecline`). Нажать «Не сейчас» так быстро человек не успеет: окно только выезжает.
    static let unseenWithin: TimeInterval = 0.6
}

// MARK: - Что делать только после «да»

/// Действие, которое трудно вернуть или которое тратит деньги: удаление, стены, бюджет, траты, платное. Такое помощник
/// делает только после явного «да» (`AssistantConfirm`), остальное — сразу. Вопрос с подробностями (сумма, статья,
/// номер стены, цена) составляет приложение.
enum AssistantRisk: Equatable, Sendable {
    case budget(Double)
    case spend(Double, item: String?)
    /// Предмет по названию; nil — выбранный.
    case removeItem(String?)
    /// Стена по номеру; nil — последняя перегородка или выбранная.
    case removeWall(Int?)
    case wallLength(number: Int, meters: Double)
    /// kind: door, window, arch, opening; nil — любой проём.
    case removeOpening(kind: String?, wall: Int?)
    /// Комната целиком, со сканом и мебелью; nil — текущая.
    case deleteRoom(String?)
    case shopRemove(String)
    case shopClearDone
    case payStage(String, amount: Double?)
    case unpayStage(String)
    case resetCalculator
    case render
    case cineTour
    /// Функция ИИ на экране: начать за названную цену.
    case task

    /// Платное: вопрос называет цену; без загруженного баланса не запускается.
    var isPaid: Bool { self == .render || self == .cineTour }

    /// Слово на кнопке согласия — о том, что произойдёт: «Записать», а не «Удалить» на вопрос о трате. Платное подписывает цена.
    var yes: String {
        switch self {
        case .spend: return "Записать"
        case .budget, .wallLength: return "Изменить"
        case .payStage: return "Отметить"
        case .unpayStage: return "Снять отметку"
        case .removeItem, .shopRemove, .shopClearDone: return "Убрать"
        case .removeWall, .removeOpening, .deleteRoom: return "Удалить"
        case .resetCalculator: return "Сбросить"
        case .render, .cineTour: return "Делаем"
        case .task: return "Начать"
        }
    }

    /// Те же действия, что спрашивали: названия без учёта регистра, «ё» и пробелов по краям («ковёр» = «Ковер»).
    static func same(_ a: [AssistantRisk], _ b: [AssistantRisk]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { $0.comparable == $1.comparable }
    }

    private var comparable: AssistantRisk {
        func n(_ text: String?) -> String? {
            text.map { $0.lowercased().replacingOccurrences(of: "ё", with: "е").trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        switch self {
        case .spend(let value, let item): return .spend(value, item: n(item))
        case .removeItem(let name): return .removeItem(n(name))
        case .deleteRoom(let room): return .deleteRoom(n(room))
        case .removeOpening(let kind, let wall): return .removeOpening(kind: n(kind), wall: wall)
        case .shopRemove(let name): return .shopRemove(n(name) ?? "")
        case .payStage(let stage, let amount): return .payStage(n(stage) ?? "", amount: amount)
        case .unpayStage(let stage): return .unpayStage(n(stage) ?? "")
        default: return self
        }
    }

    /// Нужен ли вопрос перед действием сервера (инструмент экрана, общий или студии).
    static func of(_ action: AssistantAction, context: AssistantContext) -> AssistantRisk? {
        let a = AssistantActionMapper.Args(action)
        switch AssistantActionMapper.normalized(action.name) {
        case "furniture.remove", "plan.removeobject": return .removeItem(a.string("name"))
        case "plan.removewall": return .removeWall(a.int("number", "wall"))
        case "plan.setwalllength":
            guard let number = a.int("number", "wall"), let meters = a.number("meters", "length") else { return nil }
            return .wallLength(number: number, meters: meters)
        case "plan.removeopening": return .removeOpening(kind: a.string("kind"), wall: a.int("wall"))
        case "shop.remove": return .shopRemove(a.string("name") ?? "")
        case "shop.cleardone": return .shopClearDone
        case "obj.paystage": return .payStage(a.string("stage") ?? "", amount: a.number("amount"))
        case "obj.unpaystage": return .unpayStage(a.string("stage") ?? "")
        case "calc.reset": return .resetCalculator
        case "task.start": return .task
        default: break
        }
        return AssistantActionMapper.command(action, context: context).flatMap(of)
    }

    /// Нужен ли вопрос перед командой (ответ сервера или разбор фразы на телефоне).
    static func of(_ command: AssistantCommand) -> AssistantRisk? {
        switch command {
        case .budget(let value): return .budget(value)
        case .spend(let value, let item): return .spend(value, item: item)
        case .studio(let studio):
            switch studio {
            case .deleteSelected: return .removeItem(nil)
            case .removeItem(let name, _): return .removeItem(name)
            case .removeWall(_, let number): return .removeWall(number)
            case .setWallLength(_, let number, let meters): return .wallLength(number: number, meters: meters)
            case .removeOpening(let kind, _, let wall): return .removeOpening(kind: kind, wall: wall)
            case .deleteRoom(let room): return .deleteRoom(room)
            case .render: return .render
            case .cineTour: return .cineTour
            default: return nil
            }
        default: return nil
        }
    }
}

extension AssistantReply {
    /// Ответ в пределах запроса: речь не длиннее 700 знаков, действия — только из присланных инструментов
    /// (имя приводится к имени каталога: «removeItem», «studio_remove_item» → «studio.removeItem»), факты — не больше 10.
    func limited(to tools: [AssistantTool]) -> AssistantReply {
        var copy = self
        copy.say = AssistantLimits.clip(say, AssistantLimits.say)
        var byName: [String: String] = [:]
        var bySquashed: [String: String] = [:]
        var byShort: [String: [String]] = [:]
        for tool in tools {
            let key = AssistantActionMapper.normalized(tool.name)
            byName[key] = tool.name
            bySquashed[key.replacingOccurrences(of: ".", with: "")] = tool.name
            if let dot = key.lastIndex(of: ".") { byShort[String(key[key.index(after: dot)...]), default: []].append(tool.name) }
        }
        copy.actions = actions.compactMap { action in
            let key = AssistantActionMapper.normalized(action.name)
            var named = action
            if let canonical = byName[key] ?? bySquashed[key.replacingOccurrences(of: ".", with: "")] {
                named.name = canonical
            } else if let candidates = byShort[key], candidates.count == 1 {
                named.name = candidates[0]
            } else {
                return nil
            }
            return named
        }
        copy.remember = Array(remember.map { AssistantLimits.clip($0, 300) }.filter { !$0.isEmpty }.prefix(10))
        copy.forget = Array(forget.map { AssistantLimits.clip($0, 300) }.filter { !$0.isEmpty }.prefix(10))
        return copy
    }
}

/// Ключ JSON по строке — для терпимого разбора ответов сервера и сохранённых данных.
struct AssistantAnyKey: CodingKey {
    var stringValue: String
    var intValue: Int?

    init(_ string: String) { stringValue = string }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) {
        stringValue = String(intValue)
        self.intValue = intValue
    }

    /// Первая непустая строка (или число строкой) по одному из ключей.
    static func string(_ c: KeyedDecodingContainer<AssistantAnyKey>, _ keys: [String]) -> String? {
        for key in keys {
            guard let value = try? c.decode(AssistantValue.self, forKey: AssistantAnyKey(key)) else { continue }
            if case .bool = value { continue }
            if let text = value.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty { return text }
        }
        return nil
    }

    /// Массив строк или одна строка; пустые и не‑строки пропускаются.
    static func strings(_ c: KeyedDecodingContainer<AssistantAnyKey>, _ key: String) -> [String] {
        let k = AssistantAnyKey(key)
        if let list = try? c.decode([AssistantLossy<String>].self, forKey: k) {
            return list.compactMap { $0.value?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        if let one = try? c.decode(String.self, forKey: k) {
            let text = one.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? [] : [text]
        }
        return []
    }
}

/// Элемент массива, который не обязан разобраться: битый — nil, остальные не теряются.
struct AssistantLossy<Value: Decodable>: Decodable {
    var value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}

/// Реплика разговора для истории (`role`: "user" или "assistant").
struct AssistantTurn: Codable, Hashable, Sendable {
    var role: String
    var text: String
    /// Снимок к вопросу: имя файла в папке разговора (`NikaPhotos`). На сервер с историей не уходит.
    var photo: String? = nil
}

// MARK: - Каталог инструментов: общие (global.*) и студии (studio.*)

/// Что помощник может сделать в приложении — описания по‑русски, аргументы «тип — описание»
/// (тип: string, number, int, bool; «?» — необязательный). Сервер приводит значения к объявленному типу.
/// Инструменты, которые не меняют, а узнают, начинают описание со слов «Узнать» или «Назвать»: после них помощник
/// получает результат вторым кругом и отвечает своими словами.
enum AssistantToolCatalog {
    /// Инструмент «узнать» (описание начинается с «Узнать» / «Назвать»).
    static func isQuery(_ name: String, in tools: [AssistantTool]) -> Bool {
        guard let tool = tools.first(where: { $0.name == name }) else { return false }
        let head = tool.description.lowercased()
        return head.hasPrefix("узнать") || head.hasPrefix("назвать")
    }

    // Описания короткие: сервер оставляет от описания инструмента 400 знаков, от аргумента — 240, а весь каталог вместе с
    // инструментами экрана — 14 000 (`AssistantLimits`): что не поместилось, Ника не увидит.
    static let room = "string? — комната"
    static let roomOrCurrent = "string? — комната; нет — текущая"
    static let itemName = "string — предмет, как назвал человек"
    static let itemNameOptional = "string? — предмет; нет — выбранный"
    static let roomParts = "string? — dims (размеры), design, estimate, works, photos"

    /// Вкладки и «Мои объекты» — с именами, как на экране.
    private static func tabs(_ names: [String: String]) -> String {
        let notes: [AssistantTab: String] = [.objects: ": начатое"]
        return "string — " + AssistantTab.allCases.map { tab in
            "\(tab.rawValue) (\(names[AppGuide.tabID(tab)] ?? AppGuide.name(tab).ru)\(notes[tab] ?? ""))"
        }.joined(separator: ", ")
    }

    /// Места, у которых есть свой инструмент (скан, студия, пример, магазины, поддержка), в списках не повторяем.
    static let ownTools: Set<String> = ["scan", "ar", "house", "photoScan", "example", "studio", "stores", "support", "helper"]

    /// «Открыть в «Деньги»: Смета; Закупка; …» — по инструменту на вкладку. Список делится между описанием и аргументом:
    /// в одном поле он обрезался бы, и обрезанных мест Ника открыть не сможет.
    private static func places(_ context: AssistantContext) -> [AssistantTool] {
        let names = context.features
        let groups: [(tool: String, tabs: [AssistantTab])] = [("global.openHome", [.home]), ("global.openObjects", [.objects]), ("global.openMoney", [.money]),
                                                              ("global.openWorks", [.works]), ("global.openMore", [.search, .profile])]
        return groups.compactMap { group in
            // Способы снять комнату лежат в «Объектах», но туда со всем списком не влезут: их называет инструмент «Главной».
            let list = AppGuide.places.filter { place in
                group.tabs.contains(place.shelf == AppGuide.adding ? .home : place.tab) && !ownTools.contains(place.id) && (names.isEmpty || names[place.id] != nil)
            }.map { names[$0.id] ?? (context.english ? $0.en : $0.ru) }
            guard !list.isEmpty else { return nil }
            let shelf = group.tabs == [.home] ? [names["addRoom"] ?? AppGuide.adding] : []
            let titles = (group.tabs.map { names[AppGuide.tabID($0)] ?? AppGuide.name($0).ru } + shelf).map { "«\($0)»" }.joined(separator: ", ")
            var text = "Открыть в \(titles):"
            var tail: [String] = []
            for name in list {
                if tail.isEmpty, text.count + name.count + 2 <= AssistantLimits.toolDescription { text += " \(name);" } else { tail.append(name) }
            }
            let place = "string — название" + (tail.isEmpty ? " из списка" : "; ещё: " + tail.joined(separator: "; "))
            return AssistantTool(group.tool, String(text.dropLast()), args: ["place": place])
        }
    }

    /// Общие инструменты — работают с любого экрана. Названия мест — из `context.features` (на языке приложения), пусто — из
    /// карты приложения (`AppGuide`).
    static func global(context: AssistantContext) -> [AssistantTool] {
        let calculators = AssistantVocabulary.calculatorKinds.joined(separator: ", ")
        var tools: [AssistantTool] = [
            AssistantTool("global.openTab", "Открыть вкладку", args: ["tab": tabs(context.features)]),
        ]
        tools += places(context)
        tools += [
            AssistantTool("global.openRoom", "Открыть страницу комнаты или другой объект по названию",
                          args: ["room": "string — название", "part": roomParts]),
            AssistantTool("global.openStudio", "Открыть 3D‑студию («Открыть в 3D»): мебель, стены, отделка",
                          args: ["project": "string? — комната; нет — текущая", "mode": "string? — plan, inside, outside"]),
            AssistantTool("global.scan", "Снять камерой",
                          args: ["kind": "string — room (комната), house (дом снаружи: обход), ar (рулетка), photo (предмет или двор в 3D)"]),
            AssistantTool("global.calculator", "Открыть калькулятор и подставить названные величины",
                          args: ["kind": "string — \(calculators)",
                                 "area": "number? — м²", "length": "number? — м",
                                 "width": "number? — м (у strip — мм)",
                                 "height": "number? — м (у strip — мм)",
                                 "thickness": "number? — мм", "count": "int? — шт.", "layers": "int? — слоёв",
                                 "diameter": "number? — мм", "perimeter": "number? — м", "angle": "number? — уклон, градусы", "volume": "number? — м³"]),
            AssistantTool("global.openDemo", "Открыть пример «Дом в соснах»"),
            AssistantTool("global.budget", "Задать бюджет ремонта", args: ["amount": "number — сумма, рубли"]),
            AssistantTool("global.spend", "Записать трату в бюджет объекта",
                          args: ["amount": "number — сумма, рубли", "item": "string? — на что: плитка, доставка…"]),
        ]
        if context.deeds { tools += deeds } else { tools.append(AssistantTool("global.task", "Добавить задачу в объект", args: ["text": "string — что сделать"])) }
        // Кому: имя и слова — только если приложение умеет дела.
        let trades = "electrician, plumber, tiler, painter, plasterer, drywall, floorer, carpenter, roofer, mason, concrete, windows, doors, heating, furniture, cleaning, facade, demolition"
        var contact = ["role": "string? — foreman (прораб), designer, management (УК), supplier, store, brigade, master", "trade": "string? — " + trades,
                       "message": "bool? — написать, а не позвонить"]
        if context.deeds {
            contact["name"] = "string? — имя, как сказали: «Сергею»"
            contact["text"] = "string? — что написать"
        }
        tools += [
            AssistantTool("global.note", "Записать в журнал объекта", args: ["text": "string — текст записи"]),
            AssistantTool("global.objectKind", "Запомнить тип объекта",
                          args: ["kind": "string — apartment, house, premises (помещение)", "floor": "int? — этаж"]),
            AssistantTool("global.contact", "Позвонить или написать человеку: кнопку нажмёт он сам", args: contact),
            AssistantTool("global.stores", "Строительные магазины рядом", args: ["query": "string? — что искать: «магазин плитки»"]),
            AssistantTool("global.support", "Поддержка приложения: чат или живой оператор", args: ["operator": "bool? — позвать оператора"]),
            AssistantTool("global.tour", "Экскурсия по приложению"),
            AssistantTool("global.point", "Показать пальцем, куда нажать, — на «как …» и «где …» о приложении", args: ["name": "string — место, как в «открыть»"]),
            // «Закройся» и «сверни» — о помощнике. Без этих слов здесь ближайшее по смыслу действие — открыть вкладку.
            AssistantTool("global.cancel", "Замолчать или убрать себя с экрана: «стоп», «сверни», «закройся», «не мешай». Вкладку не открывай"),
        ]
        return tools
    }

    /// Дела (`NikaDeed`) — с любого экрана. Срок — словами человека: дату считает телефон, а не модель. Что именно отметить или
    /// перенести, тоже ищет телефон: списки людей, платежей и покупок для этого на сервер не уходят.
    private static let deeds: [AssistantTool] = [
        AssistantTool("global.task", "Добавить задачу в объект",
                      args: ["text": "string — что сделать, без срока", "when": "string? — срок словами: «завтра в 9»", "who": "string? — кому поручено"]),
        AssistantTool("global.move", "Перенести срок задачи или платежа", args: ["name": "string? — чего; нет — последней задачи", "when": "string — новый срок словами"]),
        AssistantTool("global.mark", "Отметить: задача сделана, купили, оплатили",
                      args: ["name": "string? — что именно", "kind": "string? — task, purchase, payment", "amount": "number? — сколько заплатили, рубли"]),
        AssistantTool("global.remark", "Записать замечание: скол, протекает", args: ["text": "string — что не так", "room": "string? — комната"]),
        AssistantTool("global.buy", "Добавить в закупку", args: ["items": "string — что и сколько: «два мешка клея, затирка»"]),
        AssistantTool("global.work", "Поставить работу в график", args: ["title": "string — работа", "room": "string? — где", "when": "string? — начало словами", "days": "int? — сколько дней", "who": "string? — кто"]),
        AssistantTool("global.like", "Повторить отделку другой комнаты («как в спальне»)",
                      args: ["from": "string — комната‑образец", "room": roomOrCurrent, "what": "string? — walls, floor, ceiling; нет — всё"]),
        AssistantTool("global.photo", "Показать фото объекта по описанию", args: ["query": "string — что на фото, где и когда: «трубы в гостиной до штукатурки»"]),
        AssistantTool("global.recall", "Узнать из записей объекта: договорённости, решения", args: ["query": "string — о чём"]),
    ]

    /// Инструменты открытой 2D/3D‑студии — все команды `StudioCommand`.
    static let studio: [AssistantTool] = [
        AssistantTool("studio.mode", "Переключить вид студии", args: ["mode": "string — plan (план), inside (3D внутри), outside (вид снаружи)"]),
        AssistantTool("studio.add", "Поставить мебель из каталога",
                      args: ["kind": "string — sofa, bed, table, chair, storage, kitchen, appliance, toilet, sink, shower, bathtub, washer, mirror, decor, plant, light, desk, tv",
                             "room": roomOrCurrent, "near": "string? — у чего: window, door, wall, center"]),
        AssistantTool("studio.deleteSelected", "Удалить выбранный предмет"),
        AssistantTool("studio.duplicateSelected", "Дублировать выбранный предмет"),
        AssistantTool("studio.rotateSelected", "Повернуть выбранный предмет", args: ["degrees": "number? — градусы по часовой; нет — 90"]),
        AssistantTool("studio.finish", "Отделка поверхности",
                      args: ["surface": "string — floor (пол), walls (стены), ceiling (потолок), skirting (плинтус)",
                             "query": "string — материал или цвет: «дуб»", "room": room]),
        AssistantTool("studio.daylight", "Время суток для света в 3D", args: ["hour": "number — часы 0…24, например 18.5"]),
        AssistantTool("studio.camera", "Ракурс камеры", args: ["view": "string — top (сверху), corner (из угла), door (от двери), eye (на уровне глаз)"]),
        AssistantTool("studio.level", "Перейти на этаж", args: ["number": "int — этаж, с 1"]),
        AssistantTool("studio.undo", "Отменить последнее действие"),
        AssistantTool("studio.redo", "Вернуть отменённое"),
        AssistantTool("studio.measure", "Включить рулетку"),
        AssistantTool("studio.render", "Сделать рендер текущего вида"),
        AssistantTool("studio.walk", "Начать прогулку"),
        AssistantTool("studio.cineTour", "Снять видеоролик прогулки"),
        AssistantTool("studio.removeItem", "Убрать предмет по названию", args: ["name": itemName, "room": room]),
        AssistantTool("studio.selectItem", "Выбрать предмет по названию", args: ["name": itemName, "room": room]),
        AssistantTool("studio.moveItem", "Сдвинуть предмет",
                      args: ["name": itemNameOptional,
                             "direction": "string? — left, right, forward, back, center, wall (спиной к стене)",
                             "meters": "number? — на сколько, м",
                             "toward": "string? — к чему: окно, стена, угол, предмет"]),
        AssistantTool("studio.rotateItem", "Повернуть предмет", args: ["name": itemNameOptional, "degrees": "number? — градусы по часовой; нет — 90"]),
        AssistantTool("studio.resizeItem", "Задать размеры предмета (итоговые)",
                      args: ["name": itemNameOptional, "width": "number? — ширина, м", "depth": "number? — глубина, м",
                             "height": "number? — высота, м"]),
        AssistantTool("studio.recolorItem", "Перекрасить предмет", args: ["name": itemNameOptional, "color": "string — цвет словом или #RRGGBB"]),
        AssistantTool("studio.replaceItem", "Заменить предмет другим из каталога",
                      args: ["name": itemName, "kind": "string — на что: «круглый стол»"]),
        AssistantTool("studio.addWall", "Поставить перегородку поперёк комнаты",
                      args: ["room": room, "axis": "string? — x, y, along (вдоль длинной стороны), across (поперёк)",
                             "at": "number? — где, доля 0…1; нет — посередине"]),
        AssistantTool("studio.removeWall", "Убрать стену или перегородку", args: ["room": room, "number": "int? — номер стены; нет — выбранная"]),
        AssistantTool("studio.setWallLength", "Задать длину стены", args: ["room": room, "number": "int — номер стены", "meters": "number — длина, м"]),
        AssistantTool("studio.setCeilingHeight", "Задать высоту потолка", args: ["room": room, "meters": "number — высота, м"]),
        AssistantTool("studio.addOpening", "Добавить дверь, окно, арку или проём",
                      args: ["kind": "string — door, window, arch, opening", "room": room, "wall": "int? — номер стены; нет — подходящая",
                             "width": "number? — ширина, м"]),
        AssistantTool("studio.removeOpening", "Убрать дверь, окно, арку или проём",
                      args: ["kind": "string? — door, window, arch, opening", "room": room, "wall": "int? — номер стены"]),
        AssistantTool("studio.listItems", "Назвать, что стоит в комнате", args: ["room": room]),
        AssistantTool("studio.listDetails", "Назвать, что нашёл скан: короба, ниши, радиаторы…", args: ["room": room]),
        // Что значат слова — в описании: аргумент длиннее 240 знаков сервер обрежет, и конец списка Ника не увидит. Прогулка,
        // рулетка, поиск мебели и «на уровне глаз» — свои инструменты.
        AssistantTool("studio.open", "Открыть в студии: settings — вид и привязки, sheet-furniture — каталог, share-plan — картинка, window — вид из окна, networks — электрика и трубы",
                      args: ["what": "string — estimate, settings, sheet-furniture, sheet-rooms, sheet-walls, sheet-finish, sheet-close, share, drawings, dxf, share-plan, fit, ai-design, draft, hd, window, 360, networks, object-size"]),
        AssistantTool("studio.viewPref", "Лист «Вид»: включить или выключить",
                      args: ["pref": "string — snapWalls, snapObjects, snapGrid (привязки), lockWalls (закрепить стены), hideFurniture, dimsInside, dimsOutside (размеры), lightBackground (светлый фон студии; выключить — чёрный)",
                             "on": "bool — включить"]),
        AssistantTool("studio.units", "Единицы размеров в студии", args: ["units": "string — cm, m, mm"]),
        AssistantTool("studio.mirrorItem", "Отразить предмет зеркально", args: ["name": itemNameOptional]),
        AssistantTool("studio.elevateItem", "Поднять или опустить предмет",
                      args: ["name": itemNameOptional, "meters": "number — высота низа над полом, м"]),
        AssistantTool("studio.renameRoom", "Переименовать комнату", args: ["room": room, "name": "string — новое название"]),
        AssistantTool("studio.addRoom", "Добавить комнату рядом с остальными",
                      args: ["name": "string? — название", "width": "number? — ширина, м", "depth": "number? — длина, м"]),
        AssistantTool("studio.deleteRoom", "Удалить комнату (можно отменить)", args: ["room": room]),
        AssistantTool("studio.searchCatalog", "Найти мебель в каталоге студии", args: ["query": "string — что искать: «торшер»"]),
        AssistantTool("studio.aspect", "Формат кадра для снимка", args: ["aspect": "string — 4:3, 16:9, 9:16"]),
    ]
}

// MARK: - План просьбы: шаги и цена до запуска

/// Шаг плана в панели («Поняла так: 1… 2… 3…»): что будет сделано и сколько стоит.
struct AssistantPlanStep: Equatable, Sendable {
    var title: String
    /// Цена шага в кредитах: nil — бесплатно, 0 — из пакета.
    var credits: Int?
    /// Шаг делает нейросеть (рендер, кино‑прогулка) — помечен «Сделает ИИ».
    var byAI: Bool
    /// Цену назовёт экран перед запуском (видеоролик прогулки) — в плане не «бесплатно».
    var priceLater = false
}

enum AssistantStepPlan {
    /// Шаги по действиям ответа: рискованное — словами вопроса (`phrase`), остальное — как в панели, иначе описание
    /// инструмента. Цена — у рендера (`renderCredits`), остальное бесплатно.
    static func steps(_ actions: [AssistantAction], context: AssistantContext, tools: [AssistantTool], renderCredits: Int?,
                      phrase: (AssistantRisk) -> String) -> [AssistantPlanStep] {
        actions.map { action in
            let risk = AssistantRisk.of(action, context: context)
            let title: String
            if let risk {
                title = upperFirst(phrase(risk))
            } else if let command = AssistantActionMapper.command(action, context: context) {
                title = AssistantTitles.title(command, en: context.english, imperial: context.imperial)
            } else if let tool = tools.first(where: { $0.name == action.name }) {
                title = tool.description
            } else {
                title = action.name
            }
            return AssistantPlanStep(title: title, credits: risk == .render ? renderCredits : nil, byAI: risk?.isPaid == true, priceLater: risk == .cineTour)
        }
    }

    /// Сколько кредитов спишется за весь план.
    static func total(_ steps: [AssistantPlanStep]) -> Int { steps.compactMap(\.credits).reduce(0, +) }

    /// Карточка плана — когда шагов больше одного или есть работа нейросети; один простой шаг — обычный вопрос.
    static func showsCard(_ steps: [AssistantPlanStep]) -> Bool { steps.count > 1 || steps.contains { $0.byAI } }

    /// Сколько останется после плана; nil — баланс не знаем.
    static func left(balance: Int?, steps: [AssistantPlanStep]) -> Int? { balance.map { $0 - total(steps) } }

    private static func upperFirst(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }
}

// MARK: - Что видит Ника и что она запоминает (настройки «Голос Ники»)

/// Какие разделы открытого объекта помощник получает в запросе. Выключенное не уходит ни в сводку, ни в описание экрана:
/// помощник честно скажет, что не видит, и где это включить.
struct AssistantAccess: Equatable, Sendable {
    /// Смета, бюджет, траты, платежи по договору и закупка.
    var money = true
    /// Фото объекта (подписи) и акты.
    var photos = true
    /// Команда (только роли) и дневник объекта.
    var team = true

    /// Экраны, где на виду деньги: смета, закупка, сводка объекта (бюджет и платежи).
    static let moneyScreens: Set<String> = ["shopping", "estimate", "object"]

    /// Описание экрана для запроса: без доступа к деньгам у экранов денег — пусто (название экрана остаётся).
    /// Одно правило для голоса, чата и поддержки. `id` nil — экран без имени: деньги скрыты — суммы на нём могли бы уйти, не отдаём.
    func screenDetails(id: String?, details: String) -> String {
        guard !money else { return details }
        guard let id, !Self.moneyScreens.contains(id) else { return "" }
        // И на прочих экранах строка с суммой не уходит: скрыли деньги — значит, все.
        return details.split(separator: "\n", omittingEmptySubsequences: false).filter { !Self.hasMoney($0) }.joined(separator: "\n")
    }

    private static func hasMoney(_ line: Substring) -> Bool {
        line.contains { "₽$€₸¥£".contains($0) } || line.range(of: #"\d\s?(руб|тыс\.? ?р|млн)"#, options: .regularExpression) != nil
    }

    /// Строка сводки о скрытом; nil — видно всё.
    var hiddenNote: String? {
        var parts: [String] = []
        if !money { parts.append("смета, бюджет, траты, платежи и закупка") }
        if !photos { parts.append("фото и акты") }
        if !team { parts.append("команда и дневник") }
        guard !parts.isEmpty else { return nil }
        return "Человек скрыл от помощника: " + parts.joined(separator: "; ")
            + ". Об этом не гадай: скажи, что не видишь, и предложи открыть «Голос Ники» — там «Что видит», где это включается."
    }
}

/// «Запомнить это?»: факты, которые помощник хочет запомнить, сначала показываются человеку. Попросил сам («запомни…») —
/// запоминаются сразу.
enum AssistantMemoryOffer {
    static let limit = 3

    private static let askWords = ["запомни", "запиши себе", "не забудь", "remember", "keep in mind", "don't forget", "dont forget",
                                   "recuerda", "no olvides", "记住", "别忘"]

    private static let selfWords = ["меня зовут", "зови меня", "зовите меня", "называй меня", "называйте меня", "давай на ты", "давай на вы",
                                    "давайте на ты", "давайте на вы", "my name is", "call me", "me llamo", "llámame", "tutéame"]

    /// Человек сам попросил запомнить.
    static func asked(_ said: String) -> Bool {
        let text = said.lowercased()
        // Имя и обращение человек называет, чтобы их помнили: карточки «Запомнить это?» в звонке нет.
        let words = " " + text.split { !$0.isLetter }.joined(separator: " ") + " "
        return askWords.contains { text.contains($0) } || selfWords.contains { words.contains(" " + $0 + " ") }
            || ["我叫", "叫我"].contains { text.contains($0) }
    }

    /// Что предложить: уже предложенное — первым, без повторов и без того, что уже в памяти; не больше `limit`.
    static func offer(_ facts: [String], pending: [String], known: [String]) -> [String] {
        let knownKeys = Set(known.map(AssistantMemoryStore.normalized))
        var out: [String] = []
        var keys: [String] = []
        for fact in pending + facts {
            let text = fact.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = AssistantMemoryStore.normalized(text)
            guard !key.isEmpty, text.count <= 300, !knownKeys.contains(key),
                  !keys.contains(where: { $0 == key || AssistantMemoryStore.sameFact($0, key) }) else { continue }
            out.append(text)
            keys.append(key)
            if out.count == limit { break }
        }
        return out
    }
}

// MARK: - «Что делал ИИ»: какие действия помощника попадают в журнал

/// Журнал на устройстве (AIActionLog, «История кредитов» → «ИИ») — о том, что помощник поменял за человека: бюджет,
/// траты, задачи, записи, правки в студии, плане, мебели, списке покупок, объекте и смете. Переходы, вид (камера, свет,
/// этаж), вопросы не записываются, платное (рендер, видеоролик) — тоже: у него своя строка в истории кредитов.
enum AssistantJournal {
    /// Экраны, где каждое действие помощника — сразу сохранённая правка: список покупок, объект, смета.
    static let editingScreens: Set<String> = ["shop", "obj", "estimate"]
    /// «Правка плана», «Студия комнаты» и калькулятор правят черновик (его можно и не сохранить): из них в журнал
    /// идёт только сохранение.
    static let savingActions: Set<String> = ["plan.save", "calc.save"]

    /// Действие экрана (`AssistantScreens`) — в журнал? Вопросы («Узнать…», «Назвать…») — нет.
    static func recordsScreenAction(_ name: String, tools: [AssistantTool]) -> Bool {
        guard !AssistantToolCatalog.isQuery(name, in: tools) else { return false }
        let key = AssistantActionMapper.normalized(name)
        if savingActions.contains(key) { return true }
        guard let dot = key.firstIndex(of: ".") else { return false }
        return editingScreens.contains(String(key[..<dot]))
    }

    /// Ответы экранов «делать нечего»: действие прошло, но ничего не поменялось — в журнал не идут.
    static let unchangedTitles = ["Купленного в списке нет", "Правок нет — сохранять нечего", "Углы уже прямые.", "«%@» и так не оплачен"]

    /// Заголовок итога — «делать нечего»? `tr` — перевод ключа на язык приложения.
    static func isUnchanged(_ title: String, tr: (String) -> String) -> Bool {
        unchangedTitles.contains { key in
            let parts = tr(key).components(separatedBy: "%@")
            guard parts.count == 2 else { return title == parts.joined() }
            return title.count > parts[0].count + parts[1].count && title.hasPrefix(parts[0]) && title.hasSuffix(parts[1])
        }
    }

    /// Имя для журнала, если команда меняет данные человека; nil — переход, вид, вопрос или платное.
    static func tool(for command: AssistantCommand) -> String? {
        switch command {
        case .budget: return "global.budget"
        case .spend: return "global.spend"
        case .task: return "global.task"
        case .note: return "global.note"
        case .objectKind: return "global.objectKind"
        case .studio(let studio): return tool(for: studio)
        default: return nil
        }
    }

    static func tool(for command: StudioCommand) -> String? {
        switch command {
        case .add: return "studio.add"
        case .deleteSelected: return "studio.deleteSelected"
        case .duplicateSelected: return "studio.duplicateSelected"
        case .rotateSelected: return "studio.rotateSelected"
        case .finish: return "studio.finish"
        case .undo: return "studio.undo"
        case .redo: return "studio.redo"
        case .removeItem: return "studio.removeItem"
        case .moveItem: return "studio.moveItem"
        case .rotateItem: return "studio.rotateItem"
        case .resizeItem: return "studio.resizeItem"
        case .recolorItem: return "studio.recolorItem"
        case .replaceItem: return "studio.replaceItem"
        case .addWall: return "studio.addWall"
        case .removeWall: return "studio.removeWall"
        case .setWallLength: return "studio.setWallLength"
        case .setCeilingHeight: return "studio.setCeilingHeight"
        case .addOpening: return "studio.addOpening"
        case .removeOpening: return "studio.removeOpening"
        case .mirrorItem: return "studio.mirrorItem"
        case .elevateItem: return "studio.elevateItem"
        case .renameRoom: return "studio.renameRoom"
        case .addRoom: return "studio.addRoom"
        case .deleteRoom: return "studio.deleteRoom"
        // Вид, прогулка, вопросы, панели студии, единицы, поиск в каталоге и формат кадра — не правка;
        // рендер и видеоролик — в истории кредитов.
        default: return nil
        }
    }
}

// MARK: - Действие сервера → команда приложения

/// Действие из ответа сервера → `AssistantCommand`. Терпимо к форме: имя без области («removeItem»), с «_» и «-»,
/// значения строкой («20 см», «полтора метра»), синонимы по‑русски («спальня», «окно», «пол»). Не понятно — nil.
enum AssistantActionMapper {
    /// Дело из ответа сервера: задача со сроком, отметка, замечание, закупка, человек по имени. Спрашивать раньше `command`; nil —
    /// это обычная команда.
    static func deed(_ action: AssistantAction, context: AssistantContext, now: Date = Date(), calendar: Calendar = .current) -> NikaDeed? {
        let key = normalized(action.name), a = Args(action)
        func when(_ text: String?) -> (when: NikaWhen, rest: String)? { text.flatMap { NikaWhen.find(in: $0, now: now, calendar: calendar) } }
        func mark(_ kind: NikaMark.Kind?) -> NikaMark { NikaMark(name: a.string("name", "title", "stage", "what"), kind: kind, amount: a.number("amount", "price", "sum").flatMap { $0 > 0 && $0 < 1e12 ? $0 : nil }) }
        switch key.hasPrefix("global.") ? String(key.dropFirst("global.".count)) : key {
        case "task", "addtask":
            guard let text = a.string("text", "title", "task") else { return nil }
            // Срок могли оставить и в самом тексте: тот же — из названия убираем.
            let spoken = when(a.string("when", "due", "date", "deadline")), inside = when(text)
            let title = inside.map { spoken == nil || spoken?.when.day == $0.when.day ? $0.rest : text } ?? text
            return .task(title.isEmpty ? text : title.prefix(1).uppercased() + title.dropFirst(), when: spoken?.when ?? inside?.when, who: a.string("who", "assignee"))
        case "move", "reschedule", "movetask":
            guard let to = when(a.string("when", "due", "date", "to")) else { return nil }
            return .move(NikaMark(name: a.string("name", "title", "task"), kind: a.string("kind", "type") == "payment" ? .payment : .task), to: to.when)
        case "mark", "done", "complete": return .mark(mark(a.string("kind", "type").flatMap { NikaMark.Kind(rawValue: $0.lowercased()) }))
        case "taskdone": return .mark(mark(.task))
        case "bought": return .mark(mark(.purchase))
        case "paid", "paystage": return .mark(mark(.payment))
        case "remark", "issue", "addremark":
            guard let text = a.string("text", "title", "what") else { return nil }
            return .remark(text.prefix(1).uppercased() + text.dropFirst(), room: a.string("room", "place"))
        case "buy", "addtolist":
            let list = NikaPurchase.list(a.string("items", "name", "text", "what") ?? "")
            // Количество могли прислать отдельно.
            guard list.count == 1, list[0].count == nil, let count = a.number("quantity", "count"), count > 0 else { return list.isEmpty ? nil : .buy(list) }
            return .buy([NikaPurchase(name: list[0].name, count: count, unit: a.string("unit") ?? list[0].unit)])
        case "work", "addwork", "schedule":
            guard let title = a.string("title", "text", "work") else { return nil }
            return .work(title.prefix(1).uppercased() + title.dropFirst(), place: a.string("room", "place"), start: when(a.string("when", "start", "date"))?.when,
                         days: a.int("days", "duration").flatMap { (1...365).contains($0) ? $0 : nil }, who: a.string("who", "assignee"))
        case "like", "sameas":
            guard let from = a.string("from", "sample") else { return nil }
            let said = (a.string("what", "surface") ?? "").lowercased()
            let named = [AssistantSurface.walls, .floor, .ceiling].filter { said.contains($0.rawValue) }
            return .like(from, room: a.string("room", "to").flatMap { here($0) ? nil : $0 } ?? context.currentRoom, surfaces: named.isEmpty ? NikaLook.surfaces(said) : named)
        case "photo", "findphoto", "photos": return a.string("query", "text", "what").map { .photo($0) }
        case "recall", "remember", "find": return a.string("query", "text", "what").map { .recall($0) }
        case "contact", "call", "message", "write":
            let name = a.string("name", "person"), text = a.string("text", "words")
            guard name != nil || text != nil, case .contact(let role, let trade, let message)? = command(action, context: context) ?? .contact(role: nil, trade: nil, message: text != nil) else { return nil }
            return .reach(NikaReach(name: name, role: role, trade: trade, message: message || text != nil, text: text))
        default: return nil
        }
    }

    static func command(_ action: AssistantAction, context: AssistantContext) -> AssistantCommand? {
        let key = normalized(action.name)
        guard !key.isEmpty else { return nil }
        var scope = ""
        var tool = key
        if let dot = key.lastIndex(of: ".") {
            scope = String(key[..<dot])
            tool = String(key[key.index(after: dot)...])
        }
        let a = Args(action)
        switch scope {
        case "global": return global(tool, a, context)
        case "studio": return studio(tool, a, context).map { AssistantCommand.studio($0) }
        case "": return global(tool, a, context) ?? studio(tool, a, context).map { AssistantCommand.studio($0) }
        default: return nil
        }
    }

    /// «studio.removeItem», «Studio_Remove_Item», «studio/removeItem» → «studio.removeitem»; «removeItem» → «removeitem».
    static func normalized(_ name: String) -> String {
        var text = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !text.contains("."), let cut = text.firstIndex(where: { "_- /:".contains($0) }), ["global", "studio"].contains(String(text[..<cut])) {
            text.replaceSubrange(cut...cut, with: ".")
        }
        text = text.replacingOccurrences(of: "/", with: ".").replacingOccurrences(of: ":", with: ".")
        return text.filter { !["_", "-", " "].contains($0) }.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
    }

    /// Аргументы действия: ключи без регистра и «_», значения — строкой, числом, метрами.
    struct Args {
        var values: [String: AssistantValue] = [:]

        init(_ action: AssistantAction) {
            for (key, value) in action.args { values[AssistantActionMapper.normalized(key)] = value }
        }

        func raw(_ keys: [String]) -> AssistantValue? {
            for key in keys { if let v = values[AssistantActionMapper.normalized(key)] { return v } }
            return nil
        }

        func string(_ keys: String...) -> String? {
            for key in keys {
                guard let v = values[AssistantActionMapper.normalized(key)], let text = v.string?.trimmingCharacters(in: .whitespacesAndNewlines) else { continue }
                if text.isEmpty || ["null", "nil", "none", "undefined"].contains(text.lowercased()) { continue }
                return text
            }
            return nil
        }

        func number(_ keys: String...) -> Double? {
            for key in keys {
                guard let v = values[AssistantActionMapper.normalized(key)], let n = AssistantActionMapper.number(v) else { continue }
                return n
            }
            return nil
        }

        func int(_ keys: String...) -> Int? {
            for key in keys {
                guard let v = values[AssistantActionMapper.normalized(key)], let n = AssistantActionMapper.number(v), abs(n) < 100_000 else { continue }
                return Int(n.rounded())
            }
            return nil
        }

        func bool(_ keys: String...) -> Bool? {
            for key in keys { if let b = values[AssistantActionMapper.normalized(key)]?.bool { return b } }
            return nil
        }

        /// Длина в метрах: «20 см», «1200 мм», «2,5 м», 2.5; число без единиц больше `limit` — сантиметры (больше 1000 — мм).
        func meters(_ keys: String..., limit: Double) -> Double? {
            for key in keys {
                guard let v = values[AssistantActionMapper.normalized(key)] else { continue }
                switch v {
                case .bool: continue
                case .number(let n):
                    guard n.isFinite, n > 0 else { continue }
                    return AssistantActionMapper.bare(n, limit: limit)
                case .string(let s):
                    let lower = s.lowercased()
                    guard let n = AssistantActionMapper.number(v), n > 0 else { continue }
                    if lower.contains("мм") || lower.contains("mm") || lower.contains("миллиметр") || lower.contains("millimet") { return n / 1000 }
                    if lower.contains("см") || lower.contains("cm") || lower.contains("сантиметр") || lower.contains("centimet") { return n / 100 }
                    if lower.contains("м") || lower.contains("m") { return n }
                    return AssistantActionMapper.bare(n, limit: limit)
                }
            }
            return nil
        }
    }

    static func bare(_ n: Double, limit: Double) -> Double { n > 1000 ? n / 1000 : (n > limit ? n / 100 : n) }

    /// Число из значения: 2.5, «2,5», «полтора», «20 тысяч», «-90», «минус 90».
    static func number(_ value: AssistantValue) -> Double? {
        switch value {
        case .bool: return nil
        case .number(let n): return n.isFinite ? n : nil
        case .string(let s):
            let text = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard let n = AssistantVocabulary.amount(text) ?? value.number, n.isFinite else { return nil }
            let negative = text.hasPrefix("-") || text.hasPrefix("−") || text.hasPrefix("минус") || text.hasPrefix("minus")
            return negative ? -abs(n) : n
        }
    }

    // MARK: Общие

    static func global(_ tool: String, _ a: Args, _ ctx: AssistantContext) -> AssistantCommand? {
        switch tool {
        case "opentab", "tab": return tab(a.string("tab", "name", "id")).map { AssistantCommand.openTab($0) }
        case "openfeature", "feature", "openplace", "openhome", "openobjects", "opendesign", "openmoney", "openworks", "openmore":
            if let id = feature(a.string("place", "id", "feature", "name"), ctx) {
                // «Где нельзя сверлить на кухне»: комнату и слой ответ не несёт — берём из самих слов, как без связи.
                if id == "engineering" { AssistantVocabulary.prepareEngineering(ctx) }
                if id == "parcel", let kind = ParcelAsk.kind(in: ctx.said) { ParcelAsk.pending = (kind, Date()) }
                return AppGuide.command(id)
            }
            // Место не узнали, а раздел назван верно — открыть хотя бы его.
            let tabs: [String: AssistantTab] = ["openhome": .home, "openobjects": .objects, "opendesign": .design, "openmoney": .money, "openworks": .works, "openmore": .profile]
            return tabs[tool].map { AssistantCommand.openTab($0) }
        case "openroom", "room":
            guard let name = a.string("room", "name", "project") else { return nil }
            return .openRoom(name, part: a.string("part", "tab").flatMap { roomPart($0) })
        case "openstudio", "studio":
            let project = a.string("project", "room", "name").flatMap { here($0) ? nil : $0 }
            return .openStudio(project: project, mode: mode(a.string("mode", "view")))
        case "scan": return .scan(scan(a.string("kind", "type", "mode")) ?? .room)
        case "calculator", "calc", "opencalculator":
            guard let kind = a.string("kind", "type", "id").flatMap({ AssistantVocabulary.calculatorKind($0) }) else { return nil }
            var values: [String: Double] = [:]
            for field in AssistantVocabulary.calculatorFields(kind) {
                if let v = a.raw([field.key]), let n = convert(v, to: field.unit), n > 0 { values[field.key] = n }
            }
            // «Обои на комнату 5 на 4» сервер присылает сторонами: периметр и площадь считаем сами, а не теряем размер.
            if let length = a.meters("length", limit: 100), let width = a.meters("width", limit: 100), length > 0, width > 0 {
                let tall = a.meters("height", "thickness", limit: 10)
                for (key, value) in AssistantVocabulary.calculatorValues(kind, length: length, width: width, height: tall) where values[key] == nil { values[key] = value }
            }
            return .calculator(kind: kind, values: values)
        case "opendemo", "demo": return .openDemo
        case "budget", "setbudget":
            guard let amount = a.number("amount", "value", "sum", "budget"), amount > 0, amount < 1e12 else { return nil }
            return .budget(amount)
        case "spend", "expense", "addexpense":
            guard let amount = a.number("amount", "value", "sum"), amount > 0, amount < 1e12 else { return nil }
            return .spend(amount, item: a.string("item", "category", "what").flatMap { AssistantVocabulary.spendItem($0) })
        case "task", "addtask": return a.string("text", "title", "task").map { AssistantCommand.task($0) }
        case "note", "addnote", "log": return a.string("text", "note", "title").map { AssistantCommand.note($0) }
        case "objectkind", "object":
            guard let kind = objectKind(a.string("kind", "type")) else { return nil }
            let floor = a.int("floor", "level").flatMap { $0 >= 0 && $0 < 200 ? $0 : nil }
            return .objectKind(kind: kind, floor: kind == "house" ? nil : floor)
        case "contact", "call", "message", "write":
            let role = a.string("role").flatMap { AssistantVocabulary.contactRole($0) }
            let trade = a.string("trade", "specialty", "who").flatMap { AssistantVocabulary.contactTrade($0) }
            let message = a.bool("message", "text", "sms") ?? (tool == "message" || tool == "write")
            return .contact(role: role, trade: trade, message: message)
        case "stores", "shops", "findstores": return .stores(query: a.string("query", "what", "text"))
        case "support", "operator":
            return .support(operator: a.bool("operator", "human", "live") ?? (tool == "operator"))
        case "help": return .help(a.string("topic", "query", "text"))
        case "tour", "apptour": return .tour
        case "point", "showhow", "highlight":
            guard let id = a.string("place", "id", "name", "feature").flatMap({ AppGuide.id(named: $0) }), let place = AppGuide.destination(id) else { return nil }
            // Кнопками туда не показать (профиль, комната) — просто открываем.
            return FingerPath.route(to: place) == nil ? .openFeature(id) : .point(id)
        case "cancel", "stop": return .cancel
        default: return nil
        }
    }

    static func here(_ text: String) -> Bool {
        ["здесь", "тут", "текущая", "текущий", "текущую", "эта", "эту", "current", "here", "this"].contains(text.lowercased())
    }

    /// Вкладка по имени — и по прежним: «estimate», «студия», «project».
    static func tab(_ text: String?) -> AssistantTab? {
        guard let text = text?.lowercased() else { return nil }
        if let tab = AssistantTab(rawValue: text) { return tab }
        // «Объекты» — раньше «объекта»: «объекты».hasPrefix("объект") тоже верно.
        let map: [(String, AssistantTab)] = [("мои об", .objects), ("объекты", .objects), ("объектов", .objects), ("проекты", .objects), ("проектов", .objects),
                                             ("objects", .objects), ("projects", .objects), ("sites", .objects), ("my projects", .objects),
                                             ("глав", .home), ("дом", .home), ("объект", .home), ("проект", .home), ("main", .home), ("project", .home), ("site", .home),
                                             ("смет", .money), ("деньг", .money), ("estimate", .money), ("дизайн", .design), ("студи", .design), ("studio", .design),
                                             ("работ", .works), ("jobs", .works), ("поиск", .search), ("найти", .search), ("find", .search),
                                             ("профил", .profile), ("настрой", .profile), ("settings", .profile)]
        return map.first { text.hasPrefix($0.0) }?.1
    }

    static func roomPart(_ text: String) -> AssistantRoomPart? {
        let key = text.lowercased()
        if let part = AssistantRoomPart(rawValue: key) { return part }
        return AssistantRoomPart.allCases.first { part in AssistantTitles.partNames[part].map { key.hasPrefix($0.0.prefix(4)) || key.hasPrefix($0.1.prefix(5)) } ?? false }
    }

    /// id места: по id (без регистра), по названию из `context.features` (язык приложения) или из карты — русскому, английскому, прежнему.
    static func feature(_ text: String?, _ ctx: AssistantContext) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        func plain(_ s: String) -> String { s.lowercased().replacingOccurrences(of: "ё", with: "е").replacingOccurrences(of: "‑", with: "-") }
        let wanted = plain(text)
        let shown = ctx.features.sorted { $0.key < $1.key }
        if let hit = shown.first(where: { plain($0.value) == wanted }) { return hit.key }
        if let place = AppGuide.place(named: text) { return place.id }
        // Имя досталось вкладке, а просят функцию: «DESIGN» — «Дизайн по фото».
        if let place = AppGuide.places.first(where: { $0.id.lowercased() == wanted }) { return place.id }
        guard wanted.count >= 4 else { return nil }
        // Назвали не целиком: ближе то, что с этого начинается, и более короткое — «план» это «План по фото», а не «Сравнить с планом».
        var names: [(id: String, name: String)] = shown.map { (id: $0.key, name: plain($0.value)) }
        for place in AppGuide.places { names += [(id: place.id, name: plain(place.ru)), (id: place.id, name: plain(place.en))] }
        func rank(_ name: String) -> Int { (name.hasPrefix(wanted) ? 0 : 1_000) + name.count }
        return names.filter { $0.name.contains(wanted) }.min { a, b in (rank(a.name), a.id) < (rank(b.name), b.id) }?.id
    }

    static func mode(_ text: String?) -> AssistantStudioMode? {
        guard let text = text?.lowercased() else { return nil }
        if let m = AssistantStudioMode(rawValue: text) { return m }
        if text.hasPrefix("план") || text == "2d" || text == "top" { return .plan }
        if text.hasPrefix("снаруж") || text.hasPrefix("фасад") || text.hasPrefix("outdoor") || text == "exterior" { return .outside }
        if text.hasPrefix("3d") || text.hasPrefix("внутр") || text.hasPrefix("3д") || text == "interior" { return .inside }
        return nil
    }

    static func scan(_ text: String?) -> AssistantScan? {
        guard let text = text?.lowercased() else { return nil }
        if let s = AssistantScan(rawValue: text) { return s }
        if text.hasPrefix("комнат") || text.hasPrefix("лидар") || text == "lidar" { return .room }
        if text.hasPrefix("дом") || text.hasPrefix("обмер") || text.hasPrefix("макет") { return .house }
        if text.hasPrefix("рулет") || text.hasPrefix("ar") || text.hasPrefix("ар") || text == "tape" { return .ar }
        if text.hasPrefix("фото") || text == "photos" { return .photo }
        return nil
    }

    static func objectKind(_ text: String?) -> String? {
        guard let text = text?.lowercased() else { return nil }
        if ["apartment", "house", "premises"].contains(text) { return text }
        if text.hasPrefix("квартир") || text.hasPrefix("flat") || text.hasPrefix("студи") { return "apartment" }
        if text.hasPrefix("дом") || text.hasPrefix("дач") || text.hasPrefix("коттедж") || text.hasPrefix("cottage") { return "house" }
        if text.hasPrefix("помещ") || text.hasPrefix("офис") || text.hasPrefix("магазин") || text.hasPrefix("office") || text.hasPrefix("commercial") { return "premises" }
        return nil
    }

    /// Число в единицах поля калькулятора: «20 см» в поле в мм → 200; «2,5 м» в поле в мм → 2500.
    static func convert(_ value: AssistantValue, to unit: String) -> Double? {
        switch value {
        case .bool: return nil
        case .number(let n): return n.isFinite ? n : nil
        case .string(let s):
            guard let n = number(value) else { return nil }
            let lower = s.lowercased()
            let spoken: String?
            if lower.contains("мм") || lower.contains("mm") { spoken = "mm" }
            else if lower.contains("см") || lower.contains("cm") { spoken = "cm" }
            else if lower.contains("м²") || lower.contains("м2") || lower.contains("кв") || lower.contains("m²") || lower.contains("m2") { spoken = nil }
            else if lower.contains("м") || lower.contains(" m") || lower.hasSuffix("m") { spoken = "m" }
            else { spoken = nil }
            guard let spoken, unit == "m" || unit == "mm" else { return n }
            let metres = spoken == "mm" ? n / 1000 : spoken == "cm" ? n / 100 : n
            return unit == "mm" ? metres * 1000 : metres
        }
    }

    // MARK: Студия

    static func studio(_ tool: String, _ a: Args, _ ctx: AssistantContext) -> StudioCommand? {
        let room = a.string("room").flatMap { here($0) ? nil : $0 }
        let name = a.string("name", "item", "object", "what")
        switch tool {
        case "mode", "view", "setmode": return mode(a.string("mode", "view")).map { StudioCommand.mode($0) }
        case "add", "additem", "place":
            guard let kind = a.string("kind", "type", "name", "item").flatMap({ AssistantVocabulary.furnitureKind($0) }) else { return nil }
            return .add(kind: kind, room: room, near: anchor(a.string("near", "anchor", "by")))
        case "deleteselected", "delete": return .deleteSelected
        case "duplicateselected", "duplicate", "copy": return .duplicateSelected
        case "rotateselected": return .rotateSelected(degrees: degrees(a))
        case "finish", "setfinish":
            guard let surface = surface(a.string("surface", "where")) else { return nil }
            return .finish(surface: surface, query: a.string("query", "material", "color", "finish") ?? "", room: room)
        case "daylight", "time", "light":
            guard let hour = hour(a), hour >= 0, hour <= 24 else { return nil }
            return .daylight(hour: hour)
        case "camera", "setcamera":
            guard let text = a.string("view", "camera", "angle")?.lowercased() else { return nil }
            if let c = AssistantCamera(rawValue: text) { return .camera(c) }
            if text.hasPrefix("сверх") || text.hasPrefix("above") { return .camera(.top) }
            if text.hasPrefix("угл") || text.hasPrefix("угол") { return .camera(.corner) }
            if text.hasPrefix("двер") || text.hasPrefix("вход") || text == "entrance" { return .camera(.door) }
            // Камера на уровне глаз — запрос студии, а не ракурс.
            if text.contains("eye") || text.contains("глаз") || text.contains("first") || text.contains("перв") { return .open("camera-eye") }
            return nil
        case "level", "floor", "setlevel":
            guard let n = a.int("number", "level", "floor"), n >= 1, n <= 50 else { return nil }
            return .level(n)
        case "undo": return .undo
        case "redo": return .redo
        case "measure", "tape": return .measure
        case "render", "photo": return .render
        case "walk": return .walk
        case "cinetour", "video", "tour": return .cineTour
        case "removeitem", "remove":
            // Без названия — выбранный предмет.
            guard let name else { return .deleteSelected }
            return .removeItem(name: name, room: room)
        case "selectitem", "select":
            guard let name else { return nil }
            return .selectItem(name: name, room: room)
        case "moveitem", "move":
            let direction = self.direction(a.string("direction", "dir", "side"))
            let distance = a.meters("meters", "distance", "by", limit: 20)
            let toward = self.toward(a.string("toward", "to", "target", "anchor"))
            if direction == nil, distance == nil, toward == nil {
                return name.map { StudioCommand.selectItem(name: $0, room: room) }
            }
            return .moveItem(name: name, direction: direction, meters: distance, toward: toward)
        case "rotateitem", "rotate": return .rotateItem(name: name, degrees: degrees(a))
        case "resizeitem", "resize":
            func fix(_ v: Double?) -> Double? { v.map { (min(20, max(0.05, $0)) * 100).rounded() / 100 } }
            let width = fix(a.meters("width", "length", "w", limit: 10))
            let depth = fix(a.meters("depth", "d", limit: 10))
            let height = fix(a.meters("height", "h", limit: 10))
            guard width != nil || depth != nil || height != nil else { return nil }
            return .resizeItem(name: name, width: width, depth: depth, height: height)
        case "recoloritem", "recolor", "paint", "color":
            guard let color = a.string("color", "colour", "hex", "query").flatMap({ AssistantColors.hex(for: $0) }) else { return nil }
            return .recolorItem(name: name, color: color)
        case "replaceitem", "replace", "swap":
            guard let name, let kind = a.string("kind", "with", "new", "replacement") else { return nil }
            return .replaceItem(name: name, kind: kind)
        case "addwall", "partition", "addpartition":
            var at = a.number("at", "position", "fraction")
            if let v = at, v > 1, v < 100 { at = v / 100 }
            if let v = at { at = min(0.95, max(0.05, v)) }
            return .addWall(room: room, axis: axis(a.string("axis", "direction", "orientation")), at: at)
        case "removewall", "deletewall":
            return .removeWall(room: room, number: a.int("number", "wall", "index").flatMap { $0 >= 1 ? $0 : nil })
        case "setwalllength", "walllength":
            guard let number = a.int("number", "wall", "index"), number >= 1,
                  let length = a.meters("meters", "length", "value", limit: 50) else { return nil }
            return .setWallLength(room: room, number: number, meters: length)
        case "setceilingheight", "ceilingheight", "ceiling":
            guard let height = a.meters("meters", "height", "value", limit: 10) else { return nil }
            return .setCeilingHeight(room: room, meters: height)
        case "addopening", "adddoor", "addwindow":
            let fallback = tool == "adddoor" ? "door" : tool == "addwindow" ? "window" : "opening"
            return .addOpening(kind: opening(a.string("kind", "type")) ?? fallback, room: room,
                               wall: a.int("wall", "number").flatMap { $0 >= 1 ? $0 : nil }, width: a.meters("width", "meters", limit: 6))
        case "removeopening", "removedoor", "removewindow":
            let fallback: String? = tool == "removedoor" ? "door" : tool == "removewindow" ? "window" : nil
            return .removeOpening(kind: opening(a.string("kind", "type")) ?? fallback, room: room, wall: a.int("wall", "number").flatMap { $0 >= 1 ? $0 : nil })
        case "listitems", "items": return .listItems(room: room)
        case "listdetails", "details", "features": return .listDetails(room: room)
        case "open", "openrequest", "request", "opensheet", "sheet", "show":
            guard let text = a.string("what", "request", "target", "sheet", "screen", "name", "tab") else { return nil }
            if let request = AssistantVocabulary.studioRequest(text) {
                if request.hasPrefix("catalog-search:") {
                    let query = String(request.dropFirst("catalog-search:".count))
                    return query.isEmpty ? .open("sheet-search") : .searchCatalog(query)
                }
                return .open(request)
            }
            return nil
        case "estimate", "openestimate": return .open("estimate")
        case "settings", "opensettings", "viewsettings", "prefs": return .open("settings")
        case "share", "export":
            let what = a.string("what", "kind", "format").flatMap { AssistantVocabulary.studioRequest($0) } ?? "share"
            return .open(["share-plan", "drawings", "drawing-set", "dxf", "estimate-pdf"].contains(what) ? what : "share")
        case "fit", "fitview", "fitplan": return .open("fit")
        case "aidesign", "design": return .open("ai-design")
        case "draft", "snapshot": return .open("draft")
        case "hd", "renderhd": return .open("hd")
        case "live360", "360", "panorama": return .open("360")
        case "rendercard": return .open("render")
        case "eye", "eyelevel", "cameraeye": return .open("camera-eye")
        case "viewpref", "pref", "setpref", "layer", "snap", "toggle":
            guard let pref = a.string("pref", "name", "key", "setting", "layer").flatMap({ AssistantVocabulary.viewPref($0) }) else { return nil }
            return .viewPref(pref, a.bool("on", "value", "enabled", "enable", "state") ?? true)
        case "units", "setunits", "unit":
            guard let units = a.string("units", "unit", "value").flatMap({ AssistantVocabulary.studioUnits($0) }) else { return nil }
            return .units(units)
        case "mirroritem", "mirror", "flip", "flipitem": return .mirrorItem(name: name)
        case "elevateitem", "elevate", "lift", "liftitem", "raise", "raiseitem", "elevation":
            guard let height = elevation(a) else { return nil }
            return .elevateItem(name: name, meters: height)
        case "renameroom", "rename", "roomname":
            guard let raw = a.string("name", "title", "to", "newname", "new") else { return nil }
            let title = String((raw.prefix(1).uppercased() + raw.dropFirst()).prefix(40))
            return .renameRoom(room: room, name: title)
        case "addroom", "newroom", "createroom":
            func fix(_ v: Double?) -> Double? { v.map { (min(30, max(1, $0)) * 100).rounded() / 100 } }
            let title = a.string("name", "title").map { String(($0.prefix(1).uppercased() + $0.dropFirst()).prefix(40)) }
            return .addRoom(name: title, width: fix(a.meters("width", "w", "length", limit: 30)), depth: fix(a.meters("depth", "d", limit: 30)))
        case "deleteroom", "removeroom":
            return .deleteRoom(room: room ?? a.string("name").flatMap { here($0) ? nil : $0 })
        case "searchcatalog", "search", "find", "catalogsearch", "catalog":
            guard let query = a.string("query", "text", "q", "name", "what") else { return .open(tool == "catalog" ? "sheet-furniture" : "sheet-search") }
            return .searchCatalog(query)
        case "aspect", "setaspect", "frame", "ratio", "aspectratio":
            guard let aspect = a.string("aspect", "ratio", "format", "value").flatMap({ AssistantVocabulary.aspect($0) }) else { return nil }
            return .aspect(aspect)
        default:
            // Имя переключателя вместо инструмента: «snapWalls», «hideFurniture».
            if let pref = AssistantVocabulary.viewPrefs.first(where: { $0.lowercased() == tool }) {
                return .viewPref(pref, a.bool("on", "value", "enabled", "enable", "state") ?? true)
            }
            return nil
        }
    }

    /// Высота низа предмета над полом, метры: 0 — на пол; больше 3 без единиц — сантиметры; не выше 5 м.
    static func elevation(_ a: Args) -> Double? {
        if let raw = a.number("meters", "height", "elevation", "value"), raw == 0 { return 0 }
        guard let v = a.meters("meters", "height", "elevation", "value", limit: 3) else { return nil }
        return (min(5, max(0, v)) * 100).rounded() / 100
    }

    static func degrees(_ a: Args) -> Double {
        guard let d = a.number("degrees", "angle", "deg"), d.isFinite, d != 0 else { return 90 }
        return max(-360, min(360, d))
    }

    static func hour(_ a: Args) -> Double? {
        if let text = a.string("hour", "time"), text.contains(":") {
            let parts = text.split(separator: ":").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            if parts.count >= 2 { return parts[0] + parts[1] / 60 }
        }
        return a.number("hour", "time")
    }

    static func anchor(_ text: String?) -> String? {
        guard let text = text?.lowercased() else { return nil }
        if ["window", "door", "wall", "center"].contains(text) { return text }
        if text.hasPrefix("окн") || text.hasPrefix("окош") { return "window" }
        if text.hasPrefix("двер") || text.hasPrefix("вход") { return "door" }
        if text.hasPrefix("стен") { return "wall" }
        if text.hasPrefix("центр") || text.hasPrefix("середин") || text == "centre" || text == "middle" { return "center" }
        return nil
    }

    static func surface(_ text: String?) -> AssistantSurface? {
        guard let text = text?.lowercased() else { return nil }
        if let s = AssistantSurface(rawValue: text) { return s }
        if text.hasPrefix("пол") || text == "floors" { return .floor }
        if text.hasPrefix("стен") || text == "wall" { return .walls }
        if text.hasPrefix("потол") { return .ceiling }
        if text.hasPrefix("плинтус") || text == "baseboard" { return .skirting }
        return nil
    }

    static func direction(_ text: String?) -> String? {
        guard let text = text?.lowercased() else { return nil }
        let map: [(String, String)] = [("left", "left"), ("влев", "left"), ("налев", "left"), ("лев", "left"), ("right", "right"), ("вправ", "right"),
                                       ("направ", "right"), ("прав", "right"), ("forward", "forward"), ("вперед", "forward"), ("вперёд", "forward"),
                                       ("back", "back"), ("назад", "back"), ("center", "center"), ("centre", "center"), ("middle", "center"),
                                       ("центр", "center"), ("середин", "center"), ("wall", "wall"), ("стен", "wall")]
        return map.first { text.hasPrefix($0.0) }?.1
    }

    /// К чему двигать: «окно», «дверь», «стена», «угол» или название предмета как есть.
    static func toward(_ text: String?) -> String? {
        guard let raw = text?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        let text = raw.lowercased()
        if text.hasPrefix("окн") || text.hasPrefix("окош") || text == "window" { return "окно" }
        if text.hasPrefix("двер") || text.hasPrefix("вход") || text == "door" || text == "entrance" { return "дверь" }
        if text.hasPrefix("стен") || text == "wall" { return "стена" }
        if text.hasPrefix("угол") || text.hasPrefix("угл") || text == "corner" { return "угол" }
        return raw
    }

    static func axis(_ text: String?) -> String? {
        guard let text = text?.lowercased() else { return nil }
        if ["x", "y", "along", "across"].contains(text) { return text }
        if text.hasPrefix("вдоль") || text == "lengthwise" || text == "long" { return "along" }
        if text.hasPrefix("попер") || text == "crosswise" || text == "short" { return "across" }
        if text.hasPrefix("горизонт") || text == "horizontal" || text == "х" { return "x" }
        if text.hasPrefix("вертик") || text == "vertical" || text == "у" { return "y" }
        return nil
    }

    static func opening(_ text: String?) -> String? {
        guard let text = text?.lowercased() else { return nil }
        if ["door", "window", "arch", "opening"].contains(text) { return text }
        if text.hasPrefix("двер") || text == "doors" { return "door" }
        if text.hasPrefix("окн") || text.hasPrefix("окош") || text == "windows" { return "window" }
        if text.hasPrefix("арк") || text == "archway" { return "arch" }
        if text.hasPrefix("проем") || text.hasPrefix("проём") || text.hasPrefix("проход") || text == "doorway" { return "opening" }
        return nil
    }
}

// MARK: - Пределы запроса (как на сервере)

enum AssistantLimits {
    static let text = 1000
    static let historyTurns = 12
    static let historyCharacters = 6000
    static let memoryFacts = 40
    static let memoryCharacters = 3000
    static let toolCount = 90
    /// Длиннее сервер обрежет: описание инструмента и описание аргумента.
    static let toolDescription = 400
    static let toolArgument = 240
    static let toolCharacters = 14000
    static let details = 4000
    static let sight = 9000
    static let say = 700
    /// Сводка проектов человека (объект, бюджет, задачи, планы) — до 3000 знаков.
    static let app = 3000
    /// Второй круг: не больше 8 итогов действий по 600 знаков; что уже сказано — до 700.
    static let results = 8
    static let resultText = 600

    /// Итоги действий для второго круга в пределах договора.
    static func results(_ list: [AssistantResult]) -> [AssistantResult] {
        Array(list.prefix(results)).map { AssistantResult(name: clip($0.name, 64), ok: $0.ok, text: clip($0.text, resultText)) }
    }

    static func clip(_ text: String, _ limit: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        return String(trimmed.prefix(max(0, limit - 1))).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// Последние реплики: не больше 12 и 6000 знаков; роли — только user/assistant.
    static func history(_ turns: [AssistantTurn]) -> [AssistantTurn] {
        var out: [AssistantTurn] = []
        var total = 0
        for turn in turns.reversed() {
            let role = turn.role.lowercased() == "assistant" ? "assistant" : "user"
            let text = clip(turn.text, 1500)
            guard !text.isEmpty else { continue }
            guard out.count < historyTurns, total + text.count <= historyCharacters else { break }
            total += text.count
            out.append(AssistantTurn(role: role, text: text))
        }
        return out.reversed()
    }

    static func memory(_ facts: [String]) -> [String] {
        var out: [String] = []
        var total = 0
        for fact in facts {
            let text = clip(fact, 300)
            guard !text.isEmpty, !out.contains(text) else { continue }
            guard out.count < memoryFacts, total + text.count <= memoryCharacters else { break }
            total += text.count
            out.append(text)
        }
        return out
    }

    /// Уступают место инструментам самого экрана, когда всё не входит: эти просьбы телефон понимает и без сервера.
    static let spare: Set<String> = ["global.point", "global.tour", "global.photo", "global.recall", "global.like", "global.work"]

    /// Инструменты без повторов имён (первый выигрывает), не больше 90 и ~14000 знаков JSON; порядок прежний.
    static func tools(_ list: [AssistantTool]) -> [AssistantTool] {
        var names = Set<String>(), kept = Set<String>(), total = 0
        let unique = list.filter { !$0.name.isEmpty && names.insert($0.name).inserted }
        for last in [false, true] {
            for tool in unique where spare.contains(tool.name) == last {
                let size = estimate(tool)
                guard kept.count < toolCount, total + size <= toolCharacters else { continue }
                kept.insert(tool.name)
                total += size
            }
        }
        return unique.filter { kept.contains($0.name) }
    }

    /// Примерный размер инструмента в JSON (имя, описание, аргументы, кавычки и скобки).
    static func estimate(_ tool: AssistantTool) -> Int {
        tool.name.count + tool.description.count + 40 + tool.args.reduce(0) { $0 + $1.key.count + $1.value.count + 6 }
    }

    /// «ru-RU» → «ru», «zh-Hans» → «zh»; неизвестный — «ru».
    static func language(_ code: String) -> String {
        let base = code.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? ""
        return ["ru", "en", "es", "zh"].contains(base) ? base : "ru"
    }
}

// MARK: - Звук от сервера

enum AssistantAudio {
    /// Похоже на звук: MP3 (ID3 или кадр MPEG), WAV (RIFF/WAVE), Ogg, FLAC, AAC/M4A.
    static func looksLikeAudio(_ data: Data) -> Bool {
        let b = [UInt8](data.prefix(12))
        guard b.count >= 4 else { return false }
        if b[0] == 0x49, b[1] == 0x44, b[2] == 0x33 { return true } // ID3
        if b[0] == 0xFF, b[1] & 0xE0 == 0xE0 { return true } // MPEG / ADTS
        if b[0] == 0x52, b[1] == 0x49, b[2] == 0x46, b[3] == 0x46 { return b.count < 12 || (b[8] == 0x57 && b[9] == 0x41 && b[10] == 0x56 && b[11] == 0x45) }
        if b[0] == 0x4F, b[1] == 0x67, b[2] == 0x67, b[3] == 0x53 { return true } // OggS
        if b[0] == 0x66, b[1] == 0x4C, b[2] == 0x61, b[3] == 0x43 { return true } // fLaC
        if b.count >= 8, b[4] == 0x66, b[5] == 0x74, b[6] == 0x79, b[7] == 0x70 { return true } // ftyp (m4a)
        return false
    }
}

// MARK: - Память о человеке

/// Факт о человеке: «зовут Анна», «обращаться на ты», «ремонт в двушке на 7 этаже».
struct AssistantFact: Codable, Hashable, Identifiable, Sendable {
    var id: UUID
    var text: String
    var createdAt: Date
    /// Когда факт последний раз подтвердился (запомнили снова) — старые и забытые вытесняются первыми.
    var lastUsed: Date

    init(text: String, id: UUID = UUID(), createdAt: Date = Date(), lastUsed: Date? = nil) {
        self.id = id
        self.text = text
        self.createdAt = createdAt
        self.lastUsed = lastUsed ?? createdAt
    }

    /// Терпимо: факт строкой или объектом без id/дат.
    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(), let text = try? single.decode(String.self) {
            self.init(text: text.trimmingCharacters(in: .whitespacesAndNewlines), createdAt: Date(timeIntervalSince1970: 0))
            return
        }
        let c = try decoder.container(keyedBy: AssistantAnyKey.self)
        let created = (try? c.decode(Date.self, forKey: AssistantAnyKey("createdAt"))) ?? Date(timeIntervalSince1970: 0)
        let id = (try? c.decode(UUID.self, forKey: AssistantAnyKey("id"))) ?? UUID()
        let used = try? c.decode(Date.self, forKey: AssistantAnyKey("lastUsed"))
        self.init(text: AssistantAnyKey.string(c, ["text", "fact"]) ?? "", id: id, createdAt: created, lastUsed: used)
    }
}

/// Что помощник помнит о человеке. Не больше 60 фактов; повторы не копятся; «забудь …» — по смыслу, не по точной строке.
struct AssistantMemoryStore: Codable, Hashable, Sendable {
    static let cap = 60
    var facts: [AssistantFact]

    init(facts: [AssistantFact] = []) { self.facts = facts }

    /// Терпимо: `{facts: [...]}` или просто массив; битые факты пропускаются.
    init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(), let list = try? single.decode([AssistantLossy<AssistantFact>].self) {
            facts = list.compactMap { $0.value }.filter { !$0.text.isEmpty }
            return
        }
        let c = try decoder.container(keyedBy: AssistantAnyKey.self)
        let list = (try? c.decode([AssistantLossy<AssistantFact>].self, forKey: AssistantAnyKey("facts"))) ?? []
        facts = list.compactMap { $0.value }.filter { !$0.text.isEmpty }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: AssistantAnyKey.self)
        try c.encode(facts, forKey: AssistantAnyKey("facts"))
    }

    var isEmpty: Bool { facts.isEmpty }

    /// Сначала забыть, потом запомнить. Похожий факт («меня зовут Анна» и «зовут Анна») заменяется новым.
    /// Возвращает, сколько фактов добавлено (или обновлено) и сколько забыто.
    @discardableResult
    mutating func merge(remember: [String], forget: [String], now: Date = Date()) -> (added: Int, removed: Int) {
        var removed = 0
        for phrase in forget {
            let key = Self.normalized(phrase)
            guard !key.isEmpty else { continue }
            if Self.everything.contains(key) {
                removed += facts.count
                facts.removeAll()
                continue
            }
            let before = facts.count
            facts.removeAll { Self.matches($0.text, forget: key) }
            removed += before - facts.count
        }
        var added = 0
        for phrase in remember {
            let text = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = Self.normalized(text)
            guard !key.isEmpty, text.count <= 300 else { continue }
            if let i = facts.firstIndex(where: { Self.normalized($0.text) == key }) {
                facts[i].lastUsed = now
                continue
            }
            if let i = facts.firstIndex(where: { Self.sameFact(Self.normalized($0.text), key) }) {
                facts[i].text = text
                facts[i].lastUsed = now
                added += 1
                continue
            }
            facts.append(AssistantFact(text: text, createdAt: now))
            added += 1
        }
        while facts.count > Self.cap {
            guard let oldest = facts.indices.min(by: { (facts[$0].lastUsed, facts[$0].createdAt) < (facts[$1].lastUsed, facts[$1].createdAt) }) else { break }
            facts.remove(at: oldest)
        }
        return (added, removed)
    }

    mutating func remove(id: UUID) { facts.removeAll { $0.id == id } }

    /// Факты для запроса: сначала свежие, не больше `limit` штук и `maxCharacters` знаков.
    func promptFacts(limit: Int = 40, maxCharacters: Int = 3000) -> [String] {
        var out: [String] = []
        var total = 0
        let sorted = facts.sorted { ($0.lastUsed, $0.createdAt) > ($1.lastUsed, $1.createdAt) }
        for fact in sorted where out.count < limit {
            let text = fact.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, total + text.count <= maxCharacters else { continue }
            total += text.count
            out.append(text)
        }
        return out
    }

    static let everything: Set<String> = ["все", "всё", "все факты", "всё обо мне", "все обо мне", "всю память", "all", "everything", "all facts"]
    static let stopWords: Set<String> = ["меня", "мне", "мой", "моя", "мое", "мои", "моего", "моей", "что", "это", "как", "его", "ее", "их", "про", "обо",
                                         "для", "the", "and", "that", "this", "about", "my", "is", "me", "что-то"]

    /// Нижний регистр, «ё» → «е», без знаков препинания и лишних пробелов.
    static func normalized(_ text: String) -> String {
        let lower = text.lowercased().replacingOccurrences(of: "ё", with: "е")
        let kept = lower.map { $0.isLetter || $0.isNumber ? $0 : " " }
        return String(kept).split(separator: " ").joined(separator: " ")
    }

    static func tokens(_ normalized: String) -> [String] { normalized.split(separator: " ").map(String.init) }

    /// Один факт короче другого и целиком в нём, и не слишком короткий («Анна» ≠ «сестру зовут Анна»).
    static func sameFact(_ a: String, _ b: String) -> Bool {
        let ta = tokens(a), tb = tokens(b)
        let (short, long) = ta.count <= tb.count ? (ta, tb) : (tb, ta)
        guard short.count >= 2, Double(short.count) >= Double(long.count) * 0.5 else { return false }
        guard long.count >= short.count else { return false }
        for start in 0...(long.count - short.count) where Array(long[start..<(start + short.count)]) == short { return true }
        return false
    }

    /// «Забудь, что я люблю серый» снимает «любит серый цвет»: вхождение или общие основы слов (≥ 60 % меньшего набора).
    static func matches(_ fact: String, forget key: String) -> Bool {
        let f = normalized(fact)
        if f == key || (" " + f + " ").contains(" " + key + " ") || (" " + key + " ").contains(" " + f + " ") { return true }
        func stems(_ s: String) -> Set<String> {
            Set(tokens(s).filter { $0.count >= 3 && !stopWords.contains($0) }.map { String(AssistantVocabulary.stem($0).prefix(5)) })
        }
        let a = stems(f), b = stems(key)
        guard !a.isEmpty, !b.isEmpty else { return false }
        let common = a.intersection(b).count
        return Double(common) >= 0.6 * Double(min(a.count, b.count)) && common >= 1
    }
}

// MARK: - Речь кусками

/// Текст помощника → речь: без разметки, эмодзи и служебных пометок, единицы словами. Реплика уходит на озвучку ЦЕЛИКОМ:
/// отдельные предложения модель каждый раз играет заново — голос прыгал на 1,6–2,6 полутона. Длиннее предела сервера (почти
/// никогда) — крупными частями по концу предложения.
enum SpeechChunker {
    /// Сервер озвучивает до 700 знаков за раз; запас — на его собственную чистку текста.
    static let limit = 680

    /// Части реплики — как их озвучивает сервер; обычно одна. language — язык приложения ("ru", "en", "es", "zh").
    static func pieces(_ text: String, language: String? = nil) -> [String] {
        let whole = clean(text, language: language)
        guard whole.count > limit else { return whole.isEmpty ? [] : [whole] }
        var out: [String] = []
        var current = ""
        for sentence in split(whole).flatMap({ $0.count > limit ? hardSplit($0, limit: limit) : [$0] }) {
            if current.isEmpty { current = sentence }
            else if current.count + 1 + sentence.count <= limit { current += " " + sentence }
            else { out.append(current); current = sentence }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    /// Текст для голоса одной строкой.
    static func clean(_ text: String, language: String? = nil) -> String {
        cleanLines(text, language: language).components(separatedBy: "\n").joined(separator: " ")
            .replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespaces)
    }

    static func re(_ text: String, _ pattern: String, _ template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return text }
        return regex.stringByReplacingMatches(in: text, options: [], range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }

    static func isEmoji(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0xFE0F, 0xFE0E, 0x200D, 0x20E3, 0x1F3FB...0x1F3FF, 0x1F1E6...0x1F1FF, 0xE0020...0xE007F: return true
        default: break
        }
        let p = s.properties
        return p.isEmojiPresentation || p.isEmoji && s.value > 0x238C
    }

    /// Очистка с сохранением строк: строки списков и заголовков заканчиваются точкой.
    static func cleanLines(_ input: String, language: String? = nil) -> String {
        var text = input.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        text = re(text, "⟦[^⟧]*⟧", " ")
        text = text.replacingOccurrences(of: "⟦", with: " ").replacingOccurrences(of: "⟧", with: " ")
        text = re(text, "!\\[[^\\]]*\\]\\([^)]*\\)", " ")
        text = re(text, "\\[([^\\]]+)\\]\\([^)]*\\)", "$1")
        text = re(text, "(https?://|www\\.)[^\\s)]+", " ")
        text = re(text, "```[a-zA-Z0-9]*", " ")
        text = text.replacingOccurrences(of: "`", with: "")
        var lines: [String] = []
        for raw in text.components(separatedBy: "\n") {
            var line = raw.trimmingCharacters(in: .whitespaces)
            var structural = false
            if let r = line.range(of: "^#{1,6}\\s*", options: .regularExpression) { line.removeSubrange(r); structural = true }
            if let r = line.range(of: "^>+\\s*", options: .regularExpression) { line.removeSubrange(r) }
            if let r = line.range(of: "^([-*•·–—+]|\\d{1,2}[.)])\\s+", options: .regularExpression) { line.removeSubrange(r); structural = true }
            line = line.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "").replacingOccurrences(of: "~~", with: "")
            line = line.replacingOccurrences(of: "*", with: "").replacingOccurrences(of: "|", with: " ")
            line = re(line, "(^|[^\\p{L}\\p{N}])_([^_]+)_(?=$|[^\\p{L}\\p{N}])", "$1$2")
            line = String(String.UnicodeScalarView(line.unicodeScalars.filter { !isEmoji($0) }))
            line = symbols(line, language: language)
            line = re(line, "\\s+", " ").trimmingCharacters(in: .whitespaces)
            line = re(line, "\\s+([.,!?;:…])", "$1")
            line = line.replacingOccurrences(of: "...", with: "…")
            line = re(line, "\\.{2,}", ".")
            line = re(line, "([!?])\\.", "$1")
            guard !line.isEmpty, line.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
            if structural, let last = line.last, !".!?…:;,".contains(last) { line += "." }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    /// Знаки → слова: ₽ → «руб.», м² → «кв. м», м³ → «куб. м», × → «на» (по‑английски — свои слова, футы и дюймы).
    /// language — язык приложения: английская фраза с русским названием комнаты читается по‑английски; nil — угадать по буквам.
    static func symbols(_ input: String, language: String? = nil) -> String {
        let russian = language.map { $0.hasPrefix("ru") } ?? input.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) }
        let lang = russian ? "ru" : language.map { String($0.prefix(2)) } ?? "en"
        var text = re(input, "(\\d)′\\s*0″", "$1′")   // «8′ 0″» → «8 feet»: ноль дюймов не произносим
        if !russian {
            // «0,45 m» → «0.45 m» (по‑английски и по‑китайски дробь с точкой); кавычки — “ ” (испанский оставляет « »).
            text = re(text, "₽\\s?(\\d(?:[\\d,.]*\\d)?)", "$1 ₽")   // «₽2,000» → «2,000 rubles»
            if language.map({ $0.hasPrefix("en") || $0.hasPrefix("zh") }) ?? false {
                text = re(text, "(?<![\\d,])(\\d+),(\\d{1,2})(?![\\d,])", "$1.$2")
                text = text.replacingOccurrences(of: "«", with: "“").replacingOccurrences(of: "»", with: "”")
            }
        }
        text = imperialWords(text, lang)
        let pairs: [(String, String)]
        switch lang {
        case "ru":
            pairs = [("₽", " руб."), ("руб..", "руб."), ("м²", " кв. м"), ("m²", " кв. м"), ("м³", " куб. м"), ("m³", " куб. м"), ("±", " плюс-минус "),
                     ("≈", " около "), ("→", " — "), ("№", " номер "), ("&", " и "), ("°C", " градусов"), ("²", ""), ("³", "")]
        case "es":
            pairs = [("₽", " rublos"), ("м²", " metros cuadrados"), ("m²", " metros cuadrados"), ("м³", " metros cúbicos"), ("m³", " metros cúbicos"),
                     ("±", " más o menos "), ("≈", " unos "), ("→", " — "), ("№", " número "), ("&", " y "), ("°C", " grados"), ("²", ""), ("³", "")]
        case "zh":
            pairs = [("₽", "卢布"), ("м²", "平方米"), ("m²", "平方米"), ("м³", "立方米"), ("m³", "立方米"), ("±", "正负"), ("≈", "约"), ("→", "—"),
                     ("№", "第"), ("&", "和"), ("°C", "摄氏度"), ("²", ""), ("³", "")]
        default:
            pairs = [("₽", " rubles"), ("м²", " square meters"), ("m²", " square meters"), ("м³", " cubic meters"), ("m³", " cubic meters"),
                     ("±", " plus or minus "), ("≈", " about "), ("→", " — "), ("№", " number "), ("&", " and "), ("°C", " degrees"), ("²", ""), ("³", "")]
        }
        for (from, to) in pairs { text = text.replacingOccurrences(of: from, with: to) }
        let by = ["ru": "на", "es": "por", "zh": "乘"][lang] ?? "by"
        text = re(text, "(\\d)\\s*[xх×]\\s*(\\d)", "$1 \(by) $2")
        text = text.replacingOccurrences(of: "×", with: " \(by) ")
        return text
    }

    /// Футы и дюймы словами на языке голоса: «8′ 1″» → «8 feet 1 inch», «8 футов 1 дюйм», «8 pies 1 pulgada», «8英尺1英寸»;
    /// «215 sq ft» → «215 квадратных футов». Иначе русский и испанский голос читают штрихи и «sq ft» как есть.
    static func imperialWords(_ input: String, _ lang: String) -> String {
        guard input.contains("′") || input.contains("″") || input.contains("sq ft") || input.contains("yd³") else { return input }
        func ru(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
            let n10 = n % 10, n100 = n % 100
            if n10 == 1 && n100 != 11 { return one }
            return (2...4).contains(n10) && !(12...14).contains(n100) ? few : many
        }
        func feet(_ n: Int) -> String {
            switch lang {
            case "ru": return "\(n) " + ru(n, "фут", "фута", "футов")
            case "es": return n == 1 ? "1 pie" : "\(n) pies"
            case "zh": return "\(n)英尺"
            default: return n == 1 ? "1 foot" : "\(n) feet"
            }
        }
        func inches(_ n: Int) -> String {
            switch lang {
            case "ru": return "\(n) " + ru(n, "дюйм", "дюйма", "дюймов")
            case "es": return n == 1 ? "1 pulgada" : "\(n) pulgadas"
            case "zh": return "\(n)英寸"
            default: return n == 1 ? "1 inch" : "\(n) inches"
            }
        }
        let halfInch = ["ru": "полдюйма", "es": "media pulgada", "zh": "0.5英寸"][lang] ?? "half an inch"
        func inchesAndHalf(_ n: Int) -> String {
            guard n > 0 else { return halfInch }
            switch lang {
            case "ru": return n == 1 ? "полтора дюйма" : "\(n) с половиной " + ru(n, "дюйм", "дюйма", "дюймов")
            case "es": return n == 1 ? "1 pulgada y media" : "\(n) pulgadas y media"
            case "zh": return "\(n).5英寸"
            default: return "\(n) and a half inches"
            }
        }
        let join = lang == "zh" ? "" : " "
        let andHalfInch = ["ru": " и полдюйма", "es": " y media pulgada", "zh": "0.5英寸"][lang] ?? " and a half inch"
        let n = "(?<![\\d.,])(\\d+)"
        var text = input
        text = replace(text, n + "′\\s*0 ½″") { feet(Int($0[1]) ?? 0) + andHalfInch }
        text = replace(text, n + "′\\s*(\\d+) ½″") { feet(Int($0[1]) ?? 0) + join + inchesAndHalf(Int($0[2]) ?? 0) }
        text = replace(text, n + "′\\s*(\\d+)″") { feet(Int($0[1]) ?? 0) + join + inches(Int($0[2]) ?? 0) }
        text = replace(text, n + " ½″") { inchesAndHalf(Int($0[1]) ?? 0) }
        text = replace(text, n + "″") { inches(Int($0[1]) ?? 0) }
        text = replace(text, n + "′") { feet(Int($0[1]) ?? 0) }
        text = text.replacingOccurrences(of: "½″", with: halfInch)
        // Площадь и объём: число перед «sq ft» и «yd³» (у русских — по последним цифрам; дробь — «фута»).
        text = replace(text, "(?<![\\d.,])(\\d+)([.,]\\d+)?\\s?(sq ft|yd³)") { g in
            let number = g[1] + g[2], count = Int(g[1]) ?? 0, fraction = !g[2].isEmpty, area = g[3] == "sq ft"
            switch lang {
            case "ru":
                let word = fraction ? (area ? "квадратного фута" : "кубического ярда")
                    : area ? ru(count, "квадратный фут", "квадратных фута", "квадратных футов") : ru(count, "кубический ярд", "кубических ярда", "кубических ярдов")
                return number + " " + word
            case "es":
                let one = count == 1 && !fraction
                return number + (area ? (one ? " pie cuadrado" : " pies cuadrados") : (one ? " yarda cúbica" : " yardas cúbicas"))
            case "zh": return number + (area ? "平方英尺" : "立方码")
            default:
                let one = count == 1 && !fraction && g[0].first == "1"
                return number + (area ? (one ? " square foot" : " square feet") : (one ? " cubic yard" : " cubic yards"))
            }
        }
        let rest: [(String, String)]
        switch lang {
        case "ru": rest = [("sq ft", "кв. футов"), ("yd³", "куб. ярдов"), ("″", " дюйма"), ("′", " фута"), (" ½", " с половиной"), ("½", "половина")]
        case "es": rest = [("sq ft", "pies cuadrados"), ("yd³", "yardas cúbicas"), ("″", " pulgadas"), ("′", " pies"), (" ½", " y medio"), ("½", "medio")]
        case "zh": rest = [("sq ft", "平方英尺"), ("yd³", "立方码"), ("″", "英寸"), ("′", "英尺"), (" ½", ".5"), ("½", "0.5")]
        default: rest = [("sq ft", "square feet"), ("yd³", "cubic yards"), ("″", " inches"), ("′", " feet"), (" ½", " and a half"), ("½", "half")]
        }
        for (from, to) in rest { text = text.replacingOccurrences(of: from, with: to) }
        return text
    }

    /// Замена по образцу, где новый текст считает функция (группы: [вся находка, $1, $2…]).
    static func replace(_ text: String, _ pattern: String, _ make: ([String]) -> String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return text }
        let ns = text as NSString
        var out = "", last = 0
        for m in regex.matches(in: text, options: [], range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            out += make((0..<m.numberOfRanges).map { i in m.range(at: i).location == NSNotFound ? "" : ns.substring(with: m.range(at: i)) })
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }

    /// Сокращения, после которых точка не конец предложения.
    static let keepTogether: Set<String> = ["кв", "куб", "т", "д", "ул", "им", "напр", "др", "пр", "св", "стр", "рис", "т.е", "т.д", "т.п", "т.к",
                                            "e.g", "i.e", "mr", "mrs", "ms", "dr", "vs", "etc", "approx", "sq"]
    /// Единицы: точка — конец предложения, только если дальше заглавная буква.
    static let units: Set<String> = ["руб", "м", "см", "мм", "г", "гг", "тыс", "млн", "млрд", "коп", "шт", "мин", "сек", "ч", "кг", "р"]

    static func split(_ line: String) -> [String] {
        let chars = Array(line)
        var out: [String] = []
        var current = ""
        func flush() {
            let s = current.trimmingCharacters(in: .whitespaces)
            if !s.isEmpty { out.append(s) }
            current = ""
        }
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            current.append(ch)
            if ".!?…".contains(ch) {
                while i + 1 < chars.count, ".!?…»”\")".contains(chars[i + 1]) {
                    i += 1
                    current.append(chars[i])
                }
                if i + 1 >= chars.count { flush() }
                else if chars[i + 1].isWhitespace {
                    var k = i + 1
                    while k < chars.count, chars[k].isWhitespace { k += 1 }
                    let next = k < chars.count ? chars[k] : nil
                    if ch != "." || endsSentence(current, next: next) { flush() }
                }
            }
            i += 1
        }
        flush()
        return out
    }

    static func endsSentence(_ text: String, next: Character?) -> Bool {
        var body = text
        while let last = body.last, ".»\")".contains(last) { body.removeLast() }
        let word = String(body.split(separator: " ").last ?? "").lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: "(«\"'"))
        if keepTogether.contains(word) { return false }
        if units.contains(word) { return next.map { $0.isUppercase } ?? true }
        return true
    }

    /// Длинный кусок → части до `limit`: по запятым, точкам с запятой, двоеточиям и тире, иначе по словам.
    static func hardSplit(_ text: String, limit: Int) -> [String] {
        var units: [String] = []
        var clause = ""
        func addClause() {
            let c = clause.trimmingCharacters(in: .whitespaces)
            clause = ""
            guard !c.isEmpty else { return }
            if c.count <= limit { units.append(c); return }
            var line = ""
            for piece in c.split(separator: " ").map(String.init) {
                var word = piece
                while word.count > limit {
                    if !line.isEmpty { units.append(line); line = "" }
                    units.append(String(word.prefix(limit)))
                    word = String(word.dropFirst(limit))
                }
                if line.isEmpty { line = word }
                else if line.count + 1 + word.count <= limit { line += " " + word }
                else { units.append(line); line = word }
            }
            if !line.isEmpty { units.append(line) }
        }
        for ch in text {
            clause.append(ch)
            if ",;:—–".contains(ch) { addClause() }
        }
        addClause()
        var out: [String] = []
        var line = ""
        for unit in units {
            if line.isEmpty { line = unit }
            else if line.count + 1 + unit.count <= limit { line += " " + unit }
            else { out.append(line); line = unit }
        }
        if !line.isEmpty { out.append(line) }
        return out.isEmpty ? [String(text.prefix(limit))] : out
    }
}
