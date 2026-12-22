import SwiftUI

// MARK: - «Макет · Обмер»: три способа обмера (скан бесплатно, по размерам, план по фото — ИИ), точность словами,
// буквы стен, окна и двери на своих стенах, правка стены на плане.

/// Чертёж комнаты «Макета»: толстые стены, окна и двери с подписями, буквы стен снаружи, выбранная стена — зелёная.
struct MaketPlanDrawing: View {
    let polygon: [PlanPoint]
    var openings: [PlanSegment] = []
    var highlight: Int? = nil
    var title: String? = nil
    var subtitle: String? = nil
    var onWall: ((Int) -> Void)? = nil

    var body: some View {
        GeometryReader { geo in
            let fit = MaketPlanFit(polygon: polygon, size: geo.size, margin: 34)
            ZStack {
                Canvas { context, _ in draw(context, fit: fit) }
                ForEach(polygon.indices, id: \.self) { index in
                    let point = fit.letterPoint(index)
                    let on = index == highlight
                    Text(MaketWalls.letter(index))
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(on ? Theme.onAccent : Theme.ink)
                        .frame(width: 24, height: 24)
                        .background(on ? Theme.fill : Theme.panel, in: MaketPlate())
                        .overlay(MaketPlate().strokeBorder(Theme.hairline, lineWidth: 0.75))
                        .position(point)
                        .onTapGesture { onWall?(index) }
                }
                if title != nil || subtitle != nil {
                    VStack(spacing: 2) {
                        if let title { Text(title).font(.title2.weight(.heavy)).monospacedDigit().foregroundStyle(Theme.ink) }
                        if let subtitle { Text(subtitle).font(.footnote).foregroundStyle(Theme.muted) }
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
            let color: Color = index == highlight ? Theme.accent : Theme.ink
            context.stroke(wall, with: .color(color), style: StrokeStyle(lineWidth: 7, lineCap: .square))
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
            let mid = CGPoint(x: (a.x + b.x) / 2 + inward.x * 16, y: (a.y + b.y) / 2 + inward.y * 16)
            context.draw(Text(label).font(.caption2.weight(.medium)).foregroundColor(Theme.muted), at: mid)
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
        return CGPoint(x: mid.x + CGFloat(n.x) * 20, y: mid.y + CGFloat(n.y) * 20)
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
    /// «3,62» без единиц.
    static func meters(_ value: Double) -> String { CalculationEngine.format((value * 100).rounded() / 100) }
}

// MARK: Цифровая клавиатура «Макета»

@MainActor struct MaketKeypad: View {
    @Binding var text: String

    /// Число ещё не трогали: первая цифра заменяет его целиком (иначе «4» и «5» давали 45 м).
    @State private var untouched = true

    private let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", ",", "0", "⌫"]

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
                    .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
                .accessibilityLabel(Text(key == "⌫" ? "Стереть" : key))
            }
        }
    }

    private func press(_ key: String) {
        Haptics.tap()
        switch key {
        case "⌫": if !text.isEmpty { text.removeLast() }
        case ",": if !text.contains(where: { $0 == "," || $0 == "." }) { text += text.isEmpty ? "0," : "," }
        default:
            if untouched { text = key; break }
            if let comma = text.firstIndex(where: { $0 == "," || $0 == "." }), text.distance(from: comma, to: text.endIndex) > 2 { return }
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
    var unit = "м"
    let apply: (Double) -> Bool
    @State private var text = ""
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline.weight(.bold)).foregroundStyle(Theme.ink)
                    Text(hint.tr).font(.footnote).foregroundStyle(Theme.muted)
                }
                Spacer()
                Text(text.isEmpty ? "0" : text).maketFont(34, .heavy, relativeTo: .largeTitle).monospacedDigit().foregroundStyle(Theme.ink)
                Text(unit.tr).font(.headline).foregroundStyle(Theme.muted)
            }
            if failed {
                Label("Так стены не сходятся — проверьте размер", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(Theme.danger)
            }
            MaketKeypad(text: $text)
            HStack(spacing: 10) {
                MaketButton(title: "Сохранить", icon: "checkmark", fill: true) {
                    guard let value = CalculationEngine.parse(text), value > 0, apply(value) else { failed = true; Haptics.warning(); return }
                    Haptics.success()
                    dismiss()
                }
                MaketButton(title: "Отменить", primary: false) { dismiss() }
            }
        }
        .padding(20)
        .background { MeshBackground() }
        .presentationDetents([.height(500)])
        .onAppear { text = MaketMeasureText.meters(initial) }
    }
}

