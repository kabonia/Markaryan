import Foundation

// MARK: - Состав сметы словами: «окна не надо, кондиционеры — в опции, сигнализацию включи в основную»
// Без сети и без ИИ: действие — по словам («не надо», «убери», «без», «в опции», «включи», «только»), позиции — по
// названиям разделов и работ (основа слова и словарь сметчика: «электрика» — это кабель, розетки, щит).
// Разбор ничего не меняет сам: экран показывает, что нашлось, и человек подтверждает.

/// Позиция сметы для поиска по словам.
struct ScopeCommandTarget: Equatable {
    var key: String
    var section: String
    var name: String
    /// Номер в смете («3.2», «Т1»): позицию можно назвать номером, раздел — «раздел 3».
    var number = ""
    /// Добавлена проверкой аудитора.
    var added = false
}

/// Одна найденная правка: что сказал человек, какие позиции нашлись и что с ними сделать.
struct ScopeChange: Equatable, Identifiable {
    var state: ScopeState
    /// Слова человека об этих позициях («окна», «пожарную сигнализацию»); «всё остальное» — у команды «только».
    var phrase: String
    var keys: [String]
    /// Разделы, которые попали целиком.
    var sections: [String] = []
    var id: String { state.rawValue + "|" + phrase }
}

struct ScopeCommandResult: Equatable {
    var changes: [ScopeChange] = []
    /// Фразы, по которым в смете ничего не нашлось или непонятно, что сделать.
    var unmatched: [String] = []
    /// «Верни всё как было».
    var reset = false
    /// «Посчитай с НДС», «без НДС», «упрощёнка 5 %» — налоговый режим (`TaxMode.rawValue`); nil — про налоги не говорили.
    var taxMode: String? = nil

    var isEmpty: Bool { changes.isEmpty && !reset && taxMode == nil }

    /// Выбор после команды; правки идут по порядку — поздняя перекрывает раннюю.
    func applied(to scope: EstimateScope) -> EstimateScope {
        var result = scope
        if reset { result.states = [:] }
        for change in changes { result.set(change.state, change.keys) }
        if let taxMode { result.taxMode = taxMode }
        return result
    }
}

enum ScopeCommand {
    // MARK: Слова действий

    private static let letter = "a-zа-я0-9"
    private static func word(_ body: String) -> String { "(?<![\(letter)])(?:\(body))(?![\(letter)])" }

