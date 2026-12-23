import SwiftUI
import UniformTypeIdentifiers
import UIKit
import PhotosUI
import Photos

struct CalculatorsView: View {
    @State private var search = ""

    var body: some View {
        ScrollView {
            CalculatorsContent(search: search)
                .padding(20)
                .readableWidth()
        }
        .scrollDismissesKeyboard(.immediately)
        .screenBackground()
        .searchable(text: $search, prompt: Text("Бетон, плитка, забор…"))
        .navigationTitle("Смета").helperScreen("Смета").featureIntro(.calculators)
        .navigationBarTitleDisplayMode(.large)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { ProfileAvatarButton(size: 36) } }
    }
}

/// Содержимое «Сметы» без своей прокрутки и шапки: экран «Смета» и раздел «Смета» вкладки «Деньги».
/// Поиск (`search`) ведёт экран, в который вложено содержимое.
struct CalculatorsContent: View {
    @EnvironmentObject private var store: AppStore
    let search: String
    /// Подпись «Цены: город» прижата к большому заголовку экрана; во вкладке «Деньги» над ней переключатель разделов.
    var tucksCaption = true
    @State private var openHouse = false
    @State private var openApartment = false
    @State private var openHistory = false
    @State private var pinesExample = false

    private var filtered: [CalculationKind] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return CalculationKind.allCases.filter {
            query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.summary.localizedCaseInsensitiveContains(query) || $0.category.title.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            // Пока ищут — только результаты поиска, без крупных карточек.
            if search.isEmpty {
                Text(String(format: "Цены: %@ · материалы, работы и техника".tr, store.projectCity))
                    .captionStyle()
                    .padding(.top, tucksCaption ? -14 : 0)
                if store.objectKind.inBuilding {
                    apartmentHero.appearStagger(index: 0)
                    houseHero.appearStagger(index: 1)
                } else {
                    houseHero.appearStagger(index: 0)
                    apartmentHero.appearStagger(index: 1)
                }
                toolsGrid.appearStagger(index: 2)
                recentSection
            }
            calculatorGroups
            if filtered.isEmpty { MaketEmptyState.nothingFound(search) }
            InfoNote(text: "Объёмы и цены предварительные. Конструкции и нагрузки проверяются по проекту.")
        }
        .navigationDestination(isPresented: $openHouse) { HouseEstimateParamsView() }
        .navigationDestination(isPresented: $openApartment) { ApartmentEstimateHubView() }
        .navigationDestination(isPresented: $openHistory) { CalculationHistoryView() }
        .sheet(isPresented: $pinesExample) { PinesEstimateSheet() }
    }

    /// «Смета дома» — большой герой с рендером примера «Дом в соснах».
    private var houseHero: some View {
        HeroImageCard(image: WowAssets.clear, title: "Смета дома",
                      subtitle: "Фундамент, коробка, кровля, инженерия и отделка — по ценам вашего города",
                      tag: "Пример: Дом в соснах", height: 286, actions: {
            HeroButton("Рассчитать", icon: "sparkles", primary: true) { openHouse = true }
            HeroButton("Пример", icon: "doc.text.image") { pinesExample = true }
        })
        .background {
            PinesShowcaseCarousel(captionPadding: EdgeInsets(top: 54, leading: 14, bottom: 0, trailing: 14))
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
        }
    }

    /// «Смета квартиры» — ремонт по дизайн‑проекту комнат.
    private var apartmentHero: some View {
        Button { Haptics.tap(); openApartment = true } label: {
            HStack(spacing: 16) {
                GradientIconTile("sofa.fill", palette: .violet, size: 58)
                VStack(alignment: .leading, spacing: 5) {
                    Text("Смета квартиры").font(.title3.weight(.heavy)).tracking(-0.4).foregroundStyle(.white)
                    Text("Ремонт по дизайну комнат: материалы и работы по рыночным ценам").font(.footnote.weight(.medium))
                        .foregroundStyle(.white.opacity(0.82)).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(.white.opacity(0.85))
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.heroGradient, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.goldHairline, lineWidth: 0.8))
            .shadow(color: Theme.raisedShadow, radius: 20, x: 0, y: 12)
        }
        .buttonStyle(PremiumCardPressStyle())
    }

    private var toolsGrid: some View {
        LazyVGrid(columns: AdaptiveGrid.tiles, spacing: 12) {
            NavigationLink { DocEstimateHubView() } label: {
                CompactEstimateCard(icon: "doc.text.magnifyingglass", title: "Смета по документам", caption: "Чертежи, ТЗ или готовая смета — расчёт ИИ‑сметчиками", palette: .blue, priceKind: "smeta")
            }
            NavigationLink { FullEstimateHubView() } label: {
                CompactEstimateCard(icon: "house.and.flag.fill", title: "Полная смета объекта", caption: "Дом, навес, ангар, забор — с техникой и доставкой", palette: .green)
            }
            NavigationLink { CalculationHistoryView() } label: {
                CompactEstimateCard(icon: "clock.arrow.circlepath", title: "Мои расчёты", caption: store.calculations.isEmpty ? "Пока пусто" : String(format: "Сохранено: %lld".tr, store.calculations.count), palette: .amber)
            }
            NavigationLink { PhotoCountView() } label: {
                CompactEstimateCard(icon: "camera.viewfinder", title: "Счёт по фото", caption: "Арматура, трубы, доски", palette: .pink, priceKind: "vision")
            }
            NavigationLink { WorksPriceListView() } label: {
                CompactEstimateCard(icon: "list.bullet.rectangle", title: "Прайс работ", caption: "Цены за работу, без материалов — и ваши цены", palette: .violet)
            }
        }
        .buttonStyle(PremiumCardPressStyle())
    }

    @ViewBuilder private var recentSection: some View {
        if !store.calculations.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader("Недавние расчёты", actionTitle: "Все") { openHistory = true }
                VStack(spacing: 0) {
                    ForEach(Array(store.calculations.prefix(3).enumerated()), id: \.element.id) { index, item in
                        NavigationLink { SavedCalculationView(item: item) } label: { RecentCalculationRow(item: item) }
                            .buttonStyle(.plain)
                        if index < min(3, store.calculations.count) - 1 { Divider().padding(.leading, 76) }
                    }
                }
                .softCard()
            }
        }
    }

    private var calculatorGroups: some View {
        ForEach(CalculationCategory.allCases) { category in
            let kinds = filtered.filter { $0.category == category }
            if !kinds.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        GradientIconTile(category.symbol, palette: category.palette, size: 30)
                        SectionHeader(category.title)
                    }
                    LazyVGrid(columns: AdaptiveGrid.tiles, spacing: 12) {
                        ForEach(Array(kinds.enumerated()), id: \.element.id) { index, kind in
                            NavigationLink { CalculatorView(kind: kind) } label: {
                                CalculatorTile(kind: kind, used: store.lastInputs[kind.rawValue] != nil)
                            }
                            .buttonStyle(TiltPressStyle(scale: 0.97, maxTilt: 5, haptic: true))
                            .appearStagger(index: index, step: 0.03)
                        }
                    }
                }
            }
        }
    }
}

extension CalculationCategory {
    /// Цвет объёмной плитки группы калькуляторов.
    var palette: IconPalette {
        switch self {
        case .foundation: return .slate
        case .walls: return .orange
        case .roof: return .blue
        case .finishing: return .violet
        case .outdoor: return .green
        }
    }
    var symbol: String {
        switch self {
        case .foundation: return "square.stack.3d.down.right.fill"
        case .walls: return "square.grid.3x3.fill"
        case .roof: return "house.fill"
        case .finishing: return "paintbrush.pointed.fill"
        case .outdoor: return "tree.fill"
        }
    }
}

/// Карточка калькулятора в сетке: объёмная плитка, название и что считает.
struct CalculatorTile: View {
    let kind: CalculationKind
    let used: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                GradientIconTile(kind.icon, palette: kind.category.palette, size: 46)
                Spacer(minLength: 0)
                if used {
                    Image(systemName: "clock.arrow.circlepath").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                        .accessibilityLabel("Есть сохранённые размеры")
                }
            }
            Text(kind.title.tr).font(.cardTitleSmall).foregroundStyle(Theme.ink).multilineTextAlignment(.leading).lineLimit(2)
            TileCaption(kind.summary, tint: kind.category.palette.ink, style: .card)
        }
        .frame(maxWidth: .infinity, minHeight: 138, alignment: .topLeading)
        .padding(14)
        .softCard(radius: 20)
        .tileScope("calc")
    }
}

struct CalculatorRow: View {
    let kind: CalculationKind
    let used: Bool
    var body: some View {
        HStack(spacing: 14) {
            GradientIconTile(kind.icon, palette: kind.category.palette, size: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(kind.title.tr).font(.cardTitleSmall).foregroundStyle(Theme.ink)
                TileCaption(kind.summary, tint: kind.category.palette.ink, style: .row)
            }
            Spacer(minLength: 0)
            if used { Image(systemName: "clock.arrow.circlepath").font(.caption).foregroundStyle(Theme.muted).accessibilityLabel("Есть сохранённые размеры") }
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.faint)
        }
        .padding(14)
        .softCard(radius: 20)
    }
}

/// Строка недавнего расчёта на корне «Сметы».
private struct RecentCalculationRow: View {
    let item: SavedCalculation
    var body: some View {
        HStack(spacing: 14) {
            GradientIconTile(item.kind.icon, palette: item.kind.category.palette, size: 46)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.kind.title.tr).font(.cardTitleSmall).foregroundStyle(Theme.ink).lineLimit(1)
                Text("\(item.object) · \(item.date.formatted(date: .abbreviated, time: .omitted))").font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 6)
            if let cost = item.result.cost {
                Text(CalculationEngine.money(cost)).font(.subheadline.weight(.bold)).monospacedDigit().foregroundStyle(Theme.ink)
            }
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.faint)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}

struct CompactEstimateCard: View {
    let icon: String
    let title: String
    let caption: String
    var palette: IconPalette = .green
    /// Ключ цены платной функции («smeta», «vision») — цена под подписью до нажатия; nil — без цены.
    var priceKind: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            GradientIconTile(icon, palette: palette, size: 46)
            Spacer(minLength: 2)
            Text(title.tr).font(.cardTitleSmall).foregroundStyle(Theme.ink).multilineTextAlignment(.leading).lineLimit(2)
            Text(caption.tr).font(.captionSmall).foregroundStyle(Theme.muted).multilineTextAlignment(.leading).lineLimit(2)
            if let priceKind { HubPriceCaption(kind: priceKind) }
        }
        .frame(maxWidth: .infinity, minHeight: 138, alignment: .topLeading)
        .padding(15)
        .softCard(radius: 20)
    }
}

/// «Смета квартиры»: комнаты с дизайном → смета по рыночным ценам; без дизайна → открыть в студии.
struct ApartmentEstimateHubView: View {
    @EnvironmentObject private var store: AppStore

    @State private var openingsOpen = false
    @State private var budgetMessage: String?
    /// «График работ» из блока «Что дальше».
    @State private var openSchedule = false

    private var designed: [FloorPlan] { store.floorPlans.filter { !$0.proposals.isEmpty } }
    private var plain: [FloorPlan] { store.floorPlans.filter { $0.proposals.isEmpty } }
    /// Все комнаты объекта с последним дизайном — как их считает смета студии.
    private var roomInputs: [(plan: FloorPlan, proposal: DesignProposal?)] {
        store.floorPlans.map { plan in (plan: plan, proposal: plan.proposals.last?.placed(in: plan)) }
    }

    var body: some View {
        let rooms = roomInputs
        let estimate = StudioEstimate.make(rooms, options: store.studioEstimateOptions())
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Смета квартиры").screenTitleStyle()
                    Text("Выберите комнату с дизайном — посчитаем материалы и работы по ценам магазинов и мастеров вашего города.").captionStyle()
                    PriceRegionChip()
                }
                if designed.isEmpty && plain.isEmpty {
                    emptyState
                }
                if !designed.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader("Комнаты с дизайном")
                        // Что будет по нажатию и сколько стоит — до нажатия (готовая смета комнаты открывается без нового списания).
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Нажмите комнату — найдём рыночные цены материалов и работ. Готовая смета открывается без новой оплаты.")
                                .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                            HubPriceCaption(kind: "priceEstimate25")
                        }
                        ForEach(Array(designed.enumerated()), id: \.element.id) { index, plan in
                            if let proposal = plan.proposals.last {
                                NavigationLink { MarketEstimateView(plan: plan, proposal: proposal) } label: {
                                    roomRow(plan, caption: "\(CalculationEngine.format((plan.netFloorArea * 10).rounded() / 10)) м² · \(proposal.title.tr)", symbol: "rublesign", palette: IconPalette.cycle(index))
                                }
                                .buttonStyle(PremiumCardPressStyle())
                                .appearStagger(index: index)
                            }
                        }
                    }
                }
                if !plain.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader("Без дизайна")
                        Text("Подберите отделку и мебель в студии — смета появится сама.").captionStyle()
                        ForEach(plain) { plan in
                            Button { Haptics.tap(); AssistantBus.shared.openStudio(planID: plan.id, mode: .inside) } label: {
                                roomRow(plan, caption: "\(CalculationEngine.format((plan.netFloorArea * 10).rounded() / 10)) м² · \("открыть в студии".tr)", symbol: "cube.fill", palette: .slate)
                            }
                            .buttonStyle(PremiumCardPressStyle())
                        }
                    }
                }
                if estimate.total > 0 { objectSummary(rooms, estimate: estimate) }
                ApartmentOpeningsCard()
                VStack(alignment: .leading, spacing: 12) {
                    SectionHeader("Отделка по калькуляторам")
                    LazyVGrid(columns: AdaptiveGrid.tiles, spacing: 12) {
                        ForEach(CalculationKind.allCases.filter { $0.category == .finishing }) { kind in
                            NavigationLink { CalculatorView(kind: kind) } label: {
                                CalculatorTile(kind: kind, used: store.lastInputs[kind.rawValue] != nil)
                            }
                            .buttonStyle(TiltPressStyle(scale: 0.97, maxTilt: 5, haptic: true))
                        }
                    }
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Смета квартиры").navigationBarTitleDisplayMode(.inline)
        .helperScreen("Смета квартиры")
        .navigationDestination(isPresented: $openSchedule) {
            WorkScheduleView(estimate: StudioEstimate.make(roomInputs, options: store.studioEstimateOptions()),
                             title: store.projectDisplayName, savesSettings: store.activeProjectID != nil)
        }
        .sheet(isPresented: $openingsOpen) { OpeningsListView(plans: store.floorPlans) }
        .alert("Бюджет проекта", isPresented: Binding(get: { budgetMessage != nil }, set: { if !$0 { budgetMessage = nil } })) {
            Button("Понятно") { budgetMessage = nil }
        } message: { Text(budgetMessage ?? "") }
    }

    /// Итоги по объекту: сумма, как считаем, проверка сметы, по комнатам и этапам, сравнение вариантов и перенос в бюджет.
    @ViewBuilder private func objectSummary(_ rooms: [(plan: FloorPlan, proposal: DesignProposal?)], estimate: StudioEstimate) -> some View {
        let priced = Set(estimate.lines.map(\.roomID))
        let area = store.floorPlans.filter { priced.contains($0.id) }.reduce(0) { $0 + $1.netFloorArea }
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Итоги по объекту")
            StudioEstimateTotalCard(estimate: estimate, area: area)
            EstimatePriceSettingsCard()
            EstimateHintsCard(rooms: rooms, estimate: estimate, openings: { openingsOpen = true })
            EstimateBreakdownCard(estimate: estimate, plans: store.floorPlans)
            TierCompareCard(rooms: rooms)
            // «Что дальше» по готовой смете: график работ и перенос в бюджет — с пояснением, что даёт каждый шаг.
            MaketNextSteps(nextSteps(estimate), prominent: false)
            Text("Ориентир 2026 по ценам вашего региона; ваши цены из «Моего прайса» — вместо ориентира. Материалы и мебель — по дизайну комнат.")
                .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func nextSteps(_ estimate: StudioEstimate) -> [MaketNextStep] {
        var steps: [MaketNextStep] = []
        if estimate.works > 0 {
            steps.append(MaketNextStep(symbol: "calendar", title: "График работ",
                                       detail: "Что за чем делать и сколько дней займёт каждый этап.") { openSchedule = true })
        }
        if store.activeProjectID != nil {
            steps.append(MaketNextStep(symbol: "chart.bar.doc.horizontal", title: "Перенести в бюджет объекта",
                                       detail: "Суммы сметы станут планом в «Деньгах» — будет видно перерасход.") {
                let count = store.applyStudioEstimateToBudget(estimate)
                Haptics.success()
                budgetMessage = String(format: "Бюджет обновлён, статей: %lld".tr, count)
            })
        }
        return steps
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 14) {
            GradientIconTile("viewfinder", palette: .blue, size: 58)
            Text("Пока нет комнат").font(.cardTitle).foregroundStyle(Theme.ink)
            Text("Снимите или нарисуйте комнату, подберите отделку — и смета посчитается по ценам вашего города.")
                .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            PrimaryButton(title: "Добавить комнату", icon: "plus") { AppNavigator.shared.open(.addRoom) }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }

    private func roomRow(_ plan: FloorPlan, caption: String, symbol: String, palette: IconPalette) -> some View {
        HStack(spacing: 14) {
            GradientIconTile(symbol, palette: palette, size: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(plan.name.tr).font(.cardTitleSmall).foregroundStyle(Theme.ink).lineLimit(1)
                Text(caption).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 6)
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.faint)
        }
        .padding(14)
        .softCard(radius: 20)
    }
}

