import SwiftUI

// MARK: - Вкладка «Дом»: мой объект
// Пусто — с чего начать; есть хоть что‑то — макет и ход ремонта, одно дело, комнаты и две полки.
// Что показать, считают Core/RepairPath (этап и срок), Core/NextStep («Дальше»), Core/RoomWorkState и Core/AppCatalog (полки).

struct HomeRootView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var network = AppNetwork.shared
    @Environment(\.openPlace) private var open
    @State private var unsentScans = 0
    /// «Ваши объекты теперь здесь» — один раз и только тем, у кого объекты уже были: вкладки «Объекты» больше нет.
    @AppStorage("hint.objectsInHeader") private var hintSeen = false
    @State private var showsHint = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if showsHint { MovedObjectsHint { withAnimation(.snappy) { showsHint = false } } }
                alerts
                if store.isActiveObjectBlank { HomeStart() } else { HomeObject() }
                links
            }
            .tabRootColumn()
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .helperScreen("Дом")
        // Потянули вниз — цены, возможности ИИ и остаток кредитов сразу; что обновилось, говорит плашка.
        .refreshable { if let text = await store.pullPrices() { UndoCenter.shared.saved(text) } }
        .task { await countScans() }
        // Этап «Закупка», «Дальше» и «пуст ли объект» знают о покупках только отсюда: список лежит файлом.
        .task(id: store.activeProjectID) { await PurchaseFacts.shared.refresh(store) }
        .onAppear {
            guard !hintSeen else { return }
            hintSeen = true
            showsHint = !store.isFreshStart
        }
        .onReceive(NotificationCenter.default.publisher(for: DataDeletion.changed)) { _ in
            unsentScans = HouseScanStore.pending().count
        }
    }

    // MARK: Что случилось: нет сети, скан не ушёл, цены выросли

    @ViewBuilder private var alerts: some View {
        if !network.online { MaketOfflineBanner() }
        if unsentScans > 0 {
            MaketActionGroup {
                MaketActionRow(symbol: "icloud.and.arrow.up", title: "Скан дома не отправлен", detail: "Продолжить загрузку", clip: "housescan") {
                    open(.houseOutside)
                }
            }
        }
        if let alert = store.priceAlert { PriceAlertBanner(text: alert) { store.priceAlert = nil } }
        // «Это квартира или дом?» — один раз, когда по адресу и скану не понять.
        ObjectKindAskChip()
    }

    private func countScans() async {
        unsentScans = HouseScanStore.pending().count
        await Task.detached(priority: .background) { HouseScanStore.cleanupUploaded() }.value
    }

    // MARK: Внизу

    private var links: some View {
        MaketActionGroup {
            MaketActionRow(symbol: "house.and.flag", title: "Пример: Дом в соснах", detail: "готовый объект, можно всё нажимать",
                           separator: true, clip: "facadesite") { open(.example) }
            MaketActionRow(symbol: "square.grid.2x2", title: "Все функции", detail: "с ценами и роликами", clip: "magic") { open(.allFunctions) }
        }
        .padding(.top, 8)
    }
}

// MARK: - Пусто: с чего начать

