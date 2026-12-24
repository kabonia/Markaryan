import SwiftUI

// MARK: - Рисунок дома, навеса, ангара и забора: меняете размер — меняется и он
// Геометрия — Core/BuildSketch.swift.

struct BuildSketchView: View {
    let sketch: BuildSketch
    /// Цвет стен и крыши: по фасаду и кровле анкеты.
    var wall: UInt32 = 0xECE6D8
    var roof: UInt32 = 0x7C5340
    var height: CGFloat = 230
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { context, size in
            let box = sketch.box, inset: CGFloat = 12
            let wide: CGFloat = CGFloat(max(0.1, box.right - box.left)), tall: CGFloat = CGFloat(max(0.1, box.bottom - box.top))
            let scale: CGFloat = min((size.width - 2 * inset) / wide, (size.height - 2 * inset) / tall)
            let left: CGFloat = (size.width - wide * scale) / 2 - CGFloat(box.left) * scale
            let top: CGFloat = (size.height - tall * scale) / 2 - CGFloat(box.top) * scale
            func at(_ spot: BuildSketch.Spot) -> CGPoint { CGPoint(x: left + CGFloat(spot.x) * scale, y: top + CGFloat(spot.y) * scale) }
            for face in sketch.faces {
                var path = Path()
                path.addLines(face.points.map(at))
                if face.line {
                    context.stroke(path, with: .color(color(face.tint)), lineWidth: face.tint == .edge ? 0.8 : 2)
                } else {
                    path.closeSubpath()
                    context.fill(path, with: .color(color(face.tint)))
                }
            }
            for mark in sketch.marks {
                let text = Text(verbatim: CalculationEngine.format(mark.value) + " " + "м".tr).font(.system(size: 13, weight: .semibold)).foregroundStyle(scheme == .dark ? Color.white : Theme.rgb(0x1B1C1F))
                context.draw(text, at: at(mark.at))
            }
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .accessibilityHidden(true)
    }

    private func color(_ tint: BuildSketch.Tint) -> Color {
        switch tint {
        case .ground: return scheme == .dark ? Theme.rgb(0x26331F) : Theme.rgb(0xCFDDBF)
        case .base(let light): return Self.shade(0x8B8983, 0.55 + 0.45 * light)
        case .wall(let light): return Self.shade(wall, 0.52 + 0.48 * light)
        case .roof(let light): return Self.shade(roof, 0.45 + 0.55 * light)
        case .sheet(let light): return Self.shade(roof, 0.5 + 0.5 * light)
        case .clear(let light): return Self.shade(0x9EC4E8, 0.65 + 0.35 * light).opacity(0.5)
        // Свет в окнах: вечером дом светится, днём стекло голубое.
        case .glass: return scheme == .dark ? Theme.rgb(0xFFD974) : Theme.rgb(0x8FB3CC)
        case .door: return Theme.rgb(0x6B4630)
        case .gate: return Theme.rgb(0x8F98A3)
        case .post: return scheme == .dark ? Theme.rgb(0xC9CED6) : Theme.rgb(0x7E848D)
        case .edge: return Color.black.opacity(0.28)
        }
    }

    private static func shade(_ hex: UInt32, _ light: Double) -> Color {
        let r = Double((hex >> 16) & 0xFF) / 255, g = Double((hex >> 8) & 0xFF) / 255, b = Double(hex & 0xFF) / 255
        return Color(red: r * light, green: g * light, blue: b * light)
    }
}

extension HouseParams {
    var sketch: BuildSketch {
        .house(length: length, width: width, floors: Array(floorHeights.prefix(floors)), basement: basement, roof: roof, pitch: flatRoof ? 0 : pitch)
    }

    /// Цвет стен по фасаду, а без отделки — по самой стене.
    var wallTint: UInt32 {
        switch facade {
        case "facing", "clinker": return 0xB5694A
        case "siding": return 0xDDE3E6
        case "metal_siding", "fibrocement", "porcelain": return 0xA9AFB5
        case "planken": return 0xB98554
        case "none": return ["timber", "log", "frame", "sip"].contains(walls) ? 0xC89A66 : ["brick", "ceramic"].contains(walls) ? 0xB5694A : 0xC9C8C2
        default: return 0xECE6D8
        }
    }

