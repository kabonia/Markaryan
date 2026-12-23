import SwiftUI
import UIKit
import Network
import AVFoundation

// MARK: - Экраны этапов «Макет»
// Сверху — тот же макет с подписями этапа (площадь, дизайн, деньги, статусы), снизу — шесть кружков-этапов,
// итог одной строкой и карточкой, одна главная кнопка и одна запасная.

struct StageScreenView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var smeta = DocEstimateCenter.shared
    @ObservedObject private var network = MaketNetwork.shared

    @State var stage: MaketStage
    @State private var selected: UUID?
    @State private var route: MaketRoute?
    @State private var launch: ShowcaseItem?
    @State private var watch: ShowcaseStart?
    @State private var askAI = false
    @State private var export = false

    var body: some View {
        let path = MaketPath.active(store)
        let rooms = MaketRoomInfo.all(plans: store.floorPlans, tasks: store.projectTasks)
        let layout = MaketLayout(plans: store.floorPlans)
        let actions = MaketStageActions.pair(stage, store: store, open: open, push: { route = $0 }, studio: openStudio)
        GeometryReader { geo in
            let sheetHeight = geo.size.height * 0.6
            ZStack(alignment: .top) {
                MeshBackground()
                if layout.isEmpty {
                    MaketEmptyPlot(size: 150).padding(.top, 110)
                } else {
                    MaketModelView(layout: layout, rooms: rooms, threeD: true, selected: $selected,
                                   captions: captions(path), compactChips: true,
                                   insets: EdgeInsets(top: 96, leading: 12, bottom: sheetHeight, trailing: 12))
                        .ignoresSafeArea(edges: .bottom)
                }
                MaketTopBar(title: store.projectDisplayName,
                            subtitle: String(format: "%@ · этап %lld из %lld".tr, stage.title.tr, stage.number, MaketStage.allCases.count),
                            back: { dismiss() }) {
                    Button { route = .export } label: { Label("Экспорт и отправка", systemImage: "square.and.arrow.up") }
                    Button { route = .media } label: { Label("Фото и файлы", systemImage: "photo.on.rectangle") }
                }
                .padding(.horizontal, 16).padding(.top, 4)
            }
            .overlay(alignment: .bottom) {
                VStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            MaketStageDots(path: path, selected: $stage)
                            header(path)
                            if !network.online { MaketOfflineBanner() }
                            summary(path)
                        }
                        .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 100)
                    }
                    .scrollIndicators(.hidden)
                }
                .frame(height: sheetHeight)
                .maketSheet()
                .overlay(alignment: .bottom) {
                    HStack(spacing: 10) {
                        MaketButton(title: actions.0.title, icon: actions.0.icon, fill: true) {
                            if stage == .dizain { askAI = true } else { actions.0.run() }
                        }
                        MaketButton(title: actions.1.title, icon: actions.1.icon, primary: false, action: actions.1.run)
                    }
                    .padding(.horizontal, 16).padding(.bottom, 8)
                }
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen(stage.title)
        .navigationDestination(item: $route) { MaketRouteScreen(route: $0) }
        .onChange(of: route) { _, next in if next == .export { route = nil; export = true } }
        .sheet(isPresented: $export) { ExportSendSheet(planID: nil) }
        .modifier(FeatureLauncher(open: $launch, watch: $watch))
        .sheet(isPresented: $askAI) {
            MaketAIPriceSheet(title: "Примерить другой стиль", subtitle: "ИИ нарисует комнату по вашему плану и фото",
                              asset: "i3d_photo_design", rooms: store.floorPlans.map { $0.name.tr }) {
                open("roomDesign")
            } free: {
                openStudio()
            }
            .presentationDetents([.large])
        }
    }

    // MARK: Подписи этапа на макете

    private func captions(_ path: MaketPath) -> [UUID: String] {
        var out: [UUID: String] = [:]
        switch stage {
        case .obmer:
            for plan in store.floorPlans { out[plan.id] = Units.area(plan.area, digits: 1) }
        case .dizain:
            for plan in store.floorPlans { out[plan.id] = plan.proposals.isEmpty ? "без дизайна".tr : "дизайн готов".tr }
        case .smeta:
            guard path.planned > 0, path.area > 0 else { break }
            for plan in store.floorPlans {
                out[plan.id] = "≈ " + LiveHomeMoney.short(path.planned * plan.area / path.area)
            }
        default: break
        }
        return out
    }

    // MARK: Заголовок этапа

    private func header(_ path: MaketPath) -> some View {
        HStack(spacing: 14) {
            MaketIcon(asset: stage.asset, symbol: stage.symbol, size: 64)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: "\(stage.number) · " + stage.title.tr).font(.title.weight(.heavy)).foregroundStyle(Theme.ink)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Text(path.detail(stage)).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(2)
            }
            Spacer(minLength: 4)
            if path.isDone(stage) {
                MaketStatusPill(title: "готово", status: .done)
            } else if path.current == stage {
                MaketStatusPill(title: "сейчас", status: .progress)
            } else {
                MaketStatusPill(title: "ждёт", status: .idle)
            }
        }
    }

    // MARK: Итог этапа

    @ViewBuilder private func summary(_ path: MaketPath) -> some View {
        if store.floorPlans.isEmpty && stage != .obmer {
            MaketStateView(kind: .empty) {
                AppNavigator.shared.open(.scanRoom)
            } secondary: { route = .manualRoom }
        } else {
            switch stage {
            case .obmer: obmerCard(path)
            case .dizain: dizainCard(path)
            case .smeta: smetaCard(path)
            case .zakupka: zakupkaCard(path)
            case .remont: remontCard(path)
            case .priemka: priemkaCard(path)
            }
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .softCard(radius: 26)
    }

    private func line(_ title: String, _ value: String, dot: Color? = nil) -> some View {
        HStack(spacing: 10) {
            if let dot { RoundedRectangle(cornerRadius: 4).fill(dot).frame(width: 16, height: 16) }
            Text(title).font(.body).foregroundStyle(Theme.ink).lineLimit(1)
            Spacer(minLength: 6)
            Text(value).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
        }
    }

    private func obmerCard(_ path: MaketPath) -> some View {
        card {
            Button { route = .measure } label: {
                HStack {
                    Text("Комнаты и площади").font(.subheadline).foregroundStyle(Theme.muted)
                    Spacer()
                    Text("Обмер").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.accent)
                }
            }
            .buttonStyle(.plain)
            Text(path.rooms > 0 ? Units.area(path.area, digits: 1) : "—").font(.largeTitle.weight(.heavy)).foregroundStyle(Theme.ink)
            ForEach(store.floorPlans.sorted { $0.createdAt < $1.createdAt }) { plan in
                line(plan.name.tr + (plan.source == .lidar ? " · LiDAR" : ""), Units.area(plan.area, digits: 1))
                Divider().overlay(Theme.hairline)
            }
        }
    }

    private func dizainCard(_ path: MaketPath) -> some View {
        card {
            Text("Дизайн по комнатам").font(.subheadline).foregroundStyle(Theme.muted)
            ForEach(store.floorPlans.sorted { $0.createdAt < $1.createdAt }) { plan in
                Button { route = .room(plan.id) } label: {
                    HStack(spacing: 12) {
                        MaketRoomThumb(planID: plan.id, size: 48)
                        Text(plan.name.tr).font(.body).foregroundStyle(Theme.ink).lineLimit(1)
                        Spacer(minLength: 6)
                        if plan.proposals.isEmpty {
                            Text("нет").font(.subheadline).foregroundStyle(Theme.muted)
                        } else {
                            MaketStatusPill(title: "готово", status: .done)
                        }
                    }
                }
                .buttonStyle(PremiumPressStyle())
            }
            HStack(spacing: 10) {
                Image(systemName: "sparkles").foregroundStyle(Theme.assistant)
                Text("Цену ИИ видно до запуска — без сюрпризов").font(.footnote).foregroundStyle(Theme.muted)
            }
        }
    }

    private func smetaCard(_ path: MaketPath) -> some View {
        let items = store.budgetItems.filter { $0.included && $0.planned > 0 }.sorted { $0.planned > $1.planned }
        let top = Array(items.prefix(3))
        let rest = items.dropFirst(3).reduce(0) { $0 + $1.planned }
        let colors: [Color] = [Theme.fill, Theme.inkSecondary, Theme.faint, Theme.track]
        return card {
            HStack {
                Text("Итого по смете").font(.subheadline).foregroundStyle(Theme.muted)
                Spacer()
                if path.spent > 0 {
                    Text(String(format: "потрачено %@".tr, LiveHomeMoney.short(path.spent))).font(.footnote.weight(.semibold))
                        .foregroundStyle(path.spent > path.planned ? Theme.danger : Theme.accent)
                }
            }
            Text(path.planned > 0 ? LiveHomeMoney.short(path.planned) : "—").font(.largeTitle.weight(.heavy)).foregroundStyle(Theme.ink)
            if path.planned > 0 {
                GeometryReader { proxy in
                    HStack(spacing: 3) {
                        ForEach(Array(top.enumerated()), id: \.offset) { index, item in
                            MaketPlate().fill(colors[index]).frame(width: max(6, proxy.size.width * CGFloat(item.planned / path.planned) - 3))
                        }
                        if rest > 0 { MaketPlate().fill(colors[3]) }
                    }
                }
                .frame(height: 14)
                ForEach(Array(top.enumerated()), id: \.offset) { index, item in
                    line(item.title.tr, LiveHomeMoney.short(item.planned), dot: colors[index])
                }
                if rest > 0 { line("Остальное".tr, LiveHomeMoney.short(rest), dot: colors[3]) }
            } else {
                Text("Посчитайте смету по комнатам — цены города, работы и материалы").font(.subheadline).foregroundStyle(Theme.muted)
            }
        }
    }

    private func zakupkaCard(_ path: MaketPath) -> some View {
        let items = store.budgetItems.filter { $0.included && $0.planned > 0 }
        return card {
            Text("Закупка по смете").font(.subheadline).foregroundStyle(Theme.muted)
            Text(path.itemsPlanned > 0 ? "\(Int((path.progress(.zakupka) * 100).rounded())) %" : "—")
                .font(.largeTitle.weight(.heavy)).foregroundStyle(Theme.ink)
            ForEach(items) { item in
                HStack(spacing: 10) {
                    MaketStatusDot(status: item.actual > 0 ? .done : .idle, size: 20)
                    Text(item.title.tr).font(.body).foregroundStyle(Theme.ink).lineLimit(1)
                    Spacer(minLength: 6)
                    Text(item.actual > 0 ? LiveHomeMoney.short(item.actual) : LiveHomeMoney.short(item.planned))
                        .font(.subheadline).foregroundStyle(item.actual > 0 ? Theme.ink : Theme.muted)
                }
            }
            if items.isEmpty {
                Text("Список покупок соберётся из сметы — по мешкам и коробкам").font(.subheadline).foregroundStyle(Theme.muted)
            }
        }
    }

    private func remontCard(_ path: MaketPath) -> some View {
        let open = store.projectTasks.filter { $0.status != .done }.prefix(5)
        return card {
            Text("Ход ремонта").font(.subheadline).foregroundStyle(Theme.muted)
            Text(path.tasks > 0 ? "\(Int((path.progress(.remont) * 100).rounded())) %" : "—")
                .font(.largeTitle.weight(.heavy)).foregroundStyle(Theme.ink)
            if path.tasks > 0 { ProgressView(value: path.progress(.remont)) }
            ForEach(Array(open)) { task in
                HStack(spacing: 10) {
                    MaketStatusDot(status: task.status == .inProgress ? .progress : .idle, size: 20)
                    Text(task.title).font(.body).foregroundStyle(Theme.ink).lineLimit(1)
                    Spacer(minLength: 6)
                    if let due = task.dueDate {
                        Text(due.formatted(.dateTime.day().month(.abbreviated))).font(.subheadline).foregroundStyle(Theme.muted)
                    }
                }
            }
            if path.tasks == 0 {
                Text("Добавьте задачи мастерам — сроки, фото и оплата будут видны здесь").font(.subheadline).foregroundStyle(Theme.muted)
            }
        }
    }

    private func priemkaCard(_ path: MaketPath) -> some View {
        let rooms = MaketRoomInfo.all(plans: store.floorPlans, tasks: store.projectTasks)
        let accepted = rooms.filter { $0.status == .done }.count
        return card {
            Text("Приёмка по комнатам").font(.subheadline).foregroundStyle(Theme.muted)
            Text(String(format: "Принято: %lld из %lld".tr, accepted, rooms.count)).font(.title.weight(.heavy)).foregroundStyle(Theme.ink)
            ForEach(rooms) { room in
                HStack(spacing: 10) {
                    MaketStatusDot(status: room.status, size: 20)
                    Text(room.name).font(.body).foregroundStyle(Theme.ink).lineLimit(1)
                    Spacer(minLength: 6)
                    Text(room.statusTitle.tr).font(.subheadline).foregroundStyle(room.status.ink)
                }
            }
            Text("Ровность стен, плитка, проёмы — по нормам СП, с фото и актом").font(.footnote).foregroundStyle(Theme.muted)
        }
    }

    // MARK: Пульт

    private func open(_ id: String) { launch = ShowcaseItem.all.first { $0.id == id } }

    private func openStudio() {
        let plan = store.floorPlans.max { ($0.editedAt ?? $0.createdAt) < ($1.editedAt ?? $1.createdAt) }
        guard let plan else { AssistantBus.shared.openStudio(demo: true, mode: .inside); return }
        if let id = plan.apartmentID, store.apartments.contains(where: { $0.id == id }) {
            AssistantBus.shared.openStudio(apartmentID: id, mode: .inside)
        } else {
            AssistantBus.shared.openStudio(planID: plan.id, mode: .inside)
        }
    }
}

