import SwiftUI

// MARK: - Вкладка «Дизайн»: как будет
// Сверху выбранная комната во всю ширину, на ней полоска комнат; ниже кнопки и три полки: «Увидеть», «Подобрать», «Показать». Комнат нет — «до и после» и фото.
// Какую комнату показать и какой вариант выбран — Core (`DesignTab`, `FloorPlan.chosenVariant`).

struct DesignRootView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    /// Что смотрели в прошлый раз: комната или вся квартира.
    @AppStorage("design.tab.room") private var saved = ""

    var body: some View {
        let choice = DesignTab.chosen(saved: saved, plans: store.floorPlans)
        PhotoTabPage(tab: .design, shows: choice != nil) {
            if let choice { DesignHero(choice: choice, saved: $saved) }
        } column: {
            TabWords(tab: .design)
            if let choice { DesignActions(choice: choice) } else { DesignStart() }
            MaketGlassShelf(title: "Увидеть", items: .shelf([.designPhoto, .tryFinish, .facade, .pictures], open: open)).padding(.top, 8)
            MaketGlassShelf(title: "Подобрать", items: .shelf([.materials, .furniture, .openings, .ideas], open: open)).padding(.top, 8)
            // Чертежи, проводка, ролик и панорама — уже по готовой комнате.
            if choice != nil {
                MaketGlassShelf(title: "Показать", items: .shelf([.drawings, .networks, .movie, .panorama], open: open)).padding(.top, 8)
            }
        }
        .helperScreen("Дизайн").featureIntro(.design)
    }
}

// MARK: - Комнаты есть: какой станет выбранная

/// Снимок комнаты, полоска комнат и её имя с вариантом. Касание снимка — все варианты.
private struct DesignHero: View {
    let choice: DesignTab.Choice
    @Binding var saved: String
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @Environment(\.heroBleeds) private var bleeds

    var body: some View {
        let plans = store.floorPlans
        TabHero(tall: 392) {
            Button { Haptics.tap(); open(place) } label: { picture.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: words.title))
        } words: {
            VStack(spacing: 14) {
                if plans.count > 1 { strip(plans) }
                TabHeroWords(title: words.title, note: words.note)
            }
            .padding(.bottom, bleeds ? 2 : 18)
        }
    }

    private var place: AppPlace {
        if case .room(let id) = choice { return .room(id, .design) }
        return .objectMap
    }

    @ViewBuilder private var picture: some View {
        switch choice {
        case .room(let id): MaketRoomPicture(planID: id, whole: bleeds).id(id).transition(.opacity)
        case .whole:
            MaketModelView(layout: MaketLayout.cached(store.floorPlans), threeD: true, selected: .constant(nil), showChips: false, interactive: false,
                           insets: EdgeInsets(top: bleeds ? 120 : 20, leading: 14, bottom: 150, trailing: 14))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(bleeds ? Theme.background : Theme.heroPanel)
                .environment(\.colorScheme, .dark)
        }
    }

    /// «Гостиная, скандинавский» · «Вариант 2 из 3»; дизайна нет — площадь.
    private var words: (title: String, note: String) {
        switch choice {
        case .whole:
            return (store.wholeTitle.tr, Units.area(store.floorPlans.reduce(0) { $0 + $1.area }, digits: 0))
        case .room(let id):
            guard let plan = store.floorPlans.first(where: { $0.id == id }) else { return ("", "") }
            guard let variant = plan.chosenVariant else { return (plan.name.tr, Units.area(plan.area, digits: 1) + " · " + "дизайна пока нет".tr) }
            let style = variant.proposal.style.trimmingCharacters(in: .whitespaces)
            let note = plan.proposals.count > 1 ? String(format: "Вариант %1$lld из %2$lld".tr, variant.number, plan.proposals.count) : Units.area(plan.area, digits: 1)
            return (style.isEmpty ? plan.name.tr : plan.name.tr + ", " + style.tr.lowercased(), note)
        }
    }

    private func strip(_ plans: [FloorPlan]) -> some View {
        ScrollViewReader { line in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(DesignTab.choices(plans), id: \.self) { item in chip(name(item, plans), item, on: item == choice).id(item) }
                }
                .padding(.horizontal, 20)
            }
            .onAppear { line.scrollTo(choice, anchor: .center) }
        }
    }

    private func name(_ choice: DesignTab.Choice, _ plans: [FloorPlan]) -> String {
        switch choice {
        case .room(let id): return plans.first { $0.id == id }?.name.tr ?? ""
        case .whole: return store.wholeTitle.tr
        }
    }

    private func chip(_ title: String, _ choice: DesignTab.Choice, on: Bool) -> some View {
        Button { Haptics.selection(); withAnimation(.easeInOut(duration: 0.3)) { saved = choice.key } } label: {
            Text(verbatim: title).font(.subheadline.weight(.semibold)).lineLimit(1).padding(.horizontal, 15).frame(minHeight: 44).maketChoice(on)
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Под снимком: жёлтая — открыть в 3D (дизайна нет — сделать его), вторая — прогулка, строка — все варианты.
private struct DesignActions: View {
    let choice: DesignTab.Choice
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @ObservedObject private var designs = RoomDesignJobs.shared
    @ObservedObject private var renders = RoomRenderJobs.shared

    var body: some View {
        VStack(spacing: 10) {
            switch choice {
            case .room(let id): if let plan = store.floorPlans.first(where: { $0.id == id }) { room(plan) }
            case .whole:
                WholeViewButtons(rooms: store.floorPlans, gold: true)
                MaketLink("Все комнаты вместе") { open(.objectMap) }
            }
        }
    }

    @ViewBuilder private func room(_ plan: FloorPlan) -> some View {
        let variant = plan.chosenVariant
        let designing = designs.job(plan.id).flatMap { $0.isRunning ? $0 : nil }
        let rendering = variant.flatMap { renders.job($0.id) }.flatMap { $0.isRunning ? $0 : nil }
        // Дизайн или рендеры делаются — ход вместо платной кнопки.
        if let designing {
            wait("Делаем дизайн…", .roomDesign, designing.startedAt, plan)
        } else if let rendering {
            wait("Делаем рендеры…", .render, rendering.startedAt, plan)
        } else if variant == nil {
            RoomPriceButton(button: RoomButton(action: .makeDesign, title: "Сделать дизайн", price: .design), icon: "wand.and.stars") { open(.room(plan.id, .design)) }
        }
        big("Открыть в 3D", "cube", gold: variant != nil && designing == nil && rendering == nil, .studioRoom(plan.id))
        big("Прогулка", "figure.walk", gold: false, .walkRoom(plan.id))
        MaketLink("Все варианты и правки") { open(.room(plan.id, .design)) }
    }

    private func wait(_ title: String, _ work: AIWait, _ start: Date?, _ plan: FloorPlan) -> some View {
        RoomWaitBar(title: title, work: work, startedAt: start) { open(.room(plan.id, .design)) }.padding(16).softCard()
    }

    private func big(_ title: String, _ icon: String, gold: Bool, _ place: AppPlace) -> some View {
        Button { Haptics.tap(); open(place) } label: { MaketButtonFace(title: title, icon: icon, kind: gold ? .primary : .second) }
            .buttonStyle(PressScaleStyle(scale: 0.98))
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
            Text("Комната в новом стиле").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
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
