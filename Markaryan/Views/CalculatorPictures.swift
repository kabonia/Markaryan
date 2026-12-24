import SwiftUI

// MARK: - Картинки калькулятора: стопка покупки, плитка на стене, линейка с точным числом
// Что рисовать — Core/CalculatorPicture.swift.

/// Стопка на полу: «14 мешков» видно глазами.
struct MaterialPileView: View {
    let pile: MaterialPile
    @Environment(\.colorScheme) private var scheme

    private var body1: Color { scheme == .dark ? Theme.rgb(0xE6DECB) : Theme.rgb(0xF6F0E2) }
    private var shade: Color { scheme == .dark ? Theme.rgb(0xBFB49C) : Theme.rgb(0xDCD1BA) }
    private var line: Color { Theme.rgb(0xA3926F) }

    var body: some View {
        VStack(spacing: 8) {
            Canvas { context, size in draw(context, size) }
                .frame(height: 176)
            if pile.each > 1 {
                Text(verbatim: String(format: "один на рисунке — это %lld".tr, pile.each)).font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize) {
        let floor: CGFloat = size.height - 6
        context.fill(Path(CGRect(x: size.width * 0.06, y: floor, width: size.width * 0.88, height: 1.5)), with: .color(Theme.faint.opacity(0.6)))
        let rows = pile.rows
        guard !rows.isEmpty else { return }
        let cell = cellSize(size, rows: rows.count)
        for (row, count) in rows.enumerated() {
            let y: CGFloat = floor - CGFloat(row + 1) * cell.height
            // Кладка — со сдвигом на полштуки, рулоны и мешки ложатся в ложбины.
            let shift: CGFloat = row % 2 == 1 && count == pile.perRow && pile.shape == .block ? cell.width / 2 : 0
            let left: CGFloat = (size.width - CGFloat(count) * cell.width) / 2 + shift
            for index in 0..<count {
                item(context, CGRect(x: left + CGFloat(index) * cell.width, y: y, width: cell.width, height: cell.height), row: row)
            }
        }
    }

    private func cellSize(_ size: CGSize, rows: Int) -> CGSize {
        let ratio: CGFloat, most: CGFloat
        switch pile.shape {
        case .bag: ratio = 0.56; most = 58
        case .pack: ratio = 0.5; most = 58
        case .can: ratio = 1.02; most = 50
        case .roll: ratio = 0.94; most = 48
        case .block: ratio = 0.52; most = 52
        case .mixer: ratio = 0.62; most = 112
        case .sheet: ratio = 0.05; most = 250
        case .bar: ratio = 0.045; most = 280
        }
        var width = min(most, size.width * 0.92 / CGFloat(pile.perRow))
        // Много рядов — мельче: стопка целиком на рисунке.
        width = min(width, (size.height - 14) / CGFloat(rows) / ratio)
        if pile.perRow == 1 { return CGSize(width: min(most, size.width * 0.8), height: min(16, (size.height - 14) / CGFloat(rows))) }
        return CGSize(width: width, height: width * ratio)
    }

    private func item(_ context: GraphicsContext, _ box: CGRect, row: Int) {
        switch pile.shape {
        case .bag: bag(context, box.insetBy(dx: 1.5, dy: 1))
        case .pack: pack(context, box.insetBy(dx: 1.5, dy: 1))
        case .can: can(context, box.insetBy(dx: 2.5, dy: 1.5))
        case .roll: roll(context, box.insetBy(dx: 1, dy: 1))
        case .block: block(context, box.insetBy(dx: 1, dy: 1))
        case .sheet: plate(context, box.insetBy(dx: 0, dy: 1), row: row, radius: 1.5)
        case .bar: plate(context, box.insetBy(dx: 0, dy: 2), row: row, radius: 6)
        case .mixer: mixer(context, box.insetBy(dx: 5, dy: 0))
        }
    }

    private func bag(_ context: GraphicsContext, _ r: CGRect) {
        let shape = Path(roundedRect: r, cornerRadius: r.height * 0.3, style: .continuous)
        context.fill(shape, with: .color(body1))
        // Низ в тени, прошитый край и две строки надписи.
        var low = context
        low.clip(to: shape)
        low.fill(Path(CGRect(x: r.minX, y: r.maxY - r.height * 0.24, width: r.width, height: r.height * 0.24)), with: .color(shade))
        low.fill(Path(CGRect(x: r.minX, y: r.minY, width: r.width * 0.09, height: r.height)), with: .color(Theme.fill))
        for index in 0..<2 {
            let y: CGFloat = r.minY + r.height * (0.3 + 0.2 * CGFloat(index)), width: CGFloat = r.width * (index == 0 ? 0.5 : 0.34)
            context.fill(Path(roundedRect: CGRect(x: r.minX + r.width * 0.26, y: y, width: width, height: max(1.5, r.height * 0.075)), cornerRadius: 1), with: .color(line))
        }
    }

    private func pack(_ context: GraphicsContext, _ r: CGRect) {
        context.fill(Path(roundedRect: r, cornerRadius: 3, style: .continuous), with: .color(body1))
        context.fill(Path(CGRect(x: r.minX, y: r.maxY - r.height * 0.2, width: r.width, height: r.height * 0.2)), with: .color(shade))
        context.fill(Path(CGRect(x: r.midX - r.width * 0.08, y: r.minY, width: r.width * 0.16, height: r.height)), with: .color(Theme.fill))
    }

    private func can(_ context: GraphicsContext, _ r: CGRect) {
        let top = r.height * 0.12
        var shape = Path()
        shape.move(to: CGPoint(x: r.minX, y: r.minY + top))
        shape.addLine(to: CGPoint(x: r.maxX, y: r.minY + top))
        shape.addLine(to: CGPoint(x: r.maxX - r.width * 0.1, y: r.maxY))
        shape.addLine(to: CGPoint(x: r.minX + r.width * 0.1, y: r.maxY))
        shape.closeSubpath()
        context.fill(shape, with: .color(body1))
        var label = context
        label.clip(to: shape)
        label.fill(Path(CGRect(x: r.minX, y: r.minY + r.height * 0.42, width: r.width, height: r.height * 0.3)), with: .color(Theme.fill))
        label.fill(Path(CGRect(x: r.maxX - r.width * 0.26, y: r.minY, width: r.width * 0.26, height: r.height)), with: .color(.black.opacity(0.1)))
        context.fill(Path(roundedRect: CGRect(x: r.minX - 1, y: r.minY, width: r.width + 2, height: top + 1), cornerRadius: 2), with: .color(shade))
    }

    private func roll(_ context: GraphicsContext, _ r: CGRect) {
        let side = min(r.width, r.height), box = CGRect(x: r.midX - side / 2, y: r.midY - side / 2, width: side, height: side)
        context.fill(Path(ellipseIn: box), with: .color(body1))
        for share in [0.78, 0.56] {
            let inset = side * (1 - share) / 2
            context.stroke(Path(ellipseIn: box.insetBy(dx: inset, dy: inset)), with: .color(shade), lineWidth: 1.2)
        }
        let hole = side * 0.36
        context.fill(Path(ellipseIn: box.insetBy(dx: hole, dy: hole)), with: .color(Theme.fill))
    }

    private func block(_ context: GraphicsContext, _ r: CGRect) {
        context.fill(Path(roundedRect: r, cornerRadius: 2), with: .color(body1))
        context.fill(Path(CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height * 0.14)), with: .color(.white.opacity(0.35)))
        context.fill(Path(CGRect(x: r.minX, y: r.maxY - r.height * 0.18, width: r.width, height: r.height * 0.18)), with: .color(shade))
    }

    private func plate(_ context: GraphicsContext, _ r: CGRect, row: Int, radius: CGFloat) {
        // Листы лежат не идеально ровно — так видно, что их несколько.
        let jog: CGFloat = [0, 3, -2, 2, -3][row % 5]
        let shape = Path(roundedRect: r.offsetBy(dx: jog, dy: 0), cornerRadius: min(radius, r.height / 2))
        context.fill(shape, with: .color(body1))
        context.fill(Path(CGRect(x: r.minX + jog + radius, y: r.maxY - max(1, r.height * 0.28), width: r.width - 2 * radius, height: max(1, r.height * 0.28))), with: .color(shade))
        context.fill(Path(CGRect(x: r.minX + jog + radius, y: r.minY, width: r.width * 0.06, height: r.height)), with: .color(Theme.fill))
    }

    private func mixer(_ context: GraphicsContext, _ r: CGRect) {
        let wheel = r.height * 0.24, ground = r.maxY
        // Рама и кабина.
        context.fill(Path(roundedRect: CGRect(x: r.minX, y: ground - wheel * 1.25, width: r.width, height: wheel * 0.5), cornerRadius: 2), with: .color(shade))
        let cab = CGRect(x: r.maxX - r.width * 0.24, y: ground - r.height * 0.66, width: r.width * 0.24, height: r.height * 0.5)
        context.fill(Path(roundedRect: cab, cornerRadius: 4, style: .continuous), with: .color(body1))
        context.fill(Path(roundedRect: CGRect(x: cab.midX - 1, y: cab.minY + cab.height * 0.14, width: cab.width * 0.42, height: cab.height * 0.36), cornerRadius: 2), with: .color(Theme.rgb(0x55606B)))
        // Барабан с двумя полосами.
        let drum = CGRect(x: r.minX + r.width * 0.02, y: ground - r.height * 0.92, width: r.width * 0.68, height: r.height * 0.6)
        let shape = Path(ellipseIn: drum)
        context.fill(shape, with: .color(Theme.fill))
        var inside = context
        inside.clip(to: shape)
        for share in [0.3, 0.58] {
            var stripe = Path()
            let x: CGFloat = drum.minX + drum.width * share
            stripe.move(to: CGPoint(x: x, y: drum.minY))
            stripe.addLine(to: CGPoint(x: x + drum.width * 0.1, y: drum.minY))
            stripe.addLine(to: CGPoint(x: x - drum.width * 0.04, y: drum.maxY))
            stripe.addLine(to: CGPoint(x: x - drum.width * 0.14, y: drum.maxY))
            stripe.closeSubpath()
            inside.fill(stripe, with: .color(body1))
        }
        for share in [0.14, 0.34, 0.82] {
            let box = CGRect(x: r.minX + r.width * share - wheel / 2, y: ground - wheel, width: wheel, height: wheel)
            context.fill(Path(ellipseIn: box), with: .color(Theme.rgb(0x2B2B2F)))
            context.fill(Path(ellipseIn: box.insetBy(dx: wheel * 0.3, dy: wheel * 0.3)), with: .color(shade))
        }
    }
}

/// Плитка на стене: рисунок тянут вбок, подрезки — жёлтые, узкие полоски — красные.
struct TileWallView: View {
    let wall: TileWall
    let tile: TileCalc.Size
    /// Где начинается первая целая плитка, м.
    @Binding var shift: Double
    @State private var start: Double?