// MARK: - Восемь состояний экранов
// Пусто, загрузка, нет сети, цена ИИ, мало кредитов, ИИ выключен, нет доступа к камере, пример. На каждом — следующий шаг.

enum MaketStateKind {
    case empty, loading, offline, aiOff, camera

    var asset: String {
        switch self {
        case .empty: return "i3d_scan"
        case .loading: return "i3d_apartment"
        case .offline: return "i3d_box"
        case .aiOff: return "i3d_ai"
        case .camera: return "i3d_scan"
        }
    }

    /// Русские ключи: заголовок, текст, главная и запасная кнопки.
    var title: String {
        switch self {
        case .empty: return "Здесь будет ваша квартира"
        case .loading: return "Собираем макет…"
        case .offline: return "Нет сети"
        case .aiOff: return "ИИ выключен"
        case .camera: return "Нет доступа к камере"
        }
    }

    var text: String {
        switch self {
        case .empty: return "Снимите комнаты камерой — макет и план соберутся сами"
        case .loading: return "Стены, окна и двери встают на места. Обычно это меньше минуты."
        case .offline: return "Всё сохранено на iPhone. Обмер, смета и задачи работают и без интернета; ИИ и цены обновятся, когда связь вернётся."
        case .aiOff: return "Вы не дали согласия на передачу данных ИИ‑сервисам. Без ИИ работают обмер, смета, готовые стили и 3D‑студия."
        case .camera: return "Чтобы снять комнату, разрешите доступ к камере в Настройках. Или введите размеры рулеткой — это бесплатно."
        }
    }

