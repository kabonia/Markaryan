import SwiftUI

// MARK: - Пример «Дом в соснах»: где человек в нём находится
// Пример — не объект: он не лежит среди своих, ничего своего не меняет и кредиты не тратит.

@MainActor final class ExampleHouse: ObservableObject {
    static let shared = ExampleHouse()

    /// Открыт пример: на экранах — «Дом в соснах», а не своё.
    @Published private(set) var isOn = false

    /// Функция на примере: её настоящий экран с готовыми данными или страница готового результата.
    func open(_ card: LiveCard) {
        AppNavigator.shared.open(.exampleResult(card.id))
    }

    /// «Сделать у себя»: выйти из примера и открыть функцию.
    func own(_ place: AppPlace) {
        leave()
        AppNavigator.shared.open(place == .scanRoom ? AppPlace(FirstRun.advised(.this)) : place)
    }

    func leave() {
        isOn = false
    }
}