// MARK: Экран «Обмер»

struct MeasureHubView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var manual = false
    @State private var photo = false
    @State private var cameraBlocked = false
    @State private var opened: UUID?
    @State private var export = false

    private var plans: [FloorPlan] { store.floorPlans.sorted { $0.createdAt < $1.createdAt } }

    var body: some View {
        let plans = self.plans
        let area = plans.reduce(0) { $0 + $1.area }
        let ceiling = plans.map(\.ceilingHeight).max() ?? 0
        // Точно измерено (скан, рулетка) и комната, которую стоит перемерить (план по фото, эскиз) — как на макете.
        let precise = plans.filter { MaketMeasureLog.method($0).precise }
        let preciseArea = precise.reduce(0) { $0 + $1.area }
        let next = plans.first { !MaketMeasureLog.method($0).precise }
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                MaketTopBar(title: "Обмер".tr, subtitle: String(format: "%@ · %@".tr, store.projectDisplayName, Units.area(area, digits: 0)),
                            trailingSymbol: "plus", trailingCaption: "Добавить", back: { dismiss() }) {
                    Button { start() } label: { Label("Снять комнату", systemImage: "viewfinder") }
                    Button { manual = true } label: { Label("По размерам", systemImage: "ruler") }
                    Button { photo = true } label: { Label("План по фото", systemImage: "doc.viewfinder") }
                }
                HStack(spacing: 10) {
                    if next != nil {
                        MeasureTile(value: Units.area(preciseArea, digits: 1),
                                    caption: String(format: "из %@ измерено".tr, Units.area(area, digits: 0)),
                                    number: preciseArea, format: { Units.area($0, digits: 1) })
                    } else {
                        MeasureTile(value: Units.area(area, digits: 1), caption: "измерено",
                                    number: area, format: { Units.area($0, digits: 1) })
                    }
                    MeasureTile(value: ceiling > 0 ? Units.length(ceiling, digits: 2) : "—", caption: "потолки")
                    MeasureTile(value: next != nil ? String(format: "%lld из %lld".tr, precise.count, plans.count) : "\(plans.count)",
                                caption: "комнат")
                }
                HStack(alignment: .firstTextBaseline) {
                    Text(next.map { String(format: "%@ — как измерить?".tr, $0.name.tr) } ?? "Новая комната — как измерить?".tr)
                        .font(.title3.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer()
                    if let next {
                        Text(String(format: "%@ по плану".tr, Units.area(next.area, digits: 1)))
                            .font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                }
                HStack(spacing: 10) {
                    MeasureMethodCard(asset: "i3d_scan", symbol: "viewfinder", title: "Скан · 2 мин", detail: "обойдите комнату с камерой",
                                      price: "бесплатно", recommended: RoomScanView.lidarAvailable, paid: false) { start() }
                    MeasureMethodCard(asset: "i3d_tape", symbol: "ruler", title: "По размерам", detail: "введите замеры рулетки",
                                      price: "бесплатно", recommended: false, paid: false) { manual = true }
                    MeasureMethodCard(asset: "i3d_plan_image", symbol: "doc.viewfinder", title: "План по фото", detail: "фото плана БТИ или застройщика",
                                      price: "ИИ · " + MaketPrice.label(MaketPrice.credits(.planPhoto)), recommended: false, paid: true) { photo = true }
                }
                .maketAppear(2)
                if !plans.isEmpty {
                    Text(String(format: "Измерено · %lld".tr, plans.count)).font(.title3.weight(.bold)).foregroundStyle(Theme.ink)
                    VStack(spacing: 0) {
                        ForEach(plans) { plan in
                            Button { opened = plan.id } label: { MeasuredRow(plan: plan) }
                                .buttonStyle(PremiumPressStyle())
                            if plan.id != plans.last?.id { Divider().overlay(Theme.hairline).padding(.leading, 56) }
                        }
                    }
                    .padding(.vertical, 4)
                    .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                    .shadow(color: Theme.cardShadow, radius: 10, x: 0, y: 5)
                }
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 110)
        }
        .scrollIndicators(.hidden)
        .background { MeshBackground() }
        .overlay(alignment: .bottom) {
            HStack(spacing: 10) {
                MaketButton(title: "Измерить", icon: "viewfinder", fill: true) { start() }
                    .maketShine()
                // Пока нечего отправлять — кнопки нет (раньше была серой без объяснения).
                if !plans.isEmpty {
                    MaketButton(title: "Отправить план", icon: "square.and.arrow.up", primary: false) { export = true }
                }
                NikaOrbButton()
            }
            .padding(.horizontal, 16).padding(.bottom, 8)
        }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .navigationDestination(isPresented: $manual) { MaketManualRoomView() }
        .navigationDestination(item: $opened) { id in MeasureResultView(planID: id) }
        .sheet(isPresented: $photo) { MaketPlanPhotoSheet() }
        .sheet(isPresented: $export) { ExportSendSheet(planID: nil) }
        .modifier(MaketScanGate(blocked: $cameraBlocked, manual: { manual = true }, scan: { store.showRoomScan = true }))
    }

    private func start() {
        if MaketCamera.gate { cameraBlocked = true } else { store.showRoomScan = true }
    }
}