    var primary: String {
        switch self {
        case .empty: return "Скан камерой"
        case .loading: return "Скрыть"
        case .offline: return "Повторить"
        case .aiOff: return "Включить ИИ"
        case .camera: return "Открыть Настройки"
        }
    }

    var secondary: String? {
        switch self {
        case .empty: return "Ввести размеры"
        case .loading: return nil
        case .offline: return "Работать без сети"
        case .aiOff: return "Готовые стили"
        case .camera: return "Ввести размеры"
        }
    }
}

/// Состояние экрана: иконка на гипсе, заголовок, пояснение, одна главная кнопка и одна запасная.
struct MaketStateView: View {
    let kind: MaketStateKind
    var primary: () -> Void
    var secondary: () -> Void = {}

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                MaketIcon(asset: kind.asset, symbol: "square", size: 96)
                if kind == .loading { ProgressView().tint(Theme.accent).offset(y: 62) }
                if kind == .offline || kind == .camera || kind == .aiOff {
                    Image(systemName: kind == .offline ? "wifi.slash" : (kind == .camera ? "camera.fill" : "sparkles"))
                        .font(.footnote.weight(.bold)).foregroundStyle(kind == .aiOff ? Theme.onAccent : Theme.onStatus)
                        .frame(width: 30, height: 30)
                        .background(kind == .aiOff ? Theme.fill : Theme.danger, in: MaketPlate())
                        .offset(x: 40, y: -40)
                }
            }
            .padding(.bottom, kind == .loading ? 20 : 0)
            Text(kind.title.tr).font(.title2.weight(.heavy)).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
            Text(kind.text.tr).font(.body).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 10) {
                MaketButton(title: kind.primary, fill: true, action: primary)
                if let second = kind.secondary { MaketButton(title: second, primary: false, fill: true, action: secondary) }
            }
            .padding(.top, 4)
        }
        .padding(22)
        .frame(maxWidth: .infinity)
        .softCard(radius: 28)
    }
}

