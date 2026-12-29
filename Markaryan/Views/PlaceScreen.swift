import SwiftUI
import UIKit

// MARK: - Какой экран у какого места — вся таблица здесь

/// Страница места. AnyView на экран — нарочно: `switch` на сотню экранов дал бы один гигантский тип (долгая сборка и
/// заминка при первом переходе), а так в память попадает только открытый экран.
/// Новый экран раздела подключается одной строкой: заменить правую часть у своего места.
struct PlaceScreen: View {
    @ObservedObject var page: PlacePage
    @Environment(\.inExample) private var inExample

    // Готовое, которое уже на экране, о себе не напоминает (`showsResult`).
    var body: some View { screen.placePage(page).showsResult(ResultOpener.address(of: page.place)) }

    private var screen: AnyView {
        guard let place = page.place else { return AnyView(EmptyView()) }
        if inExample, let ready = ExampleScreens.view(place) { return ready }
        if place.shape == .cover { return AnyView(CoverDoor(place: place)) }
        return objectScreen(place) ?? designScreen(place) ?? moneyScreen(place) ?? worksScreen(place) ?? windowScreen(place)
            ?? AnyView(AllFunctionsView())
    }

    // MARK: Объект, комнаты, обмер

    private func objectScreen(_ place: AppPlace) -> AnyView? {
        switch place {
        // `.id` обязателен: «комната ⌄ другая комната» меняет место на той же странице, и @State прошлой комнаты остался бы.
        case .room(let id, let tab): return AnyView(RoomPage(planID: id, tab: tab) { page.place = .room(id, $0) }.id(id))
        case .wall(let id, let wall): return AnyView(RoomWallPage(planID: id, wall: wall).id(id))
        // `.id`: «Другая комната» меняет место на этой же странице — выбор пола и стен прошлой комнаты записался бы в новую.
        case .materialsRoom(let id): return AnyView(RoomBuyingPage(id: id).id(id))
        case .priceRoom(let id): return AnyView(RoomPricePage(id: id).id(id))
        case .drawingsRoom(let id): return AnyView(DrawingsPage(roomID: id))
        case .networksRoom(let id): return AnyView(EngineeringScreen(focus: EngineeringFocus(room: id.uuidString)))
        case .apartment(let id): return AnyView(ApartmentPage(id: id).id(id))
        case .objectMap: return AnyView(ApartmentPage(id: nil))
        case .house(let id): return AnyView(HousePage(id: id))
        case .allRooms: return AnyView(AllRoomsPage())
        case .repairPath: return AnyView(RepairPathView())
        #if DEBUG
        case .stage(NavSelfTestPage.number): return AnyView(NavSelfTestPage())
        #endif
        case .stage(let number): return AnyView(StageScreenView(stage: MaketStage(rawValue: number - 1) ?? .obmer))
        case .files: return AnyView(FilesView())
        case .file(let key): return AnyView(FilesView(.mine, open: key).id(key))
        case .documents: return AnyView(DocumentsView())
        case .contracts: return AnyView(ContractsPlace(id: nil))
        case .contract(let id): return AnyView(ContractsPlace(id: id).id(id))
        case .passport: return AnyView(ObjectPassportView())
        case .wallSticker: return AnyView(WallStickerView())
        case .diary: return AnyView(ConstructionDiaryView())
        case .parcel: return AnyView(ParcelView(embedded: true))
        case .houseYard: return AnyView(HouseYardView())
        case .example: return AnyView(ExampleView())
        case .allFunctions: return AnyView(AllFunctionsView())
        case .morning: return AnyView(MorningBriefView())
        case .handsFree: return AnyView(HandsFreeView())
        case .wallLens: return AnyView(WallLensPlace())
        case .clips(let start): return AnyView(LiveShowcaseView(start: start))
        case .planPhoto: return AnyView(PlanFromImageView())
        case .importRoom: return AnyView(PlanFromImageView(fromFile: true))
        case .roomBySize: return AnyView(MaketManualRoomView())
        case .drawRoom: return AnyView(PlanSketchView())
        case .roomByPhotos: return AnyView(PhotoRoomView())
        case .readyRoom: return AnyView(RoomTemplatesView())
        case .houseFromRooms: return AnyView(HouseFromRoomsView())
        case .item3D: return AnyView(PhotoScanHubView())
        case .pile: return AnyView(PileView())
        case .cameraAccess: return AnyView(MaketCameraScreen())
        default: return nil
        }
    }

