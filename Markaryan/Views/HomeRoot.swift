import SwiftUI

// MARK: - Вкладка «Дом»: мой объект
// Пусто — с чего начать; есть хоть что‑то — макет и ход ремонта, одно дело, комнаты и две полки.
// Каркас: собрано из готовых деталей, доводит раздел «Дом».

struct HomeRootView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var network = MaketNetwork.shared
    @Environment(\.openPlace) private var open
    @State private var unsentScans = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                FreshLookHint()
                alerts
                if store.isActiveObjectBlank { HomeStart() } else { HomeObject() }
                links
            }
            .tabRootColumn()
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .helperScreen("Главная")
        .refreshable { await store.refreshPriceBook(silent: true) }
        .task { await countScans() }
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

    private let pair = [GridItem(.flexible(), spacing: 14, alignment: .top), GridItem(.flexible(), spacing: 14, alignment: .top)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            TabWords(tab: .home)
            LazyVGrid(columns: pair, spacing: 14) { ways }
            MaketActionGroup {
                MaketActionRow(symbol: "square.dashed", title: "Другие способы", detail: "по размерам, готовая комната",
                               separator: true, clip: "template") { open(.addRoom) }
                MaketActionRow(symbol: "checkmark.shield", title: "Проверить смету мастера", detail: "где завышено и что забыли",
                               separator: true, clip: "quotecheck") { open(.quoteCheck) }
                MaketActionRow(symbol: "person.badge.plus", title: "Меня пригласили или есть копия", detail: "по коду или из файла",
                               clip: "team") { open(.joinByCode) }
            }
            HowItWorksCard { open(Self.howTo[min($0, Self.howTo.count - 1)]) }
        }
    }

    /// Четыре способа — по типу объекта. «Дом снаружи» снимает только iPhone Pro: на обычном вместо него рисунок.
    @ViewBuilder private var ways: some View {
        let house = store.objectKind == .house
        MaketTile(clip: "tile-scan", title: "Скан комнаты", note: RoomWay.scanRoom.note, credits: 0) { open(.scanRoom) }
        MaketTile(clip: "tile-plan", title: "План по фото", note: "ИИ сделает 3D", credits: MaketPrice.credits(.planPhoto) ?? 0) { open(.planPhoto) }
        if house, RoomWay.scans {
            MaketTile(clip: "shelf-housescan", title: "Дом снаружи", note: "обойдите дом с камерой") { open(.houseOutside) }
        } else {
            MaketTile(clip: "tile-draw", title: "Нарисовать комнату", note: "пальцем на плане", credits: 0) { open(.drawRoom) }
        }
        if house {
            MaketTile(clip: "shelf-facade", title: "Фасад дома", note: "дом и участок после стройки") { open(.facade) }
        } else {
            MaketTile(clip: "tile-design", title: "Дизайн по фото", note: "ИИ подберёт стиль", credits: MaketPrice.credits(.photoDesign) ?? 0) { open(.designPhoto) }
        }
    }

    /// Сюжеты ролика «Как это работает» по порядку — и что открыть касанием.
    static let howTo: [AppPlace] = [.scanRoom, .planPhoto, .drawRoom, .designPhoto, .studio, .walk, .houseOutside, .drawings]
}

// MARK: - Объект, в котором что‑то есть