private struct HomeStart: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @ObservedObject private var billing = BillingCenter.shared

    /// Дом назвали домом — съёмка снаружи и фасад; тип пока только угадан — обычные четыре способа для комнаты.
    private var ways: [FirstRun.Way] {
        FirstRun.ways(store.objectKind == .house && !store.isKindGuess ? .house : .apartment, phone: .this)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            TabWords(tab: .home)
            TilePairs(items: ways) { way in tile(way) }
            if let gift = CreditGift.line(billing.me) {
                Label { Text(verbatim: gift) } icon: { Image(systemName: "gift.fill") }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
                    .padding(.horizontal, 2)
            }
            MaketActionGroup {
                MaketActionRow(symbol: "square.dashed", title: "Другие способы", detail: others,
                               separator: true, clip: "template") { open(.addRoom) }
                MaketActionRow(symbol: "checkmark.shield", title: "Проверить смету мастера", detail: "где завышено и что забыли",
                               value: checkPrice, valueKind: .assistant, separator: true, clip: "quotecheck") { open(.quoteCheck) }
                MaketActionRow(symbol: "person.badge.plus", title: "Меня пригласили или есть копия", detail: "по коду или из файла",
                               clip: "team") { open(.joinByCode) }
            }
            HowItWorksCard()
        }
    }

    /// Только то, чего нет на плитках выше.
    private var others: String {
        ways.contains(.roomBySize) ? "готовая комната, размеры по фото, из файла" : "по размерам, готовая комната"
    }

    private func tile(_ way: FirstRun.Way) -> some View {
        let price = way.work.map { billing.price($0) } ?? .free
        return MaketTile(clip: Self.clip(way), title: way.title, note: way.note(.this), credits: price == .free ? 0 : price.credits,
                         tag: Self.tag(price), fills: true) { open(AppPlace(way)) }
    }

    /// Цена не круглая («от 18 кредитов») или из пакета — своими словами.
    private static func tag(_ price: AIPrice) -> String? {
        switch price {
        case .pack, .credits(_, .from), .credits(_, .upTo): return price.text
        default: return nil
        }
    }

    /// Большой ролик плитки, а у кого его нет — ролик полки из каталога.
    private static func clip(_ way: FirstRun.Way) -> String {
        switch way {
        case .scanRoom: return "tile-scan"
        case .planPhoto: return "tile-plan"
        case .drawRoom: return "tile-draw"
        case .designPhoto: return "tile-design"
        case .houseOutside, .facade, .roomBySize: return "shelf-" + (AppCatalog.function(AppPlace(way))?.clip ?? "scan")
        }
    }

    private var checkPrice: String? {
        let price = billing.price(.quoteCheck)
        switch price {
        case .credits, .pack: return price.text
        case .free, .loading, .failed, .atLaunch: return nil
        }
    }
}

// MARK: - Объект, в котором что‑то есть

private struct HomeObject: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var links = ObjectLinks.shared
    @ObservedObject private var smeta = DocEstimateCenter.shared
    /// Цена «Плана по фото» на полке приходит с сервера.
    @ObservedObject private var billing = BillingCenter.shared
    @Environment(\.openPlace) private var open

    var body: some View {
        let path = MaketPath.active(store)
        let states = RoomWorkState.all(plans: store.floorPlans, tasks: store.projectTasks, works: store.objectWorks)
        VStack(alignment: .leading, spacing: 14) {
            HomeHero(readiness: path.readiness)
            HomeNextCard(choice: NextStep.active(store),
                         pipes: HiddenWorksHint.shows(path: path, plans: store.floorPlans, photos: store.projectPhotos, states: states))
            HomeRooms(states: states).padding(.top, 8)
            MaketGlassShelf(title: "Всё об объекте", items: .shelf(AppCatalog.objectShelf, open: open)).padding(.top, 8)
            MaketGlassShelf(title: "Измерить", items: .shelf(measure, open: open)).padding(.top, 8)
        }
    }

    private var measure: [AppPlace] { AppCatalog.measureShelf(store.objectKind, pro: RoomScanView.lidarAvailable) }
}

/// Тёмная карточка: макет — «Вся квартира», под ним этап и линейка — «Путь ремонта».
private struct HomeHero: View {
    let readiness: ObjectReadiness
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open

    var body: some View {
        let empty = store.floorPlans.isEmpty
        VStack(spacing: 0) {
            Button { Haptics.tap(); open(empty ? .addRoom : .objectMap) } label: { model }
                .buttonStyle(PressScaleStyle(scale: 0.99))
                .accessibilityLabel(Text(verbatim: (empty ? "Добавить комнату" : store.wholeTitle).tr))
            Button { Haptics.tap(); open(.repairPath) } label: { stage }
                .buttonStyle(PressScaleStyle(scale: 0.99))
                .accessibilityHint(Text("Путь ремонта"))
        }
        .maketHero(padding: 0)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }

    @ViewBuilder private var model: some View {
        let layout = MaketLayout.cached(store.floorPlans)
        if layout.isEmpty { future } else { rooms(layout) }
    }