    /// «Не надо», «не считать», «не нужна»…
    private static let negation = word("не\\s+(?:надо|нужно|нужн[аоыу]|нужен|требуется|требуются|считать|считай|считаем|включать|включай|включаем|делать|делаем|будем|будет|берем|брать|ставим|ставить|закладывать|закладывай)|no\\s+need(?:\\s+for)?|not\\s+needed|don'?t\\s+(?:need|include|count)")
    private static let optional = word("(?:в|во|как|отдельной|отдельными)\\s+(?:опци[июяейях]+|доп[ыа]?х?)|опци(?:ей|ями|ях|я|и|ю)|опционально|по\\s+желанию(?:\\s+заказчика)?|отдельной\\s+строкой|отдельно|допом|as\\s+(?:an\\s+)?options?|optional(?:ly)?")
    private static let exclusion = word("убери|убрать|уберите|убираем|исключи|исключить|исключаем|исключите|удали|удалить|удаляем|вычеркни|вычеркнуть|вычеркиваем|выкинь|выкинуть|выкидываем|минус|отмени|отменить|без|(?:заказчик|клиент|хозяин|сами?)\\s+(?:сам\\s+)?(?:сделает|сделают|купит|купят|поставит|поставят|делает)|remove|exclude|drop|skip|without")
    private static let inclusion = word("(?:в|во)\\s+основн(?:ую|ой|ые|ое)(?:\\s+смет[уае])?|(?:в|во)\\s+смет[уе]|надо|нужно|нужн[аоыу]|нужен|включи|включить|включаем|включите|добавь|добавить|добавляем|верни|вернуть|возвращаем|оставь|оставить|оставляем|посчитай|посчитать|считаем|считай|делаем|берем|ставим|обязательно|include|add|keep|need(?:ed)?")
    private static let only = word("только|лишь|only|just")
    private static let rest = word("(?:вс[её]\\s+)?остальн(?:ое|ые|ых|ую|ая)|проч(?:ее|ие)|(?:everything|all)\\s+else|the\\s+rest")
    private static let audited = word("добавл[а-я]*|добавил[а-я]*|проверк[а-я]*|аудитор[а-я]*|added|check|audit[a-z]*")
    private static let resetAll = "^(?:(?:сбрось|сбросить|сброс|reset)(?:\\s+(?:вс[её]|выбор|состав))?|(?:верни|вернуть|включи|оставь|посчитай)\\s+вс[её](?:\\s+(?:как\\s+было|обратно|назад|в\\s+смет[уе]))*|как\\s+было|вс[её]\\s+(?:надо|нужно|как\\s+было)|(?:include|keep)\\s+(?:everything|all))$"
    /// Фраза о налогах: дальше по ней выбираем режим, позиции в ней не ищем.
    private static let taxWords = word("ндс|vat|усн|упрощ[а-я]*|самозанят[а-я]*|нпд")
    /// «НДС не надо», «убери НДС», «без окон и НДС» — без НДС, а не «сверху».
    private static let taxOff = [
        "^(?:\(negation)|\(exclusion))\\s+(?:ндс|vat)(?![a-zа-я0-9])",
        "^\(exclusion)[^0-9]*\\sи\\s+(?:ндс|vat)$",
        "(?<!(?:с|со|with) )(?<![a-zа-я0-9])(?:ндс|vat)\\s+(?:\(negation)|\(exclusion))$",
    ].joined(separator: "|")
    /// Слова о налоге целиком: «с НДС», «НДС 22 % сверху», «без НДС». Без них во фразе остаются позиции.
    private static let taxPhrase = "(?:(?<![a-zа-я0-9])(?:с|со|без|плюс|по|with|without|no|plus)\\s+|\\+\\s*)?(?:(?<![0-9·])(?:5|7|22)\\s*(?:%|процент[а-я]*)\\s*)?" + word("ндс|vat|усн|упрощ[а-я]*|самозанят[а-я]*|нпд") + "(?:\\s*(?:сверху|on\\s+top|в\\s+том\\s+числе|внутри|включен[а-я]*|в\\s+цене|included|inclusive|не\\s+облага[а-я]*|(?:5|7|22)(?![0-9·])\\s*(?:%|процент[а-я]*)?|и\\s+без(?=\\s*$|\\s+(?:ндс|vat|налог))))*"
    /// «Цена», «итог», «налоги» рядом с НДС — не позиции сметы.
    private static let taxNoise = word("цен[аыуе]?|итог[а-я]*|сумм[аыуе]|налог[а-я]*|работа(?:ю|ем)|prices?|total|tax(?:es)?")

    /// Слова без смысла для поиска позиций.
    private static let stopWords: Set<String> = [
        "и", "а", "но", "да", "или", "в", "во", "на", "по", "для", "из", "от", "до", "с", "со", "к", "у", "о", "об", "за", "под", "над", "при",
        "это", "эту", "эти", "этот", "эта", "этих", "тоже", "также", "еще", "плюс", "пожалуйста", "пока", "тут", "там", "их", "его", "ее",
        "смета", "сметы", "смету", "смете", "сметой", "позиция", "позиции", "позицию", "позиций", "раздел", "раздела", "разделы", "разделу",
        "работа", "работы", "работу", "работ", "строка", "строку", "строки", "пункт", "пункты", "весь", "вся", "все", "всю", "всех", "целиком", "полностью",
        "мне", "нам", "нас", "мы", "я", "он", "она", "они", "делать", "считать", "ставить", "будем", "будет", "нужно", "надо", "если", "что", "которые",
        "the", "a", "an", "of", "for", "to", "in", "and", "or", "please", "all", "it", "them", "this", "that", "from", "estimate", "section", "item", "items",
    ]

    // MARK: Словарь сметчика: слово человека → что искать в названиях

