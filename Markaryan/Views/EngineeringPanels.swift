import SwiftUI
import UIKit

// MARK: - «Электрика и трубы»: карточка точки, трубы, замечания и стены; слои, щиток (однолинейная схема), проверка,
// материалы и деньги, «Уточните», настройки схемы, справка по нормам. Всё — из готового `EngineeringReady`, без расчётов
// в `body` сверх подписей.

// MARK: Карточка

/// Что показать в карточке выбранного: две главные цифры — сразу, остальное и нормы — под «Подробнее».
struct EngCardModel {
    var title = ""
    var subtitle = ""
    var color: Color = Theme.accent
    /// Главное крупно: (подпись, значение) — уже переведено.
    var main: [(String, String)] = []
    /// Что сделать — у замечания; уже переведено.
    var action = ""
    /// (ключ каталога строк, значение без перевода)
    var rows: [(String, String)] = []
    var norms: [EngNorm] = []
    var wall: EngWall?
    var reset: String?
    var note: String?

    init(ready: EngineeringReady, selection: EngSelection) {
        let plan = ready.plan
        switch selection {
        case .device(let id):
            guard let device = plan.device(id) else { return }
            self.device(device, plan: plan)
        case .run(let id):
            guard let run = plan.run(id) else { return }
            self.run(run, plan: plan)
        case .issue(let id, _):
            guard let group = ready.group(id), let issue = ready.issue(selection) else { return }
            self.issue(issue, group: group, plan: plan)
        case .wall:
            return
        }
        // Нормы — из набора страны схемы (у замечаний — уже из него).
        norms = norms.compactMap { EngNorms.localized($0, plan.standard) }
        if plan.standard == .us, case .device(let id) = selection, let device = plan.device(id) {
            if EngElectric.isReceptacle(device.kind), plan.room(device.roomID)?.living == true { norms.append(EngNorms.wallReceptacles) }
            if plan.circuit(device.circuit)?.afci == true { norms.append(EngNorms.afci) }
        }
    }

    /// Чем мерить на стройке: от угла и от пола, а у света на потолке — от стен.
    private mutating func place(_ device: EngDevice, plan: EngineeringPlan) {
        if let spot = plan.spot(device) {
            main.append((spot.cornerTitle.tr, Units.length(spot.fromCorner)))
            if spot.fromFloor > 0 { main.append(("От пола".tr, Units.length(spot.fromFloor))) }
        } else if let gaps = plan.ceilingGaps(device) {
            main.append(("От стен".tr, String(format: "%@ и %@".tr, Units.length(gaps.first), Units.length(gaps.second))))
        }
    }

    private mutating func device(_ device: EngDevice, plan: EngineeringPlan) {
        let room = plan.room(device.roomID)
        title = device.kind.title.tr
        subtitle = [room?.name.tr, device.purpose.isEmpty ? nil : device.purpose.tr].compactMap { $0 }.joined(separator: " · ")
        color = EngPalette.color(device.layer)
        place(device, plan: plan)
        if let circuit = plan.circuit(device.circuit) { group(circuit) }
        switch device.kind {
        case .radiator:
            if let watts = device.value {
                rows.append(("Мощность", String(format: "≈ %ld %@", Int(watts.rounded()), "Вт".tr)))
                if device.height > 0 { rows.append(("Секций (≈ 180 Вт)", "\(EngHeating.sections(watts))")) }
            }
        case .exhaust, .supplyValve:
            if let rate = device.value { rows.append(("Расход воздуха", String(format: "%ld %@", Int(rate.rounded()), "м³/ч".tr))) }
        case .floorHeating:
            if let watts = device.value {
                rows.append(("Площадь", Units.area(watts / 150, digits: 1)))
                rows.append(("Мощность", String(format: "≈ %ld %@", Int(watts.rounded()), "Вт".tr)))
            }
        case .coldOutlet, .hotOutlet, .drainOutlet, .sewerRiser:
            if !device.detail.isEmpty { rows.append(("Диаметр", device.detail)) }
        case .panel:
            if let panel = plan.panel {
                rows.append(("Корпус", String(format: "%ld %@ · %@ %ld", panel.enclosure, "модулей".tr, "занято".tr, panel.modules)))
                rows.append(("Вводной автомат", panel.mainTitle))
                rows.append(("Разрешённая мощность", String(format: "%.0f %@ · %@", panel.allowedPower, "кВт".tr,
                                                            panel.phases == 3 ? "3 фазы".tr : "1 фаза".tr)))
            }
        default:
            break
        }
        if device.kind == .wetSocket { rows.append(("Степень защиты", "IP44")) }
        if device.assumed { note = "Место принято приложением — уточните по месту.".tr }
        if device.moved { reset = device.id; note = "Перенесено вручную — трассы и проверка пересчитаны.".tr }
        norms = EngCardModel.norms(device, wet: room?.wet ?? false)
        wall = EngCardModel.wall(device.position, room: room)
    }

    private mutating func run(_ run: EngRun, plan: EngineeringPlan) {
        let room = plan.room(run.roomID)
        title = run.layer.title.tr
        subtitle = [run.target.tr, room?.name.tr].compactMap { $0 }.joined(separator: " · ")
        color = EngPalette.color(run.layer)
        main = [((run.diameter == nil ? "Кабель" : "Труба").tr, run.size), ("Длина".tr, run.paired ? Units.length(run.length) + " × 2" : Units.length(run.length))]
        if let slope = run.slope { rows.append(("Уклон", EngText.slope(slope))) }
        if run.inFloor { rows.append(("Прокладка", "в стяжке пола, без соединений".tr)) }
        if let circuit = plan.circuit(run.circuit) { group(circuit) }
        switch run.layer {
        case .power, .lighting: norms = [EngNorms.wiringZones, EngNorms.cableSizes, EngNorms.pipeParallel]
        case .lowVoltage: norms = [EngNorms.lowVoltage]
        case .coldWater, .hotWater: norms = [EngNorms.collector, EngNorms.riserProperty]
        case .sewer: norms = [EngNorms.sewerSlope, EngNorms.riserProperty]
        case .heating: norms = [EngNorms.radiators, EngNorms.heatPower]
        case .ventilation: norms = [EngNorms.ventRates]
        case .gas: norms = [EngNorms.gasWorks, EngNorms.pipeParallel]
        }
        if let last = run.nodes.last { wall = EngCardModel.wall(last.plan, room: room) }
    }

