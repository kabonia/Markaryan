import SwiftUI

// MARK: - «Макет · Ника и поиск»: «Что умеет приложение» по задачам и инструменты (калькулятор плитки по обмеру).
// Логика Ники и поиск — в своём модуле; здесь только экран возможностей и инструменты.

/// «Примерка на стене» с экрана возможностей: выбрать комнату и стену, затем материалы.
struct MaketMaterialEntry: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    /// Вкладкой «На моей стене» внутри «Примерить отделку»: своей шапки нет.
    var embedded = false
    /// Только эта комната; nil — все комнаты объекта.
    var room: UUID? = nil
    @State private var choice: MaketWallChoice?

    var body: some View {
        let plans = store.floorPlans.filter { room == nil || $0.id == room }.sorted { $0.createdAt < $1.createdAt }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if embedded {
                    if !plans.isEmpty { Text("Выберите стену — покажем на ней плитку, обои или краску.").captionStyle() }
                } else {
                    MaketTopBar(title: "Примерка на стене".tr, subtitle: "выберите стену".tr, back: { dismiss() }) {
                        Button { dismiss() } label: { Label("Закрыть", systemImage: "xmark") }
                    }
                }
                if plans.isEmpty {
                    MaketEmptyState(clip: "scan", title: "Сначала нужна комната", text: "Снимите её камерой, введите размеры или возьмите план по фото.",
                                    button: "Добавить комнату", icon: "plus") { open(.addRoom) }
                }
                ForEach(plans) { plan in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(plan.name.tr).font(.headline.weight(.bold)).foregroundStyle(Theme.ink)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Array(MaketWalls.sides(plan).enumerated()), id: \.offset) { index, side in
                                    Button { choice = MaketWallChoice(planID: plan.id, wall: index) } label: {
                                        Text(MaketWalls.title(index) + " · " + Units.length(side.length))
                                            .font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                                            .padding(.horizontal, 15).frame(minHeight: 48).maketChoice(false)
                                    }
                                    .buttonStyle(PressScaleStyle(scale: 0.96))
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 30)
        }
        .screenBackground()
        .toolbar(embedded ? .automatic : .hidden, for: .navigationBar)
        .hidesFloatingTabBar(!embedded)
        .navigationTitle("Примерить отделку")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $choice) { item in PlaceStep { WallMaterialView(planID: item.planID, wall: item.wall) } }
    }
}

struct MaketWallChoice: Hashable, Identifiable {
    let planID: UUID
    let wall: Int
    var id: String { planID.uuidString + "-\(wall)" }
}