    /// Образцы ищутся с начала слова; где у корня есть чужие однокоренные («автомат» — «автоматическая», «окон» —
    /// «окончательная», «стол» — «столешница»), слово ограничено и с конца.
    private static let synonyms: [(trigger: String, pattern: String)] = [
        // Короткое слово целиком: «пол» — не «полотенцесушитель» и не «половина».
        ("^(пол|полы|пола|полов|полу|floors?)$", "(?:пол|пола|полы|полов|полу|напольн[а-я]*|floor[a-z]*)(?![a-zа-я0-9])"),
        ("^(окн|окон|остекл|window)", "окн|оконн|окон(?![а-я])|остеклен|стеклопакет|window"),
        ("^(двер|door)", "двер|door"),
        ("^(кондиционер|сплит|air\\s?cond|ac$)", "кондиционер|сплит|air\\s?condition"),
        ("^(сигнализ|апс|соуэ|alarm)", "сигнализац|апс(?![а-я])|соуэ|оповещен|извещател|alarm"),
        ("^(электри|проводк|electric|wiring)", "электр|кабел|провод|розет|выключател|светильник|щит|автомат(?:ы|а|ов)?(?![а-я])|узо(?![а-я])|electric|wiring|socket|cable"),
        ("^(сантехник|plumbing)", "сантех|унитаз|раковин|умывальник|смесител|душ|ванн|трап(?:ы|а|ов)?(?![а-я])|инсталляц|plumbing|toilet|sink|shower"),
        ("^(отоплен|heating)", "отоплен|радиатор|котел|котельн|котл|тепл[а-я]+ пол|heating|radiator|boiler"),
        ("^(котельн|котел|котл|boiler)", "котел|котельн|котл|boiler"),
        ("^(вентиляц|вытяжк|ventilat)", "вентиляц|вытяжк|воздуховод|ventilat|duct"),
        ("^(водопровод|водоснабж|канализац|sewer|water\\s?supply)", "водоснабж|водопровод|канализац|sewer|water supply"),
        ("^(плитк|кафел|tile)", "плитк|керамогранит|кафел|мозаик|tile"),
        ("^(потол|ceiling)", "потол|ceiling"),
        ("^(забор|огражден|fence)", "забор|огражден|штакетник|калитк|ворот(?:а|ами)?(?![а-я])|fence|gate"),
        ("^(благоустр|landscap)", "благоустр|мощен|брусчатк|тротуар|дорожк|озеленен|газон|landscap|paving"),
        ("^(освещен|свет$|lighting|lights?$)", "освещен|светильник|light"),
        ("^(кровл|крыш|roof)", "кровл|крыш[аиуе]?(?![а-я])|roof"),
        ("^(демонтаж|demolition)", "демонтаж|разборк|сняти|demolition"),
        ("^(мусор|waste|debris)", "мусор|контейнер|waste|debris"),
        ("^(проект|документац)", "проект|документац"),
        ("^(мебел|furniture)", "мебел|кроват|шкаф|стол(?:ы|а|ов)?(?![а-я])|стул|тумб|furniture"),
        ("^(аренд|rental)", "аренд|rental"),
        ("^(доставк|рейс|delivery)", "доставк|рейс|delivery"),
        ("^техник", "аренд|техник"),
        ("^(поручн|мгн|пандус|handrail|ramp)", "поручн|мгн|пандус|handrail|ramp"),
        ("^(краск|покраск|окраск|paint)", "окраск|покраск|краск|paint"),
        ("^(шпакл|шпатл|putty)", "шпакл|шпатл|putty"),
        ("^(гипсокартон|гкл|drywall)", "гкл|гипсокартон|drywall"),
    ]

    // MARK: Разбор

