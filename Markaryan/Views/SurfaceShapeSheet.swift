import SwiftUI

// MARK: - «По форме»: площадь не прямоугольной или кривой поверхности для поля «Площадь» любого калькулятора.
// Одна точка встраивания — `SurfaceShapeButton`: кнопка под полем площади открывает лист, выбранная площадь
// возвращается в поле. Расчёт — Core/SurfaceShapes.swift; этот экран можно переделать под новый дизайн, не трогая его.

struct SurfaceShapeButton: View {
    /// Подставить площадь (м², текстом в формате калькулятора) в поле.
    let onPick: (String) -> Void
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            Label("По форме: арка, свод, купол, контур…", systemImage: "skew")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text("Посчитать площадь кривой или не прямоугольной поверхности"))
        .sheet(isPresented: $open) {
            SurfaceShapeSheet { area in onPick(area); open = false }
        }
    }
}

struct SurfaceShapeSheet: View {
    let onUse: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var kind: SurfaceShapeKind = .vault
    @State private var texts: [String: String] = [:]
    @State private var pointsText = "0 0; 6 0; 6 4; 3 6; 0 4"
    @State private var useProjection = false
    @FocusState private var focused: String?

    private var measure: Result<SurfaceMeasure, Error> {
        var numbers: [String: Double] = [:]
        for param in kind.params {
            if let value = CalculationEngine.parse(texts[param.id] ?? param.initial) { numbers[param.id] = value }
        }
        let points = kind == .polygon ? (SurfaceGeometry.parsePoints(pointsText) ?? []) : []
        if kind == .polygon && SurfaceGeometry.parsePoints(pointsText) == nil {
            return .failure(SurfaceShapeError(message: "Не разобрать точки: пишите пары «x y» через точку с запятой."))
        }
        return Result { try SurfaceGeometry.measure(kind, numbers, points: points) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ParamCard("Кривые поверхности", icon: "rainbow", palette: .blue) {
                        OptionChips(SurfaceShapeKind.allCases.filter(\.isCurved).map { ($0.rawValue, $0.title) }, selection: kindBinding)
                    }
                    ParamCard("Плоские фигуры", icon: "triangle", palette: .slate) {
                        OptionChips(SurfaceShapeKind.allCases.filter { !$0.isCurved }.map { ($0.rawValue, $0.title) }, selection: kindBinding)
                    }
                    ParamCard(kind.title, icon: kind.icon, palette: .teal) {
                        Text(kind.summary.tr).font(.caption).foregroundStyle(Theme.muted)
                        SurfaceProfilePreview(kind: kind, measure: try? measure.get(), values: currentNumbers)
                            .frame(height: 120).frame(maxWidth: .infinity)
                        if kind == .polygon {
                            Text("Точки контура по порядку обхода, метры: «x y; x y; …»").font(.caption).foregroundStyle(Theme.muted)
                            TextField("0 0; 6 0; 6 4", text: $pointsText, axis: .vertical).lineLimit(2...6)
                                .font(.body.monospacedDigit()).padding(12).fieldSurface(14).focused($focused, equals: "points")
                        } else {
                            ForEach(kind.params) { param in
                                NumberInputField(title: "\(param.title.tr), \(param.unit.tr)", text: textBinding(param), id: param.id, focused: $focused)
                            }
                        }
                    }
                    resultCard
                }
                .padding(20)
            }
            .background(Theme.background)
            .navigationTitle(Text("Площадь по форме"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
        }
    }

    @ViewBuilder private var resultCard: some View {
        switch measure {
        case .failure(let error):
            Label(error.localizedDescription.tr, systemImage: "exclamationmark.circle").font(.subheadline).foregroundStyle(Theme.danger)
        case .success(let m):
            ParamCard("Результат", icon: "equal", palette: .green) {
                row("Площадь поверхности (развёртка)", m.area, "м²")
                if kind.isCurved { row("Площадь в плане", m.projection, "м²") }
                if let arc = m.arcLength { row(kind == .hipRoof ? "Длина ребра" : (kind == .cone ? "Образующая" : "Длина дуги"), arc, "м") }
                if let ends = m.endsArea { row("Два торца под дугой", ends, "м²") }
                row("Периметр по краю", m.perimeter, "м")
                if let volume = m.volume { row("Объём под поверхностью", volume, "м³") }
                if let r = m.radius { row("Радиус", r, "м") }
                if kind.isCurved {
                    Toggle("Подставить площадь в плане, а не развёртку", isOn: $useProjection).font(.caption)
                }
                PrimaryButton(title: "Подставить площадь", icon: "arrow.down.to.line") {
                    let value = useProjection && kind.isCurved ? m.projection : m.area
                    onUse(CalculationEngine.format((value * 100).rounded() / 100))
                }
            }
        }
    }

    private func row(_ title: String, _ value: Double, _ unit: String) -> some View {
        HStack {
            Text(title.tr).foregroundStyle(Theme.muted)
            Spacer()
            Text("\(CalculationEngine.format(value)) \(unit.tr)").font(.headline.monospacedDigit()).foregroundStyle(Theme.ink)
        }
    }

