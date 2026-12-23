import SwiftUI

// MARK: - Макет комнаты: крупно на странице комнаты, маленький — на плитках
// Что рисовать и в каком порядке, знает Core (`RoomMaketScene`, Tests/Room); здесь — цвета, подписи, касания и поворот.

/// Комната в объёме: дальние стены с окнами и дверями, мебель, длины и буквы стен, номера замечаний. Ведите пальцем —
/// макет поворачивается; касание стены открывает её.
struct RoomMaketView: View {
    let plan: FloorPlan
    /// Замечания у стен: номер и точка на полу.
    var pins: [Pin] = []
    /// Подписи и касания. В полосе над вкладками макет маленький: только рисунок.
    var detailed = true
    var openWall: (Int) -> Void = { _ in }
    /// Касание полосы: вернуться к крупному макету.
    var expand: () -> Void = {}
    /// Провели вверх (true) или вниз: страница прокручивается, макет не вертится.
    var swipe: (Bool) -> Void = { _ in }
    var openPin: (UUID) -> Void = { _ in }

    struct Pin: Identifiable {
        let id: UUID
        let number: Int
        /// Что исправить — для VoiceOver.
        let title: String
        let at: PlanPoint
    }

    @State private var scene: RoomMaketScene?
    @State private var turn: Double = 0
    @GestureState private var drag: Double = 0
    @State private var touched: Int?

    private var angle: Double { turn + drag }

    var body: some View {
        GeometryReader { box in
            if let scene {
                let frame = Frame(plan, scene, turn: angle, size: box.size, detailed: detailed)
                ZStack {
                    RoomMaketDrawing(faces: frame.faces, projection: frame.projection, selected: touched)
                    if detailed { labels(scene, frame) }
                }
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { tap($0, frame) }
                .gesture(rotate, including: detailed ? .all : .subviews)
            }
        }
        .onChange(of: plan.lookStamp, initial: true) { _, _ in scene = RoomMaketScene(plan) }
        .accessibilityRepresentation { list }
    }

    /// Один кадр: грани и проекция при этом повороте.
    private struct Frame {
        let faces: [RoomMaketFace]
        let projection: RoomMaketProjection

        init(_ plan: FloorPlan, _ scene: RoomMaketScene, turn: Double, size: CGSize, detailed: Bool) {
            faces = scene.faces(turn: turn)
            projection = RoomMaketProjection(plan, turn: turn, width: Double(size.width), height: Double(size.height),
                                             top: detailed ? 34 : 6, side: detailed ? 16 : 6)
        }

        func point(_ p: PlanPoint, z: Double = 0) -> CGPoint {
            let at = projection.screen(p, z: z)
            return CGPoint(x: at.x, y: at.y)
        }
    }

    private var rotate: some Gesture {
        DragGesture(minimumDistance: 10)
            .updating($drag) { value, state, _ in state = Self.turn(value) }
            .onEnded { value in
                turn += Self.turn(value)
                let up = value.translation.height
                if abs(up) > 40, abs(up) > abs(value.translation.width) * 1.2 { swipe(up < 0) }
            }
    }

    /// Поворот — от движения вбок; ведут вверх или вниз — макет стоит.
    private static func turn(_ value: DragGesture.Value) -> Double {
        let side = value.translation.width, up = value.translation.height
        return abs(up) > abs(side) * 1.2 ? 0 : Double(side) / 170
    }

    /// Стена, которой коснулись, загорается и открывается: видно, что нажалось.
    private func tap(_ at: CGPoint, _ frame: Frame) {
        guard detailed else { Haptics.tap(); expand(); return }
        guard let wall = RoomMaket.wall(atX: Double(at.x), y: Double(at.y), faces: frame.faces, in: frame.projection) else { return }
        open(wall)
    }