    var body: some View {
        let plan = wall.layout(tile, shift: shift)
        GeometryReader { box in
            let scale: CGFloat = min(box.size.width / wall.width, box.size.height / wall.height)
            let width: CGFloat = wall.width * scale, height: CGFloat = wall.height * scale
            Canvas { context, size in
                let left: CGFloat = (size.width - width) / 2, bottom: CGFloat = (size.height + height) / 2
                context.fill(Path(CGRect(x: left - 2, y: bottom - height - 2, width: width + 4, height: height + 4)), with: .color(Theme.rgb(0x6F6B63)))
                for piece in plan.pieces { draw(context, piece, scale: scale, left: left, bottom: bottom) }
                for hole in wall.holes { opening(context, hole, scale: scale, left: left, bottom: bottom) }
            }
            .contentShape(Rectangle())
            .gesture(drag(scale))
        }
        .frame(height: 220)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Раскладка плитки"))
        .accessibilityAdjustableAction { direction in move(to: shift + (direction == .increment ? 0.05 : -0.05)) }
    }

    private func draw(_ context: GraphicsContext, _ piece: TileLayout.Piece, scale: CGFloat, left: CGFloat, bottom: CGFloat) {
        let xs = piece.polygon.map(\.x), ys = piece.polygon.map(\.y)
        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return }
        let gap: CGFloat = 0.6
        let rect = CGRect(x: left + x0 * scale + gap, y: bottom - y1 * scale + gap, width: max(0.5, (x1 - x0) * scale - 2 * gap), height: max(0.5, (y1 - y0) * scale - 2 * gap))
        let color: Color = piece.whole ? Theme.rgb(0xE9E4D8) : piece.narrowest < TileWall.narrow ? Theme.rgb(0xE4574A) : Theme.rgb(0xDCC98E)
        context.fill(Path(rect), with: .color(color))
    }

