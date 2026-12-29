import SwiftUI
import ARKit
import RealityKit
import Vision

// MARK: - «Лупа на стене»: навёл iPhone на готовую стену — в круге то, что было до отделки
// Старое фото телефон узнаёт сам по окну, углам и потолку (Vision), а не узнал — человек встаёт на то же место и жмёт «Совпало».
// Дальше снимок лежит на самой стене: ходишь, а он на месте. Касание — «что рядом»: по проводам и трубам, которые человек обвёл
// на этом фото. Это фото, а не разрешение: под каждым ответом — про детектор.

/// Старое фото для лупы: чистое — чтобы узнать место, и с обведёнными линиями — чтобы показать.
struct LensPhoto: @unchecked Sendable {
    let plain: CGImage
    let shown: CGImage
    let traces: [PhotoTrace]
    var size: CGSize { CGSize(width: plain.width, height: plain.height) }

    static func make(_ url: URL, _ traces: [PhotoTrace]) -> LensPhoto? {
        guard let picture = ReelImages.downsample(url, maxPixel: 1600) else { return nil }
        return LensPhoto(plain: picture, shown: traces.isEmpty ? picture : draw(traces, on: picture) ?? picture, traces: traces)
    }

    static func draw(_ traces: [PhotoTrace], on picture: CGImage) -> CGImage? {
        let size = CGSize(width: picture.width, height: picture.height), wide = max(size.width, size.height) / 130
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIImage(cgImage: picture).draw(in: CGRect(origin: .zero, size: size))
            for trace in traces {
                let path = UIBezierPath()
                for (index, point) in trace.points.enumerated() {
                    let place = CGPoint(x: point.x * size.width, y: point.y * size.height)
                    if index == 0 { path.move(to: place) } else { path.addLine(to: place) }
                }
                (path.lineCapStyle, path.lineJoinStyle) = (.round, .round)
                path.lineWidth = wide * (trace.cable ? 1.5 : 2.4)
                UIColor.black.withAlphaComponent(0.5).setStroke()
                path.stroke()
                path.lineWidth = wide * (trace.cable ? 0.9 : 1.8)
                UIColor(trace.cable ? Theme.sceneAccent : Theme.sceneWater).setStroke()
                path.stroke()
            }
        }.cgImage
    }
}

extension Theme {
    /// Трубы поверх фото и камеры; провода — `sceneAccent`.
    static let sceneWater = Color(uiColor: UIColor(red: 0.36, green: 0.72, blue: 1, alpha: 1))
}

extension ProjectPhoto {
    /// Обведённое на фото: провода и трубы.
    var traces: [PhotoTrace] {
        func lines(_ list: [[Double]]?, cable: Bool) -> [PhotoTrace] {
            (list ?? []).map { marks in PhotoTrace(cable: cable, points: stride(from: 0, to: marks.count - 1, by: 2).map { CGPoint(x: marks[$0], y: marks[$0 + 1]) }) }.filter { $0.points.count > 1 }
        }
        return lines(cables, cable: true) + lines(pipes, cable: false)
    }

    mutating func trace(_ list: [PhotoTrace]) {
        let wires = list.filter(\.cable).map(\.marks), tubes = list.filter { !$0.cable }.map(\.marks)
        cables = wires.isEmpty ? nil : wires
        pipes = tubes.isEmpty ? nil : tubes
    }
}

extension AppStore {
    /// Фото до отделки этой комнаты (или стены), свежие первыми.
    func openWallPhotos(_ room: UUID, wall: Int? = nil) -> [ProjectPhoto] {
        roomPhotos(room).filter { $0.hidden == true && (wall == nil || $0.wall == nil || $0.wall == wall) }.sorted { $0.date > $1.date }
    }
}

// MARK: - Где лежит снимок

@MainActor final class LensPin: ObservableObject {
    /// Снимок лёг на стену.
    @Published private(set) var isPinned = false
    /// Стена под прицелом найдена — есть на что класть.
    @Published private(set) var wallSeen = false
    /// Телефон узнал место сам.
    @Published private(set) var byItself = false

    /// Снимок на плоскости стены, м от `origin`: вдоль `run` и вверх.
    private(set) var place: PhotoOnWall?
    private(set) var origin = SIMD3<Double>.zero
    private(set) var run = SIMD3<Double>(1, 0, 0)
    private var normal = SIMD3<Double>(0, 0, 1)

