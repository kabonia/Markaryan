import SwiftUI
import ARKit

// MARK: - «По форме»: площадь не прямоугольной или кривой поверхности для поля «Площадь» любого калькулятора.
// Одна точка встраивания — `SurfaceShapeButton`: кнопка под полем площади открывает лист, выбранная площадь
// возвращается в поле. Расчёт — Core/SurfaceShapes.swift; этот экран можно переделать под новый дизайн, не трогая его.

/// Единственная точка встраивания в калькулятор: под полем «Площадь» — «По форме», у калькулятора свода под пролётом —
/// «Измерить камерой» (заполняет пролёт, подъём и длину). Для остальных полей ничего не показывает.
struct SurfaceShapeEntry: View {
    let kind: CalculationKind
    let fieldID: String
    /// Записать значение в поле калькулятора: id поля и текст числа (метры, м²).
    let write: (String, String) -> Void
    @State private var camera = false

    init(kind: CalculationKind, fieldID: String, write: @escaping (String, String) -> Void) {
        self.kind = kind; self.fieldID = fieldID; self.write = write
    }

    var body: some View {
        if fieldID == "area" {
            SurfaceShapeButton(place: .calculator(kind.rawValue)) { write("area", $0) }
        } else if kind == .archRoof && fieldID == "span" && ARWorldTrackingConfiguration.isSupported {
            Button { camera = true } label: {
                Label("Измерить арку камерой", systemImage: "viewfinder").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
            }
            .buttonStyle(.quiet)
            .fullScreenCover(isPresented: $camera) {
                SurfaceCaptureView(kind: .vault, place: .calculator(kind.rawValue)) { outcome in
                    guard case .shape(let result) = outcome else { return }
                    for id in ["span", "rise", "length"] {
                        if let value = result.values[id] { write(id, CalculationEngine.inputText((value * 100).rounded() / 100)) }
                    }
                }
            }
        }
    }
}

struct SurfaceShapeButton: View {
    /// Калькулятор, в котором стоит кнопка.
    let place: AppPlace
    /// Подставить площадь (м², текстом в формате калькулятора) в поле.
    let onPick: (String) -> Void
    @State private var open = false

    init(place: AppPlace, onPick: @escaping (String) -> Void) { self.place = place; self.onPick = onPick }

    var body: some View {
        Button { open = true } label: {
            VStack(alignment: .leading, spacing: 2) {
                Label("Не прямоугольник? Посчитать по форме", systemImage: "skew")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                Text("Арка, навес, купол, колонна, изогнутая стена, клумба — можно мерить с земли")
                    .font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text("Посчитать площадь кривой или не прямоугольной поверхности"))
        .sheet(isPresented: $open) {
            SurfaceShapeSheet(place: place) { area in onPick(area); open = false }
        }
    }
}

struct SurfaceShapeSheet: View {
    let place: AppPlace
    let onUse: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var kind: SurfaceShapeKind = .vault
    @State private var texts: [String: String] = [:]
    @State private var pointsText = "0 0; 6 0; 6 4; 3 6; 0 4"
    @State private var useProjection = false
    /// Дуга, купол или конус прогибом вниз (тент, чаша, воронка): площадь та же, меняются картинка и подписи.
    @State private var downward = false
    @FocusState private var focused: String?
    @State private var camera = false
    /// Предупреждение обмера камерой (точки разбросаны, не полукруг…).
    @State private var captureNote: String?
    /// «Ввести точки вручную» открыто.
    @State private var typing = false
    /// Площадь по сетке лидара — показывается вместо расчёта по размерам, пока их не поменяли.
    @State private var meshArea: Double?

    init(place: AppPlace, onUse: @escaping (String) -> Void) { self.place = place; self.onUse = onUse }

