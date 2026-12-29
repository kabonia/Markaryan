import SwiftUI
import UIKit

// MARK: - Цвета слоёв

enum EngPalette {
    private static func pair(_ day: (Double, Double, Double), _ night: (Double, Double, Double)) -> Color {
        Theme.adaptive(UIColor(red: day.0, green: day.1, blue: day.2, alpha: 1), UIColor(red: night.0, green: night.1, blue: night.2, alpha: 1))
    }

    static func color(_ layer: EngLayer) -> Color {
        switch layer {
        case .power: return pair((0.84, 0.16, 0.22), (1.0, 0.45, 0.47))
        case .lighting: return pair((0.80, 0.52, 0.0), (1.0, 0.78, 0.30))
        case .lowVoltage: return pair((0.42, 0.33, 0.84), (0.70, 0.62, 1.0))
        case .coldWater: return pair((0.10, 0.40, 0.82), (0.42, 0.66, 1.0))
        case .hotWater: return pair((0.93, 0.42, 0.10), (1.0, 0.62, 0.32))
        case .sewer: return pair((0.43, 0.39, 0.35), (0.74, 0.70, 0.66))
        case .heating: return pair((0.78, 0.18, 0.50), (1.0, 0.50, 0.75))
        case .ventilation: return pair((0.0, 0.53, 0.52), (0.36, 0.84, 0.80))
        case .gas: return pair((0.72, 0.60, 0.0), (0.96, 0.84, 0.30))
        }
    }

    static func style(_ layer: EngLayer, scale: CGFloat) -> StrokeStyle {
        let w = max(1.6, min(4.5, scale * 0.035))
        switch layer {
        case .power: return StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round)
        case .lighting: return StrokeStyle(lineWidth: w * 0.9, lineCap: .round, lineJoin: .round, dash: [7, 4])
        case .lowVoltage: return StrokeStyle(lineWidth: w * 0.85, lineCap: .round, lineJoin: .round, dash: [2, 4])
        case .coldWater, .hotWater: return StrokeStyle(lineWidth: w * 1.15, lineCap: .round, lineJoin: .round)
        case .sewer: return StrokeStyle(lineWidth: w * 1.9, lineCap: .round, lineJoin: .round)
        case .heating: return StrokeStyle(lineWidth: w * 1.2, lineCap: .round, lineJoin: .round)
        case .ventilation: return StrokeStyle(lineWidth: w * 1.6, lineCap: .round, lineJoin: .round, dash: [9, 5])
        case .gas: return StrokeStyle(lineWidth: w * 1.2, lineCap: .round, lineJoin: .round, dash: [10, 3, 2, 3])
        }
    }

    static let floor = Theme.adaptive(UIColor(red: 0.95, green: 0.94, blue: 0.92, alpha: 0.92), UIColor(red: 0.16, green: 0.17, blue: 0.19, alpha: 0.92))
    static let wall = Theme.adaptive(UIColor(red: 0.20, green: 0.19, blue: 0.18, alpha: 0.86), UIColor(red: 0.86, green: 0.85, blue: 0.83, alpha: 0.86))
    static let wallFace = Theme.adaptive(UIColor(red: 0.30, green: 0.28, blue: 0.25, alpha: 0.07), UIColor(red: 0.90, green: 0.90, blue: 0.92, alpha: 0.07))
    static let window = Theme.adaptive(UIColor(red: 0.36, green: 0.62, blue: 0.86, alpha: 1), UIColor(red: 0.50, green: 0.74, blue: 0.96, alpha: 1))
}

// MARK: - Холст: план и 3D

/// Кружок у стены в режиме «Стены»: её буква; есть фото — жёлтый.
struct EngWallBadge: Hashable {
    let wall: EngWall
    let letter: String
    let photos: Int
}

/// Место выбранного и угол, от которого до него мерить.
struct EngMark: Equatable {
    let at: MEPNode
    let corner: PlanPoint?
}

/// План в экран: 2D сверху или изометрия 3D, вписано в рамку, с масштабом и сдвигом пальцами.
struct EngProjection {
    let threeD: Bool
    let turn: Double
    let center: PlanPoint
    let scale: CGFloat
    private(set) var origin: CGPoint