    private var photo: LensPhoto?
    private weak var stage: CameraStage?
    private var busy = false
    private var lastTry = 0.0
    /// Прошлая догадка: верим, когда две подряд сошлись.
    private var guess: [SIMD3<Double>]?
    /// Человек правит сам — телефон не мешает.
    private var byHand = false

    /// Начало отсчёта — далеко внизу слева: отрицательных мест на стене не бывает.
    private static let far = 10.0

    func start(_ stage: CameraStage) {
        self.stage = stage
        stage.onTick = { [weak self] frame in self?.tick(frame) }
    }

    func use(_ photo: LensPhoto, keep: Bool = false) {
        self.photo = photo
        if !keep { release(byHand: false) }
    }

    func release(byHand: Bool) {
        self.byHand = byHand
        (isPinned, byItself, place, guess) = (false, false, nil, nil)
    }

    private func tick(_ frame: ARFrame) {
        guard !isPinned, let stage, let view = stage.view else { return }
        let hit = view.raycast(from: stage.middle, allowing: .existingPlaneGeometry, alignment: .vertical).first
            ?? view.raycast(from: stage.middle, allowing: .estimatedPlane, alignment: .vertical).first
        guard let m = hit?.worldTransform.columns else { if wallSeen { wallSeen = false }; return }
        var out = SIMD3(Double(m.1.x), 0, Double(m.1.z))
        let size = LevelMath.length(out), eye = CameraStage.wide(frame.camera.transform.columns.3), spot = CameraStage.wide(m.3)
        guard size > 0.7 else { if wallSeen { wallSeen = false }; return }
        out /= size
        if ((eye - spot) * out).sum() < 0 { out = -out }
        normal = out
        run = SIMD3(out.z, 0, -out.x)
        origin = spot - run * Self.far - SIMD3(0, Self.far, 0)
        if !wallSeen { wallSeen = true }
        search(frame, eye: eye)
    }

    // MARK: Телефон узнаёт место