    static func parse(_ text: String, targets: [ScopeCommandTarget]) -> ScopeCommandResult {
        var result = ScopeCommandResult()
        let input = normalize(text)
        guard !input.isEmpty else { return result }
        // В названии раздела двоеточие остаётся: до него — общее название, после — части.
        let index = targets.map { Indexed(target: $0, name: normalize($0.name), section: SmetaMatch.normalize($0.section).trimmingCharacters(in: .whitespaces)) }
        var mentioned = Set<String>()
        var restState: ScopeState? = nil

        for sentence in input.components(separatedBy: CharacterSet(charactersIn: ".;!?\n")) {
            var pending: [String] = []
            var last: (state: ScopeState, prefix: Bool, only: Bool)? = nil
            /// Действие без позиций («убери всё, что добавила проверка»): позиции могут идти следом.
            var bare: String? = nil
            for raw in sentence.components(separatedBy: ",") {
                var clause = strip(raw)
                guard !clause.isEmpty else { continue }
                if SmetaMatch.has(clause, resetAll) {
                    result.reset = true
                    result.changes = []
                    mentioned = []
                    continue
                }
                if SmetaMatch.has(clause, taxWords) {
                    if let mode = taxMode(in: clause) { result.taxMode = mode } else { result.unmatched.append(clause) }
                    // «Убери окна и посчитай с НДС» без запятой: кроме налога, во фразе есть позиции — их не теряем.
                    clause = strip(clause.replacingOccurrences(of: taxPhrase, with: " ", options: .regularExpression)
                        .replacingOccurrences(of: taxNoise, with: " ", options: .regularExpression))
                    let named = objects(in: withoutActions(clause))
                    guard !named.isEmpty, self.action(in: clause) != nil || (last?.prefix == true && named.contains { !find($0, index).keys.isEmpty }) else { continue }
                }
                let action = self.action(in: clause)
                let objects = self.objects(in: withoutActions(clause))
                guard let action else {
                    // Действия нет: «убери окна, двери» — как у предыдущего; «окна, двери не надо» — ждём следующего.
                    if let last, last.prefix {
                        apply(last.state, only: last.only, objects, index, &result, &mentioned, &restState)
                        if !objects.isEmpty { bare = nil }
                    } else {
                        pending += objects
                    }
                    continue
                }
                if let bare { result.unmatched.append(bare) }
                bare = pending.isEmpty && objects.isEmpty ? clause : nil
                apply(action.state, only: action.only, pending + objects, index, &result, &mentioned, &restState)
                pending = []
                last = (action.state, action.prefix, action.only)
            }
            if let bare { result.unmatched.append(bare) }
            // Перечисление без действия в конце: «окна не надо, двери» — как у последнего действия.
            if !pending.isEmpty {
                if let last { apply(last.state, only: last.only, pending, index, &result, &mentioned, &restState) }
                else { result.unmatched += pending }
            }
        }

        // «Остальное не надо»: всё, что не названо в этой команде.
        if let restState {
            let keys = targets.map(\.key).filter { !mentioned.contains($0) }
            if !keys.isEmpty { result.changes.append(ScopeChange(state: restState, phrase: "всё остальное", keys: keys)) }
        }
        return result
    }

    private struct Indexed {
        var target: ScopeCommandTarget
        var name: String
        var section: String
    }

    /// Действие во фразе: отрицание сильнее «опции», «опция» сильнее «убери» и «включи» («убери в опции» — в опции).
    private static func action(in clause: String) -> (state: ScopeState, prefix: Bool, only: Bool)? {
        let isOnly = SmetaMatch.has(clause, only)
        func position(_ pattern: String) -> Int? {
            guard let range = clause.range(of: pattern, options: .regularExpression) else { return nil }
            return clause.distance(from: clause.startIndex, to: range.lowerBound)
        }
        let found: (ScopeState, Int)?
        if let p = position(negation) { found = (.excluded, p) }
        else if let p = position(optional) { found = (.optional, p) }
        else if let p = position(exclusion) { found = (.excluded, p) }
        else if let p = position(inclusion) { found = (.included, p) }
        else if isOnly { found = (.included, position(only) ?? 0) }
        else { found = nil }
        guard let found else { return nil }
        // Действие стоит перед позициями («убери окна») — оно относится и к следующим в перечислении.
        let before = String(clause.prefix(found.1))
        return (found.0, objects(in: before).isEmpty, isOnly && found.0 == .included)
    }

    private static func apply(_ state: ScopeState, only: Bool, _ objects: [String], _ index: [Indexed],
                              _ result: inout ScopeCommandResult, _ mentioned: inout Set<String>, _ restState: inout ScopeState?) {
        var kept = Set<String>()
        for object in objects {
            if SmetaMatch.has(object, "^" + rest + "$") { restState = state; continue }
            let match = find(object, index)
            guard !match.keys.isEmpty else { result.unmatched.append(object); continue }
            result.changes.append(ScopeChange(state: state, phrase: object, keys: match.keys, sections: match.sections))
            mentioned.formUnion(match.keys)
            kept.formUnion(match.keys)
        }
        // «Только отделку и электрику»: названное — в смету, остальное — не надо.
        if only && !kept.isEmpty {
            let others = index.map(\.target.key).filter { !kept.contains($0) && !mentioned.contains($0) }
            if !others.isEmpty { result.changes.append(ScopeChange(state: .excluded, phrase: "всё остальное", keys: others)) }
            mentioned.formUnion(others)
        }
    }

    // MARK: Поиск позиций

