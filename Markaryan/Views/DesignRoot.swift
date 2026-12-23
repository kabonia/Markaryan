import SwiftUI

// MARK: - Вкладка «Дизайн»: как будет
// Полоска комнат и карточка выбранной; ниже три полки: «Увидеть», «Подобрать», «Показать». Комнат нет — «до и после» и фото.
// Какую комнату показать и какой вариант выбран — Core (`DesignTab`, `FloorPlan.chosenVariant`).

struct DesignRootView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                TabWords(tab: .design)
                if store.floorPlans.isEmpty { DesignStart() } else { DesignRooms() }
                MaketGlassShelf(title: "Увидеть", items: .shelf([.designPhoto, .tryFinish, .facade, .pictures], open: open)).padding(.top, 8)
                MaketGlassShelf(title: "Подобрать", items: .shelf([.materials, .furniture, .openings, .ideas], open: open)).padding(.top, 8)
                // Чертежи, проводка, ролик и панорама — уже по готовой комнате.
                if !store.floorPlans.isEmpty {
                    MaketGlassShelf(title: "Показать", items: .shelf([.drawings, .networks, .movie, .panorama], open: open)).padding(.top, 8)
                }
            }
            .tabRootColumn()
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .helperScreen("Дизайн").featureIntro(.design)
    }
}

// MARK: - Комнаты есть

private struct DesignRooms: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @ObservedObject private var designs = RoomDesignJobs.shared
    @ObservedObject private var renders = RoomRenderJobs.shared
    /// Что смотрели в прошлый раз: комната или вся квартира.
    @AppStorage("design.tab.room") private var saved = ""

    var body: some View {
        let plans = store.floorPlans
        let choice = DesignTab.chosen(saved: saved, plans: plans)
        VStack(alignment: .leading, spacing: 14) {
            if plans.count > 1 { strip(plans, choice) }
            switch choice {
            case .room(let id): if let plan = plans.first(where: { $0.id == id }) { room(plan) }
            case .whole: whole
            case nil: EmptyView()
            }
        }
    }

    // MARK: Полоска комнат

    private func strip(_ plans: [FloorPlan], _ choice: DesignTab.Choice?) -> some View {
        ScrollViewReader { line in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(DesignTab.choices(plans), id: \.self) { item in chip(name(item, plans), item, on: item == choice).id(item) }
                }
                .padding(.horizontal, 20)
            }
            .padding(.horizontal, -20)
            .onAppear { if let choice { line.scrollTo(choice, anchor: .center) } }
        }
    }

    private func name(_ choice: DesignTab.Choice, _ plans: [FloorPlan]) -> String {
        switch choice {
        case .room(let id): return plans.first { $0.id == id }?.name.tr ?? ""
        case .whole: return store.objectKind.wholeTitle.tr
        }
    }

    private func chip(_ title: String, _ choice: DesignTab.Choice, on: Bool) -> some View {
        Button { Haptics.selection(); withAnimation(.snappy) { saved = choice.key } } label: {
            Text(verbatim: title).font(.subheadline.weight(.bold)).lineLimit(1).padding(.horizontal, 15).frame(minHeight: 44).maketChoice(on)
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Комната

    private func room(_ plan: FloorPlan) -> some View {
        let variant = plan.chosenVariant
        let designing = designs.job(plan.id).flatMap { $0.isRunning ? $0 : nil }
        let rendering = variant.flatMap { renders.job($0.id) }.flatMap { $0.isRunning ? $0 : nil }
        return card(place: .room(plan.id, .design), tag: caption(plan, variant), more: "Все варианты и правки") {
            MaketRoomPicture(planID: plan.id)
        } actions: {
            // Дизайн или рендеры делаются — ход вместо платной кнопки.
            if let designing {
                RoomWaitBar(title: "Делаем дизайн…", work: .roomDesign, startedAt: designing.startedAt) { open(.room(plan.id, .design)) }
            } else if let rendering {
                RoomWaitBar(title: "Делаем рендеры…", work: .render, startedAt: rendering.startedAt) { open(.room(plan.id, .design)) }
            } else if variant == nil {
                RoomPriceButton(button: RoomButton(action: .makeDesign, title: "Сделать дизайн", price: .design), icon: "wand.and.stars") { open(.room(plan.id, .design)) }
            }
            views(gold: variant != nil && designing == nil && rendering == nil, .studioRoom(plan.id), .walkRoom(plan.id))
        }
    }

    /// «Гостиная, вариант 2» — номер выбранного варианта; дизайна нет — площадь.
    private func caption(_ plan: FloorPlan, _ variant: DesignVariant?) -> String {
        guard let variant else { return plan.name.tr + " · " + Units.area(plan.area) }
        return String(format: "%@, вариант %lld".tr, plan.name.tr, variant.number)
    }

    // MARK: Вся квартира

    private var whole: some View {
        let area = store.floorPlans.reduce(0) { $0 + $1.area }
        return card(place: .objectMap, tag: store.objectKind.wholeTitle.tr + " · " + Units.area(area, digits: 0), more: "Все комнаты вместе") {
            MaketModelView(layout: MaketLayout.cached(store.floorPlans), threeD: true, selected: .constant(nil), showChips: false, interactive: false,
                           insets: EdgeInsets(top: 48, leading: 14, bottom: 14, trailing: 14))
                .frame(maxWidth: .infinity).background(Theme.panelRaised)
        } actions: {
            WholeViewButtons(rooms: store.floorPlans, gold: true)
        }
    }

    // MARK: Карточка

    private func card(place: AppPlace, tag: String, more: String, @ViewBuilder picture: () -> some View, @ViewBuilder actions: () -> some View) -> some View {
        let face = picture()
        return VStack(spacing: 0) {
            Button { Haptics.tap(); open(place) } label: {
                face.frame(height: 234).clipped()
                    .overlay(alignment: .topLeading) { MaketTag(tag, kind: .photo, large: true).padding(12) }
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.99))
            .accessibilityLabel(Text(verbatim: tag))
            VStack(spacing: 12) {
                actions()
                PlaceLink(place: place) { row(more) }.buttonStyle(PressScaleStyle(scale: 0.98))
            }
            .padding(12)
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .softCard()
    }

    private func views(gold: Bool, _ studio: AppPlace, _ walk: AppPlace) -> some View {
        MaketButtonRow {
            MaketButton(title: "Открыть в 3D", icon: "cube", primary: gold, fill: true) { open(studio) }
            MaketButton(title: "Прогулка", icon: "figure.walk", primary: false, fill: true) { open(walk) }
        }
    }

    private func row(_ title: String) -> some View {
        HStack {
            Text(title.tr).font(.headline.weight(.heavy)).foregroundStyle(Theme.ink)
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).accessibilityHidden(true)
        }
        .padding(.horizontal, 4).frame(minHeight: 48).contentShape(Rectangle())
    }
}

