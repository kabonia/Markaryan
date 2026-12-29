import SwiftUI

// MARK: - Смета наглядно: комнаты кубами по цене, этапы полосами, линейка‑ползунок
// Геометрия — Core/CostTower.swift, суммы — RepairQuote.

/// Комнаты на своих местах, высота — цена. Выбранная — жёлтая; числа — в тысячах.
struct SmetaTower: View {
    let layout: MaketLayout
    let sums: [UUID: Double]
    @Binding var selected: UUID?
    @Environment(\.colorScheme) private var scheme
    @State private var grown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var tower: CostTower {
        CostTower(rooms: layout.rooms.map { room in (room.id, room.outline.map { CostTower.Spot(x: $0.x, y: $0.y) }, CostTower.Spot(x: room.label.x, y: room.label.y)) }, sums: sums)
    }

    var body: some View {
        let tower = self.tower
        GeometryReader { box in
            let k = min(box.size.width / max(tower.width, 0.1), box.size.height / max(tower.height, 0.1))
            let shift = CGSize(width: (box.size.width - tower.width * k) / 2, height: (box.size.height - tower.height * k) / 2)
            Canvas { context, _ in
                func path(_ points: [CostTower.Spot]) -> Path {
                    var path = Path()
                    path.addLines(points.map { CGPoint(x: $0.x * k + shift.width, y: $0.y * k + shift.height) })
                    path.closeSubpath()
                    return path
                }
                for block in tower.blocks {
                    let on = block.id == selected
                    for wall in block.walls { context.fill(path(wall.points), with: .color(side(on, wall.light))) }
                    context.fill(path(block.roof), with: .color(roof(on)))
                    context.stroke(path(block.roof), with: .color(edge(on)), lineWidth: 1)
                }
                // «530 тыс. ₽», а тесно — все короче, числом; у выбранной сумма целиком всегда.
                // Цифры не налезают: сначала выбранная, потом дорогие; мелкой комнате места не хватило — её сумма в списке.
                let named = tower.blocks.filter { $0.sum >= 500 }.sorted { ($0.id == selected ? 1 : 0, $0.sum) > ($1.id == selected ? 1 : 0, $1.sum) }
                func label(_ block: CostTower.Block, whole: Bool) -> (text: GraphicsContext.ResolvedText, at: CGPoint, place: CGRect) {
                    let on = block.id == selected, words = whole || on ? MoneyText.short(block.sum) : Int((block.sum / 1_000).rounded()).formatted()
                    let text = context.resolve(Text(verbatim: words).font(.system(size: 14, weight: .semibold)).foregroundStyle(on ? Theme.onAccent : Theme.ink))
                    let box = text.measure(in: CGSize(width: 120, height: 30)), at = CGPoint(x: block.label.x * k + shift.width, y: block.label.y * k + shift.height)
                    let side: CGFloat = on ? 7 : 3, up: CGFloat = on ? 3 : 1
                    return (text, at, CGRect(x: at.x - box.width / 2 - side, y: at.y - box.height / 2 - up, width: box.width + side * 2, height: box.height + up * 2))
                }
                let wide = named.map { label($0, whole: true).place }
                let whole = !wide.indices.contains { i in wide[..<i].contains { $0.intersects(wide[i]) } }
                var taken: [CGRect] = []
                for block in named {
                    let (text, at, place) = label(block, whole: whole)
                    guard !taken.contains(where: { $0.intersects(place) }) else { continue }
                    taken.append(place)
                    // Сумма выбранной комнаты шире её крыши: своя жёлтая плашка, чтобы первая цифра не легла на соседний тёмный куб.
                    if block.id == selected { context.fill(Path(roundedRect: place, cornerRadius: 7, style: .continuous), with: .color(roof(true))) }
                    context.draw(text, at: at)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { point in
                guard let id = tower.block(at: CostTower.Spot(x: (point.x - shift.width) / k, y: (point.y - shift.height) / k)), id != selected else { return }
                Haptics.selection()
                withAnimation(.snappy(duration: 0.2)) { selected = id }
            }
        }
        .scaleEffect(y: grown || reduceMotion ? 1 : 0.6, anchor: .bottom).opacity(grown || reduceMotion ? 1 : 0)
        .onAppear { withAnimation(.spring(response: 0.7, dampingFraction: 0.8)) { grown = true } }
        .accessibilityHidden(true)
    }

    private func roof(_ on: Bool) -> Color { on ? Theme.rgb(0xFFD75A) : (scheme == .dark ? Theme.rgb(0x55555A) : Theme.rgb(0xDADAD6)) }
    private func edge(_ on: Bool) -> Color { on ? Theme.rgb(0xFFF0B8) : (scheme == .dark ? Theme.rgb(0x7C7C82) : Theme.rgb(0xF5F5F2)) }

    /// Сторона темнее крыши; светлая смотрит направо.
    private func side(_ on: Bool, _ light: Double) -> Color {
        if on { return light > 0.5 ? Theme.rgb(0xE5AE00) : Theme.rgb(0xB98A00) }
        if scheme == .dark { return light > 0.5 ? Theme.rgb(0x3B3B40) : Theme.rgb(0x2B2B2F) }
        return light > 0.5 ? Theme.rgb(0xBDBDB8) : Theme.rgb(0xA3A39E)
    }
}

/// Этапы сметы полосами: длина — цена.
struct SmetaStageBars: View {
    let quote: RepairQuote
    var scheme = false

    var body: some View {
        let groups = quote.groups.filter { $0.total > 0 }, top = max(groups.map(\.total).max() ?? 1, 1)
        VStack(spacing: 14) {
            ForEach(groups, id: \.group) { item in
                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: item.group.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                        if let mark = QuoteGroupsCard.mark(item.group, scheme: scheme) { PriceMarkTag(mark) }
                        Spacer(minLength: 8)
                        Text(verbatim: MoneyText.short(item.total)).font(.headline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                    }
                    GeometryReader { box in Capsule().fill(Theme.fill).frame(width: max(8, box.size.width * item.total / top)) }.frame(height: 8)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(16).softCard()
    }
}

/// Число под жёлтой чертой: линейку тянут пальцем. Название и значение — сверху.
struct MaketRulerPicker: View {
    /// Русский ключ.
    let title: String
    @Binding var value: Double
    let scale: RulerScale
    /// Значение словами: «64 м²».
    let text: (Double) -> String
    /// Число у крупного деления.
    var mark: (Double) -> String = { CalculationEngine.format($0) }
    var fill = Theme.panel
    @State private var live: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title.tr).font(.subheadline).foregroundStyle(Theme.muted)
                Spacer(minLength: 8)
                Text(verbatim: text(scale.snapped(live ?? value))).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
            }
            .padding(.horizontal, 16)
            MaketRulerStrip(value: $value, scale: scale, mark: mark, live: $live)
        }
        .padding(.top, 13)
        .background(fill, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title.tr))
        .accessibilityValue(Text(verbatim: text(value)))
        .accessibilityAdjustableAction { direction in value = scale.snapped(value + (direction == .increment ? scale.step : -scale.step)) }
    }
}

