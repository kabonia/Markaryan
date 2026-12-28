import ARKit
import RealityKit
import SwiftUI

// MARK: - «Дом снаружи»: стены, окна и скаты обводятся золотом, пока человек идёт
//
// Плоскости стен, окон и дверей находит ARKit, скаты — датчик глубины (до пяти метров: высокую крышу с земли он видит не всегда).
// Что из них дом, решает Core/HouseOutline. Линии стоят в мире, а не на экране: отошли в сторону — они остались на стене.

@MainActor final class HouseOutlineModel: ObservableObject {
    @Published private(set) var outline = HouseOutline()
    @Published private(set) var draft: HouseOutline.Draft?

    private weak var view: ARView?
    private weak var recorder: HouseScanRecorder?
    private var root: AnchorEntity?
    private var bars: [(line: HouseOutline.Line, bar: ModelEntity)] = []
    private var watch: Task<Void, Never>?
    private var slopes: [HouseOutline.Slope] = []
    private var slopesAt = Date.distantPast
    private var reading = false
    /// Земля по обходу — самая низкая найденная горизонтальная плоскость.
    private(set) var ground: Float = -1.4

    private static let thick: Float = 0.045
    private let mesh = MeshResource.generateBox(size: 1)
    private let gold = UnlitMaterial(color: Brand.markFill)

    func attach(_ view: ARView, _ recorder: HouseScanRecorder) {
        self.view = view
        self.recorder = recorder
        let root = AnchorEntity(world: .zero)
        view.scene.addAnchor(root)
        self.root = root
        bars = []
        watch?.cancel()
        // Два раза в секунду: стены растут медленнее, чем идёт человек, а телефону ещё писать кадры.
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                self?.look()
            }
        }
    }

    func detach() {
        watch?.cancel()
        watch = nil
    }

    private func look() {
        guard let frame = view?.session.currentFrame, let recorder else { return }
        let anchors = frame.anchors.compactMap { $0 as? ARPlaneAnchor }
        let camera = frame.camera.transform.columns.3
        let floors = anchors.filter { $0.alignment == .horizontal && $0.transform.columns.3.y < camera.y - 0.7 }
        ground = floors.map { $0.transform.columns.3.y }.min() ?? camera.y - 1.5
        let planes = anchors.compactMap(Self.plane)
        let next = HouseOutline(planes: planes, slopes: slopes, ground: ground, center: recorder.houseCenter)
        if next != outline {
            outline = next
            draw(next.lines)
        }
        let size = next.draft(ground: ground)
        if size != draft { draft = size }
        // Цветная сетка датчика нужна, пока обводить нечего: дальше снятое видно по золоту.
        if !next.isEmpty { view?.debugOptions.remove(.showSceneUnderstanding) }
        readSlopes(frame.anchors.compactMap { $0 as? ARMeshAnchor })
    }

    private static func plane(_ anchor: ARPlaneAnchor) -> HouseOutline.Plane? {
        guard anchor.alignment == .vertical else { return nil }
        let kind: HouseOutline.Kind
        switch anchor.classification {
        case .window: kind = .window
        case .door: kind = .door
        case .floor, .ceiling, .table, .seat: return nil
        default: kind = .wall
        }
        let m = anchor.transform, normal = SIMD3<Float>(m.columns.1.x, m.columns.1.y, m.columns.1.z)
        let boundary = anchor.geometry.boundaryVertices.map { v -> SIMD3<Float> in
            let w = m * SIMD4<Float>(v.x, v.y, v.z, 1)
            return SIMD3(w.x, w.y, w.z)
        }
        return HouseOutline.Plane(kind: kind, boundary: boundary, normal: normal)
    }

    // MARK: Скаты

    private func readSlopes(_ meshes: [ARMeshAnchor]) {
        guard !reading, !meshes.isEmpty, Date().timeIntervalSince(slopesAt) > 2.5 else { return }
        reading = true
        slopesAt = Date()
        let box = HouseBuildBox(value: meshes), ground = ground
        Task {
            let found = await Task.detached(priority: .utility) { HouseOutline.slopes(Self.patches(box.value, above: ground + 2.1), ground: ground) }.value
            slopes = found
            reading = false
        }
    }

    /// Каждая сороковая грань сетки выше человеческого роста: для ската хватает, а телефон не греется.
    nonisolated private static func patches(_ meshes: [ARMeshAnchor], above: Float) -> [HouseOutline.Patch] {
        var out: [HouseOutline.Patch] = []
        for anchor in meshes {
            let geometry = anchor.geometry, faces = geometry.faces, vertices = geometry.vertices, m = anchor.transform
            guard faces.bytesPerIndex == 4, faces.indexCountPerPrimitive == 3 else { continue }
            let indices = faces.buffer.contents().assumingMemoryBound(to: UInt32.self)
            func point(_ index: UInt32) -> SIMD3<Float> {
                let p = vertices.buffer.contents().advanced(by: vertices.offset + vertices.stride * Int(index)).assumingMemoryBound(to: (Float, Float, Float).self).pointee
                let w = m * SIMD4<Float>(p.0, p.1, p.2, 1)
                return SIMD3(w.x, w.y, w.z)
            }
            for f in stride(from: 0, to: faces.count, by: 40) {
                let a = point(indices[f * 3]), b = point(indices[f * 3 + 1]), c = point(indices[f * 3 + 2])
                guard a.y > above else { continue }
                out.append(HouseOutline.Patch(point: (a + b + c) / 3, normal: HouseOutline.unit(HouseOutline.cross(b - a, c - a))))
            }
        }
        return out
    }

    // MARK: Линии

    private func draw(_ lines: [HouseOutline.Line]) {
        guard let root else { return }
        var free = bars
        bars = []
        for line in lines {
            let long = simd_distance(line.a, line.b)
            guard long > 0.02 else { continue }
            let middle = (line.a + line.b) / 2, way = (line.b - line.a) / long
            let thick = line.kind == .window || line.kind == .door ? Self.thick * 0.6 : Self.thick
            var place = Transform()
            place.translation = middle
            place.rotation = simd_quatf(from: SIMD3<Float>(0, 0, 1), to: way)
            place.scale = SIMD3<Float>(thick, thick, long + thick)
            // Стена выросла — та же линия удлиняется, а не прыгает: берём ближайшую прежнюю того же направления.
            let same = free.indices.filter { index in
                let old = free[index].line, d = old.b - old.a
                return old.kind == line.kind && simd_distance((old.a + old.b) / 2, middle) < 2.5 && abs(simd_dot(simd_normalize(d), way)) > 0.9
            }
            if let index = same.min(by: { simd_distance((free[$0].line.a + free[$0].line.b) / 2, middle) < simd_distance((free[$1].line.a + free[$1].line.b) / 2, middle) }) {
                let bar = free.remove(at: index).bar
                bar.move(to: place, relativeTo: root, duration: 0.4)
                bars.append((line, bar))
            } else {
                // Новая линия вырастает из своей середины.
                let bar = ModelEntity(mesh: mesh, materials: [gold])
                var start = place
                start.scale.z = 0.05
                bar.transform = start
                root.addChild(bar)
                bar.move(to: place, relativeTo: root, duration: 0.7)
                bars.append((line, bar))
            }
        }
        for old in free { old.bar.removeFromParent() }
    }
}

