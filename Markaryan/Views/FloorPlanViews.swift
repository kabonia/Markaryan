import SwiftUI
import QuickLook
import Photos

// MARK: - Top-down plan drawing

/// Architectural top view: floor, walls, windows, doors with swing arcs, wall lengths, columns and pilasters,
/// scanned furniture and (optionally) the AI concept with zones and furniture.
struct FloorPlanCanvas: View {
    let plan: FloorPlan
    var proposal: DesignProposal?
    var showDimensions = true
    var compact = false
    /// Wall numbers in circles (the picture sent to the AI: «стена 2» in its answer is the wall marked 2 here).
    var wallNumbers = false

    // Светлая палитра плана: белая бумага, тёплый светлый пол, графитовые стены #34373C, подписи цвета ink, размеры — muted.
    private let paper = Color(red: 0.984, green: 0.984, blue: 0.988)
    private let ink = Color(red: 0.078, green: 0.086, blue: 0.102)
    private let wall = Color(red: 0.204, green: 0.216, blue: 0.235)
    private let dim = Color(red: 0.42, green: 0.435, blue: 0.47)
    private let floorTone = Color(red: 0.949, green: 0.914, blue: 0.859)

    /// Space around the plan inside the canvas (the editors use the same to hit what is drawn).
    static func margin(compact: Bool) -> Double { compact ? 10 : 34 }

