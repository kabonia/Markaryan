import Foundation

// MARK: - Поход в магазин: что показать на экране блокировки и что взять следующим
// Порядок — как идут по магазину: по отделам. Только Foundation: проверяется Tests/Shopping.

struct ShoppingTrip: Equatable {
    /// Что взять сейчас; nil — всё взяли.
    let current: ShoppingItem?
    let next: ShoppingItem?
    let taken: Int
    let total: Int
    /// Сколько выйдет в корзине.
    let cart: Double

    /// `stages` — за чем пришли: всё это взяли — поход окончен, а не начались покупки следующих работ. `skipped` — отложенные кнопкой
    /// «Дальше»: они в конце, а не пропадают. `shop` — уже в этом магазине: сначала то, что решили купить здесь.
    static func make(_ list: ShoppingList, week: ShoppingWeek?, stages: Set<ShoppingStage>? = nil, skipped: [UUID] = [], shop: String? = nil) -> ShoppingTrip {
        let soon = stages ?? list.nowStages(week), sections = ShoppingStoreSection.allCases
        let cart = list.items.filter { $0.status == .inCart }
        func rank(_ item: ShoppingItem) -> (Int, Int, Int) {
            let here = shop != nil && item.storeName.map { ShoppingClassifier.normalized($0).contains(ShoppingClassifier.normalized(shop ?? "")) } == true
            return (skipped.firstIndex(of: item.id).map { $0 + 1 } ?? 0, here ? 0 : 1, sections.firstIndex(of: item.section) ?? sections.count)
        }
        let open = list.items.filter { $0.status == .needed && soon.contains($0.stage) }.enumerated().sorted { a, b in
            let x = rank(a.element), y = rank(b.element)
            return x != y ? x < y : a.offset < b.offset
        }.map(\.element)
        return ShoppingTrip(current: open.first, next: open.dropFirst().first, taken: cart.count, total: cart.count + open.count, cart: list.myCartSum)
    }
}