    private func search(_ frame: ARFrame, eye: SIMD3<Double>) {
        guard !busy, !byHand, let photo, frame.timestamp - lastTry > 1 else { return }
        lastTry = frame.timestamp
        busy = true
        let axes = frame.camera.transform.columns, lens = frame.camera.intrinsics.columns, size = frame.camera.imageResolution
        let camera = FrameCamera(right: CameraStage.wide(axes.0), up: CameraStage.wide(axes.1), back: CameraStage.wide(axes.2), eye: eye,
                                 fx: Double(lens.0.x), fy: Double(lens.1.y), cx: Double(lens.2.x), cy: Double(lens.2.y), width: Double(size.width), height: Double(size.height))
        let picture = HouseBuildBox(value: frame.capturedImage), wall = (normal, ((eye - origin) * normal).sum())
        Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) { LensPin.match(photo, picture.value, turn: camera.turn) }.value
            guard let self else { return }
            self.busy = false
            guard let found, !self.isPinned, !self.byHand else { self.guess = nil; return }
            let across = found.across, down = found.down
            let corners = found.corners.compactMap { camera.hit(camera.ray(Double($0.x) * Double(across), Double($0.y) * Double(down), across: across, down: down), normal: wall.0, distance: wall.1) }
            guard corners.count == 4 else { self.guess = nil; return }
            if let last = self.guess, zip(last, corners).allSatisfy({ LevelMath.length($0 - $1) < 0.12 }) {
                self.lay(corners)
                self.byItself = self.isPinned
            } else {
                self.guess = corners
            }
        }
    }

    private struct Match: Sendable { let corners: [CGPoint]; let across: Int; let down: Int }

    /// Углы старого снимка в прямом кадре камеры, доли; nil — не сошлось.
    nonisolated private static func match(_ photo: LensPhoto, _ buffer: CVPixelBuffer, turn: LumaPatch.Turn) -> Match? {
        let side: CGImagePropertyOrientation
        switch turn {
        case .none: side = .up
        case .right: side = .right
        case .half: side = .down
        case .left: side = .left
        }
        let upright = CIImage(cvPixelBuffer: buffer).oriented(side), scale = 900 / max(upright.extent.width, upright.extent.height)
        let small = upright.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let fresh = CIContext(options: nil).createCGImage(small, from: small.extent) else { return nil }
        let width = CGFloat(fresh.width), height = CGFloat(fresh.height)
        // Старый снимок — в размер кадра: лишнее срезается, но где его настоящие углы, помним.
        let fill = max(width / photo.size.width, height / photo.size.height), wide = photo.size.width * fill, tall = photo.size.height * fill
        let left = (width - wide) / 2, top = (height - tall) / 2
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let framed = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { _ in
            UIImage(cgImage: photo.plain).draw(in: CGRect(x: left, y: top, width: wide, height: tall))
        }.cgImage
        guard let framed else { return nil }
        let request = VNHomographicImageRegistrationRequest(targetedCGImage: framed, options: [:])
        guard (try? VNImageRequestHandler(cgImage: fresh, options: [:]).perform([request])) != nil, let warp = request.results?.first?.warpTransform else { return nil }
        // У Vision начало координат — снизу слева.
        func move(_ x: CGFloat, _ y: CGFloat) -> CGPoint? {
            let point = warp * SIMD3<Float>(Float(x), Float(height - y), 1)
            guard abs(point.z) > 1e-6 else { return nil }
            return CGPoint(x: CGFloat(point.x / point.z) / width, y: 1 - CGFloat(point.y / point.z) / height)
        }
        func quad(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> [CGPoint] { [move(x0, y0), move(x1, y0), move(x1, y1), move(x0, y1)].compactMap { $0 } }
        guard WallLens.isSane(quad(0, 0, width, height)) else { return nil }
        let corners = quad(left, top, left + wide, top + tall)
        return corners.count == 4 ? Match(corners: corners, across: fresh.width, down: fresh.height) : nil
    }

    // MARK: Руками

    /// «Совпало»: старый снимок лежит на экране в `rect` — кладём его на стену там, где его видно.
    func pin(_ rect: CGRect) -> Bool {
        guard let stage, wallSeen else { return false }
        let corners = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
        let places = corners.compactMap { corner in stage.ray(corner).flatMap { hit($0.eye, $0.ray) } }
        guard places.count == 4 else { return false }
        lay(places)
        return isPinned
    }

    private func lay(_ corners: [SIMD3<Double>]) {
        guard let place = PhotoOnWall(corners.map { p in CGPoint(x: ((p - origin) * run).sum(), y: p.y - origin.y) }) else { return }
        self.place = place
        guess = nil
        isPinned = true
        Haptics.success()
    }

    private func hit(_ eye: SIMD3<Double>, _ ray: SIMD3<Double>) -> SIMD3<Double>? {
        let toward = (ray * normal).sum()
        guard toward < -0.05 else { return nil }
        return eye + ray * (((eye - origin) * normal).sum() / -toward)
    }

    // MARK: Для рисунка и вопроса

    /// Снимок → экран прямо сейчас.
    func warp(_ screen: ScreenView) -> QuadWarp? {
        guard let onWall = place?.warp, let wall = QuadWarp.wall(origin: origin, run: run, matrix: screen.matrix, size: screen.size) else { return nil }
        return onWall.then(wall)
    }

    /// Точка стены под пальцем, м.
    func spot(_ point: CGPoint) -> WallGuide.Point? {
        guard isPinned, let look = stage?.ray(point), let p = hit(look.eye, look.ray) else { return nil }
        return WallGuide.Point(along: ((p - origin) * run).sum(), up: p.y - origin.y)
    }

    func world(_ spot: WallGuide.Point) -> SIMD3<Double> { origin + run * spot.along + SIMD3(0, spot.up, 0) }

    /// Обведённое на снимке — уже на стене.
    var lines: [WallGuide.Line] {
        guard let place, let photo else { return [] }
        return photo.traces.map { trace in WallGuide.Line(cable: trace.cable, points: trace.points.compactMap { place.metres($0) }) }.filter { $0.points.count > 1 }
    }
}

// MARK: - Экран

