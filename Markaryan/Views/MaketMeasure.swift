import SwiftUI

// MARK: - Обмер комнаты: чертёж с буквами и длинами стен, ввод числа, «По размерам», окна и двери на своих стенах

/// Чертёж комнаты: толстые стены, у каждой — буква и длина («А · 3,20 м»), окна и двери с подписями; выбранная стена — жёлтая.
struct MaketPlanDrawing: View {
    let polygon: [PlanPoint]
    var openings: [PlanSegment] = []
    var highlight: Int? = nil
    /// Перегородки внутри комнаты: у них нет буквы, но на чертеже они есть.
    var partitions: [PlanSegment] = []
    var columns: [PlanColumn] = []
    /// Сверенные рулеткой стены — с галочкой.
    var checked: [Int] = []
    /// Размеры ещё не введены: у стен только буквы.
    var showsLengths = true
    var title: String? = nil
    var subtitle: String? = nil
    var onWall: ((Int) -> Void)? = nil

    var body: some View {
        GeometryReader { geo in
            let fit = MaketPlanFit(polygon: polygon, size: geo.size, margin: 52)
            ZStack {
                Canvas { context, _ in draw(context, fit: fit) }
                    .accessibilityHidden(true)
                ForEach(polygon.indices, id: \.self) { index in
                    if let onWall {
                        Button { Haptics.selection(); onWall(index) } label: { label(index, fit: fit) }
                            .buttonStyle(PressScaleStyle(scale: 0.95))
                            .accessibilityLabel(Text(MaketWalls.title(index, length: fit.length(index))))
                            .accessibilityHint(Text("Исправить длину"))
                            .position(fit.letterPoint(index))
                    } else {
                        label(index, fit: fit).position(fit.letterPoint(index))
                    }
                }
                if title != nil || subtitle != nil {
                    VStack(spacing: 2) {
                        if let title { Text(title).font(.title2.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink) }
                        if let subtitle { Text(subtitle).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted) }
                    }
                    .position(fit.center)
                    .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { location in
                guard let onWall, let index = fit.nearestWall(to: location) else { return }
                Haptics.selection()
                onWall(index)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    /// «А» и «3,20 м». У стены вдоль экрана — в строку, у боковой — столбиком, у короткой — одна буква: длина рядом не поместится.
    private func label(_ index: Int, fit: MaketPlanFit) -> some View {
        let on = index == highlight
        let short = !showsLengths || fit.screenLength(index) < 58
        let layout = fit.isSide(index) ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            HStack(spacing: 2) {
                Text(MaketWalls.letter(index)).fontWeight(.black)
                if checked.contains(index) { Image(systemName: "checkmark").font(.caption2.weight(.semibold)) }
            }
            if !short { Text(Units.length(fit.length(index))).fontWeight(.semibold).monospacedDigit() }
        }
        .font(.footnote)
        .lineLimit(1).fixedSize()
        .foregroundStyle(on ? Theme.onAccent : Theme.ink)
        .padding(.horizontal, 6).padding(.vertical, 4)
        .frame(minWidth: 26, minHeight: 26)
        .background(on ? Theme.fill : Theme.panel, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
        .contentShape(Rectangle())
    }

    private func draw(_ context: GraphicsContext, fit: MaketPlanFit) {
        guard polygon.count >= 3 else { return }
        var floor = Path()
        floor.addLines(polygon.map(fit.point))
        floor.closeSubpath()
        context.fill(floor, with: .color(Theme.gypsum))
        for index in polygon.indices {
            var wall = Path()
            wall.move(to: fit.point(polygon[index]))
            wall.addLine(to: fit.point(polygon[(index + 1) % polygon.count]))
            let color: Color = index == highlight ? Theme.fill : Theme.ink
            context.stroke(wall, with: .color(color), style: StrokeStyle(lineWidth: 7, lineCap: .square))
        }
        for partition in partitions {
            var line = Path()
            line.move(to: fit.point(partition.start))
            line.addLine(to: fit.point(partition.end))
            context.stroke(line, with: .color(Theme.ink), style: StrokeStyle(lineWidth: 5, lineCap: .square))
        }
        for column in columns {
            var shape = Path()
            shape.addLines(column.footprint.map(fit.point))
            shape.closeSubpath()
            context.fill(shape, with: .color(Theme.ink))
        }
        for opening in openings {
            let a = fit.point(opening.start), b = fit.point(opening.end)
            var gap = Path()
            gap.move(to: a)
            gap.addLine(to: b)
            context.stroke(gap, with: .color(Theme.panel), style: StrokeStyle(lineWidth: 8, lineCap: .butt))
            let label: String
            if opening.kind == .window {
                context.stroke(gap, with: .color(Theme.muted), style: StrokeStyle(lineWidth: 1.2))
                label = String(format: "окно %@".tr, MaketMeasureText.meters(opening.length))
            } else {
                let swing = fit.doorLeaf(opening, polygon: polygon)
                var arc = Path()
                arc.move(to: a)
                arc.addLine(to: swing)
                context.stroke(arc, with: .color(Theme.muted), style: StrokeStyle(lineWidth: 1.2))
                var curve = Path()
                curve.move(to: swing)
                curve.addQuadCurve(to: b, control: CGPoint(x: swing.x + (b.x - a.x), y: swing.y + (b.y - a.y)))
                context.stroke(curve, with: .color(Theme.muted), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                label = String(format: (opening.kind == .door ? "дверь %@" : "проём %@").tr, MaketMeasureText.meters(opening.length))
            }
            let inward = fit.inward(opening, polygon: polygon)
            var mid = CGPoint(x: (a.x + b.x) / 2 + inward.x * 34, y: (a.y + b.y) / 2 + inward.y * 16)
            let text = context.resolve(Text(label).font(.footnote.weight(.medium)).foregroundColor(Theme.muted)), size = text.measure(in: CGSize(width: 200, height: 40))
            // Посередине комнаты стоит площадь: подпись проёма обходит её вдоль своей стены.
            let area = CGRect(x: fit.center.x - 56, y: fit.center.y - 22, width: 112, height: 44)
            if title != nil || subtitle != nil, CGRect(x: mid.x - size.width / 2, y: mid.y - size.height / 2, width: size.width, height: size.height).intersects(area) {
                if abs(inward.x) > abs(inward.y) { mid.y = mid.y < area.midY ? area.minY - size.height / 2 - 2 : area.maxY + size.height / 2 + 2 }
                else { mid.x = mid.x < area.midX ? area.minX - size.width / 2 - 2 : area.maxX + size.width / 2 + 2 }
            }
            context.draw(text, at: mid)
        }
    }
}

/// Вписать контур в рамку: метры → точки экрана.
struct MaketPlanFit {
    let polygon: [PlanPoint]
    let scale: Double
    let offset: CGPoint
    let minX: Double
    let minY: Double

    init(polygon: [PlanPoint], size: CGSize, margin: CGFloat) {
        self.polygon = polygon
        let xs = polygon.map(\.x), ys = polygon.map(\.y)
        let minX = xs.min() ?? 0, maxX = xs.max() ?? 1, minY = ys.min() ?? 0, maxY = ys.max() ?? 1
        let width = max(0.5, maxX - minX), height = max(0.5, maxY - minY)
        let availableW = max(10, Double(size.width - margin * 2)), availableH = max(10, Double(size.height - margin * 2))
        let scale = min(availableW / width, availableH / height)
        self.scale = scale
        self.minX = minX
        self.minY = minY
        self.offset = CGPoint(x: (Double(size.width) - width * scale) / 2, y: (Double(size.height) - height * scale) / 2)
    }

    func point(_ p: PlanPoint) -> CGPoint {
        CGPoint(x: offset.x + CGFloat((p.x - minX) * scale), y: offset.y + CGFloat((p.y - minY) * scale))
    }

    var center: CGPoint {
        guard !polygon.isEmpty else { return .zero }
        let sum = polygon.reduce(PlanPoint(x: 0, y: 0)) { $0 + $1 }
        return point(sum * (1 / Double(polygon.count)))
    }

    /// Единичная нормаль стены наружу (в координатах плана).
    func outward(_ index: Int) -> PlanPoint {
        let a = polygon[index], b = polygon[(index + 1) % polygon.count]
        let length = max(1e-6, a.distance(to: b))
        let d = (b - a) * (1 / length)
        let normal = PlanPoint(x: d.y, y: -d.x)
        let probe = (a + b) * 0.5 + normal * 0.05
        return MaketPlanFit.contains(polygon, probe) ? normal * -1 : normal
    }

    func letterPoint(_ index: Int) -> CGPoint {
        let a = polygon[index], b = polygon[(index + 1) % polygon.count]
        let n = outward(index)
        let mid = point((a + b) * 0.5)
        return CGPoint(x: mid.x + CGFloat(n.x) * 28, y: mid.y + CGFloat(n.y) * 22)
    }

    func length(_ index: Int) -> Double { polygon[index].distance(to: polygon[(index + 1) % polygon.count]) }
    func screenLength(_ index: Int) -> CGFloat { CGFloat(length(index) * scale) }
    /// Боковая стена: идёт больше вниз, чем вправо.
    func isSide(_ index: Int) -> Bool {
        let d = polygon[(index + 1) % polygon.count] - polygon[index]
        return abs(d.y) > abs(d.x)
    }

    /// Направление внутрь комнаты у проёма (экран).
    func inward(_ segment: PlanSegment, polygon: [PlanPoint]) -> CGPoint {
        guard let index = MaketWallEdit.sideIndex(of: segment, in: MaketPlanFit.sides(polygon)) else { return .zero }
        let n = outward(index)
        return CGPoint(x: -n.x, y: -n.y)
    }

    func doorLeaf(_ segment: PlanSegment, polygon: [PlanPoint]) -> CGPoint {
        let a = point(segment.start)
        let inward = inward(segment, polygon: polygon)
        let length = CGFloat(segment.length * scale)
        return CGPoint(x: a.x + inward.x * length, y: a.y + inward.y * length)
    }

    func nearestWall(to location: CGPoint) -> Int? {
        guard polygon.count >= 3 else { return nil }
        let p = PlanPoint(x: Double(location.x - offset.x) / scale + minX, y: Double(location.y - offset.y) / scale + minY)
        let best = polygon.indices.min {
            PlanMath.distance(p, toSegment: polygon[$0], polygon[($0 + 1) % polygon.count])
                < PlanMath.distance(p, toSegment: polygon[$1], polygon[($1 + 1) % polygon.count])
        }
        guard let best else { return nil }
        let distance = PlanMath.distance(p, toSegment: polygon[best], polygon[(best + 1) % polygon.count])
        return distance * scale < 36 ? best : nil
    }

    static func sides(_ polygon: [PlanPoint]) -> [(a: PlanPoint, b: PlanPoint)] {
        polygon.indices.map { (polygon[$0], polygon[($0 + 1) % polygon.count]) }
    }

    static func contains(_ polygon: [PlanPoint], _ point: PlanPoint) -> Bool {
        var inside = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let a = polygon[i], b = polygon[j]
            if (a.y > point.y) != (b.y > point.y), point.x < (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            j = i
        }
        return inside
    }
}

enum MaketMeasureText {
    /// Длина в поле ввода, без единиц: «3,62», а в футах — «11' 10"».
    static func meters(_ value: Double) -> String { Units.imperial ? Sketch.lengthText(value, imperial: true) : CalculationEngine.format((value * 100).rounded() / 100) }
    /// Что вписал человек, м; nil — не число.
    static func parse(_ text: String) -> Double? { Units.imperial ? Sketch.parseLength(text, imperial: true) : CalculationEngine.parse(text) }
    /// Единица рядом с полем.
    static var unit: String { Units.imperial ? "ft" : "м".tr }
    static var keyboard: UIKeyboardType { Units.imperial ? .numbersAndPunctuation : .decimalPad }

    private static let squareFeet = 10.7639
    static var areaUnit: String { Units.imperial ? "sq ft" : "м²".tr }
    /// Площадь в поле ввода, без единиц: «12,1», а в футах — «130».
    static func area(_ squareMeters: Double) -> String {
        CalculationEngine.inputText(Units.imperial ? (squareMeters * squareFeet).rounded() : (squareMeters * 100).rounded() / 100)
    }
    /// Что вписал человек, м²; nil — не число.
    static func parseArea(_ text: String) -> Double? { CalculationEngine.parse(text).map { Units.imperial ? $0 / squareFeet : $0 } }
    /// Цена за единицу площади: «≈ 3 200 ₽ за м²» или «≈ $28 за sq ft». `text` — русский ключ с «за м²».
    static func price(_ perSquareMeter: Double, _ text: String) -> String {
        guard Units.imperial else { return String(format: text.tr, CalculationEngine.money((perSquareMeter / 10).rounded() * 10)) }
        return String(format: text.replacingOccurrences(of: "м²", with: "sq ft").tr, CalculationEngine.money((perSquareMeter / squareFeet).rounded()))
    }
    /// «1,45 × 1,5 м» или «4′ 9″ × 4′ 11″».
    static func size(_ width: Double, _ height: Double) -> String {
        Units.imperial ? Units.length(width) + " × " + Units.length(height) : String(format: "%@ × %@ м".tr, meters(width), meters(height))
    }
}

// MARK: Цифровая клавиатура

@MainActor struct MaketKeypad: View {
    @Binding var text: String
    /// Длина в футах: вместо запятой — знак фута, «12'6» — двенадцать футов шесть дюймов.
    var feet = false

    /// Число ещё не трогали: первая цифра заменяет его целиком (иначе «4» и «5» давали 45 м).
    @State private var untouched = true

    private var mark: String { feet ? "'" : "," }
    private var keys: [String] { ["1", "2", "3", "4", "5", "6", "7", "8", "9", mark, "0", "⌫"] }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(keys, id: \.self) { key in
                Button { press(key) } label: {
                    Group {
                        if key == "⌫" { Image(systemName: "delete.left") } else { Text(key) }
                    }
                    .font(.title2.weight(.medium))
                    .foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .glassPanel(in: RoundedRectangle(cornerRadius: 14, style: .continuous), chip: true)
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
                .accessibilityLabel(Text(verbatim: key == "⌫" ? "Стереть".tr : key == "'" ? "футы".tr : key))
            }
        }
    }

    private func press(_ key: String) {
        Haptics.tap()
        switch key {
        case "⌫": if !text.isEmpty { text.removeLast() }
        case mark:
            if untouched { text = "0" + mark; break }
            if !text.contains(where: { ",.'".contains($0) }) { text += text.isEmpty ? "0" + mark : mark }
        default:
            if untouched { text = key; break }
            if let comma = text.firstIndex(where: { ",.'".contains($0) }), text.distance(from: comma, to: text.endIndex) > 2 { return }
            if text.count < 6 { text += key }
        }
        untouched = false
    }
}

/// Лист «одно число»: стена, потолок. Применить — `apply` (false — не подошло, лист остаётся с подсказкой).
struct MaketNumberSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let hint: String
    let initial: Double
    /// Метры и «м²» пишем и читаем в единицах человека, отдаём всегда в метрах.
    var unit = "м"
    let apply: (Double) -> Bool
    @State private var text = ""
    @State private var failed = false
    private var feet: Bool { Units.imperial && unit == "м" }
    private var isArea: Bool { unit == "м²" }
    private var start: String { feet ? MaketMeasureText.meters(initial) : isArea ? MaketMeasureText.area(initial) : CalculationEngine.format((initial * 100).rounded() / 100) }
    /// Число не меняли — отдаём прежнее, а не округлённое на экране.
    private var typed: Double? {
        if isArea { return text == start ? initial : MaketMeasureText.parseArea(text) }
        return feet ? MaketMeasureText.parse(text) : CalculationEngine.parse(text)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.title3.weight(.semibold)).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                        Text(hint.tr).font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Text(text.isEmpty ? "0" : text).maketFont(34, .semibold, relativeTo: .largeTitle).monospacedDigit().foregroundStyle(Theme.ink)
                    Text(verbatim: feet ? "ft" : isArea ? MaketMeasureText.areaUnit : unit.tr).font(.headline).foregroundStyle(Theme.muted)
                }
                if failed {
                    Label("Так стены не сходятся — проверьте размер", systemImage: "exclamationmark.triangle")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger)
                }
                MaketKeypad(text: $text, feet: feet)
                PrimaryButton(title: "Сохранить", icon: "checkmark") {
                    guard let value = typed, value > 0, apply(value) else { failed = true; Haptics.warning(); return }
                    Haptics.success()
                    dismiss()
                }
                Button { dismiss() } label: { SecondaryActionLabel(title: "Отменить", icon: "xmark") }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
            }
            .padding(20)
        }
        .scrollBounceBehavior(.basedOnSize)
        .screenBackground()
        .presentationDetents([.height(560), .large])
        .presentationDragIndicator(.visible)
        .onAppear { text = start }
    }
}