private struct HomeObject: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var links = ObjectLinks.shared
    @ObservedObject private var smeta = DocEstimateCenter.shared
    @Environment(\.openPlace) private var open

    var body: some View {
        let path = MaketPath.active(store)
        let infos = MaketRoomInfo.all(plans: store.floorPlans, tasks: store.projectTasks)
        VStack(alignment: .leading, spacing: 14) {
            hero(path, rooms: infos)
            HomeNextCard(step: .next(store, path: path))
            HomeRooms(rooms: infos).padding(.top, 8)
            // Снятые дома: список и ход обработки; пока их нет — ничего не показывает.
            HouseScansInline()
            MaketGlassShelf(title: "Всё об объекте", items: about).padding(.top, 8)
            MaketGlassShelf(title: "Измерить", items: measure).padding(.top, 8)
        }
    }

    // MARK: Тёмная карточка: макет — «Вся квартира», линейка — «Путь ремонта»

    private func hero(_ path: MaketPath, rooms: [MaketRoomInfo]) -> some View {
        VStack(spacing: 0) {
            Button { Haptics.tap(); open(store.floorPlans.isEmpty ? .addRoom : .objectMap) } label: { model(rooms) }
                .buttonStyle(PressScaleStyle(scale: 0.99))
                .accessibilityLabel(Text(verbatim: store.objectKind.wholeTitle.tr))
            Button { Haptics.tap(); open(.repairPath) } label: { stage(path) }
                .buttonStyle(PressScaleStyle(scale: 0.99))
                .accessibilityHint(Text("Путь ремонта"))
        }
        .maketHero(padding: 0)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }

    private func model(_ rooms: [MaketRoomInfo]) -> some View {
        let layout = MaketLayout(plans: store.floorPlans)
        return ZStack {
            if layout.isEmpty {
                Image("SiteApartment").resizable().scaledToFill()
            } else {
                MaketModelView(layout: layout, rooms: rooms, threeD: true, selected: .constant(nil), showChips: false, interactive: false,
                               insets: EdgeInsets(top: 14, leading: 12, bottom: 14, trailing: 12))
            }
        }
        .frame(height: 190)
        .frame(maxWidth: .infinity)
        .clipped()
        .overlay(alignment: .topTrailing) { MaketTag(store.objectKind.wholeTitle, kind: .photo).padding(12) }
        .contentShape(Rectangle())
    }

    private func stage(_ path: MaketPath) -> some View {
        let all = MaketStage.allCases.count
        let now = path.current.map { path.progress($0) } ?? 0
        let title = path.current.map { String(format: "Этап %lld из %lld · %@".tr, $0.number, all, $0.title.tr) } ?? "Все этапы пройдены".tr
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: title).maketFont(21, .black, relativeTo: .title3).tracking(-0.5).foregroundStyle(Theme.onHero)
                    .lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                // Доля — только на самом ремонте: у обмера и сметы проценты ничего не говорят.
                if path.current == .remont, path.tasks > 0 {
                    Text(verbatim: String(format: "Готово: %lld %%".tr, Int((now * 100).rounded())))
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onHeroMuted)
                }
            }
            MaketRuler(progress: (Double(path.doneCount) + now) / Double(all))
        }
        .padding(16)
        .contentShape(Rectangle())
    }

    // MARK: Полки

    private var about: [MaketGlassFunction] {
        [.place(.files, "photo", "Фото и файлы", open: open),
         .place(.documents, "docs", "Документы", open: open),
         .place(.passport, "passport", "Паспорт объекта", open: open),
         .place(.send, "send", "Отправить", open: open)]
    }

    /// Чего на этом iPhone нет, на полку не ставим: без датчика глубины вместо предмета и дома — размеры и план.
    private var measure: [MaketGlassFunction] {
        let pro = RoomWay.scans
        let third: MaketGlassFunction = store.objectKind == .house && pro
            ? .place(.houseOutside, "housescan", "Дом снаружи", open: open)
            : .place(.planPhoto, "planfoto", "План по фото", open: open)
        let fourth: MaketGlassFunction = pro
            ? .place(.item3D, "photo3d", "Предмет в 3D", open: open)
            : .place(.roomBySize, "photomeasure", "По размерам", open: open)
        return [.place(.scanRoom, "scan", "Скан комнаты", open: open), .place(.ruler, "ruler", "Рулетка", open: open), third, fourth]
    }
}

// MARK: - «Дальше»: одно дело

struct HomeNextStep {
    /// Уже переведённые строки; `button` — русский ключ.
    var kicker = "Дальше".tr
    let title: String
    let button: String
    let place: AppPlace
    var late = false
    /// Номер этапа: под делом — ссылка «Уже сделано или не нужно».
    var stage: Int?

    /// Задача, срок которой прошёл или наступает в ближайшие три дня; иначе — дело текущего этапа.
    @MainActor static func next(_ store: AppStore, path: MaketPath) -> HomeNextStep {
        let today = Calendar.current.startOfDay(for: .now)
        let soon = Calendar.current.date(byAdding: .day, value: 3, to: today) ?? today
        if let task = nearest(store.projectTasks), let due = task.dueDate, due <= soon {
            let late = due < today
            let day = due.formatted(.dateTime.day().month(.abbreviated))
            return HomeNextStep(kicker: (late ? "Просрочено" : "Дальше").tr + " · " + day, title: task.title, button: "Открыть",
                                place: .task(task.id), late: late)
        }
        guard let stage = path.current else {
            return HomeNextStep(title: "Все этапы пройдены".tr, button: "Открыть", place: .repairPath)
        }
        let deal = self.deal(stage, store)
        return HomeNextStep(title: deal.title.tr, button: deal.button, place: deal.place, stage: stage.number)
    }

    /// Ближайшая задача со сроком: сначала ещё не начатые — то, что уже идёт, видно в «Работах».
    private static func nearest(_ tasks: [ProjectTask]) -> ProjectTask? {
        let dated = tasks.filter { $0.status != .done && $0.dueDate != nil }
        let planned = dated.filter { $0.status != .inProgress }
        return (planned.isEmpty ? dated : planned).min { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }
    }

    @MainActor private static func deal(_ stage: MaketStage, _ store: AppStore) -> (title: String, button: String, place: AppPlace) {
        switch stage {
        case .obmer: return ("Добавить первую комнату", "Добавить", .addRoom)
        case .dizain: return ("Сделать дизайн", "Открыть", .roomDesign)
        case .smeta: return ("Посчитать смету", "Посчитать", .estimate)
        case .zakupka: return ("Купить материалы", "Открыть", .shopping)
        case .remont:
            let planned = !store.objectWorks.schedule.isEmpty
            return planned ? ("Вести график работ", "Открыть", .schedule) : ("Составить график работ", "Начать", .schedule)
        case .priemka: return ("Принять работы", "Проверить", .acceptance)
        }
    }
}

