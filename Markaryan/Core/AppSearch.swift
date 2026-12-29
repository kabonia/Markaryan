import Foundation

// MARK: - Поиск обычными словами
// «сколько стоит ремонт», «подписать акт», «чертёж», «приемка» без «ё»: ищем по словам, а не по куску строки целиком.
// Слово сравнивается по основе («смету» = «смета»), начало слова подходит, пока человек ещё печатает, «е» и «ё» — одна
// буква, служебные слова («где», «как», «мне») не мешают. Ничего не нашлось — одна опечатка прощается, затем
// показываем похожее. Чистый Foundation, проверяется тестами (Tests/Search).

/// Слово для сравнения: буквы и его основы.
struct SearchWord: Equatable {
    let text: [UInt16]
    let stems: [[UInt16]]
    /// Иероглифы: слов через пробел нет, ищем куском.
    let solid: Bool

    init(_ word: String) {
        text = Array(word.utf16)
        solid = SearchText.isSolid(text)
        stems = solid ? [text] : SearchText.stems(word).map { Array($0.utf16) }
    }
}

enum SearchText {
    // MARK: Общий вид строки

    private static let letters: [Unicode.Scalar: Unicode.Scalar] = {
        var map: [Unicode.Scalar: Unicode.Scalar] = ["ё": "е", "ñ": "n", "ç": "c", "²": "2", "³": "3"]
        for (plain, list) in [("a", "áàäâãå"), ("e", "éèëê"), ("i", "íìïî"), ("o", "óòöôõ"), ("u", "úùüû")] as [(Unicode.Scalar, String)] {
            for scalar in list.unicodeScalars { map[scalar] = plain }
        }
        return map
    }()

    /// Строчные, «ё» → «е», латиница без знаков над буквами; всё, что не буква и не цифра, — пробел.
    static func words(_ text: String) -> [String] {
        var out: [String] = []
        var word = String.UnicodeScalarView()
        func close() {
            guard !word.isEmpty else { return }
            out.append(String(word))
            word = String.UnicodeScalarView()
        }
        for scalar in text.precomposedStringWithCanonicalMapping.lowercased().unicodeScalars {
            let letter = letters[scalar] ?? scalar
            if letter.properties.isAlphabetic || letter.properties.numericType != nil { word.append(letter) } else { close() }
        }
        close()
        return out.flatMap(split)
    }

    /// «600х600» — два числа, «3д» и «2д» — «3d» и «2d».
    private static func split(_ word: String) -> [String] {
        if word == "3д" || word == "3d" { return ["3d"] }
        if word == "2д" || word == "2d" { return ["2d"] }
        guard let first = word.first, isDigit(first) else { return [word] }
        let parts: [Substring] = word.split(whereSeparator: { $0 == "x" || $0 == "х" })
        guard parts.count > 1 else { return [word] }
        for part in parts where !part.allSatisfy(isDigit) { return [word] }
        return parts.map { String($0) }
    }

    private static func isDigit(_ letter: Character) -> Bool { letter.isASCII && letter.isNumber }

    /// Китайские и японские знаки (и хангыль): пробелов между словами нет.
    static func isSolid(_ text: [UInt16]) -> Bool {
        text.contains { (0x3040...0x30FF).contains($0) || (0x3400...0x9FFF).contains($0) || (0xAC00...0xD7AF).contains($0) }
    }

    // MARK: Основа слова

    private static let endings: [String] = ["иями", "иях", "иям", "ями", "ами", "ией", "ого", "его", "ому", "ему", "ыми", "ими", "ую", "юю", "ая", "яя",
                                            "ое", "ее", "ые", "ие", "ый", "ий", "ой", "ей", "ом", "ем", "ам", "ям", "ах", "ях", "ов", "ев", "ью",
                                            "ию", "ия", "ии", "а", "я", "о", "е", "у", "ю", "ы", "и", "ь", "й"]