    // MARK: Дизайн

    private func designScreen(_ place: AppPlace) -> AnyView? {
        switch place {
        case .designPhoto: return AnyView(PhotoDesignView())
        case .tryFinish: return AnyView(TryFinishPage())
        case .facade: return AnyView(FacadeView())
        case .pictures: return AnyView(FilesView(.pictures))
        case .materials: return AnyView(UserMaterialsView())
        case .furniture: return AnyView(FurniturePage())
        case .openings: return AnyView(OpeningsPage())
        case .ideas: return AnyView(IdeasGalleryView())
        case .movie: return AnyView(MoviePage())
        case .clientVideo: return AnyView(ReelMakerView())
        case .drawings: return AnyView(DrawingsPage())
        case .networks: return AnyView(EngineeringScreen())
        default: return nil
        }
    }

    // MARK: Деньги

    private func moneyScreen(_ place: AppPlace) -> AnyView? {
        switch place {
        case .spending: return AnyView(SpendingView())
        case .estimate: return AnyView(SmetaView())
        case .estimateNetworks: return AnyView(SmetaIncludedView(networks: true))
        case .savedEstimate(let id): return AnyView(DocEstimateResultLoader(id: id))
        case .estimateDocs: return AnyView(DocEstimateNewView())
        case .houseEstimate: return AnyView(HouseEstimateParamsView())
        case .metalEstimate: return AnyView(MetalEstimateParamsView())
        case .price: return AnyView(RepairPriceView())
        case .comparePrices: return AnyView(TendersListView())
        case .priceRequest(let id): return AnyView(TenderDetailView(tenderID: id))
        case .quoteCheck: return AnyView(QuoteCheckView())
        case .shopping: return AnyView(ShoppingListView())
        case .compareShops:
            return AnyView(ShopCompareView(openShopping: { AppNavigator.shared.go(.shopping) }))
        case .barcode: return AnyView(ShoppingListView(scansAtOnce: true))
        case .stores: return AnyView(NearbyStoresView())
        case .receipts: return AnyView(ReceiptsView())
        case .scanReceipt: return AnyView(ReceiptScreen())
        case .payments: return AnyView(PaymentsView())
        case .warranties: return AnyView(WarrantiesView())
        case .contributions: return AnyView(ContributionsView())
        case .payment(let id): return AnyView(PaymentView(id: id).id(id))
        case .calculators: return AnyView(CalculatorsView())
        case .calculator(let kind): return calculator(kind)
        case .myCalculations: return AnyView(CalculationHistoryView())
        case .calculation(let id): return AnyView(SavedCalculationPage(id: id))
        case .countPhoto: return AnyView(PhotoCountView())
        case .priceSources: return AnyView(PriceSourcesView())
        case .priceList: return AnyView(WorksPriceListView())
        case .proposal: return AnyView(ProposalPage())
        case .issuedProposals: return AnyView(ProposalHistoryView())
        default: return nil
        }
    }

    /// Незнакомый вид (старая ссылка) — весь список.
    private func calculator(_ raw: String) -> AnyView {
        guard let kind = CalculationKind(rawValue: raw) else { return AnyView(CalculatorsView()) }
        return AnyView(CalculatorView(kind: kind))
    }

    // MARK: Работы

    private func worksScreen(_ place: AppPlace) -> AnyView? {
        switch place {
        case .schedule: return AnyView(WorkScheduleMaketView())
        case .work(let id): return AnyView(WorkItemDetailView(itemID: id))
        case .remarks: return AnyView(RemarksListView())
        case .remark(let id): return AnyView(RemarkDetailView(remarkID: id))
        case .newRemark(let room): return AnyView(RemarkEditor(roomID: room, embedded: true))
        case .acceptance: return AnyView(AcceptanceScreen())
        // `.id`: другая комната — другой экран, иначе остался бы шаг прошлой.
        case .acceptRoom(let id): return AnyView(AcceptanceScreen(room: id).id(id))
        case .act(let id): return AnyView(AcceptanceActView(actID: id))
        case .comparePlan: return AnyView(PlanCompareScreen())
        case .level: return AnyView(WallFlatnessScreen())
        case .bubbleLevel: return AnyView(LevelPage())
        case .checklists: return AnyView(ChecklistView())
        case .reports: return AnyView(DailyReportsView())
        case .report(let id): return AnyView(DailyReportView(reportID: id))
        case .team: return AnyView(WorksTeamMaketView())
        case .invite: return AnyView(InviteScreen())
        case .crewLink(let id): return AnyView(CrewLinkPlace(member: id))
        case .whoSees: return AnyView(WhoSeesView())
        case .inbox: return AnyView(InboxView())
        case .tasks: return AnyView(ProjectTasksView())
        case .task(let id): return AnyView(TaskPage(taskID: id).id(id))
        case .findMaster: return AnyView(FindMasterView())
        case .contact(let id): return AnyView(ContactCardView(contactID: id))
        default: return nil
        }
    }