    // Ввод в метрах или футах — как выбрано в профиле (Units.imperial); расчёт всегда в метрах.
    private let imperial = Units.imperial
    private static let foot = 0.3048
    private func isLength(_ param: SurfaceParam) -> Bool { param.unit == "м" }
    private func unitLabel(_ param: SurfaceParam) -> String { isLength(param) && imperial ? "ft" : param.unit.tr }
    /// Начальное значение поля в единицах человека: в футах — пересчёт метров с одним знаком.
    private func initialText(_ param: SurfaceParam) -> String {
        guard imperial, isLength(param), let meters = CalculationEngine.parse(param.initial) else { return param.initial }
        return CalculationEngine.inputText((meters / Self.foot * 10).rounded() / 10)
    }
    /// Число из поля в метрах (или как есть — для градусов и штук).
    private func number(_ param: SurfaceParam) -> Double? {
        guard let value = CalculationEngine.parse(texts[param.id] ?? initialText(param)) else { return nil }
        return isLength(param) && imperial ? value * Self.foot : value
    }
    /// Точки контура в метрах.
    private var pointsInMeters: [(x: Double, y: Double)]? {
        SurfaceGeometry.parsePoints(pointsText).map { pts in imperial ? pts.map { ($0.x * Self.foot, $0.y * Self.foot) } : pts }
    }