// MARK: «По размерам»: форма → размеры по стенам → окна и двери

struct MaketManualRoomView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var openPlace
    @Environment(\.dismiss) private var dismiss

    enum Step: Int, Hashable, CaseIterable { case shape, sizes, openings }

    @State private var step: Step = .shape
    @State private var name = ""
    @State private var shape: MaketRoomShape = .rect
    /// Введённое человеком; пусто — на чертеже размер для примера, серым.
    @State private var texts: [String] = ["", ""]
    @State private var current = 0
    @State private var ceiling = ""
    @State private var openings: [MaketOpeningDraft] = []
    /// Окно и дверь поставили мы: просим проверить место.
    @State private var sampleOpenings = false
    @State private var editing: MaketOpeningDraft?
    /// «Назад» при введённых данных — сначала спросить.
    @State private var confirmCancel = false
    @State private var saved = false
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Высота потолка, которую вписывали в прошлый раз.
    private static var usualCeiling: Double {
        let last = UserDefaults.standard.string(forKey: "manualRoom.height").flatMap { CalculationEngine.parse($0) } ?? 2.7
        return (1.8...8).contains(last) ? last : 2.7
    }

    private var hasInput: Bool { texts.contains { !$0.isEmpty } || !ceiling.isEmpty || !openings.isEmpty || !name.isEmpty }

    /// Значение для чертежа: своё, а пока его нет — из примера.
    private var values: [Double] {
        let typed: [Double?] = shape.parameters.map { parameter in
            let text = parameter.id < texts.count ? texts[parameter.id] : ""
            return text.isEmpty ? nil : (MaketMeasureText.parse(text) ?? 0)
        }
        return shape.filled(typed)
    }
    private var polygon: [PlanPoint]? { shape.polygon(values) }
    private var allTyped: Bool { shape.parameters.allSatisfy { $0.id < texts.count && !texts[$0.id].isEmpty } }
    /// Последний «параметр» шага размеров — высота потолка.
    private var parameterCount: Int { shape.parameters.count + 1 }
    private var height: Double { ceiling.isEmpty ? Self.usualCeiling : (MaketMeasureText.parse(ceiling) ?? 0) }

    private var roomName: String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return MeasuredRoomNames.unique(clean.isEmpty ? "Комната".tr : clean, among: store.floorPlans.map(\.name))
    }

    private var plan: FloorPlan? {
        MaketPlanBuilder.build(name: roomName, shape: shape, values: values, ceiling: height, openings: openings)
    }

    var body: some View {
        VStack(spacing: 12) {
            MaketTopBar(title: "По размерам".tr, subtitle: stepTitle, trailingSymbol: "xmark", trailingCaption: "Закрыть",
                        trailingAction: { cancel() }, back: { back() }) { EmptyView() }
            MaketStageProgress(count: Step.allCases.count, current: step.rawValue)
            if step == .shape { shapeStep } else { drawing; bottom }
        }
        .padding(.horizontal, 16).padding(.bottom, 8)
        .screenBackground()
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("По размерам")
        .holdsScreen(hasInput && !saved)
        .sheet(item: $editing) { draft in
            MaketOpeningEditor(draft: draft, sides: polygon.map(MaketPlanFit.sides) ?? [], ceiling: height,
                               isNew: !openings.contains { $0.id == draft.id },
                               save: { updated in
                                   sampleOpenings = false
                                   if let index = openings.firstIndex(where: { $0.id == updated.id }) { openings[index] = updated } else { openings.append(updated) }
                               },
                               delete: { id in openings.removeAll { $0.id == id } })
        }
        .confirmationDialog("Выйти без комнаты?", isPresented: $confirmCancel, titleVisibility: .visible) {
            Button("Выйти", role: .destructive) { dismiss() }
            Button("Продолжить ввод", role: .cancel) {}
        } message: {
            Text("Введённые размеры, окна и двери не сохранятся.")
        }
    }

    private var stepTitle: String { String(format: "шаг %lld из 3 · %@".tr, step.rawValue + 1, ["форма", "размеры", "окна и двери"][step.rawValue].tr) }

    // MARK: Чертёж

    private var drawing: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.panel)
            if let polygon {
                MaketPlanDrawing(polygon: polygon, openings: plan?.segments.filter { $0.kind != .wall } ?? [],
                                 highlight: step == .sizes && current < 2 ? current : nil, showsLengths: allTyped,
                                 title: allTyped ? plan.map { Units.area($0.area, digits: 1) } : nil,
                                 subtitle: allTyped ? nil : "для примера".tr, onWall: wallTap)
            } else {
                Label("Так комната не складывается — проверьте размеры", systemImage: "exclamationmark.triangle")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger).padding()
            }
        }
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
        .frame(minHeight: 130, maxHeight: .infinity)
    }

    /// На размерах касание стены выбирает её, на окнах и дверях — ставит окно.
    private func wallTap(_ wall: Int) {
        if step == .openings { addOpening(.window, wall: wall) } else if wall < 2 { current = wall }
    }

    // MARK: Шаг 1

    private var shapeStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader("Что за комната?")
                RoomNamePicker(name: $name, kind: store.objectKind)
                SectionHeader("Какой формы?")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: typeSize > .xLarge ? 1 : 2), spacing: 10) {
                    ForEach(MaketRoomShape.allCases) { item in
                        Button { pick(item) } label: {
                            // Значок над словом: «Прямоугольная» встаёт тем же кеглем, что и остальные.
                            VStack(alignment: .leading, spacing: 8) {
                                Image(systemName: item.symbol).font(.title3.weight(.semibold))
                                Text(item.title.tr).font(.headline).multilineTextAlignment(.leading)
                                    .lineLimit(item.title.tr.wordLines).minimumScaleFactor(0.8)
                            }
                            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                            .padding(.horizontal, 14).padding(.vertical, 12)
                            .maketChoice(item == shape, limit: 14)
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.97))
                        .accessibilityAddTraits(item == shape ? .isSelected : [])
                    }
                }
                MaketActionGroup {
                    MaketActionRow(symbol: "scribble.variable", title: "Другая форма или вся квартира", detail: "нарисуйте пальцем или стена за стеной") {
                        // «Назад» с рисунка — сюда же: введённое название не пропадёт.
                        openPlace(.drawRoom)
                    }
                }
            }
            .padding(.vertical, 4)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom, spacing: 8) {
            PrimaryButton(title: "Дальше: размеры", icon: "arrow.right") { current = 0; step = .sizes }
        }
    }

    // MARK: Шаги 2 и 3

    @ViewBuilder private var bottom: some View {
        if step == .sizes { sizesStep } else { openingsStep }
    }

    private var isCeiling: Bool { current >= shape.parameters.count }
    private var typed: String { isCeiling ? ceiling : (current < texts.count ? texts[current] : "") }
    private var example: String { MaketMeasureText.meters(isCeiling ? Self.usualCeiling : values[current]) }
    /// Потолок можно не мерить: останется обычный, с пометкой «примерно». Стены — только свои.
    private var canNext: Bool { isCeiling ? (1.8...8).contains(height) : (!typed.isEmpty && (MaketMeasureText.parse(typed) ?? 0) > 0) }

    private var sizesStep: some View {
        let binding = Binding<String>(get: { typed }, set: { value in if isCeiling { ceiling = value } else { texts[current] = value } })
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text((isCeiling ? "Потолок" : shape.parameters[current].title).tr).font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text((isCeiling ? "от пола до потолка" : shape.parameters[current].hint).tr).font(.subheadline).foregroundStyle(Theme.muted)
                }
                Spacer()
                // Число примера — серым: его ещё никто не мерил.
                Text(typed.isEmpty ? example : typed).maketFont(34, .semibold, relativeTo: .largeTitle).monospacedDigit()
                    .foregroundStyle(typed.isEmpty ? Theme.faint : Theme.ink)
                Text(verbatim: MaketMeasureText.unit).font(.headline).foregroundStyle(Theme.muted)
            }
            .accessibilityElement(children: .combine)
            MaketKeypad(text: binding, feet: Units.imperial).id(current)
            if let problem { Label(problem.tr, systemImage: "exclamationmark.triangle").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger) }
            HStack(spacing: 10) {
                MaketButton(title: "Назад", primary: false) { back() }
                PrimaryButton(title: nextTitle, icon: "arrow.right") { next() }
                    .disabled(!canNext || problem != nil)
            }
            if !canNext, problem == nil { MaketDisabledReason("Измерьте стену и введите её длину — серое число только для примера") }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private var problem: String? {
        if isCeiling, !(1.8...8).contains(height) { return "Высота потолка — от 1,8 до 8 м" }
        if polygon == nil { return "Так стены не сходятся — проверьте размер" }
        return nil
    }

    private var nextTitle: String {
        let next = current + 1
        if next >= parameterCount { return "Дальше: окна и двери".tr }
        if next >= shape.parameters.count { return "Дальше: потолок".tr }
        return String(format: "Дальше: %@".tr, Self.lowerFirst(shape.parameters[next].title.tr))
    }

    /// «Стена В» → «стена В»: буква стены остаётся заглавной.
    private static func lowerFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.lowercased() + text.dropFirst()
    }

    private var openingsStep: some View {
        let sides = polygon.map(MaketPlanFit.sides) ?? []
        return VStack(alignment: .leading, spacing: 10) {
            Text(sampleOpenings ? "Поставили окно и дверь для примера — проверьте место и размер" : "Коснитесь стены — добавим окно")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(openings) { draft in
                        Button { editing = draft } label: { MaketOpeningRow(draft: draft) }
                            .buttonStyle(PremiumPressStyle())
                    }
                    if openings.isEmpty {
                        Text("Добавьте хотя бы дверь: без неё не посчитать плинтус и не построить прогулку.")
                            .font(.subheadline).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxHeight: 150)
            OpeningAddRow { kind in addOpening(kind, wall: kind == .window ? 0 : max(0, sides.count - 1), sides: sides) }
            HStack(spacing: 10) {
                MaketButton(title: "Назад", primary: false) { back() }
                PrimaryButton(title: "Сохранить комнату", icon: "checkmark") { create() }.disabled(plan == nil)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    // MARK: Действия

    private func pick(_ item: MaketRoomShape) {
        Haptics.selection()
        let old = texts
        shape = item
        texts = item.parameters.map { $0.id < 2 && $0.id < old.count ? old[$0.id] : "" }
        openings = []
        sampleOpenings = false
    }

    private func next() {
        guard current + 1 >= parameterCount else { current += 1; return }
        guard plan != nil else { Haptics.warning(); return }
        if openings.isEmpty, let polygon {
            let sides = MaketPlanFit.sides(polygon)
            openings = [MaketOpeningDraft.window(wall: 0, length: sides[0].a.distance(to: sides[0].b)),
                        MaketOpeningDraft.door(wall: sides.count - 1, length: sides[sides.count - 1].a.distance(to: sides[sides.count - 1].b))]
            sampleOpenings = true
        }
        step = .openings
    }

    private func cancel() {
        if hasInput { confirmCancel = true } else { dismiss() }
    }

    private func back() {
        switch step {
        case .shape: cancel()
        case .sizes: if current > 0 { current -= 1 } else { step = .shape }
        case .openings: step = .sizes; current = parameterCount - 1
        }
    }

    private func addOpening(_ kind: PlanSegment.Kind, wall: Int, sides: [(a: PlanPoint, b: PlanPoint)]? = nil) {
        let list = sides ?? polygon.map(MaketPlanFit.sides) ?? []
        guard list.indices.contains(wall) else { return }
        let length = list[wall].a.distance(to: list[wall].b)
        var draft = kind == .window ? MaketOpeningDraft.window(wall: wall, length: length) : MaketOpeningDraft.door(wall: wall, length: length)
        draft.kind = kind
        editing = draft
    }

    private func create() {
        guard !saved else { return }
        guard let plan else { Haptics.warning(); return }
        saved = true
        store.floorPlans.append(plan.measured(.manual, ceilingGuessed: ceiling.isEmpty))
        if !ceiling.isEmpty { UserDefaults.standard.set(CalculationEngine.inputText((height * 1000).rounded() / 1000), forKey: "manualRoom.height") }
        store.track("manual_room_created")
        Haptics.success()
        dismiss()
        // Дальше — страница новой комнаты: каркас откроет её сам.
        Task { @MainActor in try? await Task.sleep(for: .milliseconds(350)); store.planToOpen = plan.id }
    }
}

/// Полоска шагов: сколько прошли и сколько осталось.
struct MaketStageProgress: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<count, id: \.self) { index in MaketPlate().fill(index <= current ? Theme.fill : Theme.track).frame(height: 6) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(String(format: "Шаг %lld из %lld".tr, current + 1, count)))
    }
}