// MARK: - Комнат нет

/// Дизайн по фото уже делали — сверху он; иначе «до и после» и «Сфотографировать комнату».
private struct DesignStart: View {
    @Environment(\.openPlace) private var open
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var center = PhotoDesignCenter.shared
    @State private var last: Last?
    @State private var file: SharedFile?

    private struct Last {
        let record: PhotoDesignRecord
        let image: UIImage
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(spacing: 0) {
                if let last { ready(last) } else { sample }
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .softCard()
            MaketActionGroup {
                if last != nil {
                    MaketActionRow(symbol: "camera", title: "Сфотографировать комнату", detail: "ещё одну: ИИ нарисует её после ремонта", separator: true, clip: "dphoto") { photo(.camera) }
                }
                MaketActionRow(symbol: "cube", title: "Посмотреть пример в 3D", detail: "«Дом в соснах» — можно всё нажимать", separator: true, clip: "studio") { open(.studio) }
                MaketActionRow(symbol: "plus", title: "Добавить комнату", detail: "камерой, по фото плана, размерами или рисунком", clip: "blank") { open(.addRoom) }
            }
        }
        // Картинка дорисовалась, пока были на другой вкладке, — встаёт сюда сама.
        .task(id: center.runs.count) { await load() }
        .sheet(item: $file) { ActivityShareSheet(items: [$0.url]) }
    }

    private func load() async {
        let found = await Task.detached(priority: .userInitiated) { () -> (UUID, Data)? in
            guard let record = PhotoDesignLibrary.all().first, let name = record.versions.last else { return nil }
            return PhotoDesignLibrary.image(name, in: record.id)?.jpegData(compressionQuality: 0.9).map { (record.id, $0) }
        }.value
        guard let found, let record = PhotoDesignLibrary.record(found.0), let image = UIImage(data: found.1) else { last = nil; return }
        withAnimation(.easeOut(duration: 0.2)) { last = Last(record: record, image: image) }
    }

    /// Последний готовый рендер по фото.
    @ViewBuilder private func ready(_ last: Last) -> some View {
        Button { Haptics.tap(); show(last.record) } label: {
            Color.clear.frame(height: 234).overlay { Image(uiImage: last.image).resizable().scaledToFill() }.clipped()
                .overlay(alignment: .topLeading) { MaketTag("Ваша комната", kind: .photo, large: true).padding(12) }
                .overlay(alignment: .bottomTrailing) { MadeByAIBadge().padding(12) }
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.99))
        .accessibilityLabel(Text("Ваша комната"))
        VStack(spacing: 10) {
            PrimaryButton(title: "Отправить", icon: "paperplane") { send(last.image) }
            Button { Haptics.tap(); show(last.record) } label: { SecondaryActionLabel(title: again, icon: "arrow.clockwise") }
                .buttonStyle(PressScaleStyle(scale: 0.98))
        }
        .padding(14)
    }

    @ViewBuilder private var sample: some View {
        BeforeAfterWipe().frame(height: 210).frame(maxWidth: .infinity).clipped()
            .overlay(alignment: .topLeading) { MaketTag("Было и стало", kind: .photo).padding(12) }
            .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 10) {
            Text("Комната в новом стиле").font(.title3.weight(.heavy)).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            PhotoStartBar(title: "Сфотографировать комнату", note: note) { photo(.camera) } gallery: { photo(.gallery) }
        }
        .padding(14)
    }

    private var again: String {
        let price = billing.price(.photoDesign)
        return price.credits == nil ? "Сделать ещё раз".tr : "Сделать ещё раз".tr + " · " + price.text
    }

    private var note: String? {
        let price = billing.price(.photoDesign)
        guard price.credits != nil else { return nil }
        return String(format: "%@, около минуты. Не получится — кредиты вернутся.".tr, price.text)
    }

    private func send(_ image: UIImage) {
        if let url = PictureActions.file(image, name: "Комната в новом стиле".tr) { file = SharedFile(url: url) }
    }

    /// Экран один, а камера или галерея открываются на нём сразу.
    private func photo(_ start: PhotoDesignView.Start) {
        PhotoDesignView.startWith = start
        open(.designPhoto)
    }

    /// Тот же дизайн: его варианты, правки и «Сделать ещё раз».
    private func show(_ record: PhotoDesignRecord) {
        PhotoDesignView.next.record = record.id
        open(.designPhoto)
    }
}
