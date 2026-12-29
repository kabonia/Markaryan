import SwiftUI

// MARK: - Макет объекта: комнаты со стенами, окнами, дверями и мебелью
// Где стоят комнаты — Core/MaketLayout, что в них видно — Core/MaketScene (оба под тестами). Здесь только рисуем: карточка
// «Дома», «Мои объекты», «Вся квартира», «Дизайн» и пример дома — один и тот же макет.

/// Макет квартиры: 3D — изометрия со стенами‑«срезом» (видно мебель и пол), 2D — план сверху.
/// Ярлыки комнат со статусом; касание комнаты выделяет её. Поворот — ведите пальцем по 3D.
struct MaketModelView: View {
    let layout: MaketLayout
    var rooms: [MaketRoomInfo] = []
    var threeD = true
    @Binding var selected: UUID?
    /// Ярлыки над комнатами: свои (деньги, площадь) вместо статусов.
    var captions: [UUID: String] = [:]
    var showChips = true
    var compactChips = false
    /// Номера комнат в ярлыках — те же, что в списке рядом; нет номера — кружок только у комнаты, где что‑то идёт.
    var numbers: [UUID: Int] = [:]
    /// Ярлыки только у этих комнат (карточка на главной); nil — у всех.
    var chipIDs: Set<UUID>? = nil
    /// false — макет только смотрят (карточка на главной): без касаний и поворота.
    var interactive = true
    /// Замечания на макете: красные номера с подписью.
    var pins: [MaketPin] = []
    /// Размеры по краям в 2D; в маленькой плитке им не место.
    var showsSizes = true
    /// Отступы, чтобы макет не прятался под шапку и шторку.
    var insets = EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)
    /// Стены выросли, 0…1: чертёж на глазах встаёт в 3D (`withAnimation` меняет число плавно).
    var rise: Double = 1
    /// Пустые места на плане: мигают, касание — `onGap`.
    var gaps: [MaketGap] = []
    var onGap: (String) -> Void = { _ in }

    @State private var turn: Double = 0
    @GestureState private var dragTurn: Double = 0
    /// Комнаты с мебелью; пока она считается — одни стены.
    @State private var full: MaketScene?

    private var angle: Double { turn + dragTurn }

    var body: some View {
        GeometryReader { proxy in
            let frame = CGRect(x: insets.leading, y: insets.top,
                               width: max(10, proxy.size.width - insets.leading - insets.trailing),
                               height: max(10, proxy.size.height - insets.top - insets.bottom))
            // Место сверху нужно только ярлыкам: без них макет крупнее, а в плитке 58 точек иначе оставалась крошка.
            let fit = MaketFit.margins(width: Double(frame.width), height: Double(frame.height))
            let top = showChips || !pins.isEmpty ? CGFloat(fit.top) : 4
            let projection = MaketProjection(layout: layout, threeD: threeD, angle: angle, frame: frame, top: top)
            let scene = self.scene
            ZStack {
                MaketRise(value: rise) { height in
                    Canvas { context, _ in draw(context, projection, scene, line: CGFloat(fit.line), rise: height) }
                }
                ForEach(gaps) { gap in
                    MaketGapMark(gap: gap, outline: gap.outline.map { projection.point($0, z: 0) }) { onGap(gap.id) }
                }
                if showChips {
                    ForEach(visibleChips(projection)) { room in
                        chip(room, at: projection.point(room.label, z: 0))
                    }
                }
                ForEach(pins) { pin in
                    MaketPinView(pin: pin).position(projection.point(pin.point, z: 0))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { location in
                let hit = layout.rooms.last { projection.floorPath($0).contains(location) }
                Haptics.selection()
                withAnimation(.snappy) { selected = hit?.id == selected ? nil : hit?.id }
            }
            .gesture(rotate, including: threeD ? .all : .subviews)
            .allowsHitTesting(interactive)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(threeD ? "Макет объекта в 3D" : "План объекта"))
        .task(id: layout.stamp) { full = await MaketScenes.full(layout) }
    }

    /// Готовая сцена этих комнат или, пока мебель считается, одни стены.
    private var scene: MaketScene {
        let stamp = layout.stamp
        if let full, full.stamp == stamp { return full }
        return MaketScenes.known(stamp) ?? MaketScenes.walls(layout, stamp: stamp)
    }

    /// Ярлыки без наложений: выбранная комната первой, затем крупные; ярлык, который налез бы на уже
    /// поставленный, не показываем (а не сокращаем подпись).
    private func visibleChips(_ projection: MaketProjection) -> [MaketLayout.Room] {
        let candidates = layout.rooms.filter { (chipIDs?.contains($0.id) ?? true) || $0.id == selected }
        let ordered = candidates.sorted { a, b in
            if a.id == selected { return true }
            if b.id == selected { return false }
            return MaketLayout.area(a.outline) > MaketLayout.area(b.outline)
        }
        var taken: [CGRect] = []
        var out: [MaketLayout.Room] = []
        for room in ordered {
            let name = captions[room.id] ?? rooms.first { $0.id == room.id }?.name ?? room.name.tr
            let width = CGFloat(name.count) * (compactChips ? 7.8 : 8.8) + (compactChips ? 44 : 54)
            let height: CGFloat = (compactChips ? 30 : 36) + (threeD ? 0 : 12)
            let at = projection.point(room.label, z: 0)
            let rect = CGRect(x: at.x - width / 2, y: at.y - (compactChips ? 22 : 30) - height, width: width, height: height + 14)
                .insetBy(dx: -3, dy: -2)
            if taken.contains(where: { $0.intersects(rect) }) { continue }
            taken.append(rect)
            out.append(room)
        }
        return out
    }

    private var rotate: some Gesture {
        DragGesture(minimumDistance: 12)
            .updating($dragTurn) { value, state, _ in state = Double(value.translation.width) / 180 }
            .onEnded { value in turn += Double(value.translation.width) / 180 }
    }

    /// `thin` — доля обычной толщины линий и тени: в маленькой плитке толстые кромки стен сливались в пятно.
    private func draw(_ context: GraphicsContext, _ p: MaketProjection, _ scene: MaketScene, line thin: CGFloat, rise: Double) {
        guard threeD else {
            for room in layout.rooms {
                context.fill(p.floorPath(room), with: .color(room.id == selected ? Theme.Model.floorSelected : Theme.Model.floor))
            }
            for room in scene.rooms { drawPlan(room.scene, context, p) }
            if showsSizes { drawDimensions(context, p) }
            return
        }
        // Мягкая тень по форме пола, а не овал: макет стоит, а не висит.
        context.drawLayer { layer in
            layer.addFilter(.blur(radius: 9 * thin))
            layer.translateBy(x: 0, y: 12 * thin)
            for room in layout.rooms { layer.fill(p.floorPath(room), with: .color(Theme.Model.shadow)) }
        }
        for room in scene.faces(turn: angle) {
            MaketPainter.draw(room.faces, context, selected: room.id == selected, line: thin) { p.point($0.at, z: $0.z * rise) }
        }
    }

    /// Вид сверху: стены линиями, окна и двери — просветами в них, мебель — контуром.
    private func drawPlan(_ scene: RoomMaketScene, _ context: GraphicsContext, _ p: MaketProjection) {
        for item in scene.items where !item.isFlat {
            var shape = Path()
            shape.addLines(item.corners.map { p.point($0, z: 0) })
            shape.closeSubpath()
            context.fill(shape, with: .color(Theme.Model.wallTop))
            context.stroke(shape, with: .color(Theme.Model.edge), lineWidth: 0.8)
        }
        for wall in scene.walls {
            line(wall.start, wall.end, Theme.Model.cable.opacity(0.85), 3.2, context, p)
            for opening in wall.openings {
                let from = wall.point(opening.from), to = wall.point(opening.to)
                line(from, to, opening.kind == .door ? Theme.fill : Theme.Model.wallTop, 4, context, p)
                if opening.kind == .window { line(from, to, Theme.Model.drain, 1.4, context, p) }
            }
        }
    }

    private func line(_ a: PlanPoint, _ b: PlanPoint, _ color: Color, _ width: CGFloat, _ context: GraphicsContext, _ p: MaketProjection) {
        var path = Path()
        path.move(to: p.point(a, z: 0))
        path.addLine(to: p.point(b, z: 0))
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .square))
    }

    /// Размеры плана (2D): общая ширина сверху и длина слева — тонкие линии с засечками и подписью в метрах.
    private func drawDimensions(_ context: GraphicsContext, _ p: MaketProjection) {
        let all = layout.rooms.flatMap(\.outline)
        guard let minX = all.map(\.x).min(), let maxX = all.map(\.x).max(),
              let minY = all.map(\.y).min(), let maxY = all.map(\.y).max(), maxX - minX > 0.5, maxY - minY > 0.5 else { return }
        let a = p.point(PlanPoint(x: minX, y: minY), z: 0)
        let b = p.point(PlanPoint(x: maxX, y: minY), z: 0)
        let c = p.point(PlanPoint(x: minX, y: maxY), z: 0)
        let color = Theme.Model.cable.opacity(0.7)
        var top = Path()
        top.move(to: CGPoint(x: a.x, y: a.y - 18)); top.addLine(to: CGPoint(x: b.x, y: b.y - 18))
        top.move(to: CGPoint(x: a.x, y: a.y - 24)); top.addLine(to: CGPoint(x: a.x, y: a.y - 12))
        top.move(to: CGPoint(x: b.x, y: b.y - 24)); top.addLine(to: CGPoint(x: b.x, y: b.y - 12))
        context.stroke(top, with: .color(color), lineWidth: 1)
        var left = Path()
        left.move(to: CGPoint(x: a.x - 18, y: a.y)); left.addLine(to: CGPoint(x: c.x - 18, y: c.y))
        left.move(to: CGPoint(x: a.x - 24, y: a.y)); left.addLine(to: CGPoint(x: a.x - 12, y: a.y))
        left.move(to: CGPoint(x: c.x - 24, y: c.y)); left.addLine(to: CGPoint(x: c.x - 12, y: c.y))
        context.stroke(left, with: .color(color), lineWidth: 1)
        let width = Text(Units.length(maxX - minX, digits: 1)).font(.footnote.weight(.semibold)).foregroundColor(Theme.muted)
        let depth = Text(Units.length(maxY - minY, digits: 1)).font(.footnote.weight(.semibold)).foregroundColor(Theme.muted)
        let topMid = CGPoint(x: (a.x + b.x) / 2, y: a.y - 18)
        context.fill(Path(roundedRect: CGRect(x: topMid.x - 30, y: topMid.y - 9, width: 60, height: 18), cornerRadius: 4), with: .color(Theme.background))
        context.draw(width, at: topMid)
        var rotated = context
        let leftMid = CGPoint(x: a.x - 18, y: (a.y + c.y) / 2)
        rotated.translateBy(x: leftMid.x, y: leftMid.y)
        rotated.rotate(by: .degrees(-90))
        rotated.fill(Path(roundedRect: CGRect(x: -30, y: -9, width: 60, height: 18), cornerRadius: 4), with: .color(Theme.background))
        rotated.draw(depth, at: .zero)
    }

    /// «Не начато» значком не отмечаем: пустой серый кружок ничего не говорит.
    private func hasMark(_ id: UUID, _ status: MaketStatus) -> Bool { numbers[id] != nil || captions[id] == nil && status != .idle }

    /// Перед названием — номер комнаты (цвет кружка — её состояние) или значок состояния.
    @ViewBuilder private func chipMark(_ id: UUID, _ status: MaketStatus) -> some View {
        if let number = numbers[id] {
            Text(verbatim: "\(number)").maketFont(13, .semibold, relativeTo: .footnote, digits: true)
                .foregroundStyle(status == .idle ? Theme.onScene : status.onFill)
                .frame(width: compactChips ? 20 : 24, height: compactChips ? 20 : 24)
                .background(status == .idle ? Theme.photoTag : status.fill, in: Circle())
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
        } else if hasMark(id, status) {
            MaketStatusDot(status: status, size: compactChips ? 18 : 22)
        }
    }

    @ViewBuilder private func chip(_ room: MaketLayout.Room, at point: CGPoint) -> some View {
        let info = rooms.first { $0.id == room.id }
        let on = selected == room.id
        let dimmed = selected != nil && !on
        let status = info?.status ?? .idle
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                chipMark(room.id, status)
                let words = compactChips ? Font.footnote : Font.subheadline
                Text(captions[room.id] ?? info?.name ?? room.name.tr).font(words.weight(.semibold)).foregroundStyle(on ? Theme.onSelectedChip : Theme.onScene)
                // Площадь рядом с именем: «Гостиная 18,0».
                if captions[room.id] == nil {
                    Text(verbatim: Units.area(MaketLayout.area(room.outline), digits: 1)).font(words.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(on ? Theme.onSelectedChip : Theme.sceneAccent)
                }
            }
            .lineLimit(1)
            .padding(.leading, hasMark(room.id, status) ? 5 : 12).padding(.trailing, 12)
            .frame(minHeight: compactChips ? 28 : 34)
            .background(on ? Theme.selectedChip : Theme.photoTag, in: Capsule())
            Rectangle().fill(on ? Theme.selectedChip : Theme.photoTag).frame(width: 2, height: compactChips ? 10 : 16)
            Circle().fill(status.fill).frame(width: 10, height: 10)
                .overlay(Circle().strokeBorder(Color.white, lineWidth: 2))
        }
        .opacity(dimmed ? 0.62 : 1)
        .fixedSize()
        .position(x: point.x, y: point.y - (compactChips ? 22 : 30))
        .onTapGesture {
            Haptics.selection()
            withAnimation(.snappy) { selected = on ? nil : room.id }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: (info?.name ?? room.name.tr) + (info.map { ", " + $0.statusTitle.tr } ?? "")))
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Число, которое меняется плавно: холст перерисовывается на каждом шаге, а не прыгает в конец.
private struct MaketRise<Content: View>: View, Animatable {
    var value: Double
    let content: (Double) -> Content
    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    init(value: Double, @ViewBuilder content: @escaping (Double) -> Content) {
        self.value = value
        self.content = content
    }