// MARK: Нет сети

@MainActor final class MaketNetwork: ObservableObject {
    static let shared = MaketNetwork()
    @Published private(set) var online = true
    private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let up = path.status == .satisfied
            Task { @MainActor in if self?.online != up { self?.online = up } }
        }
        monitor.start(queue: DispatchQueue(label: "maket.network"))
    }
}

/// Полоска «Нет сети»: что работает без интернета.
struct MaketOfflineBanner: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "wifi.slash").font(.headline).foregroundStyle(Theme.warning)
                .frame(width: 40, height: 40).background(Theme.progressFill.opacity(0.14), in: MaketPlate())
            VStack(alignment: .leading, spacing: 2) {
                Text("Нет сети").font(.headline).foregroundStyle(Theme.ink)
                Text("Всё сохранится. ИИ и цены — когда связь вернётся.").font(.footnote).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .softCard(radius: 20)
        .accessibilityElement(children: .combine)
    }
}

// MARK: Цена ИИ и мало кредитов

/// Лист перед платным действием ИИ: что сделает, цена до нажатия и остаток после; не хватает — «Пополнить»
/// и бесплатная замена. ИИ выключен — «Включить ИИ».
struct MaketAIPriceSheet: View {
    /// Русские ключи.
    let title: String
    let subtitle: String
    var asset = "i3d_ai"
    var rooms: [String] = []
    /// Ключ цены в BillingCenter (`credits(for:)`).
    var priceKind = "imageEdit"
    var run: () -> Void
    var free: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var consent = AIConsent.shared
    @State private var topUp = false
    @State private var settings = false

