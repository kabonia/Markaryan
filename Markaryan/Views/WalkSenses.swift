import CoreMotion
import SceneKit
import SwiftUI

// MARK: - Прогулка: взгляд за телефоном, касание стены, пола и двери, новая отделка на ходу

/// Датчик положения телефона. Разрешения не нужны: это не «Движение и фитнес».
@MainActor final class WalkGazeSensor {
    private static let key = "walk.gaze"
    /// Включено у всех, пока человек не выключит.
    static var wanted: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }

    private let manager = CMMotionManager()
    private var tracker = WalkGazeTracker()

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        tracker.reset()
        manager.deviceMotionUpdateInterval = 1.0 / 60
        manager.startDeviceMotionUpdates(using: .xArbitraryZVertical)
    }

    func stop() {
        if manager.isDeviceMotionActive { manager.stopDeviceMotionUpdates() }
    }

    /// Сколько повернулся телефон с прошлого кадра.
    func next() -> (yaw: Double, pitch: Double)? {
        guard let q = manager.deviceMotion?.attitude.quaternion else { return nil }
        let look = WalkGaze.direction(x: q.x, y: q.y, z: q.z, w: q.w)
        return tracker.feed(yaw: look.yaw, pitch: look.pitch, steady: look.steady)
    }
}

/// Что под пальцем в прогулке.
struct WalkTouch: Equatable {
    enum Kind { case floor, wall, thing }
    var kind: Kind
    var room: Int?
    var point: PlanPoint
    var height: Double

    @MainActor static func find(in view: SCNView, at spot: CGPoint) -> WalkTouch? {
        let hits = view.hitTest(spot, options: [.searchMode: SCNHitTestSearchMode.all.rawValue, .ignoreHiddenNodes: true])
        for hit in hits {
            var room: Int?, thing = false, skip = false
            var node: SCNNode? = hit.node
            while let current = node {
                if let name = current.name {
                    if name.hasPrefix("furniture-") || name.hasPrefix("scan-") { thing = true }
                    if name == WalkCompany.nodeName { skip = true }
                    if name.hasPrefix("room-") { room = Int(name.dropFirst(5).prefix { $0.isNumber }); break }
                }
                node = current.parent
            }
            if skip { continue }
            let n = hit.worldNormal, p = hit.worldCoordinates
            let point = PlanPoint(x: Double(p.x), y: Double(p.z))
            // На улице комнат нет: идём туда, куда коснулись.
            guard room != nil else { return abs(n.y) > 0.7 ? WalkTouch(kind: .floor, room: nil, point: point, height: Double(p.y)) : nil }
            let kind: Kind = thing ? .thing : abs(n.y) > 0.7 && p.y < 0.2 ? .floor : abs(n.y) < 0.35 ? .wall : .thing
            return WalkTouch(kind: kind, room: room, point: point, height: Double(p.y))
        }
        return nil
    }
}

/// Качество картинки прогулки: начинает с полного, медленный телефон сам снимает тени в углах, потом свечение.
final class WalkQuality: NSObject, SCNSceneRendererDelegate, @unchecked Sendable {
    private let watch: SceneQualityWatch

    @MainActor init(_ lens: SCNCamera) {
        let shade = lens.screenSpaceAmbientOcclusionIntensity
        nonisolated(unsafe) let lens = lens
        let apply: @MainActor (SceneQuality) -> Void = { level in
            lens.bloomIntensity = level > .plain ? 0.14 : 0
            lens.screenSpaceAmbientOcclusionIntensity = level == .full ? shade : 0
        }
        watch = SceneQualityWatch(lowered: apply)
        super.init()
        apply(watch.level)
    }

    func renderer(_ renderer: any SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) { watch.frame(at: time) }
}

// MARK: - Перекрасить, не выходя из прогулки

struct WalkPainting: Equatable {
    var room: Int
    var surface = AssistantSurface.walls

    /// У комнаты ещё нет дизайна: отделка живёт в своём, с мебелью скана.
    @MainActor static func blank(for plan: FloorPlan) -> DesignProposal {
        var blank = DesignProposal()
        blank.title = "Мой дизайн".tr
        blank.furniture = ProStudioController.scannedFurniture(plan)
        blank.layoutVersion = 2
        return blank
    }
}

/// Полоса красок и полов внизу прогулки: коснулись образца — комната уже такая. Прогулка видна целиком.
struct WalkPaintStrip: View {
    @ObservedObject var model: WalkthroughModel
    let painting: WalkPainting
    @EnvironmentObject private var store: AppStore
    @AppStorage(OwnPaints.key) private var ownPaints = ""
    /// Какой была комната до каждой правки и что перекрасили — для «Отменить».
    @State private var history: [(plan: FloorPlan, surface: AssistantSurface)] = []
    /// Вариант, который появился в комнате от этих правок.
    @State private var made: UUID?

