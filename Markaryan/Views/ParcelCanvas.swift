import SwiftUI

// MARK: - «Участок»: чертёж на экране
//
// Линии и надписи считает Core/ParcelDrawing.swift, здесь — цвета и пальцы: постройку двигают, за ручку вертят, у стороны
// меняют «сосед — улица — проезд». Тот же чертёж без пальцев рисуют «Стороны», «Выписка» и лист для отправки.

/// Цвета чертежа: на экране — тема, на листе — всегда день.
struct ParcelInk {
    var ground: Color, border: Color, street: Color, plate: Color
    var text: Color, quiet: Color, danger: Color
    var building: Color, buildingBad: Color, selected: Color, onSelected: Color

    static var screen: ParcelInk {
        ParcelInk(ground: Theme.panelRaised, border: Theme.ink, street: Theme.fill, plate: Theme.panel, text: Theme.ink, quiet: Theme.muted, danger: Theme.danger,
                  building: Theme.track, buildingBad: Theme.dangerTint, selected: Theme.fill, onSelected: Theme.onAccent)
    }
    static var paper: ParcelInk {
        ParcelInk(ground: Theme.rgb(0xF3F3F0), border: Theme.paperInk, street: Theme.rgb(0xFFC400), plate: Theme.paper, text: Theme.paperInk, quiet: Theme.paperMuted,
                  danger: Theme.Day.danger, building: Theme.rgb(0xDCDBD6), buildingBad: Theme.rgb(0xF6D9D7), selected: Theme.rgb(0xFFC400), onSelected: Theme.paperInk)
    }
}

/// Чертёж без пальцев.
struct ParcelPicture: View {
    let plan: ParcelPlan
    var options = ParcelDrawing.Options()
    var margin = 40.0
    var ink = ParcelInk.screen
    var words = ParcelWords.app
    /// На экране подпись, которой не хватило места, не рисуем; на бумаге — все.
    var spares = true

    var body: some View {
        Canvas { context, size in
            guard plan.corners.count >= 2, size.width > 20, size.height > 20 else { return }
            let frame = ParcelFrame(plan.polygon, width: size.width, height: size.height, margin: margin)
            var options = options
            options.spares = spares
            let items = ParcelDrawing.items(plan, frame, words, options)
            // Расстояния и подпись выбранной постройки важнее остальных имён: места заняты ими.
            var taken = spares ? items.compactMap { item in isMinor(item) ? nil : box(item, context) } : []
            for item in items {
                if spares, isMinor(item), let place = box(item, context) {
                    guard !taken.contains(where: { $0.intersects(place) }) else { continue }
                    taken.append(place)
                }
                draw(item, context)
            }
        }
        .accessibilityHidden(true)
    }

    /// Имя обычной постройки: её узнают и по форме.
    private func isMinor(_ item: ParcelDrawing.Item) -> Bool {
        if case .text(_, _, _, .building(bad: false, onFill: false)) = item { return true }
        return false
    }

    private func box(_ item: ParcelDrawing.Item, _ context: GraphicsContext) -> CGRect? {
        guard case .text(let text, let at, _, _) = item else { return nil }
        let size = context.resolve(Text(verbatim: text).font(.system(size: options.line * 0.9, weight: .heavy))).measure(in: CGSize(width: 400, height: 100))
        return CGRect(x: at.x - size.width / 2, y: at.y - size.height / 2, width: size.width, height: size.height)
    }

    private func draw(_ item: ParcelDrawing.Item, _ context: GraphicsContext) {
        switch item {
        case .polygon(let points, let style):
            var path = Path()
            path.addLines(points)
            path.closeSubpath()
            context.fill(path, with: .color(fill(style)))
            if case .building(_, let bad, let selected) = style {
                context.stroke(path, with: .color(bad ? ink.danger : ink.border), lineWidth: selected ? 2.4 : 1.6)
            }
        case .line(let a, let b, let style):
            var path = Path()
            path.move(to: a)
            path.addLine(to: b)
            line(path, style, context)
        case .text(let text, let at, let angle, let style):
            write(text, at, angle, style, context)
        }
    }

