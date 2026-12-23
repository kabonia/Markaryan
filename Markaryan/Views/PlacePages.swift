import SwiftUI
import UIKit

// MARK: - Страницы мест, у которых своего экрана ещё не было
// Каркас: каждая страница рабочая, собрана из готовых экранов и деталей. Раздел‑хозяин (PLACES.md) заменяет её своей —
// одной строкой в PlaceScreen; тогда страницу отсюда удалить.

// MARK: Объект

/// «Все комнаты» открытого объекта: сканы и планы списком. Хозяин — обмер.
struct AllRoomsPage: View {
    @EnvironmentObject private var store: AppStore

    var body: some View { MaketPlanLibraryView(workspaceID: store.activeProjectID ?? AppStore.looseWorkID) }
}

/// «Сколько купить» одной комнаты. Хозяин — комната.
struct RoomBuyingPage: View {
    let id: UUID
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open

    var body: some View {
        if let plan = store.floorPlans.first(where: { $0.id == id }) {
            RoomMaterialsView(plan: plan)
        } else {
            MaketEmptyState(clip: "blank", title: "Сначала нужна комната", button: "Добавить комнату", icon: "plus", page: true) { open(.addRoom) }
        }
    }
}

/// «Цена этого дизайна» одной комнаты; дизайна ещё нет — сначала он, а не пустая цена. Хозяин — комната.
struct RoomPricePage: View {
    let id: UUID
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open

    var body: some View {
        if let plan = store.floorPlans.first(where: { $0.id == id }), let design = plan.proposals.last {
            MarketEstimateView(plan: plan, proposal: design)
        } else {
            MaketEmptyState(clip: "dphoto", title: "Сначала сделайте дизайн этой комнаты", text: "Цена считается по его материалам и мебели.",
                            button: "Сделать дизайн", icon: "wand.and.stars", page: true) { open(.room(id, .design)) }
                .navigationTitle("Цена этого дизайна")
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// «Дом снаружи» — готовый макет по номеру обмера. Хозяин — обмер.
struct HousePage: View {
    let id: String
    @State private var scan: HouseScanUploader.Remote?
    @State private var failed = false
    @Environment(\.openPlace) private var open

    var body: some View {
        Group {
            if let scan {
                HouseResultView(scan: scan)
            } else if failed {
                MaketEmptyState(clip: "house", title: "Макет дома не загрузился", text: "Проверьте интернет и попробуйте ещё раз.",
                                button: "Повторить", icon: "arrow.clockwise", page: true) { Task { await load() } }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).screenBackground()
            }
        }
        .hidesFloatingTabBar()
        .task { await load() }
    }

    private func load() async {
        failed = false
        let all = try? await HouseScanUploader()?.list()
        scan = all?.first { $0.id == id && $0.result != nil }
        failed = scan == nil
    }
}

/// «Путь ремонта» — шесть этапов. Хозяин — работы («Уже сделано», «Не нужно», «Мы уже здесь» придут с его экраном).
struct RepairPathView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        let path = MaketPath.active(store)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                summary(path)
                MaketActionGroup {
                    ForEach(MaketStage.allCases) { stage in
                        PlaceLink(place: .stage(stage.number)) { row(stage, path: path) }
                            .buttonStyle(PressScaleStyle(scale: 0.98))
                    }
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Путь ремонта")
        .navigationBarTitleDisplayMode(.inline)
        .helperScreen("Путь ремонта")
    }

    private func summary(_ path: MaketPath) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(path.stepLine).maketFont(21, .black, relativeTo: .title3).tracking(-0.5).foregroundStyle(Theme.onHero)
            MaketRuler(progress: path.overall)
        }
        .maketHero()
    }

    private func row(_ stage: MaketStage, path: MaketPath) -> some View {
        let done = path.isDone(stage)
        let now = path.current == stage
        return MaketActionRowLabel(symbol: stage.symbol, title: stage.title, detail: path.detail(stage),
                                   value: done ? "Готово" : (now ? "Сейчас" : nil), valueKind: done ? .success : .accent,
                                   separator: stage != MaketStage.allCases.last)
    }
}

/// «Паспорт объекта»: сведения, погода, дневник, участок у дома и копия. Хозяин — работы.
struct PassportPage: View {
    @EnvironmentObject private var store: AppStore