    /// Замечание обычными словами: что не так и что сделать; слова инженера и норма — под «Подробнее».
    private mutating func issue(_ issue: EngIssue, group: EngIssueGroup, plan: EngineeringPlan) {
        title = group.advice.title.tr
        action = group.advice.action.tr
        subtitle = EngText.place(issue, plan: plan)
        color = issue.severity == .error ? Theme.danger : (issue.severity == .warning ? Theme.warning : Theme.muted)
        note = issue.message.tr
        if let value = issue.value {
            switch issue.code {
            case "slopeLow": rows.append(("Уклон", EngText.slope(value)))
            case "podium": rows.append(("Поднять на", Units.length(value)))
            case "gasDevice", "gasClearance", "pipeClearance": rows.append(("Расстояние", Units.length(value)))
            default: break
            }
        }
        norms = issue.norm.map { [$0] } ?? []
        if let at = issue.at, let room = plan.room(issue.roomID) { wall = EngCardModel.wall(at.plan, room: room) }
    }

    private mutating func group(_ circuit: EngCircuit) {
        rows.append(("Группа щита", "\(circuit.number). " + EngText.circuit(circuit)))
        rows.append(("Автомат", circuit.breakerTitle + (circuit.poles == 2 ? " 2P" : "") + EngText.protection(circuit)))
        rows.append(("Кабель группы", circuit.cable))
    }

    /// Стена комнаты, у которой стоит точка: её страница — «Стена и фото».
    static func wall(_ p: PlanPoint, room: EngRoom?) -> EngWall? {
        guard let room, room.outline.count >= 3 else { return nil }
        let hit = MEPGeometry.project(p, on: room.outline)
        guard hit.point.distance(to: p) < 0.25 else { return nil }
        return EngWall(room: room.id, side: hit.side)
    }

    static func norms(_ device: EngDevice, wet: Bool) -> [EngNorm] {
        switch device.kind {
        case .socket, .doubleSocket, .tvBlock, .acSocket:
            return wet ? [EngNorms.bathZones, EngNorms.bathIP, EngNorms.bathRCD] : [EngNorms.socketRCD, EngNorms.cableSizes, EngNorms.gasDevices]
        case .wetSocket: return [EngNorms.bathZones, EngNorms.bathIP, EngNorms.bathRCD]
        case .powerSocket: return [EngNorms.dedicatedLines, EngNorms.cableSizes, EngNorms.breakerCable]
        case .switchOne, .switchTwo: return wet ? [EngNorms.bathZones, EngNorms.wiringZones] : [EngNorms.wiringZones, EngNorms.gasDevices]
        case .ceilingLight, .pendant, .wallLight: return wet ? [EngNorms.bathIP, EngNorms.bathRCD] : [EngNorms.cableSizes]
        case .fan: return [EngNorms.ventRates, EngNorms.bathIP]
        case .thermostat, .floorHeating: return [EngNorms.floorHeating, EngNorms.bathRCD]
        case .panel: return [EngNorms.panelPlace, EngNorms.breakerCable, EngNorms.socketRCD]
        case .cableRiser: return [EngNorms.wiringZones]
        case .lowPanel, .rj45, .tvOutlet, .intercom, .alarmSensor, .doorContact: return [EngNorms.lowVoltage]
        case .coldOutlet, .hotOutlet, .collector: return [EngNorms.collector]
        case .drainOutlet: return [EngNorms.sewerSlope]
        case .sewerRiser, .waterRiser, .towelRail: return [EngNorms.riserProperty]
        case .radiator: return [EngNorms.radiators, EngNorms.heatPower]
        case .heatingRiser: return [EngNorms.radiators, EngNorms.riserProperty]
        case .boiler, .heatingCollector: return [EngNorms.heatPower]
        case .exhaust, .hood: return [EngNorms.ventRates]
        case .supplyValve: return [EngNorms.ventSupply]
        case .gasRiser, .gasStove: return [EngNorms.gasWorks, EngNorms.gasDevices]
        }
    }
}

/// Подписи без пересчёта: группа щита, норма, количество.
enum EngText {
    /// «Кухня — розетки», «Свет — комнаты · этаж 2» — переведено.
    static func circuit(_ circuit: EngCircuit) -> String {
        var base = circuit.place.map { $0.tr + " — " + circuit.label.tr } ?? circuit.label.tr
        if let part = circuit.part { base += " \(part)" }
        if let floor = circuit.floor { base += " · " + String(format: "этаж %lld".tr, floor) }
        return base
    }

    /// «ПУЭ‑7, п. 2.1.57» — документ и пункт, переведены по частям.
    static func source(_ norm: EngNorm) -> String {
        norm.document.tr + (norm.clause.map { ", " + $0.tr } ?? "")
    }

    /// Уклон как на чертежах: «i = 0,02».
    static func slope(_ value: Double) -> String {
        let digits = abs(value * 100 - (value * 100).rounded()) < 1e-6 ? 2 : 3
        return "i = " + StudioNumber.decimal(value, digits: digits)
    }

    /// «1,5 кВт».
    static func power(_ kilowatts: Double) -> String { StudioNumber.decimal(kilowatts, digits: 1) + " " + "кВт".tr }

    /// «Гостиная · Кухня — розетки»: комната замечания (переведена) и подробность; подробность, равная имени комнаты,
    /// не повторяется.
    static func place(_ issue: EngIssue, plan: EngineeringPlan) -> String {
        let room = plan.room(issue.roomID)
        var parts: [String] = []
        if let room { parts.append(room.name.tr) }
        if !issue.detail.isEmpty && issue.detail != room?.name { parts.append(detail(issue, plan)) }
        return parts.joined(separator: " · ")
    }

    /// Подробность собрана по‑русски, для чертежей: линию, УЗО и единицы называем на языке приложения.
    private static func detail(_ issue: EngIssue, _ plan: EngineeringPlan) -> String {
        if let target = issue.target, target.hasPrefix("rcd-"), let number = Int(target.dropFirst(4)) { return String(format: "УЗО %ld".tr, number) }
        guard !AppLanguage.isRussian, let circuit = plan.panel?.circuits.first(where: { issue.detail.hasPrefix("\($0.number). " + $0.title) }) else { return issue.detail }
        let rest = issue.detail.dropFirst("\(circuit.number). \(circuit.title)".count)
        return "\(circuit.number). " + Self.circuit(circuit) + rest.replacingOccurrences(of: "мм²", with: "mm²").replacingOccurrences(of: " А)", with: " A)")
    }

    /// « · УЗО 1 · 30 мА», « · дифавтомат 30 мА», « · GFCI», « · AFCI» — переведено.
    static func protection(_ circuit: EngCircuit) -> String {
        var text = ""
        switch circuit.protection {
        case .breaker: break
        case .rcd(let n): text = " · " + String(format: "УЗО %ld · 30 мА".tr, n)
        case .differential(let mA): text = circuit.gfci ? " · GFCI" : " · " + String(format: "дифавтомат %ld мА".tr, mA)
        }
        if circuit.afci { text += " · AFCI" }
        return text
    }