    var body: some View { content(max(0, value)) }
}

/// Пустое место на макете: «Похоже, здесь коридор».
struct MaketGap: Identifiable, Equatable {
    let id: String
    /// В координатах макета.
    let outline: [PlanPoint]
    /// Уже переведено: «Здесь коридор?».
    let title: String
}

private struct MaketGapMark: View {
    let gap: MaketGap
    let outline: [CGPoint]
    let tap: () -> Void
    @State private var bright = false
    @Environment(\.accessibilityReduceMotion) private var still

    private var shape: Path {
        var path = Path()
        path.addLines(outline)
        path.closeSubpath()
        return path
    }

    var body: some View {
        let count = CGFloat(max(1, outline.count))
        let middle = outline.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x / count, y: $0.y + $1.y / count) }
        ZStack {
            shape.fill(Theme.fill.opacity(bright ? 0.5 : 0.18))
            shape.stroke(Theme.fill, style: StrokeStyle(lineWidth: 2.5, lineJoin: .round, dash: [7, 5]))
            Button { Haptics.tap(); tap() } label: {
                Text(verbatim: gap.title).font(.subheadline.weight(.bold)).foregroundStyle(Theme.onAccent).lineLimit(1).fixedSize()
                    .padding(.horizontal, 12).frame(minHeight: 34).background(Theme.fill, in: Capsule())
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.95))
            .position(middle)
        }
        .onAppear {
            guard !still else { bright = true; return }
            withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { bright = true }
        }
    }
}

