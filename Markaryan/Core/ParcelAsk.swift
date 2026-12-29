import Foundation

// MARK: - Вопрос вслух: «куда поставить теплицу?»
//
// Помощник открывает «Участок», а о какой постройке спросили, экран забирает отсюда — один раз и только свежее. Вид постройки — словом
// `SiteBuilding.Kind.rawValue`: разбор речи о самих постройках не знает. Чистый Foundation (Tests/Assistant).

enum ParcelAsk {
    static var pending: (kind: String, at: Date)? { didSet { if pending != nil { NotificationCenter.default.post(name: asked, object: nil) } } }
    static let asked = Notification.Name("ParcelAsk.asked")

    static func take(maxAge: TimeInterval = 60, now: Date = Date()) -> String? {
        defer { pending = nil }
        guard let pending, now.timeIntervalSince(pending.at) < maxAge else { return nil }
        return pending.kind
    }

    /// Слова с пробелами — целиком: «навес», а не «навесной шкаф», «дом», а не «в доме».
    private static let names: [(kind: String, stems: [String])] = [
        ("greenhouse", ["теплиц", "парник", "грядк", " огород ", "greenhouse", "garden bed", "invernadero", "温室"]),
        ("bathhouse", [" баню ", " баня ", " бани ", " сауну ", " сауна ", "sauna", "bathhouse", "桑拿"]),
        ("septic", ["септик", "выгребн", "septic", "séptic", "化粪池"]),
        ("well", ["колодец", "колодц", "скважин", " a well ", " the well ", " pozo ", "水井"]),
        ("garage", [" гараж", "garage", "garaje", "车库"]),
        ("carport", [" навес ", "carport", "парковк", "стоянк", "parking", "cochera", "停车"]),
        ("gazebo", ["беседк", "мангал", "gazebo", "pergola", "凉亭"]),
        ("pool", ["бассейн", " pool ", "piscina", "泳池"]),
        ("playground", ["детскую площадк", "детская площадк", "качел", "playground", "columpio", "游乐"]),
        ("toilet", ["уличный туалет", "туалет на участк", "туалет на улиц", "туалет на дач", "outhouse"]),
        ("compost", ["компост", "compost"]),
        ("animals", ["курятник", "птичник", "хлев", "chicken coop", "gallinero"]),
        ("outbuilding", ["сарай", "хозблок", " shed ", "cobertizo"]),
        ("tree", [" дерево ", " деревья ", "яблон", " tree "]),
        ("house", [" дом ", " the house ", " a house ", " la casa ", " una casa ", "房子"])
    ]

    /// «Куда лучше поставить баню?», «где разместить септик», «where should I put the greenhouse» — вопрос о месте; «поставь диван» и
    /// «где купить теплицу» — нет.
    static func kind(in phrase: String) -> String? {
        let marks = CharacterSet.punctuationCharacters.union(.symbols)
        let text = " " + phrase.lowercased().replacingOccurrences(of: "ё", with: "е").components(separatedBy: marks).joined(separator: " ") + " "
        func has(_ list: [String]) -> Bool { list.contains { text.contains($0) } }
        let asks = has([" куда ", " где ", " where ", " dónde ", " donde ", "哪里", "哪儿", "在哪", "放哪"])
        let puts = has(["постав", "размест", "расположит", "построит", "выкоп", "вкопат", "посадит", "лучше", " put ", " place ", " build ", " best ", "poner", "colocar", "construir", "放", "建"])
        guard asks, puts, !has([" купит", " заказат", "дешев", " buy ", "comprar", "买"]) else { return nil }
        // «Куда поставить септик у дома» — септик, а не дом: дом — последним.
        return names.first { has($0.stems) }?.kind
    }
}
