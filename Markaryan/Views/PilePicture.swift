import SwiftUI

// MARK: - Рисунок кучи: что именно измерить
// Куча, вал, кузов или яма в верных пропорциях, человек рядом для масштаба, жёлтым — то, что вписывают линейкой.

struct PilePicture: View {
    let pile: PileCount
    let material: PileMaterial
    @Environment(\.colorScheme) private var scheme

    /// Рост человека рядом, м.
    private static let person = 1.75

    var body: some View {
        let rise = pile.rise(material)
        Canvas { context, size in
            switch pile.shape {
            case .round, .long: heap(context, size, rise)
            case .truck: truck(context, size, rise)
            case .pit: pit(context, size, rise)
            }
        }
        .animation(.snappy, value: pile)
        .accessibilityHidden(true)
    }

    // MARK: Цвета

    private struct Tone { let light: Color, body: Color, shade: Color }

    private var tone: Tone {
        switch material.id {
        case "gravel": return Tone(light: Theme.rgb(0xC9C7C0), body: Theme.rgb(0xAAA8A0), shade: Theme.rgb(0x827F78))
        case "soil": return Tone(light: Theme.rgb(0xA98763), body: Theme.rgb(0x8C6B4A), shade: Theme.rgb(0x664B32))
        case "debris": return Tone(light: Theme.rgb(0xCDB6A4), body: Theme.rgb(0xAF9482), shade: Theme.rgb(0x856C5D))
        case "snow": return Tone(light: Theme.rgb(0xFFFFFF), body: Theme.rgb(0xE9EFF4), shade: Theme.rgb(0xC3D0DB))
        case "mix": return Tone(light: Theme.rgb(0xDCC8A2), body: Theme.rgb(0xC0A77E), shade: Theme.rgb(0x957C56))
        case "black": return Tone(light: Theme.rgb(0x6E5847), body: Theme.rgb(0x4F3E32), shade: Theme.rgb(0x33271F))
        default: return Tone(light: Theme.rgb(0xF3DBA6), body: Theme.rgb(0xE2C183), shade: Theme.rgb(0xBD9759))
        }
    }

    // MARK: Куча и вал