/// «Окна и двери» в смете квартиры: сколько их, во что обходятся выбранные типы, сколько ещё без типа — и список с типом и ценой.
struct ApartmentOpeningsCard: View {
    @EnvironmentObject private var store: AppStore
    @State private var showList = false

    var body: some View {
        let plans = store.floorPlans
        let tally = OpeningTally(plans)
        if tally.total > 0 {
            let lines = OpeningCatalog.lines(for: plans, factor: store.objectLaborFactor)
            let windows = lines.filter { $0.group == "Окна" }.reduce(0) { $0 + $1.total }
            let doors = lines.filter { $0.group == "Двери" }.reduce(0) { $0 + $1.total }
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader("Окна и двери")
                Button { Haptics.tap(); showList = true } label: {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .top, spacing: 14) {
                            GradientIconTile("window.vertical.closed", palette: .blue, size: 48)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(String(format: "Окна: %lld шт · ≈ %@ · Двери: %lld шт · ≈ %@".tr, tally.windows, CalculationEngine.money(windows), tally.doors, CalculationEngine.money(doors)))
                                    .font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                                if tally.untyped > 0 {
                                    Text(String(format: "Без типа: окна — %lld, двери — %lld".tr, tally.untypedWindows, tally.untypedDoors))
                                        .font(.footnote.weight(.semibold)).foregroundStyle(Theme.danger)
                                }
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.faint)
                        }
                        Text("Металлопластиковое окно — это ПВХ‑профиль со стальным армированием. Тип и цену каждого окна и двери выберите в списке; там же — замер и мастера.")
                            .font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Text(OpeningCatalog.priceNote.tr).font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.leading)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .softCard(radius: 22)
                }
                .buttonStyle(PremiumCardPressStyle())
            }
            // Список сам открывает «Тип и цена» и сохраняет план комнаты в объект.
            .sheet(isPresented: $showList) { OpeningsListView(plans: store.floorPlans) }
        }
    }
}

// MARK: - Прайс работ и «Мой прайс»

/// «Цены: Воронеж, ориентир ×0,8» — откуда цены сметы; касание объясняет и даёт свой коэффициент и «Мой прайс».
struct PriceRegionChip: View {
    @EnvironmentObject private var store: AppStore
    @State private var explain = false

    var body: some View {
        let label = store.priceRegionLabel
        Button { Haptics.tap(); explain = true } label: {
            HStack(spacing: 6) {
                Image(systemName: "mappin.and.ellipse").font(.caption.weight(.bold))
                // Длинная подпись («Цены: ориентир по Москве, 2026», город с коэффициентом) переносится, а не обрезается.
                Text(label).lineLimit(2).minimumScaleFactor(0.9).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "info.circle").font(.caption)
            }
            .font(.footnote.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
            .padding(.horizontal, 11).padding(.vertical, 6).frame(minHeight: 30)
            .quietPlate(in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text("Как считаем цены в вашем городе".tr))
        .sheet(isPresented: $explain) { PriceRegionExplainer() }
    }
}

/// «Как считаем цены в вашем городе»: порядок цен, коэффициент региона, свой коэффициент и вход в «Мой прайс».
struct PriceRegionExplainer: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    /// Страницей (PlaceScreen): стек и «Назад» уже есть; листом — свой стек и «Готово».
    var embedded = false
    @State private var own = RegionPriceFactor.userOverride != nil
    @State private var value = RegionPriceFactor.userOverride ?? 1

    private var city: String { store.userRegion?.city ?? "" }
    private var table: Double { RegionPriceFactor.pair(regionName: store.userRegion?.region, city: store.userRegion?.city).labor }

    var body: some View {
        SheetStack(on: !embedded) {
            MaketForm {
                Section {
                    Text(RegionPriceFactor.explanation.tr).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                }
                Section {
                    LabeledContent(city.isEmpty ? "Ваш город".tr : city, value: "×" + PriceText.factor(table))
                    Toggle("Свой коэффициент", isOn: $own)
                    if own {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("×" + PriceText.factor(value)).font(.headline.monospacedDigit())
                            Slider(value: $value, in: 0.5...1.5, step: 0.05).tint(Theme.fill)
                                .accessibilityLabel(Text("Свой коэффициент"))
                                .accessibilityValue(Text("×" + PriceText.factor(value)))
                        }
                    }
                } header: {
                    Text("Коэффициент региона")
                } footer: {
                    Text("Работы в регионах дешевле, чем в Москве; материалы — почти как в Москве. Ориентир на январь 2026.")
                }
                Section {
                    NavigationLink { WorksPriceListView() } label: { Label("Мой прайс", systemImage: "list.bullet.rectangle") }
                    Button { changeCity() } label: { Label("Сменить город", systemImage: "mappin.and.ellipse") }
                }
            }
            .navigationTitle(embedded ? "Откуда цены" : "Как считаем цены").navigationBarTitleDisplayMode(.inline)
            .toolbar { if !embedded { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } } }
            .onChange(of: own) { _, on in store.setRegionPriceOverride(on ? value : nil) }
            .onChange(of: value) { _, v in if own { store.setRegionPriceOverride(v) } }
        }
        .presentationDragIndicator(.visible)
    }

    private func changeCity() {
        guard !embedded else { open(.city); return }
        store.showRegionPicker = true
        dismiss()
    }
}

/// «Прайс работ»: цены за работу без материалов по этапам ремонта — ориентир × регион, рынок города или ваша цена.
/// Правка строки, «+10 % ко всем», коэффициент бригады, импорт и экспорт CSV (Excel, Numbers).
struct WorksPriceListView: View {
    @EnvironmentObject private var store: AppStore
    @State private var search = ""
    @State private var overrides = WorkPriceOverrides.all
    @State private var custom = WorksPriceBook.customRates
    @State private var editing: WorkRate?
    @State private var importing = false
    @State private var exportFile: SharedFile?
    @State private var confirmReset = false
    @State private var crewSheet = false
    @State private var message: String?

    /// Коэффициент работ объекта: свой для объекта → свой на iPhone → таблица региона.
    private var factor: Double { store.objectLaborFactor }

    private var groups: [(stage: WorkStage, rates: [WorkRate])] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let rates = WorksPriceBook.base + custom
        let found = query.isEmpty ? rates : rates.filter { $0.title.tr.localizedCaseInsensitiveContains(query) || $0.title.localizedCaseInsensitiveContains(query) }
        return WorksPriceBook.grouped(found)
    }

    var body: some View {
        MaketList {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Цены за работу, без материалов").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text("Ваша цена заменяет ориентир во всех сметах: студии, квартиры и окон. Нажмите на работу, чтобы указать свою.")
                        .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    PriceRegionChip()
                    if !overrides.isEmpty {
                        Text(String(format: "Ваших цен: %lld".tr, overrides.keys.filter { WorksPriceBook.rate($0) != nil }.count)).font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                    }
                }
                .padding(.vertical, 4)
            }
            ForEach(groups, id: \.stage) { group in
                Section {
                    ForEach(group.rates) { rate in
                        Button { Haptics.tap(); editing = rate } label: {
                            WorkRateRow(rate: rate, price: WorksPriceBook.price(rate.id, factor: factor, overrides: overrides), own: overrides[rate.id],
                                        objectOnly: store.objectPriceSettings.overrideMap[rate.id] != nil)
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Label(group.stage.title.tr, systemImage: group.stage.icon)
                }
            }
            if groups.isEmpty { MaketEmptyState.nothingFound(search) }
            Section {
                Text(WorksPriceBook.baseLabel.tr + " · " + "работа без материалов, вилка — от недорогих до дорогих мастеров.".tr)
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .searchable(text: $search, prompt: Text("Штукатурка, плитка, розетка…"))
        .navigationTitle("Прайс работ").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { scale(1.1) } label: { Label("+10 % ко всем", systemImage: "plus.forwardslash.minus") }
                    Button { crewSheet = true } label: { Label("Применить коэффициент бригады", systemImage: "person.2") }
                    Divider()
                    Button { importing = true } label: { Label("Импорт из CSV", systemImage: "square.and.arrow.down") }
                    Button { exportCSV() } label: { Label("Экспорт в CSV", systemImage: "square.and.arrow.up") }
                    if overrides.keys.contains(where: { WorksPriceBook.rate($0) != nil }) {
                        Divider()
                        Button(role: .destructive) { confirmReset = true } label: { Label("Сбросить все", systemImage: "arrow.counterclockwise") }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel(Text("Действия с прайсом"))
            }
        }
        .sheet(item: $editing) { rate in WorkRateEditor(rate: rate, factor: factor) { reload() } }
        .sheet(isPresented: $crewSheet) { CrewFactorSheet { k in scale(k) } }
        .sheet(item: $exportFile) { file in ActivityShareSheet(items: [file.url]) }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText, .tabSeparatedText, .plainText]) { result in importCSV(result) }
        .confirmationDialog("Сбросить все ваши цены?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Сбросить все", role: .destructive) {
                WorkPriceOverrides.removeAll()
                // Цены строк полной сметы («Своя цена» в смете дома) остаются: их сбрасывают в самой смете.
                var settings = store.objectPriceSettings
                let kept = (settings.overrides ?? []).filter { WorksPriceBook.rate($0.code) == nil }
                settings.overrides = kept.isEmpty ? nil : kept
                store.objectPriceSettings = settings
                store.objectWillChange.send()
                reload()
                Haptics.success()
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Сметы снова посчитаются по ориентиру и ценам города.")
        }
        .alert("Мой прайс", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("Понятно") { message = nil }
        } message: { Text(message ?? "") }
        .onAppear { reload() }
    }

    /// Ваши цены: «Мой прайс» и поверх — цены этого объекта.
    private func reload() {
        overrides = store.workPriceOverrides
        custom = WorksPriceBook.customRates
    }

    private func scale(_ k: Double) {
        WorkPriceOverrides.scaleAll(by: k, regionFactor: factor)
        store.objectWillChange.send()
        reload()
        Haptics.success()
    }

    private func exportCSV() {
        let text = store.exportWorkPricesCSV()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(CSVTable.fileName("Мой прайс работ".tr) + ".csv")
        do {
            try Data(text.utf8).write(to: url, options: .atomic)
            exportFile = SharedFile(url: url)
        } catch {
            message = "Не удалось сохранить таблицу".tr
        }
    }

    private func importCSV(_ result: Result<URL, Error>) {
        guard let url = try? result.get() else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1251) else {
            message = "Не удалось прочитать файл".tr
            return
        }
        let applied = store.importWorkPrices(text)
        guard applied.prices + applied.added > 0 else {
            message = "В файле нет строк с ценой. Нужны колонки «код;работа;ед.;цена;заметка» или «работа;цена».".tr
            return
        }
        reload()
        Haptics.success()
        var text2 = String(format: "Цен из файла: %lld".tr, applied.prices)
        let added = applied.added
        if added > 0 {
            // По‑русски — с числом: «1 строка — добавлена как своя работа», «5 строк — добавлены как свои работы».
            let rows = ShoppingText.plural(added, "строка", "строки", "строк")
            let verb = ShoppingText.plural(added, "добавлена как своя работа", "добавлены как свои работы", "добавлены как свои работы")
            let notFound = AppLanguage.isRussian
                ? "Не найдено в справочнике: \(added) \(rows) — \(verb)"
                : String(format: "Не найдено в справочнике: %lld строк — добавлены как свои работы".tr, added)
            text2 += "\n" + notFound
        }
        message = text2
    }
}

/// Строка прайса: работа, вилка рынка и цена «за м²»; своя цена — с чипом «ваша цена».
struct WorkRateRow: View {
    let rate: WorkRate
    let price: WorksPriceBook.Resolved
    let own: WorkPriceOverride?
    /// Своя цена задана только для этого объекта.
    var objectOnly = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(rate.title.tr).font(.subheadline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                Text(detail).font(.footnote).foregroundStyle(Theme.muted).monospacedDigit()
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                Text(CalculationEngine.money(price.value)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                Text(objectOnly && price.source == .user ? "цена объекта".tr : price.source.title.tr).font(.footnote.weight(.semibold))
                    .foregroundStyle(price.source == .user ? Theme.accent : (price.source == .market ? Theme.success : Theme.muted))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(price.source == .user ? Theme.accentTint : Theme.panelRaised, in: MaketPlate())
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("Указать свою цену"))
    }

    private var detail: String {
        var parts = [rate.unitLabel.tr]
        if price.source != .user, price.high > price.low {
            parts.append(CalculationEngine.money(price.low) + " – " + CalculationEngine.money(price.high))
        }
        if let material = own?.material ?? rate.material, material > 0 {
            parts.append(String(format: "материалы ≈ %@".tr, CalculationEngine.money(material)))
        }
        return parts.joined(separator: " · ")
    }
}

/// Своя цена одной работы: работа и (если нужно) материалы за единицу, заметка; «Сбросить к рыночной».
struct WorkRateEditor: View {
    @EnvironmentObject private var store: AppStore
    let rate: WorkRate
    let factor: Double
    let changed: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var laborText = ""
    @State private var materialText = ""
    @State private var note = ""
    /// Цена только для этого объекта (поверх «Моего прайса»).
    @State private var objectOnly = false
    @State private var existing: WorkPriceOverride?
    @State private var loaded = false
    @FocusState private var focused: Bool

    init(rate: WorkRate, factor: Double, changed: @escaping () -> Void = {}) {
        self.rate = rate
        self.factor = factor
        self.changed = changed
    }

    /// Своя цена объекта важнее «Моего прайса».
    private func load() {
        guard !loaded else { return }
        loaded = true
        let objectPrice = store.objectPriceSettings.overrideMap[rate.id]
        let own = objectPrice ?? WorkPriceOverrides.all[rate.id]
        existing = own
        objectOnly = objectPrice != nil
        laborText = own?.labor.map { CalculationEngine.inputText($0) } ?? ""
        materialText = own?.material.map { CalculationEngine.inputText($0) } ?? ""
        note = own?.note ?? ""
    }

    private var guide: WorksPriceBook.Resolved { WorksPriceBook.price(rate.id, factor: factor) }

    var body: some View {
        NavigationStack {
            MaketForm {
                Section {
                    LabeledContent("Ориентир", value: CalculationEngine.money(guide.value) + " " + rate.unitLabel.tr)
                    if guide.high > guide.low {
                        LabeledContent("Вилка рынка", value: CalculationEngine.money(guide.low) + " – " + CalculationEngine.money(guide.high))
                    }
                } header: {
                    Text(rate.title.tr)
                } footer: {
                    Text(guide.source == .market ? "рынок города".tr : WorksPriceBook.baseLabel.tr)
                }
                Section {
                    TextField("Ваша цена", text: $laborText).keyboardType(.decimalPad).focused($focused)
                    TextField(String(format: "Материалы за ед., %@".tr, CalculationEngine.currencySymbol), text: $materialText).keyboardType(.decimalPad)
                    TextField("Заметка", text: $note)
                    if store.activeProjectID != nil { Toggle("Только для этого объекта", isOn: $objectOnly) }
                } header: {
                    Text(String(format: "Работа за ед., %@".tr, CalculationEngine.currencySymbol) + " · " + rate.unitLabel.tr)
                } footer: {
                    Text("Пустое поле — цена по ориентиру и рынку города.")
                }
                if existing != nil || rate.custom == true {
                    Section {
                        if existing != nil {
                            Button("Сбросить к рыночной", role: .destructive) {
                                // Убираем цену там, где она сохранена (а не по положению переключателя).
                                store.setWorkPrice(WorkPriceOverride(code: rate.id, title: rate.title, unit: rate.unit, labor: nil, material: nil),
                                                   objectOnly: store.objectPriceSettings.overrideMap[rate.id] != nil)
                                changed()
                                dismiss()
                            }
                        }
                        if rate.custom == true {
                            Button("Удалить свою работу", role: .destructive) {
                                WorksPriceBook.customRates = WorksPriceBook.customRates.filter { $0.id != rate.id }
                                store.setWorkPrice(WorkPriceOverride(code: rate.id, title: rate.title, unit: rate.unit, labor: nil, material: nil), objectOnly: true)
                                store.setWorkPrice(WorkPriceOverride(code: rate.id, title: rate.title, unit: rate.unit, labor: nil, material: nil))
                                changed()
                                dismiss()
                            }
                        }
                    }
                }
            }
            .navigationTitle("Своя цена").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Сохранить") { save() } }
            }
            .onAppear { load(); focused = true }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        let labor = CalculationEngine.parse(laborText).flatMap { $0 >= 0 ? $0 : nil }
        let material = CalculationEngine.parse(materialText).flatMap { $0 >= 0 ? $0 : nil }
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = WorkPriceOverride(code: rate.id, title: rate.title, unit: rate.unit, labor: labor, material: material, note: text.isEmpty ? nil : text)
        // «Для всех объектов» вместо цены объекта: цена объекта убирается, иначе перекрывала бы новую. Наоборот — общая
        // цена остаётся: ею считают другие объекты.
        if let existing, !objectOnly, store.objectPriceSettings.overrideMap[rate.id] != nil {
            store.setWorkPrice(WorkPriceOverride(code: existing.code, title: existing.title, unit: existing.unit, labor: nil, material: nil), objectOnly: true)
        }
        store.setWorkPrice(item, objectOnly: objectOnly)
        Haptics.success()
        changed()
        dismiss()
    }
}

/// «Применить коэффициент бригады»: все цены × коэффициент (бригада дороже или дешевле ориентира).
struct CrewFactorSheet: View {
    let apply: (Double) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var value = 1.0