    static func quantity(_ line: EngSpecLine) -> String {
        let value = ["шт", "секц.", "компл."].contains(line.unit) ? String(Int(line.quantity.rounded())) : CalculationEngine.format(line.quantity)
        return value + " " + line.unit.trUnit(line.quantity)
    }
}

/// Норма строкой: документ и пункт, статус «норма» / «рекомендация», что требует.
struct EngNormRow: View {
    let norm: EngNorm

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(verbatim: (norm.status == .norm ? "норма" : "рекомендация").tr)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(norm.status == .norm ? Theme.accentDeep : Theme.warning)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background((norm.status == .norm ? Theme.accentTint : Theme.warningTint), in: MaketPlate())
                Text(verbatim: EngText.source(norm)).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
            }
            Text(norm.rule.tr).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Низкая карточка над планом: шторка и кнопки режимов под ней спрятаны, план виден.
struct EngineeringCard: View {
    let ready: EngineeringReady
    let selection: EngSelection
    /// Что идёт по выбранной стене; nil — считаем.
    let guide: WallGuide?
    let demo: Bool
    let photos: (EngWall) -> Int
    let onClose: () -> Void
    let onWall: (EngWall) -> Void
    let onReset: (String) -> Void
    /// «Дальше»: следующее место того же замечания.
    let onNext: (EngSelection) -> Void

    @State private var more = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if case .wall(let wall) = selection { wallFace(wall) } else { face(EngCardModel(ready: ready, selection: selection)) }
        }
        .padding(16)
        .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous), raised: true)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .onChange(of: selection) { _, _ in more = false }
    }

    private func header(_ title: String, _ subtitle: String, color: Color?) -> some View {
        HStack(alignment: .top, spacing: 10) {
            if let color { Circle().fill(color).frame(width: 12, height: 12).padding(.top, 6).accessibilityHidden(true) }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                if !subtitle.isEmpty { Text(subtitle).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(2) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            CircleGlassButton("xmark", label: "Закрыть", action: onClose)
        }
    }

    // MARK: Точка, труба, замечание

    @ViewBuilder private func face(_ model: EngCardModel) -> some View {
        header(model.title, model.subtitle, color: model.color)
        if !model.main.isEmpty { numbers(model.main) }
        if !model.action.isEmpty { Text(model.action).font(.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true) }
        if case .issue(let id, let index) = selection, let count = ready.group(id)?.count, count > 1 { steps(id, index, count) }
        if more { details(model) }
        if !model.rows.isEmpty || !model.norms.isEmpty || model.note != nil {
            Button(more ? "Свернуть" : "Подробнее") { withAnimation(.snappy) { more.toggle() } }
                .font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
        }
        if (model.wall != nil && !demo) || model.reset != nil {
            MaketButtonRow {
                if let wall = model.wall, !demo {
                    MaketButton(title: photos(wall) > 0 ? "Стена и фото" : "Открыть стену", icon: "square.split.2x1", primary: false) { onWall(wall) }
                }
                if let reset = model.reset {
                    MaketButton(title: "Вернуть на место", icon: "arrow.uturn.backward", primary: false) { onReset(reset) }
                }
            }
        }
    }

    private func numbers(_ items: [(String, String)]) -> some View {
        HStack(alignment: .top, spacing: 18) {
            ForEach(items.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: items[index].1).maketFont(24, .semibold, relativeTo: .title2, digits: true).foregroundStyle(Theme.ink)
                        .lineLimit(1).minimumScaleFactor(0.6)
                    Text(verbatim: items[index].0).font(.footnote).foregroundStyle(Theme.muted).lineLimit(2)
                }
                .accessibilityElement(children: .combine)
            }
            Spacer(minLength: 0)
        }
    }

    /// «Место 2 из 7» и «Дальше» — по кругу.
    private func steps(_ id: String, _ index: Int, _ count: Int) -> some View {
        HStack {
            Text(String(format: "место %@ из %@".tr, String(index + 1), String(count))).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
            Spacer(minLength: 8)
            Button("Дальше") { onNext(.issue(group: id, index: (index + 1) % count)) }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
        }
    }

    private func details(_ model: EngCardModel) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(model.rows.indices, id: \.self) { index in
                    HStack(alignment: .firstTextBaseline) {
                        Text(model.rows[index].0.tr).font(.subheadline).foregroundStyle(Theme.muted)
                        Spacer(minLength: 8)
                        Text(verbatim: model.rows[index].1).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                            .multilineTextAlignment(.trailing)
                    }
                }
                if let note = model.note {
                    Label(note, systemImage: "info.circle").font(.subheadline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(model.norms, id: \.id) { norm in EngNormRow(norm: norm) }
            }
        }
        .frame(maxHeight: 220)
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: Стена

    @ViewBuilder private func wallFace(_ wall: EngWall) -> some View {
        let room = ready.plan.room(wall.room)?.name.tr ?? ""
        header(MaketWalls.title(wall.side) + (room.isEmpty ? "" : " · " + room), "", color: nil)
        VStack(alignment: .leading, spacing: 4) {
            Text(WallGuide.title(guide)).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
            if let drops = guide?.dropsText { Text(drops).font(.subheadline).foregroundStyle(Theme.muted) }
        }
        .fixedSize(horizontal: false, vertical: true)
        if !demo {
            PrimaryButton(title: "Стена и фото", icon: "camera") { onWall(wall) }
        }
    }
}

// MARK: - Слои