    // MARK: Окна и их шаги

    private func windowScreen(_ place: AppPlace) -> AnyView? {
        switch place {
        case .objects: return AnyView(ObjectsSheet())
        case .offline: return AnyView(OfflineView())
        case .space: return AnyView(PhoneSpaceView())
        case .library(AppStore.looseWorkID): return AnyView(LooseWorkPage())
        case .library(let id): return AnyView(MaketPlanLibraryView(workspaceID: id))
        case .objectCard(let id): return AnyView(ObjectPage(id: id))
        case .archive: return AnyView(MaketObjectArchiveView())
        case .trash: return AnyView(ObjectTrashView())
        case .newObject: return AnyView(NewObjectPage())
        case .joinByCode: return AnyView(MaketJoinByCodeSheet())
        case .addRoom: return AnyView(AddRoomSheet())
        case .send: return AnyView(ExportSendSheet(planID: nil, embedded: true))
        case .cad: return AnyView(ExportSendSheet(planID: nil, cad: true, embedded: true))
        case .sendRoom(let id): return AnyView(ExportSendSheet(planID: id, place: .room, embedded: true))
        case .sendTo(let member): return AnyView(ExportSendSheet(planID: nil, member: member, embedded: true))
        case .sendFile(let name): return AnyView(ExportSendSheet(planID: nil, place: SendFormat(rawValue: name).map(SendPlace.document) ?? .object, embedded: true))
        case .profile: return AnyView(MaketProfileView())
        case .profileFace: return AnyView(ProfileFaceView())
        case .credits: return AnyView(BillingView())
        case .creditsHistory: return AnyView(CreditsHistoryView(filter: .all))
        case .requisites: return AnyView(ProposalProfileView())
        case .settings: return AnyView(MaketSettingsView())
        case .city: return AnyView(RegionPickerView(embedded: true))
        case .notifications: return AnyView(MaketNotificationsView())
        case .nikaSettings: return AnyView(AssistantSettingsView())
        case .nikaHome: return AnyView(NikaHomeView())
        case .nikaLog: return AnyView(NikaLogView())
        case .help: return AnyView(SupportView())
        case .support: return AnyView(SupportComposeView(topic: "howto", feature: nil, sheet: false))
        case .ticket(let id): return AnyView(SupportTicketView(ticketID: id))
        case .myFiles: return AnyView(FilesView(.mine))
        case .siri: return AnyView(SmetaSiriGuideView())
        case .privacy: return AnyView(MaketDataAccountView())
        case .account: return AnyView(AccountView())
        case .aiConsent: return AnyView(AIConsentSettingsView())
        case .about: return AnyView(AboutAppView())
        default: return nil
        }
    }
}

/// Камера или студия попали в стек (старый маршрут, переход из своего листа): открываем их во весь экран и уходим.
private struct CoverDoor: View {
    let place: AppPlace
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Color.clear.screenBackground().onAppear {
            dismiss()
            AppNavigator.shared.open(place)
        }
    }
}

// MARK: - Страница: держит следующий экран и даёт вложенным видам `openPlace`

private struct PlacePageModifier: ViewModifier {
    @ObservedObject var page: PlacePage
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content
            // Прямая привязка, без Binding(get:set:): со своей SwiftUI теряет анимацию перехода.
            .navigationDestination(item: $page.next) { PlaceScreen(page: $0).environment(\.windowTop, false).environment(\.openIntro, nil) }
            .environment(\.placePage, page)
            // VoiceOver, жест «Z»: у экранов со своей шапкой системной кнопки «Назад» нет.
            .accessibilityAction(.escape) { dismiss() }
    }
}