/// Проекция плана на экран: изометрия 3/4 сверху (3D) или вид сверху (2D), вписанная в рамку.
struct MaketProjection {
    let threeD: Bool
    let angle: Double
    let center: PlanPoint
    private var scale: CGFloat = 1
    private var offset: CGPoint = .zero

    init(layout: MaketLayout, threeD: Bool, angle: Double, frame: CGRect, top: CGFloat = 44) {
        self.threeD = threeD
        self.angle = threeD ? angle : 0
        let all = layout.rooms.flatMap(\.outline)
        let xs = all.map(\.x), ys = all.map(\.y)
        center = PlanPoint(x: ((xs.min() ?? 0) + (xs.max() ?? 1)) / 2, y: ((ys.min() ?? 0) + (ys.max() ?? 1)) / 2)
        var raw: [CGPoint] = []
        for room in layout.rooms {
            let h = min(room.height, 3) * 0.8
            for point in room.outline {
                raw.append(project(point, z: 0))
                if threeD { raw.append(project(point, z: h)) }
            }
        }
        guard let minX = raw.map(\.x).min(), let maxX = raw.map(\.x).max(),
              let minY = raw.map(\.y).min(), let maxY = raw.map(\.y).max() else { return }
        let width = max(maxX - minX, 0.5), height = max(maxY - minY, 0.5)
        // Место под ярлыки сверху.
        let room = frame.inset(by: UIEdgeInsets(top: top, left: 4, bottom: 4, right: 4))
        scale = min(room.width / width, room.height / height, 120)
        offset = CGPoint(x: room.midX - (minX + maxX) / 2 * scale, y: room.midY - (minY + maxY) / 2 * scale)
    }