struct EngineeringLayersPane: View {
    let plan: EngineeringPlan
    let level: Int
    @Binding var visible: Set<EngLayer>
    /// «Что учесть в схеме» — лист настроек схемы; nil — строки нет.
    var onSettings: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Нажмите розетку, трубу или щиток на плане — покажем, что это и сколько до угла и пола.")
                .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            legend
            ForEach(EngSection.allCases, id: \.self) { section in
                let layers = section.layers.filter { plan.layers.contains($0) }
                if !layers.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(verbatim: section.label(plan.standard)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                        VStack(spacing: 0) {
                            ForEach(layers) { layer in row(layer) }
                        }
                        .padding(.horizontal, 12)
                        .softCard(radius: 18)
                    }
                }
            }
            if let onSettings {
                MaketActionGroup {
                    MaketActionRow(symbol: "slider.horizontal.3", title: "Что учесть в схеме",
                                   detail: "газ, тёплый пол, кондиционеры, мощность", action: onSettings)
                }
            }
            Text(plan.disclaimer.tr).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// «Что на плане»: знак и слово — только те, что видно сейчас.
    @ViewBuilder private var legend: some View {
        let signs = EngLegend.signs(plan, level: level, layers: visible)
        if !signs.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Что на плане").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10, alignment: .leading)], alignment: .leading, spacing: 10) {
                    ForEach(signs) { sign in sample(sign) }
                }
                if EngLegend.hasAssumed(plan, level: level, layers: visible) {
                    Text("? — место примерное").font(.subheadline).foregroundStyle(Theme.warning)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .softCard(radius: 18)
        }
    }

    private func sample(_ sign: EngSign) -> some View {
        let device = EngDevice(id: sign.id, kind: sign.sample, roomID: nil, level: level, position: PlanPoint(x: 0, y: 0), height: 0, facing: nil, purpose: "")
        let color = EngPalette.color(device.layer)
        return HStack(spacing: 8) {
            Canvas { context, size in
                EngGlyph.draw(context, device, at: CGPoint(x: size.width / 2, y: size.height / 2), size: 15, color: color)
            }
            .frame(width: 34, height: 28)
            .accessibilityHidden(true)
            Text(sign.title.tr).font(.subheadline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func row(_ layer: EngLayer) -> some View {
        var lengths: [String: Double] = [:]
        for run in plan.runs where run.layer == layer { lengths[run.size, default: 0] += run.materialLength }
        var parts: [String] = []
        for size in lengths.keys.sorted().prefix(3) { parts.append(size + " — " + Units.length(lengths[size] ?? 0, digits: 0)) }
        let points = plan.devices.filter { $0.layer == layer }.count
        if points > 0 { parts.append(String(format: "точек: %lld".tr, points)) }
        let detail = parts.joined(separator: " · ")
        return Toggle(isOn: Binding(get: { visible.contains(layer) }, set: { on in if on { _ = visible.insert(layer) } else { _ = visible.remove(layer) } })) {
            HStack(spacing: 10) {
                MaketPlate().fill(EngPalette.color(layer)).frame(width: 22, height: 6)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: layer.label(plan.standard)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    if !detail.isEmpty {
                        Text(verbatim: detail).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(.vertical, 8)
    }
}

// MARK: - Щиток: однолинейная схема

struct EngineeringPanelPane: View {
    let plan: EngineeringPlan
    /// Чьё — для имени файла с наклейками.
    var title = ""
    /// Автомат под пальцем: его комнаты подсвечены на плане.
    @Binding var picked: PanelStrip.Kind?
    /// «Щиток на фото» и «Не выбьет ли».
    var onPhoto: (() -> Void)? = nil
    var onLoad: (() -> Void)? = nil

    var body: some View {
        if let panel = plan.panel {
            VStack(alignment: .leading, spacing: 14) {
                PanelStripView(panel: panel, picked: $picked)
                answer(panel)
                MaketActionGroup {
                    if let onPhoto {
                        MaketActionRow(symbol: "camera", title: "Щиток на фото", detail: "пропал свет — покажем, какой поднять", separator: true, action: onPhoto)
                    }
                    if let onLoad {
                        MaketActionRow(symbol: "powerplug", title: "Не выбьет ли?", detail: "что можно включить вместе", separator: true, action: onLoad)
                    }
                    MaketActionRow(symbol: "printer", title: panel.standard == .us ? "Список линий на дверцу" : "Наклейки на щиток",
                                   detail: panel.standard == .us ? "распечатать и наклеить" : "распечатать подписи в размер автоматов") { print(panel) }
                }
                header(panel)
                Text("Схема для электрика").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink).padding(.top, 4)
                intro
                diagram(panel)
                groups(panel)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(panelNorms, id: \.id) { norm in
                        EngNormRow(norm: norm)
                    }
                }
                .padding(12)
                .softCard(radius: 18)
            }
            .onAppear {
                // Сразу видно, как это работает: выбрана линия мощного прибора, а нет её — первая.
                guard picked == nil else { return }
                picked = (panel.circuits.first { $0.duty.dedicated } ?? panel.circuits.first).map { .circuit($0.number) }
            }
        } else {
            Text("Щит появится, когда в объекте будут комнаты с дверями.").font(.subheadline).foregroundStyle(Theme.muted)
        }
    }

    /// Что выключит выбранный автомат — простыми словами.
    @ViewBuilder private func answer(_ panel: EngPanel) -> some View {
        let item = PanelStrip.items(panel).first { $0.kind == picked }
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: item.map { PanelWords.name($0, panel) } ?? "Коснитесь автомата".tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
            Text(verbatim: item.map { PanelWords.explain($0, panel) } ?? "Покажем, что он выключит, и подсветим комнату на плане".tr)
                .font(.subheadline).foregroundStyle(Theme.muted)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func print(_ panel: EngPanel) {
        guard let url = PanelStickersPDF.make(panel, title: title) else { return }
        ContactActions.share([url])
    }

    /// Что это за схема и что с ней делать — до автоматов и сечений.
    private var intro: some View {
        MWNote(text: "Схема щитка для электрика: какие автоматы поставить и каким кабелем вести линии. Вам достаточно отправить ему чертежи — схема в них есть.".tr)
    }

    /// Нормы щита — из набора страны схемы.
    private var panelNorms: [EngNorm] {
        var list = [EngNorms.socketRCD, EngNorms.bathRCD, EngNorms.breakerCable, EngNorms.cableSizes, EngNorms.panelPlace]
            .compactMap { EngNorms.localized($0, plan.standard) }
        if plan.standard == .us { list.insert(EngNorms.afci, at: 1) }
        return list
    }

    private func header(_ panel: EngPanel) -> some View {
        let place = plan.room(panel.roomID)?.name.tr ?? ""
        let size = panel.standard == .us ? "Щит на %ld мест · занято %ld" : "Щит на %ld модулей · занято %ld"
        return VStack(alignment: .leading, spacing: 6) {
            Text(String(format: size.tr, panel.enclosure, panel.modules)).font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
            Text(verbatim: place + " · " + (panel.assumed ? "у входной двери — уточните место".tr : "место отмечено".tr) + " · h "
                 + Units.length(MEPNorms.panelHeight, digits: 1))
                .font(.subheadline).foregroundStyle(Theme.muted)
            Text(String(format: "Разрешённая мощность %.0f кВт%@, вводной %@".tr, panel.allowedPower,
                        panel.powerAssumed ? " (типовая — уточните)".tr : "", panel.mainTitle) + (panel.voltageRelay ? ", " + "реле напряжения".tr : ""))
                .font(.subheadline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
        }
    }

    private enum Block: Identifiable {
        case rcd(EngRCD, [EngCircuit])
        case single(EngCircuit)
        var id: String {
            switch self {
            case .rcd(let rcd, _): return "rcd-\(rcd.number)"
            case .single(let circuit): return "c-\(circuit.number)"
            }
        }
    }

    private func blocks(_ panel: EngPanel) -> [Block] {
        var out: [Block] = []
        var used = Set<Int>()
        for circuit in panel.circuits where !used.contains(circuit.number) {
            if case .rcd(let n) = circuit.protection, let rcd = panel.rcds.first(where: { $0.number == n }) {
                let members = panel.circuits.filter { rcd.circuits.contains($0.number) }
                members.forEach { used.insert($0.number) }
                out.append(.rcd(rcd, members))
            } else {
                used.insert(circuit.number)
                out.append(.single(circuit))
            }
        }
        return out
    }

    private func diagram(_ panel: EngPanel) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    device(title: "Ввод", detail: panel.mainTitle, symbol: "arrow.down.to.line", tint: Theme.ink)
                    Image(systemName: "arrow.right").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                    if panel.voltageRelay {
                        device(title: "Реле напряжения", detail: panel.phases == 3 ? "3P" : "2P", symbol: "waveform.path.ecg", tint: Theme.ink)
                        Image(systemName: "arrow.right").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                    }
                    Text(verbatim: (panel.standard == .us ? "шины L1, L2, N, заземление" : "шины L, N, PE").tr)
                        .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                }
                HStack(alignment: .top, spacing: 10) {
                    ForEach(blocks(panel)) { block in
                        VStack(spacing: 6) {
                            Rectangle().fill(Theme.ink.opacity(0.6)).frame(width: 2, height: 12)
                            switch block {
                            case .rcd(let rcd, let members):
                                VStack(spacing: 6) {
                                    Text(String(format: "УЗО %ld · %ld А · %ld мА".tr, rcd.number, rcd.rating, rcd.leakage))
                                        .font(.footnote.weight(.semibold)).foregroundStyle(Theme.onAccent)
                                        .padding(.horizontal, 8).padding(.vertical, 5)
                                        .frame(maxWidth: .infinity)
                                        .background(Theme.fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    HStack(alignment: .top, spacing: 6) { ForEach(members) { column($0) } }
                                }
                                .padding(6)
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.accent.opacity(0.5), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])))
                            case .single(let circuit):
                                column(circuit)
                            }
                        }
                    }
                }
                .padding(.top, 2)
                .background(alignment: .topLeading) {
                    Rectangle().fill(Theme.ink.opacity(0.6)).frame(height: 2).padding(.horizontal, 30)
                }
            }
            .padding(12)
        }
        .softCard(radius: 18)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Однолинейная схема щита"))
    }

    private func device(title: String, detail: String, symbol: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.caption.weight(.semibold))
            VStack(alignment: .leading, spacing: 0) {
                Text(title.tr).font(.footnote.weight(.semibold))
                Text(verbatim: detail).font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func column(_ circuit: EngCircuit) -> some View {
        VStack(spacing: 4) {
            Text(verbatim: "QF\(circuit.number)").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            VStack(spacing: 1) {
                Text(verbatim: circuit.breakerTitle + (circuit.poles == 2 ? " 2P" : "")).font(.footnote.weight(.semibold)).monospacedDigit()
                if circuit.gfci || circuit.afci {
                    Text(verbatim: [circuit.afci ? "AFCI" : nil, circuit.gfci ? "GFCI" : nil].compactMap { $0 }.joined(separator: "/"))
                        .font(.footnote.weight(.semibold))
                } else if case .differential(let mA) = circuit.protection {
                    Text(verbatim: String(format: "%ld мА".tr, mA)).font(.footnote.weight(.semibold))
                }
            }
            .foregroundStyle(Theme.ink)
            .frame(width: 58, height: 40)
            .background(EngPalette.color(circuit.layer).opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(EngPalette.color(circuit.layer), lineWidth: 1.2))
            Rectangle().fill(EngPalette.color(circuit.layer)).frame(width: 2, height: 10)
            Text(verbatim: circuit.cable.replacingOccurrences(of: "ВВГнг(А)‑LS ", with: "")).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            Text(verbatim: EngText.circuit(circuit)).font(.footnote).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
                .frame(width: 64).fixedSize(horizontal: false, vertical: true)
            if circuit.phase > 1 || plan.panel?.phases == 3 {
                Text(verbatim: "L\(circuit.phase)").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            }
        }
        .frame(width: 64)
        .accessibilityElement(children: .combine)
    }

    private func groups(_ panel: EngPanel) -> some View {
        VStack(spacing: 0) {
            ForEach(panel.circuits) { circuit in
                HStack(alignment: .top, spacing: 10) {
                    Text(verbatim: "\(circuit.number)").font(.subheadline.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(picked == .circuit(circuit.number) ? Theme.onAccent : Theme.ink).frame(width: 28, height: 24)
                        .background { if picked == .circuit(circuit.number) { Capsule().fill(Theme.fill) } }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: EngText.circuit(circuit)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Text(verbatim: [circuit.breakerTitle + protection(circuit), circuit.cable,
                                        EngText.power(circuit.power),
                                        String(format: "точек: %lld".tr, circuit.points)].joined(separator: " · "))
                            .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 8)
                .contentShape(Rectangle())
                .onTapGesture {
                    Haptics.selection()
                    withAnimation(.snappy(duration: 0.2)) { picked = .circuit(circuit.number) }
                }
                .accessibilityAddTraits(.isButton)
                if circuit.number != panel.circuits.last?.number { Divider() }
            }
        }
        .padding(.horizontal, 12)
        .softCard(radius: 18)
    }

    private func protection(_ circuit: EngCircuit) -> String { EngText.protection(circuit) }
}

// MARK: - Проверка по нормам

struct EngineeringLintPane: View {
    let plan: EngineeringPlan
    let review: EngReview
    let demo: Bool
    let onShow: (EngIssueGroup) -> Void
    let onSend: (EngAdvice.Who) -> Void

    /// Что проверяем — по набору норм схемы.
    private var checks: String {
        switch plan.standard {
        case .ru, .iec, .cn:
            return "Трассы — только вертикально и горизонтально, в зоне под потолком, не ближе 100 мм к углам и проёмам; отступы кабеля от труб и газа; зоны 0–2 ванной и IP; УЗО и дифавтоматы; автомат и сечение кабеля; отдельные линии под технику; уклоны канализации; радиаторы под окнами; вытяжка в кухне и санузле."
        case .es:
            return "Цепи C1–C9 и их автоматы и сечения; дифференциальные выключатели 30 мА — не больше пяти цепей на один; зоны 0–2 ванной; число розеток в комнатах; трассы — вертикально и горизонтально; уклоны канализации; вытяжка в кухне и санузле."
        case .us:
            return "GFCI в ванных, на кухне и в прачечной; AFCI в жилых комнатах; розетки вдоль стен — не дальше 1,8 м, над столешницей — 0,6 м; две группы 20 А на кухне; провод и автомат по NEC 240.4(D); розетки не ближе 0,9 м к ванне; уклоны канализации по IPC; вытяжка по ASHRAE 62.2."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if review.groups.isEmpty && !plan.isEmpty {
                Label("Замечаний нет: схему можно отдавать мастерам", systemImage: "checkmark.seal.fill")
                    .font(.headline).foregroundStyle(Theme.success)
            }
            let mine = review.yours.filter { $0.severity != .note }, tips = review.yours.filter { $0.severity == .note }
            if !mine.isEmpty { section("Решить вам", mine, note: nil) }
            if !review.masters.isEmpty {
                section("Учтёт мастер", review.masters, note: "уже есть в листах мастеру")
                if !demo { sendButtons }
            }
            if !tips.isEmpty { section("Имейте в виду", tips, note: nil) }
            VStack(alignment: .leading, spacing: 6) {
                Text("Схема по строительным нормам").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(plan.standard.title.tr).font(.subheadline).foregroundStyle(Theme.muted)
                Text("Что проверяем").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted).padding(.top, 6)
                Text(verbatim: checks.tr).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func section(_ title: String, _ groups: [EngIssueGroup], note: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title.tr).font(.title3.weight(.semibold)).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                if let note { Text(note.tr).font(.subheadline).foregroundStyle(Theme.muted) }
            }
            VStack(spacing: 0) {
                ForEach(groups) { group in
                    Button { Haptics.selection(); onShow(group) } label: { row(group) }
                        .buttonStyle(PressScaleStyle(scale: 0.98))
                        .disabled(group.issues.first?.at == nil)
                    if group.id != groups.last?.id { MWDivider() }
                }
            }
            .padding(.horizontal, 12)
            .softCard(radius: 18)
        }
    }

    /// Чьи листы отправить: электрику, сантехнику, по отоплению — кого касаются замечания.
    private var sendButtons: some View {
        VStack(spacing: 8) {
            ForEach(review.toSend, id: \.self) { who in
                MaketButton(title: SendRecipient(who).button, icon: "paperplane", primary: false, fill: true) { onSend(who) }
            }
        }
    }

    private func color(_ severity: MEPSeverity) -> Color {
        switch severity {
        case .error: return Theme.danger
        case .warning: return Theme.warning
        case .note: return Theme.muted
        }
    }

    private func symbol(_ severity: MEPSeverity) -> String {
        switch severity {
        case .error: return "exclamationmark.octagon.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .note: return "info.circle.fill"
        }
    }

    /// Что не так и сколько мест, что сделать, в каких комнатах.
    private func row(_ group: EngIssueGroup) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol(group.severity)).font(.headline).foregroundStyle(color(group.severity)).frame(width: 24)
                .accessibilityLabel(Text(group.severity == .error ? "ошибка" : (group.severity == .warning ? "предупреждение" : "подсказка")))
            VStack(alignment: .leading, spacing: 3) {
                Text(group.heading).font(.headline).foregroundStyle(Theme.ink)
                Text(group.advice.action.tr).font(.subheadline).foregroundStyle(Theme.inkSecondary)
                let rooms = group.rooms(plan)
                if !rooms.isEmpty { Text(verbatim: rooms).font(.footnote).foregroundStyle(Theme.muted) }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if group.issues.first?.at != nil {
                Text("на плане").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accentDeep)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Theme.accentTint, in: MaketPlate())
                    .fixedSize()
            }
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Материалы и деньги