    private var measure: Result<SurfaceMeasure, Error> {
        let numbers = currentNumbers
        let points = kind == .polygon ? (pointsInMeters ?? []) : []
        if kind == .polygon && pointsInMeters == nil {
            return .failure(SurfaceShapeError(message: "Точки не разобрать. Пишите по два числа на угол, между углами — точка с запятой."))
        }
        return Result { try SurfaceGeometry.measure(kind, numbers, points: points) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(SurfaceGuide.purpose.tr).font(.subheadline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                            ForEach(Array(SurfaceGuide.steps.enumerated()), id: \.offset) { index, step in
                                Label { Text(step.tr).font(.subheadline) } icon: { Text("\(index + 1)").font(.subheadline.weight(.semibold)) }
                                    .foregroundStyle(Theme.muted)
                            }
                        }
                        .padding(.top, 10).frame(maxWidth: .infinity, alignment: .leading)
                    } label: {
                        Text("Зачем это").font(.headline).foregroundStyle(Theme.ink).frame(minHeight: 44)
                    }
                    .tint(Theme.muted)
                    .padding(.horizontal, 16).padding(.vertical, 6).softCard()
                    shapes("Кривые поверхности", curved: true)
                    shapes("Плоские фигуры", curved: false)
                    ParamCard(kind.title, icon: kind.icon, palette: .teal) {
                        Text(kind.summary.tr).font(.subheadline).foregroundStyle(Theme.muted)
                        if kind.canSag {
                            PillSegmented(selection: $downward, segments: [PillSegment("Дугой вверх", value: false), PillSegment("Прогибом вниз", value: true)], style: .neutral)
                        }
                        if cameraReady {
                            Button { camera = true } label: { SecondaryActionLabel(title: "Измерить камерой", icon: "viewfinder") }
                                .buttonStyle(PressScaleStyle(scale: 0.98))
                        }
                        if let captureNote { Label(captureNote.tr, systemImage: "exclamationmark.triangle").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger) }
                        SurfaceProfilePreview(kind: kind, measure: try? measure.get(), values: currentNumbers,
                                              points: kind == .polygon ? (pointsInMeters ?? []) : [], downward: downward && kind.canSag)
                            .frame(height: 120).frame(maxWidth: .infinity)
                        Label(SurfaceGuide.fromGround(kind).tr, systemImage: "figure.stand").font(.subheadline).foregroundStyle(Theme.muted)
                        if kind == .polygon {
                            // Камерой проще всего; точки числами — для тех, у кого есть чертёж.
                            Button { withAnimation(.snappy) { typing.toggle() } } label: {
                                Label("Ввести точки вручную", systemImage: typing ? "chevron.down" : "chevron.right").font(.subheadline.weight(.semibold))
                                    .foregroundStyle(Theme.accent).frame(minHeight: 44, alignment: .leading).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if typing || !cameraReady { typedPoints }
                        } else {
                            ForEach(kind.params) { param in
                                NumberInputField(title: "\(param.title.tr), \(unitLabel(param))", text: textBinding(param), id: param.id, focused: $focused)
                            }
                        }
                    }
                    resultCard
                }
                .padding(20)
            }
            .screenBackground()
            .helperScreen("Площадь по форме")
            .pageTitle(Text("Площадь по форме"))
            .windowBar { dismiss() }
            .fullScreenCover(isPresented: $camera) { SurfaceCaptureView(kind: kind, place: place) { apply($0) } }
            .onChange(of: texts) { _, _ in meshArea = nil; captureNote = nil }
            .onChange(of: pointsText) { _, _ in meshArea = nil }
        }
    }

    private var cameraReady: Bool { SurfaceCapture.steps(for: kind) != nil && ARWorldTrackingConfiguration.isSupported }

    @ViewBuilder private var typedPoints: some View {
        Text(LocalizedStringKey(imperial
             ? "Обойдите фигуру по углам. Для каждого — два числа: сколько футов вправо от первого угла и сколько вверх. Прямоугольник 6 × 4: «0 0; 6 0; 6 4; 0 4»."
             : "Обойдите фигуру по углам. Для каждого — два числа: сколько метров вправо от первого угла и сколько вверх. Прямоугольник 6 × 4: «0 0; 6 0; 6 4; 0 4»."))
            .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        TextField("0 0; 6 0; 6 4", text: $pointsText, axis: .vertical).lineLimit(2...6)
            .font(.body.monospacedDigit()).padding(12).fieldSurface(14).focused($focused, equals: "points")
            .keyboardType(.numbersAndPunctuation)
    }

    /// Фигуры — картинками: узнают по виду, а не по названию.
    private func shapes(_ title: String, curved: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 10, alignment: .top)], spacing: 10) {
                ForEach(SurfaceShapeKind.allCases.filter { $0.isCurved == curved }) { item in
                    let on = item == kind
                    Button { Haptics.selection(); kindBinding.wrappedValue = item.rawValue } label: {
                        VStack(spacing: 6) {
                            SurfaceProfilePreview(kind: item, measure: nil, values: [:], points: [(0, 0), (6, 0), (6, 4), (3, 6), (0, 4)])
                                .frame(height: 64)
                            Text(item.title.tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
                                .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .background(Theme.panel)
                        .modifier(StyleTileFrame(on: on))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.97))
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }

    /// Итог обмера камерой → форма и поля листа (в футах, если так выбрано в профиле).
    private func apply(_ outcome: SurfaceCaptureOutcome) {
        switch outcome {
        case .meshArea(let area):
            meshArea = area
            captureNote = nil
        case .shape(let result):
            kind = result.kind
            downward = result.downward
            var filled: [String: String] = [:]
            for param in result.kind.params {
                guard let meters = result.values[param.id] else { continue }
                let value = isLength(param) && imperial ? meters / Self.foot : meters
                filled[param.id] = CalculationEngine.inputText((value * 100).rounded() / 100)
            }
            texts = filled
            if result.kind == .polygon { pointsText = SurfaceCapture.pointsText(result.points, feet: imperial) }
            // Подсказку ставим после полей: их onChange её сбросил бы.
            DispatchQueue.main.async { captureNote = result.warning; meshArea = nil }
        }
    }

    @ViewBuilder private var resultCard: some View {
        if let meshArea {
            ParamCard("По 3D‑скану", icon: "cube.transparent", palette: .green) {
                row("Площадь самой поверхности", Units.area(meshArea, digits: 2))
                Text("Настоящая поверхность внутри обведённого контура. Измените размеры выше — посчитаем по форме.").font(.footnote).foregroundStyle(Theme.muted)
                PrimaryButton(title: "Подставить площадь", icon: "arrow.down.to.line") {
                    onUse(CalculationEngine.inputText((meshArea * 100).rounded() / 100))
                }
            }
        } else {
            shapeResult
        }
    }

    @ViewBuilder private var shapeResult: some View {
        switch measure {
        case .failure(let error):
            Label(error.localizedDescription.tr, systemImage: "exclamationmark.circle").font(.subheadline).foregroundStyle(Theme.danger)
        case .success(let m):
            ParamCard("Результат", icon: "equal", palette: .green) {
                row("Площадь самой поверхности", Units.area(m.area, digits: 2))
                if kind.isCurved {
                    row("Площадь её тени на земле", Units.area(m.projection, digits: 2))
                    Text("Поверхность — для материала (плитка, краска, кровля). Тень на земле — для фундамента и участка.")
                        .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                if let arc = m.arcLength { row(kind == .hipRoof ? "Длина ребра" : (kind == .cone ? "Длина ската" : "Длина дуги"), Units.length(arc)) }
                if let ends = m.endsArea { row(sags ? "Два торца над прогибом" : "Два торца под дугой", Units.area(ends, digits: 2)) }
                row("Периметр по краю", Units.length(m.perimeter))
                if let volume = m.volume { row(sags ? "Объём прогиба" : "Объём под поверхностью", Units.volume(volume)) }
                if let r = m.radius { row("Радиус", Units.length(r)) }
                if kind.isCurved {
                    Toggle("Подставить площадь тени, а не самой поверхности", isOn: $useProjection).font(.subheadline).tint(Theme.fill)
                }
                if imperial {
                    Text("Калькулятор считает в м²: площадь подставится в квадратных метрах.").font(.footnote).foregroundStyle(Theme.muted)
                }
                PrimaryButton(title: "Подставить площадь", icon: "arrow.down.to.line") {
                    let value = useProjection && kind.isCurved ? m.projection : m.area
                    onUse(CalculationEngine.inputText((value * 100).rounded() / 100))
                }
            }
        }
    }

    private var sags: Bool { downward && kind.canSag }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title.tr).foregroundStyle(Theme.muted)
            Spacer()
            Text(value).font(.headline.monospacedDigit()).foregroundStyle(Theme.ink)
        }
    }

    private var currentNumbers: [String: Double] {
        var numbers: [String: Double] = [:]
        for param in kind.params { numbers[param.id] = number(param) }
        return numbers
    }

    private var kindBinding: Binding<String> {
        Binding(get: { kind.rawValue }, set: { kind = SurfaceShapeKind(rawValue: $0) ?? kind; useProjection = false; meshArea = nil; captureNote = nil; downward = false })
    }

    private func textBinding(_ param: SurfaceParam) -> Binding<String> {
        Binding(get: { texts[param.id] ?? initialText(param) }, set: { texts[param.id] = $0 })
    }
}