struct WallLensLive: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    /// Фото до отделки, свежие первыми.
    let photos: [ProjectPhoto]
    /// Есть и свежий снимок — можно посмотреть по двум фото, не подходя к стене.
    var pair: (() -> Void)?

    @StateObject private var stage = CameraStage(pace: 0.25)
    @StateObject private var pin = LensPin()
    @State private var chosen: UUID?
    @State private var picture: LensPhoto?
    @State private var missing = false
    @State private var lens: CGPoint?
    @State private var asked: WallGuide.Point?
    @State private var answer: WallProbe?
    @State private var tracing = false
    /// «Совпало» не вышло: сбоку от стены снимок не положить.
    @State private var trouble = false
    @State private var room = CGSize.zero

    private var photo: ProjectPhoto? { store.projectPhotos.first { $0.id == (chosen ?? photos.first?.id) } }

    var body: some View {
        CameraStageScreen(stage: stage, title: "Лупа на стене", hint: hint, icon: pin.isPinned ? "hand.tap" : "viewfinder", place: .wallLens, close: { dismiss() }) {
            GeometryReader { box in over(box.size).onAppear { room = box.size }.onChange(of: box.size) { _, now in room = now } }
        } bottom: {
            VStack(spacing: 10) {
                if let answer { probe(answer) }
                if pin.isPinned { laid } else { looking }
                Text("Это ваше фото, а не расчёт. Перед сверлением проверьте детектором.").font(.footnote.weight(.semibold)).foregroundStyle(Theme.onScene)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14).padding(.vertical, 8).background(Theme.darkGlass, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .environment(\.colorScheme, .dark)
        }
        .onAppear {
            pin.start(stage)
            stage.remembers = { pin.isPinned }
            stage.onFresh = {
                (asked, answer) = (nil, nil)
                pin.release(byHand: false)
            }
        }
        .task(id: photo?.id) { await load(keep: false) }
        .task(id: trouble) {
            guard trouble else { return }
            try? await Task.sleep(for: .seconds(4))
            trouble = false
        }
        .sheet(isPresented: $tracing) {
            if let photo, let url = store.projectPhotoURL(photo) {
                PhotoTraceView(url: url, traces: photo.traces) { made in
                    store.changeProjectPhoto(photo.id) { $0.trace(made) }
                    Task { await load(keep: true); ask(asked) }
                }
            }
        }
        .helperScreen("Лупа на стене")
    }

    private var hint: String? {
        if missing { return "Снимок не открылся: его могло не быть на этом iPhone" }
        if pin.isPinned { return asked == nil ? "Ведите лупу пальцем. Коснитесь стены — скажем, что рядом" : nil }
        if trouble { return "Встаньте прямо напротив стены и нажмите ещё раз" }
        return pin.wallSeen ? "Встаньте туда, откуда снимали: окно и углы должны лечь друг на друга" : "Наведите iPhone на стену"
    }

    // MARK: Поверх камеры

    @ViewBuilder private func over(_ size: CGSize) -> some View {
        let spot = lens ?? CGPoint(x: size.width / 2, y: size.height * 0.42), side = min(size.width, size.height) * 0.56
        ZStack {
            if let picture {
                if pin.isPinned {
                    LensLayer(stage: stage, pin: pin, image: picture.shown, spot: spot, side: side)
                    Circle().strokeBorder(Theme.sceneAccent, lineWidth: 4).frame(width: side + 8, height: side + 8).shadow(color: .black.opacity(0.35), radius: 10).position(spot)
                    CameraCanvas(stage: stage) { context, screen in mark(context, screen) }
                } else {
                    let rect = Self.ghost(picture.size, size)
                    Image(decorative: picture.plain, scale: 1).resizable().frame(width: rect.width, height: rect.height).opacity(0.5)
                        .overlay { Rectangle().strokeBorder(Theme.onScene.opacity(0.8), lineWidth: 2) }
                        .position(x: rect.midX, y: rect.midY)
                }
            }
        }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 6).onChanged { drag in if pin.isPinned { lens = drag.location } })
        .onTapGesture(coordinateSpace: .local) { place in if pin.isPinned { ask(pin.spot(place)) } }
        .accessibilityElement()
        .accessibilityLabel(Text("Лупа по стене"))
    }

    /// Старый снимок на экране — целиком, во всю ширину или высоту.
    static func ghost(_ picture: CGSize, _ size: CGSize) -> CGRect {
        let scale = min(size.width / max(1, picture.width), size.height / max(1, picture.height)), wide = picture.width * scale, tall = picture.height * scale
        return CGRect(x: (size.width - wide) / 2, y: (size.height - tall) / 2, width: wide, height: tall)
    }

    private func mark(_ context: GraphicsContext, _ screen: ScreenView) {
        guard let asked, let answer, let at = screen.point(pin.world(asked)) else { return }
        let tone = answer.isClose ? Theme.sceneDanger : Theme.sceneAccent
        if let move = answer.move {
            var next = asked
            switch move.side {
            case .left: next.along -= move.by
            case .right: next.along += move.by
            case .up: next.up += move.by
            case .down: next.up -= move.by
            }
            if let to = screen.point(pin.world(next)) {
                var way = Path()
                way.move(to: at); way.addLine(to: to)
                context.stroke(way, with: .color(Theme.onScene), style: StrokeStyle(lineWidth: 4, lineCap: .round, dash: [8, 8]))
                context.stroke(Path(ellipseIn: CGRect(x: to.x - 12, y: to.y - 12, width: 24, height: 24)), with: .color(Theme.onScene), lineWidth: 4)
            }
        }
        context.fill(Path(ellipseIn: CGRect(x: at.x - 9, y: at.y - 9, width: 18, height: 18)), with: .color(tone))
        context.stroke(Path(ellipseIn: CGRect(x: at.x - 13, y: at.y - 13, width: 26, height: 26)), with: .color(Theme.onScene), lineWidth: 3)
    }

    // MARK: Низ

    private var looking: some View {
        VStack(spacing: 10) {
            if photos.count > 1 { chooser }
            MaketButton(title: "Совпало", icon: "checkmark", fill: true) {
                guard let picture else { return }
                trouble = !pin.pin(Self.ghost(picture.size, room))
                if trouble { Haptics.warning() }
            }
            .disabled(!pin.wallSeen || picture == nil)
            if let pair { MaketLink("Посмотреть по двум фото") { dismiss(); pair() } }
        }
    }

    private var chooser: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(photos) { item in
                    GlassChip(item.date.formatted(date: .abbreviated, time: .omitted), selected: item.id == photo?.id) { chosen = item.id }
                }
            }
        }
    }

    private var laid: some View {
        MaketButtonRow {
            MaketButton(title: photo?.traces.isEmpty == false ? "Провода и трубы" : "Обвести провода", icon: "scribble", primary: photo?.traces.isEmpty != false, fill: true) { tracing = true }
            MaketButton(title: "Поправить", icon: "arrow.up.and.down.and.arrow.left.and.right", primary: false, fill: true) {
                (asked, answer) = (nil, nil)
                pin.release(byHand: true)
            }
        }
    }

    private func probe(_ answer: WallProbe) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: answer.isClose ? "exclamationmark" : "eye").font(.headline).foregroundStyle(answer.isClose ? Theme.onScene : Theme.onAccent)
                .frame(width: 40, height: 40).background(answer.isClose ? Theme.Day.danger : Theme.fill, in: Circle()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: answer.title).font(.headline.weight(.semibold)).foregroundStyle(Theme.onScene)
                Text(verbatim: answer.nearest == nil ? "Обведите на фото провода и трубы — будет видно, сколько до них.".tr : answer.advice).font(.subheadline).foregroundStyle(Theme.onScene.opacity(0.9))
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(14).background(Theme.darkGlass, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func ask(_ spot: WallGuide.Point?) {
        asked = spot
        answer = spot.map { WallProbe(at: $0, lines: pin.lines) }
        if let answer { if answer.isClose { Haptics.warning() } else { Haptics.selection() } }
    }

    private func load(keep: Bool) async {
        guard let photo, let url = store.projectPhotoURL(photo) else { missing = true; return }
        let traces = photo.traces
        let made = await Task.detached(priority: .userInitiated) { LensPhoto.make(url, traces) }.value
        // Пока читали, выбрали другой снимок: этот уже не нужен.
        guard photo.id == self.photo?.id else { return }
        missing = made == nil
        picture = made
        if let made { pin.use(made, keep: keep) }
        if !keep { (asked, answer) = (nil, nil) }
    }
}