struct EngineeringSpecPane: View {
    @EnvironmentObject private var store: AppStore
    let ready: EngineeringReady
    let demo: Bool
    let computing: Bool
    let onSettings: () -> Void
    let onShopping: () -> Void
    /// «В смету» и «Обновить в смете».
    let onEstimate: () -> Void
    let onOpenEstimate: () -> Void
    /// Листы с проводкой и трубами.
    let onDrawings: () -> Void
    /// Текст схемы и таблицы щита и материалов.
    let onTables: () -> Void

    /// Электрика и сантехника комнат без дизайна — в смете они есть, в схеме их точек ещё нет.
    @State private var rest: Double?

    private var plan: EngineeringPlan { ready.plan }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            money
            actions
            ForEach(EngSection.allCases, id: \.self) { section in
                let lines = plan.spec.filter { $0.section == section }
                if !lines.isEmpty { list(section, lines) }
            }
            Text("Количество — по схеме с запасом: кабель 15 %, трубы 10 %. Точные марки и цены — в закупке и у мастера.")
                .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .task(id: demo ? 0 : store.quoteKey) { rest = demo ? nil : store.networksRest(ready.money) }
    }

    private func list(_ section: EngSection, _ lines: [EngSpecLine]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: section.label(plan.standard)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
            VStack(spacing: 0) {
                ForEach(lines) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: line.name.tr + (line.variant.isEmpty ? "" : " " + line.variant)).font(.subheadline).foregroundStyle(Theme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            if !line.note.isEmpty { Text(line.note.tr).font(.footnote).foregroundStyle(Theme.muted) }
                        }
                        Spacer(minLength: 6)
                        Text(verbatim: EngText.quantity(line)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                    }
                    .padding(.vertical, 8)
                    if line.id != lines.last?.id { MWDivider() }
                }
            }
            .padding(.horizontal, 12)
            .softCard(radius: 18)
        }
    }

    // MARK: Сумма и «В смету»

    /// Одно число с группами «Электрика» и «Сантехника» сметы объекта.
    private var money: some View {
        let total = store.networksTotal(ready.money)
        let sum = CalculationEngine.money(total.work + total.materials)
        let details = "работы %@ · материалы %@ · электроточек %lld, сантехточек %lld"
        return VStack(alignment: .leading, spacing: 10) {
            Text(String(format: "Электрика и сантехника — примерно %@".tr, sum)).font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
            Text(String(format: details.tr, CalculationEngine.money(total.work), CalculationEngine.money(total.materials), ready.money.points, ready.money.waterPoints))
                .font(.subheadline).foregroundStyle(Theme.muted)
            if let missing = ready.money.missingText { Text(missing).font(.subheadline).foregroundStyle(Theme.warning) }
            if let note = ready.money.floorHeatingNote { floorHeating(note) }
            estimate(sum)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard(radius: 18)
    }

    private func floorHeating(_ note: String) -> some View {
        HStack(spacing: 8) {
            Text(note.tr).font(.subheadline).foregroundStyle(Theme.muted)
            Button("изменить", action: onSettings).font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
        }
    }

    @ViewBuilder private func estimate(_ sum: String) -> some View {
        let state: EngineeringMoney.InEstimate = demo ? .absent : store.networksInEstimate(ready.money)
        if let button = state.button {
            PrimaryButton(title: button, icon: "doc.text") { onEstimate() }
                .maketDisabled(reason, dims: false)
        } else {
            Button(action: onOpenEstimate) {
                HStack(spacing: 10) {
                    MaketCheckMark(on: true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(String(format: "в смете: %@".tr, sum)).font(.headline).foregroundStyle(Theme.ink)
                        if let rest {
                            Text(String(format: "ещё %@ — примерно, в комнатах без дизайна".tr, CalculationEngine.money(rest))).font(.footnote).foregroundStyle(Theme.muted)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint).accessibilityHidden(true)
                }
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
        }
    }

    private var reason: String? {
        if demo { return "Это пример. Смета — у вашего объекта." }
        if computing { return "Считаем схему…" }
        return store.activeProjectID == nil ? "Сначала создайте объект — смета хранится в нём" : nil
    }

    /// Что ещё сделать с расчётом: у каждой строки — что будет после нажатия.
    private var actions: some View {
        MaketActionGroup {
            MaketActionRow(symbol: "cart", title: "В закупку", detail: "материалы схемы с запасом", disabledReason: demo ? "Это пример" : nil, separator: true,
                           clip: "cart", action: onShopping)
            MaketActionRow(symbol: "doc.on.doc", title: "Чертежи сетей", detail: "листы с проводкой и трубами — посмотреть и распечатать", disabledReason: demo ? "Это пример" : nil,
                           separator: true, clip: "draw", action: onDrawings)
            MaketActionRow(symbol: "tablecells", title: "Таблицы для Excel", detail: "щиток, материалы и список линий", action: onTables)
        }
    }
}

// MARK: - «Уточните 3 места»

/// Что приложение поставило само: «Да, верно» или показать на плане и передвинуть. Ответили — вопрос исчезает.
struct EngineeringClarifySheet: View {
    let ready: EngineeringReady?
    let computing: Bool
    /// Вопрос и какое из его мест.
    let onShow: (EngQuestion, Int) -> Void
    let onConfirm: (EngQuestion) -> Void
    let onPower: (Double) -> Void
    let onFix: (EngQuestion.Place) -> Void
    @Environment(\.dismiss) private var dismiss

    private var questions: [EngQuestion] { ready?.questions ?? [] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Уточните места")
                Text("Эти места приложение поставило само. Проверьте — и провода с трубами посчитаются точнее.").font(.subheadline).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if questions.isEmpty {
                    MaketEmptyState(symbol: "checkmark.circle", title: "Всё уточнили", text: "Схема посчитана по вашим местам.", button: "Готово") { dismiss() }
                }
                ForEach(questions) { question in card(question) }
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
            .readableWidth()
            .disabled(computing)
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .overlay(alignment: .top) { if computing { ProgressView().padding(.top, 70) } }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private func card(_ question: EngQuestion) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(question.heading).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                if let plan = ready?.plan { Text(question.text(plan)).font(.subheadline).foregroundStyle(Theme.muted) }
            }
            .fixedSize(horizontal: false, vertical: true)
            buttons(question)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }

    @ViewBuilder private func buttons(_ question: EngQuestion) -> some View {
        switch question.action {
        case .fixPlan:
            ForEach(question.places.indices, id: \.self) { index in
                MaketButton(title: room(question.places[index]).map { String(format: "Открыть «%@»".tr, $0) } ?? "Открыть комнату", icon: "square.dashed", primary: false, fill: true) {
                    onFix(question.places[index])
                }
            }
        case .enterPower:
            MaketButtonRow {
                Menu {
                    ForEach(EngineeringSettingsSheet.powers, id: \.self) { value in
                        Button(String(format: "%.0f кВт".tr, value)) { onPower(value) }
                    }
                } label: { MaketButtonFace(title: "Выбрать мощность", kind: .second) }
                MaketButton(title: "Да, верно", icon: "checkmark", primary: false) { onConfirm(question) }
            }
        case .move:
            if question.devices.count > 1 { rooms(question) }
            MaketButtonRow {
                if question.devices.count == 1 { MaketButton(title: "Показать на плане", icon: "scope", primary: false) { onShow(question, 0) } }
                MaketButton(title: "Да, верно", icon: "checkmark", primary: false) { onConfirm(question) }
            }
        }
    }

    /// Несколько стояков — каждый своей кнопкой с именем комнаты.
    private func rooms(_ question: EngQuestion) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(question.devices.indices, id: \.self) { index in
                    let name = ready?.plan.device(question.devices[index]).flatMap { ready?.plan.room($0.roomID)?.name.tr }
                    GlassChip(name ?? String(index + 1), icon: "scope") { onShow(question, index) }
                }
            }
        }
    }

    private func room(_ place: EngQuestion.Place) -> String? {
        guard let at = place.at else { return nil }
        return ready?.plan.rooms(level: place.level).first { $0.contains(at) }?.name.tr
    }
}