// MARK: - Черновой дом на экране после обхода

/// Золотой контур снятого дома, который можно повертеть, и его примерные размеры: дом уже в телефоне, точный макет придёт позже.
struct HouseDraftCard: View {
    let outline: HouseOutline
    let draft: HouseOutline.Draft?
    @State private var turn = 0.6
    @State private var held = 0.6

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Canvas { context, size in Self.draw(outline, turn: turn, in: context, size) }
                .frame(height: 170).frame(maxWidth: .infinity)
                .background(Theme.heroPanel, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 6).onChanged { turn = held + Double($0.translation.width) * 0.01 }.onEnded { _ in held = turn })
                .accessibilityLabel(Text("Контур снятого дома"))
            if let draft {
                Text(verbatim: String(format: "Дом уже в телефоне: примерно %@ × %@, стены %@".tr, Units.length(draft.length, digits: 1), Units.length(draft.width, digits: 1),
                                      Units.length(draft.eave, digits: 1)))
                    .font(.headline).foregroundStyle(Theme.ink)
            }
            Text("Это черновик по камере. Точные размеры, крыша и окна — в макете, он готов через 1–3 минуты после отправки.")
                .font(.subheadline).foregroundStyle(Theme.muted)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private static func draw(_ outline: HouseOutline, turn: Double, in context: GraphicsContext, _ size: CGSize) {
        let lines = outline.lines
        guard !lines.isEmpty else { return }
        let points = lines.flatMap { [$0.a, $0.b] }
        let middle = points.reduce(SIMD3<Float>(0, 0, 0), +) / Float(points.count)
        let c = cos(turn), s = sin(turn), tilt = 0.42
        func flat(_ p: SIMD3<Float>) -> CGPoint {
            let x = Double(p.x - middle.x), y = Double(p.y - middle.y), z = Double(p.z - middle.z)
            return CGPoint(x: x * c - z * s, y: -(y * cos(tilt)) + (x * s + z * c) * sin(tilt))
        }
        let shown = points.map(flat), xs = shown.map(\.x), ys = shown.map(\.y)
        let wide = max(0.5, (xs.max() ?? 1) - (xs.min() ?? 0)), tall = max(0.5, (ys.max() ?? 1) - (ys.min() ?? 0))
        let scale = min((size.width - 36) / wide, (size.height - 28) / tall)
        let cx = ((xs.max() ?? 0) + (xs.min() ?? 0)) / 2, cy = ((ys.max() ?? 0) + (ys.min() ?? 0)) / 2
        func at(_ p: SIMD3<Float>) -> CGPoint {
            let q = flat(p)
            return CGPoint(x: size.width / 2 + (q.x - cx) * scale, y: size.height / 2 + (q.y - cy) * scale)
        }
        for line in lines {
            var path = Path()
            path.move(to: at(line.a))
            path.addLine(to: at(line.b))
            let thin = line.kind == .window || line.kind == .door
            context.stroke(path, with: .color(thin ? Theme.onHero.opacity(0.8) : Theme.sceneAccent), style: StrokeStyle(lineWidth: thin ? 1.2 : 2.2, lineCap: .round))
        }
    }
}
