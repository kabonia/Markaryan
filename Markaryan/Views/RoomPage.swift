import SwiftUI

// MARK: - Страница комнаты: единственный вход
// Откуда бы ни пришли — из «Дома», поиска, скана, ссылки — открывается она: `.room(id)` или сразу на вкладке `.room(id, .estimate)`.
// Вкладка живёт в месте (PlaceScreen), а не здесь: «комната, сразу смета» работает и на уже открытой комнате.
// Пока внутри прежний экран комнаты; содержимое раздел «Комната» заменяет здесь же, вызов не меняется.

struct RoomPage: View {
    let planID: UUID
    let tab: RoomTab
    /// Человек сменил вкладку.
    let onTab: (RoomTab) -> Void
    /// Варианты дизайна, рендеры, детали — всё, что ещё не переехало на вкладки.
    @State private var everything = false

    var body: some View {
        RoomScreenView(planID: planID, shown: tab, onTab: onTab, openAll: { everything = true })
            .navigationDestination(isPresented: $everything) { FloorPlanDetailView(planID: planID) }
    }
}

extension RoomTab {
    /// Русский ключ.
    var title: String {
        switch self {
        case .dims: return "Размеры"
        case .design: return "Дизайн"
        case .estimate: return "Смета"
        case .works: return "Работы"
        case .photos: return "Фото"
        }
    }

    var symbol: String {
        switch self {
        case .dims: return "arrow.left.and.right"
        case .design: return "sofa"
        case .estimate: return "banknote"
        case .works: return "checklist"
        case .photos: return "photo.on.rectangle"
        }
    }
}
