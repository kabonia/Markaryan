import SwiftUI

// MARK: - Вкладка «Дизайн»: как будет
// Полоска комнат и карточка выбранной; ниже «Увидеть», «Подобрать», «Показать». Комнат нет — «до и после» и фото.
// Каркас: собрано из готовых деталей, доводит раздел «Комната».

struct DesignRootView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                TabWords(tab: .design)
                if store.floorPlans.isEmpty { DesignStart() } else { DesignRooms() }
                MaketGlassShelf(title: "Увидеть", items: see).padding(.top, 8)
                MaketGlassShelf(title: "Подобрать", items: pick).padding(.top, 8)
                // Чертежи, проводка, ролик и панорама — уже по готовой комнате.
                if !store.floorPlans.isEmpty { MaketGlassShelf(title: "Показать", items: show).padding(.top, 8) }
            }
            .tabRootColumn()
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .helperScreen("Дизайн").featureIntro(.design)
    }

    private var see: [MaketGlassFunction] {
        [.place(.designPhoto, "dphoto", "Дизайн по фото", open: open),
         .place(.tryFinish, "roller", "Примерить отделку", open: open),
         .place(.facade, "facadesite", "Фасад дома", open: open),
         .place(.pictures, "render", "Мои рендеры", open: open)]
    }

    private var pick: [MaketGlassFunction] {
        [.place(.materials, "mats", "Материалы", open: open),
         .place(.furniture, "finish", "Мебель", open: open),
         .place(.openings, "facade", "Окна и двери", open: open),
         .place(.ideas, "magic", "Идеи", open: open)]
    }

    private var show: [MaketGlassFunction] {
        [.place(.drawings, "template", "Чертежи", open: open),
         .place(.networks, "rebar", "Электрика и трубы", open: open),
         .place(.movie, "reel", "Видеоролик", open: open),
         .place(.panorama, "photo", "Панорама", open: open)]
    }
}

// MARK: - Комнаты есть