// MARK: - Настройки схемы

struct EngineeringSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var options: EngineeringOptions
    @State private var reset = false
    let edited: Bool
    /// Нормы «по региону и языку» — для подписи пункта «Авто».
    let automatic: EngStandard
    let onSave: (EngineeringOptions, Bool) -> Void

    init(options: EngineeringOptions, edited: Bool, automatic: EngStandard, onSave: @escaping (EngineeringOptions, Bool) -> Void) {
        _options = State(initialValue: options)
        self.edited = edited
        self.automatic = automatic
        self.onSave = onSave
    }

    static let powers: [Double] = [5, 7, 10, 12, 15, 20, 24, 48]

    var body: some View {
        NavigationStack {
            MaketForm {
                Section {
                    Picker("Нормы", selection: $options.standard) {
                        Text(String(format: "Авто: %@".tr, automatic.title.tr)).tag(EngStandard?.none)
                        ForEach(EngStandard.allCases, id: \.self) { standard in
                            Text(standard.title.tr).tag(EngStandard?.some(standard))
                        }
                    }
                } footer: {
                    Text("Группы, автоматы, сечения, защита от утечки, зоны ванной и расстановка розеток — по нормам выбранной страны.")
                }
                Section {
                    Picker("Есть газ?", selection: $options.gas) {
                        Text("Не знаю").tag(Bool?.none)
                        Text("Газ есть").tag(Bool?.some(true))
                        Text("Газа нет").tag(Bool?.some(false))
                    }
                    Toggle("Тёплый пол в санузлах", isOn: $options.floorHeating)
                    Toggle("Подготовка под кондиционеры", isOn: $options.airConditioners)
                    Toggle("Сигнализация: датчик в прихожей и на двери", isOn: $options.alarm)
                } footer: {
                    Text("Розетки, выключатели и свет — по дизайну комнат; провода, трубы и щиток пересчитаются сразу.")
                }
                Section {
                    Picker("Разрешённая мощность", selection: $options.allowedPower) {
                        Text("Типовая").tag(Double?.none)
                        ForEach(Self.powers, id: \.self) { value in
                            Text(String(format: "%.0f кВт".tr, value)).tag(Double?.some(value))
                        }
                    }
                } footer: {
                    Text("Указана в договоре на электричество, в кВт. Не знаете — оставьте «Типовая». От неё зависит главный автомат в щитке.")
                }
                if edited {
                    Section {
                        Toggle("Сбросить ручные правки", isOn: $reset)
                    } footer: {
                        Text("Перенесённые точки и щит вернутся туда, где их поставили правила.")
                    }
                }
            }
            .pageTitle(Text("Настройки схемы"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Готово") {
                        onSave(options, reset)
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - Нормы и как считаем

struct EngineeringNormsSheet: View {
    @Environment(\.dismiss) private var dismiss
    var standard: EngStandard = .ru

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(verbatim: standard.title.tr).font(.title3.weight(.semibold)).foregroundStyle(Theme.accentDeep)
                    Text("Схема строится автоматически по нормам страны: из планировки, мебели и сантехники. Где пункт нормы подтверждён — он указан; где это практика монтажа или укрупнённый расчёт — помечено «рекомендация».")
                        .font(.subheadline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    ForEach([EngNorm.Status.norm, .recommendation], id: \.self) { status in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(verbatim: (status == .norm ? "Нормы" : "Рекомендации").tr).font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                            ForEach(EngNorms.list(for: standard).filter { $0.status == status }, id: \.id) { norm in
                                EngNormRow(norm: norm)
                                    .padding(12)
                                    .softCard(radius: 16)
                            }
                        }
                    }
                    Text(EngineeringPlan.disclaimer(for: standard).tr).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                .padding(20)
                .readableWidth()
            }
            .screenBackground()
            .pageTitle(Text("Нормы и как считаем"))
            .windowBar { dismiss() }
        }
    }
}

// MARK: - «Таблицы для Excel»

/// Схема текстом и таблицы CSV (`CSVTable`): щит с группами и материалы. Листы мастеру — «Отправить» и «Чертежи сетей».
enum EngineeringShare {
    /// «Электрика и трубы — Квартира на Лесной. Нормы: … Щит: … Группы: … Замечания: …» — на языке приложения.
    static func text(_ plan: EngineeringPlan, title: String) -> String {
        var lines: [String] = [String(format: "Электрика и трубы — %@".tr, title), String(format: "Нормы: %@".tr, plan.standard.title.tr)]
        if let panel = plan.panel {
            let size = panel.standard == .us ? "Щит на %ld мест · занято %ld" : "Щит на %ld модулей · занято %ld"
            lines.append(String(format: size.tr, panel.enclosure, panel.modules))
            lines.append(String(format: "Разрешённая мощность %.0f кВт%@, вводной %@".tr, panel.allowedPower,
                                panel.powerAssumed ? " (типовая — уточните)".tr : "", panel.mainTitle)
                         + (panel.voltageRelay ? ", " + "реле напряжения".tr : ""))
            for rcd in panel.rcds {
                lines.append(String(format: "УЗО %ld · %ld А · %ld мА".tr, rcd.number, rcd.rating, rcd.leakage)
                             + " — " + rcd.circuits.map { String($0) }.joined(separator: ", "))
            }
            lines.append("")
            lines.append("Группы щита".tr + ":")
            for circuit in panel.circuits {
                lines.append("\(circuit.number). " + EngText.circuit(circuit) + " — " + circuit.breakerTitle + (circuit.poles == 2 ? " 2P" : "")
                             + EngText.protection(circuit) + ", " + circuit.cable + ", " + EngText.power(circuit.power))
            }
        }
        let errors = plan.issues.filter { $0.severity == .error }
        let warnings = plan.issues.filter { $0.severity == .warning }
        lines.append("")
        lines.append(String(format: "Ошибок: %lld · предупреждений: %lld".tr, errors.count, warnings.count))
        for issue in (errors + warnings).prefix(12) {
            let place = EngText.place(issue, plan: plan)
            lines.append("— " + issue.message.tr + (place.isEmpty ? "" : " (" + place + ")"))
        }
        let assumed = Array(Set(plan.assumptions.map(\.message))).sorted()
        if !assumed.isEmpty {
            lines.append("")
            lines.append("Уточнить на месте".tr + ":")
            lines += assumed.map { "— " + $0.tr }
        }
        lines.append("")
        lines.append(plan.disclaimer.tr)
        return lines.joined(separator: "\n")
    }

    /// Таблица щита: номер, группа, автомат, защита, кабель, длина по трассам, мощность, фаза.
    static func panelTable(_ plan: EngineeringPlan, title: String) -> URL? {
        guard let panel = plan.panel, !panel.circuits.isEmpty else { return nil }
        var lengths: [Int: Double] = [:]
        for run in plan.runs where run.layer.isElectric {
            if let number = run.circuit { lengths[number, default: 0] += run.length }
        }
        let rows = panel.circuits.map { circuit -> [String] in
            [String(circuit.number), EngText.circuit(circuit), circuit.breakerTitle + (circuit.poles == 2 ? " 2P" : ""),
             String(EngText.protection(circuit).dropFirst(3)), circuit.cable, CSVTable.number((lengths[circuit.number] ?? 0).rounded()),
             CSVTable.number((circuit.power * 10).rounded() / 10), panel.phases == 3 ? "L\(circuit.phase)" : "L"]
        }
        return CSVTable.write(name: "Щит".tr + " — " + title,
                              header: ["№", "Группа".tr, "Автомат".tr, "Защита".tr, "Кабель".tr, "Длина, м".tr, "Мощность, кВт".tr, "Фаза".tr], rows: rows)
    }

    /// Таблица материалов: раздел, наименование, марка, единица, количество с запасом, примечание.
    static func specTable(_ plan: EngineeringPlan, title: String) -> URL? {
        guard !plan.spec.isEmpty else { return nil }
        let rows = plan.spec.map { line -> [String] in
            [line.section.title.tr, line.name.tr, line.variant, line.unit.tr, CSVTable.number(line.quantity), line.note.tr]
        }
        return CSVTable.write(name: "Материалы".tr + " — " + title,
                              header: ["Раздел".tr, "Наименование".tr, "Марка, размер".tr, "Ед.".tr, "Количество".tr, "Примечание".tr], rows: rows)
    }
}
