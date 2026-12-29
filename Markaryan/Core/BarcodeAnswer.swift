import Foundation

// MARK: - «Ваше или не ваше»: ответ сканера
//
// Навели на товар — сразу ясно: из списка он или нет, сколько ещё взять, хорошая ли здесь цена и подойдёт ли он вообще. Что
// написано на упаковке и ценнике, камера читает сама. Только Foundation: проверяется Tests/Shopping.

struct BarcodeAnswer: Equatable {
    enum Kind: Equatable {
        /// Из списка: в корзине.
        case yours
        /// Из списка, но уже куплен.
        case bought
        /// Не из списка.
        case notYours
        /// Не подойдёт: почему и что искать.
        case wrong(reason: String, look: String)
    }

    /// Цена здесь против известной: на сколько выше (минус — ниже) и где та.
    struct Price: Equatable {
        var here: Double?
        var best: Double
        var shop: String
        var difference: Double? { here.map { $0 - best } }
    }

    var kind: Kind
    /// Русский ключ названия позиции или товара.
    var name: String
    var item: UUID?
    var need: String = ""
    var price: Price?

    /// Лучшая известная цена позиции за её упаковку: из найденных и вписанных, иначе — по смете.
    static func known(_ item: ShoppingItem, _ list: ShoppingList) -> Price? {
        let size = item.package?.size ?? 1
        let best = list.shops.prices.filter { $0.item == item.key && !$0.analog }.min { $0.perUnit < $1.perUnit }
        if let best { return Price(here: nil, best: best.perUnit * size, shop: best.shop.title) }
        return item.plannedPrice.map { Price(here: nil, best: $0, shop: "") }
    }

    /// Ответ о позиции списка; `texts` — надписи на товаре, `tag` — цена с ценника.
    static func about(_ item: ShoppingItem, _ list: ShoppingList, texts: [String] = [], tag: Double? = nil, already: Bool = false) -> BarcodeAnswer {
        var price = known(item, list)
        price?.here = tag
        let wet = list.isWet(item)
        if case .no(let reason, let look) = MaterialFit.check(texts.joined(separator: " "), for: item.name, wet: wet), !texts.isEmpty {
            return BarcodeAnswer(kind: .wrong(reason: reason, look: look), name: item.name, item: item.id, price: price)
        }
        let need = item.remainingCount(reserve: list.reserve)
        return BarcodeAnswer(kind: already ? .bought : .yours, name: item.name, item: item.id, need: need > 0 ? item.countText(need) : "", price: price)
    }

    /// Товар не из списка (`name` — из памяти кодов или с упаковки): может, взяли не то вместо нужного.
    static func stranger(_ name: String, _ list: ShoppingList) -> BarcodeAnswer {
        for item in list.items where item.status == .needed {
            if case .no(let reason, let look) = MaterialFit.check(name, for: item.name, wet: list.isWet(item)) {
                return BarcodeAnswer(kind: .wrong(reason: reason, look: look), name: item.name, item: item.id, price: known(item, list))
            }
        }
        return BarcodeAnswer(kind: .notYours, name: name)
    }

    /// Какая позиция ещё не купленного написана на упаковке; не ясно — nil.
    static func guess(_ texts: [String], _ list: ShoppingList) -> UUID? {
        let words = texts.filter { $0.contains(where: \.isLetter) }
        return list.matches(words + [words.joined(separator: " ")]).first?.id
    }

    /// Эта надпись — на товаре, который подойдёт: показать «вот этот».
    static func isRight(_ text: String, for item: ShoppingItem, wet: Bool) -> Bool { MaterialFit.check(text, for: item.name, wet: wet) == .fits }

    // MARK: Ценник

    /// Цена с ценника: «700 ₽», «1 249.90», «699,-», «489 руб». Чисел несколько — берём то, что с рублём; не ясно — nil.
    static func tag(_ texts: [String]) -> Double? {
        var sure = Set<Double>(), maybe = Set<Double>()
        for text in texts {
            let plain = text.lowercased().replacingOccurrences(of: "\u{00a0}", with: " ")
            // «за 1 м²», «25 кг», «-20 %»: это не цена.
            guard !plain.contains("%"), let value = number(plain), (5...500_000).contains(value) else { continue }
            if plain.contains("₽") || plain.contains("руб") || plain.contains("р.") || plain.contains(",-") || plain.contains(".-") {
                sure.insert(value)
            } else if !plain.contains(where: \.isLetter), plain.contains(".") || plain.contains(",") {
                maybe.insert(value)
            }
        }
        // Старая цена и цена по карте рядом: честно ту, что ниже, не выбираем — берём большую, её заплатит любой.
        return sure.max() ?? (maybe.count == 1 ? maybe.first : nil)
    }

    private static func number(_ text: String) -> Double? {
        var digits = "", hasPoint = false
        for (i, c) in text.enumerated() {
            if c.isNumber { digits.append(c); if hasPoint, digits.split(separator: ".").last?.count == 2, digits.contains(".") { break }; continue }
            if digits.isEmpty { continue }
            let next = text.dropFirst(i + 1).first
            if c == " ", next?.isNumber == true, !hasPoint { continue }
            if c == "." || c == ",", next?.isNumber == true, !hasPoint { digits.append("."); hasPoint = true; continue }
            break
        }
        return Double(digits)
    }
}