    /// Основы слова: «чертежи» → «чертеж», «плиток» → «плиток» и «плитк» (беглая гласная), «tiles» → «tile».
    static func stems(_ word: String) -> [String] {
        guard let scalar = word.unicodeScalars.first else { return [] }
        guard (0x0400...0x04FF).contains(scalar.value) else { return latinStems(word) }
        var stem = word
        for ending in endings where word.hasSuffix(ending) && word.count - ending.count >= 3 {
            stem = String(word.dropLast(ending.count))
            break
        }
        var out = [stem]
        // «плиток» ~ «плитка», «точек» ~ «точка», «потолок» ~ «потолка», «Павел» ~ «Павлу».
        let tail: [Character] = Array(stem.suffix(2))
        if stem.count >= 5, "ое".contains(tail[0]), "кцнл".contains(tail[1]) {
            var short = String(stem.dropLast(2))
            short.append(tail[1])
            out.append(short)
        }
        return out
    }

    private static func latinStems(_ word: String) -> [String] {
        guard word.count >= 4 else { return [word] }
        if word.hasSuffix("ing"), word.count >= 6 { return [String(word.dropLast(3))] }
        if word.hasSuffix("s"), !word.hasSuffix("ss") { return [String(word.dropLast(1))] }
        return [word]
    }

    // MARK: Служебные слова

    /// Не обязательны: совпали — хорошо, нет — не беда. Запрос из одних таких слов ищется целиком.
    static let weak: Set<String> = {
        let words: [Substring] = weakText.split(whereSeparator: \.isWhitespace)
        return Set(words.map { String($0) })
    }()
    private static let weakText = """
    в во на по и а с со к ко у о об от до для из за под над при же ли бы не ни ну это этот эта эти то та те так там тут \
    что как где куда когда какой какая какие какое сколько почему можно нужно надо хочу хочется нужен нужна нужны мне меня мой моя мое мои \
    моего моей мою моих я мы нам наш наша наши вы ваш есть быть еще уже или через прямо сейчас \
    сделать сделай делать посмотреть посмотри смотреть увидеть открыть открой открывать найти найди искать поиск показать покажи перейти зайти \
    посчитать посчитай рассчитать подсчитать узнать получить купить заказать новый новая новое новую добавить добавь создать создай \
    the a an my our your to of for in on at and or how what where when is are do does can could i me we want need show open find get see make buy new add please \
    el la los las un una unos unas de del al en y o a para por con mi mis tu que como donde cuando cuanto quiero ver abrir buscar hacer comprar nuevo nueva
    """
}

// MARK: - Запрос

struct SearchQuery {
    struct Term {
        let word: SearchWord
        /// Служебное слово: помогает, но не обязательно.
        let weak: Bool
        /// Последнее слово: человек мог его не допечатать.
        let last: Bool
        /// Слово дописано: началом другого слова его не считаем.
        var whole = false
    }

    private(set) var terms: [Term]
    var isEmpty: Bool { terms.isEmpty }
    /// Тот же запрос, где все слова уже дописаны.
    var finished: SearchQuery {
        var query = self
        for index in query.terms.indices { query.terms[index].whole = true }
        return query
    }
    /// Ничего не напечатано. Одни знаки («…», «-») — уже запрос, просто по нему ничего нет.
    private let blank: Bool

    init(_ text: String) {
        blank = text.allSatisfy(\.isWhitespace)
        let words = SearchText.words(text)
        let allWeak = words.allSatisfy { SearchText.weak.contains($0) }
        terms = words.enumerated().map { index, word in
            Term(word: SearchWord(word), weak: !allWeak && SearchText.weak.contains(word), last: index == words.count - 1)
        }
    }