/// Старый снимок, лежащий на стене, в круге лупы: сдвигается вместе с каждым кадром камеры.
private struct LensLayer: UIViewRepresentable {
    let stage: CameraStage
    let pin: LensPin
    let image: CGImage
    let spot: CGPoint
    let side: CGFloat

    final class Host: UIView {
        let photo = CALayer()
        let ring = CAShapeLayer()
        var update: ((Host) -> Void)?
        private var link: CADisplayLink?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            photo.anchorPoint = .zero
            photo.position = .zero
            layer.addSublayer(photo)
            layer.mask = ring
        }
        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            link?.invalidate()
            link = nil
            guard window != nil else { return }
            let made = CADisplayLink(target: self, selector: #selector(step))
            made.add(to: .main, forMode: .common)
            link = made
        }

        @objc private func step() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            update?(self)
            CATransaction.commit()
        }
    }

    func makeUIView(context: Context) -> Host { Host() }

    func updateUIView(_ host: Host, context: Context) {
        let size = CGSize(width: image.width, height: image.height), circle = CGRect(x: spot.x - side / 2, y: spot.y - side / 2, width: side, height: side)
        host.update = { [weak stage, weak pin] host in
            host.photo.contents = image
            host.photo.bounds = CGRect(origin: .zero, size: size)
            host.ring.path = CGPath(ellipseIn: circle, transform: nil)
            guard let screen = stage?.screen, let n = pin?.warp(screen)?.layer(size) else { host.photo.isHidden = true; return }
            host.photo.isHidden = false
            let v = n.map { CGFloat($0) }
            var way = CATransform3DIdentity
            (way.m11, way.m12, way.m13, way.m14) = (v[0], v[1], v[2], v[3])
            (way.m21, way.m22, way.m23, way.m24) = (v[4], v[5], v[6], v[7])
            (way.m31, way.m32, way.m33, way.m34) = (v[8], v[9], v[10], v[11])
            (way.m41, way.m42, way.m43, way.m44) = (v[12], v[13], v[14], v[15])
            host.photo.transform = way
        }
    }
}