    var body: some View {
        NavigationStack {
            MaketForm {
                Section {
                    Text("×" + PriceText.factor(value)).font(.largeTitle.weight(.heavy).monospacedDigit()).frame(maxWidth: .infinity)
                    Slider(value: $value, in: 0.5...2, step: 0.05).tint(Theme.fill)
                        .accessibilityLabel(Text("Коэффициент бригады"))
                        .accessibilityValue(Text("×" + PriceText.factor(value)))
                } footer: {
                    Text("Все цены работ станут вашими: ориентир или ваша цена × коэффициент. Например, бригада берёт на 15 % дороже — ×1,15.")
                }
            }
            .navigationTitle("Коэффициент бригады").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Применить") { apply(value); dismiss() }.disabled(abs(value - 1) < 0.001) }
            }
        }
        .presentationDetents([.medium])
    }
}

enum FullEstimateKind: String, CaseIterable, Identifiable {
    case house, metal
    var id: String { rawValue }
    var title: String { switch self { case .house: return "Дом"; case .metal: return "Металлоконструкции" } }
    var screenTitle: String { "Смета: \(title.lowercased())" }
    var subtitle: String { switch self { case .house: return "Фундамент, коробка, кровля, инженерия и отделка"; case .metal: return "Навесы, ангары и склады, заборы — по весу металла" } }
    var icon: String { switch self { case .house: return "house.and.flag.fill"; case .metal: return "wrench.and.screwdriver.fill" } }
    var startArea: String { switch self { case .house: return "150"; case .metal: return "30" } }
    var areaTitle: String { switch self { case .house: return "Площадь дома, м²"; case .metal: return "Площадь конструкции, м²" } }
    /// Sections that depend on the building footprint, not on the total floor area.
    var footprintSections: Set<String> { self == .house ? ["Фундамент", "Кровля"] : [] }
}

/// Правила полной сметы, общие для экрана, таблицы и списка покупок.
enum HouseEstimateMath {
    /// Запас кладём только на расходные материалы, которые покупают по площади, объёму, весу или длине.
    /// Комплекты, штуки, рейсы и смены, окна и двери, логистика и инженерия «под ключ» — ровно столько, сколько нужно.
    static func reserveApplies(_ line: PriceLine) -> Bool {
        guard line.basis != "fixed", line.materialRate > 0 else { return false }
        if ["Логистика", "Проёмы", "Инженерия", "Подготовка", "Монтаж"].contains(line.section) { return false }
        let unit = line.unit.lowercased()
        if ["компл", "шт", "рейс", "смен", "услуг", "проём"].contains(where: { unit.contains($0) }) { return false }
        return unit.hasPrefix("м²") || unit.hasPrefix("м³") || unit.hasPrefix("м2") || unit.hasPrefix("м3") || unit == "т" || unit.hasPrefix("кг")
            || unit.hasPrefix("пог") || unit.hasPrefix("м.п") || unit == "м"
    }

    /// Услуги и аренда: доставка, вывоз мусора, бытовка, техника — в список покупок не попадают.
    static func isService(_ line: PriceLine) -> Bool {
        if line.section == "Логистика" { return true }
        if ["survey", "temporary", "pump", "delivery", "waste", "gazeboDelivery", "metalLift", "metalInstall", "metalMeasure", "gazeboLayout"].contains(line.code) { return true }
        let unit = line.unit.lowercased()
        return unit.contains("рейс") || unit.contains("смен") || unit.contains("услуг")
    }
}

struct FullEstimateHubView: View {
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 18) {
            SectionTitle(eyebrow: "Прозрачная стоимость", title: "Смета для вашего объекта")
            Text("Выберите тип объекта. Внутри — все материалы, работы, техника и доставка по строкам.").font(.subheadline).foregroundStyle(Theme.muted)
            ForEach(FullEstimateKind.allCases) { kind in
                NavigationLink { if kind == .house { HouseEstimateParamsView() } else { MetalEstimateParamsView() } } label: {
                    HStack(spacing: 15) {
                        GradientIconTile(kind.icon, palette: kind == .house ? .green : .teal, size: 54)
                        VStack(alignment: .leading, spacing: 5) { Text(kind.title.tr).font(.cardTitle).foregroundStyle(Theme.ink); Text(kind.subtitle.tr).font(.footnote).foregroundStyle(Theme.muted) }
                        Spacer(); Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.faint)
                    }.padding(17).softCard()
                }.buttonStyle(PremiumCardPressStyle())
            }
            InfoNote(text: "Наша цена формируется из актуального прайса. Она предварительная и уточняется после проекта и выезда на объект.")
        }.padding(20).readableWidth() }.screenBackground(mesh: false).navigationTitle("Полные сметы").helperScreen("Полные сметы").featureIntro(.fullEstimate).navigationBarTitleDisplayMode(.inline)
    }
}

struct HouseEstimateView: View {
    @EnvironmentObject private var store: AppStore
    /// The price file import is for the owner: it shows with the developer tools (five taps on the version in «Профиль»).
    @AppStorage("developerTools") private var developerTools = false
    let kind: FullEstimateKind
    @State private var area: String
    /// Площадь из паспорта подставляется один раз — возврат на экран не стирает введённое.
    @State private var areaLoaded = false
    @State private var floors = "1"
    @State private var reserve = "10"
    @State private var excluded: Set<String> = []
    /// Этажи, запас и выключенные разделы прочитаны из прошлого раза (`store.lastInputs`) — один раз за показ.
    @State private var settingsLoaded = false
    @State private var showImporter = false
    @State private var showServerSettings = false
    @State private var exportFile: SharedFile?
    @State private var budgetMessage: String?
    /// Тип окон и дверей — только подпись строки «Окна и двери»: цены по типам — когда их соберёт сервер.
    @AppStorage("houseEstimate.windowType") private var windowType = "ПВХ"
    @AppStorage("houseEstimate.doorType") private var doorType = "Входная металлическая"
    /// «Своя цена» строки: материалы и работа за единицу по счёту — для этого объекта.
    @State private var pricing: PriceLine?
    @FocusState private var focused: String?
    init(kind: FullEstimateKind = .house) { self.kind = kind; _area = State(initialValue: kind.startArea) }

    static let windowTypes = ["ПВХ", "Алюминий", "Дерево"]
    static let doorTypes = ["Межкомнатные", "Входная металлическая"]

    /// Проёмы из планов объекта, м² — когда планы покрывают хотя бы 60 % площади дома; общая дверь двух комнат — одна.
    private var planOpenings: (windows: Double, doors: Double)? {
        guard kind == .house, squareMeters > 0 else { return nil }
        let plans = store.floorPlans
        guard plans.reduce(0, { $0 + $1.area }) >= squareMeters * 0.6 else { return nil }
        let twins = Set(OpeningTwins.pairs(in: plans).map { $0.1 })
        var windows = 0.0, doors = 0.0
        for plan in plans {
            for segment in plan.windowsOnly { windows += segment.length * segment.height }
            for segment in plan.doorLeaves where !twins.contains(segment.id) { doors += segment.length * segment.height }
        }
        return windows + doors > 0.1 ? (windows, doors) : nil
    }
    /// Название строки для экрана, PDF и таблицы: у окон и дверей — выбранные типы.
    private func title(_ line: PriceLine) -> String {
        guard line.code == "windows" else { return line.title.tr }
        return String(format: "Окна (%@) и двери (%@)".tr, windowType.tr.lowercased(), doorType.tr.lowercased())
    }