    /// Точка плана, повёрнутая вокруг центра макета.
    func rotated(_ p: PlanPoint) -> PlanPoint {
        let dx = p.x - center.x, dy = p.y - center.y
        let c = cos(angle), s = sin(angle)
        return PlanPoint(x: dx * c - dy * s, y: dx * s + dy * c)
    }

    private func project(_ p: PlanPoint, z: Double) -> CGPoint {
        let r = rotated(p)
        if threeD {
            let u = (r.x - r.y) * 0.866
            // Изометрия ~40° сверху: высота стен видна, пол не сплющен в полоску.
            let v = (r.x + r.y) * 0.58 - z * 0.95
            return CGPoint(x: u, y: v)
        }
        return CGPoint(x: r.x, y: r.y)
    }

    func point(_ p: PlanPoint, z: Double) -> CGPoint {
        let raw = project(p, z: z)
        return CGPoint(x: raw.x * scale + offset.x, y: raw.y * scale + offset.y)
    }

    /// Глубина для порядка рисования: больше — ближе к зрителю.
    func depth(_ p: PlanPoint) -> Double {
        let r = rotated(p)
        return r.x + r.y
    }

    func floorPath(_ room: MaketLayout.Room) -> Path {
        var path = Path()
        guard let first = room.outline.first else { return path }
        path.move(to: point(first, z: 0))
        for p in room.outline.dropFirst() { path.addLine(to: point(p, z: 0)) }
        path.closeSubpath()
        return path
    }
}