    /// Позиции по словам человека: раздел целиком (все слова — в названии раздела) и работы, в названии которых есть все слова.
    /// Не нашлось с прилагательными («пожарную сигнализацию») — ищем по существительным.
    private static func find(_ object: String, _ index: [Indexed]) -> (keys: [String], sections: [String]) {
        if SmetaMatch.has(object, audited), tokens(object).allSatisfy({ SmetaMatch.has($0, audited) }) {
            return (index.filter(\.target.added).map(\.target.key), [])
        }
        let words = tokens(object)
        guard !words.isEmpty else { return ([], []) }
        // По номерам: «3.2» — позиция, «раздел 3» — все позиции с номером «3.…».
        if words.allSatisfy({ SmetaMatch.has($0, "^(?:\\d+(?:·\\d+)*|т\\d+)$") }) {
            var keys: [String] = []
            for word in words {
                for entry in index {
                    // Номера сравниваем в одном написании: «3.2» и «3,2» после чистки — «3·2».
                    let own = normalize(entry.target.number)
                    if (own == word || (!word.contains("·") && own.hasPrefix(word + "·"))) && !keys.contains(entry.target.key) { keys.append(entry.target.key) }
                }
            }
            return (keys, [])
        }
        let first = match(words, index)
        if !first.keys.isEmpty { return first }
        // Существительные на «-ение», «-ание», «-тие» («освещение», «отопление») — не прилагательные.
        let nouns = words.filter { !SmetaMatch.has($0, "(?:ый|ий|ой|ая|яя|ое|ее|ые|ие|ую|юю|ого|его|ому|ему|ым|им|ых|их|ыми|ими)$") || SmetaMatch.has($0, "(?:ение|ание|яние|тие)$") }
        if !nouns.isEmpty && nouns.count < words.count { return match(nouns, index) }
        return ([], [])
    }

    /// Налоговый режим по словам: «с НДС», «без НДС», «НДС в том числе», «упрощёнка 5 %», «самозанятый».
    static func taxMode(in clause: String) -> String? {
        if SmetaMatch.has(clause, "самозанят|" + word("нпд")) { return "npd" }
        if SmetaMatch.has(clause, taxOff) { return "none" }
        if SmetaMatch.has(clause, "(?:усн|упрощ[а-я]*|ндс|vat)[^0-9]{0,16}5(?![0-9])|(?<![0-9])5\\s*%?\\s*(?:ндс|vat)") { return "usn5" }
        if SmetaMatch.has(clause, "(?:усн|упрощ[а-я]*|ндс|vat)[^0-9]{0,16}7(?![0-9])|(?<![0-9])7\\s*%?\\s*(?:ндс|vat)") { return "usn7" }
        if SmetaMatch.has(clause, "в том числе|внутри|включен|включая|в цене|included|inclusive") { return "vat_included" }
        let with = SmetaMatch.has(clause, word("с|со|плюс|with|plus") + "\\s+(?:ндс|vat)|(?:ндс|vat)\\s+(?:сверху|22|on\\s+top)|\\+\\s*(?:ндс|vat)")
        let without = SmetaMatch.has(clause, word("без|without|no") + "(?:\\s+(?:ндс|vat|налог[а-я]*))?") || SmetaMatch.has(clause, "не\\s+облага")
        // «С НДС и без» — считаем с НДС: экран покажет обе цены.
        if with { return "vat_on_top" }
        if without { return "none" }
        return SmetaMatch.has(clause, word("ндс|vat")) ? "vat_on_top" : nil
    }

    private static func match(_ words: [String], _ index: [Indexed]) -> (keys: [String], sections: [String]) {
        let matchers = words.map(matcher)
        var keys: [String] = []
        var sections: [String] = []
        var whole = Set<String>()
        for title in Set(index.map(\.section)) where covers(matchers, title) { whole.insert(title) }
        for entry in index {
            if whole.contains(entry.section) {
                keys.append(entry.target.key)
                if !sections.contains(entry.target.section) { sections.append(entry.target.section) }
            } else if matchers.allSatisfy({ $0(entry.name) }) {
                keys.append(entry.target.key)
            }
        }
        return (keys, sections)
    }

