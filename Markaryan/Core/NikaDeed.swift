import Foundation

// MARK: - Дело: что Ника записывает в открытый объект с любого экрана
// Задача со сроком, перенос срока, отметка «сделано / куплено / оплачено», замечание, покупка, сообщение человеку. Разбирают его
// правила на телефоне (`AssistantStep.deed`) и ответ сервера (`AssistantActionMapper.deed`), делает — `NikaDesk` на данных объекта, а
// не нажатиями на экране. Чистая часть — здесь; проверка — Tests/NikaDeed.

enum NikaDeed: Equatable, Sendable {
    /// Новая задача: срок — если назвали, `who` — кому («Сергею», «плиточнику»).
    case task(String, when: NikaWhen?, who: String?)
    /// Перенести срок задачи; без имени — последней.
    case move(NikaMark, to: NikaWhen)
    /// Отметить: задача сделана, позиция куплена, платёж оплачен.
    case mark(NikaMark)
    /// Замечание к работе; `room` — своя комната или место словами.
    case remark(String, room: String?)
    case buy([NikaPurchase])
    /// Работа в график: где, с какого дня, на сколько дней и кто.
    case work(String, place: String?, start: NikaWhen?, days: Int?, who: String?)
    /// Отделка «как в спальне»: `room` — где сделать (nil — открытая комната), `surfaces` — что повторить (пусто — всё).
    case like(String, room: String?, surfaces: [AssistantSurface])
    /// Позвонить или написать: по имени, роли или специальности. Набирает и отправляет человек сам.
    case reach(NikaReach)
    /// Найти снимок словами: «трубы в гостиной до штукатурки».
    case photo(String)
    /// Вспомнить записанное: «что решили по затирке».
    case recall(String)

    /// Место карты, где видно сделанное: кнопка «Показать».
    var place: String? {
        switch self {
        case .task, .move: return "tasks"
        case .mark(let mark): return mark.kind.map(\.place)
        case .remark: return "remarks"
        case .buy: return "purchase"
        case .work: return "schedule"
        case .photo: return "files"
        case .recall: return "diary"
        case .reach, .like: return nil
        }
    }

    /// Нужен экран: позвонить, написать и посмотреть снимок можно только в приложении.
    var needsScreen: Bool {
        switch self {
        case .reach, .photo: return true
        default: return false
        }
    }
    /// Сами слова дела: ими оно остаётся в дневнике, если записать его некуда.
    var words: String {
        switch self {
        case .task(let text, _, _), .remark(let text, _), .work(let text, _, _, _, _), .photo(let text), .recall(let text): return text
        case .buy(let list): return list.map(\.name).joined(separator: ", ")
        case .move(let mark, _), .mark(let mark): return mark.name ?? ""
        case .like(let from, _, _): return from
        case .reach(let reach): return reach.text ?? reach.name ?? ""
        }
    }
    /// Записывает в объект (`NikaBook`), а не показывает и не узнаёт.
    var writes: Bool {
        switch self {
        case .reach, .photo, .recall: return false
        default: return true
        }
    }
}

/// О какой вещи объекта речь: по имени, как сказали, или уже выбранная из похожих.
struct NikaMark: Equatable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case task, purchase, payment
        var place: String {
            switch self {
            case .task: return "tasks"
            case .purchase: return "purchase"
            case .payment: return "payments"
            }
        }
    }

    /// Как сказали: «аванс», «клей»; nil — «задача сделана», «перенеси на пятницу».
    var name: String?
    /// Что это; nil — «отметь клей»: ищем среди задач, покупок и платежей.
    var kind: Kind?
    var id: UUID? = nil
    /// Сколько заплатили, ₽, — если назвали.
    var amount: Double? = nil
}

/// Вещь объекта, о которой может идти речь.
struct NikaThing: Equatable, Sendable {
    var id: UUID
    var kind: NikaMark.Kind
    var title: String
    /// Сумма платежа — чтобы спросить «Аванс, 40 000 ₽?».
    var amount: Double? = nil

    enum Found: Equatable, Sendable {
        case one(NikaThing)
        /// Подходят несколько: спросить, какая.
        case several([NikaThing])
        case none
    }