    var body: some View {
        let proposal = self.proposal?.placed(in: plan)
        return Canvas { context, size in
            let b = plan.bounds
            let viewport = PlanViewport(plan: plan, width: Double(size.width), height: Double(size.height), margin: Self.margin(compact: compact))
            let scale = CGFloat(viewport.scale)
            func p(_ point: PlanPoint) -> CGPoint { let s = viewport.screen(point); return CGPoint(x: s.x, y: s.y) }
            func pt(_ x: Double, _ y: Double) -> CGPoint { p(PlanPoint(x: x, y: y)) }

            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(paper))
            // Floor
            let outline = plan.floorPolygon.count >= 3 ? plan.floorPolygon : [PlanPoint(x: b.minX, y: b.minY), PlanPoint(x: b.maxX, y: b.minY), PlanPoint(x: b.maxX, y: b.maxY), PlanPoint(x: b.minX, y: b.maxY)]
            var floor = Path(); floor.addLines(outline.map(p)); floor.closeSubpath()
            context.fill(floor, with: .color(floorTone))
            // Grid 1 m
            if !compact {
                var grid = Path()
                var x = (b.minX).rounded(.down)
                while x <= b.maxX { grid.move(to: pt(x, b.minY)); grid.addLine(to: pt(x, b.maxY)); x += 1 }
                var y = (b.minY).rounded(.down)
                while y <= b.maxY { grid.move(to: pt(b.minX, y)); grid.addLine(to: pt(b.maxX, y)); y += 1 }
                context.stroke(grid, with: .color(ink.opacity(0.06)), lineWidth: 0.5)
            }
            // AI zones
            if let proposal {
                let zoneColors: [Color] = [.orange, .blue, .green, .purple, .pink, .teal]
                for (index, zone) in proposal.zones.enumerated() {
                    let rect = CGRect(origin: pt(zone.x - zone.width / 2, zone.y - zone.depth / 2), size: CGSize(width: CGFloat(zone.width) * scale, height: CGFloat(zone.depth) * scale))
                    let color = zoneColors[index % zoneColors.count]
                    context.fill(Path(roundedRect: rect, cornerRadius: 6), with: .color(color.opacity(0.10)))
                    context.stroke(Path(roundedRect: rect, cornerRadius: 6), with: .color(color.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    if !compact { context.draw(Text(zone.name.uppercased()).font(.system(size: 8, weight: .bold)).foregroundColor(color.opacity(0.9)), at: CGPoint(x: rect.minX + 4, y: rect.minY + 4), anchor: .topLeading) }
                }
            }
            // Scanned furniture (only when no AI concept is shown)
            if proposal == nil {
                for object in plan.objects {
                    let path = rotatedRect(center: p(object.center), width: CGFloat(object.width) * scale, depth: CGFloat(object.depth) * scale, radians: object.rotation)
                    context.fill(path, with: .color(ink.opacity(0.12)))
                    context.stroke(path, with: .color(ink.opacity(0.45)), lineWidth: 0.8)
                    if !compact { context.draw(Text(object.name.tr).font(.system(size: 7.5)).foregroundColor(ink.opacity(0.7)), at: p(object.center)) }
                }
            }
            // AI furniture
            if let proposal {
                for item in proposal.furniture {
                    let path = rotatedRect(center: pt(item.x, item.y), width: CGFloat(item.width) * scale, depth: CGFloat(item.depth) * scale, radians: item.rotation * .pi / 180)
                    let color = FurnitureStyle.color(item.model)
                    context.fill(path, with: .color(color.opacity(0.85)))
                    context.stroke(path, with: .color(ink.opacity(0.55)), lineWidth: 0.8)
                    if item.model == "stairs" { context.stroke(stairs(item, pt: pt, scale: scale), with: .color(ink.opacity(0.7)), lineWidth: 0.7) }
                    if !compact && min(item.width, item.depth) * Double(scale) > 18 {
                        context.draw(Text(item.name.tr).font(.system(size: 7.5, weight: .semibold)).foregroundColor(ink), at: pt(item.x, item.y))
                    }
                }
            }
            // Walls: one closed contour outward from the scanned line, the same as on the drawings and in 3D.
            let body = WallBody(plan: plan, thickness: max(WallBody.standardThickness, Double((compact ? 2.5 : 4) / max(scale, 0.001))))
            let wallPoints = CGFloat(body.thickness) * scale
            var walls = Path()
            for piece in body.pieces { walls.addLines(piece.polygon.map(p)); walls.closeSubpath() }
            context.fill(walls, with: .color(wall))
            for gap in body.gaps {
                if gap.opening.kind == .window {
                    // Window: frame lines on both faces, the glass in the middle of the wall.
                    var frame = Path()
                    for k in [0.0, 1.0] {
                        frame.move(to: p(gap.innerStart + gap.outward * (gap.thickness * k)))
                        frame.addLine(to: p(gap.innerEnd + gap.outward * (gap.thickness * k)))
                    }
                    context.stroke(frame, with: .color(wall), lineWidth: 1)
                    var glass = Path()
                    glass.move(to: p(gap.innerStart + gap.outward * (gap.thickness / 2)))
                    glass.addLine(to: p(gap.innerEnd + gap.outward * (gap.thickness / 2)))
                    context.stroke(glass, with: .color(Color(red: 0.36, green: 0.62, blue: 0.92)), lineWidth: 2)
                } else if gap.opening.kind == .opening || (gap.opening.kind == .door && gap.innerStart.distance(to: gap.innerEnd) > 1.9) {
                    // Проём (и «дверь» шире 1,9 м — портал или раздвижная): пунктир по линии стены — комната видна целиком.
                    var dash = Path()
                    for k in [0.0, 1.0] {
                        dash.move(to: p(gap.innerStart + gap.outward * (gap.thickness * k)))
                        dash.addLine(to: p(gap.innerEnd + gap.outward * (gap.thickness * k)))
                    }
                    context.stroke(dash, with: .color(ink.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                } else if gap.opening.kind == .door && !compact {
                    // Leaf opens into the room from the hinge at the start of the door — the same as on the drawings and in 3D.
                    let hinge = gap.innerStart.distance(to: gap.opening.start) <= gap.innerEnd.distance(to: gap.opening.start) ? gap.innerStart : gap.innerEnd
                    let latch = hinge == gap.innerStart ? gap.innerEnd : gap.innerStart
                    // Створка не шире 1 м (скан мог захватить наличник); 1,3–1,9 м — две створки.
                    let span = hinge.distance(to: latch)
                    let double = span > 1.3
                    let leafLength = double ? span / 2 : min(1.0, span)
                    let latchPoint = double || span <= 1.0 ? (double ? hinge + (latch - hinge) * 0.5 : latch) : hinge + (latch - hinge) * (leafLength / span)
                    let a = p(hinge), c = p(latchPoint)
                    let leafEnd = p(hinge + gap.outward * -leafLength)
                    let radius = hypot(c.x - a.x, c.y - a.y)
                    let start = atan2(c.y - a.y, c.x - a.x), finish = atan2(leafEnd.y - a.y, leafEnd.x - a.x)
                    var sweep = finish - start
                    if sweep > .pi { sweep -= 2 * .pi } else if sweep < -.pi { sweep += 2 * .pi }
                    var leaf = Path(); leaf.move(to: a); leaf.addLine(to: leafEnd)
                    var arc = Path()
                    arc.addLines((0...16).map { step in
                        let angle = start + sweep * CGFloat(step) / 16
                        return CGPoint(x: a.x + cos(angle) * radius, y: a.y + sin(angle) * radius)
                    })
                    context.stroke(leaf, with: .color(Theme.paperAccent), lineWidth: 1.2)
                    context.stroke(arc, with: .color(Theme.paperAccent.opacity(0.7)), style: StrokeStyle(lineWidth: 0.8, dash: [3, 2]))
                    if double {
                        // Вторая створка — зеркально от другого края.
                        let a2 = p(latch), leafEnd2 = p(latch + gap.outward * -leafLength)
                        let start2 = atan2(c.y - a2.y, c.x - a2.x), finish2 = atan2(leafEnd2.y - a2.y, leafEnd2.x - a2.x)
                        var sweep2 = finish2 - start2
                        if sweep2 > .pi { sweep2 -= 2 * .pi } else if sweep2 < -.pi { sweep2 += 2 * .pi }
                        var leaf2 = Path(); leaf2.move(to: a2); leaf2.addLine(to: leafEnd2)
                        var arc2 = Path()
                        arc2.addLines((0...16).map { step in
                            let angle = start2 + sweep2 * CGFloat(step) / 16
                            return CGPoint(x: a2.x + cos(angle) * radius, y: a2.y + sin(angle) * radius)
                        })
                        context.stroke(leaf2, with: .color(Theme.paperAccent), lineWidth: 1.2)
                        context.stroke(arc2, with: .color(Theme.paperAccent.opacity(0.7)), style: StrokeStyle(lineWidth: 0.8, dash: [3, 2]))
                    }
                }
            }
            // Колонны и пилоны — несущие, как стены: поверх стен, тем же цветом.
            drawColumns(context, viewport: viewport)
            // Wall lengths
            if showDimensions && !compact {
                let center = pt((b.minX + b.maxX) / 2, (b.minY + b.maxY) / 2)
                for wall in plan.walls where wall.length > 0.4 {
                    let a = p(wall.start), c = p(wall.end)
                    let mid = CGPoint(x: (a.x + c.x) / 2, y: (a.y + c.y) / 2)
                    var normal = CGPoint(x: -(c.y - a.y), y: c.x - a.x)
                    let len = max(0.001, hypot(normal.x, normal.y)); normal = CGPoint(x: normal.x / len, y: normal.y / len)
                    // Put the label outside the room.
                    if (mid.x + normal.x - center.x) * normal.x + (mid.y + normal.y - center.y) * normal.y < 0 { normal = CGPoint(x: -normal.x, y: -normal.y) }
                    var label = CGPoint(x: mid.x + normal.x * (wallPoints + 9), y: mid.y + normal.y * (wallPoints + 9))
                    // Подпись вдоль стены (как на чертежах): у вертикальной стены — повёрнута и не уходит за край.
                    var angle = atan2(c.y - a.y, c.x - a.x)
                    if angle > .pi / 2 { angle -= .pi } else if angle < -.pi / 2 { angle += .pi }
                    label.x = min(max(label.x, 7), size.width - 7)
                    label.y = min(max(label.y, 7), size.height - 7)
                    let text = Text(String(format: "%.2f м", wall.length).replacingOccurrences(of: ".", with: ",")).font(.system(size: 9, weight: .semibold).monospacedDigit()).foregroundColor(dim)
                    context.drawLayer { layer in
                        layer.translateBy(x: label.x, y: label.y)
                        layer.rotate(by: .radians(angle))
                        layer.draw(text, at: .zero)
                    }
                }
            }
            if wallNumbers && !compact {
                for wall in PlanWalls.numbered(plan) {
                    let center = p(wall.point(wall.length / 2, offset: 0.32))
                    context.fill(Path(ellipseIn: CGRect(x: center.x - 10, y: center.y - 10, width: 20, height: 20)), with: .color(self.wall))
                    context.draw(Text("\(wall.number)").font(.system(size: 11, weight: .bold)).foregroundColor(paper), at: center)
                }
            }
        }
        .accessibilityLabel("План помещения: площадь \(CalculationEngine.format((plan.netFloorArea * 10).rounded() / 10)) квадратных метров")
    }

    private func rotatedRect(center: CGPoint, width: CGFloat, depth: CGFloat, radians: Double) -> Path {
        let rect = CGRect(x: -width / 2, y: -depth / 2, width: width, height: depth)
        let transform = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: CGFloat(radians))
        return Path(roundedRect: rect, cornerRadius: min(4, min(width, depth) / 4)).applying(transform)
    }
}

enum FurnitureStyle {
    static func title(_ kind: String) -> String {
        switch kind {
        case "toilet", "sink", "shower", "bathtub": return "Сантехника"
        case "washer": return "Техника"
        case "mirror", "towel", "accessory": return "Аксессуары"
        case "boiler": return "Инженерное оборудование"
        case "pendant", "sconce", "floorlamp", "hiddenlight": return "Освещение"
        case "sofa": return "Мягкая мебель"
        case "bed": return "Спальное место"
        case "table", "desk": return "Столы"
        case "chair": return "Стулья и кресла"
        case "storage": return "Системы хранения"
        case "kitchen": return "Кухня"
        case "appliance": return "Техника"
        case "bath": return "Сантехника"
        case "plant": return "Озеленение"
        case "light": return "Освещение"
        case "tv": return "ТВ‑зона"
        default: return "Декор"
        }
    }

    static func color(_ kind: String) -> Color {
        switch kind {
        case "toilet", "sink", "shower", "bathtub": return Color(red: 0.62, green: 0.80, blue: 0.84)
        case "washer", "boiler": return Color(red: 0.62, green: 0.70, blue: 0.80)
        case "mirror", "towel", "accessory": return Color(red: 0.78, green: 0.80, blue: 0.82)
        case "pendant", "sconce", "floorlamp", "hiddenlight", "light": return Color(red: 0.95, green: 0.82, blue: 0.45)
        case "sofa": return Color(red: 0.55, green: 0.66, blue: 0.62)
        case "bed": return Color(red: 0.72, green: 0.66, blue: 0.80)
        case "table", "desk": return Color(red: 0.80, green: 0.66, blue: 0.48)
        case "chair": return Color(red: 0.86, green: 0.76, blue: 0.62)
        case "storage": return Color(red: 0.70, green: 0.62, blue: 0.55)
        case "kitchen", "appliance": return Color(red: 0.62, green: 0.70, blue: 0.80)
        case "bath": return Color(red: 0.62, green: 0.80, blue: 0.84)
        case "plant": return Color(red: 0.55, green: 0.76, blue: 0.48)
        case "tv": return Color(red: 0.35, green: 0.37, blue: 0.40)
        default: return Color(red: 0.84, green: 0.80, blue: 0.74)
        }
    }
}

extension Color {
    /// "#RRGGBB" → Color (used for the AI palette).
    init?(hex: String) {
        let clean = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# ")).uppercased()
        guard clean.count == 6, let value = UInt32(clean, radix: 16) else { return nil }
        self.init(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}

// MARK: - Design tab: scan → room → measurements → design → result

/// «Все обмеры»: every number of the room from the scan — floor and ceiling, walls, openings, finishing
/// quantities, wall by wall — the calculators with these sizes and the list as text to send.
struct PlanMeasurementsView: View {
    let plan: FloorPlan

    var body: some View {
        let rows = PlanMeasurements.list(plan)
        let groups = rows.reduce(into: [String]()) { if !$0.contains($1.group) { $0.append($1.group) } }
        let walls = PlanMeasurements.walls(plan)
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    PlanStat(value: "\(PlanWalls.numbered(plan).count)", title: "Стены")
                    PlanStat(value: "\(plan.windows.count)", title: "Окна")
                    PlanStat(value: "\(plan.doors.count)", title: "Двери")
                }
                ForEach(groups, id: \.self) { group in
                    MeasurementGroupCard(title: group, rows: rows.filter { $0.group == group })
                }
                if !walls.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("ПО СТЕНАМ").font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.muted)
                        FloorPlanCanvas(plan: plan, wallNumbers: true)
                            .aspectRatio(max(0.7, min(1.6, plan.width / max(0.5, plan.depth))), contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                            ForEach(walls) { wall in PlanStat(value: Self.text(wall), title: wall.title) }
                        }
                    }
                    .padding(16).panelCard(20)
                }
                NavigationLink { PlanMaterialsView(plan: plan) } label: {
                    AppTabRow(icon: "function", title: "Посчитать материалы", subtitle: "Плитка, стяжка, штукатурка, краска, гипсокартон — по размерам скана")
                }
                .buttonStyle(PremiumCardPressStyle())
                ShareLink(item: Self.shareText(plan)) { SecondaryActionLabel(title: "Отправить обмеры текстом", icon: "square.and.arrow.up") }
                    .buttonStyle(PremiumPressStyle())
            }
            .padding(20)
        }
        .background(Theme.background)
        .navigationTitle("Все обмеры").helperScreen("Все обмеры")
        .navigationBarTitleDisplayMode(.inline)
    }

    static func text(_ row: PlanMeasurement) -> String {
        let digits = row.unit == "кг" ? 1 : 100.0
        return "\(CalculationEngine.format((row.value * digits).rounded() / digits)) \(row.unit)"
    }

    static func shareText(_ plan: FloorPlan) -> String {
        var lines = ["ОБМЕРЫ · \(plan.name)"]
        var group = ""
        for row in PlanMeasurements.list(plan) + PlanMeasurements.walls(plan) {
            if row.group != group { group = row.group; lines += ["", group.uppercased()] }
            lines.append("\(row.title): \(text(row))")
        }
        lines += ["", "Скан и обмеры — приложение \(Brand.name). Перед закупкой перепроверьте ключевые размеры рулеткой."]
        return lines.joined(separator: "\n")
    }
}