/// Название комнаты: поле и частые чипами. Чипы переносятся по строкам — все на виду, без прокрутки вбок.
struct RoomNamePicker: View {
    @Binding var name: String
    let kind: ProjectKind

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Название, например «Спальня»", text: $name)
                .font(.headline).submitLabel(.done)
                .padding(.horizontal, 14).frame(minHeight: 52)
                .fieldSurface(14)
            FlowLayout(spacing: 8) {
                ForEach(MeasuredRoomNames.common(kind), id: \.self) { key in
                    let on = MeasuredRoomNames.matches(name, key.tr)
                    Button { Haptics.selection(); name = key.tr } label: {
                        Text(key.tr).font(.subheadline.weight(.semibold)).padding(.horizontal, 14).frame(minHeight: 44).maketChoice(on)
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.96))
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }
}

/// «Окно», «Дверь», «Проём» — добавить на план.
struct OpeningAddRow: View {
    let add: (PlanSegment.Kind) -> Void

    var body: some View {
        HStack(spacing: 8) {
            button("Окно", .window)
            button("Дверь", .door)
            button("Проём", .opening)
        }
    }

    private func button(_ title: String, _ kind: PlanSegment.Kind) -> some View {
        Button { Haptics.tap(); add(kind) } label: {
            Label(title.tr, systemImage: "plus").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 48)
                .quietPlate(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .accessibilityLabel(Text(String(format: "Добавить: %@".tr, title.tr)))
    }
}

struct MaketOpeningRow: View {
    let draft: MaketOpeningDraft

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: draft.kind == .window ? "square.split.2x1" : "door.left.hand.open")
                .font(.subheadline).foregroundStyle(Theme.ink)
                .frame(width: 32, height: 32)
                .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: draft.title.tr + " · " + MaketMeasureText.size(draft.width, draft.height))
                    .font(.body.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                Text(verbatim: MaketWalls.title(draft.wall) + " · " + String(format: "от угла %@".tr, Units.length(draft.offset)))
                    .font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
        }
        .padding(10)
        .glassPanel(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .contentShape(Rectangle())
    }
}