// MARK: - Обвести провода и трубы на своём фото

struct PhotoTraceView: View {
    @Environment(\.dismiss) private var dismiss
    let url: URL
    let done: ([PhotoTrace]) -> Void
    @State private var traces: [PhotoTrace]
    /// Обведённое раньше: пока новое не сохранили «Готово», лист смахиванием не закрыть.
    @State private var start: [PhotoTrace]
    @State private var cable = true
    @State private var drawing: [CGPoint] = []
    @State private var image: UIImage?

    init(url: URL, traces: [PhotoTrace], done: @escaping ([PhotoTrace]) -> Void) {
        self.url = url
        self.done = done
        _traces = State(initialValue: traces)
        _start = State(initialValue: traces)
    }

    var body: some View {
        VStack(spacing: 14) {
            MaketSegments(selection: $cable, items: [(true, "Провод", nil), (false, "Труба", nil)], fill: true)
            Group {
                if let image { board(image) } else { ProgressView().controlSize(.large) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Text("Ведите пальцем вдоль провода или трубы — по одной линии.").font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            MaketButtonRow {
                MaketButton(title: "Убрать последнюю", icon: "arrow.uturn.backward", primary: false, fill: true) { if !traces.isEmpty { traces.removeLast() } }.disabled(traces.isEmpty)
                MaketButton(title: "Готово", icon: "checkmark", fill: true) { Haptics.success(); done(traces); dismiss() }
            }
        }
        .padding(20)
        .screenBackground()
        .interactiveDismissDisabled(traces != start || !drawing.isEmpty)
        .task {
            let source = url
            let made = await Task.detached(priority: .userInitiated) { ReelImages.downsample(source, maxPixel: 1600).map { HouseBuildBox(value: UIImage(cgImage: $0)) } }.value
            image = made?.value
        }
        .helperScreen("Обвести провода и трубы")
    }

    private func board(_ image: UIImage) -> some View {
        Image(uiImage: image).resizable().scaledToFit()
            .overlay {
                GeometryReader { box in
                    let size = box.size
                    Canvas { context, _ in
                        for trace in traces { stroke(context, trace.points, cable: trace.cable, size) }
                        stroke(context, drawing, cable: cable, size)
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 2).onChanged { drag in
                        guard size.width > 0, size.height > 0 else { return }
                        drawing.append(CGPoint(x: min(max(drag.location.x / size.width, 0), 1), y: min(max(drag.location.y / size.height, 0), 1)))
                    }.onEnded { _ in
                        let line = PhotoTrace.smooth(drawing)
                        drawing = []
                        guard line.count > 1, let a = line.first, let b = line.last, hypot(a.x - b.x, a.y - b.y) > 0.01 || line.count > 2 else { return }
                        Haptics.tap()
                        traces.append(PhotoTrace(cable: cable, points: line))
                    })
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .accessibilityLabel(Text("Фото стены до отделки"))
    }

    private func stroke(_ context: GraphicsContext, _ points: [CGPoint], cable: Bool, _ size: CGSize) {
        guard points.count > 1 else { return }
        var path = Path()
        for (index, point) in points.enumerated() {
            let at = CGPoint(x: point.x * size.width, y: point.y * size.height)
            if index == 0 { path.move(to: at) } else { path.addLine(to: at) }
        }
        context.stroke(path, with: .color(.black.opacity(0.5)), style: StrokeStyle(lineWidth: cable ? 7 : 11, lineCap: .round, lineJoin: .round))
        context.stroke(path, with: .color(cable ? Theme.sceneAccent : Theme.sceneWater), style: StrokeStyle(lineWidth: cable ? 4 : 8, lineCap: .round, lineJoin: .round))
    }
}