    var roofTint: UInt32 {
        switch roofCover {
        case "softroof", "pvc", "bitumen": return 0x55585E
        case "profroof", "seamroof": return 0x6B7682
        case "ceramic", "cement": return 0xA5573A
        case "ondulin": return 0x5F7350
        default: return 0x7C5340
        }
    }
}

extension MetalParams {
    var sketch: BuildSketch {
        switch type {
        case "hangar": return .hangar(length: length, width: width, height: height, open: walls == "open", gates: gates, doors: doors)
        case "fence": return .fence(length: length, height: height, filling: filling, gates: gates, wickets: wickets)
        default: return .canopy(length: length, width: width, height: height, roof: roof, clear: cover == "polycarb")
        }
    }
}

/// Сумма, пока двигают размеры: бесплатный расчёт сервера через полсекунды после последнего движения.
@MainActor final class LiveEstimate: ObservableObject {
    @Published private(set) var result: DocEstimateResult?
    @Published private(set) var busy = false
    /// Сумма уже не для этих размеров, а новой нет: связи нет или сервер не ответил.
    @Published private(set) var stale = false
    private var task: Task<Void, Never>?

    func ask(_ path: String, _ body: [String: Any], wait: Duration = .milliseconds(550)) {
        task?.cancel()
        guard AIServerConfig.marketURL != nil else { return }
        busy = true
        task = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled else { return }
            let next = try? await HouseEstimateAPI.post(path, body: body)
            guard !Task.isCancelled, let self else { return }
            if let next { result = next }
            stale = next == nil
            busy = false
        }
    }

    func stop() { task?.cancel(); task = nil; busy = false }
}

/// «7,04 млн ₽» крупно, под ней — площадь и цена метра. Суммы ещё нет — крупно сама площадь.
struct LiveSum: View {
    @ObservedObject var live: LiveEstimate
    /// Площадь для «за метр», м²; nil — метр не показываем (забор).
    let area: Double?
    /// Уже переведено: «138 м² внутри».
    let note: String

    var body: some View {
        let sum = live.result?.totals.typical.total
        VStack(spacing: 2) {
            // Суммы ещё нет — сверху то, что уже известно: площадь, а не прочерк.
            Text(verbatim: sum.map(MoneyText.short) ?? area.map { Units.area($0, digits: 0) } ?? "—").maketFont(46, .light, relativeTo: .largeTitle, digits: true).tracking(-1.9)
                .foregroundStyle(live.stale || sum == nil ? Theme.muted : Theme.ink).opacity(live.busy && sum != nil ? 0.55 : 1)
                .lineLimit(1).minimumScaleFactor(0.5).contentTransition(.numericText())
            Text(verbatim: line(sum)).font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .animation(.snappy, value: sum)
        .accessibilityElement(children: .combine)
    }

    private func line(_ sum: Double?) -> String {
        guard let sum else { return (live.busy ? "считаем сумму…" : "сумма — по кнопке внизу").tr }
        var parts = [note]
        if let area, area >= 1 { parts.append(String(format: "%@ за метр".tr, MoneyText.short(sum / area))) }
        if live.stale { parts.append("нет связи — сумма прошлая".tr) }
        return parts.joined(separator: " · ")
    }
}

/// Из чего сумма: разделы сметы полосами, длинные сверху.
struct LiveSections: View {
    @ObservedObject var live: LiveEstimate

    var body: some View {
        let list = (live.result?.sections ?? []).filter { $0.total > 0 }.sorted { $0.total > $1.total }.prefix(6), top = max(list.first?.total ?? 1, 1)
        if !list.isEmpty {
            VStack(spacing: 13) {
                ForEach(list) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(verbatim: item.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                            Spacer(minLength: 8)
                            Text(verbatim: MoneyText.short(item.total)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                        }
                        GeometryReader { box in Capsule().fill(Theme.fill).frame(width: max(8, box.size.width * item.total / top)) }.frame(height: 7)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(16).softCard()
            .opacity(live.busy ? 0.6 : 1)
            .animation(.snappy, value: live.result)
        }
    }
}