    private var allLines: [PriceLine] { store.priceBook.lines.filter { $0.scopes.contains(kind.rawValue) } }
    private var sections: [String] { var seen = Set<String>(); return allLines.map(\.section).filter { seen.insert($0).inserted } }
    /// Lines that are actually included in the estimate (sections can be switched off, e.g. «без отделки»).
    private var lines: [PriceLine] { allLines.filter { !excluded.contains($0.section) } }
    private var squareMeters: Double { min(100_000, max(0, CalculationEngine.parse(area) ?? 0)) }
    private var floorCount: Double { kind == .house ? min(5, max(1, (CalculationEngine.parse(floors) ?? 1).rounded())) : 1 }
    private var footprint: Double { squareMeters / floorCount }
    private var reserveFactor: Double { 1 + min(100, max(0, CalculationEngine.parse(reserve) ?? 0)) / 100 }
    private func quantity(_ line: PriceLine) -> Double {
        guard line.basis != "fixed" else { return 1 }
        if line.code == "windows", let openings = planOpenings { return openings.windows + openings.doors }
        let base = kind.footprintSections.contains(line.section) ? footprint : squareMeters
        return base * line.quantityPerSquareMeter
    }
    /// Запас — только на расходные материалы по площади, объёму, весу и длине; септик, бытовка, доставка, окна и двери — без запаса.
    private func reserveMultiplier(_ line: PriceLine) -> Double { HouseEstimateMath.reserveApplies(line) ? reserveFactor : 1 }
    /// Код своей цены строки в ценах объекта: «estimate.house.windows».
    private func priceKey(_ line: PriceLine) -> String { "estimate.\(kind.rawValue).\(line.code)" }
    /// Своя цена строки (цена заказчика) — поверх рыночной.
    private func ownPrice(_ line: PriceLine) -> WorkPriceOverride? { store.workPriceOverrides[priceKey(line)] }
    private func materialRate(_ line: PriceLine) -> Double { ownPrice(line)?.material ?? line.materialRate }
    private func laborRate(_ line: PriceLine) -> Double { ownPrice(line)?.labor ?? line.laborRate }
    private func material(_ line: PriceLine) -> Double { quantity(line) * materialRate(line) * reserveMultiplier(line) }
    private func labor(_ line: PriceLine) -> Double { quantity(line) * laborRate(line) }
    /// Название строки с пометкой «цена заказчика» — для PDF, таблицы и текста.
    private func exportTitle(_ line: PriceLine) -> String { ownPrice(line) == nil ? title(line) : title(line) + " (" + "цена заказчика".tr + ")" }
    private func sectionTotal(_ section: String) -> Double { allLines.filter { $0.section == section }.reduce(0) { $0 + material($1) + labor($1) } }
    private var materialTotal: Double { lines.reduce(0) { $0 + material($1) } }
    private var laborTotal: Double { lines.reduce(0) { $0 + labor($1) } }
    private var total: Double { materialTotal + laborTotal }
    private var perSquareMeter: Double { squareMeters > 0 ? total / squareMeters : 0 }
    /// Market range of the whole estimate: P25 / P75 of real offers where known, the line price otherwise; своя цена — без вилки.
    private var totalLow: Double {
        lines.reduce(0) { sum, line in
            let own = ownPrice(line)
            let goods: Double = own?.material ?? line.materialLow ?? line.materialRate
            let work: Double = own?.labor ?? line.laborLow ?? line.laborRate
            return sum + quantity(line) * (goods * reserveMultiplier(line) + work)
        }
    }
    private var totalHigh: Double {
        lines.reduce(0) { sum, line in
            let own = ownPrice(line)
            let goods: Double = own?.material ?? line.materialHigh ?? line.materialRate
            let work: Double = own?.labor ?? line.laborHigh ?? line.laborRate
            return sum + quantity(line) * (goods * reserveMultiplier(line) + work)
        }
    }
    /// Сколько денег в материалах — запас (для строки «Запас» в таблице).
    private var reserveTotal: Double { lines.reduce(0) { $0 + quantity($1) * materialRate($1) * (reserveMultiplier($1) - 1) } }
    private var priceCity: String { store.priceBook.city ?? store.userRegion?.city ?? "" }
    private var isMarketPriced: Bool { store.priceBook.marketLineCount > 0 }
    /// Подрядчику — объём и город, без нашей рыночной суммы: она видна только вам и не задаёт ему цену.
    private var partnerSummary: String {
        var text = [String(format: "Здравствуйте! Нужна смета «%@» на %@ м²%@.".tr, kind.title.tr, area, priceCity.isEmpty ? "" : ", " + priceCity)]
        if kind == .house { text.append(String(format: "Этажей: %lld.".tr, Int(floorCount))) }
        let parts = sections.filter { !excluded.contains($0) }
        if !parts.isEmpty { text.append(String(format: "Разделы: %@.".tr, parts.map { $0.tr }.joined(separator: ", "))) }
        text.append("Подскажите вашу цену за эти работы?".tr)
        return text.joined(separator: "\n")
    }
    /// «Вызвать мастера»: строки сметы с объёмами, без цен.
    private var masterScope: WorkScope {
        let scopeLines = lines.map { ScopeLine(name: title($0), quantity: (quantity($0) * 10).rounded() / 10, unit: $0.unit) }
        return WorkScope(trade: .general, title: String(format: "%@, %@ м²".tr, kind.title.tr, area), lines: scopeLines,
                         place: priceCity.isEmpty ? nil : priceCity, marketLabor: laborTotal > 0 ? laborTotal : nil,
                         marketLaborIsGuide: isMarketPriced ? nil : true)
    }
    /// «рынок · 3 предложения» — с русским склонением; на других языках — строка каталога.
    private func marketNote(_ line: PriceLine) -> String {
        guard line.hasMarketData else { return "ориентир · нет рыночных данных".tr }
        if line.lowData == true { return "рынок · мало предложений".tr }
        let offers = (line.materialSources ?? 0) + (line.laborSources ?? 0)
        let word = ShoppingText.plural(offers, "предложение", "предложения", "предложений")
        return AppLanguage.isRussian ? "рынок · \(offers) \(word)" : String(format: "рынок · %lld предложений".tr, offers)
    }
    private var inputsDescription: String {
        var parts = ["Площадь: \(area) м²"]
        if kind == .house { parts.append("Этажей: \(Int(floorCount)) (пятно застройки ≈ \(CalculationEngine.format(footprint.rounded())) м²)") }
        parts.append("Запас материалов: \(reserve)%")
        if !excluded.isEmpty { parts.append("Без разделов: \(sections.filter { excluded.contains($0) }.joined(separator: ", "))") }
        return parts.joined(separator: " · ")
    }
    private var report: String {
        var text = ["РЫНОЧНАЯ СМЕТА: \(kind.title.uppercased())", "Объект: \(store.projectDisplayName)", "Цены: \(priceCity.isEmpty ? "базовые ориентиры" : priceCity)", inputsDescription, ""]
        for section in sections where !excluded.contains(section) {
            let sectionLines = lines.filter { $0.section == section }
            guard !sectionLines.isEmpty else { continue }
            text.append(section.uppercased())
            for line in sectionLines { text.append("\(exportTitle(line)): \(CalculationEngine.format(quantity(line))) \(line.unit) · материалы \(CalculationEngine.money(material(line))) · работа \(CalculationEngine.money(labor(line)))") }
            text.append("")
        }
        text += ["Материалы: \(CalculationEngine.money(materialTotal))", "Работа и техника: \(CalculationEngine.money(laborTotal))", "ИТОГО: \(CalculationEngine.money(total))", isMarketPriced ? "Рыночный диапазон: \(CalculationEngine.money(totalLow)) – \(CalculationEngine.money(totalHigh))" : "", "", "Расчёт предварительный, по рыночным ценам магазинов и мастеров. Окончательная стоимость зависит от проекта, участка, выбранных материалов и подрядчика.", "", Brand.shareFooter]
        return text.joined(separator: "\n")
    }
    private var printableDocument: PrintableEstimate {
        PrintableEstimate(title: "Локальная смета: \(kind.title)", objectName: store.projectDisplayName, inputs: [inputsDescription], lines: lines.map { line in
            PrintableEstimateLine(section: line.section, title: exportTitle(line), quantity: quantity(line), unit: line.unit, material: material(line), labor: labor(line), total: material(line) + labor(line))
        }, materialTotal: materialTotal, laborTotal: laborTotal, total: total, note: "Рыночная оценка\(priceCity.isEmpty ? "" : " для города \(priceCity)") по ценам магазинов, маркетплейсов и мастеров. Окончательная стоимость уточняется после проекта и выбора подрядчика.")
    }

    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 20) {
            SectionTitle(eyebrow: "Рыночная стоимость", title: "Полная смета: \(kind.title.lowercased())")
            RegionChip()
            PriceRegionChip()
            HStack(spacing: 12) {
                estimateField("Площадь, м²", text: $area, id: "area")
                if kind == .house { estimateField("Этажей", text: $floors, id: "floors", type: .numberPad) }
                estimateField("Запас, %", text: $reserve, id: "reserve")
            }
            totalCard
            if store.priceAlert != nil { PriceAlertBanner(text: store.priceAlert ?? "") { store.priceAlert = nil } }
            ForEach(sections, id: \.self) { section in sectionCard(section) }

            HStack(spacing: 10) {
                Button { exportPDF() } label: { SecondaryActionLabel(title: "PDF", icon: "doc.richtext") }.buttonStyle(PremiumPressStyle())
                ShareLink(item: report) { SecondaryActionLabel(title: "Отправить", icon: "square.and.arrow.up") }.buttonStyle(PremiumPressStyle())
            }
            Button { exportCSV() } label: { SecondaryActionLabel(title: "Таблица Excel (CSV)", icon: "tablecells") }.buttonStyle(PremiumPressStyle())
            VStack(spacing: 10) {
                Button { applyToBudget() } label: { SecondaryActionLabel(title: "В бюджет объекта", icon: "chart.bar.doc.horizontal") }.buttonStyle(PremiumPressStyle())
                // Вопрос по смете — голосом: помощник видит эту смету (контекст экрана «estimate»).
                Button { Haptics.tap(); AssistantBus.shared.listen() } label: { SecondaryActionLabel(title: "Спросить голосом", icon: "waveform") }.buttonStyle(PremiumPressStyle())
            }
            NavigationLink {
                // Услуги (доставка, вывоз, техника) в покупки не идут; штучное — без запаса и без округления до второго комплекта.
                ShoppingListView(importing: .estimate(key: "estimate-" + kind.rawValue, title: kind.title.tr,
                    lines: shoppingLines))
            } label: {
                SecondaryActionLabel(title: "Список покупок", icon: "cart.badge.plus")
            }
            .buttonStyle(PremiumPressStyle())
            if total > 0 {
                CallMasterButton(scope: masterScope)
                PartnerOfferWithEstimate(category: kind.rawValue, summary: partnerSummary, reference: laborTotal)
            }
            PriceSourceNote()
            if settingsSnapshot != Self.defaultSettings { resetSettingsButton }
        }.padding(20) }
            .scrollDismissesKeyboard(.interactively)
            .background { MeshBackground() }.navigationTitle(kind.screenTitle).helperScreen(kind.screenTitle, details: report).navigationBarTitleDisplayMode(.inline)
            .assistantScreen("estimate", title: kind.screenTitle.tr, tools: assistantTools,
                             details: { AssistantScreenText.clip(report) }, snapshot: { voiceSnapshot() },
                             restore: { voiceRestore($0) }, handle: { action in voiceHandle(action) })
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Готово") { focused = nil } }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { Task { await store.refreshPriceBook() } } label: { Label("Обновить рыночные цены", systemImage: "arrow.clockwise") }
                        Button { store.showRegionPicker = true } label: { Label("Сменить город", systemImage: "mappin.and.ellipse") }
                        if developerTools {
                            Button { showImporter = true } label: { Label("Импортировать файл прайса", systemImage: "square.and.arrow.down") }
                        }
                    } label: { Image(systemName: "ellipsis.circle") }
                    .accessibilityLabel("Настройки прайса")
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
                do {
                    let url = try result.get(); let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
                    try store.importPriceBook(from: url)
                } catch { store.priceSyncMessage = "Не удалось импортировать прайс: \(error.localizedDescription)" }
            }
            .sheet(isPresented: $showServerSettings) { NavigationStack { PriceServerSettingsView() } }
            .sheet(item: $pricing) { line in HouseLinePriceSheet(line: line, key: priceKey(line), title: title(line)) }
            .sheet(item: $exportFile) { file in ActivityShareSheet(items: [file.url]) }
            .alert("Прайс", isPresented: Binding(get: { store.priceSyncMessage != nil && !showServerSettings }, set: { if !$0 { store.priceSyncMessage = nil } })) { Button("Понятно") { store.priceSyncMessage = nil } } message: { Text(store.priceSyncMessage ?? "") }
            .alert("Бюджет проекта", isPresented: Binding(get: { budgetMessage != nil }, set: { if !$0 { budgetMessage = nil } })) { Button("Понятно") { budgetMessage = nil } } message: { Text(budgetMessage ?? "") }
            .onAppear { store.track("estimate_open_\(kind.rawValue)"); if kind == .house, !areaLoaded, let saved = CalculationEngine.parse(store.passport.area), saved > 0 { area = store.passport.area }; areaLoaded = true; restoreSettings() }
            .onChange(of: settingsSnapshot) { _, value in saveSettings(value) }
            .task { await store.ensureRegion() }
    }

    private var totalCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(isMarketPriced ? String(format: "Рыночная цена · %@".tr, priceCity) : "Ориентир 2026 · предварительно".tr).font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
            Text(CalculationEngine.money(total)).maketFont(40, .heavy, relativeTo: .largeTitle).tracking(-1).foregroundStyle(.white).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1).contentTransition(.numericText()).animation(.snappy, value: total)
            if perSquareMeter > 0 { Text("≈ \(CalculationEngine.money(perSquareMeter)) за м²").font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.85)) }
            if isMarketPriced, totalHigh > totalLow { Text("Рынок: \(CalculationEngine.money(totalLow)) – \(CalculationEngine.money(totalHigh))").font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(.white) }
            HStack { Text("Материалы: \(CalculationEngine.money(materialTotal))"); Spacer(); Text("Работа: \(CalculationEngine.money(laborTotal))") }.font(.footnote).foregroundStyle(.white.opacity(0.8))
            if total > 0 {
                GeometryReader { proxy in
                    HStack(spacing: 2) {
                        MaketPlate().fill(Theme.mint).frame(width: max(4, proxy.size.width * materialTotal / total))
                        MaketPlate().fill(Color.white.opacity(0.55))
                    }
                }
                .frame(height: 6)
                .accessibilityHidden(true)
            }
        }
        .padding(20)
        .background(Theme.heroGradient, in: RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous).strokeBorder(Theme.goldHairline, lineWidth: 0.8))
        .shadow(color: Theme.raisedShadow, radius: 20, x: 0, y: 12)
    }

    private func sectionCard(_ section: String) -> some View {
        let isOn = !excluded.contains(section)
        let sectionLines = allLines.filter { $0.section == section }
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                Haptics.tap()
                withAnimation(.snappy) { if isOn { excluded.insert(section) } else { excluded.remove(section) } }
            } label: {
                HStack {
                    Image(systemName: isOn ? "checkmark.square.fill" : "square").foregroundStyle(isOn ? Theme.orange : Theme.muted)
                    Text(section).font(.footnote.weight(.bold)).foregroundStyle(isOn ? Theme.orange : Theme.muted)
                    Spacer()
                    Text(CalculationEngine.money(sectionTotal(section))).font(.footnote.weight(.bold)).monospacedDigit().foregroundStyle(isOn ? Theme.ink : Theme.muted).strikethrough(!isOn)
                }
                .tapArea(6, .vertical)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(section): \(isOn ? "включён" : "исключён") в смету")
            .padding(.bottom, isOn ? 6 : 0)
            if isOn {
                ForEach(sectionLines) { line in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .top) {
                            Text(title(line)).font(.subheadline.weight(.medium))
                            Spacer()
                            Text(CalculationEngine.money(material(line) + labor(line))).font(.subheadline.bold()).monospacedDigit()
                            Button { Haptics.tap(); pricing = line } label: {
                                Image(systemName: "ellipsis.circle").font(.body).foregroundStyle(Theme.accent).frame(minWidth: 32, minHeight: 28)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(String(format: "Своя цена: %@".tr, title(line))))
                        }
                        Text("\(CalculationEngine.format(quantity(line))) \(line.unit) · материалы \(CalculationEngine.money(material(line))) · работа \(CalculationEngine.money(labor(line)))").font(.footnote).foregroundStyle(Theme.muted)
                        if line.code == "windows" { openingsDetail(line) }
                        if ownPrice(line) != nil {
                            HStack(spacing: 8) {
                                Text("ваша цена").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                                    .padding(.horizontal, 6).padding(.vertical, 2).background(Theme.accentTint, in: MaketPlate())
                                Button("Сбросить к рыночной") { Haptics.tap(); resetPrice(line) }.font(.footnote.weight(.semibold)).buttonStyle(.quiet)
                            }
                        } else if isMarketPriced { Text(marketNote(line)).font(.footnote.weight(.semibold)).foregroundStyle(line.hasMarketData && line.lowData != true ? Theme.success : Theme.muted) }
                    }
                    .padding(.vertical, 11)
                    .contentShape(Rectangle())
                    .contextMenu {
                        Button { pricing = line } label: { Label("Своя цена", systemImage: "pencil") }
                        if ownPrice(line) != nil {
                            Button(role: .destructive) { resetPrice(line) } label: { Label("Сбросить к рыночной", systemImage: "arrow.counterclockwise") }
                        }
                    }
                    if line.id != sectionLines.last?.id { Divider() }
                }
            }
        }
        .padding(18)
        .panelCard(18)
        .opacity(isOn ? 1 : 0.7)
    }

    /// Окна и двери: площади из планов, тип окон и дверей (подпись), цена — ориентир, пока сервер не соберёт цены по типам.
    @ViewBuilder private func openingsDetail(_ line: PriceLine) -> some View {
        if let openings = planOpenings {
            Text(String(format: "По планам объекта: окна — %@ м², двери — %@ м²".tr, CalculationEngine.format((openings.windows * 10).rounded() / 10), CalculationEngine.format((openings.doors * 10).rounded() / 10)))
                .font(.footnote).foregroundStyle(Theme.muted)
        } else {
            Text("Площадь проёмов — 20 % от площади дома; отсканируйте комнаты, чтобы считать по планам.").font(.footnote).foregroundStyle(Theme.muted)
        }
        HStack(spacing: 8) {
            Menu {
                Picker("Тип окон", selection: $windowType) { ForEach(Self.windowTypes, id: \.self) { Text($0.tr).tag($0) } }
            } label: {
                Label(String(format: "Окна: %@".tr, windowType.tr), systemImage: "window.vertical.closed").font(.footnote.weight(.semibold))
            }
            Menu {
                Picker("Тип дверей", selection: $doorType) { ForEach(Self.doorTypes, id: \.self) { Text($0.tr).tag($0) } }
            } label: {
                Label(String(format: "Двери: %@".tr, doorType.tr), systemImage: "door.left.hand.closed").font(.footnote.weight(.semibold))
            }
        }
        .tint(Theme.accent)
        if !line.hasMarketData {
            Text("ориентир · цена за м² проёма одна для всех типов — укажите свою цену по счёту поставщика").font(.footnote).foregroundStyle(Theme.muted)
        }
    }

    /// Запомненные настройки сметы (`store.lastInputs`): этажи, запас и выключенные разделы — экран открывается, как его оставили.
    private var settingsKey: String { "fullEstimate." + kind.rawValue }
    private var settingsSnapshot: [String: String] {
        ["floors": floors, "reserve": reserve, "excluded": excluded.sorted().joined(separator: "\n")]
    }
    private static let defaultSettings: [String: String] = ["floors": "1", "reserve": "10", "excluded": ""]

    private func restoreSettings() {
        guard !settingsLoaded else { return }
        settingsLoaded = true
        guard let saved = store.lastInputs[settingsKey] else { return }
        if let value = saved["floors"], !value.isEmpty { floors = value }
        if let value = saved["reserve"], !value.isEmpty { reserve = value }
        // Разделы, которых больше нет в прайсе, не держим.
        let known = Set(sections)
        let names = (saved["excluded"] ?? "").split(separator: "\n").map(String.init)
        excluded = Set(names.filter { known.isEmpty || known.contains($0) })
    }

    private func saveSettings(_ value: [String: String]) {
        guard settingsLoaded else { return }
        store.lastInputs[settingsKey] = value == Self.defaultSettings ? nil : value
    }

    /// «Сбросить настройки сметы»: этажи, запас и все разделы — как в первый раз.
    private var resetSettingsButton: some View {
        Button {
            Haptics.tap()
            withAnimation(.snappy) {
                floors = "1"
                reserve = "10"
                excluded = []
            }
            store.lastInputs[settingsKey] = nil
        } label: {
            Label("Сбросить настройки сметы", systemImage: "arrow.counterclockwise").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                .frame(maxWidth: .infinity)
                .tapArea(10, .vertical)
        }
        .buttonStyle(.plain)
    }

    /// «Сбросить к рыночной»: своя цена строки убирается и у объекта, и на iPhone.
    private func resetPrice(_ line: PriceLine) {
        let empty = WorkPriceOverride(code: priceKey(line), title: title(line), unit: line.unit, labor: nil, material: nil)
        store.setWorkPrice(empty, objectOnly: true)
        store.setWorkPrice(empty)
    }
    private func applyToBudget() {
        var sectionsToApply: [(title: String, amount: Double)] = []
        for section in sections where !excluded.contains(section) {
            let amount = lines.filter { $0.section == section }.reduce(0) { partial, line in partial + material(line) + labor(line) }
            sectionsToApply.append((title: section, amount: amount))
        }
        let count = store.applyEstimateToBudget(sectionsToApply)
        Haptics.success()
        budgetMessage = "Плановые суммы обновлены по \(count) статьям. Откройте «Проект → Бюджет», чтобы вносить фактические платежи."
    }
    private func exportPDF() {
        do { exportFile = SharedFile(url: try EstimatePDFRenderer.render(printableDocument)); store.registerMeaningfulAction(); store.track("pdf_estimate") }
        catch { store.priceSyncMessage = "Не удалось подготовить PDF: \(error.localizedDescription)" }
    }
    /// В список покупок: без услуг; запас уже в количестве (только у расходников), общий запас списка не прибавляется.
    private var shoppingLines: [ShoppingSourceLine] {
        lines.filter { !HouseEstimateMath.isService($0) }.compactMap { line -> ShoppingSourceLine? in
            guard var item = ShoppingImport.estimateLine(title: title(line), section: line.section, quantity: quantity(line) * reserveMultiplier(line),
                                                         unit: line.unit, materialPrice: materialRate(line)) else { return nil }
            item.reserveIncluded = true
            return item
        }
    }
    /// Вся смета таблицей: разделы, строки, итоги — открывается в Excel, Numbers и Google Таблицах.
    private func exportCSV() {
        let currency = CalculationEngine.currencySymbol
        let header = ["Раздел".tr, "Наименование".tr, "Ед.".tr, "Кол-во".tr,
                      String(format: "Материалы, %@".tr, currency), String(format: "Работы, %@".tr, currency), String(format: "Сумма, %@".tr, currency)]
        var rows: [[String]] = lines.map { line in
            [line.section.tr, exportTitle(line), line.unit, CSVTable.number(quantity(line)),
             CSVTable.number(material(line)), CSVTable.number(labor(line)), CSVTable.number(material(line) + labor(line))]
        }
        rows.append([])
        rows.append(["", "Материалы".tr, "", "", CSVTable.number(materialTotal), "", CSVTable.number(materialTotal)])
        rows.append(["", "Работы".tr, "", "", "", CSVTable.number(laborTotal), CSVTable.number(laborTotal)])
        if reserveTotal > 0 {
            rows.append(["", String(format: "Запас %@ %% — уже в материалах".tr, reserve), "", "", CSVTable.number(reserveTotal), "", ""])
        }
        rows.append(["", "Итого".tr, "", "", "", "", CSVTable.number(total)])
        if let url = CSVTable.write(name: "Смета \(kind.title.tr) \(store.projectDisplayName)", header: header, rows: rows) {
            exportFile = SharedFile(url: url)
            store.track("csv_estimate")
        } else {
            store.priceSyncMessage = "Не удалось сохранить таблицу".tr
        }
    }
    private func estimateField(_ title: String, text: Binding<String>, id: String, type: UIKeyboardType = .decimalPad) -> some View {
        VStack(alignment: .leading, spacing: 7) { Text(title.tr).font(.footnote).foregroundStyle(Theme.muted); TextField("0", text: text).keyboardType(type).focused($focused, equals: id).font(.headline.monospacedDigit()).padding(12).panelCard(12) }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// «Своя цена» строки полной сметы: материалы и работа за единицу по счёту поставщика или мастера — для этого объекта.
/// В PDF и таблице строка помечается «цена заказчика».
struct HouseLinePriceSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let line: PriceLine
    let key: String
    let title: String
    @State private var materialText = ""
    @State private var laborText = ""
    @State private var loaded = false
    @FocusState private var focused: Bool

    private var existing: WorkPriceOverride? { store.workPriceOverrides[key] }

    var body: some View {
        NavigationStack {
            MaketForm {
                Section {
                    LabeledContent("Материалы", value: CalculationEngine.money(line.materialRate) + " / " + line.unit.tr)
                    LabeledContent("Работа", value: CalculationEngine.money(line.laborRate) + " / " + line.unit.tr)
                } header: {
                    Text(title)
                } footer: {
                    Text((line.hasMarketData ? "рынок города" : "ориентир").tr)
                }
                Section {
                    TextField(String(format: "Материалы за ед., %@".tr, CalculationEngine.currencySymbol), text: $materialText)
                        .keyboardType(.decimalPad).focused($focused)
                    TextField(String(format: "Работа за ед., %@".tr, CalculationEngine.currencySymbol), text: $laborText)
                        .keyboardType(.decimalPad)
                } header: {
                    Text("Своя цена")
                } footer: {
                    Text("Цена по счёту поставщика или мастера — только для этого объекта. Пустое поле — рыночная цена.")
                }
                if existing != nil {
                    Section {
                        Button("Сбросить к рыночной", role: .destructive) { save(material: nil, labor: nil) }
                    }
                }
            }
            .navigationTitle("Своя цена").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        save(material: CalculationEngine.parse(materialText).flatMap { $0 >= 0 ? $0 : nil },
                             labor: CalculationEngine.parse(laborText).flatMap { $0 >= 0 ? $0 : nil })
                    }
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                materialText = existing?.material.map { CalculationEngine.inputText($0) } ?? ""
                laborText = existing?.labor.map { CalculationEngine.inputText($0) } ?? ""
                focused = true
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save(material: Double?, labor: Double?) {
        let item = WorkPriceOverride(code: key, title: title, unit: line.unit, labor: labor, material: material)
        if store.activeProjectID != nil {
            store.setWorkPrice(item, objectOnly: true)
        } else {
            store.setWorkPrice(item)
        }
        if material == nil && labor == nil {
            // Сброс — и в «Моём прайсе», если цена была сохранена без объекта.
            store.setWorkPrice(WorkPriceOverride(code: key, title: title, unit: line.unit, labor: nil, material: nil))
        }
        Haptics.success()
        dismiss()
    }
}

/// A generated file (PDF, image) waiting to be shared through the system share sheet.
struct SharedFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct CalculatorView: View {
    @EnvironmentObject private var store: AppStore
    let kind: CalculationKind
    let measurementNote: String?
    private let initialValues: [String: String]
    @State private var values: [String: String]
    @State private var object = ""
    @State private var result: CalculationResult?
    @State private var error: String?
    @State private var saved = false
    /// Номер расчёта: один для «Моих расчётов», объекта и закупки. Сохранили и поменяли размеры — это уже другой расчёт.
    @State private var draftID = UUID()
    @State private var exportFile: SharedFile?
    @State private var didLoad = false
    @State private var cityPrices: MarketEstimate?
    @State private var pricing = false
    @State private var priceError: String?
    @FocusState private var focusedField: String?
    init(kind: CalculationKind, initialValues: [String: String] = [:], measurementNote: String? = nil) {
        self.measurementNote = measurementNote
        self.kind = kind
        self.initialValues = initialValues
        var values = Dictionary(kind.fields.map { ($0.id, $0.initial) }, uniquingKeysWith: { first, _ in first })
        values.merge(initialValues) { _, new in new }
        _values = State(initialValue: values)
        _result = State(initialValue: try? CalculationEngine.calculate(kind, values: values))
    }
    private var objectName: String { object.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? store.projectDisplayName : object }
    var snapshot: SavedCalculation? {
        result.map { SavedCalculation(id: draftID, date: Date(), object: objectName, kind: kind, values: values, result: $0, measurementNote: measurementNote) }
    }
    /// Текст подрядчику: что считали и объёмы — без цен материала и работы.
    private func partnerSummary(_ result: CalculationResult) -> String {
        let volumes: String = result.lines.map { $0.label.tr + ": " + $0.formatted }.joined(separator: "\n")
        let greeting: String = String(format: "Здравствуйте! Посчитал в приложении %@: «%@».".tr, Brand.name, kind.title.tr)
        return greeting + "\n" + volumes + "\n" + "Подскажите вашу цену за эти работы?".tr
    }
    /// «Вызвать мастера»: что считали и сколько — объёмы из расчёта, без цен.
    private func masterScope(_ result: CalculationResult) -> WorkScope {
        WorkScope(trade: Trade.classify(kind.title), title: kind.title.tr,
                  lines: result.lines.map { ScopeLine(name: $0.label, quantity: ($0.value * 100).rounded() / 100, unit: $0.unit) },
                  place: store.projectCityOrNil)
    }
    private func printableDocument(for result: CalculationResult) -> PrintableEstimate {
        let inputs = kind.fields.compactMap { field -> String? in
            guard let value = values[field.id], !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return "\(field.title): \(value) \(field.unit)"
        }
        var lines = result.lines.map { line in
            PrintableEstimateLine(section: "Результат", title: line.label, quantity: line.value, unit: line.unit, material: nil, labor: nil, total: nil)
        }
        // Работа по введённой цене — отдельной строкой, чтобы в PDF было видно объём и сумму.
        if let labor = result.labor {
            lines.append(PrintableEstimateLine(section: "Работа", title: kind.title, quantity: result.workQuantity ?? 0, unit: result.workUnit ?? "", material: nil, labor: labor, total: labor))
        }
        let priced = result.labor == nil
            ? "Стоимость указана только при заполненной цене материала; работы и доставка рассчитываются отдельной сметой."
            : "Стоимость — по введённым ценам материала и работы; доставка и сопутствующие материалы считаются отдельно."
        return PrintableEstimate(title: "Строительный расчёт: \(kind.title)", objectName: objectName, inputs: inputs, lines: lines,
                                 materialTotal: result.cost, laborTotal: result.labor, total: result.total, note: "Расчёт подготовлен по введённым данным. Формула: \(result.formula). \(priced)")
    }
    /// Цена работы из «Прайса работ» для поля «Цена работы»: ваша цена → рынок города → ориентир 2026 × регион.
    private var laborGuide: WorksPriceBook.Resolved? {
        guard let code = kind.laborCode else { return nil }
        let resolved = store.workPrice(code)
        return resolved.value > 0 ? resolved : nil
    }
    /// Подсказка под полем «Цена работы»: откуда цена и кнопка «Подставить».
    @ViewBuilder private func laborGuideRow(_ guide: WorksPriceBook.Resolved) -> some View {
        let price = CalculationEngine.format(guide.value)
        let unit = kind.laborUnit.replacingOccurrences(of: "₽/", with: "")
        let text: String = {
            switch guide.source {
            case .user: return String(format: "Ваша цена из «Моего прайса»: %@ ₽ за %@".tr, price, unit.tr)
            case .market: return String(format: "Рынок вашего города: %@ ₽ за %@".tr, price, unit.tr)
            case .guide: return String(format: "Ориентир 2026 для вашего региона: %@ ₽ за %@".tr, price, unit.tr)
            }
        }()
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(text).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if CalculationEngine.parse(values["labor"] ?? "") != guide.value {
                Button("Подставить") { Haptics.tap(); update("labor", CalculationEngine.inputText(guide.value)) }
                    .font(.footnote.weight(.semibold)).buttonStyle(.quiet)
                    .accessibilityLabel(Text(String(format: "Подставить цену работы %@ ₽".tr, price)))
            }
        }
    }
    /// Ошибка расчёта на языке приложения.
    private static func message(_ error: Error) -> String {
        (error as? CalculationFailure)?.text { $0.tr } ?? error.localizedDescription
    }
    /// Работают в объекте — расчёт сразу виден в нём и в его закупке, а не после открытия в «Моих расчётах».
    private func linkToObject(_ item: SavedCalculation) {
        ObjectLinks.shared.autoLink(.calculation, id: item.id.uuidString, title: item.kind.title,
                                    subtitle: item.result.lines.first.map { "\($0.label): \($0.formatted)" }, store: store)
    }
    private func update(_ id: String, _ text: String) {
        values[id] = text
        saved = false
        error = nil
        cityPrices = nil
        // Live result: show numbers as soon as the input is valid, without pressing the button.
        withAnimation(.snappy) { result = try? CalculationEngine.calculate(kind, values: values) }
    }
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .center, spacing: 14) {
                GradientIconTile(kind.icon, palette: kind.category.palette, size: 58)
                VStack(alignment: .leading, spacing: 3) {
                    KickerLabel(kind.category.title)
                    Text(kind.title.tr).font(.system(.title, weight: .heavy)).tracking(-0.8).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                }
            }
            StepsBar(steps: ["Размеры", "Расчёт", "Цены"], current: result == nil ? 0 : (cityPrices == nil ? 1 : 2),
                     hint: result == nil ? "впишите размеры и нажмите «Рассчитать»" : (cityPrices == nil ? "проверьте объёмы — ниже можно узнать цены по городу" : "сохраните расчёт или отправьте"))
            FeatureGuideCard(.calculator)
            if let measurementNote { InfoNote(text: measurementNote) }
            VStack(alignment: .leading, spacing: 10) {
                Text("Объект").font(.subheadline).foregroundStyle(Theme.muted)
                TextField(store.projectDisplayName, text: $object).textInputAutocapitalization(.sentences).padding(16).fieldSurface(16).onChange(of: object) { _, _ in saved = false }
            }
            ForEach(kind.fields) { field in
                VStack(alignment: .leading, spacing: 9) {
                    Text(field.title.tr).font(.subheadline).foregroundStyle(Theme.muted)
                    HStack {
                        TextField(field.id == "price" || field.id == "labor" ? "Не учитывать".tr : "0", text: Binding(get: { values[field.id] ?? "" }, set: { update(field.id, $0) }))
                            .keyboardType(.decimalPad).focused($focusedField, equals: field.id).font(.title3.monospacedDigit()).accessibilityLabel("\(field.title), \(field.unit)")
                        Text(field.unit.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                    }.padding(16).fieldSurface(16, focused: focusedField == field.id)
                    if field.id == "labor", let guide = laborGuide { laborGuideRow(guide) }
                    SurfaceShapeEntry(kind: kind, fieldID: field.id) { update($0, $1) }
                }
            }
            if let error { Label(error.tr, systemImage: "exclamationmark.circle").font(.subheadline).foregroundStyle(Theme.danger).accessibilityLabel("Ошибка: \(error)") }
            if result == nil {
                PrimaryButton(title: "Рассчитать", icon: "equal") {
                    focusedField = nil
                    do { result = try CalculationEngine.calculate(kind, values: values); error = nil; saved = false }
                    catch { result = nil; self.error = Self.message(error); Haptics.warning() }
                }
            }
            if let result {
                CalculationResultPanel(result: result)
                if let snapshot {
                    PrimaryButton(title: saved ? "Сохранено в «Мои расчёты»" : "Сохранить расчёт", icon: saved ? "checkmark" : "bookmark") {
                        if !saved { store.addCalculation(snapshot); linkToObject(snapshot); store.rememberInputs(values, for: kind); saved = true; Haptics.success() }
                    }.disabled(saved)
                    HStack(spacing: 10) {
                        Button { exportPDF(result) } label: { SecondaryActionLabel(title: "PDF", icon: "doc.richtext") }.buttonStyle(PremiumPressStyle())
                        ShareLink(item: snapshot.reportText { $0.tr }) { SecondaryActionLabel(title: "Отправить", icon: "square.and.arrow.up") }.buttonStyle(PremiumPressStyle())
                    }
                    cityPricesCard(result)
                    if !ShoppingImport.calculation(kind: kind, result: result, values: values).isEmpty {
                        NavigationLink { ShoppingListView(importing: .calculation(kind, result: result, values: values, key: "calc-" + draftID.uuidString)) } label: {
                            SecondaryActionLabel(title: "В список покупок", icon: "cart.badge.plus")
                        }
                        .buttonStyle(PremiumPressStyle())
                    }
                    // Вопрос по расчёту — голосом: помощник видит поля и результат (контекст экрана «calculator»).
                    Button { Haptics.tap(); AssistantBus.shared.listen() } label: { SecondaryActionLabel(title: "Спросить голосом", icon: "waveform") }.buttonStyle(PremiumPressStyle())
                    CallMasterButton(scope: masterScope(result))
                    // Подрядчику — объёмы без цен; своя сумма — только с «Указать мою оценку».
                    PartnerOfferWithEstimate(category: kind.category.rawValue, summary: partnerSummary(result), reference: result.labor)
                }
            }
            InfoNote(text: kind.note)
            Text("Значения по умолчанию приведены для примера. Последние введённые размеры запоминаются при сохранении расчёта.").font(.footnote).foregroundStyle(Theme.muted)
        }.padding(20) }
            .scrollDismissesKeyboard(.interactively)
            .screenBackground(mesh: false).navigationTitle(kind.title.tr).helperScreen("Калькулятор: \(kind.title)", details: kind.note).featureIntro(.calculator).navigationBarTitleDisplayMode(.inline)
            .assistantScreen("calculator", title: kind.title.tr, tools: assistantTools, details: { assistantDetails }, handle: { action in voiceHandle(action) })
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Готово") { focusedField = nil } }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { resetToDefaults() } label: { Label("Сбросить к примеру", systemImage: "arrow.counterclockwise") }
                    } label: { Image(systemName: "ellipsis.circle") }
                    .accessibilityLabel("Действия")
                }
            }
            .sheet(item: $exportFile) { file in ActivityShareSheet(items: [file.url]) }
            .onChange(of: saved) { _, now in if !now { draftID = UUID() } }
            .onAppear {
                guard !didLoad else { return }
                didLoad = true
                // Restore the last sizes the user saved for this calculator (unless AR or history passed explicit values).
                if initialValues.isEmpty, let remembered = store.lastInputs[kind.rawValue] {
                    for field in kind.fields { if let value = remembered[field.id] { values[field.id] = value } }
                    result = try? CalculationEngine.calculate(kind, values: values)
                }
                // «Цена работы» — из прайса работ (ваша цена, рынок города или ориентир × регион), если её ещё не вводили.
                if initialValues["labor"] == nil, store.lastInputs[kind.rawValue]?["labor"] == nil,
                   (values["labor"] ?? "").trimmingCharacters(in: .whitespaces).isEmpty, let guide = laborGuide {
                    values["labor"] = CalculationEngine.inputText(guide.value)
                    result = try? CalculationEngine.calculate(kind, values: values)
                }
                store.track("calculator_\(kind.rawValue)")
            }
    }
    /// Расчёт с ценами — текстом для отправки. Собираем по строкам: одной формулой Xcode это не осиливает.
    private func pricedReport(_ prices: MarketEstimate, total: Double) -> String {
        var lines: [String] = [snapshot?.reportText { $0.tr } ?? "", ""]
        lines.append(String(format: "Цены · %@".tr, prices.city))
        for item in prices.items {
            let price: String = item.hasPrice ? CalculationEngine.money(item.total) : "нет цены".tr
            var line = "• \(item.name): \(price)"
            if let url = item.sources?.first?.url { line += " — " + url }
            lines.append(line)
        }
        lines.append("Итого".tr + ": " + CalculationEngine.money(total))
        return lines.joined(separator: "\n")
    }

    /// Цены материалов из расчёта в городе пользователя — с ссылками на предложения.
    @ViewBuilder private func cityPricesCard(_ result: CalculationResult) -> some View {
        if let cityPrices {
            let total = cityPrices.items.reduce(0) { $0 + $1.total }
            VStack(alignment: .leading, spacing: 10) {
                Text(String(format: "Цены · %@".tr, cityPrices.city)).font(.footnote.weight(.bold)).foregroundStyle(Theme.muted)
                Text(CalculationEngine.money(total)).maketFont(30, .heavy, relativeTo: .title).tracking(-0.6).monospacedDigit().foregroundStyle(Theme.ink).contentTransition(.numericText(value: total))
                ForEach(cityPrices.items) { row in
                    HStack(alignment: .firstTextBaseline) {
                        Text(row.name.tr).font(.footnote).foregroundStyle(Theme.ink)
                        Spacer()
                        Text(row.hasPrice ? CalculationEngine.money(row.total) : "—").font(.footnote.weight(.semibold).monospacedDigit())
                    }
                    PriceSourceLinks(sources: row.sources ?? [], hasPrice: row.hasPrice)
                }
                ShareLink(item: pricedReport(cityPrices, total: total)) {
                    SecondaryActionLabel(title: "Отправить расчёт с ценами", icon: "square.and.arrow.up")
                }
                .buttonStyle(PremiumPressStyle())
                Text("Реальные предложения магазинов вашего города; без ссылки — ориентир.").font(.footnote).foregroundStyle(Theme.muted)
            }
            .padding(18).frame(maxWidth: .infinity, alignment: .leading).softCard()
        } else if store.usesAIServer {
            Button { Task { await findPrices(result) } } label: {
                SecondaryActionLabel(title: pricing ? "Ищем цены…" : "Цены в вашем городе — со ссылками", icon: "rublesign.circle")
            }
            .buttonStyle(PremiumPressStyle()).disabled(pricing)
            PaidNote(kind: "priceEstimate25", items: min(20, result.purchasableLines(for: kind).count))
            if let priceError { Label(priceError.tr, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.danger) }
        }
    }

    private func findPrices(_ result: CalculationResult) async {
        guard let base = AIServerConfig.marketURL else { return }
        pricing = true; priceError = nil
        defer { pricing = false }
        let items = result.purchasableLines(for: kind)
            .map { MarketEstimateRequestItem(name: "\(kind.title): \($0.label)", kind: "material", unit: $0.unit, quantity: ($0.value * 10).rounded() / 10) }
        guard !items.isEmpty else { priceError = "В этом расчёте нет материалов для поиска цен."; return }
        do {
            let asked = values
            let found = try await ServerAIClient(base: base).priceEstimate(city: store.projectCity, items: Array(items.prefix(20)))
            // Пока искали, размеры поменяли — цены не для этого расчёта.
            guard values == asked else { priceError = "Размеры изменились, пока искали цены. Нажмите ещё раз."; return }
            cityPrices = found
            Haptics.success()
        } catch {
            priceError = error.localizedDescription
        }
    }

    private func resetToDefaults() {
        values = Dictionary(kind.fields.map { ($0.id, $0.initial) }, uniquingKeysWith: { first, _ in first })
        result = try? CalculationEngine.calculate(kind, values: values)
        // Найденные цены — для прежних размеров.
        error = nil; saved = false; cityPrices = nil
    }
    private func exportPDF(_ result: CalculationResult) {
        do { exportFile = SharedFile(url: try EstimatePDFRenderer.render(printableDocument(for: result))); store.registerMeaningfulAction(); store.track("pdf_calculation") }
        catch let renderError { error = "Не удалось подготовить PDF: \(renderError.localizedDescription)" }
    }
}
/// Итог калькулятора: главная величина крупно, остальные — карточками, стоимость и «как рассчитано».
struct CalculationResultPanel: View {
    let result: CalculationResult
    @State private var formulaOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let first = result.lines.first {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        KickerLabel("Результат", icon: "sparkles")
                        Spacer()
                        Text("обновляется сразу").font(.footnote.weight(.medium)).foregroundStyle(.white.opacity(0.75))
                    }
                    Text(first.label.tr).font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.85)).padding(.top, 6)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(CalculationEngine.format(first.value)).maketFont(46, .heavy, relativeTo: .largeTitle).tracking(-1.4).monospacedDigit()
                            .contentTransition(.numericText(value: first.value)).minimumScaleFactor(0.5).lineLimit(1)
                        Text(first.unit.tr).font(.title3.weight(.bold)).foregroundStyle(.white.opacity(0.85))
                    }
                    .foregroundStyle(.white)
                    if let cost = result.cost {
                        Text(String(format: "Материалы: %@".tr, CalculationEngine.money(cost))).font(.headline).monospacedDigit().foregroundStyle(.white)
                            .contentTransition(.numericText(value: cost))
                    }
                    if let labor = result.labor {
                        Text(String(format: "Работа: %@".tr, CalculationEngine.money(labor))).font(.headline).monospacedDigit().foregroundStyle(.white)
                            .contentTransition(.numericText(value: labor))
                        if let total = result.total, result.cost != nil {
                            Text(String(format: "Итого с работой: %@".tr, CalculationEngine.money(total))).font(.title3.weight(.heavy)).monospacedDigit().foregroundStyle(.white)
                                .contentTransition(.numericText(value: total))
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.heroGradient, in: RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous).strokeBorder(Theme.goldHairline, lineWidth: 0.8))
                .shadow(color: Theme.raisedShadow, radius: 20, x: 0, y: 12)
                .animation(.spring(response: 0.4, dampingFraction: 0.85), value: first.value)
            }
            if result.lines.count > 1 {
                LazyVGrid(columns: AdaptiveGrid.tiles, spacing: 12) {
                    ForEach(Array(result.lines.dropFirst().enumerated()), id: \.element.id) { index, line in
                        VStack(alignment: .leading, spacing: 8) {
                            GradientIconTile(Self.symbol(for: line.unit), palette: IconPalette.cycle(index), size: 36)
                            Text(line.label.tr).font(.captionMedium).foregroundStyle(Theme.muted).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            Text(verbatim: CalculationEngine.format(line.value) + " " + line.unit.tr).font(.metric).foregroundStyle(Theme.ink).minimumScaleFactor(0.6).lineLimit(1)
                                .contentTransition(.numericText(value: line.value))
                        }
                        .frame(maxWidth: .infinity, minHeight: 124, alignment: .topLeading)
                        .padding(14)
                        .softCard(radius: 20)
                        .appearStagger(index: index, step: 0.04)
                    }
                }
                .animation(.spring(response: 0.4, dampingFraction: 0.85), value: result.lines.map(\.value))
            }
            if result.labor != nil {
                Text("По вашим ценам материала и работы. Без доставки и сопутствующих материалов.").font(.footnote).foregroundStyle(Theme.muted)
            } else if result.cost != nil {
                Text("По вашей цене. Без работ, доставки и сопутствующих материалов.").font(.footnote).foregroundStyle(Theme.muted)
            }
            DisclosureGroup(isExpanded: $formulaOpen) {
                Text(result.formula.tr).font(.footnote).foregroundStyle(Theme.muted).padding(.top, 10).frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                Label("Как рассчитано", systemImage: "function").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
            }
            .tint(Theme.accent)
            .padding(16)
            .softCard(radius: 20)
        }
    }

    /// Значок карточки по единице измерения.
    static func symbol(for unit: String) -> String {
        let u = unit.lowercased()
        if u.contains("м³") || u.contains("м3") { return "cube.fill" }
        if u.contains("м²") || u.contains("м2") { return "square.fill" }
        if u.contains("шт") { return "number" }
        if u.contains("кг") || u == "т" { return "scalemass.fill" }
        if u.contains("меш") { return "bag.fill" }
        if u.contains("м") { return "ruler.fill" }
        if u.contains("л") { return "drop.fill" }
        return "shippingbox.fill"
    }
}