    private var line: String {
        let passport = store.passport
        let area = store.floorPlans.reduce(0) { $0 + $1.area }
        let parts = [store.objectKind.title.tr, passport.address, area >= 0.5 ? Units.area(area, digits: 0) : ""]
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MaketActionGroup {
                    NavigationLink { ObjectPassportView() } label: {
                        MaketActionRowLabel(symbol: "building.2", title: store.projectDisplayName, detail: line, clip: "passport")
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                }
                SiteWeatherCard()
                MaketActionGroup {
                    place(.diary, "book.closed", "Дневник", "о чём договорились, с датой", separator: true)
                    if store.objectKind == .house { place(.parcel, "map", "Участок", "границы и можно ли строить", separator: true) }
                    place(.checklists, "checklist", "Что проверять по ходу ремонта", "списки по этапам", separator: true)
                    NavigationLink { WorkHubView() } label: {
                        MaketActionRowLabel(symbol: "calendar.badge.clock", title: "Этапы, срок и риски", detail: "вехи объекта и «успеем ли»", separator: true)
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                    NavigationLink { ProjectsTabView() } label: {
                        MaketActionRowLabel(symbol: "doc.richtext", title: "Сводка объекта", detail: "всё одним PDF, отчёт, ссылка подрядчику")
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                }
                if store.inObject { ObjectBackupCard() }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Паспорт объекта")
        .navigationBarTitleDisplayMode(.inline)
        .helperScreen("Паспорт объекта")
    }

    private func place(_ place: AppPlace, _ symbol: String, _ title: String, _ detail: String, separator: Bool) -> some View {
        PlaceLink(place: place) { MaketActionRowLabel(symbol: symbol, title: title, detail: detail, separator: separator) }
            .buttonStyle(PressScaleStyle(scale: 0.98))
    }
}

// MARK: Дизайн

/// «Окна и двери» всего объекта. Хозяин — обмер.
struct OpeningsPage: View {
    @EnvironmentObject private var store: AppStore
    var body: some View { OpeningsListView(plans: store.floorPlans, embedded: true) }
}

/// «Чертежи» открытого объекта: квартира одним комплектом или последняя комната. Хозяин — чертежи.
struct DrawingsPage: View {
    /// Комплект одной комнаты; nil — всего объекта.
    var roomID: UUID?
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @State private var request: DrawingRequest?
    @State private var ready = false

    var body: some View {
        Group {
            if let request {
                DrawingSetView(source: request.source, objectName: request.name, address: request.address, engineering: request.engineering,
                               embedded: true)
            } else if ready {
                MaketEmptyState(clip: "draw", title: "Сначала нужна комната", text: "Чертежи соберутся сами по размерам комнаты.",
                                button: "Добавить комнату", icon: "plus", page: true) { open(.addRoom) }
                    .navigationTitle("Чертежи")
            } else {
                Color.clear.screenBackground()
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .hidesFloatingTabBar(request != nil)
        .onAppear(perform: load)
        .onChange(of: store.floorPlans.count) { load() }
    }

    private func load() {
        if request == nil || store.floorPlans.isEmpty { request = roomID == nil ? DrawingRequest.forObject(store) : ofRoom }
        ready = true
    }

    private var ofRoom: DrawingRequest? {
        guard let plan = store.floorPlans.first(where: { $0.id == roomID }) else { return nil }
        let name = [store.projectDisplayName, plan.name].filter { !$0.isEmpty }.joined(separator: ". ")
        return DrawingRequest(source: .room(plan, plan.proposals.last), name: name, address: store.passport.address,
                              engineering: DrawingExport.engineering(store))
    }
}

// MARK: Деньги

/// «Сколько стоит ремонт»: один вопрос «Что считаем?» и четыре ответа, первым — подходящий объекту. Хозяин — смета.
struct PriceQuestionPage: View {
    @EnvironmentObject private var store: AppStore

    private struct Answer: Identifiable {
        let id: String
        let symbol: String
        let title: String
        let detail: String
        let place: AppPlace?
        var priceKind: String? = nil
    }

    private var answers: [Answer] {
        let flat = Answer(id: "flat", symbol: "sofa.fill", title: "Квартира или комната", detail: "отделка и мебель по вашим комнатам", place: nil)
        let house = Answer(id: "house", symbol: "house.fill", title: "Дом", detail: "фундамент, коробка, кровля, инженерия", place: .houseEstimate)
        let metal = Answer(id: "metal", symbol: "square.stack.3d.up.fill", title: "Навес, ангар, забор", detail: "металл, монтаж и доставка", place: .metalEstimate)
        let docs = Answer(id: "docs", symbol: "doc.text.magnifyingglass", title: "По документам", detail: "чертежи, задание или готовая смета",
                          place: .estimateDocs, priceKind: "smeta")
        return store.objectKind == .house ? [house, flat, metal, docs] : [flat, house, metal, docs]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Что считаем?").screenTitleStyle()
                    Text(String(format: "Цены: %@ · материалы, работы и техника".tr, store.projectCity)).captionStyle()
                }
                MaketActionGroup {
                    ForEach(answers) { answer in link(answer) }
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Сколько стоит ремонт")
        .navigationBarTitleDisplayMode(.inline)
        .helperScreen("Сколько стоит ремонт")
    }

    /// «Квартира или комната» — шаг этого же экрана, у остальных ответов есть своё место.
    @ViewBuilder private func link(_ answer: Answer) -> some View {
        if let place = answer.place {
            PlaceLink(place: place) { row(answer) }.buttonStyle(PressScaleStyle(scale: 0.98))
        } else {
            NavigationLink { ApartmentEstimateHubView() } label: { row(answer) }.buttonStyle(PressScaleStyle(scale: 0.98))
        }
    }

    private func row(_ answer: Answer) -> some View {
        MaketActionRowLabel(symbol: answer.symbol, title: answer.title, detail: answer.detail, priceKind: answer.priceKind,
                            separator: answer.id != answers.last?.id)
    }
}

/// Сохранённый расчёт по номеру. Хозяин — смета.
struct SavedCalculationPage: View {
    let id: UUID
    @EnvironmentObject private var store: AppStore

    var body: some View {
        if let item = store.calculations.first(where: { $0.id == id }) {
            SavedCalculationView(item: item)
        } else {
            MaketEmptyState(symbol: "trash", title: "Расчёт удалён", page: true)
        }
    }
}

/// «Предложение заказчику»: из какой сметы и что уже выдано. Хозяин — смета.
struct ProposalPage: View {
    @ObservedObject private var docs = DocEstimateCenter.shared
    @ObservedObject private var history = ProposalHistoryStore.shared
    @Environment(\.openPlace) private var open
    @State private var making: Making?

    private struct Making: Identifiable {
        let id: String
        let result: DocEstimateResult
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader("Из какой сметы?")
                if docs.saved.isEmpty {
                    MaketEmptyState(clip: "smeta", title: "Смет пока нет", text: "Посчитайте смету — предложение соберётся из неё.",
                                    button: "Посчитать") { open(.price) }
                } else {
                    estimates
                }
                if !history.records.isEmpty {
                    NavigationLink { ProposalHistoryView() } label: {
                        MaketActionRowLabel(symbol: "tray.full", title: "Выданные", detail: "\(history.records.count)")
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                    .padding(.horizontal, 14)
                    .softCard()
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Предложение заказчику")
        .navigationBarTitleDisplayMode(.inline)
        .helperScreen("Предложение заказчику")
        .sheet(item: $making) { ProposalExportSheet(result: $0.result) }
    }

    private var estimates: some View {
        MaketActionGroup {
            ForEach(docs.saved) { item in
                MaketActionRow(symbol: "doc.text", title: item.title, detail: CalculationEngine.money(item.total),
                               separator: item.id != docs.saved.last?.id) {
                    if let result = docs.result(item.id) { making = Making(id: item.id, result: result) }
                }
            }
        }
    }
}

// MARK: Работы

/// «Пригласить»: общий доступ к объекту. Хозяин — работы.
struct InvitePage: View {
    var body: some View {
        ScrollView {
            ObjectShareCard().padding(20).readableWidth()
        }
        .screenBackground()
        .navigationTitle("Пригласить")
        .navigationBarTitleDisplayMode(.inline)
        .helperScreen("Пригласить")
    }
}