struct MeasureTile: View {
    let value: String
    /// Русский ключ.
    let caption: String
    var action: (() -> Void)? = nil
    /// Число набегает (площадь): значение и как его написать.
    var number: Double? = nil
    var format: ((Double) -> String)? = nil

    var body: some View {
        Button { action?() } label: {
            VStack(alignment: .leading, spacing: 2) {
                Group {
                    if let number, let format { MaketCountUp(value: number, format: format) } else { Text(value) }
                }
                .font(.title3.weight(.heavy)).monospacedDigit().foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.7)
                Text(caption.tr).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .glassPanel(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: Theme.cardShadow, radius: 8, x: 0, y: 4)
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .disabled(action == nil)
    }
}

struct MeasureMethodCard: View {
    let asset: String
    let symbol: String
    /// Русский ключ.
    let title: String
    /// Когда выбирать — одна короткая строка (русский ключ); nil — без неё.
    var detail: String? = nil
    /// Уже переведено или русский ключ.
    let price: String
    let recommended: Bool
    let paid: Bool
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            VStack(alignment: .leading, spacing: 6) {
                MaketIcon(asset: asset, symbol: symbol, size: 64)
                    .frame(maxWidth: .infinity)
                Text(title.tr).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.8)
                if let detail {
                    Text(detail.tr).font(.footnote).foregroundStyle(Theme.muted)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Text(price.tr).font(.footnote.weight(paid ? .bold : .regular))
                    .foregroundStyle(paid ? Theme.assistant : Theme.muted).lineLimit(1)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassPanel(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(recommended ? Theme.accent : Theme.hairline, lineWidth: recommended ? 2 : 0.75)
            }
            .overlay(alignment: .top) {
                if recommended {
                    Text("Советуем").font(.footnote.weight(.bold)).foregroundStyle(Theme.onAccent)
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Theme.fill, in: MaketPlate())
                        .offset(y: -9)
                }
            }
            .shadow(color: Theme.cardShadow, radius: 8, x: 0, y: 4)
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
    }
}

struct MeasuredRow: View {
    let plan: FloorPlan