struct CalculationHistoryView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var links = ObjectLinks.shared
    @Environment(\.dismiss) private var dismiss
    /// Чипы над списком: один калькулятор (nil — все) и «Только этот объект».
    @State private var kindFilter: CalculationKind?
    @State private var onlyObject = false

    /// Калькуляторы, что есть в истории, — в порядке появления (сначала новые).
    private var kinds: [CalculationKind] {
        var seen = Set<CalculationKind>()
        return store.calculations.map(\.kind).filter { seen.insert($0).inserted }
    }

    /// Открытый объект (не «без объекта»): для «Только этот объект».
    private var objectID: UUID? {
        guard store.inObject, let id = store.activeProjectID else { return nil }
        return id
    }

    private var filtered: [SavedCalculation] {
        let object = onlyObject ? objectID : nil
        return store.calculations.filter { item in
            if let kindFilter, item.kind != kindFilter { return false }
            if let object, links.object(of: .calculation, id: item.id.uuidString) != object { return false }
            return true
        }
    }

    var body: some View {
        let items = filtered
        MaketList {
            if store.calculations.isEmpty {
                MaketEmptyState(clip: "calc", title: "Пока нет расчётов",
                                text: "Рассчитайте материалы и сохраните результат — он появится здесь.",
                                button: "Выбрать калькулятор", plain: true) { dismiss() }
            } else if kinds.count > 1 || objectID != nil {
                filterSection
            }
            ForEach(items) { item in
                NavigationLink { SavedCalculationView(item: item) } label: { CalculationHistoryRow(item: item) }
            }.onDelete { offsets in delete(offsets.map { items[$0].id }) }
            if !store.calculations.isEmpty && items.isEmpty {
                MaketEmptyState(symbol: "line.3.horizontal.decrease.circle", title: "Ничего не найдено",
                                text: "Нет расчётов с таким фильтром.", button: "Показать все", plain: true) {
                    withAnimation(.snappy) { kindFilter = nil; onlyObject = false }
                }
                .listRowBackground(Color.clear)
            }
        }.navigationTitle("Мои расчёты").helperScreen("Мои расчёты").toolbar { if !store.calculations.isEmpty { EditButton() } }
    }

    /// «Только этот объект», «Все» и калькуляторы, что есть в истории.
    private var filterSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if objectID != nil {
                        GlassChip("Только этот объект", icon: "building.2", selected: onlyObject) { withAnimation(.snappy) { onlyObject.toggle() } }
                    }
                    if kinds.count > 1 {
                        GlassChip("Все", selected: kindFilter == nil) { withAnimation(.snappy) { kindFilter = nil } }
                        ForEach(kinds) { kind in
                            GlassChip(kind.title, icon: kind.icon, selected: kindFilter == kind) {
                                withAnimation(.snappy) { kindFilter = kindFilter == kind ? nil : kind }
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
        }
    }

    /// Удалить и 5 секунд дать «Отменить»: расчёт вернётся на своё место и в свой объект.
    private func delete(_ ids: [UUID]) {
        let store = self.store
        let removed = store.calculations.enumerated()
            .filter { ids.contains($0.element.id) }
            .map { (index: $0.offset, item: $0.element) }
        guard !removed.isEmpty else { return }
        let keys = Set(ids.map(\.uuidString))
        let removedLinks = ObjectLinks.shared.links.filter { $0.kind == ObjectLinks.Kind.calculation.rawValue && keys.contains($0.itemID) }
        for key in keys { ObjectLinks.shared.unlink(.calculation, id: key) }
        withAnimation(.snappy) { store.calculations.removeAll { ids.contains($0.id) } }
        UndoCenter.shared.offer((removed.count == 1 ? "Расчёт удалён" : "Расчёты удалены").tr) {
            var list = store.calculations
            for entry in removed where !list.contains(where: { $0.id == entry.item.id }) {
                list.insert(entry.item, at: min(entry.index, list.count))
            }
            withAnimation(.snappy) { store.calculations = list }
            for link in removedLinks {
                ObjectLinks.shared.link(.calculation, id: link.itemID, to: link.object, title: link.title, subtitle: link.subtitle)
            }
        }
    }
}

