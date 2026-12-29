import SwiftUI

// MARK: - Ценники на комнате: цена висит на полу, стенах, потолке, окнах
// Комната — настоящая, из обмера: её размеры, окна, двери и мебель. Нажали ценник — из чего он сложился. Раскладка — Core/RoomPriceSpots.

struct RoomPriceTags: View {
    let plan: FloorPlan
    let tags: [RoomPriceTag]
    @State private var scene: RoomMaketScene?
    @State private var picked: RoomPriceSpot?
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            GeometryReader { box in
                if let scene { picture(scene, box.size) }
            }
            .frame(height: 300)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            if let tag = tags.first(where: { $0.spot == picked }) { parts(tag) } else {
                Text("Нажмите ценник — покажем, из чего он сложился.").captionStyle()
            }
        }
        .onChange(of: plan.lookStamp, initial: true) { _, _ in scene = RoomMaketScene(plan) }
        .task {
            guard !shown else { return }
            withAnimation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.75).delay(0.2)) { shown = true }
        }
    }

    // MARK: Комната

    private func picture(_ scene: RoomMaketScene, _ size: CGSize) -> some View {
        let projection = RoomMaketProjection(plan, turn: 0, width: Double(size.width), height: Double(size.height), top: 46, side: 22)
        let spots = places(scene, projection, size)
        return ZStack {
            RoomMaketDrawing(faces: scene.faces(turn: 0), projection: projection)
            ForEach(Array(tags.enumerated()), id: \.element.id) { index, tag in
                if spots.indices.contains(index) {
                    face(tag).position(x: CGFloat(spots[index].x), y: CGFloat(spots[index].y))
                        .scaleEffect(shown ? 1 : 0.6).opacity(shown ? 1 : 0)
                }
            }
        }
    }

    private func face(_ tag: RoomPriceTag) -> some View {
        let on = picked == tag.spot
        return Button { Haptics.selection(); withAnimation(.snappy) { picked = on ? nil : tag.spot } } label: {
            HStack(spacing: 5) {
                Text(tag.spot.title.tr).font(.footnote)
                Text(verbatim: MoneyText.short(tag.total)).font(.footnote.weight(.semibold)).monospacedDigit()
            }
            .foregroundStyle(on ? Theme.onAccent : Theme.onScene).lineLimit(1)
            .padding(.horizontal, 10).frame(height: Self.tall)
            .background(on ? Theme.fill : Theme.photoTag, in: MaketPlate(limit: 9))
            .fixedSize()
            .tapArea(7, .vertical)
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private static let tall: CGFloat = 30

    /// Ценник — на своём месте комнаты; тесно — чуть выше или ниже.
    private func places(_ scene: RoomMaketScene, _ projection: RoomMaketProjection, _ size: CGSize) -> [TagLayout.Box] {
        let middle = RoomMaket.center(scene.outline), top = RoomMaket.lift(scene.ceiling)
        let back = scene.walls.filter { $0.isBack(turn: 0) }.max { $0.length < $1.length }
        func opening(_ kind: PlanSegment.Kind) -> PlanPoint? {
            for wall in scene.walls { if let item = wall.openings.first(where: { $0.kind == kind }) { return projection.screen(wall.point((item.from + item.to) / 2), z: RoomMaket.lift((item.bottom + item.top) / 2)) } }
            return nil
        }
        let boxes = tags.map { tag -> TagLayout.Box in
            let at: PlanPoint
            switch tag.spot {
            case .ceiling: at = projection.screen(middle, z: top * 1.25)
            case .light: at = projection.screen(middle, z: top * 0.8)
            case .walls: at = projection.screen(back?.middle ?? middle, z: top * 0.55)
            case .window: at = opening(.window) ?? projection.screen(middle, z: top * 0.6)
            case .door: at = opening(.door) ?? projection.screen(middle, z: top * 0.3)
            case .water: at = projection.screen(scene.items.first { !$0.isFlat }?.center ?? middle, z: 0.4)
            case .floor: at = projection.screen(middle, z: 0)
            case .other: at = PlanPoint(x: Double(size.width) / 2, y: Double(size.height) - 20)
            }
            let letters = tag.spot.title.tr.count + MoneyText.short(tag.total).count
            return TagLayout.Box(x: at.x, y: at.y, width: Double(letters) * 7.6 + 28, height: Double(Self.tall))
        }
        return TagLayout.spread(boxes, width: Double(size.width), height: Double(size.height))
    }

    // MARK: Из чего

    private func parts(_ tag: RoomPriceTag) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(tag.spot.title.tr).font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                Text(verbatim: "≈ " + MoneyText.short(tag.total)).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
            }
            ForEach(Array(tag.lines.enumerated()), id: \.offset) { index, line in
                PriceRow(line.title, detail: detail(line), sum: line.labor + line.material, mark: line.isOwnPrice ? .own : nil, separator: index < tag.lines.count - 1)
            }
        }
        .padding(16).softCard()
        .transition(.opacity)
    }

    /// «32 м² · работа 14 400 ₽, материал 41 600 ₽».
    private func detail(_ line: StudioEstimate.Line) -> String {
        let size = CalculationEngine.format((line.quantity * 10).rounded() / 10) + " " + line.unit.trUnit(line.quantity)
        var money: [String] = []
        if line.ownHands > 0 { money.append("делаете сами".tr) } else if line.labor >= 1 { money.append(String(format: "работа %@".tr, MoneyText.full(line.labor))) }
        if line.material >= 1 { money.append(String(format: "материал %@".tr, MoneyText.full(line.material))) }
        return size + " · " + money.joined(separator: ", ")
    }
}