/// Окно, дверь или проём: на какой стене, от угла, ширина, высота, подоконник. Сверху — эта стена: жёлтая точка — угол, от
/// которого мерить.
struct MaketOpeningEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: MaketOpeningDraft
    let sides: [(a: PlanPoint, b: PlanPoint)]
    let ceiling: Double
    var isNew = false
    let save: (MaketOpeningDraft) -> Void
    let delete: (UUID) -> Void

    @State private var offset = ""
    @State private var width = ""
    @State private var height = ""
    @State private var sill = ""

    private func length(_ index: Int) -> Double { sides.indices.contains(index) ? sides[index].a.distance(to: sides[index].b) : 0 }
    private var typed: MaketOpeningDraft {
        var out = draft
        out.offset = read(offset, draft.offset)
        out.width = read(width, draft.width)
        out.height = read(height, draft.height)
        out.sill = draft.kind == .window ? read(sill, draft.sill) : 0
        return out
    }
    /// Не тронули — размер прежний: округление в поле его не сдвигает.
    private func read(_ text: String, _ old: Double) -> Double { text == MaketMeasureText.meters(old) ? old : MaketMeasureText.parse(text) ?? old }
    /// Почему так не встанет; русский ключ.
    private var problem: String? {
        let next = typed
        if next.width < 0.3 || next.height < 0.3 { return "Ширина и высота — от 0,3 м" }
        if next.offset + next.width > length(next.wall) + 0.005 { return "Не помещается: стена короче" }
        if next.sill + next.height > ceiling + 0.005 { return "Не помещается: выше потолка" }
        return nil
    }

    var body: some View {
        NavigationStack {
            MaketForm {
                Section {
                    OpeningWallSketch(length: length(draft.wall), ceiling: ceiling, opening: typed, fits: problem == nil, mirrored: PlanMath.signedArea2(sides.map(\.a)) < 0)
                        .frame(height: 150)
                        .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                } footer: {
                    if let problem {
                        Label(problem.tr, systemImage: "exclamationmark.triangle").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger)
                    } else {
                        Text("Отступ меряйте от угла с жёлтой точкой.")
                    }
                }
                Section {
                    Picker("Что это", selection: $draft.kind) {
                        Text("Окно").tag(PlanSegment.Kind.window)
                        Text("Дверь").tag(PlanSegment.Kind.door)
                        Text("Проём").tag(PlanSegment.Kind.opening)
                    }
                    .pickerStyle(.segmented)
                    Picker("Стена", selection: $draft.wall) {
                        ForEach(sides.indices, id: \.self) { index in Text(MaketWalls.title(index, length: length(index))).tag(index) }
                    }
                    .frame(minHeight: 44)
                }
                Section {
                    field("От угла", $offset)
                    field("Ширина", $width)
                    field("Высота", $height)
                    if draft.kind == .window { field("Подоконник от пола", $sill) }
                }
                if draft.kind == .window || draft.kind == .door { typeSection }
                if !isNew {
                    Section {
                        Button(role: .destructive) { delete(draft.id); dismiss() } label: { Label("Удалить", systemImage: "trash").frame(minHeight: 44) }
                    }
                }
            }
            .pageTitle(Text(draft.title.tr))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отменить") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Готово") { save(typed); dismiss() }.fontWeight(.bold).disabled(problem != nil)
                }
            }
        }
        .presentationDetents([.large])
        .onAppear {
            offset = MaketMeasureText.meters(draft.offset)
            width = MaketMeasureText.meters(draft.width)
            height = MaketMeasureText.meters(draft.height)
            sill = MaketMeasureText.meters(draft.sill)
        }
    }

    /// Вид окна или двери с ценой — тот же выбор, что в «Окнах и дверях».
    private var typeSection: some View {
        let label = draft.kind == .window ? draft.window.map { OpeningLabels.window($0, localized: true) } : draft.door.map { OpeningLabels.door($0, localized: true) }
        let now = typed
        return Section {
            NavigationLink {
                OpeningTypeEditor(kind: now.kind, width: now.width, height: now.height, sill: now.sill, window: $draft.window, door: $draft.door)
            } label: {
                HStack {
                    Text("Тип и цена")
                    Spacer(minLength: 8)
                    Text(label ?? "Тип не выбран".tr).foregroundStyle(label == nil ? Theme.muted : Theme.accent)
                        .lineLimit(2).multilineTextAlignment(.trailing)
                }
                .frame(minHeight: 44)
            }
        }
    }

    private func field(_ title: String, _ text: Binding<String>) -> some View {
        HStack {
            Text(verbatim: Units.lengthUnitTitle(title))
            Spacer()
            TextField("0", text: text).keyboardType(MaketMeasureText.keyboard).multilineTextAlignment(.trailing).frame(maxWidth: 110)
                .font(.body.monospacedDigit())
        }
        .frame(minHeight: 44)
    }
}