    private func rooms(_ layout: MaketLayout) -> some View {
        MaketModelView(layout: layout, threeD: true, selected: .constant(nil), showChips: false, interactive: false,
                       insets: EdgeInsets(top: 12, leading: 10, bottom: 12, trailing: 10))
            .frame(height: 206)
            .frame(maxWidth: .infinity)
            .clipped()
            .overlay(alignment: .topTrailing) { MaketTag(store.wholeTitle, kind: .photo).padding(12) }
            .contentShape(Rectangle())
    }

    /// Комнат нет, а смета или дом уже есть: картинка заставки и что здесь будет.
    private var future: some View {
        Color.clear
            .frame(height: 190)
            .frame(maxWidth: .infinity)
            .overlay { Image("SiteApartment").resizable().scaledToFill() }
            .clipped()
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [Color.clear, Theme.photoTag], startPoint: .top, endPoint: .bottom).frame(height: 90)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 1) {
                    if !store.isKindGuess { Text(verbatim: store.objectKind.futureTitle.tr).font(.headline.weight(.semibold)) }
                    Text("Здесь появится ваш макет").font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(Theme.onScene)
                .padding(14)
            }
            .overlay(alignment: .topTrailing) { MaketTag("Добавить комнату", kind: .photo, icon: "plus").padding(12) }
            .contentShape(Rectangle())
    }

    private var stage: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) { title; Spacer(minLength: 0); note }
                VStack(alignment: .leading, spacing: 2) { title; note }
            }
            MaketRuler(progress: readiness.ruler).accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var title: some View {
        Text(verbatim: readiness.title).maketFont(21, .semibold, relativeTo: .title3).tracking(-0.5).foregroundStyle(Theme.onHero)
            .lineLimit(2).multilineTextAlignment(.leading)
    }

    /// Срок или «работ сделано 40 %»; сказать нечего — ничего.
    @ViewBuilder private var note: some View {
        if let note = readiness.note() {
            Text(verbatim: note).font(.subheadline.weight(.semibold))
                .foregroundStyle(readiness.isLate() ? Theme.sceneDanger : Theme.onHeroMuted)
                .lineLimit(1)
        }
    }
}

// MARK: - «Дальше»: одно дело

private struct HomeNextCard: View {
    let choice: NextStep.Choice
    /// Стены ещё открыты, а труб и проводов на снимках нет.
    let pipes: Bool
    @Environment(\.openPlace) private var open
    @Environment(\.dynamicTypeSize) private var typeSize

    private var step: NextStep { choice.step }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Button { Haptics.tap(); open(step.open) } label: { deal }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                    .accessibilityElement(children: .combine)
                links
            }
            .padding(16)
            .softCard()
            if pipes {
                MaketActionGroup {
                    MaketActionRow(symbol: "camera", title: HiddenWorksHint.text, detail: "Скрытые работы", clip: "photo") { open(.files) }
                }
            }
        }
    }

    /// Карточка целиком ведёт туда же, куда жёлтая кнопка: в перчатке по кнопке можно и не попасть.
    private var deal: some View {
        let layout = typeSize > .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: step.kicker).font(.footnote.weight(.semibold)).foregroundStyle(step.isLate ? Theme.danger : Theme.muted)
                Text(verbatim: step.title).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                if !step.detail.isEmpty {
                    Text(verbatim: step.detail).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(2)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            MaketButtonFace(title: step.button, kind: .primary, wide: false).fixedSize()
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder private var links: some View {
        if let stage = step.stage {
            MaketLink("Уже сделано или не нужно", chevron: false) { open(.stage(stage.number)) }
        } else if choice.more > 0 {
            MaketLink(String(format: "ещё срочного: %lld".tr, choice.more)) { open(.tab(.works)) }
        }
    }
}

// MARK: - Комнаты

private struct HomeRooms: View {
    let states: [UUID: RoomWorkState]
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var links = ObjectLinks.shared
    @Environment(\.openPlace) private var open

    /// Комната, снятый снаружи дом или «Добавить комнату» — всё одной сеткой.
    private enum Tile: Identifiable {
        case room(FloorPlan), house(ObjectLinks.Link), add
        var id: String {
            switch self {
            case .room(let plan): return plan.id.uuidString
            case .house(let link): return link.id
            case .add: return "add"
            }
        }
    }

    private var houses: [ObjectLinks.Link] {
        store.activeProjectID.map { links.items(in: $0, kind: .houseScan) } ?? []
    }