struct PlanMaterialsView: View {
    let plan: FloorPlan

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Размеры уже подставлены из плана: пол \(format(plan.netFloorArea)) м², стены \(format(plan.perimeter * plan.ceilingHeight)) м², окна и двери \(format(plan.openingsArea)) м².")
                    .font(.footnote).foregroundStyle(Theme.muted)
                ForEach(Array(PlanMaterials.calculations(plan).enumerated()), id: \.element.id) { index, item in
                    NavigationLink {
                        CalculatorView(kind: item.kind, initialValues: item.values, measurementNote: "Размеры взяты из плана комнаты. Перепроверьте их перед закупкой.")
                    } label: {
                        HStack(spacing: 12) {
                            GradientIconTile(item.kind.icon, palette: IconPalette.cycle(index), size: 40)
                            Text(item.title.tr).font(.cardTitleSmall).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.faint)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                        .softCard(radius: 18)
                    }
                    .buttonStyle(PremiumCardPressStyle())
                    .appearStagger(index: index)
                }
                InfoNote(text: "Перед закупкой перепроверьте ключевые размеры рулеткой.")
            }
            .padding(20)
            .readableWidth()
        }
        .background(Theme.background)
        .navigationTitle("Материалы и смета").helperScreen("Материалы и смета")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func format(_ value: Double) -> String { CalculationEngine.format((value * 10).rounded() / 10) }
}