private struct HomeNextCard: View {
    let step: HomeNextStep
    @Environment(\.openPlace) private var open

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: step.kicker).font(.subheadline.weight(.semibold))
                        .foregroundStyle(step.late ? Theme.danger : Theme.muted)
                    Text(verbatim: step.title).font(.headline.weight(.heavy)).foregroundStyle(Theme.ink)
                        .lineLimit(2).multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                MaketButton(title: step.button, primary: true) { open(step.place) }
            }
            if let stage = step.stage {
                MaketLink("Уже сделано или не нужно", chevron: false) { open(.stage(stage)) }
            }
        }
        .padding(16)
        .softCard()
    }
}

// MARK: - Комнаты

private struct HomeRooms: View {
    let rooms: [MaketRoomInfo]
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open

    private let pair = [GridItem(.flexible(), spacing: 14, alignment: .top), GridItem(.flexible(), spacing: 14, alignment: .top)]

    /// Где идёт работа — первыми, остальные — в порядке обмера.
    private var shown: [MaketRoomInfo] {
        let busy = rooms.filter { $0.status == .progress }
        return Array((busy + rooms.filter { $0.status != .progress }).prefix(5))
    }

    var body: some View {
        if rooms.isEmpty {
            MaketActionGroup {
                MaketActionRow(symbol: "plus", title: "Добавить комнату", detail: "камерой, по фото плана или размерами", clip: "blank") { open(.addRoom) }
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader("Комнаты", actionTitle: String(format: "Все · %lld".tr, rooms.count)) { open(.allRooms) }
                LazyVGrid(columns: pair, spacing: 14) {
                    ForEach(shown) { room in tile(room) }
                    MaketAddTile(title: "Добавить комнату") { open(.addRoom) }
                }
            }
        }
    }

    private func tile(_ room: MaketRoomInfo) -> some View {
        Button { Haptics.tap(); open(.room(room.id)) } label: {
            VStack(alignment: .leading, spacing: 0) {
                MaketRoomPicture(planID: room.id).frame(height: 104)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: room.name).font(.headline.weight(.heavy)).foregroundStyle(Theme.ink).lineLimit(1)
                    Text(verbatim: line(room)).font(.subheadline.weight(.medium)).foregroundStyle(Theme.muted)
                        .lineLimit(2).multilineTextAlignment(.leading)
                }
                .padding(.horizontal, 13).padding(.top, 10).padding(.bottom, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .softCard(radius: 16)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PressScaleStyle())
    }

    private func line(_ room: MaketRoomInfo) -> String {
        let area = Units.area(room.area, digits: 1)
        if room.status == .done || room.status == .progress { return area + " · " + room.statusTitle.tr }
        let designs = store.floorPlans.first { $0.id == room.id }?.proposals.count ?? 0
        return designs > 0 ? area + " · " + "дизайн готов".tr : area
    }
}

/// Картинка комнаты во всю ширину места: рендер, иначе снимок её 3D‑модели, иначе спокойный значок.
struct MaketRoomPicture: View {
    let planID: UUID
    @EnvironmentObject private var store: AppStore
    @State private var image: UIImage?

    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "square.split.bottomrightquarter").font(.title.weight(.medium)).foregroundStyle(Theme.faint)
                }
            }
            .background(Theme.panelRaised)
            .clipped()
            .accessibilityHidden(true)
            .task(id: planID) { await load() }
    }

    private func load() async {
        if let look = RoomLookStore.load(planID) { image = look; return }
        guard let plan = store.floorPlans.first(where: { $0.id == planID }) else { return }
        if let known = ObjectModelSnapshot.cached(plan) { image = known; return }
        image = await Task.detached(priority: .utility) { ObjectModelSnapshot.make(plan) }.value
    }
}

// MARK: - Кто обновился: «Ваши объекты теперь здесь»

/// Один раз и только тем, у кого объекты уже были: вкладки «Объекты» больше нет, они открываются по имени в шапке.
struct FreshLookHint: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage("hint.objectsInHeader") private var seen = false
    @State private var shown = false

    var body: some View {
        Group {
            if shown {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "arrow.up").font(.headline.weight(.black)).foregroundStyle(Theme.onAccent)
                        .frame(width: 40, height: 40).background(Theme.fill, in: MaketPlate())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ваши объекты теперь здесь").font(.headline.weight(.heavy)).foregroundStyle(Theme.ink)
                        Text("Нажмите на название объекта вверху — оно есть на каждой вкладке.").font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button { withAnimation(.snappy) { shown = false } } label: {
                        Image(systemName: "xmark").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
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
        .onAppear {
            guard !seen else { return }
            seen = true
            shown = !store.isFreshStart
        }
    }
}