/// Стена развёрткой: проём на своём месте, жёлтая точка — угол, от которого меряют отступ.
struct OpeningWallSketch: View {
    let length: Double
    let ceiling: Double
    let opening: MaketOpeningDraft
    var fits = true
    /// Угол, от которого меряют, — справа, если смотреть из комнаты (контур обходили против часовой стрелки).
    var mirrored = false

    var body: some View {
        Canvas { context, size in
            guard length > 0.1, ceiling > 0.1 else { return }
            let k = min((size.width - 28) / length, (size.height - 30) / ceiling)
            let w = length * k, h = ceiling * k
            let origin = CGPoint(x: (size.width - w) / 2, y: (size.height - 22 - h) / 2 + h)
            let wall = CGRect(x: origin.x, y: origin.y - h, width: w, height: h)
            context.fill(Path(wall), with: .color(Theme.gypsum))
            context.stroke(Path(wall), with: .color(Theme.ink), lineWidth: 2.5)
            let hole = CGRect(x: origin.x + opening.offset * k, y: origin.y - (opening.sill + opening.height) * k, width: opening.width * k, height: opening.height * k)
            context.fill(Path(hole), with: .color(Theme.panel))
            context.stroke(Path(hole), with: .color(fits ? Theme.ink : Theme.danger), lineWidth: 2)
            // Отступ — линией от точки до проёма.
            var line = Path()
            line.move(to: CGPoint(x: origin.x, y: origin.y + 10))
            line.addLine(to: CGPoint(x: hole.minX, y: origin.y + 10))
            context.stroke(line, with: .color(Theme.pick), lineWidth: 2)
            let dot = CGRect(x: origin.x - 6, y: origin.y + 4, width: 12, height: 12)
            context.fill(Path(ellipseIn: dot), with: .color(Theme.fill))
            context.stroke(Path(ellipseIn: dot), with: .color(Theme.ink), lineWidth: 1.5)
        }
        .scaleEffect(x: mirrored ? -1 : 1, y: 1)
        .accessibilityElement()
        .accessibilityLabel(Text(String(format: "%@: от угла %@, ширина %@, высота %@".tr, opening.title.tr, Units.length(opening.offset),
                                        Units.length(opening.width), Units.length(opening.height))))
    }
}
