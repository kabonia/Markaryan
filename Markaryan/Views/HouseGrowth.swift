import SwiftUI

// MARK: - «Дом растёт вместе с ценой» и «Из чего строить»
// Этапы, сроки и тепло — Core/HouseStages.swift, рисунок — BuildSketch, суммы — бесплатный расчёт сервера (`LiveEstimate`).

/// Дом строится на глазах: плита, коробка, крыша, отделка — и сумма растёт вместе с ним. Нажали этап — сколько он стоит.
struct HouseGrowth: View {
    let params: HouseParams
    @ObservedObject var live: LiveEstimate
    let dayRate: Double
    /// Этап на рисунке; nil — дом целиком.
    @State private var shown: HouseStage?
    @State private var playing: Task<Void, Never>?
    @State private var played = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var stages: [BuildStage] {
        guard let result = live.result else { return [] }
        return BuildStages.house(result.stageSections, total: result.totals.typical.total, dayRate: dayRate)
    }

    var body: some View {
        let stages = self.stages, area = params.area + params.basementArea
        VStack(spacing: 14) {
            VStack(spacing: 2) {
                if let shown, let sum = sum(to: shown, stages) {
                    Text(verbatim: MoneyText.short(sum)).maketFont(46, .light, relativeTo: .largeTitle, digits: true).tracking(-1.9).foregroundStyle(Theme.ink)
                        .lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText(value: sum))
                    Text(verbatim: line(shown, stages)).font(.subheadline).foregroundStyle(Theme.muted)
                } else {
                    LiveSum(live: live, area: area, note: String(format: "%@ внутри".tr, Units.area(area, digits: 0)))
                }
            }
            .frame(maxWidth: .infinity)
            BuildSketchView(sketch: params.sketch(built), wall: (shown ?? .finish) == .finish ? params.wallTint : params.bareWallTint, roof: params.roofTint, height: 244)
                .overlay(alignment: .bottomTrailing) { if stages.count > 1 { playButton } }
            if stages.count > 1 { strip(stages) }
        }
        .onChange(of: live.result != nil) { _, ready in if ready, !played { play(stages) } }
        .onChange(of: params) { _, _ in stop() }
        .onDisappear { stop() }
    }

    private var built: BuildSketch.Built {
        switch shown {
        case .foundation: return .foundation
        case .walls: return .walls
        default: return .whole
        }
    }

    private func sum(to stage: HouseStage, _ stages: [BuildStage]) -> Double? {
        let list = stages.filter { ($0.stage ?? .finish) <= stage }
        return list.isEmpty ? nil : list.reduce(0) { $0 + $1.sum }
    }

    /// «Стены: 2,2 млн ₽ · ещё 7 недель».
    private func line(_ stage: HouseStage, _ stages: [BuildStage]) -> String {
        guard let item = stages.first(where: { $0.stage == stage }) else { return "" }
        let weeks = String(format: "≈ недель: %lld".tr, item.weeks)
        return item.title.tr + ": " + MoneyText.short(item.sum) + " · " + weeks
    }

    // MARK: Этапы

    private func strip(_ stages: [BuildStage]) -> some View {
        HStack(spacing: 8) {
            ForEach(stages) { item in
                let on = shown == item.stage
                Button { Haptics.selection(); stop(); withAnimation(.snappy) { shown = on ? nil : item.stage } } label: {
                    VStack(spacing: 2) {
                        Text(item.title.tr).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                        Text(verbatim: MoneyText.short(item.sum)).font(.footnote).monospacedDigit().opacity(0.8).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity, minHeight: 52).padding(.horizontal, 4)
                    .maketChoice(on)
                }
                .buttonStyle(PressScaleStyle(scale: 0.97))
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private var playButton: some View {
        Button { Haptics.tap(); play(stages) } label: {
            Image(systemName: "play.fill").font(.body.weight(.semibold)).foregroundStyle(Theme.ink).frame(width: 44, height: 44).quietPlate()
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .padding(12)
        .accessibilityLabel(Text("Показать стройку по этапам"))
    }

    // MARK: Стройка

    private func play(_ stages: [BuildStage]) {
        played = true
        playing?.cancel()
        guard !reduceMotion, stages.count > 1 else { return }
        playing = Task { @MainActor in
            for stage in stages.compactMap(\.stage) {
                withAnimation(.snappy(duration: 0.45)) { shown = stage }
                try? await Task.sleep(for: .milliseconds(950))
                if Task.isCancelled { return }
            }
            withAnimation(.snappy) { shown = nil }
        }
    }

    private func stop() {
        playing?.cancel()
        playing = nil
        if shown != nil { shown = nil }
    }
}

extension HouseParams {
    func sketch(_ built: BuildSketch.Built) -> BuildSketch {
        .house(length: length, width: width, floors: Array(floorHeights.prefix(floors)), basement: basement, roof: roof, pitch: flatRoof ? 0 : pitch, built: built)
    }

    /// Стена, пока фасада ещё нет.
    var bareWallTint: UInt32 { ["timber", "log", "frame", "sip"].contains(walls) ? 0xC89A66 : ["brick", "ceramic"].contains(walls) ? 0xB5694A : 0xC9C8C2 }

    /// Тепло за зиму с такими стенами, ₽; `city` — чьи морозы.
    func heat(city: PriceCity, latitude: Double?) -> Double {
        let gsop = EnergyAudit.gsop(city: city.isChosen ? city.city : "Москва", latitude: latitude ?? 55.75)
        let r = HouseHeat.wall(walls, thickness: thickness, insulation: facadeInsulation == "none" ? 0 : facadeInsulationThick)
        return HouseHeat.season(length: length, width: width, heights: heights, wall: r, warmRoof: roofInsulation != "none", gsop: gsop, gas: heating != "electric")
    }
}

extension DocEstimateResult {
    /// Разделы для этапов: работа отдельно — по ней считается срок.
    var stageSections: [StageSection] { sections.map { StageSection(title: $0.title, works: $0.works.typical, total: $0.total) } }
}

// MARK: - «Из чего строить»

/// Нажали материал — видно три вещи: сколько стоит дом, сколько строить стены и во что обойдётся тепло. Все сразу — в сравнении.
struct HouseWallChoice: View {
    @Binding var params: HouseParams
    @ObservedObject var live: LiveEstimate
    let dayRate: Double
    /// Тело запроса для этих параметров: город и область знает анкета.
    let payload: (HouseParams) -> [String: Any]
    @EnvironmentObject private var store: AppStore
    @State private var facts: [WallFacts] = []
    @State private var comparing = false
    @State private var busy = false
    @State private var failed = false

    /// Что сравниваем: самое ходовое и то, что выбрано.
    private static let common = ["gasblock", "frame", "timber", "ceramic", "brick"]
    private var kinds: [String] { Self.common.contains(params.walls) ? Self.common : [params.walls] + Self.common }

    var body: some View {
        ParamCard("Из чего строить", icon: "square.grid.3x3.fill") {
            OptionChips(HouseOptions.walls, selection: Binding(get: { params.walls }, set: { params.walls = $0; params.wallThick = 0 }))
            OptionChips((HouseOptions.thickness[params.walls] ?? []).map { (String($0), String(format: "%lld мм".tr, $0)) },
                        selection: Binding(get: { String(params.thickness) }, set: { params.wallThick = Int($0) ?? 0 }), title: "Толщина стены")
            if let now = current { MaketNumbers(items: numbers(now)) }
            if comparing { table } else {
                MaketButton(title: "Сравнить материалы", icon: "rectangle.split.3x1", primary: false, fill: true) { withAnimation(.snappy) { comparing = true }; Task { await compare() } }
            }
        }
        .onChange(of: compareKey) { _, _ in if comparing { Task { await compare() } } }
    }

    /// Выбранный материал — по сумме, которая уже на экране.
    private var current: WallFacts? { live.result.flatMap { Self.facts(params, $0, dayRate: dayRate, store: store) } }

    private func numbers(_ item: WallFacts) -> [(value: String, label: String)] {
        [(value: MoneyText.short(item.walls), label: "стены".tr), (value: "\(item.weeks)", label: "недель на стены".tr), (value: MoneyText.short(item.heat), label: "тепло за зиму".tr)]
    }

    private static func facts(_ p: HouseParams, _ result: DocEstimateResult, dayRate: Double, store: AppStore) -> WallFacts? {
        let sections = result.stageSections
        guard let walls = sections.first(where: { $0.title == "Стены и перегородки" }) else { return nil }
        return WallFacts(id: p.walls, total: result.totals.typical.total, walls: walls.total, weeks: BuildStages.weeks(works: walls.works, dayRate: dayRate, crew: BuildStages.houseCrew, wait: 0),
                         heat: p.heat(city: store.priceCity, latitude: store.userRegion?.latitude))
    }

    // MARK: Сравнение

    /// Всё, кроме самих стен: поменяли размеры или крышу — сравнение считается заново.
    private var compareKey: String {
        var other = params
        other.walls = ""
        other.wallThick = 0
        return OwnEstimate.answers(other) + store.priceCity.city
    }

    private func compare() async {
        let key = compareKey
        busy = true
        failed = false
        defer { busy = false }
        try? await Task.sleep(for: .milliseconds(400))
        guard key == compareKey else { return }
        var out: [WallFacts] = []
        for kind in kinds {
            var other = params
            other.walls = kind
            other.wallThick = 0
            // Тяжёлым стенам нужен жёсткий фундамент: на винтовых сваях их не посчитать — и сравнивать нечего.
            guard !other.needsRigidBase else { continue }
            guard let result = try? await HouseEstimateAPI.post("v1/house/estimate", body: payload(other)) else { continue }
            guard key == compareKey else { return }
            if let item = Self.facts(other, result, dayRate: dayRate, store: store) { out.append(item) }
        }
        failed = out.isEmpty
        withAnimation(.snappy) { facts = out.sorted { $0.total < $1.total } }
    }

    @ViewBuilder private var table: some View {
        if failed {
            HStack(spacing: 12) {
                Text("Сравнить не вышло: нет связи.").foregroundStyle(Theme.danger)
                Spacer(minLength: 0)
                MaketLink("Повторить", chevron: false) { Task { await compare() } }
            }
        } else if facts.isEmpty {
            HStack(spacing: 10) { ProgressView(); Text("Считаем дом из каждого материала…").foregroundStyle(Theme.muted) }.frame(minHeight: 44)
        } else {
            VStack(spacing: 0) { ForEach(facts) { row($0) } }.opacity(busy ? 0.55 : 1)
            Text("Дом целиком, срок одних стен и отопление за зиму по обычным тарифам. Тепло — оценка: точнее скажет проект.").font(.footnote).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ item: WallFacts) -> some View {
        let on = item.id == params.walls
        let cheap = facts.map(\.total).min() == item.total, quick = facts.map(\.weeks).min() == item.weeks, warm = facts.map(\.heat).min() == item.heat
        return Button { Haptics.selection(); withAnimation(.snappy) { params.walls = item.id; params.wallThick = 0 } } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text((HouseOptions.walls.first { $0.0 == item.id }?.1 ?? item.id).tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                    Spacer(minLength: 8)
                    Text(verbatim: MoneyText.short(item.total)).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(cheap ? Theme.success : Theme.ink)
                }
                HStack(spacing: 14) {
                    Text(verbatim: String(format: "недель: %lld".tr, item.weeks)).foregroundStyle(quick ? Theme.success : Theme.muted)
                    Text(verbatim: String(format: "тепло %@".tr, MoneyText.short(item.heat))).foregroundStyle(warm ? Theme.success : Theme.muted)
                }
                .font(.subheadline)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background { if on { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.accentTint) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
