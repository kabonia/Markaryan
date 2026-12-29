import SwiftUI

// MARK: - Макет комнаты: крупно на странице комнаты, маленький — на плитках
// Что рисовать и в каком порядке, знает Core (`RoomMaketScene`, Tests/Room); здесь — цвета, подписи, касания и поворот.

/// Комната в объёме: дальние стены с окнами и дверями, мебель, длины и буквы стен, номера замечаний. Ведите пальцем —
/// макет поворачивается; касание стены открывает её.
struct RoomMaketView: View {
    let plan: FloorPlan
    /// Метки у стен: замечания, задачи и снимки.
    var pins: [Pin] = []
    /// Подписи и касания. В полосе над вкладками макет маленький: только рисунок.
    var detailed = true
    var openWall: (Int) -> Void = { _ in }
    /// Касание полосы: вернуться к крупному макету.
    var expand: () -> Void = {}
    /// Провели вверх (true) или вниз: страница прокручивается, макет не вертится.
    var swipe: (Bool) -> Void = { _ in }
    var openPin: (Pin) -> Void = { _ in }
    /// Подержали палец на стене: «Что здесь?»; nil — метки здесь не ставят.
    var hold: ((Int) -> Void)? = nil

    struct Pin: Identifiable {
        enum Face: Equatable { case remark(Int), task, photos(Int) }
        let id: UUID
        let face: Face
        /// Что исправить или сделать — для VoiceOver.
        let title: String
        let wall: Int
        let at: PlanPoint

        var spoken: String {
            switch face {
            case .remark(let number): return String(format: "Замечание %lld".tr, number) + ", " + title
            case .task: return "Задача".tr + ", " + title
            case .photos(let count): return MaketWalls.title(wall) + ", " + String(format: "снимков: %lld".tr, count)
            }
        }
    }

    @State private var scene: RoomMaketScene?
    @State private var turn: Double = 0
    @GestureState private var drag: Double = 0
    @State private var touched: Int?
    /// Где держат палец: чтобы не открыть и стену, и «Что здесь?».
    @State private var held = false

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
                .simultaneousGesture(holding(frame), including: detailed && hold != nil ? .all : .subviews)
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

    /// Подержать полсекунды на стене — поставить у неё метку.
    private func holding(_ frame: Frame) -> some Gesture {
        LongPressGesture(minimumDuration: 0.45, maximumDistance: 8).sequenced(before: DragGesture(minimumDistance: 0))
            .onChanged { value in
                guard !held, case .second(true, let drag) = value, let at = drag?.startLocation,
                      let wall = RoomMaket.wall(atX: Double(at.x), y: Double(at.y), faces: frame.faces, in: frame.projection) else { return }
                held = true
                touched = wall
                Haptics.success()
                hold?(wall)
            }
            .onEnded { _ in
                held = false
                touched = nil
            }
    }