    var body: some View {
        let method = MaketMeasureLog.method(plan)
        HStack(spacing: 12) {
            Image(systemName: method == .scan ? "viewfinder" : (method == .photo ? "doc.viewfinder" : "ruler"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(method.precise ? Theme.accent : Theme.warning)
                .frame(width: 32, height: 32)
                .background((method.precise ? Theme.fill : Theme.warning).opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(plan.name.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                Text(method.title.tr + " · " + plan.createdAt.formatted(.dateTime.day().month(.abbreviated)))
                    .font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 2) {
                Text(Units.area(plan.area, digits: 1)).font(.body.weight(.bold)).monospacedDigit().foregroundStyle(Theme.ink)
                HStack(spacing: 3) {
                    if method.precise { Image(systemName: "checkmark").font(.caption2.weight(.bold)) }
                    Text(method.accuracy.tr).font(.footnote.weight(.semibold))
                }
                .foregroundStyle(method.precise ? Theme.accent : Theme.warning)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}

// MARK: «По размерам»: форма → размеры по стенам → окна и двери

struct MaketManualRoomView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    enum Step: Int, Hashable { case shape, sizes, openings }

    @State private var step: Step = .shape
    @State private var name = "Комната".tr
    @State private var shape: MaketRoomShape = .rect
    @State private var texts: [String] = ["4", "3,5"]
    @State private var current = 0
    @State private var ceiling = UserDefaults.standard.string(forKey: "manualRoom.height") ?? "2,7"
    @State private var openings: [MaketOpeningDraft] = []
    @State private var editing: MaketOpeningDraft?
    @State private var created: UUID?
    /// «Отменить» при введённых данных — сначала спросить.
    @State private var confirmCancel = false

    /// Введено что‑то своё (не стартовые значения) — отмена потеряет это.
    private var hasInput: Bool {
        texts != ["4", "3,5"] || shape != .rect || !openings.isEmpty || name != "Комната".tr
    }

    private func cancel() {
        if hasInput { confirmCancel = true } else { dismiss() }
    }

    private var values: [Double] { texts.map { CalculationEngine.parse($0) ?? 0 } }
    private var polygon: [PlanPoint]? { shape.polygon(values) }
    /// Последний «параметр» шага размеров — высота потолка.
    private var parameterCount: Int { shape.parameters.count + 1 }

    private var plan: FloorPlan? {
        MaketPlanBuilder.build(name: name.trimmingCharacters(in: .whitespaces).isEmpty ? "Комната".tr : name, shape: shape, values: values,
                               ceiling: CalculationEngine.parse(ceiling) ?? 0, openings: openings)
    }

    var body: some View {
        if let created {
            MeasureResultView(planID: created, fresh: true)
        } else {
            editor
                .confirmationDialog("Отменить ввод размеров?", isPresented: $confirmCancel, titleVisibility: .visible) {
                    Button("Отменить и выйти", role: .destructive) { dismiss() }
                    Button("Продолжить ввод", role: .cancel) {}
                } message: {
                    Text("Введённые размеры, окна и двери не сохранятся.")
                }
        }
    }

    private var editor: some View {
        VStack(spacing: 12) {
            MaketTopBar(title: String(format: "%@ · по размерам".tr, name),
                        subtitle: String(format: "шаг %lld из 3 · %@".tr, step.rawValue + 1, stepTitle.tr),
                        trailingSymbol: "xmark", trailingCaption: "Отменить", trailingAction: { cancel() }, back: { back() }) { EmptyView() }
            MaketSegments(selection: $step, items: [(Step.shape, "Форма", nil), (Step.sizes, "Размеры", nil), (Step.openings, "Окна и двери", nil)])
            ZStack {
                RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.panelRaised)
                if let polygon {
                    MaketPlanDrawing(polygon: polygon, openings: plan?.segments.filter { $0.kind != .wall } ?? [],
                                     highlight: step == .sizes && current < 2 ? current : nil,
                                     title: plan.map { Units.area($0.area, digits: 1) },
                                     subtitle: step == .sizes ? currentTitle : nil,
                                     onWall: wallTap)
                        .padding(8)
                } else {
                    Label("Так комната не складывается — проверьте размеры", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(Theme.danger).padding()
                }
            }
            .frame(maxHeight: .infinity)
            // Стены сходятся, а комнаты всё равно нет — дело в потолке: говорим, почему «Дальше» и «Создать» не срабатывают.
            if polygon != nil, plan == nil {
                Label("Высота потолка — от 1,8 до 8 м: поправьте её на шаге «Размеры»", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            bottom
        }
        .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 8)
        .background { MeshBackground() }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .sheet(item: $editing) { draft in
            MaketOpeningEditor(draft: draft, walls: polygon.map { $0.count } ?? 4, ceiling: CalculationEngine.parse(ceiling) ?? 2.7,
                               save: { updated in
                                   if let index = openings.firstIndex(where: { $0.id == updated.id }) { openings[index] = updated } else { openings.append(updated) }
                               },
                               delete: { id in openings.removeAll { $0.id == id } })
        }
    }

    /// На шаге «Окна и двери» касание стены добавляет окно на неё.
    private var wallTap: ((Int) -> Void)? {
        guard step == .openings else { return nil }
        return { (wall: Int) -> Void in addOpening(.window, wall: wall) }
    }

    private var stepTitle: String {
        switch step {
        case .shape: "форма"
        case .sizes: "размеры"
        case .openings: "окна и двери"
        }
    }

    private var currentTitle: String {
        if current >= shape.parameters.count { return "Потолок".tr }
        return shape.parameters[current].title.tr
    }

    @ViewBuilder private var bottom: some View {
        switch step {
        case .shape: shapeStep
        case .sizes: sizesStep
        case .openings: openingsStep
        }
    }

    private var shapeStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("Название, например «Спальня»", text: $name)
                .font(.body.weight(.semibold))
                .padding(12)
                .glassPanel(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.75))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(MaketRoomShape.allCases) { item in
                    Button { pick(item) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: item.symbol).font(.headline)
                            Text(item.title.tr).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(item == shape ? Theme.onSelectedChip : Theme.ink)
                        .padding(12)
                        .background(item == shape ? Theme.selectedChip : Theme.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.75))
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.97))
                }
            }
            HStack(spacing: 10) {
                MaketButton(title: "Дальше: размеры", icon: "arrow.right", fill: true) { current = 0; step = .sizes }
                MaketButton(title: "Отменить", primary: false) { cancel() }
            }
        }
    }

    private var sizesStep: some View {
        let binding = Binding<String>(
            get: { current < texts.count ? texts[current] : ceiling },
            set: { value in if current < texts.count { texts[current] = value } else { ceiling = value } })
        let hint = current < shape.parameters.count ? shape.parameters[current].hint : "от пола до потолка"
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(currentTitle).font(.headline.weight(.bold)).foregroundStyle(Theme.ink)
                    Text(hint.tr).font(.footnote).foregroundStyle(Theme.muted)
                }
                Spacer()
                Text(binding.wrappedValue.isEmpty ? "0" : binding.wrappedValue)
                    .maketFont(34, .heavy, relativeTo: .largeTitle).monospacedDigit().foregroundStyle(Theme.ink)
                Text("м").font(.headline).foregroundStyle(Theme.muted)
            }
            MaketKeypad(text: binding).id(current)
            HStack(spacing: 10) {
                MaketButton(title: nextTitle, icon: "arrow.right", fill: true) { next() }
                MaketButton(title: "Отменить", primary: false) { cancel() }
            }
        }
    }

    private var nextTitle: String {
        let next = current + 1
        if next >= parameterCount { return "Дальше: окна и двери".tr }
        if next >= shape.parameters.count { return "Дальше: потолок".tr }
        return String(format: "Дальше: %@".tr, Self.lowerFirst(shape.parameters[next].title.tr))
    }

    /// «Стена В» → «стена В» (как на макете: «Дальше: стена В»); буква стены остаётся заглавной.
    private static func lowerFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.lowercased() + text.dropFirst()
    }

    private var openingsStep: some View {
        let sides = polygon.map(MaketPlanFit.sides) ?? []
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Окна и двери").font(.headline.weight(.bold)).foregroundStyle(Theme.ink)
                Spacer()
                Text("нажмите на стену").font(.footnote).foregroundStyle(Theme.muted)
            }
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(openings) { draft in
                        Button { editing = draft } label: { MaketOpeningRow(draft: draft) }
                            .buttonStyle(PremiumPressStyle())
                    }
                    if openings.isEmpty {
                        Text("Без окон и дверей план и 3D будут неточными — добавьте хотя бы дверь.")
                            .font(.footnote).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxHeight: 150)
            HStack(spacing: 8) {
                chip("+ Окно") { addOpening(.window, wall: 0, sides: sides) }
                chip("+ Дверь") { addOpening(.door, wall: max(0, sides.count - 1), sides: sides) }
                chip("+ Проём") { addOpening(.opening, wall: min(1, max(0, sides.count - 1)), sides: sides) }
            }
            HStack(spacing: 10) {
                MaketButton(title: "Создать комнату", icon: "checkmark", fill: true) { create() }
                    .disabled(plan == nil)
                MaketButton(title: "Назад", primary: false) { back() }
            }
        }
    }

    private func chip(_ title: String, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .glassPanel(in: MaketPlate(), chip: true)
                .overlay(MaketPlate().strokeBorder(Theme.hairline, lineWidth: 0.75))
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
    }

    private func pick(_ item: MaketRoomShape) {
        Haptics.selection()
        let old = texts
        shape = item
        texts = item.parameters.map { parameter in
            parameter.id < old.count && parameter.id < 2 ? old[parameter.id] : CalculationEngine.format(parameter.value)
        }
        openings.removeAll { $0.wall >= (item.polygon(texts.map { CalculationEngine.parse($0) ?? 0 })?.count ?? 4) }
    }

    private func next() {
        if current + 1 >= parameterCount {
            guard plan != nil else { Haptics.warning(); return }
            if openings.isEmpty, let polygon {
                let sides = MaketPlanFit.sides(polygon)
                openings = [MaketOpeningDraft.window(wall: 0, length: sides[0].a.distance(to: sides[0].b)),
                            MaketOpeningDraft.door(wall: sides.count - 1, length: sides[sides.count - 1].a.distance(to: sides[sides.count - 1].b))]
            }
            step = .openings
        } else {
            current += 1
        }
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
        guard let plan else { Haptics.warning(); return }
        store.floorPlans.append(plan)
        UserDefaults.standard.set(ceiling, forKey: "manualRoom.height")
        MaketMeasureLog.set(.manual, for: plan.id)
        store.track("manual_room_created")
        Haptics.success()
        created = plan.id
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
                Text(draft.title.tr + " · " + String(format: "%@ × %@ м".tr, MaketMeasureText.meters(draft.width), MaketMeasureText.meters(draft.height)))
                    .font(.body.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                Text(MaketWalls.title(draft.wall).lowercased() + " · " + String(format: "от угла %@ м".tr, MaketMeasureText.meters(draft.offset)))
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

/// Окно, дверь или проём: на какой стене, от угла, ширина, высота, подоконник.
struct MaketOpeningEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: MaketOpeningDraft
    let walls: Int
    let ceiling: Double
    let save: (MaketOpeningDraft) -> Void
    let delete: (UUID) -> Void

    @State private var offset = ""
    @State private var width = ""
    @State private var height = ""
    @State private var sill = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Что это", selection: $draft.kind) {
                        Text("Окно").tag(PlanSegment.Kind.window)
                        Text("Дверь").tag(PlanSegment.Kind.door)
                        Text("Проём").tag(PlanSegment.Kind.opening)
                    }
                    .pickerStyle(.segmented)
                    Picker("Стена", selection: $draft.wall) {
                        ForEach(0..<max(1, walls), id: \.self) { index in Text(MaketWalls.letter(index)).tag(index) }
                    }
                }
                Section {
                    field("От угла, м", $offset)
                    field("Ширина, м", $width)
                    field("Высота, м", $height)
                    if draft.kind == .window { field("Подоконник от пола, м", $sill) }
                } footer: {
                    Text("Измеряйте от угла, с которого начинается стена (буква стены).")
                }
                Section {
                    Button(role: .destructive) { delete(draft.id); dismiss() } label: { Label("Удалить", systemImage: "trash") }
                }
            }
            .maketForm()
            .navigationTitle(Text(draft.title.tr))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отменить") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") {
                        draft.offset = CalculationEngine.parse(offset) ?? draft.offset
                        draft.width = CalculationEngine.parse(width) ?? draft.width
                        draft.height = min(ceiling, CalculationEngine.parse(height) ?? draft.height)
                        draft.sill = draft.kind == .window ? (CalculationEngine.parse(sill) ?? draft.sill) : 0
                        save(draft)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            offset = MaketMeasureText.meters(draft.offset)
            width = MaketMeasureText.meters(draft.width)
            height = MaketMeasureText.meters(draft.height)
            sill = MaketMeasureText.meters(draft.sill)
        }
    }

    private func field(_ title: String, _ text: Binding<String>) -> some View {
        HStack {
            Text(title.tr)
            Spacer()
            TextField("0", text: text).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 90)
                .font(.body.monospacedDigit())
        }
    }
}

