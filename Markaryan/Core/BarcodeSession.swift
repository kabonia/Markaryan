import Foundation

// MARK: - Сканер штрихкода без закрытия после каждого товара
//
// Раньше после каждого кода камера закрывалась, а незнакомый код спрашивал «Что это за товар?» отдельным окном:
// пятнадцать товаров — пятнадцать открытий. Здесь ход одного захода: камера работает, внизу — «В корзине: клей
// плиточный», незнакомый код связывают тут же, предлагая товары из списка.
// Только Foundation: проверяется тестами (Tests/Works). Сам список и память кодов — ShoppingList.swift.

struct BarcodeSession: Equatable {
    /// Товар списка для подсказок.
    struct Item: Equatable, Identifiable {
        var id: UUID
        var name: String
        /// Код у товара уже есть — такой предлагаем после остальных.
        var hasCode: Bool = false
    }

    /// Незнакомый код, про который сейчас спрашиваем; камера при этом не закрывается, новые коды ждут ответа.
    private(set) var asking: String?
    /// Что отметили за этот заход, последнее первым.
    private(set) var marked: [String] = []
    /// Когда какой код видели последний раз. Не один последний: на упаковке бывает два кода, и камера видит их по очереди.
    private var seen: [String: Date] = [:]
    private var last = ""

    /// Камера видит один код много раз в секунду: тот же товар ещё раз — только через столько секунд.
    static let pause: TimeInterval = 3

    init() {}

    /// Код, который надо обработать; nil — тот же, что только что, или ждём ответа про незнакомый.
    mutating func accept(_ code: String, now: Date = Date()) -> String? {
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty, asking == nil else { return nil }
        let before = seen[code]
        // Пока код в кадре, отсчёт идёт заново: иначе товар на полке отметился бы дважды.
        seen = seen.filter { now.timeIntervalSince($0.value) < Self.pause }
        seen[code] = now
        if let before, now.timeIntervalSince(before) < Self.pause { return nil }
        last = code
        return code
    }

    /// Товар отмечен — строка внизу камеры.
    mutating func mark(_ name: String, now: Date = Date()) {
        marked.insert(name, at: 0)
        asking = nil
        seen[last] = now
    }

    /// Код незнаком — спросить, не закрывая камеру.
    mutating func ask(_ code: String) { asking = code }

    /// «Пропустить»: ждём следующий код.
    mutating func skip(now: Date = Date()) {
        asking = nil
        seen[last] = now
    }

    /// Что внизу камеры (уже переведено). Первый раз — как это работает.
    var line: String {
        if asking != nil { return "Что это? Выберите из списка — в следующий раз отмечу сам.".tr }
        guard let name = marked.first else { return "Наведите на штрихкод. Первый раз покажите товар — дальше отметится сам.".tr }
        return String(format: "В корзине: %@".tr, name)
    }

    /// Товары для незнакомого кода: без кода — первыми, порядок списка сохраняется; `query` — что вписали в поиск.
    static func suggestions(_ items: [Item], query: String = "") -> [Item] {
        func plain(_ s: String) -> String { s.lowercased().replacingOccurrences(of: "ё", with: "е") }
        let words = plain(query).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        let found = items.filter { item in words.allSatisfy { plain(item.name).contains($0) } }
        return found.filter { !$0.hasCode } + found.filter(\.hasCode)
    }
}
