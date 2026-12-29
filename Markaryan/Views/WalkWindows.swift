import SwiftUI
import SceneKit

// MARK: - Прогулка по квартире: вместо «выйти на улицу» — к окнам и на балкон. Полоса «Окна» (по чипу на окно:
// «Кухня · юг», «Лоджия»), ограждение балкона у остекления в пол.

/// Полоса внизу прогулки квартиры: «На балкон» / «Вид из окна» первым, дальше — каждое окно.
struct WindowStopsBar: View {
    @ObservedObject var model: WalkthroughModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // На подложке, как «Перейти:» у дома: белый текст с тенью терялся на светлом полу.
                Text("Окна:").font(.subheadline.weight(.semibold)).foregroundStyle(model.hudInk)
                    .lineLimit(1).fixedSize()
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .glassSurface(in: MaketPlate(), tone: model.hudTone)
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
        // Кнопки выезжают снизу — полоса их не срезает.
        .scrollClipDisabled()
    }

    /// «Кухня · юг»; балкон — просто его имя.
    static func title(_ spot: WindowSpot) -> String {
        spot.balcony ? spot.roomName.tr : spot.roomName.tr + " · " + spot.side.title.tr
    }

    private func chip(_ text: String, icon: String, primary: Bool, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Label(text, systemImage: icon).font(.subheadline.weight(.semibold))
                .foregroundStyle(primary ? Theme.onAccent : model.hudInk)
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(primary ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Color.clear), in: MaketPlate())
                .glassSurface(in: MaketPlate(), tone: model.hudTone)
                .contentShape(MaketPlate())
        }
        .buttonStyle(.pressScale)
    }
}

/// Что добавить в сцену прогулки квартиры: ограждения балконов.
@MainActor enum WalkWindowDressing {
    /// Балкон или лоджия с остеклением «в пол»: ограждение 1 м — стеклянная панель и поручень у каждого такого окна.
    static func parapets(map: WalkMap) -> [SCNNode] {
        var out: [SCNNode] = []
        // Чистое стекло ограждения (ClearGlass): без бликов ламп, чуть заметный тон. Панель — замкнутый бокс.
        let glass = ClearGlass.material(opacity: 0.14, tint: UIColor(red: 0.55, green: 0.65, blue: 0.68, alpha: 1))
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
                rail.name = "parapet"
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