/// Строка «Моих расчётов»: калькулятор, объект, дата и сумма.
private struct CalculationHistoryRow: View {
    let item: SavedCalculation

    var body: some View {
        HStack(spacing: 12) {
            GradientIconTile(item.kind.icon, palette: item.kind.category.palette, size: 40)
            VStack(alignment: .leading, spacing: 5) {
                Text(item.kind.title.tr).font(.cardTitleSmall).foregroundStyle(Theme.ink)
                Text(item.object).font(.subheadline).foregroundStyle(Theme.muted)
                HStack {
                    Text(item.date.formatted(date: .abbreviated, time: .shortened))
                    if let total = item.result.total { Text("· \(CalculationEngine.money(total))") }
                }.font(.footnote).foregroundStyle(Theme.muted)
            }
        }.padding(.vertical, 4)
    }
}
struct SavedCalculationView: View {
    @EnvironmentObject private var store: AppStore
    let item: SavedCalculation
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                GradientIconTile(item.kind.icon, palette: item.kind.category.palette, size: 56)
                SectionTitle(eyebrow: item.date.formatted(date: .abbreviated, time: .shortened), title: item.kind.title)
            }
            VStack(alignment: .leading, spacing: 14) {
                ForEach(item.result.lines) { line in
                    HStack { Text(line.label.tr).font(.subheadline).foregroundStyle(Theme.muted); Spacer(); Text(verbatim: CalculationEngine.format(line.value) + " " + line.unit.tr).font(.subheadline.bold()).monospacedDigit().foregroundStyle(Theme.ink) }
                }
                if let cost = item.result.cost { Divider(); HStack { Text("Материалы").font(.headline).foregroundStyle(Theme.ink); Spacer(); Text(CalculationEngine.money(cost)).font(.title3.weight(.heavy)).monospacedDigit().foregroundStyle(Theme.ink) } }
                if let labor = item.result.labor {
                    if item.result.cost == nil { Divider() }
                    HStack { Text("Работа").font(.headline).foregroundStyle(Theme.ink); Spacer(); Text(CalculationEngine.money(labor)).font(.title3.weight(.heavy)).monospacedDigit().foregroundStyle(Theme.ink) }
                    if item.result.cost != nil, let total = item.result.total {
                        HStack { Text("Итого с работой").font(.headline).foregroundStyle(Theme.ink); Spacer(); Text(CalculationEngine.money(total)).font(.title3.weight(.heavy)).monospacedDigit().foregroundStyle(Theme.accent) }
                    }
                }
            }.padding(18).softCard()
            DisclosureGroup("Полный текст ведомости") { Text(item.reportText { $0.tr }).font(.footnote).textSelection(.enabled).padding(.top, 8).frame(maxWidth: .infinity, alignment: .leading) }.tint(Theme.orange)
            NavigationLink { CalculatorView(kind: item.kind, initialValues: item.values, measurementNote: item.measurementNote) } label: { SecondaryActionLabel(title: "Пересчитать с новыми размерами", icon: "arrow.triangle.2.circlepath") }.buttonStyle(PremiumPressStyle())
            ShareLink(item: item.reportText { $0.tr }) { SecondaryActionLabel(title: "Отправить", icon: "square.and.arrow.up") }.buttonStyle(PremiumPressStyle())
            SaveToObjectButton(kind: .calculation, id: item.id.uuidString, title: item.kind.title, subtitle: item.result.lines.first.map { "\($0.label): \($0.formatted)" })
        }.padding(20).readableWidth() }.screenBackground(mesh: false).navigationTitle(item.object).helperScreen(item.object).navigationBarTitleDisplayMode(.inline)
    }
}

struct AssistantChatMessage: Identifiable {
    enum Role { case client, assistant }
    let id = UUID()
    let role: Role
    var text: String
    let links: [AIAssistantLocalLink]
    var image: UIImage?

    init(role: Role, text: String, links: [AIAssistantLocalLink] = [], image: UIImage? = nil) {
        self.role = role
        self.text = text
        self.links = links
        self.image = image
    }
}

struct AIAssistantView: View {
    @EnvironmentObject private var store: AppStore
    let context: AIAssistantContext
    @State private var prompt = ""
    @State private var messages: [AssistantChatMessage] = []
    @State private var isLoading = false
    @State private var error: String?
    @State private var photoItem: PhotosPickerItem?
    @State private var attachedPhoto: UIImage?
    @State private var streamingID: UUID?
    @FocusState private var inputFocused: Bool

    private var suggestions: [String] {
        if context.lines.isEmpty {
            return ["С чего начать стройку дома в Сочи?", "Какой фундамент выбрать на склоне?", "Как не переплатить подрядчику?", "Что проверить при приёмке работ?"]
        }
        return ["Объясни смету простыми словами", "Что можно оптимизировать без потери качества?", "Какие работы идут в первую очередь?", "Где найти поставщиков дешевле?"]
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView { VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 14) {
                        GradientIconTile("sparkles", palette: .violet, size: 54)
                        VStack(alignment: .leading, spacing: 4) {
                            KickerLabel("СтройПомощник", icon: "sparkles", color: Theme.assistant)
                            Text(context.estimateType.tr).font(.system(.title2, weight: .heavy)).tracking(-0.6).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Text(context.lines.isEmpty ? "Задайте вопрос о стройке, материалах или порядке работ. Помощник не заменяет проектировщика для несущих конструкций." : "Помощник видит параметры текущего расчёта и объясняет объёмы, смету и порядок работ. Он не заменяет проектировщика для несущих конструкций.").font(.footnote).foregroundStyle(Theme.muted)
                    if store.priceServerURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        NavigationLink { PriceServerSettingsView() } label: { SecondaryActionLabel(title: "Указать адрес сервера ИИ", icon: "gearshape") }.buttonStyle(PremiumPressStyle())
                    }
                    if messages.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionHeader("Можно спросить")
                            ForEach(Array(suggestions.enumerated()), id: \.element) { index, suggestion in
                                Button { send(suggestion) } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "sparkle").font(.footnote.weight(.bold)).foregroundStyle(Theme.assistant)
                                            .frame(width: 30, height: 30).background(Theme.assistantTint, in: MaketPlate())
                                        Text(suggestion.tr).font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                                        Spacer(minLength: 4)
                                        Image(systemName: "arrow.up.right").font(.caption.weight(.bold)).foregroundStyle(Theme.assistant)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(14).softCard(radius: 18)
                                }
                                .buttonStyle(PremiumCardPressStyle()).disabled(isLoading)
                                .appearStagger(index: index)
                            }
                        }
                    }
                    ForEach(messages) { message in
                        VStack(alignment: .leading, spacing: 11) {
                            if let photo = message.image {
                                Image(uiImage: photo).resizable().scaledToFill().frame(height: 150).frame(maxWidth: .infinity).clipped().clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            Text(message.text.isEmpty && message.id == streamingID ? "…" : message.text)
                                .textSelection(.enabled)
                                .font(.body)
                                .foregroundStyle(message.role == .client ? Theme.onAccent : Theme.ink)
                            if message.role == .assistant && !message.links.isEmpty {
                                ForEach(message.links) { link in
                                    if let destination = link.destination {
                                        Link(destination: destination) {
                                            HStack(spacing: 8) {
                                                Image(systemName: "mappin.and.ellipse")
                                                Text(link.title.tr).lineLimit(2)
                                                Spacer(minLength: 0)
                                                Image(systemName: "arrow.up.right")
                                            }
                                            .font(.footnote.weight(.semibold))
                                            .foregroundStyle(Theme.accent)
                                            .padding(11)
                                            .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        }
                                    }
                                }
                            }
                            if message.role == .assistant && message.id != streamingID {
                                HStack(spacing: 16) {
                                    Button { UIPasteboard.general.string = message.text; Haptics.success() } label: { Label("Копировать", systemImage: "doc.on.doc") }
                                    ShareLink(item: message.text + "\n\n" + Brand.shareFooter) { Label("Поделиться", systemImage: "square.and.arrow.up") }
                                }
                                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(15)
                        .background {
                            if message.role == .client {
                                UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: 20, bottomTrailingRadius: 6, topTrailingRadius: 20, style: .continuous)
                                    .fill(Theme.accentGradient)
                                    .shadow(color: Theme.cardShadow, radius: 10, x: 0, y: 6)
                            } else {
                                UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: 6, bottomTrailingRadius: 20, topTrailingRadius: 20, style: .continuous)
                                    .fill(Theme.panel)
                                    .shadow(color: Theme.cardShadowTight, radius: 1, x: 0, y: 1)
                                    .shadow(color: Theme.cardShadow, radius: 12, x: 0, y: 8)
                            }
                        }
                        .padding(message.role == .client ? .leading : .trailing, 36)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .id(message.id)
                    }
                    if isLoading && streamingID == nil { HStack(spacing: 10) { ProgressView().tint(Theme.assistant); Text(context.lines.isEmpty ? "СтройПомощник думает…" : "ИИ изучает расчёт…").font(.subheadline).foregroundStyle(Theme.assistant) }.padding(15).background(Theme.assistantTint, in: MaketPlate()).shimmer().id("loading") }
                    if let error {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(error.tr, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(Theme.danger)
                            if let lastQuestion = messages.last(where: { $0.role == .client })?.text {
                                Button("Повторить вопрос") { retry(lastQuestion) }.font(.footnote.weight(.semibold)).buttonStyle(.quiet)
                            }
                        }
                    }
                }.padding(20) }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: messages.count) { _, _ in if let id = messages.last?.id { withAnimation { proxy.scrollTo(id, anchor: .bottom) } } }
                .onChange(of: messages.last?.text.count ?? 0) { _, _ in if let id = streamingID { proxy.scrollTo(id, anchor: .bottom) } }
                .onChange(of: isLoading) { _, loading in if loading { withAnimation { proxy.scrollTo("loading", anchor: .bottom) } } }
            }
            if let attachedPhoto {
                HStack(spacing: 10) {
                    Image(uiImage: attachedPhoto).resizable().scaledToFill().frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    Text("Фото будет отправлено с вопросом").font(.footnote).foregroundStyle(Theme.muted)
                    Spacer()
                    Button { self.attachedPhoto = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted).tapArea(14) }.accessibilityLabel("Убрать фото")
                }
                .padding(.horizontal, 16).padding(.top, 10)
            }
            HStack(alignment: .bottom, spacing: 10) {
                if store.usesClaude || store.usesAIServer {
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Image(systemName: "photo.badge.plus").font(.title3).frame(width: 44, height: 46).foregroundStyle(Theme.accent)
                    }
                    .disabled(isLoading)
                    .accessibilityLabel("Прикрепить фото к вопросу")
                }
                TextField(attachedPhoto == nil ? "Напишите вопрос" : "Что спросить про фото?", text: $prompt, axis: .vertical).lineLimit(1...4).focused($inputFocused).padding(12).fieldSurface(18, focused: inputFocused).disabled(isLoading)
                Button { send(prompt) } label: { Image(systemName: "arrow.up").accessibilityLabel("Отправить").font(.headline).frame(width: 46, height: 46).foregroundStyle(Theme.onAccent).background(Theme.accentGradient, in: MaketPlate()).shadow(color: Theme.cardShadow, radius: 8, x: 0, y: 5) }
                    .disabled(prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isLoading)
                    .accessibilityLabel("Отправить вопрос")
            }
            .padding(12)
            .glassCard(radius: 26)
            .padding(.horizontal, 12).padding(.bottom, 8)
        }
        .screenBackground()
        .animation(.spring(response: 0.4, dampingFraction: 0.86), value: messages.count)
        .navigationTitle("СтройПомощник").navigationBarTitleDisplayMode(.inline)
        .hidesFloatingTabBar()
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) { attachedPhoto = image }
                photoItem = nil
            }
        }
    }
    private var conversationSummary: String {
        let dialogue = messages.map { ($0.role == .client ? "Вопрос: " : "Ответ ИИ: ") + $0.text }.joined(separator: "\n\n")
        return String(("Хочу обсудить с инженером вопрос из СтройПомощника.\n\n" + dialogue).prefix(1500))
    }
    private var history: [(question: String, answer: String)] {
        var pairs: [(question: String, answer: String)] = []
        var pendingQuestion: String?
        for message in messages {
            if message.role == .client { pendingQuestion = message.text }
            else if let question = pendingQuestion { pairs.append((question: question, answer: message.text)); pendingQuestion = nil }
        }
        return pairs
    }
    private func retry(_ question: String) {
        if let index = messages.lastIndex(where: { $0.role == .client }) { messages.remove(at: index) }
        send(question)
    }
    private func send(_ text: String) {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isLoading else { return }
        let previous = history
        let photo = attachedPhoto
        prompt = ""; error = nil; isLoading = true; inputFocused = false; attachedPhoto = nil
        messages.append(AssistantChatMessage(role: .client, text: question, image: photo))
        let city = store.projectCity
        let fullContext = context.withCity(city)
        Task {
            if let stream = store.streamAssistant(question: question, context: fullContext, history: previous, image: photo) {
                // Claude: the answer appears word by word.
                let answer = AssistantChatMessage(role: .assistant, text: "")
                messages.append(answer)
                streamingID = answer.id
                do {
                    for try await chunk in stream {
                        if let index = messages.firstIndex(where: { $0.id == answer.id }) { messages[index].text += chunk }
                    }
                    Haptics.success()
                } catch {
                    self.error = error.localizedDescription; HelperCenter.shared.failed(error)
                    if let index = messages.firstIndex(where: { $0.id == answer.id }), messages[index].text.isEmpty { messages.remove(at: index) }
                }
                streamingID = nil
            } else {
                do {
                    let reply = try await store.askAssistant(question: question, context: fullContext, history: previous)
                    messages.append(AssistantChatMessage(role: .assistant, text: reply.answer, links: reply.localLinks))
                    Haptics.success()
                } catch { self.error = error.localizedDescription; HelperCenter.shared.failed(error) }
            }
            isLoading = false
        }
    }
}