    init(bounds: (minX: Double, minY: Double, maxX: Double, maxY: Double), height: Double, threeD: Bool, turn: Double, frame: CGRect,
         zoom: CGFloat, pan: CGSize) {
        self.threeD = threeD
        self.turn = turn
        let center = PlanPoint(x: (bounds.minX + bounds.maxX) / 2, y: (bounds.minY + bounds.maxY) / 2)
        self.center = center
        var raws: [CGPoint] = []
        for x in [bounds.minX, bounds.maxX] {
            for y in [bounds.minY, bounds.maxY] {
                raws.append(EngProjection.raw(PlanPoint(x: x, y: y), z: 0, center: center, turn: turn, threeD: threeD))
                if threeD { raws.append(EngProjection.raw(PlanPoint(x: x, y: y), z: height, center: center, turn: turn, threeD: threeD)) }
            }
        }
        let minX = raws.map(\.x).min() ?? 0, maxX = raws.map(\.x).max() ?? 1
        let minY = raws.map(\.y).min() ?? 0, maxY = raws.map(\.y).max() ?? 1
        // План — по ширине экрана (кнопки справа лежат поверх); 3D — с запасом на поворот.
        let margin: CGFloat = threeD ? 0.92 : 0.98
        let fit = min(frame.width / max(maxX - minX, 0.5), frame.height / max(maxY - minY, 0.5)) * margin
        scale = max(4, fit * zoom)
        origin = CGPoint(x: frame.midX - (minX + maxX) / 2 * scale + pan.width, y: frame.midY - (minY + maxY) / 2 * scale + pan.height)
    }

    /// Тот же план, сдвинутый ровно настолько, чтобы точка была видна в рамке (карточка её не закрывает).
    func showing(_ point: CGPoint, in frame: CGRect) -> EngProjection {
        var moved = self
        moved.origin.x += min(max(point.x, frame.minX), max(frame.minX, frame.maxX)) - point.x
        moved.origin.y += min(max(point.y, frame.minY), max(frame.minY, frame.maxY)) - point.y
        return moved
    }

    static func raw(_ p: PlanPoint, z: Double, center: PlanPoint, turn: Double, threeD: Bool) -> CGPoint {
        let dx = p.x - center.x, dy = p.y - center.y
        guard threeD else { return CGPoint(x: dx, y: dy) }
        let c = cos(turn), s = sin(turn)
        let rx = dx * c - dy * s, ry = dx * s + dy * c
        return CGPoint(x: (rx - ry) * 0.866, y: (rx + ry) * 0.5 - z * 0.92)
    }

    func point(_ p: PlanPoint, z: Double = 0) -> CGPoint {
        let r = EngProjection.raw(p, z: threeD ? z : 0, center: center, turn: turn, threeD: threeD)
        return CGPoint(x: origin.x + r.x * scale, y: origin.y + r.y * scale)
    }

    func point(_ node: MEPNode) -> CGPoint { point(node.plan, z: node.z) }

    /// Точка плана под пальцем (только 2D).
    func world(_ s: CGPoint) -> PlanPoint {
        PlanPoint(x: Double((s.x - origin.x) / scale) + center.x, y: Double((s.y - origin.y) / scale) + center.y)
    }

    /// Глубина в 3D: больше — ближе к зрителю.
    func depth(_ p: PlanPoint) -> Double {
        let dx = p.x - center.x, dy = p.y - center.y
        let c = cos(turn), s = sin(turn)
        return (dx * c - dy * s) + (dx * s + dy * c)
    }
}

struct EngineeringCanvas: View {
    let plan: EngineeringPlan
    let level: Int
    let layers: Set<EngLayer>
    let threeD: Bool
    let selection: EngSelection?
    let mark: EngMark?
    /// Режим «Стены»: кружки у стен; пусто — он выключен.
    let walls: [EngWallBadge]
    let editing: Bool
    /// Точки, про которые спросили «где это на самом деле».
    let asked: Set<String>
    /// Ошибки проверки — метками, пока открыта «Проверка».
    let errors: [EngIssue]
    /// Комнаты, где погаснет от выбранного автомата щитка.
    var lit: Set<UUID> = []
    @Binding var viewport: EngViewport
    let insets: EdgeInsets
    /// Поля, внутри которых должно оставаться выбранное место.
    let safe: EdgeInsets
    let onSelect: (EngSelection?) -> Void
    let onMove: (String, PlanPoint) -> Void

    @GestureState private var pinch: (scale: CGFloat, at: CGPoint) = (1, .zero)
    /// Палец на плане. Гаснет и тогда, когда жест перебила система: звонок, шторка уведомлений.
    @GestureState private var held = false
    @State private var dragPan: CGSize = .zero
    @State private var dragTurn: Double = 0
    @State private var dragging: (id: String, point: CGPoint)?
    @State private var dragMode: Int = 0   // 0 — ещё не решено, 1 — сдвиг/поворот, 2 — точка