    /// Раздел подходит целиком, когда слова человека — про весь раздел, а не про одну из его частей:
    /// «Электромонтажные работы» ← «электрику», «Отделка стен» ← «отделку»; но «Окна и двери» ← «окна» — только окна,
    /// «Пожарная безопасность: сигнализация, лестница» ← «сигнализацию» — только сигнализация (а «пожарную безопасность» — весь).
    private static func covers(_ matchers: [(String) -> Bool], _ title: String) -> Bool {
        guard !title.isEmpty else { return false }
        func all(_ text: String) -> Bool { matchers.allSatisfy { $0(text) } }
        let pieces = title.components(separatedBy: ":")
        if pieces.count > 1 { return all(pieces[0]) }
        let parts = title.replacingOccurrences(of: "(?<![\(letter)])(?:и|или|and)(?![\(letter)])|[,;/&+]", with: "|", options: .regularExpression)
            .components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !tokens($0).isEmpty }
        return !parts.isEmpty && parts.allSatisfy(all)
    }

    /// Проверка «слово человека есть в названии»: по словарю сметчика или по основе слова.
    private static func matcher(_ word: String) -> (String) -> Bool {
        // «Шпаклёвка стен под окраску», «Закладные для поручней» — не окраска и не поручни: слово после «под», «для»,
        // «перед», «после» называет назначение, а не саму работу.
        if let entry = synonyms.first(where: { SmetaMatch.has(word, $0.trigger) }) {
            let pattern = "(?<![\(letter)])(?<!под |для |перед |после )(?:\(entry.pattern))"
            return { SmetaMatch.has($0, pattern) }
        }
        let stem = self.stem(word)
        return { text in
            let words = tokens(text, keepStopWords: true)
            return words.indices.contains { n in same(stem, self.stem(words[n])) && !(n > 0 && purposeWords.contains(words[n - 1])) }
        }
    }

    private static let purposeWords: Set<String> = ["под", "для", "перед", "после"]

    /// Основы совпадают: равны или расходятся только в хвосте («плитк» — «плиток», «потолк» — «потолок»).
    static func same(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let common = zip(a, b).prefix { $0 == $1 }.count
        return common >= max(4, min(a.count, b.count) - 1)
    }

    private static let endings = ["иями", "ями", "ами", "ией", "иях", "ого", "его", "ому", "ему", "ыми", "ими", "ую", "юю", "ая", "яя", "ое", "ее", "ые", "ие",
                                  "ый", "ий", "ой", "ей", "ом", "ем", "ам", "ям", "ах", "ях", "ов", "ев", "ию", "ия", "ии", "ью", "а", "я", "о", "е", "ы", "и", "у", "ю", "ь", "s"]

    /// Основа слова: без окончания, не короче трёх букв.
    static func stem(_ word: String) -> String {
        for ending in endings where word.count - ending.count >= 3 && word.hasSuffix(ending) { return String(word.dropLast(ending.count)) }
        return word
    }

    // MARK: Текст

    static func normalize(_ text: String) -> String {
        SmetaMatch.normalize(text)
            .replacingOccurrences(of: "в\\s*т\\.\\s*ч\\.?", with: "в том числе", options: .regularExpression)
            .replacingOccurrences(of: "(?<=[0-9])[.,](?=[0-9])", with: "·", options: .regularExpression)
            .replacingOccurrences(of: "№", with: " ")
            .replacingOccurrences(of: "\\s[—–-]+\\s", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "[:«»\"()]", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "[ \\t\\u00A0]+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// Фраза без союза в начале: «а двери оставь» → «двери оставь».
    private static func strip(_ clause: String) -> String {
        clause.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "^(?:(?:а|но|и|зато|еще|также|плюс|and|but|also)\\s+)+", with: "", options: .regularExpression)
    }

    /// Фраза без слов действия: остаются названия позиций.
    private static func withoutActions(_ clause: String) -> String {
        [negation, optional, exclusion, inclusion, only].reduce(clause) { $0.replacingOccurrences(of: $1, with: " ", options: .regularExpression) }
    }

    /// Позиции во фразе: «окна и кондиционеры» — две.
    private static func objects(in text: String) -> [String] {
        text.replacingOccurrences(of: "(?<![\(letter)])(?:и|плюс|да|and|plus)(?![\(letter)])|[/&+]", with: "|", options: .regularExpression)
            .components(separatedBy: "|")
            .map { tokens($0).joined(separator: " ") }
            .filter { !$0.isEmpty }
    }

    /// Слова фразы без служебных; слово через дефис — целиком и по частям не делим («сплит-системы»).
    private static func tokens(_ text: String, keepStopWords: Bool = false) -> [String] {
        text.components(separatedBy: CharacterSet(charactersIn: " \t,.;:!?()«»\"/\\|"))
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "-—–'")) }
            .filter { $0.count >= 2 || Int($0) != nil }
            .filter { keepStopWords || !stopWords.contains($0) }
    }
}
