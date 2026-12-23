import Foundation

// MARK: - Сметы, посчитанные без документов: дом, навес, ангар, забор, быстрый расчёт ремонта
// Они бесплатные, и сервер их не хранит — сохраняет приложение, рядом со сметами по документам: «Мои сметы», «Сравнить две
// сметы», «Отправить» и связь с объектом у них те же. Чистый Foundation (Tests/RepairQuote); запись — DocEstimateCenter.keep.

/// Вид такой сметы. Номер — «own-<вид>-<ответы и объект>»: номера сервера так не начинаются.
enum OwnEstimate: String, CaseIterable {
    case house, metal, repair

    static let prefix = "own-"
    /// Быстрый расчёт всех комнат объекта; иначе в ответе `rooms` — номера комнат.
    static let allRooms = "all"
    static func isOwn(_ id: String) -> Bool { id.hasPrefix(prefix) }

    /// Вид по номеру сметы; nil — смета по документам.
    init?(id: String) {
        guard Self.isOwn(id), let kind = Self.allCases.first(where: { id.hasPrefix(Self.prefix + $0.rawValue + "-") }) else { return nil }
        self = kind
    }

    /// Те же ответы анкеты для того же объекта — та же запись: повторный расчёт обновляет её, а не складывает копии.
    /// Другие стены или размеры — другая смета: их можно сравнить.
    func id(answers: String, object: UUID?) -> String {
        Self.prefix + rawValue + "-" + Self.digest((object?.uuidString ?? "") + "|" + answers)
    }

    /// Сама в открытый объект попадает смета «про него»: ремонт — в любой, дом, навес и забор — в дом. Иначе на плитке «Смета»
    /// у квартиры оказался бы чужой дом: такую — кнопкой «Сохранить в объект».
    func belongs(toHouse: Bool) -> Bool { self == .repair || toHouse }

    /// Ответы анкеты строкой; ключи по порядку — одинаковые ответы дают одинаковую строку и номер.
    static func answers<T: Encodable>(_ form: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(form)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// Анкета, по которой посчитана сохранённая смета: «Изменить размеры» открывает её с этими ответами.
    static func form<T: Decodable>(_ type: T.Type, from answers: String?) -> T? {
        answers.flatMap { try? JSONDecoder().decode(type, from: Data($0.utf8)) }
    }

    /// FNV‑1a, 64 бита: `hashValue` при каждом запуске другой, а номер должен быть постоянным.
    private static func digest(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        let hex = String(hash, radix: 16)
        return String(repeating: "0", count: 16 - hex.count) + hex
    }
}

/// Строка «Моих смет» (Documents/doc-estimates/index.json): смета по документам или своя (`OwnEstimate`).
struct SavedEstimate: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var city: String
    var total: Double
    var date: Date
    /// Ответы анкеты у смет без документов; у смет по документам и у сохранённых раньше — nil.
    var answers: String? = nil
    /// Номер обмера «Дом снаружи», по размерам которого посчитано: на странице дома — эта сумма. nil — размеры вписали руками.
    var house: String? = nil

    var own: OwnEstimate? { OwnEstimate(id: id) }

    /// Посчитано не всё жильё, а часть: одна комната (по обмеру или по площади) или постройка на участке — навес, забор.
    var isPart: Bool {
        switch own {
        case .metal: return true
        case .house, nil: return false
        case .repair:
            guard let asked = OwnEstimate.form([String: String].self, from: answers) else { return false }
            if let rooms = asked["rooms"] { return rooms != OwnEstimate.allRooms }
            return asked["place"].map { $0 != "flat" } ?? false
        }
    }

    /// Список с диска: одна испорченная строка не прячет остальные сметы.
    static func list(from data: Data) -> [SavedEstimate] {
        struct Row: Decodable {
            let value: SavedEstimate?
            init(from decoder: Decoder) throws { value = try? SavedEstimate(from: decoder) }
        }
        return ((try? JSONDecoder().decode([Row].self, from: data)) ?? []).compactMap(\.value)
    }

    /// Последняя смета по этому обмеру дома; ещё не считали — nil.
    static func last(ofHouse scan: String, in list: [SavedEstimate]) -> SavedEstimate? {
        list.filter { $0.house == scan && $0.total > 0 }.max { $0.date < $1.date }
    }

    /// Новая — первой; та же смета второй раз не добавляется.
    static func adding(_ item: SavedEstimate, to list: [SavedEstimate]) -> [SavedEstimate] {
        [item] + list.filter { $0.id != item.id }
    }
}

// MARK: - Куда ведёт «Смета»

/// Плитка и кнопки «Смета» по всему приложению: сразу сумма, а не пустой список. Последняя смета объекта → комнаты объекта
/// (бесплатный расчёт) → «Что считаем?».
enum SmetaEntry: Equatable {
    /// Сохранённая в объект смета: открыть её; сумма — на плитке.
    case saved(id: String, total: Double)
    /// Сметы ещё нет, комнаты есть: открыть «Моя квартира» — сумма считается сама.
    case rooms
    /// Нет ни сметы, ни комнат: открыть «Сколько стоит ремонт».
    case ask

    /// Что лежит в объекте (`ObjectLinks`, вид «Сметы»).
    struct Link: Equatable {
        var id: String
        var object: UUID
        var addedAt: Date
    }

    /// `object` nil — работа без объекта: в счёт идут сметы, которые никуда не положили. Позже посчитали или положили в объект —
    /// та и последняя; пустые (сумма ноль) не в счёт. Смета одной комнаты — не смета квартиры, а смета забора — не смета дома: пока
    /// есть комнаты, вместо неё показываем сумму по всем.
    static func pick(_ estimates: [SavedEstimate], links: [Link], object: UUID?, hasRooms: Bool) -> SmetaEntry {
        let places = Dictionary(links.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let mine = estimates.compactMap { item -> (item: SavedEstimate, date: Date)? in
            guard item.total.isFinite, item.total > 0, places[item.id]?.object == object, !(hasRooms && item.isPart) else { return nil }
            return (item, max(item.date, places[item.id]?.addedAt ?? item.date))
        }
        let whole = mine.filter { !$0.item.isPart }
        if let last = (whole.isEmpty ? mine : whole).max(by: { $0.date < $1.date })?.item { return .saved(id: last.id, total: last.total) }
        return hasRooms ? .rooms : .ask
    }
}