    private func heap(_ context: GraphicsContext, _ size: CGSize, _ rise: Double) {
        let long = pile.shape == .long
        let across: Double = long ? min(pile.length, pile.width) : pile.span
        let along: Double = long ? max(pile.length, pile.width) : pile.span
        // Человек стоит слева, поэтому к ширине кучи прибавляется место для него.
        let widest: Double = along + 1.6
        let tallest: Double = max(rise, Self.person) + along * 0.12
        let scale: CGFloat = min((size.width - 24) / CGFloat(widest), (size.height - 74) / CGFloat(tallest))
        let half: CGFloat = CGFloat(along) * scale / 2
        let depth: CGFloat = CGFloat(across) * scale * 0.13
        let top: CGFloat = max(6, CGFloat(rise) * scale)
        let middle: CGFloat = size.width / 2 + 0.8 * scale / 2
        let base: CGFloat = size.height - 40 - depth
        let crest: CGFloat = max(0, half - CGFloat(across) * scale / 2)

        ground(context, CGRect(x: middle - half * 1.12, y: base - depth * 1.12, width: half * 2.24, height: depth * 2.6))
        let body = mound(middle: middle, base: base, half: half, depth: depth, top: top, crest: crest)
        fill(context, body, light: CGPoint(x: middle - half, y: base - top), dark: CGPoint(x: middle + half, y: base + depth))
        grain(context, body, CGRect(x: middle - half, y: base - top, width: half * 2, height: top + depth))
        man(context, foot: CGPoint(x: middle - half - 0.62 * scale, y: base + depth * 0.4), height: CGFloat(Self.person) * scale)

        if long {
            let y: CGFloat = base + depth + 13
            measure(context, CGPoint(x: middle - half, y: y), CGPoint(x: middle + half, y: y), Units.length(along))
            // Над меткой длины, не на ней: на крупном шрифте метки выше.
            let lift = plate(context, "ширина".tr + " " + Units.length(across), at: .zero, draws: false).height + 3
            plate(context, "ширина".tr + " " + Units.length(across), at: CGPoint(x: middle + half * 0.45, y: min(base + depth * 0.2, y - lift)))
        } else {
            around(context, center: CGPoint(x: middle, y: base), half: half + 9, depth: depth + 7)
            plate(context, Units.length(pile.around), at: CGPoint(x: middle, y: base + depth + 9))
        }
        // Высота — от земли до верхушки, штрихом по середине.
        var line = Path()
        line.move(to: CGPoint(x: middle, y: base)); line.addLine(to: CGPoint(x: middle, y: base - top))
        context.stroke(line, with: .color(Theme.ink.opacity(0.55)), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
        plate(context, Units.length(rise), at: CGPoint(x: middle, y: base - top - 15), quiet: true)
    }

    /// Склон чуть вогнутый, верхушка скруглена, низ — передняя половина подошвы.
    private func mound(middle: CGFloat, base: CGFloat, half: CGFloat, depth: CGFloat, top: CGFloat, crest: CGFloat) -> Path {
        let round: CGFloat = min(half * 0.16, 16)
        let left: CGFloat = middle - half, right: CGFloat = middle + half
        let peak: CGFloat = base - top
        var path = Path()
        path.move(to: CGPoint(x: left, y: base))
        path.addQuadCurve(to: CGPoint(x: middle - crest - round, y: peak + round * 0.5), control: CGPoint(x: left + (half - crest) * 0.5, y: base - top * 0.42))
        path.addQuadCurve(to: CGPoint(x: middle - crest + round * 0.6, y: peak), control: CGPoint(x: middle - crest - round * 0.2, y: peak))
        path.addLine(to: CGPoint(x: middle + crest - round * 0.6, y: peak))
        path.addQuadCurve(to: CGPoint(x: middle + crest + round, y: peak + round * 0.5), control: CGPoint(x: middle + crest + round * 0.2, y: peak))
        path.addQuadCurve(to: CGPoint(x: right, y: base), control: CGPoint(x: right - (half - crest) * 0.5, y: base - top * 0.42))
        let low: CGFloat = depth * 1.32
        path.addCurve(to: CGPoint(x: left, y: base), control1: CGPoint(x: right - half * 0.1, y: base + low), control2: CGPoint(x: left + half * 0.1, y: base + low))
        path.closeSubpath()
        return path
    }

    /// Жёлтая дорожка обхода со стрелкой.
    private func around(_ context: GraphicsContext, center: CGPoint, half: CGFloat, depth: CGFloat) {
        var path = Path()
        path.move(to: CGPoint(x: center.x + half, y: center.y - depth * 0.1))
        path.addCurve(to: CGPoint(x: center.x - half, y: center.y - depth * 0.1),
                      control1: CGPoint(x: center.x + half * 0.92, y: center.y + depth * 1.4), control2: CGPoint(x: center.x - half * 0.92, y: center.y + depth * 1.4))
        context.stroke(path, with: .color(Theme.fill), style: StrokeStyle(lineWidth: 4, lineCap: .round))
        var tip = Path()
        let end = CGPoint(x: center.x - half, y: center.y - depth * 0.1)
        tip.move(to: CGPoint(x: end.x - 7, y: end.y + 8)); tip.addLine(to: CGPoint(x: end.x, y: end.y - 3)); tip.addLine(to: CGPoint(x: end.x + 9, y: end.y + 6))
        context.stroke(tip, with: .color(Theme.fill), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
    }

    // MARK: Кузов

    private func truck(_ context: GraphicsContext, _ size: CGSize, _ rise: Double) {
        // Борта выше засыпки; кабина — слева.
        let wall: Double = max(rise + 0.15, 0.6)
        let scale: CGFloat = min((size.width - 28) / CGFloat(pile.length + 2.3), (size.height - 74) / CGFloat(wall + 1.75))
        let length: CGFloat = CGFloat(pile.length) * scale, high: CGFloat = CGFloat(rise) * scale, side: CGFloat = CGFloat(wall) * scale
        let wheel: CGFloat = 0.52 * scale
        let left: CGFloat = (size.width - length - 2.1 * scale) / 2 + 2.1 * scale
        let floor: CGFloat = size.height - 42
        let deck: CGFloat = floor - wheel * 1.35
        let skew: CGFloat = min(26, CGFloat(pile.width) * scale * 0.16)

        ground(context, CGRect(x: left - 2.3 * scale, y: floor - 5, width: length + 2.6 * scale, height: 13))
        // Дальний борт и материал за ближним.
        let box = CGRect(x: left, y: deck - side, width: length, height: side)
        var back = Path()
        back.move(to: CGPoint(x: box.minX, y: box.minY)); back.addLine(to: CGPoint(x: box.minX + skew, y: box.minY - skew * 0.7))
        back.addLine(to: CGPoint(x: box.maxX + skew, y: box.minY - skew * 0.7)); back.addLine(to: CGPoint(x: box.maxX, y: box.minY)); back.closeSubpath()
        context.fill(back, with: .color(Theme.panelRaised))
        let level: CGFloat = deck - high
        var load = Path()
        load.move(to: CGPoint(x: box.minX, y: level)); load.addLine(to: CGPoint(x: box.minX + skew, y: level - skew * 0.7))
        load.addLine(to: CGPoint(x: box.maxX + skew, y: level - skew * 0.7)); load.addLine(to: CGPoint(x: box.maxX, y: level))
        load.addLine(to: CGPoint(x: box.maxX, y: deck)); load.addLine(to: CGPoint(x: box.minX, y: deck)); load.closeSubpath()
        fill(context, load, light: CGPoint(x: box.minX, y: level), dark: CGPoint(x: box.maxX, y: deck))
        grain(context, load, CGRect(x: box.minX, y: level - skew, width: length + skew, height: high + skew))
        // Ближний борт прозрачный: видно, докуда насыпано.
        context.stroke(Path(box), with: .color(Theme.ink), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
        context.stroke(back, with: .color(Theme.ink), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
        // Кабина, рама, колёса.
        let cab = CGRect(x: left - 2.05 * scale, y: deck - 1.75 * scale, width: 1.75 * scale, height: 1.75 * scale + wheel * 0.45)
        context.fill(Path(roundedRect: cab, cornerRadius: 0.2 * scale, style: .continuous), with: .color(Theme.ink))
        let glass = CGRect(x: cab.minX + 0.2 * scale, y: cab.minY + 0.22 * scale, width: 0.95 * scale, height: 0.68 * scale)
        context.fill(Path(roundedRect: glass, cornerRadius: 0.1 * scale, style: .continuous), with: .color(Theme.panelRaised))
        context.fill(Path(CGRect(x: cab.midX, y: deck, width: box.maxX - cab.midX, height: wheel * 0.3)), with: .color(Theme.ink))
        var centers: [CGFloat] = [cab.midX, box.maxX - 0.7 * scale]
        if length > 3.4 * scale { centers.append(box.maxX - 1.8 * scale) }
        for x in centers {
            let r: CGFloat = wheel * 0.98
            context.fill(Path(ellipseIn: CGRect(x: x - r, y: floor - r * 2, width: r * 2, height: r * 2)), with: .color(Theme.ink))
            context.fill(Path(ellipseIn: CGRect(x: x - r * 0.42, y: floor - r * 1.42, width: r * 0.84, height: r * 0.84)), with: .color(Theme.faint))
        }
        measure(context, CGPoint(x: box.minX, y: floor + 18), CGPoint(x: box.maxX, y: floor + 18), Units.length(pile.length))
        plate(context, "ширина".tr + " " + Units.length(pile.width), at: CGPoint(x: box.midX + skew / 2, y: box.minY - skew * 0.7 - 12))
        plate(context, "засыпка".tr + " " + Units.length(rise), at: CGPoint(x: box.midX, y: deck - high / 2))
    }

    // MARK: Яма

    private func pit(_ context: GraphicsContext, _ size: CGSize, _ depth: Double) {
        let wide: Double = max(pile.length, 0.5)
        let scale: CGFloat = min((size.width - 60) / CGFloat(wide + 1.7), (size.height - 60) / CGFloat(depth + Self.person + pile.width * 0.14))
        let length: CGFloat = CGFloat(wide) * scale, down: CGFloat = max(8, CGFloat(depth) * scale)
        let skew: CGFloat = min(size.width * 0.12, CGFloat(pile.width) * scale * 0.34), back: CGFloat = CGFloat(pile.width) * scale * 0.14
        let left: CGFloat = (size.width - length - skew + 1.2 * scale) / 2
        let level: CGFloat = size.height - 30 - down
        // Земля вокруг: разрез и поверхность.
        let earth = CGRect(x: 6, y: level, width: size.width - 12, height: size.height - 4 - level)
        fill(context, Path(roundedRect: earth, cornerRadius: 12, style: .continuous), light: CGPoint(x: 0, y: level), dark: CGPoint(x: size.width, y: size.height))
        grain(context, Path(roundedRect: earth, cornerRadius: 12, style: .continuous), earth)
        var top = Path()
        top.move(to: CGPoint(x: 6, y: level)); top.addLine(to: CGPoint(x: 6 + skew, y: level - back)); top.addLine(to: CGPoint(x: size.width - 6, y: level - back))
        top.addLine(to: CGPoint(x: size.width - 6, y: level)); top.closeSubpath()
        context.fill(top, with: .color(scheme == .dark ? Theme.rgb(0x5D7350) : Theme.rgb(0x9DB887)))
        // Сама яма: дальняя стенка, дно, боковина.
        let hole = CGRect(x: left, y: level, width: length, height: down)
        var far = Path()
        far.move(to: CGPoint(x: hole.minX, y: level)); far.addLine(to: CGPoint(x: hole.minX + skew, y: level - back))
        far.addLine(to: CGPoint(x: hole.maxX + skew, y: level - back)); far.addLine(to: CGPoint(x: hole.maxX, y: level)); far.closeSubpath()
        context.fill(far, with: .color(tone.shade))
        context.fill(Path(hole), with: .color(Theme.background))
        context.fill(Path(hole), with: .color(tone.shade.opacity(0.35)))
        context.stroke(Path(hole), with: .color(Theme.ink), style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
        context.stroke(far, with: .color(Theme.ink), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        man(context, foot: CGPoint(x: left - 0.75 * scale, y: level - back * 0.3), height: CGFloat(Self.person) * scale)
        measure(context, CGPoint(x: hole.minX, y: hole.maxY + 13), CGPoint(x: hole.maxX, y: hole.maxY + 13), Units.length(pile.length))
        plate(context, "ширина".tr + " " + Units.length(pile.width), at: CGPoint(x: hole.midX + skew / 2, y: level - back - 13))
        plate(context, "глубина".tr + " " + Units.length(depth), at: CGPoint(x: hole.midX, y: hole.midY))
    }

    // MARK: Кисти

    private func ground(_ context: GraphicsContext, _ rect: CGRect) {
        context.fill(Path(ellipseIn: rect), with: .color(Theme.ink.opacity(scheme == .dark ? 0.32 : 0.1)))
    }

    private func fill(_ context: GraphicsContext, _ path: Path, light: CGPoint, dark: CGPoint) {
        let tone = tone
        context.fill(path, with: .linearGradient(Gradient(colors: [tone.light, tone.body, tone.shade]), startPoint: light, endPoint: dark))
    }

    /// Крупинки: одни и те же на каждом кадре.
    private func grain(_ context: GraphicsContext, _ path: Path, _ box: CGRect) {
        guard box.width > 4, box.height > 4 else { return }
        var inside = context
        inside.clip(to: path)
        let tone = tone
        let big: CGFloat = material.id == "gravel" || material.id == "debris" || material.id == "mix" ? 2.6 : 1.3
        var seed: UInt64 = 20_261_224
        func next() -> CGFloat {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return CGFloat(Double(seed >> 40) / Double(1 << 24))
        }
        for index in 0..<190 {
            let x: CGFloat = box.minX + next() * box.width, y: CGFloat = box.minY + next() * box.height
            let r: CGFloat = big * (0.6 + next() * 0.9)
            let color = index % 3 == 0 ? tone.light : tone.shade
            inside.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r * 1.25, height: r)), with: .color(color.opacity(0.6)))
        }
    }

    private func man(_ context: GraphicsContext, foot: CGPoint, height: CGFloat) {
        guard height > 12 else { return }
        let image = context.resolve(Text(Image(systemName: "figure.stand")).font(.system(size: height * 0.86)).foregroundStyle(Theme.muted))
        context.draw(image, at: foot, anchor: .bottom)
    }

    /// Размер с засечками и числом посередине.
    private func measure(_ context: GraphicsContext, _ from: CGPoint, _ to: CGPoint, _ text: String) {
        var line = Path()
        line.move(to: from); line.addLine(to: to)
        for end in [from, to] {
            line.move(to: CGPoint(x: end.x, y: end.y - 6)); line.addLine(to: CGPoint(x: end.x, y: end.y + 6))
        }
        context.stroke(line, with: .color(Theme.fill), style: StrokeStyle(lineWidth: 4, lineCap: .round))
        plate(context, text, at: CGPoint(x: (from.x + to.x) / 2, y: from.y))
    }

    /// `quiet` — размер, который посчитан сам, а не вписан.
    @discardableResult
    private func plate(_ context: GraphicsContext, _ text: String, at point: CGPoint, quiet: Bool = false, draws: Bool = true) -> CGRect {
        let label = context.resolve(Text(verbatim: text).font(.footnote.weight(.semibold)).foregroundStyle(quiet ? Theme.ink : Theme.onAccent))
        let size = label.measure(in: CGSize(width: 240, height: 40))
        let box = CGRect(x: point.x - size.width / 2 - 9, y: point.y - size.height / 2 - 4, width: size.width + 18, height: size.height + 8)
        guard draws else { return box }
        context.fill(Path(roundedRect: box, cornerRadius: 9, style: .continuous), with: .color(quiet ? Theme.panel : Theme.fill))
        context.draw(label, at: point, anchor: .center)
        return box
    }
}
