import SwiftUI

/// The whole apartment from above: every room where the scan saw it, partitions and doors once, room numbers.
struct ApartmentCanvas: View {
    let layout: ApartmentLayout
    var compact = false

    private let paper = Theme.paper
    private let ink = Theme.paperInk
    private let floorTint = Theme.rgb(0xE9E8E4)

    static func margin(compact: Bool) -> Double { compact ? 8 : 30 }

    var body: some View {
        let bodies = layout.wallBodies()
        let doorIDs = Set(layout.doors.map(\.door.id))
        return Canvas { context, size in
            let viewport = PlanViewport(bounds: layout.bounds, width: Double(size.width), height: Double(size.height), margin: Self.margin(compact: compact))
            func p(_ point: PlanPoint) -> CGPoint { let s = viewport.screen(point); return CGPoint(x: s.x, y: s.y) }
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(paper))
            for room in layout.rooms {
                var floor = Path()
                floor.addLines(room.plan.outline.map(p)); floor.closeSubpath()
                context.fill(floor, with: .color(floorTint))
            }
            var walls = Path()
            for piece in bodies.flatMap(\.pieces) { walls.addLines(piece.polygon.map(p)); walls.closeSubpath() }
            context.fill(walls, with: .color(ink))
            for gap in bodies.flatMap(\.gaps) {
                if gap.opening.kind == .window {
                    var glass = Path()
                    glass.move(to: p(gap.innerStart + gap.outward * (gap.thickness / 2)))
                    glass.addLine(to: p(gap.innerEnd + gap.outward * (gap.thickness / 2)))
                    context.stroke(glass, with: .color(Color(red: 0.25, green: 0.55, blue: 0.85)), lineWidth: compact ? 1 : 2)
                } else if gap.opening.kind == .door && !compact && doorIDs.contains(gap.opening.id) {
                    let hinge = gap.innerStart.distance(to: gap.opening.start) <= gap.innerEnd.distance(to: gap.opening.start) ? gap.innerStart : gap.innerEnd
                    let latch = hinge == gap.innerStart ? gap.innerEnd : gap.innerStart
                    var leaf = Path()
                    leaf.move(to: p(hinge)); leaf.addLine(to: p(hinge + gap.outward * -hinge.distance(to: latch)))
                    context.stroke(leaf, with: .color(Theme.paperAccent), lineWidth: 1.2)
                }
            }
            guard !compact else { return }
            for room in layout.rooms { label(room, context, at: p(room.labelPoint), scale: viewport.scale) }
        }
        .accessibilityLabel(accessibilitySummary)
    }

    /// Номер — всегда; имя и площадь — только если помещаются в комнату целиком: остальное есть в списке рядом с планом.
    private func label(_ room: ApartmentLayout.Room, _ context: GraphicsContext, at center: CGPoint, scale: Double) {
        let name = room.name.tr, area = Units.area(room.area)
        let named = room.fits(width: Double(max(name.count, area.count)) * 7.6, height: 62, scale: scale)
        let number = CGPoint(x: center.x, y: named ? center.y - 18 : center.y)
        context.fill(Path(ellipseIn: CGRect(x: number.x - 13, y: number.y - 13, width: 26, height: 26)), with: .color(ink))
        context.draw(Text(verbatim: "\(room.number)").font(.system(size: 13, weight: .semibold)).foregroundColor(paper), at: number)
        guard named else { return }
        context.draw(Text(verbatim: name).font(.system(size: 13, weight: .semibold)).foregroundColor(ink), at: CGPoint(x: center.x, y: center.y + 6))
        context.draw(Text(verbatim: area).font(.system(size: 13).monospacedDigit()).foregroundColor(ink.opacity(0.75)), at: CGPoint(x: center.x, y: center.y + 23))
    }

    /// «План квартиры: 1 комната, 12,5 квадратного метра» — русские формы по числу; на других языках — ключ каталога.
    private var accessibilitySummary: String {
        let count = layout.rooms.count
        let area = (layout.area * 10).rounded() / 10
        let areaText = CalculationEngine.format(area)
        guard AppLanguage.isRussian else {
            return String(format: "План квартиры: %lld комнат, %@ квадратных метров".tr, count, areaText)
        }
        let meters: String
        if !area.isFinite || area != area.rounded() {
            meters = "квадратного метра"
        } else {
            meters = ShoppingText.plural(Int(area), "квадратный метр", "квадратных метра", "квадратных метров")
        }
        return "План квартиры: " + PlanCounts.rooms(count) + ", " + areaText + " " + meters
    }
}