private struct PlacePageKey: EnvironmentKey { static let defaultValue: PlacePage? = nil }

extension EnvironmentValues {
    /// Страница, на которой стоит вид; nil — экран открыт по‑старому (NavigationLink, лист).
    var placePage: PlacePage? {
        get { self[PlacePageKey.self] }
        set { self[PlacePageKey.self] = newValue }
    }
    /// `@Environment(\.openPlace) private var open` → `open(.estimate)`.
    var openPlace: OpenPlace { OpenPlace(page: placePage) }
}

struct OpenPlace {
    let page: PlacePage?
    @MainActor func callAsFunction(_ place: AppPlace) { AppNavigator.shared.open(place, from: page) }
}

/// Место внутри своего листа или по NavigationLink — со своей цепочкой: шаги из него остаются в этом же стеке.
struct PlaceView: View {
    @StateObject private var page: PlacePage
    init(_ place: AppPlace) { _page = StateObject(wrappedValue: PlacePage(AppNavigator.shared.named(place))) }
    var body: some View { PlaceScreen(page: page).environment(\.windowTop, false) }
}

/// Строка, плитка или кнопка, которая открывает место. На экране, открытом по‑старому (NavigationLink), страницы нет —
/// тогда обычный переход поверх него: «Назад» вернёт на этот же экран.
struct PlaceLink<Label: View>: View {
    let place: AppPlace
    @ViewBuilder let label: () -> Label
    @Environment(\.placePage) private var page

    var body: some View {
        if page == nil, AppNavigator.shared.named(place).shape == .page {
            NavigationLink { PlaceView(place) } label: { label() }
        } else {
            Button { Haptics.tap(); AppNavigator.shared.open(place, from: page) } label: { label() }
        }
    }
}

/// Строка группы (`MaketActionGroup`), которая открывает место:
/// `PlaceRow(.price, "house", "Сколько стоит ремонт", "квартира, дом, навес", clip: "apartment")`.
/// `price` — цена с сервера («vision», «smeta»), `value` — значение справа, `last` — без линии снизу.
struct PlaceRow: View {
    private let place: AppPlace
    private let symbol: String
    private let title: String
    private let detail: String
    private let clip: String?
    private let price: String?
    private let value: String?
    private let last: Bool

    init(_ place: AppPlace, _ symbol: String, _ title: String, _ detail: String = "", clip: String? = nil, price: String? = nil,
         value: String? = nil, last: Bool = false) {
        self.place = place
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.clip = clip
        self.price = price
        self.value = value
        self.last = last
    }

    var body: some View {
        PlaceLink(place: place) {
            MaketActionRowLabel(symbol: symbol, title: title, detail: detail, value: value, priceKind: price, separator: !last, clip: clip)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }
}

extension View {
    func placePage(_ page: PlacePage) -> some View { modifier(PlacePageModifier(page: page)) }
    /// Экран занят (идёт скан, запись, подпись, знакомство, в форме уже что‑то введено): ссылка, голос и жест «назад» его
    /// не закроют — просьба подождёт, пока он освободится.
    func holdsScreen(_ on: Bool = true) -> some View { modifier(HoldsScreen(on: on)) }
}

private struct HoldsScreen: ViewModifier {
    let on: Bool
    @State private var id = UUID()
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .onAppear { shown = true; AppNavigator.shared.hold(id, on) }
            .onDisappear { shown = false; AppNavigator.shared.hold(id, false) }
            .onChange(of: on) { _, now in AppNavigator.shared.hold(id, now && shown) }
    }
}

// MARK: - Стек вкладки и окно

struct TabStack<Root: View>: View {
    @ObservedObject var rail: PlaceRail
    let compact: Bool
    @ViewBuilder let root: () -> Root

    var body: some View {
        NavigationStack {
            root()
                .toolbar(compact ? .hidden : .automatic, for: .tabBar)
                .background(FloatingTabBarStackInset(enabled: compact, rail: rail).frame(width: 0, height: 0).accessibilityHidden(true))
                .placePage(rail.root)
        }
        .id(rail.generation)
        .toolbar(compact ? .hidden : .automatic, for: .tabBar)
    }
}

