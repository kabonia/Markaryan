import SwiftUI

// MARK: - Студия, «Уложиться в сумму»: ведёте сумму — отделка меняется прямо в 3D

struct StudioBudgetCard: View {
    @ObservedObject var studio: ProStudioController
    /// Уровень ремонта — настройка объекта: в примере его не меняем.
    let isObject: Bool
    @EnvironmentObject private var store: AppStore
    @State private var options: [RoomBudget.Option] = []
    @State private var sum = 0.0
    @State private var chosen: RoomBudget.Choice = .now
    /// Каким был уровень до подбора и какая правка студии — наша: её заменяем, а не копим.
    @State private var start: (tier: WorkTier?, rooms: [StudioRoom])?
    @State private var mine: (revision: Int, rooms: [StudioRoom])?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let range = RoomBudget.range(options) {
                VStack(spacing: 2) {
                    Text(verbatim: MoneyText.short(sum)).maketFont(48, .light, relativeTo: .largeTitle, digits: true).tracking(-2).foregroundStyle(Theme.ink)
                        .lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText(value: sum))
                    Text(verbatim: caption).font(.subheadline).foregroundStyle(tight ? Theme.danger : Theme.muted).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
                Slider(value: $sum, in: range, step: 1_000) { Text("Сумма") } onEditingChanged: { editing in if !editing { settle() } }
                    .tint(Theme.accent)
                    .reelSpot("Сумма")
                    .accessibilityValue(Text(verbatim: MoneyText.short(sum)))
                facts
                if chosen != .now { MaketButton(title: "Вернуть как было", icon: "arrow.uturn.backward", primary: false, fill: true) { back() } }
            } else {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Считаем варианты…").font(.subheadline).foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity, minHeight: 90)
            }
        }
        .padding(16)
        .softCard()
        .task { await count() }
        .onReceive(StudioReel.bus) { word in
            guard let range = RoomBudget.range(options) else { return }
            let wide = range.upperBound - range.lowerBound
            if word == "sum-ask" { StudioReel.part = wide > 0 ? (sum - range.lowerBound) / wide : 0.5 }
            if word == "sum-end" { settle() }
            if word.hasPrefix("sum "), let part = Double(word.dropFirst(4)) { sum = ((range.lowerBound + wide * part) / 1_000).rounded() * 1_000 }
        }
    }

    private var picked: RoomBudget.Option? { RoomBudget.pick(options, under: sum) }
    private var tight: Bool { (picked?.total ?? 0) > sum + 0.5 }

    private var caption: String {
        guard let picked else { return "" }
        let real = MoneyText.short(picked.total)
        if tight { return String(format: "Дешевле %@ не выйдет: мебель остаётся вашей".tr, real) }
        return String(format: "по смете выйдет %@".tr, real)
    }

    // MARK: Что получится

    private var facts: some View {
        let choice = picked?.choice ?? .now
        let room = (start?.rooms ?? studio.rooms).first { $0.proposal != nil }
        let floorNow = room?.proposal?.floor.pattern ?? "", wallsNow = room?.proposal?.walls.pattern ?? ""
        let floor = choice.step.flatMap { RoomBudget.floor($0, now: floorNow) }.flatMap { id in FinishCatalog.floors.first { $0.id == id }?.name.tr }
        let walls = choice.step.flatMap { RoomBudget.walls($0, now: wallsNow) }.map { id in WallFinishCatalog.finish(id)?.name.tr ?? "Краска".tr }
        let tier = (choice.tier ?? start?.tier)?.title ?? "Как в дизайне"
        let columns = [GridItem(.flexible(), spacing: 16, alignment: .top), GridItem(.flexible(), alignment: .top)]
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
            fact("Пол", floor ?? "как сейчас".tr)
            fact("Стены", walls ?? "как сейчас".tr)
            if isObject { fact("Уровень ремонта", tier.tr) }
            if studio.estimate.furniture >= 1 { fact("Мебель отдельно", StudioMoney.full(studio.estimate.furniture)) }
        }
    }

    private func fact(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title.tr).font(.footnote).foregroundStyle(Theme.muted)
            Text(verbatim: value).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: Расчёт

    /// Каждый вариант — настоящей сметой; между вариантами отдаём экран, чтобы палец не ждал.
    private func count() async {
        guard start == nil else { return }
        let rooms = studio.rooms, tier = store.objectPriceSettings.tier
        start = (tier, rooms)
        var out: [RoomBudget.Option] = []
        for choice in RoomBudget.choices(tier: tier, canChangeTier: isObject) {
            var settings = store.objectPriceSettings
            if let tier = choice.tier { settings.tier = tier }
            let designs = rooms.map { room -> (plan: FloorPlan, proposal: DesignProposal?) in
                (room.plan, room.proposal.map { RoomBudget.design($0, step: choice.step).placed(in: room.plan) })
            }
            let options = isObject ? store.studioEstimateOptions(settings) : StudioEstimate.defaultOptions ?? .init()
            let total = RepairQuote.studio(designs, options: options, floor: studio.levels.count > 1).estimate.repair
            out.append(RoomBudget.Option(choice: choice, total: total))
            await Task.yield()
            if Task.isCancelled { start = nil; return }
        }
        let now = out.first { $0.choice == .now }?.total ?? 0
        if let range = RoomBudget.range(out) { sum = min(max((now / 1_000).rounded(.up) * 1_000, range.lowerBound), range.upperBound) }
        options = out
    }

    // MARK: Применить

    /// Палец отпустили — отделка меняется в 3D одним шагом «Отменить».
    private func settle() {
        guard let choice = picked?.choice, choice != chosen else { return }
        Haptics.selection()
        undoMine()
        put(choice)
        chosen = choice
    }

    private func back() {
        Haptics.tap()
        undoMine()
        if isObject, let start, store.objectPriceSettings.tier != start.tier { store.chooseTier(start.tier) }
        chosen = .now
        let now = options.first { $0.choice == .now }?.total ?? sum
        withAnimation(.snappy) { sum = (now / 1_000).rounded(.up) * 1_000 }
    }

    /// Прошлый подбор убираем целиком; после него меняли что‑то ещё — возвращаем пол и стены, которые он положил.
    private func undoMine() {
        guard let mine else { return }
        self.mine = nil
        if mine.revision == studio.revision { studio.undo() } else if let start { studio.restoreFinishes(start.rooms, laid: mine.rooms) }
    }

    private func put(_ choice: RoomBudget.Choice) {
        if isObject, let start {
            let tier = choice.tier ?? start.tier
            if store.objectPriceSettings.tier != tier { store.chooseTier(tier) }
        }
        guard let step = choice.step else { return }
        let before = studio.revision
        studio.batch {
            for index in studio.rooms.indices {
                guard let design = studio.rooms[index].proposal else { continue }
                if let id = RoomBudget.floor(step, now: design.floor.pattern), id != design.floor.pattern, let floor = FinishCatalog.floors.first(where: { $0.id == id }) {
                    studio.setFloor(floor, room: index)
                }
                if let id = RoomBudget.walls(step, now: design.walls.pattern), id != design.walls.pattern {
                    if let pattern = WallFinishCatalog.finish(id) { studio.setWallPattern(pattern, room: index) } else { studio.setWallPaint(FinishCatalog.walls[0], room: index) }
                }
            }
        }
        if studio.revision != before { mine = (studio.revision, studio.rooms) }
    }
}
