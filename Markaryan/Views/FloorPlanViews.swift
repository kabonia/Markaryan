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
    /// Буквы стен — для человека: те же, что на чертеже обмера. Номера остаются картинкам для ИИ.
    var wallLetters = false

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
                let zoneColors = [IconPalette.orange, .blue, .green, .violet, .pink, .teal].map(\.deep)
                for (index, zone) in proposal.zones.enumerated() {
                    let rect = CGRect(origin: pt(zone.x - zone.width / 2, zone.y - zone.depth / 2), size: CGSize(width: CGFloat(zone.width) * scale, height: CGFloat(zone.depth) * scale))
                    let color = zoneColors[index % zoneColors.count]
                    context.fill(Path(roundedRect: rect, cornerRadius: 6), with: .color(color.opacity(0.10)))
                    context.stroke(Path(roundedRect: rect, cornerRadius: 6), with: .color(color.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    if !compact, Self.fits(zone.name, in: rect.size) {
                        context.draw(Text(verbatim: zone.name).font(Self.label).foregroundColor(color.opacity(0.9)), at: CGPoint(x: rect.minX + 4, y: rect.minY + 3), anchor: .topLeading)
                    }
                }
            }
            // Scanned furniture (only when no AI concept is shown)
            if proposal == nil {
                for object in plan.objects {
                    let path = rotatedRect(center: p(object.center), width: CGFloat(object.width) * scale, depth: CGFloat(object.depth) * scale, radians: object.rotation)
                    context.fill(path, with: .color(ink.opacity(0.12)))
                    context.stroke(path, with: .color(ink.opacity(0.45)), lineWidth: 0.8)
                    let size = CGSize(width: CGFloat(object.width) * scale, height: CGFloat(object.depth) * scale)
                    if !compact, Self.fits(object.name.tr, in: size) { context.draw(Text(object.name.tr).font(Self.label).foregroundColor(ink.opacity(0.7)), at: p(object.center)) }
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
                    let size = CGSize(width: CGFloat(item.width) * scale, height: CGFloat(item.depth) * scale)
                    if !compact, Self.fits(item.name.tr, in: size) { context.draw(Text(item.name.tr).font(Self.label).foregroundColor(ink), at: pt(item.x, item.y)) }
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
                } else if gap.opening.kind == .opening || (gap.opening.kind == .door && gap.opening.door == nil && gap.innerStart.distance(to: gap.innerEnd) > 1.9) {
                    // Проём (и «дверь» без типа шире 1,9 м — портал): пунктир по линии стены — комната видна целиком.
                    var dash = Path()
                    for k in [0.0, 1.0] {
                        dash.move(to: p(gap.innerStart + gap.outward * (gap.thickness * k)))
                        dash.addLine(to: p(gap.innerEnd + gap.outward * (gap.thickness * k)))
                    }
                    context.stroke(dash, with: .color(ink.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                } else if gap.opening.kind == .door && !compact {
                    // Распашная — створка и дуга (в комнату или наружу), раздвижная и пенал — своими знаками, как на чертежах.
                    drawDoor(context, gap: gap, viewport: viewport)
                }
            }
            // Колонны и пилоны — несущие, как стены: поверх стен, тем же цветом.
            drawColumns(context, viewport: viewport)
            // Детали помещения в настоящем размере: короба и выступы, ниши, балки и короба потолка (пунктиром — выше
            // плоскости разреза), арки, ступени и подиумы, трубы и стояки, радиаторы, розетки, точки света.
            if !plan.features.isEmpty {
                PlanFeatureMarks.draw(context, features: plan.features, walls: PlanWalls.numbered(plan), scale: viewport.scale,
                                      color: wall, compact: compact) { p($0) }
            }
            // Wall lengths
            if showDimensions && !compact {
                let center = pt((b.minX + b.maxX) / 2, (b.minY + b.maxY) / 2)
                for wall in plan.walls where wall.length > 0.4 {
                    let a = p(wall.start), c = p(wall.end)
                    let mid = CGPoint(x: (a.x + c.x) / 2, y: (a.y + c.y) / 2)
                    var normal = CGPoint(x: -(c.y - a.y), y: c.x - a.x)
                    let len = max(0.001, hypot(normal.x, normal.y)); normal = CGPoint(x: normal.x / len, y: normal.y / len)
                    // Put the label outside the room.
                    let outX: CGFloat = (mid.x + normal.x - center.x) * normal.x
                    let outY: CGFloat = (mid.y + normal.y - center.y) * normal.y
                    if outX + outY < 0 { normal = CGPoint(x: -normal.x, y: -normal.y) }
                    var label = CGPoint(x: mid.x + normal.x * (wallPoints + 11), y: mid.y + normal.y * (wallPoints + 11))
                    // Подпись вдоль стены (как на чертежах): у вертикальной стены — повёрнута и не уходит за край.
                    var angle = atan2(c.y - a.y, c.x - a.x)
                    if angle > .pi / 2 { angle -= .pi } else if angle < -.pi / 2 { angle += .pi }
                    label.x = min(max(label.x, 9), size.width - 9)
                    label.y = min(max(label.y, 9), size.height - 9)
                    let length = Units.length(wall.length)
                    // Короткая стена: длина налезла бы на соседние — она есть в списке стен.
                    guard Self.fits(length, in: CGSize(width: hypot(c.x - a.x, c.y - a.y), height: 20)) else { continue }
                    let text = Text(verbatim: length).font(Self.label.monospacedDigit()).foregroundColor(dim)
                    context.drawLayer { layer in
                        layer.translateBy(x: label.x, y: label.y)
                        layer.rotate(by: .radians(angle))
                        layer.draw(text, at: .zero)
                    }
                }
            }
            if (wallNumbers || wallLetters) && !compact {
                let names = wallLetters ? WallNames(plan) : nil
                for wall in PlanWalls.numbered(plan) {
                    var mark = String(wall.number)
                    if let names {
                        guard let side = names.side(wall.number) else { continue }
                        mark = MaketWalls.letter(side)
                    }
                    let center = p(wall.point(wall.length / 2, offset: 0.32))
                    context.fill(Path(ellipseIn: CGRect(x: center.x - 10, y: center.y - 10, width: 20, height: 20)), with: .color(self.wall))
                    context.draw(Text(verbatim: mark).font(.system(size: 13, weight: .bold)).foregroundColor(paper), at: center)
                }
            }
        }
        .accessibilityLabel("План помещения: площадь \(CalculationEngine.format((plan.netFloorArea * 10).rounded() / 10)) квадратных метров")
    }

    /// Мельче 13 на экране не пишем: имя, которое не помещается целиком, есть в списке рядом с планом.
    private static let label = Font.system(size: 13, weight: .semibold)
    private static func fits(_ text: String, in size: CGSize) -> Bool { size.width >= CGFloat(text.count) * 7.4 + 6 && size.height >= 17 }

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
        case "sofa": return Color(red: 0.66, green: 0.68, blue: 0.71)
        case "bed": return Color(red: 0.76, green: 0.74, blue: 0.70)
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

/// «Все размеры»: пол, потолок, стены, проёмы и отделка — числами; стены — теми же буквами, что на макете, и открываются.
/// Мастеру — одним сообщением. Здесь размеры читают, правят их в «Изменить размеры» (`PlanEditorView`).
struct PlanMeasurementsView: View {
    let plan: FloorPlan
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @State private var editing = false

    /// Комната, как она сохранена сейчас: после правки цифры здесь уже новые.
    private var fresh: FloorPlan { store.floorPlans.first { $0.id == plan.id } ?? plan }

    var body: some View { page(fresh) }

    private func page(_ plan: FloorPlan) -> some View {
        let rows = PlanMeasurements.list(plan)
        let groups = rows.reduce(into: [String]()) { if !$0.contains($1.group) { $0.append($1.group) } }
        let windows = plan.windows.count, doors = plan.doorLeaves.count
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                RoomNumbers(items: [
                    .init(value: "\(PlanWalls.numbered(plan).count)", label: "стены".tr, spoken: String(format: "Стены: %lld".tr, PlanWalls.numbered(plan).count)),
                    .init(value: "\(windows)", label: "окна".tr, spoken: String(format: "Окна: %lld".tr, windows)),
                    .init(value: "\(doors)", label: "двери".tr, spoken: String(format: "Двери: %lld".tr, doors)),
                ])
                sides(plan)
                ForEach(groups, id: \.self) { group in
                    MeasurementGroupCard(title: group, rows: rows.filter { $0.group == group })
                }
                MaketActionGroup {
                    PlaceRow(.materialsRoom(plan.id), "shippingbox", "Сколько купить", "плитка, краска, клей и всё к ним — по этим размерам", clip: "bag", last: true)
                }
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground()
        .maketPinned {
            MaketButtonRow {
                ShareLink(item: Self.shareText(plan)) { MaketButtonFace(title: "Отправить размеры", icon: "paperplane") }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                MaketButton(title: "Изменить", icon: "pencil", primary: false, fill: true) { editing = true }
                    .accessibilityHint(Text("Изменить размеры"))
            }
        }
        // Своя цепочка мест: «Сколько купить» из правки ляжет в этом же окне, а не под ним.
        .sheet(isPresented: $editing) { NavigationStack { PlaceStep { PlanEditorView(planID: plan.id) } } }
        .navigationTitle("Все размеры").helperScreen("Все размеры")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Чертёж с буквами и стены списком: касание открывает стену.
    @ViewBuilder private func sides(_ plan: FloorPlan) -> some View {
        let walls = RoomWalls.list(plan)
        if !walls.isEmpty {
            DesignBlock(title: "Стены") {
                FloorPlanCanvas(plan: plan, wallLetters: true)
                    .aspectRatio(max(0.7, min(1.6, plan.width / max(0.5, plan.depth))), contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                ForEach(walls) { wall in
                    Button { Haptics.tap(); open(.wall(plan.id, wall.index)) } label: {
                        HStack(spacing: 10) {
                            Text(MaketWalls.title(wall.index)).font(.headline).foregroundStyle(Theme.ink)
                            Text(wall.mark.title.tr).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
                            Spacer(minLength: 8)
                            Text(verbatim: Units.length(wall.length)).font(.headline).monospacedDigit().foregroundStyle(Theme.ink)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint).accessibilityHidden(true)
                        }
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    /// Стены теми же буквами, что на чертеже; одинаковых имён (перегородок) может быть несколько.
    private static func walls(_ plan: FloorPlan) -> [PlanMeasurement] {
        let names = WallNames(plan)
        var partitions = 0
        return PlanWalls.numbered(plan).map { wall in
            var title = names.name(wall.number)
            if names.side(wall.number) == nil {
                partitions += 1
                if partitions > 1 { title += " \(partitions)" }
            }
            return PlanMeasurement(group: "По стенам", title: title, value: wall.length, unit: "м")
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// «4,41 м», «18,40 м²»; в футах и дюймах — тоже.
    static func text(_ row: PlanMeasurement) -> String {
        switch row.unit {
        case "м": return Units.length(row.value)
        case "м²": return Units.area(row.value, digits: 2)
        case "м³": return Units.volume(row.value)
        default:
            let digits = row.unit == "кг" ? 1 : 100.0
            return CalculationEngine.format((row.value * digits).rounded() / digits) + " " + row.unit.tr
        }
    }

    static func shareText(_ plan: FloorPlan) -> String {
        var lines = ["ОБМЕРЫ".tr + " · " + plan.name.tr]
        var group = ""
        for row in PlanMeasurements.list(plan) + walls(plan) {
            if row.group != group { group = row.group; lines += ["", group.tr.uppercased()] }
            lines.append("\(row.title.tr): \(text(row))")
        }
        lines += ["", String(format: "Скан и обмеры — приложение %@. Перед закупкой перепроверьте ключевые размеры рулеткой.".tr, Brand.name)]
        return lines.joined(separator: "\n")
    }
}

/// Одна группа «Всех размеров»: «Пол и потолок», «Стены», «Проёмы»…
struct MeasurementGroupCard: View {
    let title: String
    let rows: [PlanMeasurement]

    var body: some View {
        DesignBlock(title: title) {
            ForEach(rows) { row in
                HStack(alignment: .firstTextBaseline) {
                    Text(row.title.tr).font(.subheadline).foregroundStyle(Theme.inkSecondary)
                    Spacer(minLength: 8)
                    Text(PlanMeasurementsView.text(row)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                }
                .accessibilityElement(children: .combine)
                if row.id != rows.last?.id { Divider().overlay(Theme.hairline) }
            }
        }
    }
}

struct PlanStat: View {
    let value: String
    let title: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.headline.weight(.heavy)).monospacedDigit().foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.7)
                .contentTransition(.numericText())
            Text(title.tr).font(.footnote.weight(.medium)).foregroundStyle(Theme.muted).lineLimit(2).minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(12).softCard(radius: 16)
    }
}

extension FloorPlanCanvas {
    /// Дверь знаком `DoorGlyph` (тот же, что в студии и на чертежах): створка и дуга открывания, раздвижное полотно
    /// со стрелкой, пенал штрихом в стене; входная — толще.
    func drawDoor(_ context: GraphicsContext, gap: WallBody.Gap, viewport: PlanViewport) {
        for part in DoorGlyph.parts(gap) {
            var path = Path()
            path.addLines(part.points.map { point -> CGPoint in
                let s = viewport.screen(point)
                return CGPoint(x: s.x, y: s.y)
            })
            switch part.stroke {
            case .leaf: context.stroke(path, with: .color(Theme.paperAccent), lineWidth: 1.2)
            case .heavyLeaf: context.stroke(path, with: .color(Theme.paperAccent), lineWidth: 1.8)
            case .swing: context.stroke(path, with: .color(Theme.paperAccent.opacity(0.7)), style: StrokeStyle(lineWidth: 0.8, dash: [3, 2]))
            case .slide: context.stroke(path, with: .color(Theme.paperAccent), lineWidth: 2)
            case .arrow: context.stroke(path, with: .color(Theme.paperAccent.opacity(0.8)), lineWidth: 0.8)
            case .pocket: context.stroke(path, with: .color(Theme.paperAccent.opacity(0.8)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
        }
    }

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
        let size = 18.0
        let circle = CGRect(x: right - size / 2, y: top - size / 2, width: size, height: size)
        context.fill(Path(ellipseIn: circle), with: .color(Self.checkAmber))
        context.stroke(Path(ellipseIn: circle), with: .color(paper), lineWidth: 1.2)
        let mark = Text(verbatim: "?").font(.system(size: 13, weight: .heavy)).foregroundColor(ink)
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