    /// Насколько слово подходит: 5 — то же, 4 — та же основа, 3 — начало слова, 2 — однокоренное, 1 — кусок или опечатка, 0 — нет.
    static func level(_ term: Term, _ word: SearchWord, typos: Bool = false) -> Int {
        let a = term.word, b = word
        if a.solid || b.solid { return solidLevel(a.text, b.text) }
        if a.text == b.text { return 5 }
        for one in a.stems where b.stems.contains(one) { return 4 }
        let count = a.text.count
        // «сме…» — ещё печатает; одну букву ищем только в начале последнего слова.
        if !term.whole, starts(b.text, a.text), count >= 2 || term.last { return count >= 2 ? 3 : 1 }
        // Дальше основы — только окончание: «блоки» — это не «блокировка»; короткая основа дописанного слова — не «планки» от «плана».
        for stem in a.stems where stem.count >= (term.whole ? 5 : 4) && b.text.count - stem.count <= 5 && starts(b.text, stem) { return 3 }
        for stem in b.stems where stem.count >= 5 && count - stem.count <= 4 && starts(a.text, stem) { return 2 }
        // «гранит» — конец слова «керамогранит», «блок» — «пеноблок»; «город» посреди «перегородки» не считаем.
        for stem in a.stems where stem.count >= 4 && b.stems.contains(where: { ends($0, stem) }) { return 1 }
        if typos, count >= 5, near(a.text, b.text, limit: count >= 9 ? 2 : 1) { return 1 }
        return 0
    }

    private static func solidLevel(_ a: [UInt16], _ b: [UInt16]) -> Int {
        if a == b { return 5 }
        if starts(b, a) { return 4 }
        if a.count >= 2, contains(b, a) || (b.count >= 2 && contains(a, b)) { return 3 }
        return 0
    }

    private static func starts(_ word: [UInt16], _ head: [UInt16]) -> Bool {
        guard !head.isEmpty, word.count >= head.count else { return false }
        for index in head.indices where word[index] != head[index] { return false }
        return true
    }

    private static func ends(_ word: [UInt16], _ tail: [UInt16]) -> Bool {
        let shift = word.count - tail.count
        guard !tail.isEmpty, shift >= 0 else { return false }
        for index in tail.indices where word[shift + index] != tail[index] { return false }
        return true
    }

    private static func contains(_ word: [UInt16], _ piece: [UInt16]) -> Bool {
        guard !piece.isEmpty, word.count >= piece.count else { return false }
        for start in 0...(word.count - piece.count) {
            var same = true
            for index in piece.indices where word[start + index] != piece[index] { same = false; break }
            if same { return true }
        }
        return false
    }

    /// Одна опечатка (две — в длинном слове): замена, пропуск, лишняя буква или две соседние местами. Слово из списка может
    /// быть длиннее — человек не допечатал, — поэтому сравниваем и с его началом.
    static func near(_ a: [UInt16], _ b: [UInt16], limit: Int) -> Bool {
        // Первая буква почти всегда верная: так «краска» не превращается в «маска».
        guard let first = a.first, first == b.first, b.count + limit >= a.count else { return false }
        for length in Set([b.count, a.count, a.count + 1, a.count - 1]) where length > 0 && length <= b.count {
            if distance(a, Array(b[0..<length]), limit: limit) <= limit { return true }
        }
        return false
    }