extension FloorPlanCanvas {
    /// Янтарный «?» у колонны, размер которой скан видел не со всех сторон.
    private static let checkAmber = Color(red: 0.96, green: 0.72, blue: 0.25)

    /// Колонны и пилоны: залиты цветом стен, круглая — кругом. В крупном плане рядом — мелкий размер в сантиметрах
    /// («40×40», «⌀30») со стороны комнаты, а у колонны, которую стоит сверить рулеткой, — янтарный кружок «?».
    func drawColumns(_ context: GraphicsContext, viewport: PlanViewport) {
        for column in plan.columns {
            context.fill(columnPath(column, viewport: viewport), with: .color(wall))
            guard !compact else { continue }
            let direction = columnLabelDirection(column)
            let reach = columnReach(column, along: direction)
            let edge = viewport.screen(column.center + direction * reach)
            let gap = 3.0
            let at = CGPoint(x: edge.x + direction.x * gap, y: edge.y + direction.y * gap)
            let label = Text(Self.columnSize(column)).font(.system(size: 7.5, weight: .semibold).monospacedDigit()).foregroundColor(dim)
            context.draw(label, at: at, anchor: Self.anchor(for: direction))
            if column.needsCheck { drawCheckBadge(context, column: column, viewport: viewport) }
        }
    }

