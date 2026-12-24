import SwiftUI
import UIKit

// MARK: - Страницы мест, у которых своего экрана ещё не было
// Каркас: каждая страница рабочая, собрана из готовых экранов и деталей. Раздел‑хозяин (PLACES.md) заменяет её своей —
// одной строкой в PlaceScreen; тогда страницу отсюда удалить.

// MARK: Объект

/// «Все комнаты» открытого объекта: сканы и планы списком. Хозяин — обмер.
struct AllRoomsPage: View {
    @EnvironmentObject private var store: AppStore

    var body: some View { MaketPlanLibraryView(workspaceID: store.activeProjectID ?? AppStore.looseWorkID) }
}

/// «Сколько купить» одной комнаты. Хозяин — комната.
struct RoomBuyingPage: View {
    let id: UUID
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open

    var body: some View {
        if let plan = store.floorPlans.first(where: { $0.id == id }) {
            RoomMaterialsView(plan: plan)
        } else {
            MaketEmptyState(clip: "blank", title: "Сначала нужна комната", button: "Добавить комнату", icon: "plus", page: true) { open(.addRoom) }
        }
    }
}

/// «Цена этого дизайна» одной комнаты; дизайна ещё нет — сначала он, а не пустая цена. Под заголовком — какая это комната:
/// комнат несколько, и касание меняет её на этой же странице. Хозяин — комната.
struct RoomPricePage: View {
    let id: UUID
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @State private var choosing = false

    var body: some View {
        let plan = store.floorPlans.first { $0.id == id }
        Group {
            if let plan, let design = plan.chosenProposal {
                MarketEstimateView(plan: plan, proposal: design)
            } else {
                MaketEmptyState(clip: "dphoto", title: "Сначала сделайте дизайн этой комнаты", text: "Цена считается по его материалам и мебели.",
                                button: "Сделать дизайн", icon: "wand.and.stars", page: true) { open(.room(id, .design)) }
            }
        }
        .environment(\.pageTitleTaken, true)
        .toolbarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .principal) { title(plan).frame(maxWidth: .infinity, alignment: .leading) } }
        .sheet(isPresented: $choosing) {
            RoomChoiceSheet(title: "Какая комната?", current: id, recent: true) { choice in
                choosing = false
                if case .room(let next) = choice, next != id { open(.priceRoom(next)) }
            }
        }
    }

    private func title(_ plan: FloorPlan?) -> some View {
        let many = store.floorPlans.count > 1
        return Button { choosing = true } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text("Цена этого дизайна").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                if let plan {
                    HStack(spacing: 4) {
                        Text(plan.name.tr).font(.subheadline)
                        if many { Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).accessibilityHidden(true) }
                    }
                    .foregroundStyle(Theme.muted)
                }
            }
            .lineLimit(1).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!many)
        .accessibilityHint(Text(many ? "Выбрать другую комнату" : ""))
    }
}

// MARK: Дизайн

/// «Окна и двери» всего объекта. Хозяин — обмер.
struct OpeningsPage: View {
    @EnvironmentObject private var store: AppStore
    var body: some View { OpeningsListView(plans: store.floorPlans, embedded: true) }
}

// MARK: Деньги

/// Сохранённый расчёт по номеру. Хозяин — смета.
struct SavedCalculationPage: View {
    let id: UUID
    @Environment(\.openPlace) private var open
    @EnvironmentObject private var store: AppStore

    var body: some View {
        if let item = store.calculations.first(where: { $0.id == id }) {
            SavedCalculationView(item: item)
        } else {
            MaketEmptyState(symbol: "trash", title: "Расчёт удалён", button: "Мои расчёты", page: true) { open(.myCalculations) }
        }
    }
}