    private static func distance(_ a: [UInt16], _ b: [UInt16], limit: Int) -> Int {
        guard abs(a.count - b.count) <= limit else { return limit + 1 }
        var before = [Int](repeating: 0, count: b.count + 1)
        var row = Array(0...b.count)
        for i in 1...a.count {
            var next = [Int](repeating: 0, count: b.count + 1)
            next[0] = i
            for j in 1...b.count {
                var best = min(row[j] + 1, next[j - 1] + 1, row[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { best = min(best, before[j - 2] + 1) }
                next[j] = best
            }
            before = row
            row = next
        }
        return row[b.count]
    }

    // MARK: Своё: задачи, комнаты, покупки, фото

    /// Каждое значимое слово запроса есть в одном из текстов. Пустой запрос — подходит всё.
    func matches(_ texts: [String]) -> Bool {
        guard !terms.isEmpty else { return blank }
        let words = texts.map { SearchCache.words($0) }
        return terms.allSatisfy { term in
            term.weak || words.contains { list in list.contains { Self.level(term, $0) > 0 } }
        }
    }

    /// Совпавшие слова названия — для подсветки в строке найденного.
    func highlights(in title: String) -> [Range<String.Index>] {
        guard !terms.isEmpty else { return [] }
        var out: [Range<String.Index>] = []
        var index = title.startIndex
        while index < title.endIndex {
            guard title[index].isLetter || title[index].isNumber else { index = title.index(after: index); continue }
            var end = index
            while end < title.endIndex, title[end].isLetter || title[end].isNumber { end = title.index(after: end) }
            let words = SearchCache.words(String(title[index..<end]))
            if terms.contains(where: { term in !term.weak && words.contains { Self.level(term, $0) > 0 } }) { out.append(index..<end) }
            index = end
        }
        return out
    }
}

/// Слова уже разобранных текстов: на каждую букву запроса сверяются сотни строк, и разбирать их заново незачем.
/// Только главный поток (поиск считается в `body`).
enum SearchCache {
    nonisolated(unsafe) private static var known: [String: [SearchWord]] = [:]
    /// Перевод русского ключа: комната «Гостиная» находится и по «Living room». Ставит приложение (`AppSearch.shared`).
    nonisolated(unsafe) static var translate: (String) -> String = { $0 } { didSet { known.removeAll() } }

    static func words(_ text: String) -> [SearchWord] {
        if let words = known[text] { return words }
        var words = SearchText.words(text).map { SearchWord($0) }
        let translated = translate(text)
        if translated != text { words += SearchText.words(translated).map { SearchWord($0) } }
        // Тексты объектов (задачи, дневник, покупки) меняются — запомненное не копим без конца.
        if known.count > 4000 { known.removeAll(keepingCapacity: true) }
        known[text] = words
        return words
    }
}

// MARK: - Поиск по функциям и калькуляторам

final class AppSearch {
    struct Result<Item> {
        /// Нашлось по словам; простили опечатку; точного нет — показываем похожее (на экране так и пишем).
        enum Match { case exact, typo, similar }

        var items: [Item] = []
        var match: Match = .exact
        var similar: Bool { match == .similar }
    }

    private struct Phrase {
        let words: [SearchWord]
        /// Имя, слова людей, пояснение — в таком порядке важности.
        let weight: Int
    }

    private struct Entry<Item> {
        let item: Item
        let phrases: [Phrase]
    }

    private let functionIndex: [Entry<AppFunction>]
    private let calculatorIndex: [Entry<CalculationKind>]
    private var lastFunctions: (text: String, result: Result<AppFunction>)?
    private var lastCalculators: (text: String, result: Result<CalculationKind>)?

    private static let nameWeight = 100

    /// `translate` — перевод русского ключа на язык приложения, `language` — его код («ru», «en», «es», «zh-Hans»).
    init(language: String = "ru", translate: @escaping (String) -> String = { $0 }) {
        func phrase(_ text: String, _ weight: Int) -> Phrase { Phrase(words: SearchText.words(text).map { SearchWord($0) }, weight: weight) }
        /// Имя ищем и по‑русски, и на языке приложения.
        func both(_ text: String, _ weight: Int) -> [Phrase] {
            let translated = translate(text)
            return translated == text ? [phrase(text, weight)] : [phrase(translated, weight), phrase(text, weight)]
        }
        func said(_ text: String) -> [Phrase] { text.split(separator: ",").map { phrase(String($0), 60) } }
        functionIndex = AppCatalog.all.map { item in
            var phrases = both(item.title, Self.nameWeight) + both(item.note, 30) + said(item.ru) + said(item.en)
            if language.hasPrefix("es") { phrases += said(item.es) }
            if language.hasPrefix("zh") { phrases += said(item.zh) }
            return Entry(item: item, phrases: phrases.filter { !$0.words.isEmpty })
        }
        calculatorIndex = CalculationKind.allCases.map { kind in
            let phrases = both(kind.title, Self.nameWeight) + both(kind.summary, 30) + said(Self.calculatorWords[kind] ?? "")
            return Entry(item: kind, phrases: phrases.filter { !$0.words.isEmpty })
        }
    }

    /// Функции по запросу: лучшие первыми.
    func functions(_ text: String) -> Result<AppFunction> {
        if let lastFunctions, lastFunctions.text == text { return lastFunctions.result }
        let query = SearchQuery(text)
        var result = Self.find(Self.settled(query, by: calculatorIndex), in: functionIndex)
        // Сказано словами калькулятора — опечатку и похожее не ищем: «паркет» — ламинат, а не «пакеты» кредитов.
        if result.match != .exact, Self.finds(query, in: calculatorIndex) { result = Result() }
        lastFunctions = (text, result)
        return result
    }

    func calculators(_ text: String) -> Result<CalculationKind> {
        if let lastCalculators, lastCalculators.text == text { return lastCalculators.result }
        var result = Self.find(Self.settled(SearchQuery(text), by: functionIndex), in: calculatorIndex)
        // Похожие калькуляторы не предлагаем («смеситель» — не «смесь»), а опечатку прощаем, только если и функций нет.
        if result.similar || (result.match == .typo && functions(text).match == .exact) { result = Result() }
        lastCalculators = (text, result)
        return result
    }

    /// Слово целиком есть в соседнем списке — значит, дописано: «блоки» — кладка, а не «экран блокировки», «план» — не «планки».
    private static func settled<Item>(_ query: SearchQuery, by index: [Entry<Item>]) -> SearchQuery {
        finds(query.finished, in: index) ? query.finished : query
    }

    /// Есть ли что‑то по самим словам, без опечаток.
    private static func finds<Item>(_ query: SearchQuery, in index: [Entry<Item>]) -> Bool {
        !query.isEmpty && index.contains { best(query, $0, typos: false, whole: true) > 0 }
    }

    private static func find<Item>(_ query: SearchQuery, in index: [Entry<Item>]) -> Result<Item> {
        guard !query.isEmpty else { return Result() }
        let exact = ranked(index) { best(query, $0, typos: false, whole: true) }
        if !exact.isEmpty { return Result(items: exact) }
        let typed = ranked(index) { best(query, $0, typos: true, whole: true) }
        if !typed.isEmpty { return Result(items: typed, match: .typo) }
        let similar = ranked(index) { best(query, $0, typos: true, whole: false) }
        return Result(items: Array(similar.prefix(6)), match: .similar)
    }

    /// Подошедшие — лучшие первыми, при равенстве — в порядке каталога.
    private static func ranked<Item>(_ index: [Entry<Item>], _ score: (Entry<Item>) -> Int) -> [Item] {
        var hits: [(offset: Int, score: Int)] = []
        for (offset, entry) in index.enumerated() {
            let value: Int = score(entry)
            if value > 0 { hits.append((offset: offset, score: value)) }
        }
        hits.sort { (a: (offset: Int, score: Int), b: (offset: Int, score: Int)) -> Bool in
            if a.score != b.score { return a.score > b.score }
            return a.offset < b.offset
        }
        return hits.map { index[$0.offset].item }
    }

    /// Лучшая из фраз функции. `whole` — нужны все значимые слова запроса; иначе — хотя бы одно, но уверенно.
    private static func best<Item>(_ query: SearchQuery, _ entry: Entry<Item>, typos: Bool, whole: Bool) -> Int {
        var top = 0
        var reached = [Int](repeating: 0, count: query.terms.count)
        // По одной букве ищем только в именах: в словах людей на неё начинается половина приложения.
        let one = query.terms.count == 1 && query.terms[0].word.text.count == 1 && !query.terms[0].word.solid
        for phrase in entry.phrases where !one || phrase.weight == Self.nameWeight {
            var score = phrase.weight, matched = 0, complete = true, sure = false, weakest = 5
            for (index, term) in query.terms.enumerated() {
                var level = 0
                for word in phrase.words { level = max(level, SearchQuery.level(term, word, typos: typos)) }
                reached[index] = max(reached[index], level)
                if level > 0 {
                    matched += 1
                    weakest = min(weakest, level)
                    score += (term.weak ? 60 : 100) + level * 8
                    if !term.weak, level >= 3 { sure = true }
                } else if !term.weak {
                    complete = false
                }
            }
            guard matched > 0, whole ? complete : sure else { continue }
            // Кусок слова в имени слабее целого слова у людей: «sign» — «подписать акт», а не «Design».
            if weakest == 1 { score -= 40 }
            // Запрос — вся фраза целиком (слово в слово — ещё лучше); фраза вся в запросе: «купить плитку» — это «плитка», а не
            // «примерить плитку»; фраза начинается с него.
            if matched == phrase.words.count, weakest >= 4 { score += matched == query.terms.count ? (weakest == 5 ? 60 : 40) : 15 }
            if let first = query.terms.first, let word = phrase.words.first, SearchQuery.level(first, word, typos: typos) > 0 { score += 10 }
            top = max(top, score)
        }
        // Слова запроса нашлись, но в разных фразах: подходит, только ниже остальных.
        if top == 0, whole, zip(query.terms, reached).allSatisfy({ $0.weak || $1 >= 2 }) {
            top = 40 + reached.reduce(0, +) * 4
        }
        return top
    }

    // MARK: Что предложить

    /// Примеры под пустым полем: каждый обязан что‑то находить и на новом телефоне (проверяет тест).
    static let examples = ["сколько стоит ремонт", "плитка", "скан комнаты", "подписать акт", "чертежи"]

    /// Ничего не нашлось — самые частые дела вместо пустого экрана.
    static let popular: [AppSpot] = [.scanRoom, .price, .quoteCheck, .designPhoto, .drawings, .acceptance]

    /// Как ещё называют калькуляторы.
    private static let calculatorWords: [CalculationKind: String] = [
        .tiles: "кафель, керамогранит, плитка на пол, плиточный клей, затирка, tile adhesive, grout, azulejos, baldosas",
        .paint: "краска, покрасить стены, банка краски, эмаль, колер, wall paint",
        .screed: "стяжка, пескобетон, выровнять пол, floor screed",
        .plaster: "штукатурка стен, гипсовая штукатурка, выровнять стены",
        .wallpaper: "поклеить обои, рулоны обоев, wallpaper rolls",
        .laminate: "паркет, подложка, кварцвинил, напольное покрытие, flooring",
        .skirting: "плинтуса, baseboard",
        .waterproofing: "гидроизоляция ванной, мастика",
        .selfLeveling: "ровнитель, самовыравнивающийся пол, выровнять пол",
        .slopes: "откосы окон",
        .electricPoints: "розетки, выключатели, кабель, провод, электрика, sockets, cable",
        .primer: "грунт, грунтовать",
        .slab: "фундамент, плита, бетон, foundation",
        .strip: "фундамент, лента, бетон, foundation",
        .piles: "сваи, свайный фундамент, foundation",
        .concreteMix: "бетон, цемент, раствор, замес, песок, щебень, cement",
        .rebar: "арматура, прутки, каркас",
        .masonry: "кирпич, газобетон, пеноблок, блоки, кладка, перегородка, bricks, blocks",
        .drywall: "гкл, перегородка, короб, потолок из гипсокартона, plasterboard",
        .roof: "крыша, черепица, металлочерепица, стропила, roofing",
        .insulation: "минвата, пенопласт, пеноплэкс, утепление, утеплить",
        .fence: "забор, профлист, столбы",
        .archRoof: "арка, арочный навес, поликарбонат, теплица, свод",
    ]
}
