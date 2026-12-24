import Foundation

// MARK: - «Одна поездка»: сколько весит список покупок и увезёт ли машина
// Вес — по количеству и плотности материала. Чего не знаем — так и говорим, а не приписываем ноль молча.

/// Чем везём и сколько она поднимет (без водителя).
enum TripCar: String, CaseIterable, Identifiable, Sendable {
    case sedan, minivan, van

    var id: String { rawValue }

    /// Ключ каталога строк.
    var title: String {
        switch self {
        case .sedan: return "Легковая"
        case .minivan: return "Минивэн"
        case .van: return "Газель"
        }
    }

    /// Сколько увезёт груза, кг.
    var limit: Double {
        switch self {
        case .sedan: return 350
        case .minivan: return 700
        case .van: return 1_500
        }
    }

    /// Самое длинное, что входит в салон, м.
    var length: Double {
        switch self {
        case .sedan: return 2
        case .minivan: return 2.5
        case .van: return 3
        }
    }
}

struct TripCargo: Identifiable, Equatable, Sendable {
    let id: UUID
    let name: String
    /// «9 коробок по 1,44 м²».
    let count: String
    /// nil — веса не знаем.
    let weight: Double?
    /// Самая длинная сторона, м; nil — обычная вещь.
    let length: Double?
}

struct CarTrip: Equatable, Sendable {
    let cargo: [TripCargo]
    let car: TripCar

    var weight: Double { cargo.reduce(0) { $0 + ($1.weight ?? 0) } }
    /// Сколько вещей без веса: итог тогда «от».
    var unknown: Int { cargo.filter { $0.weight == nil }.count }
    var share: Double { car.limit > 0 ? weight / car.limit : 0 }
    var fits: Bool { weight <= car.limit }
    /// Сколько раз ехать.
    var trips: Int { weight <= 0 ? 0 : max(1, Int((weight / car.limit - 1e-9).rounded(.up))) }
    /// Не войдёт по длине.
    var tooLong: [TripCargo] { cargo.filter { ($0.length ?? 0) > car.length } }

    /// Из списка: то, что ещё не куплено.
    static func cargo(_ items: [ShoppingItem], reserve: Double) -> [TripCargo] {
        items.compactMap { item in
            let count = item.remainingCount(reserve: reserve)
            guard count > 1e-9 else { return nil }
            return TripCargo(id: item.id, name: item.name, count: item.countText(count), weight: weight(item, count: count), length: length(item.name))
        }
    }

    /// Вес покупки, кг. `count` — в единицах покупки: мешках, коробках, штуках.
    static func weight(_ item: ShoppingItem, count: Double) -> Double? {
        let amount: Double
        if let package = item.package { amount = count * package.size } else if let packs = item.fixedPacks, packs > 0 {
            amount = item.quantity * count / Double(packs)
        } else { amount = count }
        let unit = item.package?.unit ?? item.unit
        if let per = perUnit(item.name, unit: unit) { return amount * per }
        // «Клей для плитки, 25 кг», штук 3 — вес написан в названии.
        return written(item.name).map { $0 * count }
    }

    /// «… 25 кг» в названии товара.
    static func written(_ name: String) -> Double? {
        guard let range = name.range(of: #"\d+([.,]\d+)?\s?кг(?![а-я/])"#, options: .regularExpression) else { return nil }
        return Double(name[range].prefix { !$0.isWhitespace && $0 != "к" }.replacingOccurrences(of: ",", with: "."))
    }

    /// Сколько весит одна единица, кг: кг — сама себя, литр — по виду, метр и квадратный метр — по материалу.
    static func perUnit(_ name: String, unit: String) -> Double? {
        let text = name.lowercased()
        func has(_ words: String...) -> Bool { words.contains { text.contains($0) } }
        switch unit {
        case "кг": return 1
        case "т": return 1_000
        case "л": return has("краск", "эмал") ? 1.4 : 1.1
        case "м²":
            if has("керамогранит") { return 21 }
            if has("плитк", "мозаик") { return 17 }
            if has("гипсокартон", "гкл", "гвл") { return 9.5 }
            if has("ламинат") { return 7.5 }
            if has("кварцвинил") { return 9 }
            if has("паркет", "инженерн") { return 9 }
            if has("фанер") { return 8 }
            if has("подложк", "плёнк", "пленк", "обои", "сетк") { return 0.2 }
            if has("утеплит", "минват", "минераловат") { return 2 }
            return nil
        case "м³":
            if has("газобетон", "пеноблок", "пенобетон") { return 550 }
            if has("бетон") { return 2_400 }
            if has("песок", "щеб") { return 1_500 }
            if has("брус", "доск", "пиломат") { return 550 }
            if has("утеплит", "минват") { return 45 }
            return nil
        case "м":
            if has("кабел", "провод") { return 0.15 }
            if has("плинтус", "молдинг", "карниз") { return 0.45 }
            if has("гофр", "лент") { return 0.05 }
            if has("профил", "маяк", "уголок") { return 0.5 }
            if has("труб") { return 0.3 }
            return nil
        case "рулон": return has("обои", "обоев") ? 1.5 : nil
        case "шт", "шт.":
            if has("кирпич") { return 3.5 }
            if has("гипсокартон", "гкл") { return 28 }
            if has("маяк") { return 0.9 }
            if has("профил") { return 1.5 }
            if has("газобетон", "пеноблок") { return 18 }
            if has("двер") { return 25 }
            if has("ванна") { return 40 }
            if has("унитаз") { return 28 }
            if has("раковин") { return 12 }
            if has("смесител") { return 2 }
            if has("розетк", "выключател", "рамк") { return 0.1 }
            if has("саморез", "дюбел", "крестик", "клипс", "свп") { return 0.005 }
            if has("валик", "кист", "шпател", "перчат", "ведр", "лента", "скотч") { return 0.3 }
            return nil
        default: return nil
        }
    }

    /// Длинномер, м: по названию.
    static func length(_ name: String) -> Double? {
        let text = name.lowercased()
        func has(_ words: String...) -> Bool { words.contains { text.contains($0) } }
        if has("гипсокартон", "гкл", "гвл") { return 2.5 }
        if has("плинтус", "молдинг") { return 2.5 }
        if has("профил", "маяк") { return 3 }
        if has("брус", "доска обрез", "пиломат") { return 6 }
        if has("дверь", "дверное") { return 2 }
        return nil
    }
}