    private func opening(_ context: GraphicsContext, _ hole: TileWall.Hole, scale: CGFloat, left: CGFloat, bottom: CGFloat) {
        let rect = CGRect(x: left + hole.from * scale, y: bottom - hole.top * scale, width: (hole.to - hole.from) * scale, height: (hole.top - hole.bottom) * scale)
        context.fill(Path(rect), with: .color(Theme.rgb(0x2B2B2F)))
        context.stroke(Path(rect.insetBy(dx: 1, dy: 1)), with: .color(Theme.rgb(0x8E8B84)), lineWidth: 1.5)
    }

    private func drag(_ scale: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4).onChanged { drag in
            guard start != nil || abs(drag.translation.width) > abs(drag.translation.height) else { return }
            let from = start ?? shift
            if start == nil { start = shift }
            move(to: from + drag.translation.width / scale)
        }
        .onEnded { _ in start = nil }
    }

    private func move(to value: Double) {
        let module = tile.width / 100 + TileWall.joint
        var next = ((value * 200).rounded() / 200).truncatingRemainder(dividingBy: module)
        if next < 0 { next += module }
        guard abs(next - shift) > 0.0001 else { return }
        let was = wall.trouble(tile, shift: shift) == nil, now = wall.trouble(tile, shift: next) == nil
        if was != now { Haptics.selection() }
        shift = next
    }
}