private struct DesignRooms: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    /// Комната на карточке; «Вся квартира» — `whole`.
    @State private var chosen: UUID?
    @State private var whole = false

    /// Первой — комната, с которой работали последней.
    private var plans: [FloorPlan] {
        store.floorPlans.sorted { ($0.editedAt ?? $0.createdAt) > ($1.editedAt ?? $1.createdAt) }
    }

    var body: some View {
        let plans = self.plans
        let plan = plans.first { $0.id == chosen } ?? plans.first
        VStack(alignment: .leading, spacing: 14) {
            strip(plans, on: plan?.id)
            if let plan { card(plan) }
        }
    }

    private func strip(_ plans: [FloorPlan], on: UUID?) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(plans) { plan in
                    chip(plan.name.tr, on: !whole && plan.id == on) { whole = false; chosen = plan.id }
                }
                if plans.count > 1 { chip(store.objectKind.wholeTitle.tr, on: whole) { whole = true } }
            }
            .padding(.horizontal, 20)
        }
        .padding(.horizontal, -20)
    }

    private func chip(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button { Haptics.selection(); withAnimation(.snappy) { action() } } label: {
            Text(verbatim: title).font(.subheadline.weight(.bold)).lineLimit(1)
                .padding(.horizontal, 15).frame(minHeight: 44).maketChoice(on)
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func card(_ plan: FloorPlan) -> some View {
        let done = whole || !plan.proposals.isEmpty
        return VStack(spacing: 0) {
            Button { Haptics.tap(); open(whole ? .objectMap : .room(plan.id, .design)) } label: { picture(plan) }
                .buttonStyle(PressScaleStyle(scale: 0.99))
            VStack(spacing: 10) {
                if done {
                    HStack(spacing: 10) {
                        MaketButton(title: "Открыть в 3D", icon: "cube", primary: true, fill: true) { open(studio(plan)) }
                        MaketButton(title: "Прогулка", icon: "figure.walk", primary: false, fill: true) { open(walk(plan)) }
                    }
                } else {
                    PrimaryButton(title: "Сделать дизайн", icon: "wand.and.stars") { open(.room(plan.id, .design)) }
                    HStack(spacing: 10) {
                        MaketButton(title: "Открыть в 3D", icon: "cube", primary: false, fill: true) { open(studio(plan)) }
                        MaketButton(title: "Прогулка", icon: "figure.walk", primary: false, fill: true) { open(walk(plan)) }
                    }
                }
                PlaceLink(place: whole ? .objectMap : .room(plan.id, .design)) { more }.buttonStyle(PressScaleStyle(scale: 0.98))
            }
            .padding(12)
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .softCard()
    }

    private var more: some View {
        HStack {
            Text(whole ? "Все комнаты вместе" : "Все варианты и правки").font(.headline.weight(.heavy)).foregroundStyle(Theme.ink)
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).accessibilityHidden(true)
        }
        .padding(.horizontal, 4)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }

    private func picture(_ plan: FloorPlan) -> some View {
        Group {
            if whole {
                MaketModelView(layout: MaketLayout(plans: store.floorPlans), threeD: true, selected: .constant(nil), showChips: false,
                               interactive: false, insets: EdgeInsets(top: 16, leading: 14, bottom: 16, trailing: 14))
                    .frame(maxWidth: .infinity).background(Theme.panelRaised)
            } else {
                MaketRoomPicture(planID: plan.id)
            }
        }
        .frame(height: 234)
        .overlay(alignment: .topLeading) { MaketTag(whole ? store.objectKind.wholeTitle : caption(plan), kind: .photo).padding(12) }
        .contentShape(Rectangle())
    }

    /// «Гостиная, вариант 2» — выбранный вариант последний в списке.
    private func caption(_ plan: FloorPlan) -> String {
        guard !plan.proposals.isEmpty else { return plan.name.tr + " · " + Units.area(plan.area, digits: 1) }
        return plan.name.tr + " · " + String(format: "вариант %lld".tr, plan.proposals.count)
    }

    private func studio(_ plan: FloorPlan) -> AppPlace { whole ? .studio : .studioRoom(plan.id) }
    private func walk(_ plan: FloorPlan) -> AppPlace { whole ? .walk : .walkRoom(plan.id) }
}

// MARK: - Комнат нет

private struct DesignStart: View {
    @Environment(\.openPlace) private var open
    @ObservedObject private var billing = BillingCenter.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(spacing: 0) {
                BeforeAfterWipe().frame(height: 210).frame(maxWidth: .infinity).clipped()
                    .overlay(alignment: .topLeading) { MaketTag("Было и стало", kind: .photo).padding(12) }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 10) {
                    PrimaryButton(title: "Сфотографировать комнату", icon: "camera") { photo(.camera) }
                    Button { Haptics.tap(); photo(.gallery) } label: { SecondaryActionLabel(title: "Из галереи", icon: "photo") }
                        .buttonStyle(PressScaleStyle(scale: 0.98))
                    if let price { Text(verbatim: price).captionStyle() }
                }
                .padding(14)
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .softCard()
            MaketActionGroup {
                MaketActionRow(symbol: "cube", title: "Посмотреть пример в 3D", detail: "«Дом в соснах» — можно всё нажимать", separator: true,
                               clip: "studio") { open(.studio) }
                MaketActionRow(symbol: "plus", title: "Добавить комнату", detail: "камерой, по фото плана или размерами", clip: "blank") { open(.addRoom) }
            }
        }
    }

    private var price: String? {
        guard let credits = MaketPrice.credits(.photoDesign), credits > 0 else { return nil }
        return String(format: "%@, около минуты. Не получится — кредиты вернутся.".tr, CreditsText.count(credits))
    }

    /// Экран один, а камера или галерея открываются на нём сразу.
    private func photo(_ start: PhotoDesignView.Start) {
        PhotoDesignView.startWith = start
        open(.designPhoto)
    }
}
