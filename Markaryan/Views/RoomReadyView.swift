import SwiftUI

// MARK: - Комната снята: что дальше
// Сразу после съёмки — макет поднимается, под ним четыре живые картинки: увидеть ремонт, узнать цену, открыть в 3D, позвать мастера.
// Одно касание вместо поиска по приложению. Кто закрыл — попадает в саму комнату, как раньше.

struct RoomReadyView: View {
    /// Что сняли: комната или вся квартира.
    let rooms: [UUID]
    /// nil — просто открыть комнату.
    let choose: (AppPlace?) -> Void

    @EnvironmentObject private var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var rise = 0.0
    @State private var selected: UUID?
    /// Второе касание, пока экран закрывается, второе место не откроет.
    @State private var gone = false

    private var plans: [FloorPlan] { rooms.compactMap { id in store.floorPlans.first { $0.id == id } } }

    var body: some View {
        let plans = self.plans, area = plans.reduce(0) { $0 + $1.area }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    CircleGlassButton("xmark", label: "Закрыть") { pick(nil) }
                    Spacer()
                }
                Label {
                    Text(verbatim: String(format: (plans.count > 1 ? "Квартира готова: %@" : "Комната готова: %@").tr, Units.area(area, digits: 1)))
                } icon: { Image(systemName: "checkmark.circle.fill") }
                    .font(.headline.weight(.semibold)).foregroundStyle(Theme.success)
                MaketModelView(layout: MaketLayout.cached(plans, level: nil), selected: $selected, showChips: false, interactive: false,
                               insets: EdgeInsets(top: 6, leading: 8, bottom: 10, trailing: 8), rise: rise)
                    .frame(height: 220)
                    .accessibilityHidden(true)
                Text("Что делаем дальше?").windowTitleStyle()
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                    ForEach(cards(plans)) { card in tile(card) }
                }
                Button { pick(nil) } label: {
                    MaketButtonFace(title: plans.count > 1 ? "Открыть квартиру" : "Открыть комнату", icon: nil, kind: .second)
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 20)
            .readableWidth(620)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .screenBackground()
        .onAppear {
            guard rise == 0 else { return }
            if still { rise = 1 } else { withAnimation(.easeOut(duration: 1.1).delay(0.15)) { rise = 1 } }
        }
    }

    private struct Card: Identifiable {
        let title: String
        let clip: String
        let place: AppPlace
        var id: String { title }
    }

    private func cards(_ plans: [FloorPlan]) -> [Card] {
        guard let room = plans.first?.id else { return [] }
        let one = plans.count == 1
        return [
            Card(title: "Увидеть ремонт", clip: "home-living", place: .room(room, .design)),
            Card(title: "Сколько стоит", clip: "home-smeta", place: one ? .room(room, .estimate) : .estimate),
            Card(title: "Открыть в 3D", clip: "clip-studio", place: .studioRoom(room)),
            Card(title: "Позвать мастера", clip: "home-crew", place: .findMaster),
        ]
    }

    private func tile(_ card: Card) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return Button { Haptics.tap(); pick(card.place) } label: {
            Color.clear.frame(height: 128)
                .overlay { MaketClipPicture(clip: card.clip) }
                .overlay { LinearGradient(colors: [Color.black.opacity(0), Color.black.opacity(0.75)], startPoint: .center, endPoint: .bottom) }
                .overlay(alignment: .bottomLeading) {
                    Text(card.title.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.onScene).multilineTextAlignment(.leading)
                        .padding(.horizontal, 14).padding(.bottom, 12)
                }
                .clipShape(shape).contentShape(shape)
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .accessibilityLabel(Text(card.title.tr))
    }

    private func pick(_ place: AppPlace?) {
        guard !gone else { return }
        gone = true
        choose(place)
    }
}

extension RoomReadyView {
    /// Съёмку начали из «Дома из комнат» или «Сравнить с планом»: комната нужна там, картинки «что дальше» только помешали бы.
    @MainActor static var fits: Bool {
        let root = AppNavigator.shared.rail(AppNavigator.shared.page).root
        return !root.has(.houseFromRooms) && !root.has(.comparePlan)
    }

    /// Комнату снимают только для сверки с планом: имя ей ни к чему.
    @MainActor static var comparing: Bool { AppNavigator.shared.rail(AppNavigator.shared.page).root.has(.comparePlan) }

    /// Камера закрылась: под выбранным местом ложится сама комната — «Назад» ведёт в неё.
    @MainActor static func open(room: UUID?, apartment: UUID?, then place: AppPlace?, store: AppStore) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            if let apartment { store.apartmentToOpen = apartment } else if let room { store.planToOpen = room }
            guard let place else { return }
            // Комнату открывает корень приложения; наше место — сразу за ней, одной цепочкой.
            for _ in 0..<50 where store.planToOpen != nil || store.apartmentToOpen != nil { try? await Task.sleep(for: .milliseconds(15)) }
            AppNavigator.shared.go(place)
        }
    }
}
