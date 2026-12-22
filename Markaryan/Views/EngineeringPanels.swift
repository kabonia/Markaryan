import SwiftUI
import UIKit

// MARK: - «Инженерные сети»: карточка точки и трассы, слои, щиток (однолинейная схема), проверка по нормам,
// материалы и деньги, настройки схемы, справка по нормам. Всё — из готового `EngineeringPlan`, без расчётов в `body`
// сверх подписей и сумм.

// MARK: Карточка

/// Что показать в карточке выбранной точки, трассы или замечания.
struct EngCardModel {
    var title = ""
    var subtitle = ""
    var color: Color = Theme.accent
    /// (ключ каталога строк, значение без перевода)
    var rows: [(String, String)] = []
    var norms: [EngNorm] = []
    var wall: EngWallRoute?
    var reset: String?
    var note: String?

    init(plan: EngineeringPlan, selection: EngSelection) {
        switch selection {
        case .device(let id):
            guard let device = plan.device(id) else { return }
            self.device(device, plan: plan)
        case .run(let id):
            guard let run = plan.run(id) else { return }
            self.run(run, plan: plan)
        case .issue(let id):
            guard let issue = plan.issues.first(where: { $0.id == id }) else { return }
            self.issue(issue, plan: plan)
        }
        // Нормы — из набора страны схемы (у замечаний — уже из него).
        norms = norms.compactMap { EngNorms.localized($0, plan.standard) }
        if plan.standard == .us, case .device(let id) = selection, let device = plan.device(id) {
            if EngElectric.isReceptacle(device.kind), plan.room(device.roomID)?.living == true { norms.append(EngNorms.wallReceptacles) }
            if plan.circuit(device.circuit)?.afci == true { norms.append(EngNorms.afci) }
        }
    }

