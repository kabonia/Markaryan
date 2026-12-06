import SwiftUI
import SceneKit

// MARK: - Прогулка по квартире: вместо «выйти на улицу» — к окнам и на балкон. Полоса «Окна» (по чипу на окно:
// «Кухня · юг», «Лоджия»), ограждение балкона у остекления в пол, двор под окнами первого этажа.

/// Полоса внизу прогулки квартиры: «На балкон» / «Вид из окна» первым, дальше — каждое окно.
struct WindowStopsBar: View {
    @ObservedObject var model: WalkthroughModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Text("Окна:").font(.caption.weight(.semibold)).foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
                if let first = model.windowSpots.first {
                    chip(first.balcony ? "На балкон".tr : "Вид из окна".tr, icon: first.balcony ? "sun.horizon.fill" : "window.casement", primary: true) {
                        model.goToWindow(first)
                    }
                    .appearStagger(index: 0)
                }
                // Первое окно — уже за кнопкой «На балкон» / «Вид из окна».
                ForEach(Array(model.windowSpots.enumerated().dropFirst()), id: \.offset) { index, spot in
                    chip(Self.title(spot), icon: spot.balcony ? "sun.horizon" : "window.casement", primary: false) { model.goToWindow(spot) }
                        .appearStagger(index: index)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    /// «Кухня · юг»; балкон — просто его имя.
    static func title(_ spot: WindowSpot) -> String {
        spot.balcony ? spot.roomName.tr : spot.roomName.tr + " · " + spot.side.title.tr
    }

    private func chip(_ text: String, icon: String, primary: Bool, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Label(text, systemImage: icon).font(.caption.weight(.bold))
                .foregroundStyle(primary ? Theme.onAccent : Theme.ink)
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(primary ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Color.clear), in: Capsule())
                .glassSurface(in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.pressScale)
    }
}

/// Что добавить в сцену прогулки квартиры: двор под окнами первого этажа и ограждения балконов.
@MainActor enum WalkWindowDressing {
    /// Первый этаж: под окнами на `drop` м ниже пола — тротуар вдоль дома и газон (дальше — фон «Двор»).
    static func courtyard(map: WalkMap, drop: Double) -> SCNNode {
        let node = SCNNode()
        node.name = "walkCourtyard"
        let b = map.bounds
        let cx = (b.minX + b.maxX) / 2, cy = (b.minY + b.maxY) / 2
        let w = b.maxX - b.minX, d = b.maxY - b.minY
        func plane(_ width: Double, _ depth: Double, _ color: UIColor, _ y: Double) -> SCNNode {
            let geometry = SCNPlane(width: CGFloat(width), height: CGFloat(depth))
            let material = SCNMaterial()
            material.lightingModel = .physicallyBased
            material.diffuse.contents = color
            material.roughness.contents = 1
            geometry.materials = [material]
            let item = SCNNode(geometry: geometry)
            item.eulerAngles.x = -Float.pi / 2
            item.position = SCNVector3(Float(cx), Float(y), Float(cy))
            return item
        }
        // Газон — шире, тротуар — полосой 3 м вокруг дома (чуть выше, чтобы не мерцал).
        node.addChildNode(plane(w + 50, d + 50, UIColor(red: 0.4, green: 0.48, blue: 0.3, alpha: 1), -drop))
        node.addChildNode(plane(w + 6, d + 6, UIColor(red: 0.55, green: 0.55, blue: 0.56, alpha: 1), -drop + 0.01))
        node.castsShadow = false
        return node
    }

    /// Балкон или лоджия с остеклением «в пол»: ограждение 1 м — стеклянная панель и поручень у каждого такого окна.
    static func parapets(map: WalkMap) -> [SCNNode] {
        var out: [SCNNode] = []
        let glass = SCNMaterial()
        glass.lightingModel = .physicallyBased
        glass.diffuse.contents = UIColor(red: 0.75, green: 0.85, blue: 0.88, alpha: 1)
        glass.transparency = 0.28
        glass.roughness.contents = 0.1
        glass.isDoubleSided = true
        glass.writesToDepthBuffer = false
        let metal = SCNMaterial()
        metal.lightingModel = .physicallyBased
        metal.diffuse.contents = UIColor(white: 0.55, alpha: 1)
        metal.metalness.contents = 0.8
        metal.roughness.contents = 0.35
        for room in map.rooms where Balcony.isBalcony(room.plan) {
            for window in room.plan.windows where Balcony.needsParapet(window) {
                let d = window.end - window.start, length = d.length
                guard length > 0.3 else { continue }
                let mid = (window.start + window.end) * 0.5
                var inward = PlanPoint(x: -d.y / length, y: d.x / length)
                if !room.plan.contains(mid + inward * 0.3) { inward = inward * -1 }
                let at = mid + inward * 0.07
                let rail = SCNNode()
                rail.name = "balconyParapet"
                rail.position = SCNVector3(Float(at.x), 0, Float(at.y))
                rail.eulerAngles.y = -Float(atan2(d.y, d.x))
                let panel = SCNBox(width: CGFloat(length), height: 0.92, length: 0.02, chamferRadius: 0)
                panel.materials = [glass]
                let panelNode = SCNNode(geometry: panel)
                panelNode.position.y = 0.48
                rail.addChildNode(panelNode)
                let bar = SCNBox(width: CGFloat(length), height: 0.05, length: 0.06, chamferRadius: 0.01)
                bar.materials = [metal]
                let barNode = SCNNode(geometry: bar)
                barNode.position.y = 0.98
                rail.addChildNode(barNode)
                out.append(rail)
            }
        }
        return out
    }
}