    private func fill(_ style: ParcelDrawing.Style) -> Color {
        guard case .building(_, let bad, let selected) = style else { return ink.ground }
        return bad ? ink.buildingBad : selected ? ink.selected : ink.building
    }

    private func line(_ path: Path, _ style: ParcelDrawing.Style, _ context: GraphicsContext) {
        switch style {
        case .border(let kind):
            // Улица — жёлтая кромка под чёрной линией: видно и без слова.
            if kind != .neighbor { context.stroke(path, with: .color(ink.street), style: StrokeStyle(lineWidth: 9, lineCap: .round)) }
            context.stroke(path, with: .color(ink.border), style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round, dash: plan.rough ? [7, 6] : []))
        case .gap(let bad), .tick(let bad):
            context.stroke(path, with: .color(bad ? ink.danger : ink.quiet), lineWidth: bad ? 1.8 : 1.3)
        default: break
        }
    }

    private func write(_ text: String, _ at: CGPoint, _ angle: Double, _ style: ParcelDrawing.TextStyle, _ context: GraphicsContext) {
        let size = options.line * 0.9
        var color = ink.text, weight = Font.Weight.bold, plate = false, points = size
        switch style {
        case .side: weight = .heavy
        case .corner: color = ink.quiet; points = size * 0.9
        case .street: color = ink.quiet
        case .building(let bad, let onFill): color = bad ? ink.danger : onFill ? ink.onSelected : ink.text; weight = .heavy
        case .gap(let bad): color = bad ? ink.danger : ink.text; weight = .heavy; plate = true
        }
        let label = context.resolve(Text(verbatim: text).font(.system(size: points, weight: weight)).foregroundStyle(color))
        var turned = context
        turned.translateBy(x: at.x, y: at.y)
        turned.rotate(by: .degrees(angle))
        if plate {
            let box = label.measure(in: CGSize(width: 400, height: 100))
            let back = CGRect(x: -box.width / 2 - 4, y: -box.height / 2 - 1, width: box.width + 8, height: box.height + 2)
            turned.fill(Path(roundedRect: back, cornerRadius: 5), with: .color(ink.plate.opacity(0.94)))
        }
        turned.draw(label, at: .zero, anchor: .center)
    }
}

// MARK: - Чертёж под пальцами

struct ParcelCanvas: View {
    let plan: ParcelPlan
    @Binding var selected: UUID?
    /// Постройку подвинули или повернули: отпустили палец.
    let commit: (ParcelBuilding) -> Void
    let setSide: (Int, ParcelSideKind) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Постройка под пальцем и где она была, когда её взяли.
    @State private var moving: ParcelBuilding?
    @State private var grabbed: ParcelBuilding?
    @State private var wasBad = false

    private let words = ParcelWords.app
    private static let space = "parcel.canvas"

    private var live: ParcelPlan {
        guard let moving, let index = plan.buildings.firstIndex(where: { $0.id == moving.id }) else { return plan }
        var plan = plan
        plan.buildings[index] = moving
        return plan
    }