/// Схематичный профиль формы (вид сбоку или сверху), чтобы было понятно, что значат размеры.
struct SurfaceProfilePreview: View {
    let kind: SurfaceShapeKind
    let measure: SurfaceMeasure?
    let values: [String: Double]
    /// Точки контура (для «Контур по точкам»).
    var points: [(x: Double, y: Double)] = []
    /// Прогиб вниз — та же фигура, отражённая сверху вниз.
    var downward = false

    var body: some View {
        Canvas { context, size in
            let path = profile(in: CGRect(origin: .zero, size: size).insetBy(dx: 12, dy: 12))
            context.fill(path, with: .color(Theme.fill.opacity(0.22)))
            context.stroke(path, with: .color(Theme.pick), lineWidth: 2.5)
        }
        .scaleEffect(x: 1, y: downward ? -1 : 1)
        .accessibilityHidden(true)
    }

    private func v(_ id: String, _ fallback: Double) -> Double { values[id].flatMap { $0 > 0 ? $0 : nil } ?? fallback }

    private func profile(in rect: CGRect) -> Path {
        // Всё в Double, в точки — в конце: так не смешиваются CGFloat и Double.
        let left = Double(rect.minX), top = Double(rect.minY), width = Double(rect.width), height = Double(rect.height)
        let midX = left + width / 2, midY = top + height / 2, bottom = top + height
        func pt(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
        var path = Path()
        switch kind {
        case .vault, .semicircleVault, .segment, .dome, .curvedWall:
            // Дуга по хорде и подъёму, вписанная в рамку с сохранением пропорций.
            let chord = kind == .dome ? v("diameter", 4) : v("span", 4)
            let rise = kind == .semicircleVault ? chord / 2 : v("rise", 1)
            let scale = min(width / chord, height / rise)
            let w = chord * scale, h = rise * scale
            let radius = ArcMath.radius(chord: w, rise: h)
            let half = ArcMath.angle(chord: w, rise: h) / 2
            path.move(to: pt(midX - w / 2, bottom))
            path.addArc(center: pt(midX, bottom - h + radius), radius: CGFloat(radius),
                        startAngle: .radians(-Double.pi / 2 - half), endAngle: .radians(-Double.pi / 2 + half), clockwise: false)
            path.addLine(to: pt(midX + w / 2, bottom))
            path.closeSubpath()
        case .cone, .triangle, .hipRoof:
            let base = kind == .triangle ? v("base", 6) : (kind == .cone ? v("diameter", 4) : v("length", 6))
            let h = kind == .triangle ? v("height", 2) : v("rise", 1.5)
            let scale = min(width / base, height / h)
            path.move(to: pt(midX - base * scale / 2, bottom))
            path.addLine(to: pt(midX, bottom - h * scale))
            path.addLine(to: pt(midX + base * scale / 2, bottom))
            path.closeSubpath()
        case .wave:
            let span = v("span", 6), amp = v("amplitude", 0.5), waves = v("waves", 2)
            let scale = min(width / span, height / max(amp, span / 6))
            let w = span * scale, a = amp * scale / 2
            for i in 0...120 {
                let x = Double(i) / 120 * w
                let p = pt(midX - w / 2 + x, midY - a * sin(2 * Double.pi * waves * x / w))
                if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
        case .trapezoid:
            let lower = v("bottom", 6), upper = v("top", 3), h = v("height", 2)
            let scale = min(width / max(lower, upper), height / h)
            path.move(to: pt(midX - lower * scale / 2, bottom))
            path.addLine(to: pt(midX - upper * scale / 2, bottom - h * scale))
            path.addLine(to: pt(midX + upper * scale / 2, bottom - h * scale))
            path.addLine(to: pt(midX + lower * scale / 2, bottom))
            path.closeSubpath()
        case .rectangle, .cylinder:
            // Колонна — вид сбоку: ширина по обхвату, высота.
            let a = kind == .cylinder ? v("girth", 1.2) / Double.pi : v("length", 5), b = kind == .cylinder ? v("height", 3) : v("width", 3)
            let scale = min(width / a, height / b)
            path.addRect(CGRect(x: midX - a * scale / 2, y: midY - b * scale / 2, width: a * scale, height: b * scale))
        case .circle, .sector:
            let side = min(width, height)
            if kind == .circle { path.addEllipse(in: CGRect(x: midX - side / 2, y: midY - side / 2, width: side, height: side)) }
            else {
                path.move(to: pt(midX, midY))
                path.addArc(center: pt(midX, midY), radius: CGFloat(side / 2), startAngle: .degrees(-90), endAngle: .degrees(-90 + v("angle", 90)), clockwise: false)
                path.closeSubpath()
            }
        case .polygon:
            // Контур по введённым точкам (ось y — вверх), вписанный в рамку.
            guard points.count >= 2, let minX = points.map(\.x).min(), let maxX = points.map(\.x).max(),
                  let minY = points.map(\.y).min(), let maxY = points.map(\.y).max() else { break }
            let scale = min(width / max(maxX - minX, 0.01), height / max(maxY - minY, 0.01))
            let offsetX = midX - (maxX - minX) * scale / 2, offsetY = midY + (maxY - minY) * scale / 2
            for (i, p) in points.enumerated() {
                let q = pt(offsetX + (p.x - minX) * scale, offsetY - (p.y - minY) * scale)
                if i == 0 { path.move(to: q) } else { path.addLine(to: q) }
            }
            path.closeSubpath()
        }
        return path
    }

}
