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
            .updating($drag) { value, state, _ in state = Double(value.translation.width) / 170 }
            .onEnded { value in turn += Double(value.translation.width) / 170 }
    }

    /// Стена, которой коснулись, загорается и открывается: видно, что нажалось.
    private func tap(_ at: CGPoint, _ frame: Frame) {
        guard detailed else { openWall(-1); return }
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

    /// Макет словами: каждая стена — кнопка «Стена А, с окном, 4,41 м».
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
        } else {
            Button { openWall(-1) } label: { Text("Макет комнаты") }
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
}

// MARK: - Рисунок

/// Грани макета, залитые цветами «Площадки». Без подписей и касаний — его же ставят плитки.
struct RoomMaketDrawing: View {
    let faces: [RoomMaketFace]
    let projection: RoomMaketProjection
    /// Стена, которой коснулись.
    var selected: Int? = nil

    var body: some View {
        Canvas { context, _ in
            shadow(context)
            for face in faces {
                let path = path(face)
                context.fill(path, with: .color(color(face)))
                context.stroke(path, with: .color(Theme.Model.edge), lineWidth: 0.7)
            }
        }
        .accessibilityHidden(true)
    }

    private func path(_ face: RoomMaketFace) -> Path {
        var path = Path()
        path.addLines(face.corners.map { corner -> CGPoint in
            let at = projection.screen(corner.at, z: corner.z)
            return CGPoint(x: at.x, y: at.y)
        })
        path.closeSubpath()
        return path
    }

    /// Мягкая тень под полом: макет стоит, а не висит.
    private func shadow(_ context: GraphicsContext) {
        guard let floor = faces.first(where: { $0.kind == .floor }) else { return }
        var soft = context
        soft.addFilter(.blur(radius: 9))
        soft.fill(path(floor).offsetBy(dx: 0, dy: 10), with: .color(Theme.Model.shadow))
    }

    private func color(_ face: RoomMaketFace) -> Color {
        if face.isWall, face.index == selected { return Theme.Model.floorSelected }
        switch face.kind {
        case .floor: return Theme.Model.floor
        case .rug: return Self.rug
        case .wall, .partition, .column: return face.lit ? Theme.Model.wallLit : Theme.Model.wallShade
        case .rim: return Theme.Model.wallTop
        case .window: return Self.glass
        case .door: return Theme.Day.fill
        case .gap: return Theme.Model.floor
        case .side: return face.lit ? Self.side : Self.sideShade
        case .top: return Self.top
        }
    }

    private static let rug = Theme.rgb(0xD6D3CB)
    private static let glass = Theme.rgb(0xBFD9E6)
    private static let side = Theme.rgb(0xB4B1A9)
    private static let sideShade = Theme.rgb(0x9A978F)
    private static let top = Theme.rgb(0xCBC8C0)
}

// MARK: - Картинка комнаты

/// Комната на плитке и крупной карточке: рендер выбранного варианта, а пока его нет или он читается с диска — макет линиями.
/// Пустого места со значком не бывает. `design` — картинка этого варианта вместо выбранного.
struct RoomPictureView: View {
    let plan: FloorPlan
    var design: DesignProposal? = nil
    var maxPixel: CGFloat = 900
    @EnvironmentObject private var store: AppStore
    @State private var image: UIImage?

    /// Что показано: сменили вариант или пришли рендеры — картинка другая.
    private var key: String {
        let shown = design ?? plan.chosenProposal
        let made = shown?.presentation?.createdAt.timeIntervalSince1970 ?? 0
        return plan.lookStamp + "|" + (design?.id.uuidString ?? "") + "|\(Int(made))"
    }

    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .background { RoomMaketPreview(plan: design.map { plan.choosing($0.id) } ?? plan) }
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill().transition(.opacity) }
            }
            .background(Theme.panelRaised)
            .clipped()
            .accessibilityHidden(true)
            .task(id: key) { await load() }
    }

    private func load() async {
        let url: URL? = design.map { store.designPicture($0) } ?? store.roomPicture(plan)
        guard let url else { image = nil; return }
        let pixel = maxPixel
        // Кэш миниатюр помнит путь, а не содержимое: «последняя примерка» переписывает тот же файл.
        let loaded = await Task.detached(priority: .userInitiated) { ThumbnailCache.shared.image(for: url, maxPixel: pixel) }.value
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.2)) { image = loaded }
    }
}

/// Неподвижный макет одной комнаты.
struct RoomMaketPreview: View {
    let plan: FloorPlan
    @State private var scene: RoomMaketScene?

    var body: some View {
        GeometryReader { box in
            if let scene, box.size.width > 1, box.size.height > 1 {
                RoomMaketDrawing(faces: scene.faces(turn: 0), projection: projection(box.size))
            }
        }
        .onChange(of: plan.lookStamp, initial: true) { _, _ in scene = RoomMaketScene(plan) }
    }

    private func projection(_ size: CGSize) -> RoomMaketProjection {
        RoomMaketProjection(plan, turn: 0, width: Double(size.width), height: Double(size.height), top: 12, side: 14)
    }
}