/// Сама линейка: деления едут под жёлтой чертой.
struct MaketRulerStrip: View {
    @Binding var value: Double
    let scale: RulerScale
    var mark: (Double) -> String = { CalculationEngine.format($0) }
    /// Что под чертой, пока тянут; отпустили — nil, а число уже в `value`.
    @Binding var live: Double?
    @State private var start: Double?
    /// Палец на линейке. Гаснет и тогда, когда жест перебили прокрутка или звонок.
    @GestureState private var held = false

    private var shown: Double { live ?? value }

    var body: some View {
        Canvas { context, size in
            for tick in scale.ticks(at: shown, width: size.width) {
                let x = size.width / 2 + tick.x, big = scale.isMajor(tick.index)
                context.fill(Path(CGRect(x: x - 0.75, y: size.height - (big ? 22 : 13), width: 1.5, height: big ? 22 : 13)), with: .color(Theme.faint.opacity(big ? 0.9 : 0.55)))
                if big, abs(tick.x) > 26 {
                    context.draw(Text(verbatim: mark(scale.value(tick.index))).font(.system(size: 12)).foregroundStyle(Theme.muted), at: CGPoint(x: x, y: 8))
                }
            }
            context.fill(Path(roundedRect: CGRect(x: size.width / 2 - 1.5, y: 2, width: 3, height: size.height - 2), cornerRadius: 1.5), with: .color(Theme.fill))
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 4).updating($held) { _, on, _ in on = true }.onChanged { drag in
            guard abs(drag.translation.width) > abs(drag.translation.height) || start != nil else { return }
            let from = start ?? value
            if start == nil { start = value }
            let next = scale.moved(from: from, by: drag.translation.width)
            if scale.snapped(next) != scale.snapped(shown) { Haptics.selection() }
            live = next
        }.onEnded { drag in
            guard let from = start else { return }
            let end = scale.snapped(scale.moved(from: from, by: drag.predictedEndTranslation.width))
            start = nil
            withAnimation(.snappy(duration: 0.3)) { live = nil; value = end }
        })
        .onChange(of: held) { _, on in if !on, start != nil { start = nil; live = nil } }
        .frame(height: 44)
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12), .init(color: .black, location: 0.88), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
    }
}