enum VisualizationStyle: String, CaseIterable, Identifiable {
    case object
    case space

    var id: String { rawValue }

    var title: String {
        switch self {
        case .object: return "Объект целиком"
        case .space: return "Детали и окружение"
        }
    }

    var subtitle: String {
        switch self {
        case .object: return "Дом, баня, беседка, кровля, фасад и участок как единый образ."
        case .space: return "Интерьер, мебель, свет, терраса, дорожки и благоустройство."
        }
    }

    var promptHint: String {
        switch self {
        case .object: return "Например: современный одноэтажный дом, тёплый фасад, терраса и озеленение участка."
        case .space: return "Например: светлый интерьер, мебель из дуба, чёрные акценты, дорожки и мягкая подсветка."
        }
    }

    var icon: String {
        switch self {
        case .object: return "house.and.flag.fill"
        case .space: return "square.3.layers.3d.fill"
        }
    }
}

struct AIVisionStudioView: View {
    @EnvironmentObject private var store: AppStore
    @State private var style: VisualizationStyle
    @State private var brief = ""
    @State private var item: PhotosPickerItem?
    @State private var source: UIImage?
    @State private var result: UIImage?
    @State private var isLoading = false
    @State private var error: String?
    @State private var shareFile: SharedFile?
    @State private var showCamera = false
    @State private var showFilePicker = false
    @State private var savedToPhotos = false
    @State private var addedToProject = false

    init(initialStyle: VisualizationStyle = .object) {
        _style = State(initialValue: initialStyle)
    }

    private var stepIndex: Int {
        if result != nil { return 2 }
        let described = !brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return (source != nil || described) ? 1 : 0
    }
    private var stepHint: String {
        switch stepIndex {
        case 0: return "добавьте фото дома или участка — или сразу опишите идею словами"
        case 1: return "напишите, что изменить, и нажмите «Создать»"
        default: return "сохраните вариант в проект или опишите по‑другому и создайте ещё"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SectionTitle(eyebrow: "Фасад и участок", title: "Опишите идею —\nувидьте результат")
                StepsBar(steps: ["Фото или описание", "Что изменить", "Результат"], current: stepIndex, hint: stepHint)
                Text("Добавьте фото дома или участка — или обойдитесь без фото — и опишите словами, что хотите увидеть.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.muted)

                visualPromptComposer
                ApplePlaygroundButton(prompt: brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? style.subtitle : brief) { image in
                    result = image
                    error = nil
                    Haptics.success()
                }

                if isLoading {
                    HStack(spacing: 12) {
                        ProgressView().tint(Theme.orange)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Создаём визуализацию").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                            Text("ИИ подбирает материалы, свет и композицию…").font(.footnote).foregroundStyle(Theme.muted)
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .panelCard(17)
                }

                if let error {
                    Label(error.tr, systemImage: "exclamationmark.circle")
                        .font(.footnote)
                        .foregroundStyle(Theme.danger)
                }

                if savedToPhotos {
                    Label("Вариант сохранён в Фото", systemImage: "checkmark.circle.fill")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Theme.success)
                }

                if let result {
                    generatedConcept(result)
                }

                InfoNote(text: "Вариант помогает обсудить образ объекта. Реальные материалы, размеры, стоимость и рабочие решения уточняются по проекту и смете.")
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground(mesh: false)
        .navigationTitle("Фасад и участок").helperScreen("Фасад и участок").featureIntro(.facade)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: item) { _, item in Task { await loadPhoto(item) } }
        .fileImporter(isPresented: $showFilePicker, allowedContentTypes: [.image]) { importImage($0) }
        .sheet(isPresented: $showCamera) { CameraCaptureView(image: $source) }
        .sheet(item: $shareFile) { file in ActivityShareSheet(items: [file.url]) }
    }

    private var visualPromptComposer: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 10) {
                Menu {
                    ForEach(VisualizationStyle.allCases) { option in
                        Button {
                            withAnimation(.snappy) { style = option }
                        } label: {
                            Label(option.title.tr, systemImage: option.icon)
                        }
                    }
                } label: {
                    Label(style.title.tr, systemImage: style.icon)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(Theme.accentGradient, in: MaketPlate())
                }

                Spacer(minLength: 0)

                if source != nil {
                    Label("Фото", systemImage: "checkmark.circle.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.success)
                }
            }

            Text(style.subtitle.tr)
                .font(.footnote)
                .foregroundStyle(Theme.muted)

            if let source {
                HStack(spacing: 12) {
                    Image(uiImage: source)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 76, height: 58)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 11))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Исходное фото добавлено").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text("ИИ сохранит важные особенности объекта.").font(.footnote).foregroundStyle(Theme.muted)
                    }
                    Spacer(minLength: 0)
                    Button {
                        self.source = nil
                        item = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .frame(width: 32, height: 32)
                            .quietPlate()
                            .tapArea(6)
                    }
                    .foregroundStyle(Theme.ink)
                    .accessibilityLabel("Убрать фото")
                }
                .padding(10)
                .background(Theme.background.opacity(0.62), in: RoundedRectangle(cornerRadius: 15))
            }

            ZStack(alignment: .topLeading) {
                if brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(style.promptHint.tr)
                        .font(.body)
                        .foregroundStyle(Theme.muted)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $brief)
                    .font(.body)
                    .foregroundStyle(Theme.ink)
                    .frame(minHeight: 102)
                    .scrollContentBackground(.hidden)
                    .background(.clear)
            }

            HStack(spacing: 8) {
                Button { showCamera = true } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "camera.fill")
                            .frame(width: 38, height: 38)
                            .quietPlate()
                        Text("Камера").font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    .tapArea(3)
                }
                .accessibilityLabel("Снять фото")
                .foregroundStyle(Theme.ink)
                .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
                .accessibilityLabel("Снять камерой")

                PhotosPicker(selection: $item, matching: .images) {
                    VStack(spacing: 3) {
                        Image(systemName: "photo.on.rectangle")
                            .frame(width: 38, height: 38)
                            .quietPlate()
                        Text("Галерея").font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    .tapArea(3)
                }
                .foregroundStyle(Theme.ink)
                .accessibilityLabel("Выбрать фото из галереи")

                Button { showFilePicker = true } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "folder")
                            .frame(width: 38, height: 38)
                            .quietPlate()
                        Text("Файл").font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    .tapArea(3)
                }
                .foregroundStyle(Theme.ink)
                .accessibilityLabel("Выбрать изображение из файлов")

                Spacer(minLength: 0)

                Button { generate() } label: {
                    HStack(spacing: 7) {
                        if isLoading { ProgressView().tint(Theme.onAccent) }
                        else { Image(systemName: "arrow.up").font(.headline.weight(.bold)) }
                        Text(isLoading ? "" : "Создать").font(.subheadline.weight(.bold))
                    }
                    .frame(minWidth: 50, minHeight: 42)
                    .padding(.horizontal, isLoading ? 0 : 13)
                    .foregroundStyle(Theme.onAccent)
                    .background(Theme.accentGradient, in: MaketPlate())
                }
                .disabled(isLoading)
                .accessibilityLabel("Создать визуализацию")
            }
            PaidNote(kind: "imageEdit")
        }
        .padding(16)
        .softCard()
    }

    private func generatedConcept(_ image: UIImage) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Ваш вариант").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                    Text(style.title.tr).font(.headline).foregroundStyle(Theme.ink)
                }
                Spacer()
                Image(systemName: "sparkles").foregroundStyle(Theme.orange)
            }
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .transition(.scale(scale: 0.96).combined(with: .opacity))
            HStack(spacing: 10) {
                Button { addToDiary(image) } label: {
                    Label(addedToProject ? "В проекте" : "В проект", systemImage: addedToProject ? "checkmark" : "folder.badge.plus")
                        .frame(maxWidth: .infinity)
                        .padding(13)
                        .quietPlate(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.ink)

                Button { saveToPhotos(image) } label: {
                    Image(systemName: "square.and.arrow.down")
                        .frame(width: 46, height: 46)
                        .quietPlate(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .accessibilityLabel("Сохранить в Фото")
                .buttonStyle(.plain)
                .foregroundStyle(Theme.ink)
                .accessibilityLabel("Сохранить в Фото")

                Button { share(image) } label: {
                    Image(systemName: "square.and.arrow.up")
                        .frame(width: 46, height: 46)
                        .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .accessibilityLabel("Поделиться")
                .buttonStyle(PremiumPressStyle())
                .foregroundStyle(Theme.onAccent)
                .accessibilityLabel("Поделиться")
            }
        }
        .padding(15)
        .softCard()
    }


    private func loadPhoto(_ selection: PhotosPickerItem?) async {
        guard let selection else { return }
        do {
            guard let data = try await selection.loadTransferable(type: Data.self), let image = PhotoQuality.downsample(data) ?? UIImage(data: data) else {
                throw VisualizationError.imagePreparation
            }
            source = image
            item = nil
            error = nil
        } catch { self.error = error.localizedDescription; HelperCenter.shared.failed(error) }
    }

    private func importImage(_ importResult: Result<URL, Error>) {
        do {
            let url = try importResult.get()
            let didAccess = url.startAccessingSecurityScopedResource()
            defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            guard let image = PhotoQuality.downsample(data) ?? UIImage(data: data) else { throw VisualizationError.imagePreparation }
            source = image
            error = nil
        } catch { self.error = error.localizedDescription; HelperCenter.shared.failed(error) }
    }

    private func generate() {
        error = nil
        savedToPhotos = false
        addedToProject = false
        isLoading = true
        Task {
            do {
                let wishes = brief.trimmingCharacters(in: .whitespacesAndNewlines)
                // Запуск был без сети — возможности сервера ещё не пришли: спросить сейчас.
                if !store.photorealAvailable { await store.refreshAICapabilities(force: true) }
                if let source, store.photorealAvailable {
                    // The server's picture engines edit the source photo.
                    let english = await store.englishPrompt(wishes.isEmpty ? style.subtitle : wishes)
                    let prompt = "Transform this photo into a professional photorealistic architectural visualization. \(english). Keep the same camera angle, perspective and main geometry of the scene. Natural daylight, realistic materials and textures, high detail, magazine-quality architectural photography."
                    // Обрыв связи или возврат из фона — повтор с тем же ключом: сервер отдаёт готовый кадр.
                    let key = "facade:\(UUID().uuidString.prefix(8)):0"
                    result = try await RenderRetry.run(track: false) {
                        try await store.photorealRender(source, prompt: prompt, requestKey: key)
                    }.image
                } else if source == nil, store.picturesByDescriptionAvailable {
                    // No photo: a picture by description from the same engines.
                    let english = await store.englishPrompt(wishes.isEmpty ? style.subtitle : wishes)
                    let prompt = "Professional photorealistic architectural visualization: \(english). Realistic materials, natural daylight, every detail rendered, magazine-quality architectural photography, wide-angle lens, no people, no text."
                    result = try await store.pictureByDescription(prompt)
                } else {
                    result = try await store.createVisualization(style: style.rawValue, brief: wishes, source: source)
                }
                store.track("visualization_created")
                store.registerMeaningfulAction()
                Haptics.success()
            } catch { self.error = error.localizedDescription; HelperCenter.shared.failed(error) }
            isLoading = false
        }
    }

    private func addToDiary(_ image: UIImage) {
        do {
            try store.addProjectPhoto(image, caption: "\("Фасад и участок".tr): \(style.title.tr.lowercased())")
            error = nil
            addedToProject = true
            Haptics.success()
        } catch { self.error = error.localizedDescription; HelperCenter.shared.failed(error) }
    }

    private func saveToPhotos(_ image: UIImage) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { error = "Разрешите приложению сохранять изображения в Фото." }
                return
            }
            PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            } completionHandler: { success, saveError in
                DispatchQueue.main.async {
                    if success { savedToPhotos = true; error = nil }
                    else { error = saveError?.localizedDescription ?? "Не удалось сохранить изображение." }
                }
            }
        }
    }

    private func share(_ image: UIImage) {
        // Shared concepts carry a discreet app caption.
        guard let data = BrandGraphics.watermarked(image).jpegData(compressionQuality: 0.9) else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Концепт-\(Brand.name)-\(Int(Date().timeIntervalSince1970)).jpg")
        do {
            try data.write(to: url, options: .atomic)
            shareFile = SharedFile(url: url)
            store.track("visualization_shared")
        } catch let shareError { error = shareError.localizedDescription }
    }
}

struct CameraCaptureView: UIViewControllerRepresentable {
    @Binding var image: UIImage?
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.allowsEditing = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let parent: CameraCaptureView
        init(_ parent: CameraCaptureView) { self.parent = parent }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey : Any]) {
            parent.image = info[.originalImage] as? UIImage
            parent.dismiss()
        }
    }
}

struct PrintableEstimateLine {
    let section: String
    let title: String
    let quantity: Double
    let unit: String
    let material: Double?
    let labor: Double?
    let total: Double?
}

struct PrintableEstimate {
    let title: String
    let objectName: String
    let inputs: [String]
    let lines: [PrintableEstimateLine]
    let materialTotal: Double?
    let laborTotal: Double?
    let total: Double?
    let note: String
}

enum EstimatePDFRenderer {
    private static let page = CGRect(x: 0, y: 0, width: 595, height: 842)
    private static let left: CGFloat = 32
    private static let width: CGFloat = 531
    private static let accent = Brand.markGreen
    private static let accentDark = Brand.markGreenText
    private static let columnsX: [CGFloat] = [left, left + 22, left + 210, left + 252, left + 310, left + 385, left + 458]
    private static let columnsWidth: [CGFloat] = [20, 184, 40, 55, 70, 70, 73]
    private static let contentBottom: CGFloat = 770