/// Окно поверх вкладок со своим стеком: следующий шаг — переходом внутри него. Тем же видом можно показать место листом
/// поверх камеры или студии: `.sheet(…) { PlaceWindow(.credits) }`.
struct AppWindow: View {
    @ObservedObject var rail: PlaceRail

    var body: some View {
        NavigationStack { WindowRoot(page: rail.root) }
            .id(rail.generation)
            .tint(Theme.accent)
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(Theme.Radius.sheet)
    }
}

struct PlaceWindow: View {
    @StateObject private var rail: PlaceRail
    init(_ place: AppPlace) { _rail = StateObject(wrappedValue: PlaceRail(place)) }
    var body: some View { AppWindow(rail: rail) }
}

/// Первая страница окна: у окон со своей крупной шапкой («Мои объекты», «Добавить комнату», «Отправить») системной полосы
/// нет, у остальных — та же шапка системной полосой (`windowBar`).
private struct WindowRoot: View {
    let page: PlacePage
    @Environment(\.dismiss) private var dismiss

    private var ownHeader: Bool {
        switch page.place {
        case .objects, .addRoom, .newObject, .offline, .send, .sendRoom, .sendTo, .sendFile, .cad: return true
        case .myFiles, .nikaSettings: return true // шапка страницы: «Назад» закрывает окно
        default: return false
        }
    }

    var body: some View {
        PlaceScreen(page: page)
            .windowBar(shown: !ownHeader) { dismiss() }
            .toolbar(ownHeader ? .hidden : .automatic, for: .navigationBar)
            // Жест «назад» внутри окна — тот же, что во вкладках (EdgeSwipe).
            .background(FloatingTabBarStackInset(enabled: false).frame(width: 0, height: 0).accessibilityHidden(true))
    }
}

/// Экран, который бывает и листом, и страницей: свой стек нужен только листу — страницей он дал бы вторую шапку.
struct SheetStack<Content: View>: View {
    let on: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        if on { NavigationStack { content() }.environment(\.insideWindow, true) } else { content() }
    }
}

private struct InsideWindowKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Экран стоит в окне поверх приложения: следующий шаг — переходом в нём же, а не вторым окном.
    var insideWindow: Bool {
        get { self[InsideWindowKey.self] }
        set { self[InsideWindowKey.self] = newValue }
    }
}

extension View {
    /// Следующий шаг: с обычного экрана — окном, а внутри окна — переходом, «Назад» возвращает на шаг. `screen(true)` — уже
    /// внутри окна: своего `NavigationStack` и «Закрыть» ему не нужно.
    func nextStep<Screen: View>(isPresented: Binding<Bool>, @ViewBuilder screen: @escaping (Bool) -> Screen) -> some View {
        modifier(NextStepModifier(isPresented: isPresented, screen: screen))
    }
}

private struct NextStepModifier<Screen: View>: ViewModifier {
    @Binding var isPresented: Bool
    let screen: (Bool) -> Screen
    @Environment(\.insideWindow) private var inside

    func body(content: Content) -> some View {
        if inside {
            content.navigationDestination(isPresented: $isPresented) { screen(true) }
        } else {
            content.sheet(isPresented: $isPresented) { screen(false) }
        }
    }
}

/// Шапка окна: «Закрыть» слева, рядом название. Системной полосы над ней нет. Длинное название сжимается само
/// (`windowTitleStyle`). У окон с системной полосой тот же вид даёт `windowBar`.
struct WindowHeader: View {
    /// Русский ключ.
    let title: String
    /// Пояснение под названием — русский ключ или уже готовая строка.
    var note = ""
    /// Имя товара или комнаты бывает длинным — ему две строки.
    var lines = 1
    /// Своё «Закрыть» (спросить про несохранённое); nil — просто закрыть окно.
    var close: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 12) {
                CircleGlassButton("xmark", label: "Закрыть") { if let close { close() } else { dismiss() } }
                Text(title.tr).windowTitleStyle(lines: lines).frame(maxWidth: .infinity, alignment: .leading)
            }
            if !note.isEmpty { Text(note.tr).captionStyle().fixedSize(horizontal: false, vertical: true).padding(.top, 8) }
        }
        .padding(.top, 16)
    }
}

private struct WindowTopKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Первый экран окна: слева крестик. У следующих страниц на его месте «Назад».
    var windowTop: Bool {
        get { self[WindowTopKey.self] }
        set { self[WindowTopKey.self] = newValue }
    }
}