    /// Найти вещь. Все слова просьбы есть в названии — она; несколько одинаково похожих — спросить; почти похожая одна — тоже она.
    /// Без имени («задача сделана») — если такая вещь одна.
    static func find(_ mark: NikaMark, in things: [NikaThing]) -> Found {
        if let id = mark.id { return things.first { $0.id == id }.map { .one($0) } ?? .none }
        let list = mark.kind.map { kind in things.filter { $0.kind == kind } } ?? things
        guard let name = mark.name, !name.isEmpty else { return list.count == 1 ? .one(list[0]) : list.isEmpty ? .none : .several(Array(list.prefix(4))) }
        let titles = list.map(\.title)
        let hits = AssistantNames.best(name, in: titles), near = hits.isEmpty ? AssistantNames.close(name, in: titles) : hits
        // Дословно названная важнее той, где это слово — часть названия: «клей» — «Клей», а не «Клей для обоев».
        let exact = AssistantNames.exact(name, in: titles), found = (exact.isEmpty ? near : exact).map { list[$0] }
        return found.isEmpty ? .none : found.count == 1 ? .one(found[0]) : .several(Array(found.prefix(4)))
    }
}

/// Позвонить или написать.
struct NikaReach: Equatable, Sendable {
    /// Имя, как сказали: «Сергею». На сервер список людей не уходит: узнаёт человека телефон (`NikaPeople`).
    var name: String? = nil
    /// `ContactRole.rawValue` и `Trade.rawValue`.
    var role: String? = nil
    var trade: String? = nil
    /// Написать, а не позвонить.
    var message = false
    /// Что написать: «напиши прорабу, что плитка приехала» — «Плитка приехала».
    var text: String? = nil

    /// Сообщение целиком: приветствие и слова человека. Перед отправкой его видно и можно поправить.
    func letter(to person: String, object: String, tr: (String) -> String) -> String {
        let first = person.split(whereSeparator: { $0 == " " || $0 == "," }).first.map(String.init) ?? person
        guard let text, !text.isEmpty else { return String(format: tr("Здравствуйте, %@! Пишу по объекту «%@»."), first, object) }
        return String(format: tr("Здравствуйте, %@! %@"), first, text)
    }
}

// MARK: - Покупка словами: «два мешка клея», «белую краску», «пять розеток»

struct NikaPurchase: Equatable, Sendable {
    /// В именительном падеже: «Клей», «Белая краска», «Розетки».
    var name: String
    var count: Double? = nil
    /// Единица списка покупок (`ShoppingUnits`): «мешок», «м²», «шт»; nil — штуки.
    var unit: String? = nil

    /// Что купить: через запятую и «и» — отдельными позициями.
    static func list(_ text: String) -> [NikaPurchase] {
        if text.unicodeScalars.contains(where: { (0x3400...0x9FFF).contains($0.value) }) {
            return text.split(whereSeparator: { "，,、和".contains($0) }).compactMap { chinese(String($0)) }
        }
        var parts: [[String]] = [[]]
        for raw in text.split(whereSeparator: \.isWhitespace) {
            let word = raw.trimmingCharacters(in: CharacterSet(charactersIn: ".;:!?«»\"()")), last = word.hasSuffix(",")
            let clean = word.trimmingCharacters(in: CharacterSet(charactersIn: ",")), low = clean.lowercased()
            if ["и", "and", "y", "ещё", "еще", "также", "плюс"].contains(low) { if !(parts.last ?? []).isEmpty { parts.append([]) }; continue }
            if !clean.isEmpty { parts[parts.count - 1].append(clean) }
            if last, !(parts.last ?? []).isEmpty { parts.append([]) }
        }
        return parts.compactMap(one)
    }