// MARK: «Готово»: что получилось, сверка с рулеткой, правка стены, окна и двери

struct MeasureResultView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let planID: UUID
    var fresh = false

    @State private var celebrate = false
    @State private var wall: Int?
    @State private var ceilingSheet = false
    @State private var editing: MaketOpeningDraft?
    @State private var export = false
    @State private var remeasure = false

    private var plan: FloorPlan? { store.floorPlans.first { $0.id == planID } }

    var body: some View {
        Group {
            if let plan { content(plan) } else { MaketEmptyPlot(size: 150) }
        }
        .background { MeshBackground() }
        .overlay { MaketSuccess(isPresented: $celebrate) }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .onAppear {
            // Комната только что снята или введена — галочка и конфетти один раз.
            if let plan, fresh || plan.createdAt.timeIntervalSinceNow > -20 { celebrate = true }
        }
    }

    private func content(_ plan: FloorPlan) -> some View {
        let method = MaketMeasureLog.method(plan)
        let sides = MaketPlanBuilder.sides(plan)
        let drafts = MaketPlanBuilder.drafts(plan)
        let check = sides.indices.max { sides[$0].a.distance(to: sides[$0].b) < sides[$1].a.distance(to: sides[$1].b) } ?? 0
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                MaketTopBar(title: plan.name.tr,
                            subtitle: method.title.tr + " · " + plan.createdAt.formatted(.dateTime.day().month().hour().minute()),
                            trailingSymbol: "square.and.arrow.up", trailingCaption: "Отправить", trailingAction: { export = true },
                            back: { dismiss() }) { EmptyView() }
                HStack(spacing: 10) {
                    MeasureTile(value: Units.area(plan.area, digits: 1), caption: "пол",
                                number: plan.area, format: { Units.area($0, digits: 1) })
                    MeasureTile(value: Units.length(plan.ceilingHeight, digits: 2), caption: "потолок") { ceilingSheet = true }
                    MeasureTile(value: method.tolerance.tr, caption: "точность")
                }
                MaketPlanDrawing(polygon: plan.outline, openings: plan.segments.filter { $0.kind != .wall }, highlight: wall,
                                 title: Units.area(plan.area, digits: 1),
                                 subtitle: sizeLine(plan), onWall: { wall = $0 })
                    .frame(height: 300)
                    .glassPanel(in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                    .shadow(color: Theme.cardShadow, radius: 10, x: 0, y: 5)
                if !sides.isEmpty {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Сверить с рулеткой").font(.subheadline.weight(.bold)).foregroundStyle(Theme.accent)
                            Text(String(format: "измерьте %@ — подгоним план".tr, MaketWalls.title(check).lowercased()))
                                .font(.footnote).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        Button { wall = check } label: {
                            Text("Сверить").font(.subheadline.weight(.bold)).foregroundStyle(Theme.accent)
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .glassPanel(in: MaketPlate(), chip: true)
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.96))
                    }
                    .padding(14)
                    .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                HStack {
                    Text("Окна и двери").font(.title3.weight(.bold)).foregroundStyle(Theme.ink)
                    Spacer()
                    Text("нажмите, чтобы поправить").font(.footnote).foregroundStyle(Theme.muted)
                }
                VStack(spacing: 8) {
                    ForEach(drafts) { draft in
                        Button { editing = draft } label: { MaketOpeningRow(draft: draft) }
                            .buttonStyle(PremiumPressStyle())
                    }
                    HStack(spacing: 8) {
                        addChip("+ Окно", kind: .window, sides: sides)
                        addChip("+ Дверь", kind: .door, sides: sides)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 110)
        }
        .scrollIndicators(.hidden)
        .overlay(alignment: .bottom) {
            HStack(spacing: 10) {
                MaketButton(title: "Сохранить", icon: "checkmark", fill: true) { Haptics.success(); dismiss() }
                MaketButton(title: "Переснять", primary: false) { remeasure = true }
                NikaOrbButton()
            }
            .padding(.horizontal, 16).padding(.bottom, 8)
        }
        .sheet(item: Binding(get: { wall.map(WallChoice.init) }, set: { wall = $0?.id })) { choice in
            let side = sides.indices.contains(choice.id) ? sides[choice.id] : (a: PlanPoint(x: 0, y: 0), b: PlanPoint(x: 0, y: 0))
            MaketNumberSheet(title: MaketWalls.title(choice.id),
                             hint: String(format: "от угла %@ до угла %@".tr, MaketWalls.letter(choice.id), MaketWalls.letter((choice.id + 1) % max(1, sides.count))),
                             initial: side.a.distance(to: side.b)) { value in
                guard let current = self.plan, let updated = MaketWallEdit.setLength(current, wall: choice.id, to: value) else { return false }
                store.savePlan(updated)
                return true
            }
        }
        .sheet(isPresented: $ceilingSheet) {
            MaketNumberSheet(title: "Потолок".tr, hint: "от пола до потолка", initial: plan.ceilingHeight) { value in
                guard let current = self.plan, let updated = MaketWallEdit.setCeiling(current, to: value) else { return false }
                store.savePlan(updated)
                return true
            }
        }
        .sheet(item: $editing) { draft in
            MaketOpeningEditor(draft: draft, walls: max(1, sides.count), ceiling: plan.ceilingHeight,
                               save: { updated in apply { list in
                                   if let index = list.firstIndex(where: { $0.id == updated.id }) { list[index] = updated } else { list.append(updated) }
                               } },
                               delete: { id in apply { list in list.removeAll { $0.id == id } } })
        }
        .sheet(isPresented: $export) { ExportSendSheet(planID: planID) }
        .navigationDestination(isPresented: $remeasure) { MaketManualRoomView() }
    }

    private struct WallChoice: Identifiable { let id: Int }

    private func addChip(_ title: String, kind: PlanSegment.Kind, sides: [(a: PlanPoint, b: PlanPoint)]) -> some View {
        Button {
            guard !sides.isEmpty else { return }
            let wall = kind == .window ? 0 : sides.count - 1
            let length = sides[wall].a.distance(to: sides[wall].b)
            editing = kind == .window ? .window(wall: wall, length: length) : .door(wall: wall, length: length)
        } label: {
            Text(title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .glassPanel(in: MaketPlate(), chip: true)
                .overlay(MaketPlate().strokeBorder(Theme.hairline, lineWidth: 0.75))
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
    }

    private func apply(_ change: (inout [MaketOpeningDraft]) -> Void) {
        guard let plan else { return }
        var list = MaketPlanBuilder.drafts(plan)
        change(&list)
        store.savePlan(MaketPlanBuilder.replacingOpenings(plan, with: list))
        Haptics.success()
    }

    private func sizeLine(_ plan: FloorPlan) -> String {
        String(format: "%@ × %@ м".tr, MaketMeasureText.meters(plan.width), MaketMeasureText.meters(plan.depth))
    }
}

// MARK: «План по фото»: цена до запуска, что прочтёт ИИ, возврат кредитов

struct MaketPlanPhotoSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var drafts = PlanImageDraft.shared
    @State private var reading = false
    @State private var topUp = false
    @State private var before: Set<UUID> = []

    var body: some View {
        let price = MaketPrice.credits(.planPhoto)
        let balance = MaketPrice.balance
        let object = store.activeProjectID ?? AppStore.looseWorkID
        let saved = PlanImageDraft.exists(object) || drafts.reading.contains(object)
        let short = price.flatMap { need in balance.map { $0 < need } } ?? false
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("ИИ прочтёт план").font(.title2.weight(.heavy)).foregroundStyle(Theme.ink)
                Text("фото бумажного плана или скриншот").font(.subheadline).foregroundStyle(Theme.muted)
            }
            HStack(spacing: 14) {
                Text(MaketPrice.label(price)).font(.title.weight(.heavy)).foregroundStyle(Theme.assistant)
                Rectangle().fill(Theme.hairline).frame(width: 1, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    if let balance {
                        let left = balance - (price ?? 0)
                        Text(String(format: "У вас %@ — останется %@".tr, CreditsText.count(balance), "\(max(0, left))"))
                            .font(.subheadline.weight(.semibold)).foregroundStyle(short ? Theme.danger : Theme.ink)
                    }
                    Text("≈ 20–60 секунд").font(.footnote).foregroundStyle(Theme.muted)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            VStack(alignment: .leading, spacing: 10) {
                bullet("checkmark", "Комнаты, стены и их размеры", Theme.accent)
                bullet("checkmark", "Окна и двери на своих местах", Theme.accent)
                bullet("info.circle", "Потом проверьте одну стену рулеткой", Theme.ink)
                bullet("arrow.counterclockwise", "Не получится — кредиты вернутся сами", Theme.muted)
            }
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                if saved {
                    // План уже прочитан и оплачен — открываем его, без новой оплаты.
                    MaketButton(title: "Открыть прочитанный план", icon: "doc.viewfinder", fill: true) {
                        before = Set(store.floorPlans.map(\.id))
                        reading = true
                    }
                } else if short {
                    MaketButton(title: "Пополнить", icon: "plus.circle", fill: true) { topUp = true }
                } else {
                    MaketButton(title: String(format: "Прочитать · %@".tr, MaketPrice.label(price)), icon: "doc.viewfinder", fill: true) {
                        before = Set(store.floorPlans.map(\.id))
                        reading = true
                    }
                }
                MaketButton(title: "Отменить", primary: false) { dismiss() }
            }
        }
        .padding(20)
        .background { MeshBackground() }
        .presentationDetents([.height(470), .large])
        .fullScreenCover(isPresented: $reading, onDismiss: markNew) {
            NavigationStack {
                PlanFromImageView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { reading = false } }
                    }
            }
            .environmentObject(store)
        }
        .sheet(isPresented: $topUp) { NavigationStack { BillingView() } }
    }

    private func bullet(_ symbol: String, _ text: String, _ color: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.subheadline.weight(.bold)).foregroundStyle(color).frame(width: 20)
            Text(text.tr).font(.subheadline).foregroundStyle(color == Theme.muted ? Theme.muted : Theme.ink)
        }
    }

    /// Новые комнаты после «Прочитать» — из плана по фото: точность «±5 см · проверьте рулеткой».
    private func markNew() {
        for plan in store.floorPlans where !before.contains(plan.id) { MaketMeasureLog.set(.photo, for: plan.id) }
        if store.floorPlans.contains(where: { !before.contains($0.id) }) { dismiss() }
    }
}