// MARK: - Краски макета

/// Грани макета своими красками: бетон, жёлтые двери, белая мебель. Те же для одной комнаты и для всего объекта.
enum MaketPainter {
    static func draw(_ faces: [RoomMaketFace], _ context: GraphicsContext, selected: Bool = false, wall: Int? = nil,
                     line: CGFloat = 1, point: (RoomMaketFace.Corner) -> CGPoint) {
        for face in faces {
            var path = Path()
            path.addLines(face.corners.map(point))
            path.closeSubpath()
            let picked = wall != nil && face.isWall && face.index == wall
            context.fill(path, with: .color(picked ? Theme.Model.floorSelected : fill(face, selected: selected)))
            if face.kind != .floor && face.kind != .rug { context.stroke(path, with: .color(Theme.Model.edge), lineWidth: 0.6 * line) }
            if face.kind == .wall || face.kind == .partition { top(face, context, line, point) }
        }
    }

    /// Светлая кромка по верху стены: видно её толщину.
    private static func top(_ face: RoomMaketFace, _ context: GraphicsContext, _ width: CGFloat, _ point: (RoomMaketFace.Corner) -> CGPoint) {
        guard face.corners.count == 4 else { return }
        var line = Path()
        line.move(to: point(face.corners[3]))
        line.addLine(to: point(face.corners[2]))
        context.stroke(line, with: .color(Theme.Model.edge), style: StrokeStyle(lineWidth: 4 * width, lineCap: .round))
        context.stroke(line, with: .color(Theme.Model.wallTop), style: StrokeStyle(lineWidth: 3 * width, lineCap: .round))
    }

    private static func fill(_ face: RoomMaketFace, selected: Bool) -> Color {
        switch face.kind {
        case .floor: return selected ? Theme.Model.floorSelected : Theme.Model.floor
        case .rug: return Theme.Model.wallShade
        case .wall, .column, .partition: return face.lit ? Theme.Model.wallLit : Theme.Model.wallShade
        case .rim, .top: return Theme.Model.wallTop
        case .window: return Theme.Model.drain.opacity(0.55)
        case .door: return Theme.fill
        case .gap: return Theme.Model.floor
        case .side: return face.lit ? Theme.Model.wallLit : Theme.Model.wallShade
        }
    }
}

/// Готовые сцены: макет крутят пальцем и показывают в списке, а мебель на каждый кадр заново не пересчитывают.
@MainActor enum MaketScenes {
    private static var ready: [MaketScene] = []
    private static var bare: [MaketScene] = []
    private static let limit = 16

    static func known(_ stamp: String) -> MaketScene? { ready.first { $0.stamp == stamp } }

    /// Одни стены — это быстро, сразу в первом кадре.
    static func walls(_ layout: MaketLayout, stamp: String) -> MaketScene {
        if let known = bare.first(where: { $0.stamp == stamp }) { return known }
        let scene = MaketScene(layout, furnished: false)
        bare = [scene] + bare.prefix(limit - 1)
        return scene
    }

    /// С мебелью: считаем не на главном потоке.
    static func full(_ layout: MaketLayout) async -> MaketScene {
        if let known = known(layout.stamp) { return known }
        let box = HouseBuildBox(value: layout)
        let scene = await Task.detached(priority: .userInitiated) { HouseBuildBox(value: MaketScene(box.value)) }.value.value
        if known(scene.stamp) == nil { ready = [scene] + ready.prefix(limit - 1) }
        return scene
    }
}