    private func open(_ wall: Int) {
        Haptics.tap()
        touched = wall
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(140))
            openWall(wall)
            try? await Task.sleep(for: .milliseconds(500))
            touched = nil
        }
    }

    // MARK: Подписи

    @ViewBuilder private func labels(_ scene: RoomMaketScene, _ frame: Frame) -> some View {
        let long = RoomWalls.labelled(scene.walls, turn: angle)
        let named = Set(long.map(\.index))
        ForEach(scene.walls.filter { !named.contains($0.index) && isLetterShown($0, frame) }) { wall in
            Text(MaketWalls.letter(wall.index)).font(.footnote.weight(.heavy)).foregroundStyle(Theme.Day.muted)
                .position(frame.point(wall.middle - wall.outward * 0.28))
        }
        ForEach(long) { wall in
            lengthTag(wall).position(tagPoint(wall, frame))
        }
        ForEach(pins) { pin in
            Button { openPin(pin.id) } label: { pinFace(pin.number) }
                .buttonStyle(PressScaleStyle(scale: 0.92))
                .position(frame.point(pin.at))
        }
    }

    /// Буква мелкого уступа налезла бы на соседние.
    private func isLetterShown(_ wall: RoomWall, _ frame: Frame) -> Bool {
        let a = frame.point(wall.start), b = frame.point(wall.end)
        return !wall.isShort && hypot(a.x - b.x, a.y - b.y) > 34
    }

    private func tagPoint(_ wall: RoomWall, _ frame: Frame) -> CGPoint {
        let top = frame.point(wall.middle, z: RoomMaket.lift(wall.height))
        return CGPoint(x: top.x, y: max(16, top.y - 14))
    }

    private func lengthTag(_ wall: RoomWall) -> some View {
        Text(verbatim: MaketWalls.letter(wall.index) + " · " + Units.length(wall.length))
            .maketFont(15, .heavy, relativeTo: .subheadline, digits: true)
            .foregroundStyle(Theme.onScene).lineLimit(1)
            .padding(.horizontal, 10).frame(minHeight: 30)
            .background(Theme.photoTag, in: MaketPlate(limit: 9))
            .fixedSize()
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .allowsHitTesting(false)
    }

    private func pinFace(_ number: Int) -> some View {
        Text(verbatim: "\(number)").font(.footnote.weight(.heavy)).foregroundStyle(Color.white)
            .frame(width: 28, height: 28)
            .background(Theme.Day.danger, in: MaketPlate(limit: 8))
            .overlay(MaketPlate(limit: 8).strokeBorder(Color.white, lineWidth: 2))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }

    // MARK: VoiceOver

    /// Макет словами: каждая стена — кнопка «Стена А, с окном, 4,41 м». В полосе рядом есть своя кнопка «Макет и размеры».
    @ViewBuilder private var list: some View {
        if detailed {
            VStack {
                ForEach(RoomWalls.list(plan)) { wall in
                    Button { openWall(wall.index) } label: { Text(verbatim: RoomWallText.spoken(wall)) }
                        .accessibilityHint(Text("Открыть стену"))
                }
                ForEach(pins) { pin in
                    Button { openPin(pin.id) } label: { Text(verbatim: String(format: "Замечание %lld".tr, pin.number) + ", " + pin.title) }
                }
            }
        }
    }
}

enum RoomWallText {
    /// «Стена А, с окном, 4,41 м».
    static func spoken(_ wall: RoomWall) -> String {
        [MaketWalls.title(wall.index), wall.mark.title.tr, Units.length(wall.length)].joined(separator: ", ")
    }

    /// «окно 1,45 × 1,50 м · дверь 0,80 × 2,05 м»; нет проёмов — «без окон и дверей».
    static func openings(_ wall: RoomWall) -> String {
        guard !wall.openings.isEmpty else { return wall.mark.title.tr }
        return wall.openings.map { opening -> String in
            let size = Units.length(opening.width) + " × " + Units.length(opening.height)
            return name(opening.kind).tr + " " + size
        }.joined(separator: " · ")
    }

    private static func name(_ kind: PlanSegment.Kind) -> String {
        switch kind {
        case .window: return "окно"
        case .door: return "дверь"
        case .opening, .wall: return "проём"
        }
    }

    /// «Окно», «Дверь», «Проём» — заголовком. Русский ключ.
    static func title(_ kind: PlanSegment.Kind) -> String {
        switch kind {
        case .window: return "Окно"
        case .door: return "Дверь"
        case .opening, .wall: return "Проём"
        }
    }
}

// MARK: - Рисунок

/// Грани макета теми же красками, что у макета всего объекта (`MaketPainter`). Без подписей и касаний — его же ставят плитки.
struct RoomMaketDrawing: View {
    let faces: [RoomMaketFace]
    let projection: RoomMaketProjection
    /// Стена, которой коснулись.
    var selected: Int? = nil

    var body: some View {
        Canvas { context, _ in
            shadow(context)
            MaketPainter.draw(faces, context, wall: selected) { point($0) }
        }
        .accessibilityHidden(true)
    }

    private func point(_ corner: RoomMaketFace.Corner) -> CGPoint {
        let at = projection.screen(corner.at, z: corner.z)
        return CGPoint(x: at.x, y: at.y)
    }

    /// Мягкая тень под полом: макет стоит, а не висит.
    private func shadow(_ context: GraphicsContext) {
        guard let floor = faces.first(where: { $0.kind == .floor }) else { return }
        var path = Path()
        path.addLines(floor.corners.map(point))
        path.closeSubpath()
        var soft = context
        soft.addFilter(.blur(radius: 9))
        soft.fill(path.offsetBy(dx: 0, dy: 10), with: .color(Theme.Model.shadow))
    }
}

// MARK: - Картинка варианта

/// Вариант дизайна на плитке: его рендер, а пока рендеров нет — комната в красках этого варианта.
struct DesignPicture: View {
    let design: DesignProposal
    var maxPixel: CGFloat = 700
    @EnvironmentObject private var store: AppStore

    var body: some View {
        let url = store.designPicture(design)
        Color.clear
            .frame(maxWidth: .infinity)
            .overlay {
                if let url { LocalThumbnail(url: url, maxPixel: maxPixel) } else { StyleRoomIllustration(palette: design.palette) }
            }
            .background(Theme.panelRaised)
            .clipped()
            .accessibilityHidden(true)
    }
}