    private var price: Int? { billing.credits(for: priceKind) }
    private var balance: Int? { billing.me?.credits }
    private var aiOff: Bool { consent.record?.granted == false }
    private var short: Int? {
        guard let price, let balance, balance < price else { return nil }
        return price - balance
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 14) {
                        MaketIcon(asset: asset, symbol: "sparkles", size: 72)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(title.tr).font(.title2.weight(.heavy)).foregroundStyle(Theme.ink)
                            Text(subtitle.tr).font(.subheadline).foregroundStyle(Theme.muted)
                        }
                    }
                    if !rooms.isEmpty {
                        HStack(spacing: 10) {
                            Image(systemName: "square.split.2x2").foregroundStyle(Theme.ink)
                            Text(rooms.prefix(4).joined(separator: ", ")).font(.body).foregroundStyle(Theme.ink).lineLimit(1)
                        }
                        Divider().overlay(Theme.hairline)
                    }
                    if aiOff {
                        MaketStateView(kind: .aiOff) { settings = true } secondary: { dismiss(); free() }
                    } else {
                        priceBox
                        if short != nil {
                            Button { dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { free() } } label: {
                                MaketRow(asset: "i3d_finish", symbol: "sofa", title: "Бесплатно: готовые стили".tr,
                                         subtitle: "без ИИ · сразу на вашем макете".tr) {
                                    Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
                                }
                                .padding(.horizontal, 14).softCard(radius: 22)
                            }
                            .buttonStyle(PremiumCardPressStyle())
                        }
                        HStack(spacing: 8) {
                            Image(systemName: "clock").foregroundStyle(Theme.muted)
                            Text((short != nil ? "После пополнения вернём сюда — выбор сохранится." : "Около минуты · с пометкой «Сделано ИИ»").tr)
                                .font(.footnote).foregroundStyle(Theme.muted)
                        }
                    }
                }
                .padding(20)
            }
            .safeAreaInset(edge: .bottom) {
                if !aiOff {
                    HStack(spacing: 10) {
                        if short != nil {
                            MaketButton(title: "Пополнить", icon: "plus", fill: true) { topUp = true }
                        } else {
                            MaketButton(title: runTitle, icon: "sparkles", fill: true) {
                                dismiss()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { run() }
                            }
                        }
                        MaketButton(title: "Отменить", primary: false) { dismiss() }
                    }
                    .padding(.horizontal, 20).padding(.bottom, 8)
                }
            }
            .background { MeshBackground() }
            .navigationDestination(isPresented: $topUp) { BillingView() }
            .navigationDestination(isPresented: $settings) { AIConsentSettingsView() }
        }
        .task { await billing.refresh() }
    }

    private var runTitle: String {
        guard let price else { return "Сделать".tr }
        return String(format: "Сделать · %@".tr, CreditsText.count(price))
    }

    private var priceBox: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text((short != nil ? "Нужно" : "Цена").tr).font(.subheadline).foregroundStyle(Theme.muted)
                Text(MaketPriceTag.words(price))
                    .font(.largeTitle.weight(.heavy)).foregroundStyle(Theme.assistant)
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
            Rectangle().fill(Theme.stroke).frame(width: 1, height: 56)
            VStack(alignment: .leading, spacing: 4) {
                if let balance {
                    Text(String(format: "У вас %@".tr, CreditsText.count(balance))).font(.headline).foregroundStyle(Theme.ink)
                    if let short {
                        Label(String(format: "не хватает %@".tr, CreditsText.count(short)), systemImage: "wallet.pass")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger)
                    } else if let price {
                        Text(String(format: "после — останется %lld".tr, balance - price)).font(.subheadline).foregroundStyle(Theme.muted)
                    }
                } else {
                    Text("Баланс загружается…").font(.subheadline).foregroundStyle(Theme.muted)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }
}

// MARK: Нет доступа к камере

@MainActor enum MaketCamera {
    /// Камера запрещена или ограничена — скан не откроется.
    static var blocked: Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        return status == .denied || status == .restricted
    }

    /// Доступ ещё не спрашивали — сначала объясняем зачем (один раз, с обходом «Не сейчас»).
    static var needsPrimer: Bool { AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined }
    /// Перед сканом нужен экран камеры: объяснение или «Камера выключена».
    static var gate: Bool { blocked || needsPrimer }

    /// Что откроем, когда камеру разрешат: скан, рулетка, дом снаружи.
    static var wish = AppPlace.scanRoom

    /// Имя того, что откроем, — как на плитке. Русский ключ.
    static var wishTitle: String {
        switch wish {
        case .ruler: return "Рулетка"
        case .area: return "Площадь"
        case .outlineFloor: return "Обвести пол камерой"
        case .houseOutside: return "Дом снаружи"
        default: return "Скан комнаты"
        }
    }

    /// Приложение снова на экране: камеру разрешили — открыть обещанное. iOS могла закрыть приложение, пока человек был в «Настройках».
    static func resume() {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized, let place = ReturnPlace.take() else { return }
        AppNavigator.shared.go(place)
    }

    /// В «Настройки» — с памятью, откуда ушли: iOS после смены доступа обычно закрывает приложение (`ReturnPlace`).
    static func openSettings(from place: AppPlace? = nil) {
        ReturnPlace.save(place ?? wish)
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
}