extension View {
    /// Шапка окна системной полосой — тот же вид, что у `WindowHeader`: слева крестик, рядом название.
    /// `label` — что скажет VoiceOver («Отмена» у анкеты); `shown: false` — экран стоит страницей, у него обычная шапка.
    /// `navigationBarTitleDisplayMode` рядом не ставить: вид названия выбирается здесь.
    func windowBar(_ label: String = "Закрыть", shown: Bool = true, disabled: Bool = false, close: @escaping () -> Void) -> some View {
        modifier(WindowBar(label: label, shown: shown, disabled: disabled, close: close))
    }

    /// Название страницы: слева, рядом с «Назад» или крестиком, — как в своих шапках (`MaketTopBar`, `WindowHeader`). Ставится вместо
    /// `navigationTitle`: система пишет название по середине или строкой ниже кнопки.
    func pageTitle(_ title: Text) -> some View { modifier(PageTitle(title: title)) }
    func pageTitle(_ key: LocalizedStringKey) -> some View { pageTitle(Text(key)) }
    @_disfavoredOverload func pageTitle<S: StringProtocol>(_ title: S) -> some View { pageTitle(Text(title)) }
}

private struct PageTitleTakenKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Название в полосе уже поставил экран снаружи (с выбором комнаты): внутренний своё не ставит.
    var pageTitleTaken: Bool {
        get { self[PageTitleTakenKey.self] }
        set { self[PageTitleTakenKey.self] = newValue }
    }
}

private struct PageTitle: ViewModifier {
    let title: Text
    @Environment(\.pageTitleTaken) private var taken
    /// На широком iPad верх занят вкладками: название ставит сама система, строкой под ними.
    @Environment(\.horizontalSizeClass) private var width

    func body(content: Content) -> some View {
        content
            // Системе название тоже нужно: меню «Назад» по долгому нажатию и VoiceOver.
            .navigationTitle(title)
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                if !taken, width != .regular {
                    ToolbarItem(placement: .principal) {
                        // Желаемая ширина больше полосы: система отдаёт всё место между кнопками, и название стоит у левой, а не по центру.
                        title.windowTitleStyle().lineLimit(1).minimumScaleFactor(0.8).frame(idealWidth: 900, maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
    }
}

private struct WindowBar: ViewModifier {
    let label: String
    let shown: Bool
    let disabled: Bool
    let close: () -> Void
    /// Крестик уже поставило само окно, а экран в нём — первый.
    @Environment(\.windowTop) private var top

    func body(content: Content) -> some View {
        content
            .environment(\.windowTop, shown || top)
            .toolbarTitleDisplayMode(.inline)
            .toolbar {
                if shown {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { Haptics.tap(); close() } label: { WindowCloseFace() }
                            .disabled(disabled)
                            .accessibilityLabel(Text(label.tr))
                    }
                }
            }
    }
}

/// Крестик в системной полосе: на iOS 26 круг под ним рисует сама система, раньше — мы.
private struct WindowCloseFace: View {
    var body: some View {
        if #available(iOS 26, *) {
            Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink)
        } else {
            Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.ink)
                .frame(width: 34, height: 34).background(Theme.panel, in: MaketRound())
        }
    }
}

/// «Ссылка мастеру»: внутренние переходы — местами приложения. Без `member` экран сам спросит, кому отправить.
struct CrewLinkPlace: View {
    var member: UUID? = nil
    @Environment(\.openPlace) private var open
    @State private var adding = false

    // «Добавить мастера» — то же окно, что в «Команде»; добавленный сразу встаёт в этот список.
    var body: some View {
        CrewLinkView(member: member, open: { open(AppPlace($0)) }, addMember: { adding = true }).addsMaster($adding)
    }
}

/// «Договор с мастером»: внутренние переходы — местами приложения.
private struct ContractsPlace: View {
    let id: UUID?
    @Environment(\.openPlace) private var open

    var body: some View {
        if let id {
            WorkContractView(.contract(id), openPayments: { open(.payments) }, openEstimate: { open(.price) })
        } else {
            WorkContractsView(openPayments: { open(.payments) }, openObjects: { open(.objects) }, openEstimate: { open(.price) })
        }
    }
}