    private func open(_ wall: Int) {
        guard !held else { return }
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
            if let at = letterPoint(wall, frame) {
                Text(MaketWalls.letter(wall.index)).font(.footnote.weight(.semibold)).foregroundStyle(Theme.onScene)
                    .frame(width: 24, height: 24).background(Theme.photoTag, in: Circle())
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge).allowsHitTesting(false)
                    .position(at)
            }
        }
        ForEach(long) { wall in
            lengthTag(wall).position(tagPoint(wall, frame))
        }
        ForEach(pins) { pin in
            Button { openPin(pin) } label: { RoomPinFace(face: pin.face) }
                .buttonStyle(PressScaleStyle(scale: 0.92))
                .position(frame.point(pin.at))
        }
    }

    /// Буква мелкого уступа налезла бы на соседние.
    private func isLetterShown(_ wall: RoomWall, _ frame: Frame) -> Bool {
        let a = frame.point(wall.start), b = frame.point(wall.end)
        return !wall.isShort && hypot(a.x - b.x, a.y - b.y) > 34
    }

    /// Буква — у середины стены; стоит там метка замечания или снимка — буква сдвигается вдоль стены. Некуда — её нет.
    private func letterPoint(_ wall: RoomWall, _ frame: Frame) -> CGPoint? {
        let marks = pins.map { frame.point($0.at) }
        for part in [0.5, 0.24, 0.76] {
            let at = frame.point(wall.start + (wall.end - wall.start) * part - wall.outward * 0.28)
            if !marks.contains(where: { hypot($0.x - at.x, $0.y - at.y) < 32 }) { return at }
        }
        return nil
    }

    private func tagPoint(_ wall: RoomWall, _ frame: Frame) -> CGPoint {
        let top = frame.point(wall.middle, z: RoomMaket.lift(wall.height))
        return CGPoint(x: top.x, y: max(16, top.y - 14))
    }

    private func lengthTag(_ wall: RoomWall) -> some View {
        Text(verbatim: MaketWalls.letter(wall.index) + " · " + Units.length(wall.length))
            .maketFont(15, .semibold, relativeTo: .subheadline, digits: true)
            .foregroundStyle(Theme.onScene).lineLimit(1)
            .padding(.horizontal, 10).frame(minHeight: 30)
            .background(Theme.photoTag, in: MaketPlate(limit: 9))
            .fixedSize()
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .allowsHitTesting(false)
    }

    // MARK: VoiceOver

    /// Макет словами: каждая стена — кнопка «Стена А, с окном, 4,41 м». В полосе рядом есть своя кнопка «Макет и размеры».
    @ViewBuilder private var list: some View {
        if detailed {
            VStack {
                ForEach(RoomWalls.list(plan)) { wall in
                    Button { openWall(wall.index) } label: { Text(verbatim: RoomWallText.spoken(wall)) }
                        .accessibilityHint(Text("Открыть стену"))
                        .accessibilityAction(named: Text("Поставить метку")) { hold?(wall.index) }
                }
                ForEach(pins) { pin in
                    Button { openPin(pin) } label: { Text(verbatim: pin.spoken) }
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

/// Вариант дизайна на плитке: его рендер, а пока рендеров нет — эта комната в 3D с его мебелью и красками.
struct DesignPicture: View {
    let plan: FloorPlan
    let design: DesignProposal
    var maxPixel: CGFloat = 700
    /// Снимок 3D — целиком: на низкой плитке комнату не режем. Рендер всегда во всё место.
    var whole = false
    @EnvironmentObject private var store: AppStore

    var body: some View {
        let url = store.designPicture(design)
        Color.clear
            .frame(maxWidth: .infinity)
            .overlay {
                if let url { LocalThumbnail(url: url, maxPixel: maxPixel) } else { RoomLook3D(plan: plan, design: design, maxPixel: Int(maxPixel), whole: whole) }
            }
            .background(Theme.panelRaised)
            .clipped()
            .accessibilityHidden(true)
    }
}

/// Комната с мебелью и отделкой варианта — снимок её 3D. Пока он готовится, на его месте чертёж комнаты.
struct RoomLook3D: View {
    let plan: FloorPlan
    let design: DesignProposal?
    var maxPixel = 1100
    var whole = false
    @State private var image: UIImage?

    var body: some View {
        Color.clear
            .frame(maxWidth: .infinity)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: whole ? .fit : .fill).transition(.opacity)
                } else { RoomSketch(plan: plan) }
            }
            .background(whole && image != nil ? RoomLookShots.ground : Theme.panelRaised)
            .clipped()
            .accessibilityHidden(true)
            .task(id: RoomLookShots.key(plan, design)) {
                let made = await RoomLookShots.shared.picture(plan, design, maxPixel: maxPixel)
                if !Task.isCancelled, let made { withAnimation(.easeOut(duration: 0.25)) { image = made } }
            }
    }
}

/// Снимки комнат в 3D — по одному: одну и ту же комнату просят сразу карточка, плитка и список. Лежат в кэше; поправили
/// комнату или вариант — новый снимок. Фон в обеих темах графитовый, как у сцен 3D: на светлом камера снимка гасила всю комнату.
actor RoomLookShots {
    static let shared = RoomLookShots()
    /// Графит под комнатой: снимок, вписанный целиком, продолжается им без края.
    static let ground = Color(uiColor: UIColor(Theme.panel).resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)))

    private static let folder: URL? = {
        guard let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let url = base.appendingPathComponent("RoomLookShots", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// Чей снимок: комната и вариант. Прежние снимки того же стираем.
    private static func owner(_ plan: FloorPlan, _ design: DesignProposal?) -> String {
        [plan.id.uuidString, design.map { String($0.id.uuidString.prefix(8)) } ?? "none", "dark"].joined(separator: "-")
    }

    static func key(_ plan: FloorPlan, _ design: DesignProposal?) -> String {
        func seconds(_ date: Date?) -> Int { Int((date ?? .distantPast).timeIntervalSince1970.rounded()) }
        let room = seconds(plan.editedAt ?? plan.createdAt)
        let look = design.map { "\(seconds($0.editedAt))-\($0.furniture.count)" } ?? "0"
        return owner(plan, design) + "-3-\(room)-" + look
    }

    private static func url(_ plan: FloorPlan, _ design: DesignProposal?) -> URL? {
        folder?.appendingPathComponent(key(plan, design) + ".jpg")
    }

    /// Готовый снимок — сразу, не дожидаясь, пока дорисуются другие комнаты; нет его — в очередь.
    nonisolated func picture(_ plan: FloorPlan, _ design: DesignProposal?, maxPixel: Int = 1100) async -> UIImage? {
        let ready = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            Self.url(plan, design).flatMap { RenderThumbnails.thumbnail($0, maxPixel: maxPixel) }
        }.value
        if let ready { return ready }
        return await draw(plan, design, maxPixel: maxPixel)
    }

    private func draw(_ plan: FloorPlan, _ design: DesignProposal?, maxPixel: Int) -> UIImage? {
        guard !Task.isCancelled else { return nil }
        let url = Self.url(plan, design)
        // Пока ждали очереди, его уже нарисовали.
        if let url, let ready = RenderThumbnails.thumbnail(url, maxPixel: maxPixel) { return ready }
        guard plan.bounds.maxX - plan.bounds.minX > 0.3, plan.bounds.maxY - plan.bounds.minY > 0.3 else { return nil }
        guard let image = Room3DBuilder.snapshot(plan: plan, proposal: design, mode: .top, size: CGSize(width: 1100, height: 1100),
                                                 background: UIColor(Self.ground)) else { return nil }
        if let url, let folder = Self.folder, let data = image.jpegData(compressionQuality: 0.86) {
            let prefix = Self.owner(plan, design)
            let old = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            for name in old where name.hasPrefix(prefix) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
            if (try? data.write(to: url, options: .atomic)) != nil, let ready = RenderThumbnails.thumbnail(url, maxPixel: maxPixel) { return ready }
        }
        return image
    }
}