    var body: some View {
        GeometryReader { proxy in
            let projection = projection(proxy.size), frame = inner(proxy.size, insets)
            Canvas { context, _ in draw(context, projection) }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { value in tap(value.location, projection) })
                .simultaneousGesture(drag(projection).updating($held) { _, on, _ in on = true })
                .simultaneousGesture(MagnifyGesture().updating($pinch) { value, state, _ in state = (value.magnification, value.startLocation) }
                    .onEnded { value in (viewport.zoom, viewport.pan) = zoomed(value.magnification, at: value.startLocation, frame) })
                .onChange(of: held) { _, on in if !on { letGo() } }
                .accessibilityLabel(Text(threeD ? "Электрика и трубы в 3D" : "План: электрика и трубы"))
                .accessibilityChildren { spoken }
        }
    }

    /// Для VoiceOver: в режиме «Стены» — стены, иначе — точки плана.
    @ViewBuilder private var spoken: some View {
        if walls.isEmpty {
            ForEach(devices) { device in
                Button { onSelect(.device(device.id)) } label: {
                    Text(verbatim: [EngLegend.word(device.kind).tr, plan.room(device.roomID)?.name.tr ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
                }
            }
        } else {
            ForEach(walls, id: \.self) { badge in
                Button { onSelect(.wall(badge.wall)) } label: {
                    Text(verbatim: MaketWalls.title(badge.wall.side) + ", " + (plan.room(badge.wall.room)?.name.tr ?? ""))
                }
            }
        }
    }

    private func inner(_ size: CGSize, _ insets: EdgeInsets) -> CGRect {
        CGRect(x: insets.leading, y: insets.top, width: max(10, size.width - insets.leading - insets.trailing), height: max(10, size.height - insets.top - insets.bottom))
    }

    private func projection(_ size: CGSize) -> EngProjection {
        let base = makeProjection(frame: inner(size, insets))
        guard let mark else { return base }
        return base.showing(base.point(mark.at), in: inner(size, safe))
    }

    private func makeProjection(frame: CGRect) -> EngProjection {
        let rooms = plan.rooms(level: level)
        var bounds = plan.bounds(level: level)
        if let id = viewport.room, let room = rooms.first(where: { $0.id == id }) {
            let b = room.plan.bounds
            bounds = (b.minX - 0.6, b.minY - 0.6, b.maxX + 0.6, b.maxY + 0.6)
        }
        let height = rooms.map(\.ceiling).max() ?? 2.7, view = zoomed(pinch.scale, at: pinch.at, frame)
        return EngProjection(bounds: bounds, height: height, threeD: threeD, turn: viewport.turn + dragTurn, frame: frame,
                             zoom: view.zoom, pan: CGSize(width: view.pan.width + dragPan.width, height: view.pan.height + dragPan.height))
    }

    /// Масштаб и сдвиг после щипка: место между пальцами остаётся под ними.
    private func zoomed(_ scale: CGFloat, at point: CGPoint, _ frame: CGRect) -> (zoom: CGFloat, pan: CGSize) {
        let zoom = min(12, max(0.5, viewport.zoom * scale)), k = zoom / viewport.zoom
        let x = point.x - frame.midX, y = point.y - frame.midY
        return (zoom, CGSize(width: x + (viewport.pan.width - x) * k, height: y + (viewport.pan.height - y) * k))
    }

    // MARK: Жесты

    private func drag(_ projection: EngProjection) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                if dragMode == 0 {
                    if editing, let hit = movableDevice(at: value.startLocation, projection) {
                        dragMode = 2
                        dragging = (hit, value.location)
                    } else {
                        dragMode = 1
                    }
                }
                if dragMode == 2, let current = dragging {
                    dragging = (current.id, value.location)
                } else if threeD {
                    dragTurn = Double(value.translation.width) * 0.008
                } else {
                    dragPan = value.translation
                }
            }
            .onEnded { value in
                if dragMode == 2, let current = dragging {
                    onMove(current.id, projection.world(value.location))
                } else if threeD {
                    viewport.turn += Double(value.translation.width) * 0.008
                } else {
                    viewport.pan.width += value.translation.width
                    viewport.pan.height += value.translation.height
                }
                letGo()
            }
    }

    private func letGo() {
        dragTurn = 0
        dragPan = .zero
        dragging = nil
        dragMode = 0
    }

    private var devices: [EngDevice] { plan.devices(level: level).filter { layers.contains($0.layer) } }
    private var runs: [EngRun] { plan.runs(level: level).filter { layers.contains($0.layer) } }

    private func movableDevice(at location: CGPoint, _ projection: EngProjection) -> String? {
        let hit = devices.filter(\.movable).min { a, b in
            dist(projection.point(a.node), location) < dist(projection.point(b.node), location)
        }
        guard let hit, dist(projection.point(hit.node), location) < 28 else { return nil }
        return hit.id
    }

    private func dist(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    private func tap(_ location: CGPoint, _ projection: EngProjection) {
        if !walls.isEmpty {
            if let wall = wall(at: location, projection) {
                Haptics.selection()
                onSelect(.wall(wall))
            } else {
                onSelect(nil)
            }
            return
        }
        if let hit = devices.min(by: { dist(projection.point($0.node), location) < dist(projection.point($1.node), location) }),
           dist(projection.point(hit.node), location) < 26 {
            Haptics.selection()
            onSelect(.device(hit.id))
            return
        }
        var best: (id: String, d: CGFloat)?
        for run in runs {
            for (a, b) in zip(run.nodes, run.nodes.dropFirst()) {
                let d = segmentDistance(location, projection.point(a), projection.point(b))
                if d < 14, best.map({ d < $0.d }) ?? true { best = (run.id, d) }
            }
        }
        if let best {
            Haptics.selection()
            onSelect(.run(best.id))
        } else {
            onSelect(nil)
        }
    }

    private func segmentDistance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        guard len2 > 0.01 else { return dist(p, a) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
        return dist(p, CGPoint(x: a.x + dx * t, y: a.y + dy * t))
    }

    /// Стена под пальцем: кружок с буквой или сама стена — ближайшая у той комнаты, в которую попали.
    private func wall(at location: CGPoint, _ projection: EngProjection) -> EngWall? {
        let point = projection.world(location)
        var best: (wall: EngWall, gap: CGFloat)?
        for badge in walls {
            guard let room = plan.room(badge.wall.room), let place = self.place(badge.wall, projection) else { continue }
            let outline = room.outline
            let a = projection.point(outline[badge.wall.side]), b = projection.point(outline[(badge.wall.side + 1) % outline.count])
            // У общей стены двух комнат — та сторона, где палец.
            let outside: CGFloat = room.contains(point) ? 0 : 12
            let gap = min(dist(place, location), segmentDistance(location, a, b) + outside)
            if gap < 40, best.map({ gap < $0.gap }) ?? true { best = (badge.wall, gap) }
        }
        return best?.wall
    }

    /// Середина стены, чуть внутри комнаты: там кружок с буквой.
    private func place(_ wall: EngWall, _ projection: EngProjection) -> CGPoint? {
        guard let room = plan.room(wall.room), room.outline.indices.contains(wall.side) else { return nil }
        let outline = room.outline
        let a = outline[wall.side], b = outline[(wall.side + 1) % outline.count]
        let middle = (a + b) * 0.5
        let length = max(a.distance(to: b), 0.01)
        var inward = PlanPoint(x: -(b.y - a.y) / length, y: (b.x - a.x) / length)
        if !room.contains(middle + inward * 0.1) { inward = inward * -1 }
        return projection.point(middle + inward * min(0.35, Double(20 / projection.scale)))
    }

    // MARK: Рисунок

    private func draw(_ context: GraphicsContext, _ projection: EngProjection) {
        let rooms = plan.rooms(level: level)
        let ordered = threeD ? rooms.sorted { projection.depth($0.label) < projection.depth($1.label) } : rooms
        // Полы.
        for room in ordered {
            var floor = Path()
            floor.addLines(room.outline.map { projection.point($0, z: 0) })
            floor.closeSubpath()
            context.fill(floor, with: .color(EngPalette.floor))
            if lit.contains(room.id) { context.fill(floor, with: .color(Theme.accent.opacity(0.45))) }
            if !threeD { drawFurniture(room, context, projection) }
        }
        // Стены: в 2D — толстая линия с проёмами, в 3D — прозрачные грани до потолка («рентген»).
        for room in ordered {
            let outline = room.outline
            if threeD {
                for i in outline.indices {
                    let a = outline[i], b = outline[(i + 1) % outline.count]
                    var face = Path()
                    face.addLines([projection.point(a, z: 0), projection.point(b, z: 0), projection.point(b, z: room.ceiling), projection.point(a, z: room.ceiling)])
                    face.closeSubpath()
                    context.fill(face, with: .color(EngPalette.wallFace))
                    var top = Path()
                    top.move(to: projection.point(a, z: room.ceiling)); top.addLine(to: projection.point(b, z: room.ceiling))
                    top.move(to: projection.point(a, z: 0)); top.addLine(to: projection.point(a, z: room.ceiling))
                    context.stroke(top, with: .color(EngPalette.wall.opacity(0.35)), lineWidth: 0.8)
                }
                var base = Path()
                base.addLines(outline.map { projection.point($0, z: 0) })
                base.closeSubpath()
                context.stroke(base, with: .color(EngPalette.wall), lineWidth: 1.6)
            } else {
                var walls = Path()
                walls.addLines(outline.map { projection.point($0) })
                walls.closeSubpath()
                context.stroke(walls, with: .color(EngPalette.wall), style: StrokeStyle(lineWidth: max(2.5, projection.scale * 0.1), lineJoin: .miter))
                for door in room.plan.doors {
                    var gap = Path()
                    gap.move(to: projection.point(door.start)); gap.addLine(to: projection.point(door.end))
                    context.stroke(gap, with: .color(EngPalette.floor), style: StrokeStyle(lineWidth: max(3.5, projection.scale * 0.1 + 1.5)))
                }
                for window in room.plan.windows {
                    var glass = Path()
                    glass.move(to: projection.point(window.start)); glass.addLine(to: projection.point(window.end))
                    context.stroke(glass, with: .color(EngPalette.window), style: StrokeStyle(lineWidth: max(2, projection.scale * 0.05), lineCap: .butt))
                }
            }
        }
        // Трассы.
        let selectedRun: String? = { if case .run(let id)? = selection { return id }; return nil }()
        for run in runs {
            var line = Path()
            line.addLines(run.nodes.map { projection.point($0) })
            let color = EngPalette.color(run.layer)
            var style = EngPalette.style(run.layer, scale: projection.scale)
            if run.inFloor && style.dash.isEmpty { style.dash = [5, 3] }
            if run.id == selectedRun {
                context.stroke(line, with: .color(color.opacity(0.28)), style: StrokeStyle(lineWidth: style.lineWidth + 9, lineCap: .round, lineJoin: .round))
            }
            if run.paired {
                context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: style.lineWidth * 2.2, lineCap: .round, lineJoin: .round))
                context.stroke(line, with: .color(EngPalette.floor), style: StrokeStyle(lineWidth: style.lineWidth * 0.7, lineCap: .round, lineJoin: .round))
            } else {
                context.stroke(line, with: .color(run.inFloor ? color.opacity(0.75) : color), style: style)
            }
        }
        // Точки.
        let size = max(9, min(17, projection.scale * 0.16))
        let selectedDevice: String? = { if case .device(let id)? = selection { return id }; return nil }()
        for device in devices {
            var at = projection.point(device.node)
            if let dragging, dragging.id == device.id { at = dragging.point }
            EngGlyph.draw(context, device, at: at, size: size, color: EngPalette.color(device.layer))
            if device.id == selectedDevice || dragging?.id == device.id {
                let ring = Path(ellipseIn: CGRect(x: at.x - size * 1.15, y: at.y - size * 1.15, width: size * 2.3, height: size * 2.3))
                context.stroke(ring, with: .color(Theme.pick), lineWidth: 2.5)
            } else if asked.contains(device.id) {
                // Про эту точку спросили: её видно сразу.
                let ring = Path(ellipseIn: CGRect(x: at.x - size * 1.5, y: at.y - size * 1.5, width: size * 3, height: size * 3))
                context.fill(ring, with: .color(Theme.fill.opacity(0.35)))
                context.stroke(ring, with: .color(Theme.pick), lineWidth: 3)
            } else if editing && device.movable {
                let ring = Path(ellipseIn: CGRect(x: at.x - size * 0.95, y: at.y - size * 0.95, width: size * 1.9, height: size * 1.9))
                context.stroke(ring, with: .color(Theme.pick), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3]))
            }
            if device.assumed {
                context.draw(Text(verbatim: "?").font(.system(size: 13, weight: .semibold)).foregroundColor(Theme.warning),
                             at: CGPoint(x: at.x + size * 0.9, y: at.y - size * 0.9))
            }
        }
        if !threeD { drawNames(rooms, devices, context, projection, size) }
        drawIssues(context, projection)
        drawCorner(context, projection)
        drawWalls(context, projection)
    }

    /// Мебель — бледно: видно, у чего стоит розетка.
    private func drawFurniture(_ room: EngRoom, _ context: GraphicsContext, _ projection: EngProjection) {
        let color = EngPalette.wall
        for item in room.furniture {
            let turn = item.rotation * .pi / 180
            let c = cos(turn), s = sin(turn), w = item.width / 2, d = item.depth / 2
            let corners = [(-w, -d), (w, -d), (w, d), (-w, d)].map { x, y in PlanPoint(x: item.x + x * c - y * s, y: item.y + x * s + y * c) }
            var shape = Path()
            shape.addLines(corners.map { projection.point($0) })
            shape.closeSubpath()
            context.fill(shape, with: .color(color.opacity(0.05)))
            context.stroke(shape, with: .color(color.opacity(0.2)), lineWidth: 1)
        }
    }

    /// Имя комнаты — не мельче 13, на подложке поверх линий и там, где меньше закрывает точек; длинное — в две строки.
    private func drawNames(_ rooms: [EngRoom], _ devices: [EngDevice], _ context: GraphicsContext, _ projection: EngProjection, _ glyph: CGFloat) {
        let points = devices.map { projection.point($0.node) }
        for room in rooms {
            var floor = Path()
            floor.addLines(room.outline.map { projection.point($0) })
            floor.closeSubpath()
            let center = projection.point(room.label), full = room.name.tr
            let split = full.split(separator: " ", maxSplits: 1).joined(separator: "\n")
            for text in full == split ? [full] : [full, split] {
                let name = context.resolve(Text(verbatim: text).font(.footnote.weight(.semibold)).foregroundColor(Theme.inkSecondary))
                let size = name.measure(in: CGSize(width: 400, height: 60))
                let plates = [0, -16, 16, -32, 32].map { (shift: CGFloat) in
                    CGRect(x: center.x - size.width / 2 - 4, y: center.y + shift - size.height / 2 - 1, width: size.width + 8, height: size.height + 2)
                }.filter { plate in
                    [CGPoint(x: plate.minX, y: plate.minY), CGPoint(x: plate.maxX, y: plate.minY),
                     CGPoint(x: plate.minX, y: plate.maxY), CGPoint(x: plate.maxX, y: plate.maxY)].allSatisfy { floor.contains($0) }
                }
                func hidden(_ plate: CGRect) -> Int {
                    let near = plate.insetBy(dx: -glyph * 0.6, dy: -glyph * 0.6)
                    return points.filter { near.contains($0) }.count
                }
                // Пока точки двигают, имя их не закрывает.
                guard let plate = plates.min(by: { hidden($0) < hidden($1) }), !editing || hidden(plate) == 0 else { continue }
                context.fill(Path(roundedRect: plate, cornerRadius: 5), with: .color(EngPalette.floor.opacity(0.85)))
                context.draw(name, at: CGPoint(x: plate.midX, y: plate.midY), anchor: .center)
                break
            }
        }
    }

    /// Метки ошибок (на вкладке «Проверка») и выбранное место.
    private func drawIssues(_ context: GraphicsContext, _ projection: EngProjection) {
        var chosen: PlanPoint?
        if case .issue? = selection, let mark {
            chosen = mark.at.plan
            let wrong = errors.contains { $0.at?.plan == mark.at.plan }
            draw(at: projection.point(mark.at), radius: 17, color: wrong ? Theme.danger : Theme.warning, context)
        }
        for issue in errors where issue.level == level {
            guard let at = issue.at, at.plan != chosen else { continue }
            draw(at: projection.point(at), radius: 10, color: Theme.danger, context)
        }
    }

    private func draw(at p: CGPoint, radius r: CGFloat, color: Color, _ context: GraphicsContext) {
        let circle = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        context.fill(circle, with: .color(color.opacity(0.2)))
        context.stroke(circle, with: .color(color), lineWidth: 2.5)
        context.draw(Text(verbatim: "!").font(.system(size: max(13, r), weight: .semibold)).foregroundColor(color), at: p)
    }

    /// Угол, от которого мерить до выбранной точки: линия вдоль стены и точка в углу.
    private func drawCorner(_ context: GraphicsContext, _ projection: EngProjection) {
        guard !threeD, let mark, let corner = mark.corner else { return }
        let from = projection.point(corner), to = projection.point(mark.at)
        var line = Path()
        line.move(to: from); line.addLine(to: to)
        context.stroke(line, with: .color(Theme.pick), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [6, 4]))
        let dot = Path(ellipseIn: CGRect(x: from.x - 6, y: from.y - 6, width: 12, height: 12))
        context.fill(dot, with: .color(Theme.pick))
        context.stroke(dot, with: .color(EngPalette.floor), lineWidth: 2)
    }

    /// Режим «Стены»: выбранная стена жирной линией и кружки с буквами; фото уже есть — кружок жёлтый.
    private func drawWalls(_ context: GraphicsContext, _ projection: EngProjection) {
        if case .wall(let wall)? = selection, let outline = plan.room(wall.room)?.outline, outline.indices.contains(wall.side) {
            var line = Path()
            line.move(to: projection.point(outline[wall.side])); line.addLine(to: projection.point(outline[(wall.side + 1) % outline.count]))
            context.stroke(line, with: .color(Theme.pick), style: StrokeStyle(lineWidth: 7, lineCap: .round))
        }
        for badge in walls {
            guard let p = place(badge.wall, projection) else { continue }
            let circle = Path(ellipseIn: CGRect(x: p.x - 14, y: p.y - 14, width: 28, height: 28))
            context.fill(circle, with: .color(badge.photos > 0 ? Theme.fill : Theme.panel))
            context.stroke(circle, with: .color(Theme.stroke), lineWidth: 1)
            context.draw(Text(verbatim: badge.letter).font(.system(size: 14, weight: .semibold)).foregroundColor(badge.photos > 0 ? Theme.onAccent : Theme.ink), at: p)
        }
    }
}