    var body: some View {
        GeometryReader { geo in
            let shown = live
            let frame = ParcelFrame(shown.polygon, width: geo.size.width, height: geo.size.height, margin: 46)
            let turned = shown.buildings.first { $0.id == selected }, knob = turned.map { rotorSpot($0, frame, geo.size) }
            ZStack {
                ParcelPicture(plan: shown, options: .init(selected: selected, line: 15, busy: knob.map { [Self.knob($0)] } ?? []), margin: 46)
                    .contentShape(Rectangle())
                    .onTapGesture { withAnimation(.snappy) { selected = nil } }
                ForEach(shown.corners.indices, id: \.self) { side($0, shown, frame) }
                ForEach(shown.buildings) { handle($0, frame) }
                if let turned, let knob { rotor(turned, frame, knob) }
            }
            .coordinateSpace(.named(Self.space))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Чертёж участка"))
    }

    // MARK: Сторона

    private func side(_ index: Int, _ plan: ParcelPlan, _ frame: ParcelFrame) -> some View {
        let polygon = plan.polygon, next = (index + 1) % max(polygon.count, 1)
        let a = polygon[index], b = polygon[next]
        let out = ParcelDrawing.outward(a, b, ccw: GeoMath.signedArea(polygon) > 0)
        let middle = frame.screen((a + b) / 2)
        let current = plan.side(index)
        return Menu {
            Picker("Что за этой границей?", selection: Binding(get: { current }, set: { setSide(index, $0) })) {
                ForEach(ParcelSideKind.allCases, id: \.self) { Text(verbatim: words.side($0)).tag($0) }
            }
        } label: {
            Color.clear.frame(width: 56, height: 44).contentShape(Rectangle())
        }
        .position(x: middle.x + out.x * 16, y: middle.y - out.y * 16)
        .accessibilityLabel(Text(verbatim: words.text("Граница %@, %@", words.side(index, of: plan), words.length(plan.sideLengths[index]))))
        .accessibilityValue(Text(verbatim: words.side(current)))
    }

    // MARK: Постройка

    private func handle(_ building: ParcelBuilding, _ frame: ParcelFrame) -> some View {
        let points = building.footprint.map(frame.screen)
        let xs = points.map(\.x), ys = points.map(\.y)
        let left = xs.min() ?? 0, right = xs.max() ?? 0, top = ys.min() ?? 0, bottom = ys.max() ?? 0
        let isSelected = building.id == selected
        return Color.clear
            .frame(width: max(48, right - left), height: max(48, bottom - top))
            .contentShape(Rectangle())
            .onTapGesture { Haptics.selection(); withAnimation(.snappy) { selected = building.id } }
            .highPriorityGesture(drag(building, frame))
            .position(x: (left + right) / 2, y: (top + bottom) / 2)
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: words.tr(building.kind.title) + " " + ParcelWords.size(building)))
            .accessibilityValue(Text(verbatim: words.troubles(building, in: plan).first ?? words.tr("Расстояния до границ соблюдены.")))
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { selected = building.id }
            .accessibilityAction(named: Text("Левее на полметра")) { nudge(building, -0.5, 0) }
            .accessibilityAction(named: Text("Правее на полметра")) { nudge(building, 0.5, 0) }
            .accessibilityAction(named: Text("Выше на полметра")) { nudge(building, 0, 0.5) }
            .accessibilityAction(named: Text("Ниже на полметра")) { nudge(building, 0, -0.5) }
    }

    private func nudge(_ building: ParcelBuilding, _ x: Double, _ y: Double) {
        var moved = building
        moved.x += x
        moved.y += y
        commit(ParcelShape.held(moved, in: plan))
    }

    private func drag(_ building: ParcelBuilding, _ frame: ParcelFrame) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named(Self.space))
            .onChanged { value in
                let start = grabbed ?? building
                if grabbed == nil { grabbed = building; selected = building.id; wasBad = !ParcelRules.fits(building, in: plan) }
                var moved = start
                // Шаг 10 см: цифры не мельтешат, а мельче пальцем и не поставить.
                moved.x = tenth(start.x + value.translation.width / frame.scale)
                moved.y = tenth(start.y - value.translation.height / frame.scale)
                follow(ParcelShape.held(moved, in: plan))
            }
            .onEnded { _ in drop() }
    }

    private func tenth(_ x: Double) -> Double { (x * 10).rounded() / 10 }

    /// Перешли границу нормы — рука чувствует это раньше, чем глаз прочитает цифру.
    private func follow(_ building: ParcelBuilding) {
        moving = building
        let bad = !ParcelRules.fits(building, in: plan)
        if bad != wasBad {
            wasBad = bad
            if bad { Haptics.warning() } else { Haptics.selection() }
        }
    }

    private func drop() {
        if let moving { commit(moving) }
        moving = nil
        grabbed = nil
    }

    /// Кружок ручки поворота с серединой в `at`.
    private static func knob(_ at: CGPoint) -> CGRect { CGRect(x: at.x - 19, y: at.y - 19, width: 38, height: 38) }

    /// Где стоит ручка поворота. Сразу над постройкой — другая (колодец у дома) — чуть дальше, если там свободно. Решаем по тому,
    /// как постройка стоит, а не вертится: под пальцем ручка не прыгает.
    private func rotorSpot(_ building: ParcelBuilding, _ frame: ParcelFrame, _ size: CGSize) -> CGPoint {
        let others = plan.buildings.filter { $0.id != building.id }.map { other in
            let points = other.footprint.map(frame.screen), xs = points.map(\.x), ys = points.map(\.y)
            return CGRect(x: xs.min() ?? 0, y: ys.min() ?? 0, width: (xs.max() ?? 0) - (xs.min() ?? 0), height: (ys.max() ?? 0) - (ys.min() ?? 0))
        }
        let still = plan.buildings.first { $0.id == building.id } ?? building
        let away = [34.0, 58, 82].first { away in
            let place = Self.knob(rotorSpot(still, frame, size, away: away))
            return !others.contains { $0.intersects(place) }
        }
        return rotorSpot(building, frame, size, away: away ?? 34)
    }

    /// Над постройкой; у края чертежа — под ней.
    private func rotorSpot(_ building: ParcelBuilding, _ frame: ParcelFrame, _ size: CGSize, away: Double) -> CGPoint {
        let center = frame.screen(building.center)
        let reach = building.length / 2 * frame.scale + away
        let a = building.angle * .pi / 180
        var at = CGPoint(x: center.x - sin(a) * reach, y: center.y - cos(a) * reach)
        let flipped = at.y < 22 || at.x < 22 || at.x > size.width - 22 || at.y > size.height - 22
        if flipped { at = CGPoint(x: 2 * center.x - at.x, y: 2 * center.y - at.y) }
        at.x = min(max(at.x, 24), max(24, size.width - 24))
        at.y = min(max(at.y, 24), max(24, size.height - 24))
        return at
    }

    /// Ручка поворота.
    private func rotor(_ building: ParcelBuilding, _ frame: ParcelFrame, _ at: CGPoint) -> some View {
        let center = frame.screen(building.center)
        return Image(systemName: "arrow.triangle.2.circlepath")
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(Theme.onBar)
            .frame(width: 38, height: 38)
            .background(Theme.bar, in: Circle())
            .frame(width: 50, height: 50)
            .contentShape(Circle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space))
                    .onChanged { value in
                        let start = grabbed ?? building
                        if grabbed == nil { grabbed = building; wasBad = !ParcelRules.fits(building, in: plan) }
                        // Поворот — на сколько палец обошёл середину, а не «встать под палец»: ручка не прыгает.
                        let from = bearing(value.startLocation, center), to = bearing(value.location, center)
                        var turned = start
                        turned.angle = ParcelShape.snapped((start.angle + from - to).rounded(), to: plan)
                        if turned.angle != moving?.angle { follow(turned) }
                    }
                    .onEnded { _ in drop() }
            )
            .position(at)
            .accessibilityLabel(Text("Повернуть"))
            .accessibilityValue(Text(verbatim: "\(Int(building.angle.rounded()))°"))
            .accessibilityAdjustableAction { direction in
                var turned = building
                turned.angle = ParcelShape.normal(building.angle + (direction == .increment ? 5 : -5))
                commit(turned)
            }
    }

    /// Направление от середины, градусы по часовой стрелке экрана.
    private func bearing(_ point: CGPoint, _ center: CGPoint) -> Double { atan2(point.y - center.y, point.x - center.x) * 180 / .pi }
}

/// Стрелка на север: только у участка, поставленного на карту.
struct ParcelNorth: View {
    var ink = ParcelInk.screen

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: "arrowtriangle.up.fill").font(.system(size: 11, weight: .semibold))
            Text(verbatim: AppLanguage.isRussian ? "С" : "N").font(.system(size: 13, weight: .semibold))
        }
        .foregroundStyle(ink.text)
        .frame(width: 30, height: 36)
        .background(ink.plate, in: MaketPlate(limit: 8))
        .accessibilityElement()
        .accessibilityLabel(Text("Север сверху"))
    }
}