    private func columnPath(_ column: PlanColumn, viewport: PlanViewport) -> Path {
        if column.shape == .round {
            let center = viewport.screen(column.center)
            let radius = column.width / 2 * viewport.scale
            return Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
        var path = Path()
        path.addLines(column.footprint.map { point -> CGPoint in
            let s = viewport.screen(point)
            return CGPoint(x: s.x, y: s.y)
        })
        path.closeSubpath()
        return path
    }

    /// Подпись — со стороны комнаты: у пилона — от стены, у отдельной колонны — снизу (у нижней стены — сверху).
    private func columnLabelDirection(_ column: PlanColumn) -> PlanPoint {
        if column.attached && column.shape == .box { return column.rect.axisY }
        let down = PlanPoint(x: 0, y: 1)
        let below = column.center + down * (columnReach(column, along: down) + 0.3)
        return plan.contains(below) ? down : PlanPoint(x: 0, y: -1)
    }

    /// Насколько колонна выступает от центра в сторону `direction` (единичный вектор), м.
    private func columnReach(_ column: PlanColumn, along direction: PlanPoint) -> Double {
        if column.shape == .round { return column.width / 2 }
        let rect = column.rect
        return abs(direction.dot(rect.axisX)) * column.width / 2 + abs(direction.dot(rect.axisY)) * column.depth / 2
    }

    /// Текст отходит от колонны: справа от неё — прижат левым краем, снизу — верхним и т. д.
    private static func anchor(for direction: PlanPoint) -> UnitPoint {
        if abs(direction.x) > abs(direction.y) { return direction.x > 0 ? .leading : .trailing }
        return direction.y > 0 ? .top : .bottom
    }

    /// «40×40» у прямоугольной, «⌀30» у круглой — сантиметрами, как меряют рулеткой.
    static func columnSize(_ column: PlanColumn) -> String {
        let width = Int((column.width * 100).rounded())
        if column.shape == .round { return "⌀\(width)" }
        return "\(width)×\(Int((column.depth * 100).rounded()))"
    }

    /// Маленький янтарный кружок «?» на правом верхнем углу колонны.
    private func drawCheckBadge(_ context: GraphicsContext, column: PlanColumn, viewport: PlanViewport) {
        let points = column.footprint.map { viewport.screen($0) }
        let right = points.map(\.x).max() ?? 0
        let top = points.map(\.y).min() ?? 0
        let size = 11.0
        let circle = CGRect(x: right - size / 2, y: top - size / 2, width: size, height: size)
        context.fill(Path(ellipseIn: circle), with: .color(Self.checkAmber))
        context.stroke(Path(ellipseIn: circle), with: .color(paper), lineWidth: 1.2)
        let mark = Text("?").font(.system(size: 8, weight: .heavy)).foregroundColor(ink)
        context.draw(mark, at: CGPoint(x: circle.midX, y: circle.midY))
    }

    /// Лестница на плане: ступени поперёк марша и стрелка вверх (к задней кромке).
    func stairs(_ item: DesignFurniture, pt: (Double, Double) -> CGPoint, scale: CGFloat) -> Path {
        let rect = item.footprint
        let steps = max(3, Int((item.depth / 0.28).rounded()))
        var path = Path()
        for k in 1..<steps {
            let offset = rect.axisY * (item.depth / 2 - item.depth * Double(k) / Double(steps))
            let a = rect.center + offset + rect.axisX * (-item.width / 2), b = rect.center + offset + rect.axisX * (item.width / 2)
            path.move(to: pt(a.x, a.y)); path.addLine(to: pt(b.x, b.y))
        }
        let start = rect.center + rect.axisY * (item.depth / 2 - 0.15), end = rect.center + rect.axisY * (-item.depth / 2 + 0.2)
        path.move(to: pt(start.x, start.y)); path.addLine(to: pt(end.x, end.y))
        let wing = rect.axisY * 0.18
        for side in [-1.0, 1.0] {
            let tip = end + wing + rect.axisX * (0.12 * side)
            path.move(to: pt(end.x, end.y)); path.addLine(to: pt(tip.x, tip.y))
        }
        return path
    }
}