    private static func one(_ words: [String]) -> NikaPurchase? {
        var rest = words[...]
        while let first = rest.first, ["нам", "мне", "нужно", "надо", "купить", "some", "the", "a", "an"].contains(first.lowercased()), rest.count > 1 { rest.removeFirst() }
        var count: Double?, unit: String?
        func number(_ word: String) -> Double? { Double(word.replacingOccurrences(of: ",", with: ".")) ?? NikaNumbers.words[fold(word)] }
        if let first = rest.first, let value = number(first), value > 0, rest.count > 1 { count = value; rest.removeFirst() }
        if let first = rest.first, let known = units[fold(first)], rest.count > 1 { unit = known; rest.removeFirst(); if count == nil { count = 1 } }
        if ["of", "de"].contains(rest.first?.lowercased() ?? ""), rest.count > 1 { rest.removeFirst() }
        // «Клей, два мешка», «клея 2 мешка», «плитки 12 квадратов».
        if count == nil, let i = rest.dropFirst().firstIndex(where: { number($0) != nil }) {
            count = number(rest[i])
            let next = i + 1
            if next < rest.endIndex, let known = units[fold(rest[next])] { unit = known }
            // «Плитку 60 на 60», «саморезы 35 мм» — размер, а не количество.
            if unit == nil, rest.endIndex - i > 1 { count = nil } else { rest = rest[..<i] }
        }
        guard !rest.isEmpty else { return nil }
        let form: Form = unit != nil ? .of : (count.map { $0 == 1 ? .object : $0 < 5 ? .few : .many } ?? .object)
        let name = nominative(Array(rest), form)
        return NikaPurchase(name: name.prefix(1).uppercased() + name.dropFirst(), count: count, unit: unit)
    }

    private static func fold(_ word: String) -> String { word.lowercased().replacingOccurrences(of: "ё", with: "е") }

    /// Единица в любом падеже → как в списке покупок.
    private static let units: [String: String] = {
        let forms: [(String, String)] = [
            ("мешок", "мешок мешка мешков мешочек мешочка bag bags saco sacos bolsa bolsas"), ("рулон", "рулон рулона рулонов roll rolls rollo rollos"),
            ("лист", "лист листа листов sheet sheets hoja hojas plancha planchas"), ("банка", "банку банка банки банок can cans lata latas bote botes"),
            ("ведро", "ведро ведра ведер bucket buckets cubo cubos"), ("уп", "упаковку упаковка упаковки упаковок пачку пачка пачки пачек коробку коробка коробки коробок pack packs box boxes caja cajas paquete paquetes"),
            ("компл", "комплект комплекта комплектов набор набора наборов set sets juego juegos"), ("пара", "пару пара пары pair pairs par pares"),
            ("шт", "штуку штука штуки штук шт piece pieces pcs pieza piezas unidad unidades"), ("кг", "кг килограмм килограмма килограммов кило kg kilo kilos kilogram kilograms"),
            ("л", "л литр литра литров liter liters litre litres litro litros"), ("м²", "м2 м² квадрат квадрата квадратов sqm m2 m²"), ("м³", "м3 м³ куб куба кубов кубометр кубометра кубометров m3 m³"),
            ("м", "м метр метра метров m meter meters metre metres metro metros"), ("т", "тонну тонна тонны тонн ton tons tonne tonnes tonelada toneladas"),
        ]
        return Dictionary(forms.flatMap { unit, words in words.split(separator: " ").map { (String($0), unit) } }, uniquingKeysWith: { a, _ in a })
    }()

    // MARK: Именительный падеж

    /// В какой форме стоит название: «белую краску» (что), «мешок клея» (чего), «две розетки», «пять розеток».
    private enum Form { case object, of, few, many }
    /// Где правило ошибается: беглые гласные и средний род.
    private static let known: [String: String] = [
        "песка": "песок", "щебня": "щебень", "обоев": "обои", "досок": "доски", "реек": "рейки", "петель": "петли", "дверей": "двери", "ручек": "ручки", "покрытия": "покрытие", "масла": "масло", "стекла": "стекло",
        "дерева": "дерево", "кистей": "кисти", "ламп": "лампы", "труб": "трубы", "плит": "плиты", "ступеней": "ступени", "панелей": "панели", "гвоздей": "гвозди", "окон": "окна", "замка": "замок", "уголка": "уголок",
        "порожка": "порожек", "крючка": "крючок", "сифона": "сифон", "крана": "кран",
    ]