    /// Не больше пяти: первыми — где идёт работа; снятый дом виден всегда. Последняя — «Добавить комнату».
    private var tiles: [Tile] {
        let house = houses.prefix(1).map { Tile.house($0) }
        let rooms = RoomWorkState.ordered(store.floorPlans, states: states).prefix(5 - house.count).map { Tile.room($0) }
        return rooms + house + [.add]
    }

    var body: some View {
        if store.floorPlans.isEmpty, houses.isEmpty {
            MaketActionGroup {
                MaketActionRow(symbol: "plus", title: "Добавить комнату", detail: "камерой, по фото плана или размерами", clip: "blank") { open(.addRoom) }
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader("Комнаты", actionTitle: String(format: "Все · %lld".tr, store.floorPlans.count + houses.count)) { open(.allRooms) }
                rooms
            }
        }
    }

    private var rooms: some View {
        let steps = store.roomSteps()
        return TilePairs(items: tiles) { tile in face(tile, steps: steps) }
    }

    @ViewBuilder private func face(_ tile: Tile, steps: [UUID: RoomStep]) -> some View {
        switch tile {
        case .room(let plan):
            HomeRoomTile(title: plan.name.tr, line: line(plan, step: steps[plan.id]), state: states[plan.id] ?? .notStarted) {
                MaketRoomPicture(planID: plan.id)
            } action: { open(.room(plan.id)) }
        case .house(let link):
            HomeRoomTile(title: "Дом снаружи".tr, line: link.subtitle ?? link.title.tr, state: .notStarted) {
                MaketClipPicture(clip: "shelf-housescan")
            } action: { open(.house(link.itemID)) }
        case .add:
            MaketAddTile(title: "Добавить комнату", fills: true) { open(.addRoom) }
        }
    }

    /// «18,4 м² · дальше: смета» — тот же следующий шаг, что на странице комнаты.
    private func line(_ plan: FloorPlan, step: RoomStep?) -> String {
        let area = Units.area(plan.area, digits: 1)
        return step.map { area + " · " + $0.short.tr } ?? area
    }
}

/// Плитка комнаты: картинка, имя и строка «18,4 м² · дальше: смета»; точка — работа идёт (жёлтая), сделана или принята (зелёная).
private struct HomeRoomTile<Picture: View>: View {
    let title: String
    let line: String
    let state: RoomWorkState
    let picture: Picture
    let action: () -> Void

    init(title: String, line: String, state: RoomWorkState, @ViewBuilder picture: () -> Picture, action: @escaping () -> Void) {
        self.title = title
        self.line = line
        self.state = state
        self.picture = picture()
        self.action = action
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        Button { Haptics.tap(); action() } label: {
            VStack(alignment: .leading, spacing: 0) {
                picture.frame(height: 104).frame(maxWidth: .infinity).clipped()
                words
            }
            .clipShape(shape)
            .softCard(radius: 16)
            .contentShape(shape)
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PressScaleStyle())
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: title).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(title.wordLines).minimumScaleFactor(0.85)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let dot { Circle().fill(dot).frame(width: 8, height: 8).accessibilityLabel(Text(state.title.tr)) }
                Text(verbatim: line).font(.subheadline.weight(.medium)).foregroundStyle(Theme.muted).lineLimit(2)
            }
        }
        .multilineTextAlignment(.leading)
        .padding(.horizontal, 13).padding(.top, 10).padding(.bottom, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var dot: Color? {
        switch state {
        case .notStarted: return nil
        case .inProgress: return Theme.fill
        case .done, .accepted: return Theme.success
        }
    }
}

// MARK: - Кто обновился: «Ваши объекты теперь здесь»

private struct MovedObjectsHint: View {
    let close: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "arrow.up").font(.headline.weight(.semibold)).foregroundStyle(Theme.onAccent)
                .frame(width: 40, height: 40).background(Theme.fill, in: MaketPlate())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Ваши объекты теперь здесь").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text("Нажмите на название объекта вверху — оно есть на каждой вкладке.").font(.subheadline).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: close) {
                Image(systemName: "xmark").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Закрыть"))
        }
        .padding(14)
        .softCard()
        .transition(.opacity)
    }
}