    private var currentNumbers: [String: Double] {
        var numbers: [String: Double] = [:]
        for param in kind.params { numbers[param.id] = CalculationEngine.parse(texts[param.id] ?? param.initial) }
        return numbers
    }

    private var kindBinding: Binding<String> {
        Binding(get: { kind.rawValue }, set: { kind = SurfaceShapeKind(rawValue: $0) ?? kind; useProjection = false })
    }

    private func textBinding(_ param: SurfaceParam) -> Binding<String> {
        Binding(get: { texts[param.id] ?? param.initial }, set: { texts[param.id] = $0 })
    }
}

/// Схематичный профиль формы (вид сбоку или сверху), чтобы было понятно, что значат размеры.
struct SurfaceProfilePreview: View {
    let kind: SurfaceShapeKind
    let measure: SurfaceMeasure?
    let values: [String: Double]

    var body: some View {
        Canvas { context, size in
            let path = profile(in: CGRect(origin: .zero, size: size).insetBy(dx: 12, dy: 12))
            context.fill(path, with: .color(Theme.accent.opacity(0.15)))
            context.stroke(path, with: .color(Theme.accent), lineWidth: 2.5)
        }
        .accessibilityHidden(true)
    }

    private func v(_ id: String, _ fallback: Double) -> Double { values[id].flatMap { $0 > 0 ? $0 : nil } ?? fallback }

    private func profile(in r: CGRect) -> Path {
        var path = Path()
        switch kind {
        case .vault, .semicircleVault, .segment, .dome:
            // Дуга по хорде и подъёму, вписанная в рамку с сохранением пропорций.
            let chord = kind == .dome ? v("diameter", 4) : v("span", 4)
            let rise = kind == .semicircleVault ? chord / 2 : v("rise", 1)
            let scale = min(r.width / chord, r.height / rise)
            let w = chord * scale, h = rise * scale
            let left = CGPoint(x: r.midX - w / 2, y: r.maxY), right = CGPoint(x: r.midX + w / 2, y: r.maxY)
            let radius = ArcMath.radius(chord: w, rise: h)
            let center = CGPoint(x: r.midX, y: r.maxY - h + radius)
            let half = ArcMath.angle(chord: w, rise: h) / 2
            path.move(to: left)
            path.addArc(center: center, radius: radius, startAngle: .radians(-.pi / 2 - half), endAngle: .radians(-.pi / 2 + half), clockwise: false)
            path.addLine(to: right)
            path.closeSubpath()
        case .cone, .triangle, .hipRoof:
            let base = kind == .triangle ? v("base", 6) : (kind == .cone ? v("diameter", 4) : v("length", 6))
            let h = kind == .triangle ? v("height", 2) : v("rise", 1.5)
            let scale = min(r.width / base, r.height / h)
            path.move(to: CGPoint(x: r.midX - base * scale / 2, y: r.maxY))
            path.addLine(to: CGPoint(x: r.midX, y: r.maxY - h * scale))
            path.addLine(to: CGPoint(x: r.midX + base * scale / 2, y: r.maxY))
            path.closeSubpath()
        case .wave:
            let span = v("span", 6), amp = v("amplitude", 0.5), waves = v("waves", 2)
            let scale = min(r.width / span, r.height / max(amp, span / 6))
            let w = span * scale, a = amp * scale / 2
            for i in 0...120 {
                let x = Double(i) / 120 * w
                let p = CGPoint(x: r.midX - w / 2 + x, y: r.midY - a * sin(2 * .pi * waves * x / w))
                if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
        case .trapezoid:
            let bottom = v("bottom", 6), top = v("top", 3), h = v("height", 2)
            let scale = min(r.width / max(bottom, top), r.height / h)
            path.move(to: CGPoint(x: r.midX - bottom * scale / 2, y: r.maxY))
            path.addLine(to: CGPoint(x: r.midX - top * scale / 2, y: r.maxY - h * scale))
            path.addLine(to: CGPoint(x: r.midX + top * scale / 2, y: r.maxY - h * scale))
            path.addLine(to: CGPoint(x: r.midX + bottom * scale / 2, y: r.maxY))
            path.closeSubpath()
        case .rectangle:
            let a = v("length", 5), b = v("width", 3)
            let scale = min(r.width / a, r.height / b)
            path.addRect(CGRect(x: r.midX - a * scale / 2, y: r.midY - b * scale / 2, width: a * scale, height: b * scale))
        case .circle, .sector:
            let side = min(r.width, r.height)
            let c = CGPoint(x: r.midX, y: r.midY)
            if kind == .circle { path.addEllipse(in: CGRect(x: c.x - side / 2, y: c.y - side / 2, width: side, height: side)) }
            else {
                path.move(to: c)
                path.addArc(center: c, radius: side / 2, startAngle: .degrees(-90), endAngle: .degrees(-90 + v("angle", 90)), clockwise: false)
                path.closeSubpath()
            }
        case .polygon:
            path.addRect(CGRect(x: r.midX - 20, y: r.midY - 20, width: 40, height: 40))
        }
        return path
    }
}