    private static func nominative(_ words: [String], _ form: Form) -> String {
        guard words.allSatisfy({ $0.unicodeScalars.contains { $0.value > 0x3FF && $0.value < 0x530 } || !$0.contains(where: \.isLetter) }) || words.first.map({ !$0.allSatisfy(\.isASCII) }) == true else {
            return words.joined(separator: " ")
        }
        var out = words
        // Прилагательные перед существительным меняются вместе с ним, хвост («для плитки», «белого цвета») — нет.
        for i in out.indices {
            let word = out[i], low = fold(word)
            let adjective: [(String, String)] = form == .object ? [("ую", "ая"), ("юю", "яя")] : [("ого", "ый"), ("его", "ий"), ("ой", "ая"), ("ей", "яя"), ("ых", "ые"), ("их", "ие")]
            if i + 1 < out.count, let hit = adjective.first(where: { low.hasSuffix($0.0) }), low.count > hit.0.count + 2, known[low] == nil {
                out[i] = String(word.dropLast(hit.0.count)) + hit.1
                continue
            }
            out[i] = noun(word, low, form)
            break
        }
        return out.joined(separator: " ")
    }

    private static func noun(_ word: String, _ low: String, _ form: Form) -> String {
        if form != .object, let hit = known[low] { return hit }
        func cut(_ n: Int, _ tail: String) -> String { String(word.dropLast(n)) + tail }
        func ends(_ tails: String...) -> Bool { tails.contains { low.hasSuffix($0) } }
        let hard: (Character) -> Bool = { "кгхжчшщ".contains($0) }
        switch form {
        case .object:
            // «Розетку» — «розетка», «клей», «обои» — как есть.
            return ends("у") && low.count > 3 ? cut(1, "а") : ends("ю") && low.count > 3 ? cut(1, "я") : word
        case .of where ends("ов", "ев", "ок", "ек"), .many:
            if ends("ов") { return cut(2, low.dropLast(2).last.map(hard) == true ? "и" : "ы") }
            if ends("ев") { return cut(2, "и") }
            if ends("ей") { return cut(2, "и") }
            if ends("ок") { return cut(2, "ки") }
            if ends("ек") { return cut(2, "ки") }
            return word
        case .of:
            if ends("ки", "ги", "хи") { return cut(1, "а") }
            if ends("ы") { return cut(1, "а") }
            if ends("и") { return cut(1, "ь") }
            if ends("а") { return cut(1, "") }
            if ends("я") { return cut(1, low.dropLast().last.map { "аеиоуыэюя".contains($0) } == true ? "й" : "ь") }
            return word
        case .few:
            // «Два валика» — «валик»; «две розетки» — уже множественное.
            return ends("а") ? cut(1, "") : ends("я") ? cut(1, "ь") : word
        }
    }

    /// «两袋胶» — два мешка клея.
    private static func chinese(_ text: String) -> NikaPurchase? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let names: [Character: String] = ["袋": "мешок", "卷": "рулон", "张": "лист", "桶": "ведро", "罐": "банка", "箱": "уп", "盒": "уп", "包": "уп", "套": "компл", "对": "пара", "个": "шт", "块": "шт", "根": "шт", "斤": "кг", "米": "м", "吨": "т"]
        let head = clean.prefix { $0.isNumber || "一二两三四五六七八九十半.".contains($0) }
        guard !head.isEmpty, head.count < clean.count else { return clean.isEmpty ? nil : NikaPurchase(name: clean) }
        let digits: [Character: Double] = ["一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9, "十": 10, "半": 0.5]
        let count = Double(head) ?? (head.count == 1 ? digits[head.first!] : nil)
        var rest = clean.dropFirst(head.count), unit: String?
        if rest.hasPrefix("平方米") { unit = "м²"; rest = rest.dropFirst(3) } else if rest.hasPrefix("公斤") { unit = "кг"; rest = rest.dropFirst(2) }
        else if let first = rest.first, let known = names[first], rest.count > 1 { unit = known; rest = rest.dropFirst() }
        return rest.isEmpty ? nil : NikaPurchase(name: String(rest), count: count, unit: unit)
    }
}

// MARK: - Слова ответа

extension NikaDeed {
    /// «Завтра», «сегодня, 18:30», «25 декабря, 9:00». `date` — день и месяц на языке приложения.
    static func when(_ when: NikaWhen, now: Date, calendar: Calendar, tr: (String) -> String, date: (Date) -> String) -> String {
        let today = calendar.startOfDay(for: now), tomorrow = calendar.date(byAdding: .day, value: 1, to: today)
        let day = when.day == today ? tr("сегодня") : when.day == tomorrow ? tr("завтра") : date(when.day)
        guard let minutes = when.minutes else { return day }
        return String(format: tr("%@ в %@"), day, String(format: "%d:%02d", minutes / 60, minutes % 60))
    }
}