    static func render(_ estimate: PrintableEstimate) throws -> URL {
        let stamp = Date().formatted(.iso8601.year().month().day()).replacingOccurrences(of: "-", with: "")
        let safeTitle = estimate.objectName.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-").prefix(40)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Смета-\(Brand.name)-\(safeTitle.isEmpty ? "объект" : String(safeTitle))-\(stamp).pdf")
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: estimate.title, kCGPDFContextAuthor as String: Brand.name, kCGPDFContextCreator as String: "Приложение \(Brand.name)"]
        let renderer = UIGraphicsPDFRenderer(bounds: page, format: format)
        try renderer.writePDF(to: url) { rendererContext in
            var y: CGFloat = 0
            var number = 0
            var pageNumber = 0
            var currentSection = ""
            @discardableResult
            func text(_ value: String, _ rect: CGRect, _ font: UIFont, _ color: UIColor = .black, _ alignment: NSTextAlignment = .left) -> CGFloat {
                let style = NSMutableParagraphStyle(); style.alignment = alignment; style.lineBreakMode = .byWordWrapping
                let attributed = NSAttributedString(string: value, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
                attributed.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
                return ceil(attributed.boundingRect(with: rect.size, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height)
            }
            func line(_ from: CGPoint, _ to: CGPoint, _ color: UIColor = UIColor(white: 0.82, alpha: 1), _ widthValue: CGFloat = 0.5) {
                let context = rendererContext.cgContext; context.setStrokeColor(color.cgColor); context.setLineWidth(widthValue); context.move(to: from); context.addLine(to: to); context.strokePath()
            }
            func footer() {
                let footerY = page.height - 46
                line(CGPoint(x: left, y: footerY), CGPoint(x: left + width, y: footerY))
                text("\(Brand.name) · \(Brand.tagline)", CGRect(x: left, y: footerY + 8, width: 440, height: 14), UIFont.systemFont(ofSize: 7), UIColor.darkGray)
                text("Стр. \(pageNumber)", CGRect(x: left + width - 80, y: footerY + 8, width: 80, height: 14), UIFont.systemFont(ofSize: 7), UIColor.darkGray, .right)
            }
            func header(_ continuation: Bool) {
                if pageNumber > 0 { footer() }
                rendererContext.beginPage(); pageNumber += 1; y = 34
                text(Brand.name.uppercased(), CGRect(x: left, y: y, width: 300, height: 20), UIFont.systemFont(ofSize: 14, weight: .black), Brand.markInk)
                text(Brand.tagline.uppercased(), CGRect(x: left, y: y + 20, width: 400, height: 16), UIFont.systemFont(ofSize: 8, weight: .semibold), UIColor.darkGray)
                y += 52; line(CGPoint(x: left, y: y), CGPoint(x: left + width, y: y), accent, 1); y += 14
                if continuation { text("Продолжение", CGRect(x: left, y: y, width: width, height: 18), UIFont.boldSystemFont(ofSize: 11)); y += 24 }
            }
            func tableHeader() {
                // Fill first, then draw the white labels on top (previously the fill covered the labels).
                rendererContext.cgContext.setFillColor(Brand.markInk.cgColor)
                rendererContext.cgContext.fill(CGRect(x: left, y: y, width: width, height: 26))
                let labels = ["№", "Работы и материалы", "Ед.", "Кол-во", "Материалы", "Работы", "Всего"]
                for index in labels.indices { text(labels[index], CGRect(x: columnsX[index] + 2, y: y + 8, width: columnsWidth[index] - 4, height: 14), UIFont.systemFont(ofSize: 7, weight: .bold), .white, index == 1 ? .left : .center) }
                y += 26
            }
            func money(_ value: Double?) -> String { value.map { CalculationEngine.money($0) } ?? "—" }

            header(false)
            y += text(estimate.title.uppercased(), CGRect(x: left, y: y, width: width, height: 48), UIFont.boldSystemFont(ofSize: 18)) + 6
            y += text("Объект: \(estimate.objectName)\nДата: \(Date().formatted(date: .long, time: .omitted))", CGRect(x: left, y: y, width: 380, height: 32), UIFont.systemFont(ofSize: 9), UIColor.darkGray) + 8
            if !estimate.inputs.isEmpty { y += text(estimate.inputs.joined(separator: " · "), CGRect(x: left, y: y, width: width, height: 60), UIFont.systemFont(ofSize: 8.5), UIColor.darkGray) + 12 }
            tableHeader()
            for row in estimate.lines {
                if row.section != currentSection {
                    currentSection = row.section
                    if y + 50 > contentBottom { header(true); tableHeader() }
                    text(currentSection.uppercased(), CGRect(x: left, y: y + 8, width: width, height: 15), UIFont.systemFont(ofSize: 8, weight: .bold), accentDark)
                    y += 24
                }
                let titleHeight = (row.title as NSString).boundingRect(with: CGSize(width: columnsWidth[1] - 4, height: 120), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: UIFont.systemFont(ofSize: 8)], context: nil).height
                let rowHeight = max(24, ceil(titleHeight) + 12)
                if y + rowHeight > contentBottom { header(true); tableHeader() }
                number += 1
                if number % 2 == 0 {
                    rendererContext.cgContext.setFillColor(UIColor(white: 0.965, alpha: 1).cgColor)
                    rendererContext.cgContext.fill(CGRect(x: left, y: y, width: width, height: rowHeight))
                }
                let values = ["\(number)", row.title, row.unit, CalculationEngine.format(row.quantity), money(row.material), money(row.labor), money(row.total)]
                for index in values.indices { text(values[index], CGRect(x: columnsX[index] + 2, y: y + 6, width: columnsWidth[index] - 4, height: rowHeight - 7), UIFont.systemFont(ofSize: index == 1 ? 8 : 7.2), UIColor.black, index == 1 ? .left : .center) }
                line(CGPoint(x: left, y: y + rowHeight), CGPoint(x: left + width, y: y + rowHeight)); y += rowHeight
            }
            if y + 190 > contentBottom { header(true) }
            y += 18
            // «Итого» — своя смета; «Цена предложения» и название — только когда заполнены реквизиты исполнителя (КП).
            let company = ProposalProfileStore.shared.profile.company.trimmingCharacters(in: .whitespacesAndNewlines)
            let totalLabel = (company.isEmpty ? "Итого" : "Цена предложения").tr
            let totals = [("Материалы".tr, estimate.materialTotal), ("Работы и техника".tr, estimate.laborTotal), (totalLabel, estimate.total)].filter { $0.1 != nil }
            for (index, item) in totals.enumerated() {
                let isTotal = index == totals.count - 1 && estimate.total != nil
                text(item.0, CGRect(x: 330, y: y, width: 115, height: 18), UIFont.systemFont(ofSize: isTotal ? 10 : 8, weight: isTotal ? .bold : .regular), isTotal ? accentDark : UIColor.darkGray)
                text(money(item.1), CGRect(x: 445, y: y - (isTotal ? 1 : 0), width: 118, height: 18), UIFont.systemFont(ofSize: isTotal ? 12 : 8, weight: .bold), .black, .right)
                y += isTotal ? 24 : 18
            }
            if !company.isEmpty, estimate.total != nil {
                y += text(company, CGRect(x: 330, y: y - 4, width: 233, height: 28), UIFont.systemFont(ofSize: 8, weight: .semibold), UIColor.darkGray, .right)
            }
            y += 10
            y += text(estimate.note, CGRect(x: left, y: y, width: width, height: 60), UIFont.systemFont(ofSize: 7.5), UIColor.darkGray) + 16
            // How to use the estimate: neutral advice, no company contacts.
            let boxHeight: CGFloat = 58
            let box = CGRect(x: left, y: y, width: width, height: boxHeight)
            rendererContext.cgContext.setFillColor(UIColor(white: 0.95, alpha: 1).cgColor)
            rendererContext.cgContext.fill(box)
            text("Как пользоваться сметой", CGRect(x: box.minX + 14, y: box.minY + 12, width: width - 28, height: 16), UIFont.boldSystemFont(ofSize: 10.5))
            text("Покажите её 2–3 подрядчикам и сравните их цены с рыночной оценкой построчно. Объёмы перед закупкой перепроверьте по проекту.", CGRect(x: box.minX + 14, y: box.minY + 30, width: width - 28, height: 28), UIFont.systemFont(ofSize: 8), UIColor.darkGray)
            y += boxHeight + 22
            if y + 20 > contentBottom { header(true) }
            text("Заказчик ____________________    Исполнитель ____________________", CGRect(x: left, y: y, width: width, height: 20), UIFont.systemFont(ofSize: 8), UIColor.darkGray)
            footer()
        }
        return url
    }
}

/// Готовые видео и фото — сразу в «Фото» (iPhone один раз спросит разрешение на добавление). true — сохранено.
enum MediaSaver {
    static func save(videos: [URL] = [], images: [UIImage] = []) async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return false }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for url in videos { PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil) }
                for image in images { _ = PHAssetChangeRequest.creationRequestForAsset(from: image) }
            }
            return true
        } catch {
            return false
        }
    }
}

/// «Сохранено в Фото» — понятно, куда делся файл; рядом — отправить сразу.
struct SavedNotice: Equatable {
    var text: String
    var files: [URL] = []
}

struct SavedNoticeBar: View {
    let notice: SavedNotice
    var onShare: (() -> Void)?
    var onClose: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(Theme.mint)
            Text(notice.text).font(.footnote.weight(.semibold)).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if let onShare, !notice.files.isEmpty {
                Button { onShare() } label: {
                    Label("Отправить", systemImage: "square.and.arrow.up").font(.footnote.weight(.bold)).foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 12).padding(.vertical, 8).background(Theme.accentGradient, in: MaketPlate())
                }
            }
            Button { onClose() } label: { Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.8)).tapArea(12) }
                .accessibilityLabel("Закрыть")
        }
        .padding(12)
        .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.goldHairline, lineWidth: 0.8))
        .padding(.horizontal, 16)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .accessibilityElement(children: .combine)
    }
}

struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: - Голос в калькуляторе: поля, расчёт, сброс, сохранение

extension CalculatorView {
    /// Инструменты открытого калькулятора: поля с id, названием и единицей — в описании calc.set.
    var assistantTools: [AssistantTool] {
        let fields = kind.fields.map { "\($0.id) — \($0.title.tr), \($0.unit.tr)" }.joined(separator: "; ")
        return [
            AssistantTool("calc.set", "Вписать значение в поле калькулятора «\(kind.title.tr)». Поля: \(fields)",
                          args: ["field": "string — id поля из списка", "value": "number — значение в единицах поля"]),
            AssistantTool("calc.calculate", "Рассчитать по введённым значениям"),
            AssistantTool("calc.reset", "Сбросить поля к значениям примера"),
            AssistantTool("calc.save", "Сохранить расчёт в «Мои расчёты»"),
        ]
    }

    /// Что видит помощник: поля с текущими значениями, результат, стоимость и пояснение калькулятора.
    @MainActor var assistantDetails: String {
        var lines = ["Калькулятор «\(kind.title.tr)» (\(kind.category.title.tr)). Объект: \(objectName)."]
        lines.append("Поля: " + kind.fields.map { field in
            let value = (values[field.id] ?? "").trimmingCharacters(in: .whitespaces)
            return "\(field.title.tr) [\(field.id)] = " + (value.isEmpty ? "не задано" : value + " " + field.unit.tr)
        }.joined(separator: "; ") + ".")
        if let result {
            lines.append("Результат: " + result.lines.map { $0.label.tr + ": " + $0.formatted }.joined(separator: "; ") + ".")
            if let cost = result.cost { lines.append("Материалы по введённой цене: \(CalculationEngine.money(cost)).") }
            if let labor = result.labor { lines.append("Работа по введённой цене: \(CalculationEngine.money(labor)).") }
            lines.append("Формула: \(result.formula)")
        } else if let error {
            lines.append("Не рассчитано: \(error.tr)")
        } else {
            lines.append("Ещё не рассчитано.")
        }
        if saved { lines.append("Расчёт сохранён в «Мои расчёты».") }
        lines.append("Пояснение: \(kind.note.tr)")
        return AssistantScreenText.clip(lines.joined(separator: "\n"))
    }

    private func resultSummary(_ result: CalculationResult?) -> String? {
        guard let result, !result.lines.isEmpty else { return nil }
        return result.lines.prefix(3).map { $0.label.tr + ": " + $0.formatted }.joined(separator: " · ")
    }

    @MainActor func voiceHandle(_ action: AssistantAction) -> AssistantOutcome? {
        switch action.name {
        case "calc.set":
            let key = (action.string("field") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let index = kind.fields.firstIndex { $0.id.lowercased() == key.lowercased() }
                ?? AssistantScreenText.match(key, in: kind.fields.map { $0.title.tr })
                ?? AssistantScreenText.match(key, in: kind.fields.map(\.title))
            guard let index, kind.fields.indices.contains(index) else {
                return AssistantScreenText.failed(String(format: "В этом калькуляторе нет поля «%@»".tr, key),
                                                  detail: kind.fields.map { $0.title.tr }.joined(separator: ", "))
            }
            let field = kind.fields[index]
            guard let value = action.number("value"), value.isFinite, value >= 0 else {
                return AssistantScreenText.failed(String(format: "Какое значение для «%@»?".tr, field.title.tr))
            }
            let text = CalculationEngine.inputText(value)
            update(field.id, text)
            let calculated = try? CalculationEngine.calculate(kind, values: values)
            return AssistantScreenText.done(field.title.tr + ": " + text + " " + field.unit.tr, detail: resultSummary(calculated))
        case "calc.calculate":
            do {
                let calculated = try CalculationEngine.calculate(kind, values: values)
                result = calculated
                error = nil
                saved = false
                Haptics.success()
                return AssistantScreenText.done("Рассчитано".tr, detail: resultSummary(calculated))
            } catch {
                result = nil
                self.error = Self.message(error)
                Haptics.warning()
                return AssistantScreenText.failed(Self.message(error))
            }
        case "calc.reset":
            resetToDefaults()
            return AssistantScreenText.done("Поля сброшены к примеру".tr)
        case "calc.save":
            guard let snapshot else { return AssistantScreenText.failed("Сначала рассчитайте".tr) }
            if !saved {
                store.addCalculation(snapshot)
                linkToObject(snapshot)
                store.rememberInputs(values, for: kind)
                saved = true
                Haptics.success()
            }
            return AssistantScreenText.done("Сохранено в «Мои расчёты»".tr)
        default:
            return nil
        }
    }
}

// MARK: - Голос в полной смете: площадь, этажи, запас, разделы

extension HouseEstimateView {
    var assistantTools: [AssistantTool] {
        let fields = "area — площадь, м²" + (kind == .house ? "; floors — этажей (1–5)" : "") + "; reserve — запас, %"
        return [
            AssistantTool("estimate.set", "Поменять параметр сметы. Поля: \(fields)",
                          args: ["field": "string — area, floors или reserve", "value": "number — значение"]),
            AssistantTool("estimate.section", "Включить или убрать раздел сметы. Разделы: \(sections.map { $0.tr }.joined(separator: ", "))",
                          args: ["section": "string — название раздела", "include": "bool — true включить, false убрать"]),
        ]
    }

    /// Снимок полей сметы для «Вернуть» после действия Ники: площадь, этажи, запас и выключенные разделы живут в экране.
    @MainActor func voiceSnapshot() -> Data? {
        var fields = settingsSnapshot
        fields["area"] = area
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(fields)
    }

    @MainActor func voiceRestore(_ data: Data) -> Bool {
        guard let fields = try? JSONDecoder().decode([String: String].self, from: data) else { return false }
        withAnimation(.snappy) {
            if let value = fields["area"] { area = value }
            if let value = fields["floors"] { floors = value }
            if let value = fields["reserve"] { reserve = value }
            if let value = fields["excluded"] { excluded = Set(value.split(separator: "\n").map(String.init)) }
        }
        return true
    }

    @MainActor func voiceHandle(_ action: AssistantAction) -> AssistantOutcome? {
        switch action.name {
        case "estimate.set":
            let field = (action.string("field") ?? "").lowercased()
            guard let value = action.number("value"), value.isFinite, value >= 0 else { return AssistantScreenText.failed("Какое значение?".tr) }
            let text = CalculationEngine.inputText(value)
            if field.contains("area") || field.contains("площад") {
                area = text
                return AssistantScreenText.done(String(format: "Площадь: %@ м²".tr, text))
            }
            if field.contains("floor") || field.contains("этаж") {
                guard kind == .house else { return AssistantScreenText.failed("Этажи — только у сметы дома".tr) }
                let count = Int(min(5, max(1, value.rounded())))
                floors = String(count)
                return AssistantScreenText.done(String(format: "Этажей: %lld".tr, count))
            }
            if field.contains("reserve") || field.contains("запас") {
                reserve = CalculationEngine.format(min(100, value))
                return AssistantScreenText.done(String(format: "Запас: %@ %%".tr, CalculationEngine.format(min(100, value))))
            }
            return AssistantScreenText.failed(String(format: "В смете нет поля «%@»".tr, field))
        case "estimate.section":
            let name = action.string("section") ?? ""
            guard let index = AssistantScreenText.match(name, in: sections.map { $0.tr }) ?? AssistantScreenText.match(name, in: sections),
                  sections.indices.contains(index) else {
                return AssistantScreenText.failed(String(format: "В смете нет раздела «%@»".tr, name), detail: sections.map { $0.tr }.joined(separator: ", "))
            }
            let section = sections[index]
            let include = action.bool("include") ?? excluded.contains(section)
            withAnimation(.snappy) { if include { excluded.remove(section) } else { excluded.insert(section) } }
            return AssistantScreenText.done(String(format: (include ? "Раздел в смете: %@" : "Раздел убран из сметы: %@").tr, section.tr))
        default:
            return nil
        }
    }
}