    private mutating func device(_ device: EngDevice, plan: EngineeringPlan) {
        let room = plan.room(device.roomID)
        title = device.kind.title.tr
        subtitle = [room?.name.tr, device.purpose.isEmpty ? nil : device.purpose.tr].compactMap { $0 }.joined(separator: " · ")
        color = EngPalette.color(device.layer)
        let point = ![.sewerRiser, .waterRiser, .heatingRiser, .gasRiser, .floorHeating, .cableRiser].contains(device.kind)
        if point { rows.append(("Высота от чистого пола", Units.length(device.height))) }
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
        rows.append((run.diameter == nil ? "Кабель" : "Труба", run.size))
        rows.append(("Длина", run.paired ? Units.length(run.length) + " × 2" : Units.length(run.length)))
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

    private mutating func issue(_ issue: EngIssue, plan: EngineeringPlan) {
        title = issue.message.tr
        subtitle = EngText.place(issue, plan: plan)
        color = issue.severity == .error ? Theme.danger : (issue.severity == .warning ? Theme.warning : Theme.muted)
        rows.append(("Важность", (issue.severity == .error ? "ошибка" : (issue.severity == .warning ? "предупреждение" : "подсказка")).tr))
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

    /// Стена комнаты, у которой стоит точка (для «Стены под плиткой»).
    static func wall(_ p: PlanPoint, room: EngRoom?) -> EngWallRoute? {
        guard let room, room.outline.count >= 3 else { return nil }
        let hit = MEPGeometry.project(p, on: room.outline)
        guard hit.point.distance(to: p) < 0.25 else { return nil }
        return EngWallRoute(planID: room.id, wall: hit.side)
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
        if !issue.detail.isEmpty && issue.detail != room?.name { parts.append(issue.detail) }
        return parts.joined(separator: " · ")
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
        return value + " " + line.unit.tr
    }
}

/// Норма строкой: документ и пункт, статус «норма» / «рекомендация», что требует.
struct EngNormRow: View {
    let norm: EngNorm

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(verbatim: (norm.status == .norm ? "норма" : "рекомендация").tr)
                    .font(.footnote.weight(.heavy))
                    .foregroundStyle(norm.status == .norm ? Theme.accentDeep : Theme.warning)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background((norm.status == .norm ? Theme.accentTint : Theme.warning.opacity(0.14)), in: MaketPlate())
                Text(verbatim: EngText.source(norm)).font(.footnote.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(2)
            }
            Text(norm.rule.tr).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct EngineeringCard: View {
    let plan: EngineeringPlan
    let selection: EngSelection
    let store: AppStore
    let demo: Bool
    let onClose: () -> Void
    let onWall: (EngWallRoute) -> Void
    let onReset: (String) -> Void

    var body: some View {
        let model = EngCardModel(plan: plan, selection: selection)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Circle().fill(model.color).frame(width: 12, height: 12).padding(.top, 5)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.title).font(.headline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    if !model.subtitle.isEmpty {
                        Text(model.subtitle).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(2)
                    }
                }
                Spacer(minLength: 4)
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                        .frame(width: 36, height: 36).background(Theme.panelRaised, in: MaketPlate())
                }
                .buttonStyle(PressScaleStyle(scale: 0.92))
                .accessibilityLabel(Text("Закрыть"))
            }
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
                        Label(note, systemImage: "info.circle").font(.footnote).foregroundStyle(Theme.warning)
                    }
                    ForEach(model.norms, id: \.id) { norm in EngNormRow(norm: norm) }
                }
            }
            .frame(maxHeight: 230)
            HStack(spacing: 8) {
                if let wall = model.wall, !demo {
                    let count = store.projectPhotos.filter { $0.roomID == wall.planID && $0.wall == wall.wall }.count
                    MaketButton(title: count > 0 ? "Стена и фото" : "Стена: снять до штукатурки", icon: "camera", primary: false) { onWall(wall) }
                }
                if let reset = model.reset {
                    MaketButton(title: "Вернуть на место", icon: "arrow.uturn.backward", primary: false) { onReset(reset) }
                }
            }
        }
        .padding(14)
        .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous), raised: true)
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
            Text("Нажмите розетку, трубу или щиток на плане — покажем, что это и почему здесь.")
                .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            if let onSettings {
                MaketActionGroup {
                    MaketActionRow(symbol: "slider.horizontal.3", title: "Что учесть в схеме",
                                   detail: "тёплый пол, кондиционеры, сигнализация, мощность", palette: .slate, action: onSettings)
                }
            }
            ForEach(EngSection.allCases, id: \.self) { section in
                let layers = section.layers.filter { plan.layers.contains($0) }
                if !layers.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(verbatim: section.code + " · " + section.title.tr).font(.subheadline.weight(.heavy)).foregroundStyle(Theme.muted)
                        VStack(spacing: 0) {
                            ForEach(layers) { layer in row(layer) }
                        }
                        .padding(.horizontal, 12)
                        .softCard(radius: 18)
                    }
                }
            }
            if !plan.assumptions.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Уточнить на месте").font(.subheadline.weight(.heavy)).foregroundStyle(Theme.muted)
                    ForEach(Array(Set(plan.assumptions.map(\.message))).sorted(), id: \.self) { message in
                        Label(message.tr, systemImage: "questionmark.circle").font(.footnote).foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Text(plan.disclaimer.tr).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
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
                    Text(verbatim: layer.mark + " · " + layer.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    if !detail.isEmpty {
                        Text(verbatim: detail).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .tint(Theme.accent)
        .padding(.vertical, 8)
    }
}

// MARK: - Щиток: однолинейная схема

struct EngineeringPanelPane: View {
    let plan: EngineeringPlan
    /// «Отправить электрику»: схема текстом и таблицы; nil — кнопки нет.
    var onShare: (() -> Void)? = nil

    var body: some View {
        if let panel = plan.panel {
            VStack(alignment: .leading, spacing: 14) {
                intro
                header(panel)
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
        } else {
            Text("Щит появится, когда в объекте будут комнаты с дверями.").font(.subheadline).foregroundStyle(Theme.muted)
        }
    }

    /// Что это за схема и что с ней делать — до автоматов и сечений.
    private var intro: some View {
        VStack(alignment: .leading, spacing: 10) {
            MWNote(text: "Схема щитка для электрика: какие автоматы поставить и каким кабелем вести линии. Вам достаточно отправить её мастеру.".tr)
            if let onShare {
                MaketButton(title: "Отправить электрику", icon: "paperplane", primary: false, fill: true, action: onShare)
            }
        }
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
            Text(String(format: size.tr, panel.enclosure, panel.modules)).font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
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
                    Image(systemName: "arrow.right").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
                    if panel.voltageRelay {
                        device(title: "Реле напряжения", detail: panel.phases == 3 ? "3P" : "2P", symbol: "waveform.path.ecg", tint: Theme.ink)
                        Image(systemName: "arrow.right").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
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
                                        .font(.footnote.weight(.heavy)).foregroundStyle(Theme.onAccent)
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
            Image(systemName: symbol).font(.caption.weight(.bold))
            VStack(alignment: .leading, spacing: 0) {
                Text(title.tr).font(.footnote.weight(.bold))
                Text(verbatim: detail).font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func column(_ circuit: EngCircuit) -> some View {
        VStack(spacing: 4) {
            Text(verbatim: "QF\(circuit.number)").font(.footnote.weight(.heavy)).foregroundStyle(Theme.muted)
            VStack(spacing: 1) {
                Text(verbatim: circuit.breakerTitle + (circuit.poles == 2 ? " 2P" : "")).font(.footnote.weight(.heavy)).monospacedDigit()
                if circuit.gfci || circuit.afci {
                    Text(verbatim: [circuit.afci ? "AFCI" : nil, circuit.gfci ? "GFCI" : nil].compactMap { $0 }.joined(separator: "/"))
                        .font(.footnote.weight(.bold))
                } else if case .differential(let mA) = circuit.protection {
                    Text(verbatim: String(format: "%ld мА".tr, mA)).font(.footnote.weight(.bold))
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
                Text(verbatim: "L\(circuit.phase)").font(.footnote.weight(.bold)).foregroundStyle(Theme.muted)
            }
        }
        .frame(width: 64)
        .accessibilityElement(children: .combine)
    }

    private func groups(_ panel: EngPanel) -> some View {
        VStack(spacing: 0) {
            ForEach(panel.circuits) { circuit in
                HStack(alignment: .top, spacing: 10) {
                    Text(verbatim: "\(circuit.number)").font(.subheadline.weight(.heavy)).monospacedDigit().foregroundStyle(Theme.ink).frame(width: 24)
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
    let onSelect: (EngIssue) -> Void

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
        VStack(alignment: .leading, spacing: 16) {
            if plan.issues.isEmpty && !plan.isEmpty {
                Label("Замечаний нет: трассы, зоны ванной, УЗО, автоматы и уклоны — по правилам", systemImage: "checkmark.seal.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accentDeep)
            }
            ForEach([MEPSeverity.error, .warning, .note], id: \.self) { severity in
                let list = plan.issues.filter { $0.severity == severity }
                if !list.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(verbatim: title(severity) + " · \(list.count)").font(.subheadline.weight(.heavy)).foregroundStyle(color(severity))
                        VStack(spacing: 0) {
                            ForEach(list) { issue in
                                Button { Haptics.selection(); onSelect(issue) } label: { row(issue) }
                                    .buttonStyle(.plain)
                                if issue.id != list.last?.id { Divider() }
                            }
                        }
                        .padding(.horizontal, 12)
                        .softCard(radius: 18)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Что проверяем").font(.subheadline.weight(.heavy)).foregroundStyle(Theme.muted)
                Text(verbatim: checks.tr)
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func title(_ severity: MEPSeverity) -> String {
        switch severity {
        case .error: return "Ошибки".tr
        case .warning: return "Предупреждения".tr
        case .note: return "Подсказки".tr
        }
    }

    private func color(_ severity: MEPSeverity) -> Color {
        switch severity {
        case .error: return Theme.danger
        case .warning: return Theme.warning
        case .note: return Theme.muted
        }
    }

    private func row(_ issue: EngIssue) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: issue.severity == .error ? "exclamationmark.octagon.fill" : (issue.severity == .warning ? "exclamationmark.triangle.fill" : "info.circle.fill"))
                .font(.subheadline).foregroundStyle(color(issue.severity)).frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(issue.message.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                let place = EngText.place(issue, plan: plan)
                if !place.isEmpty { Text(verbatim: place).font(.footnote).foregroundStyle(Theme.muted) }
                if let norm = issue.norm {
                    Text(verbatim: (norm.status == .norm ? "норма".tr : "рекомендация".tr) + " · " + EngText.source(norm))
                        .font(.footnote.weight(.bold)).foregroundStyle(norm.status == .norm ? Theme.accentDeep : Theme.warning)
                }
            }
            Spacer(minLength: 0)
            // Нажатие показывает место на плане — говорим это словами, не только значком.
            HStack(spacing: 3) {
                Image(systemName: "scope").accessibilityHidden(true)
                Text("на плане").lineLimit(1)
            }
            .font(.footnote.weight(.semibold)).foregroundStyle(Theme.accentDeep)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Theme.accentTint, in: MaketPlate())
            .fixedSize()
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .accessibilityHint(Text("Показать на плане"))
    }
}

// MARK: - Материалы и деньги

struct EngineeringSpecPane: View {
    @EnvironmentObject private var store: AppStore
    let plan: EngineeringPlan
    let demo: Bool
    let onShopping: () -> Void
    let onEstimate: () -> Void
    /// «Отправить электрику»: текст схемы и таблицы щита и материалов.
    let onShare: () -> Void
    /// «Выгрузка» — общий лист выгрузки объекта (чертежи, смета, модель).
    let onExport: () -> Void
    /// Листы с трассами сетей — просмотр чертежей объекта.
    @State private var drawings: DrawingRequest? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            money
            actions
            ForEach(EngSection.allCases, id: \.self) { section in
                let lines = plan.spec.filter { $0.section == section }
                if !lines.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(verbatim: section.code + " · " + section.title.tr).font(.subheadline.weight(.heavy)).foregroundStyle(Theme.muted)
                        VStack(spacing: 0) {
                            ForEach(lines) { line in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(verbatim: line.name.tr + (line.variant.isEmpty ? "" : " " + line.variant)).font(.subheadline).foregroundStyle(Theme.ink)
                                            .fixedSize(horizontal: false, vertical: true)
                                        if !line.note.isEmpty { Text(line.note.tr).font(.footnote).foregroundStyle(Theme.muted) }
                                    }
                                    Spacer(minLength: 6)
                                    Text(verbatim: EngText.quantity(line)).font(.subheadline.weight(.bold)).monospacedDigit().foregroundStyle(Theme.ink)
                                }
                                .padding(.vertical, 7)
                                if line.id != lines.last?.id { Divider() }
                            }
                        }
                        .padding(.horizontal, 12)
                        .softCard(radius: 18)
                    }
                }
            }
            Text("Количество — по трассам схемы с запасом (кабель 15 %, трубы 10 %). Точные марки и цены — в закупке и у мастера.")
                .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .fullScreenCover(item: $drawings) { request in
            DrawingSetView(source: request.source, objectName: request.name, address: request.address, engineering: request.engineering,
                           audience: .foreman)
        }
    }

    /// Что сделать с расчётом: у каждого действия — строка, что будет после нажатия.
    private var actions: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                MaketButton(title: "В список покупок", icon: "cart.badge.plus", fill: true, action: onShopping)
                    .disabled(demo).opacity(demo ? 0.5 : 1)
                Text("материалы схемы с запасом добавятся в список покупок")
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
            MaketActionGroup {
                MaketActionRow(symbol: "doc.text", title: "В смету", detail: "работы по электрике и сантехнике войдут в смету",
                               enabled: !demo, palette: .amber, separator: true, action: onEstimate)
                MaketActionRow(symbol: "doc.text.magnifyingglass", title: "Чертежи сетей",
                               detail: "листы с трассами — посмотреть, распечатать, отправить",
                               enabled: !demo, disabledReason: drawingsReason, palette: .teal, separator: true) {
                    drawings = DrawingRequest.forObject(store)
                }
                MaketActionRow(symbol: "arrow.down.doc", title: "Выгрузка", detail: "чертежи, смета, 3D‑модель, акт — себе или мастеру",
                               enabled: !demo, palette: .blue, separator: true, action: onExport)
                MaketActionRow(symbol: "paperplane", title: "Отправить электрику", detail: "схема текстом и таблицы щита и материалов",
                               palette: .green, action: onShare)
            }
            if demo {
                Text("Это пример. Список покупок, смета и чертежи — для вашего объекта.").font(.footnote).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Почему чертежи сетей не открыть (русский ключ); nil — можно.
    private var drawingsReason: String? {
        guard !demo, store.floorPlans.isEmpty else { return nil }
        return "Чертежи появятся, когда в объекте будет хотя бы одна комната"
    }

    /// Ориентир по ценам сметы: работы по точкам и материалы из прайса работ (коэффициент региона объекта).
    private var money: some View {
        let region = store.userRegion
        let labor = store.objectPriceSettings.laborFactor(regionName: region?.region, city: region?.city ?? store.projectCity)
        let materials = RegionPriceFactor.materials(regionName: region?.region, city: region?.city ?? store.projectCity)
        let devices = plan.devices
        let small: Set<EngDevice.Kind> = [.rj45, .tvOutlet, .intercom]
        let water: Set<EngDevice.Kind> = [.coldOutlet, .hotOutlet, .drainOutlet]
        var points = 0
        var fixtureKeys = Set<String>()
        var floor = 0.0
        for device in devices {
            let kind = device.kind
            if (kind.isSocket && kind != .powerSocket) || kind.isSwitch || kind.isLight || small.contains(kind) { points += 1 }
            if water.contains(kind) { fixtureKeys.insert((device.roomID?.uuidString ?? "") + "|" + device.purpose) }
            if kind == .floorHeating { floor += (device.value ?? 0) / 150 }
        }
        let fixtures = fixtureKeys.count
        let quantities: [(String, Double)] = [("el.point", Double(points)), ("el.power32", Double(devices.filter { $0.kind == .powerSocket }.count)),
                                              ("el.panel", plan.panel == nil ? 0 : 1), ("el.floorHeating", floor),
                                              ("pl.point", Double(fixtures)), ("pl.collector", devices.contains { $0.kind == .collector } ? 1 : 0)]
        var work = 0.0, stuff = 0.0
        for (code, quantity) in quantities where quantity > 0 {
            work += WorksPriceBook.price(code, factor: labor).value * quantity
            stuff += (WorksPriceBook.rate(code)?.material ?? 0) * materials * quantity
        }
        return VStack(alignment: .leading, spacing: 6) {
            Text("Ориентир по ценам сметы").font(.subheadline.weight(.heavy)).foregroundStyle(Theme.muted)
            HStack(alignment: .firstTextBaseline) {
                Text(CalculationEngine.money(work + stuff)).font(.title2.weight(.heavy)).monospacedDigit().foregroundStyle(Theme.ink)
                Spacer(minLength: 4)
            }
            Text(String(format: "работы %@ · материалы %@ · электроточек %lld, сантехточек %lld".tr,
                        CalculationEngine.money(work), CalculationEngine.money(stuff), points, fixtures))
                .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard(radius: 18)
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

    private let powers: [Double] = [5, 7, 10, 12, 15, 20, 24, 48]

    var body: some View {
        NavigationStack {
            Form {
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
                    Toggle("Тёплый пол в санузлах", isOn: $options.floorHeating)
                    Toggle("Подготовка под кондиционеры", isOn: $options.airConditioners)
                    Toggle("Сигнализация: датчик в прихожей и на двери", isOn: $options.alarm)
                } footer: {
                    Text("Розетки, выключатели и свет — по дизайну комнат; трассы и группы щита пересчитаются сразу.")
                }
                Section {
                    Picker("Разрешённая мощность", selection: $options.allowedPower) {
                        Text("Типовая").tag(Double?.none)
                        ForEach(powers, id: \.self) { value in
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
            .tint(Theme.accent)
            .scrollContentBackground(.hidden)
            .background { MeshBackground(intensity: 0.6, drifting: false) }
            .navigationTitle(Text("Настройки схемы"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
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
                    Text(verbatim: standard.title.tr).font(.title3.weight(.heavy)).foregroundStyle(Theme.accentDeep)
                    Text("Схема строится автоматически по нормам страны: из планировки, мебели и сантехники. Где пункт нормы подтверждён — он указан; где это практика монтажа или укрупнённый расчёт — помечено «рекомендация».")
                        .font(.subheadline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                    ForEach([EngNorm.Status.norm, .recommendation], id: \.self) { status in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(verbatim: (status == .norm ? "Нормы" : "Рекомендации").tr).font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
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
            .background { MeshBackground(intensity: 0.6, drifting: false) }
            .navigationTitle(Text("Нормы и как считаем"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } }
            }
        }
    }
}

// MARK: - «Отправить электрику»

/// Схема текстом и таблицы CSV (через общую выгрузку `CSVTable`): щит с группами и материалы. Листы чертежей — в
/// «Чертежах сетей» и «Выгрузке».
enum EngineeringShare {
    /// «Инженерные сети — Квартира на Лесной. Нормы: … Щит: … Группы: … Замечания: …» — на языке приложения.
    static func text(_ plan: EngineeringPlan, title: String) -> String {
        var lines: [String] = [String(format: "Инженерные сети — %@".tr, title), String(format: "Нормы: %@".tr, plan.standard.title.tr)]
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