/// Размер калькулятора: линейку тянут, а точное число вписывают, коснувшись его.
struct CalculatorRuler: View {
    /// Русские ключи.
    let title: String
    let unit: String
    let id: String
    let scale: RulerScale
    @Binding var text: String
    /// Число примера: его ещё никто не вписал.
    var faded = false
    let focused: FocusState<String?>.Binding
    @State private var live: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(title.tr).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                TextField("0", text: $text).keyboardType(.decimalPad).focused(focused, equals: id)
                    .multilineTextAlignment(.trailing).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(faded ? Theme.muted : Theme.ink)
                    .fixedSize()
                    .accessibilityLabel(Text(verbatim: title.tr + ", " + unit.tr))
                Text(unit.tr).font(.title3.weight(.semibold)).foregroundStyle(faded ? Theme.muted : Theme.ink)
                Image(systemName: "pencil").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint).accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .contentShape(Rectangle())
            .onTapGesture { focused.wrappedValue = id }
            MaketRulerStrip(value: Binding(get: { CalculationEngine.parse(text) ?? scale.low }, set: { text = CalculationEngine.inputText($0) }), scale: scale, live: $live)
                .onChange(of: live) { _, now in
                    guard let now else { return }
                    let next = CalculationEngine.inputText(scale.snapped(now))
                    if next != text { text = next }
                }
                .accessibilityHidden(true)
        }
        .padding(.top, 13)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay { if focused.wrappedValue == id { RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Theme.fill, lineWidth: 2) } }
    }
}