    private var design: DesignProposal? { model.design(of: painting.room) }
    private var name: String { model.map.rooms.indices.contains(painting.room) ? model.map.rooms[painting.room].name.tr : "" }
    private var saved: Bool { model.map.rooms.indices.contains(painting.room) && store.planInAnyObject(model.map.rooms[painting.room].id) != nil }
    private var surface: Binding<AssistantSurface> {
        Binding(get: { painting.surface }, set: { value in model.painting?.surface = value })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(verbatim: name).maketFont(21, .semibold, relativeTo: .title3).tracking(-0.4).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.75)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                if !history.isEmpty {
                    Button { undo() } label: {
                        Image(systemName: "arrow.uturn.backward").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.ink)
                            .frame(width: 46, height: 46).background(Theme.panelRaised, in: Circle())
                    }
                    .accessibilityLabel(Text("Отменить"))
                }
                StudioDoneButton { withAnimation(.snappy) { model.painting = nil } }
            }
            .padding(.horizontal, 20)
            PillSegmented(selection: surface, segments: [PillSegment("Стены", value: AssistantSurface.walls), PillSegment("Пол", value: AssistantSurface.floor)], style: .neutral)
                .padding(.horizontal, 20)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) { swatches }.padding(.horizontal, 20)
            }
            if !saved {
                Text("Меняется только здесь: сама комната — не из ваших объектов.").captionStyle().padding(.horizontal, 20)
            }
        }
        .padding(.top, 14).padding(.bottom, 12)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 34, style: .continuous))
        .shadow(color: Theme.raisedShadow, radius: 18, y: -2)
        .padding(.horizontal, 8).padding(.bottom, 4)
        .onChange(of: painting.room) { _, _ in history = []; made = nil }
    }

    @ViewBuilder private var swatches: some View {
        if painting.surface == .floor {
            ForEach(FinishCatalog.floors) { item in
                swatch(item.name, color: Color(hex: FinishNames.floors[item.id]?.hex ?? "#999999") ?? .gray, image: ProStudioView.floorImage(item),
                       on: design?.floor.pattern == item.id) { lay(item) }
            }
        } else {
            ForEach(OwnPaints.read(ownPaints).map { FinishSwatch(id: "own-" + $0.hex, name: $0.name, hex: $0.hex) } + FinishCatalog.walls) { item in
                swatch(item.name, color: item.color, on: design?.walls.color == item.hex && (design?.walls.pattern ?? "").isEmpty) { paint(item) }
            }
            ForEach(WallFinishCatalog.all) { item in
                swatch(item.name, color: Color(hex: item.hex) ?? .gray, finish: item, on: design?.walls.pattern == item.id) { cover(item) }
            }
        }
    }

    private func swatch(_ name: String, color: Color, image: UIImage? = nil, finish: WallFinish? = nil, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.selection(); action() } label: {
            VStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(color)
                    .overlay { if let finish { WallFinishPicture(finish: finish) } else if let image { Image(uiImage: image).resizable().scaledToFill() } }
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(on ? Theme.pick : Theme.hairline, lineWidth: on ? 3 : 1))
                Text(name.tr).maketFont(13, on ? .bold : .semibold, relativeTo: .footnote).foregroundStyle(on ? Theme.ink : Theme.inkSecondary)
                    .lineLimit(2).multilineTextAlignment(.center).frame(width: 76)
            }
        }
        .buttonStyle(.pressScale)
        .accessibilityLabel(Text(name.tr))
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private func paint(_ item: FinishSwatch) {
        change { design in
            design.walls.pattern = ""
            design.walls.material = "Краска: \(item.name)"
            design.walls.color = item.hex
            design.walls.english = "smooth matte painted walls in \(item.hex) colour"
        }
    }

    private func cover(_ item: WallFinish) {
        change { design in
            design.walls.pattern = item.id
            design.walls.material = item.name
            design.walls.color = item.hex
            design.walls.english = item.english
        }
    }

    private func lay(_ item: FinishFloor) {
        change { design in
            design.floor.pattern = item.id
            design.floor.material = item.name
            design.floor.color = FinishNames.floors[item.id]?.hex ?? design.floor.color
            design.floor.english = FinishNames.floors[item.id]?.english ?? ""
        }
    }

    private func change(_ edit: (inout DesignProposal) -> Void) {
        guard model.map.rooms.indices.contains(painting.room) else { return }
        let before = model.map.rooms[painting.room].plan
        guard let after = model.refinish(painting.room, edit) else { return }
        history.append((before, painting.surface))
        save(after, painting.surface)
        store.track("walk_repaint")
    }

    private func undo() {
        guard let before = history.popLast() else { return }
        Haptics.tap()
        model.show(before.plan, room: painting.room)
        save(before.plan, before.surface)
    }

    /// Отделка — в саму комнату: она же в студии, смете и рендерах. Мебель и остальное в комнате не трогаем.
    private func save(_ plan: FloorPlan, _ surface: AssistantSurface) {
        model.company?.repainted(room: painting.room, level: model.level, design: plan.proposals.last ?? WalkPainting.blank(for: plan))
        guard var stored = store.planInAnyObject(plan.id) else { return }
        if history.isEmpty, let made {
            // Отменили первую правку комнаты без дизайна: своего дизайна у неё снова нет.
            stored.removeProposal(made)
            self.made = nil
        } else if let design = plan.proposals.last {
            if !stored.proposals.contains(where: { $0.id == design.id }) { made = design.id }
            stored.repaint(surface == .floor ? \.floor : \.walls, as: design)
        } else { return }
        store.updatePlanInAnyObject(stored)
    }
}