// MARK: - Знаки точек (как условные обозначения на чертежах, ГОСТ 21.210 и 21.205 — упрощённо)

enum EngGlyph {
    static func draw(_ context: GraphicsContext, _ device: EngDevice, at p: CGPoint, size s: CGFloat, color: Color) {
        let paper = EngPalette.floor
        func circle(_ r: CGFloat) -> Path { Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)) }
        func rect(_ w: CGFloat, _ h: CGFloat) -> Path { Path(roundedRect: CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h), cornerRadius: 2) }
        switch device.kind {
        case .socket, .doubleSocket, .wetSocket, .tvBlock, .acSocket:
            context.fill(circle(s * 0.55), with: .color(paper))
            var half = Path()
            half.addArc(center: p, radius: s * 0.55, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
            half.closeSubpath()
            context.fill(half, with: .color(color))
            context.stroke(circle(s * 0.55), with: .color(color), lineWidth: 1.6)
            if device.kind == .doubleSocket || device.kind == .tvBlock {
                context.stroke(circle(s * 0.8), with: .color(color), lineWidth: 1)
            }
        case .powerSocket:
            context.fill(circle(s * 0.6), with: .color(color))
            context.stroke(circle(s * 0.8), with: .color(color), lineWidth: 1.2)
        case .switchOne, .switchTwo, .thermostat:
            context.fill(circle(s * 0.38), with: .color(color))
            var lever = Path()
            lever.move(to: p); lever.addLine(to: CGPoint(x: p.x + s * 0.55, y: p.y - s * 0.55))
            if device.kind == .switchTwo { lever.move(to: p); lever.addLine(to: CGPoint(x: p.x + s * 0.7, y: p.y - s * 0.2)) }
            context.stroke(lever, with: .color(color), lineWidth: 1.6)
        case .ceilingLight, .pendant, .wallLight:
            context.fill(circle(s * 0.55), with: .color(paper))
            context.stroke(circle(s * 0.55), with: .color(color), lineWidth: 1.6)
            var cross = Path()
            let d = s * 0.39
            cross.move(to: CGPoint(x: p.x - d, y: p.y - d)); cross.addLine(to: CGPoint(x: p.x + d, y: p.y + d))
            cross.move(to: CGPoint(x: p.x - d, y: p.y + d)); cross.addLine(to: CGPoint(x: p.x + d, y: p.y - d))
            context.stroke(cross, with: .color(color), lineWidth: 1.3)
        case .fan, .exhaust, .supplyValve, .hood:
            context.fill(rect(s, s), with: .color(paper))
            context.stroke(rect(s, s), with: .color(color), lineWidth: 1.6)
            var diagonal = Path()
            diagonal.move(to: CGPoint(x: p.x - s / 2, y: p.y + s / 2)); diagonal.addLine(to: CGPoint(x: p.x + s / 2, y: p.y - s / 2))
            if device.kind == .fan { diagonal.move(to: CGPoint(x: p.x - s / 2, y: p.y - s / 2)); diagonal.addLine(to: CGPoint(x: p.x + s / 2, y: p.y + s / 2)) }
            context.stroke(diagonal, with: .color(color), lineWidth: 1.2)
        case .floorHeating:
            var wave = Path()
            let w = s * 1.6
            wave.move(to: CGPoint(x: p.x - w / 2, y: p.y))
            for k in 0..<6 {
                let x = p.x - w / 2 + w * CGFloat(k + 1) / 6
                wave.addLine(to: CGPoint(x: x, y: p.y + (k % 2 == 0 ? -s * 0.35 : s * 0.35)))
            }
            context.stroke(wave, with: .color(color), lineWidth: 1.4)
        case .panel, .lowPanel, .collector, .heatingCollector:
            let box = rect(s * 1.6, s)
            context.fill(box, with: .color(device.kind == .panel ? color : paper))
            context.stroke(box, with: .color(color), lineWidth: 1.6)
            if device.kind == .panel {
                var bolt = Path()
                bolt.move(to: CGPoint(x: p.x + s * 0.1, y: p.y - s * 0.38)); bolt.addLine(to: CGPoint(x: p.x - s * 0.18, y: p.y + s * 0.04))
                bolt.addLine(to: CGPoint(x: p.x + s * 0.12, y: p.y + s * 0.02)); bolt.addLine(to: CGPoint(x: p.x - s * 0.1, y: p.y + s * 0.38))
                context.stroke(bolt, with: .color(paper), lineWidth: 1.6)
            } else {
                var ticks = Path()
                for k in -1...1 { ticks.move(to: CGPoint(x: p.x + CGFloat(k) * s * 0.4, y: p.y - s * 0.3)); ticks.addLine(to: CGPoint(x: p.x + CGFloat(k) * s * 0.4, y: p.y + s * 0.3)) }
                context.stroke(ticks, with: .color(color), lineWidth: 1.2)
            }
        case .cableRiser:
            context.fill(circle(s * 0.55), with: .color(paper))
            context.stroke(circle(s * 0.55), with: .color(color), lineWidth: 1.6)
            var arrow = Path()
            arrow.move(to: CGPoint(x: p.x, y: p.y + s * 0.3)); arrow.addLine(to: CGPoint(x: p.x, y: p.y - s * 0.3))
            arrow.move(to: CGPoint(x: p.x - s * 0.2, y: p.y - s * 0.1)); arrow.addLine(to: CGPoint(x: p.x, y: p.y - s * 0.3)); arrow.addLine(to: CGPoint(x: p.x + s * 0.2, y: p.y - s * 0.1))
            context.stroke(arrow, with: .color(color), lineWidth: 1.4)
        case .rj45, .tvOutlet, .intercom:
            var triangle = Path()
            triangle.move(to: CGPoint(x: p.x, y: p.y - s * 0.55)); triangle.addLine(to: CGPoint(x: p.x + s * 0.55, y: p.y + s * 0.4))
            triangle.addLine(to: CGPoint(x: p.x - s * 0.55, y: p.y + s * 0.4)); triangle.closeSubpath()
            context.fill(triangle, with: .color(device.kind == .rj45 ? color : paper))
            context.stroke(triangle, with: .color(color), lineWidth: 1.4)
        case .alarmSensor, .doorContact:
            var diamond = Path()
            diamond.move(to: CGPoint(x: p.x, y: p.y - s * 0.5)); diamond.addLine(to: CGPoint(x: p.x + s * 0.5, y: p.y))
            diamond.addLine(to: CGPoint(x: p.x, y: p.y + s * 0.5)); diamond.addLine(to: CGPoint(x: p.x - s * 0.5, y: p.y)); diamond.closeSubpath()
            context.fill(diamond, with: .color(paper))
            context.stroke(diamond, with: .color(color), lineWidth: 1.4)
        case .coldOutlet, .hotOutlet:
            context.fill(circle(s * 0.38), with: .color(color))
            context.stroke(circle(s * 0.38), with: .color(paper), lineWidth: 1)
        case .drainOutlet:
            context.fill(circle(s * 0.45), with: .color(paper))
            context.stroke(circle(s * 0.45), with: .color(color), lineWidth: 2.2)
        case .sewerRiser, .waterRiser, .heatingRiser, .gasRiser:
            context.fill(circle(s * 0.62), with: .color(paper))
            context.stroke(circle(s * 0.62), with: .color(color), lineWidth: 2.4)
            context.fill(circle(s * 0.2), with: .color(color))
        case .radiator, .towelRail:
            var angle = 0.0
            if let facing = device.facing { angle = atan2(facing.y, facing.x) + .pi / 2 }
            var body = context
            body.translateBy(x: p.x, y: p.y)
            body.rotate(by: .radians(angle))
            let w = device.kind == .radiator ? s * 2.2 : s * 1.1, h = s * 0.55
            let shape = Path(roundedRect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), cornerRadius: 1.5)
            body.fill(shape, with: .color(paper))
            body.stroke(shape, with: .color(color), lineWidth: 1.5)
            var fins = Path()
            let count = device.kind == .radiator ? 6 : 3
            for k in 1..<count { let x = -w / 2 + w * CGFloat(k) / CGFloat(count); fins.move(to: CGPoint(x: x, y: -h / 2)); fins.addLine(to: CGPoint(x: x, y: h / 2)) }
            body.stroke(fins, with: .color(color), lineWidth: 0.9)
        case .boiler, .gasStove:
            context.fill(rect(s * 1.2, s * 1.2), with: .color(paper))
            context.stroke(rect(s * 1.2, s * 1.2), with: .color(color), lineWidth: 1.6)
            for (dx, dy) in [(-0.25, -0.25), (0.25, -0.25), (-0.25, 0.25), (0.25, 0.25)] {
                context.fill(Path(ellipseIn: CGRect(x: p.x + s * CGFloat(dx) - s * 0.1, y: p.y + s * CGFloat(dy) - s * 0.1, width: s * 0.2, height: s * 0.2)),
                             with: .color(color))
            }
        }
    }
}