/// Скан комнаты, а если камера запрещена — экран «Нужен доступ к камере» с настройками и вводом размеров.
/// Вернулись из Настроек с доступом — скан начинается сам.
struct MaketScanGate: ViewModifier {
    @Binding var blocked: Bool
    var manual: () -> Void
    var scan: () -> Void = {}

    func body(content: Content) -> some View {
        content.fullScreenCover(isPresented: $blocked) {
            MaketCameraView(close: { blocked = false }, manual: {
                blocked = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { manual() }
            }, granted: {
                blocked = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { scan() }
            })
        }
    }
}

/// «Нужен доступ к камере»: зачем камера, как включить в три касания, «Открыть настройки» и «Ввести размеры вручную».
struct MaketCameraView: View {
    var close: () -> Void
    var manual: () -> Void
    var granted: () -> Void

    @State private var primer = MaketCamera.needsPrimer

    var body: some View {
        if primer { primerBody } else { deniedBody }
    }

    /// «Камера — для скана и фото»: зачем, что будет со снимками; спрашиваем один раз.
    private var primerBody: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image("onb-room3d").resizable().scaledToFill()
                .frame(maxWidth: .infinity).frame(height: 260).clipped()
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .shadow(color: Theme.cardShadow, radius: 12, x: 0, y: 6)
            Text("Камера — для скана и фото").font(.largeTitle.weight(.heavy)).foregroundStyle(Theme.ink)
            VStack(alignment: .leading, spacing: 12) {
                Label("Скан комнаты за 2 минуты", systemImage: "viewfinder")
                Label("Фото до и после — к этапам", systemImage: "camera")
                Label("Чеки по QR — в траты", systemImage: "doc.text")
            }
            .font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
            Text("Снимки остаются в вашем объекте. Спросим один раз.").font(.subheadline).foregroundStyle(Theme.muted)
            Spacer(minLength: 0)
            MaketButton(title: "Разрешить камеру", icon: "camera", fill: true) {
                AVCaptureDevice.requestAccess(for: .video) { ok in
                    DispatchQueue.main.async {
                        if ok { granted() } else { primer = false }
                    }
                }
            }
            Button("Не сейчас") { close() }
                .font(.headline).foregroundStyle(Theme.muted).frame(maxWidth: .infinity)
        }
        .padding(20)
        .background { MeshBackground() }
    }

    private var deniedBody: some View {
        ScrollView {
            VStack(spacing: 18) {
                ZStack {
                    Text(MaketCamera.wishTitle.tr).font(.headline).foregroundStyle(Theme.ink)
                    HStack {
                        Button { close() } label: {
                            Image(systemName: "xmark").font(.headline.weight(.bold)).foregroundStyle(Theme.ink)
                                .frame(width: 48, height: 48).glassPanel(in: MaketPlate(), chip: true)
                                .shadow(color: Theme.cardShadow, radius: 8, x: 0, y: 4)
                        }
                        .accessibilityLabel(Text("Закрыть"))
                        Spacer()
                    }
                }
                MaketIcon(asset: "i3d_scan", symbol: "viewfinder", size: 140)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "video.slash.fill").font(.title3.weight(.bold)).foregroundStyle(Theme.onStatus)
                            .frame(width: 54, height: 54).background(Theme.danger, in: MaketPlate())
                            .overlay(MaketPlate().strokeBorder(Theme.background, lineWidth: 4))
                            .offset(x: 14, y: 14)
                    }
                    .padding(.vertical, 10)
                Text("Нужен доступ к камере").font(.title.weight(.heavy)).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
                Text("Камера снимает комнату, а мы собираем из снимков 3D‑макет и план. Сейчас доступ выключен.")
                    .font(.body).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Как включить — 3 касания").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                        .padding(.bottom, 6)
                    step(1, symbol: "gearshape.fill", title: "Настройки".tr)
                    Divider().overlay(Theme.hairline)
                    step(2, symbol: "app.fill", title: Brand.name)
                    Divider().overlay(Theme.hairline)
                    step(3, symbol: "camera.fill", title: "Камера".tr, toggle: true)
                }
                .padding(18)
                .softCard(radius: 26)
                Text(String(format: "Вернётесь — откроем «%@»".tr, MaketCamera.wishTitle.tr)).font(.subheadline).foregroundStyle(Theme.muted)
                MaketButton(title: "Открыть настройки", icon: "gearshape", fill: true) { MaketCamera.openSettings() }
                MaketButton(title: "По размерам", icon: "ruler", primary: false, fill: true, action: manual)
            }
            .padding(20)
        }
        .background { MeshBackground() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            if AVCaptureDevice.authorizationStatus(for: .video) == .authorized { granted() }
        }
    }

    private func step(_ number: Int, symbol: String, title: String, toggle: Bool = false) -> some View {
        HStack(spacing: 14) {
            Text(verbatim: "\(number)").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                .frame(width: 30, height: 30).background(Theme.panelRaised, in: MaketPlate())
            Image(systemName: symbol).font(.headline).foregroundStyle(Theme.ink)
                .frame(width: 40, height: 40).background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text(title).font(.headline).foregroundStyle(Theme.ink)
            Spacer()
            if toggle {
                MaketPlate().fill(Theme.success).frame(width: 52, height: 32)
                    .overlay(alignment: .trailing) { Circle().fill(Color.white).frame(width: 28, height: 28).padding(2) }
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Пример «Дом в соснах»

/// Пример «Дом в соснах» в виде объекта: тот же экран с макетом, путём и комнатами — нажимать можно всё, своё не
/// меняется. Снизу — «Создать свой объект».
struct MaketDemoObjectView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @State private var selected: UUID?
    @State private var threeD = true
    @State private var walk = false
    @State private var estimate = false
    @State private var newObject = false
    @State private var newName = ""

    private let apartment = DemoVilla.apartment()

    /// Путь примера: ремонт идёт, шаг 5 из 6.
    private var path: MaketPath {
        var path = MaketPath()
        path.rooms = apartment.rooms.count
        path.area = apartment.area
        path.designs = apartment.rooms.count
        path.planned = 9_400_000
        path.spent = 6_100_000
        path.itemsPlanned = 8
        path.itemsBought = 8
        path.tasks = 24
        path.tasksDone = 11
        path.milestonesDone = ["brief", "estimate", "site", "contract"]
        return path
    }

    private var rooms: [MaketRoomInfo] {
        apartment.rooms.enumerated().map { index, plan -> MaketRoomInfo in
            let pair: (MaketStatus, String) = index % 4 == 0 ? (.done, "готово") : (index % 4 == 1 ? (.progress, "в работе") : (.idle, "не начато"))
            return MaketRoomInfo(id: plan.id, name: plan.name.tr, area: plan.area, status: pair.0, statusTitle: pair.1)
        }
    }

    @State private var pane: Int? = nil

    var body: some View {
        let path = self.path
        let layout = MaketLayout(plans: apartment.rooms)
        GeometryReader { geo in
            let sheet: CGFloat = pane == nil ? 190 : geo.size.height * 0.55
            ZStack(alignment: .top) {
                MeshBackground()
                MaketModelView(layout: layout, rooms: rooms, threeD: threeD, selected: $selected, compactChips: true,
                               insets: EdgeInsets(top: 200, leading: 12, bottom: sheet + 70, trailing: 84))
                    .ignoresSafeArea(edges: .bottom)
                VStack(spacing: 12) {
                    MaketTopBar(title: DemoVilla.name.tr,
                                subtitle: String(format: "Пример · этаж 1 · %lld комнат".tr, layout.rooms.count), back: { dismiss() }) {
                        Button { estimate = true } label: { Label("Смета примера", systemImage: "doc.text") }
                        Button { walk = true } label: { Label("Прогулка", systemImage: "figure.walk") }
                        Button { adopt() } label: { Label("Сделать своим", systemImage: "square.and.arrow.down") }
                        Button { newObject = true } label: { Label("Создать свой объект", systemImage: "plus") }
                    }
                    // Плашка «Пример»: постоянно видно, что изменения не сохранятся, и как выйти.
                    HStack(spacing: 10) {
                        Label("Пример · изменения не сохранятся", systemImage: "play.fill")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.background)
                        Spacer(minLength: 4)
                        Button("Выйти") { dismiss() }
                            .font(.subheadline.weight(.bold)).foregroundStyle(Theme.background)
                            .padding(.horizontal, 13).frame(height: 30)
                            .background(Theme.background.opacity(0.16), in: MaketPlate())
                    }
                    .padding(.leading, 14).padding(.trailing, 5)
                    .frame(height: 40)
                    .background(Theme.ink, in: MaketPlate())
                    MaketSegments(selection: $threeD, items: [(false, "2D", nil), (true, "3D", "cube")])
                }
                .padding(.horizontal, 16).padding(.top, 4)
            }
            .overlay(alignment: .trailing) {
                if pane == nil {
                    MaketToolColumn(items: [
                        MaketToolItem(id: "walk", title: "Прогулка", symbol: "figure.walk") { walk = true },
                        MaketToolItem(id: "estimate", title: "Смета", symbol: "doc.text") { estimate = true },
                        MaketToolItem(id: "studio", title: "Слои", symbol: "square.3.layers.3d") { MaketDemo.open() },
                        MaketToolItem(id: "edit", title: "Править", symbol: "pencil") { MaketDemo.open() }
                    ])
                    .padding(.trailing, 12).padding(.top, 60)
                }
            }
            .overlay(alignment: .bottom) {
                VStack(alignment: .trailing, spacing: 12) {
                    if pane == nil { NikaCapsule().padding(.trailing, 16) }
                    VStack(spacing: 0) {
                        MaketPlate().fill(Theme.stroke).frame(width: 36, height: 5).padding(.top, 8).padding(.bottom, 10)
                        HStack(spacing: 12) {
                            MaketIcon(asset: "i3d_ai", symbol: "sparkles", size: 48)
                            VStack(alignment: .leading, spacing: 3) {
                                Label("Тур по примеру · 2 мин", systemImage: "play.fill")
                                    .font(.footnote.weight(.bold)).foregroundStyle(Theme.accentDeep)
                                Text("Ника всё покажет").font(.headline).foregroundStyle(Theme.ink)
                            }
                            Spacer(minLength: 6)
                            MaketButton(title: "Начать") { walk = true }
                        }
                        .padding(.horizontal, 16).padding(.bottom, 12)
                        Divider().overlay(Theme.hairline)
                        HStack(spacing: 2) {
                            MaketSheetTab(title: "Этапы", symbol: "point.topleft.down.to.point.bottomright.curvepath", on: pane == 0) { withAnimation { pane = pane == 0 ? nil : 0 } }
                            MaketSheetTab(title: "Комнаты", symbol: "square.split.2x2", on: pane == 1) { withAnimation { pane = pane == 1 ? nil : 1 } }
                            MaketSheetTab(title: "Деньги", symbol: "banknote", on: false) { estimate = true }
                            MaketSheetTab(title: "Свой объект", symbol: "plus.square", on: false) { newObject = true }
                        }
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        if pane != nil {
                            ScrollView {
                                if pane == 0 { demoStages(path) } else { demoRooms }
                            }
                            .scrollIndicators(.hidden)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(height: sheet, alignment: .top)
                    .maketSheet()
                }
            }
            .animation(.spring(response: 0.42, dampingFraction: 0.86), value: pane)
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Пример «Дом в соснах»")
        .fullScreenCover(isPresented: $walk) { WalkHouseView.any(DemoContent.apartment()) }
        .sheet(isPresented: $estimate) { PinesEstimateSheet() }
        .alert("Новый объект", isPresented: $newObject) {
            TextField("Например, дача", text: $newName)
            Button("Создать") {
                store.createProject(name: newName, address: "")
                newName = ""
                dismiss()
            }
            Button("Отмена", role: .cancel) { newName = "" }
        }
    }

    /// Комнаты примера — копией в свой объект: их можно менять.
    private func adopt() {
        Haptics.success()
        open(.apartment(store.adoptExample()))
    }

    private func demoStages(_ path: MaketPath) -> some View {
        VStack(spacing: 0) {
            ForEach(MaketStage.allCases) { stage in
                HStack(spacing: 12) {
                    MaketIcon(asset: stage.asset, symbol: stage.symbol, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "\(stage.number) · " + stage.title.tr).font(.headline).foregroundStyle(Theme.ink)
                        Text(path.detail(stage)).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if path.isDone(stage) {
                        Image(systemName: "checkmark").font(.caption.weight(.heavy)).foregroundStyle(Theme.accentDeep)
                            .frame(width: 28, height: 28).background(Theme.accentTint, in: MaketPlate())
                    } else if path.current == stage {
                        Text("сейчас").font(.footnote.weight(.bold)).foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 10).padding(.vertical, 5).background(Theme.fill, in: MaketPlate())
                    }
                }
                .padding(.vertical, 8)
            }
        }
        .padding(16)
    }

    private var demoRooms: some View {
        VStack(spacing: 0) {
            ForEach(rooms) { room in
                Button { withAnimation(.snappy) { selected = room.id; pane = nil } } label: {
                    HStack(spacing: 10) {
                        MaketStatusDot(status: room.status, size: 22)
                        Text(room.name).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                        Spacer()
                        Text(Units.area(room.area, digits: 1)).font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
    }
}

/// Экран «Нужен доступ к камере» переходом (из этапов и объекта).
struct MaketCameraScreen: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var manual = false

    var body: some View {
        MaketCameraView(close: { RoomRetaking.shared.stop(); dismiss() }, manual: { RoomRetaking.shared.stop(); ReturnPlace.forget(); manual = true }, granted: {
            dismiss()
            ReturnPlace.forget()
            let place = MaketCamera.wish
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { AppNavigator.shared.open(place) }
        })
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .navigationDestination(isPresented: $manual) { MaketManualRoomView() }
    }
}
