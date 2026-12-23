import SwiftUI

// MARK: - «Вся квартира» («Весь дом», «Всё помещение»)
// `id` — одна из квартир объекта, nil — все комнаты объекта сразу. Страница со спрятанной панелью вкладок: «Открыть
// комнату» кладёт комнату сверху. Пока для одной квартиры внутри прежний экран; содержимое раздел «Комната» заменяет
// здесь же, вызов не меняется.

struct ApartmentPage: View {
    let id: UUID?

    var body: some View {
        if let id { ApartmentView(apartmentID: id).hidesFloatingTabBar() } else { WholeObjectView() }
    }
}

/// Все комнаты объекта: макет 2D и 3D, комнаты полоской и следующий шаг.
private struct WholeObjectView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @State private var threeD = true
    @State private var selected: UUID?

    private var title: String {
        let area = store.floorPlans.reduce(0) { $0 + $1.area }
        let name = store.objectKind.wholeTitle.tr
        return area >= 0.5 ? name + " · " + Units.area(area, digits: 0) : name
    }

    var body: some View {
        let layout = MaketLayout(plans: store.floorPlans)
        VStack(spacing: 12) {
            topBar.padding(.horizontal, 16).padding(.top, 4)
            if layout.isEmpty {
                MaketEmptyState(clip: "apartment", title: "Комнат пока нет", text: "Добавьте первую — макет и план соберутся сами.",
                                button: "Добавить комнату", icon: "plus", page: true) { open(.addRoom) }
            } else {
                MaketSegments(selection: $threeD, items: [(false, "2D", nil), (true, "3D", "cube")])
                MaketModelView(layout: layout, rooms: MaketRoomInfo.all(plans: store.floorPlans, tasks: store.projectTasks), threeD: threeD,
                               selected: $selected, insets: EdgeInsets(top: 20, leading: 16, bottom: 20, trailing: 16))
                panel
            }
        }
        .background { MeshBackground().ignoresSafeArea() }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Вся квартира")
        // Комнату на макете коснулись — открываем её; выделение снимаем, чтобы «Назад» вернул к целому макету.
        .onChange(of: selected) { _, room in
            guard let room else { return }
            selected = nil
            open(.room(room))
        }
    }

    private var topBar: some View {
        MaketTopBar(title: title, subtitle: store.projectDisplayName, back: { dismiss() }) {
            Button { open(.allRooms) } label: { Label("Все комнаты", systemImage: "square.grid.2x2") }
            Button { open(.networks) } label: { Label("Электрика и трубы", systemImage: "bolt.horizontal") }
            Button { open(.drawings) } label: { Label("Чертежи", systemImage: "doc.text") }
            Button { open(.send) } label: { Label("Отправить", systemImage: "paperplane") }
            // Этажи, чертежи, переименовать и разделить — у каждой собранной квартиры.
            ForEach(store.apartments) { flat in
                Button { open(.apartment(flat.id)) } label: { Label(flat.name.tr, systemImage: "square.split.2x2") }
            }
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            rooms
            HStack(spacing: 10) {
                MaketButton(title: "Открыть в 3D", icon: "cube", primary: false, fill: true) { open(.studio) }
                MaketButton(title: "Прогулка", icon: "figure.walk", primary: false, fill: true) { open(.walk) }
            }
            next
        }
        .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 10)
        .maketSheet()
    }

    private var rooms: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(store.floorPlans.sorted { $0.createdAt < $1.createdAt }) { plan in
                    Button { open(.room(plan.id)) } label: {
                        Text(plan.name.tr + " · " + Units.area(plan.area, digits: 0))
                            .font(.subheadline.weight(.bold)).lineLimit(1)
                            .padding(.horizontal, 15).frame(minHeight: 44)
                            .maketChoice(false)
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.95))
                }
                Button { open(.addRoom) } label: {
                    Label("Комната", systemImage: "plus").font(.subheadline.weight(.bold))
                        .padding(.horizontal, 15).frame(minHeight: 44)
                        .maketChoice(false)
                }
                .buttonStyle(PressScaleStyle(scale: 0.95))
                .accessibilityLabel(Text("Добавить комнату"))
            }
        }
    }

    /// Следующий шаг: первая комната без дизайна, а когда дизайн есть везде — смета.
    @ViewBuilder private var next: some View {
        if let plan = store.floorPlans.first(where: { $0.proposals.isEmpty }) {
            PrimaryButton(title: String(format: "Дальше: дизайн для «%@»".tr, plan.name.tr), icon: "wand.and.stars") { open(.room(plan.id, .design)) }
        } else {
            PrimaryButton(title: "Посмотреть смету", icon: "doc.text") { open(.estimate) }
        }
    }
}
