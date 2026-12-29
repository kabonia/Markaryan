import SwiftUI
import ARKit

// MARK: - «Снять замечание» камерой, которая знает комнату, и «Метки на стенах»
// Снимают — а место уже записано: комната, стена, сколько от пола и от угла. Мастер поднимает телефон — метки висят там, где их
// поставили. Где телефон в комнате, считает `RoomFinder`; не понял — снимок всё равно остаётся, место впишут словами.

/// Снимок и место, которое узнала камера.
struct RemarkShot: Identifiable {
    let id = UUID()
    let image: UIImage
    var room: UUID?
    var wall: Int?
    var spot: WallSpot?
    /// «0,82 м от пола, 0,40 м от левого угла» — уже переведено; пусто — места не узнали.
    var place = ""
}

enum RemarkPlaceWords {
    static func text(_ spot: PlanLocator.Spot, floorSeen: Bool) -> String {
        switch spot.surface {
        case .floor: return "Пол".tr
        case .ceiling: return "Потолок".tr
        case .wall:
            let left = spot.along <= spot.rest
            let corner = String(format: (left ? "%@ от левого угла" : "%@ от правого угла").tr, Units.length(left ? spot.along : spot.rest))
            // Пола ещё не видели — высота была бы догадкой.
            guard floorSeen else { return corner }
            return String(format: "%@ от пола".tr, Units.length(spot.up)) + ", " + corner
        }
    }
}

struct RemarkCameraView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    /// Комната, откуда пришли.
    var room: UUID?
    let done: (RemarkShot) -> Void

    @StateObject private var stage = CameraStage()
    @StateObject private var finder = RoomFinder()
    @State private var spot: PlanLocator.Spot?
    @State private var shooting = false
    @State private var trouble: String?

    /// Стоит ли открывать эту камеру: есть планы, где искать место, и телефон умеет.
    @MainActor static func suits(_ store: AppStore) -> Bool {
        CameraStage.isSupported && store.floorPlans.contains { $0.outline.count >= 3 }
    }

    var body: some View {
        CameraStageScreen(stage: stage, title: "Снять замечание", hint: trouble ?? hint, icon: finder.corner == nil ? "camera.viewfinder" : "scope", place: .newRemark(), close: { dismiss() }) {
            Aim(on: spot != nil || finder.corner != nil)
        } bottom: {
            VStack(spacing: 12) {
                if finder.corner != nil {
                    CornerMarkBar(finder: finder, stage: stage, trouble: $trouble)
                } else {
                    RoomFinderBar(finder: finder, detail: detail)
                    shutter
                }
            }
        }
        .onAppear {
            finder.start(store.floorPlans, first: room, on: stage)
            stage.onTick = { frame in
                finder.tick(frame)
                look()
            }
        }
        .helperScreen("Снять замечание")
    }

    private var hint: String? {
        switch finder.corner {
        case .left?: return "Наведите прицел на левый угол стены у самого пола"
        case .right?: return "Теперь — на правый угол этой же стены"
        case nil: break
        }
        if case .found = finder.phase { return "Наведите прицел на место и снимите" }
        return finder.needsHelp ? "Снимайте — место можно вписать словами" : "Покажите камере две стены — она поймёт, где вы"
    }

    private var detail: String? {
        guard let spot else { return nil }
        let where_ = RemarkPlaceWords.text(spot, floorSeen: finder.floorSeen)
        return spot.wall.map { MaketWalls.title($0) + ", " + where_ } ?? where_
    }

    private func look() {
        let next = aim()
        if next != spot { spot = next }
    }

    private func aim() -> PlanLocator.Spot? {
        guard finder.corner == nil, let fit = finder.fit, let hit = stage.ray(stage.middle) else { return nil }
        return PlanLocator.spot(eye: hit.eye, ray: hit.ray, pose: fit.pose, floor: finder.floor, walls: finder.walls)
    }

    private var shutter: some View {
        Button { shoot() } label: {
            ZStack {
                Circle().fill(Theme.onScene).frame(width: 70, height: 70)
                Circle().stroke(Theme.onScene.opacity(0.6), lineWidth: 4).frame(width: 84, height: 84)
                if shooting { ProgressView().tint(Theme.Day.ink) }
            }
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .disabled(shooting || stage.state != .live)
        .accessibilityLabel(Text("Снять"))
    }

    private func shoot() {
        guard !shooting else { return }
        shooting = true
        Haptics.tap()
        let at = aim(), room = finder.fit == nil ? finder.room ?? room : finder.room
        Task {
            let image = await stage.photo()
            shooting = false
            guard let image else { Haptics.warning(); return }
            NikaEyes.shared.saw(photo: image)
            var shot = RemarkShot(image: image, room: room)
            if let at {
                shot.place = RemarkPlaceWords.text(at, floorSeen: finder.floorSeen)
                shot.wall = at.wall
                if at.wall != nil, finder.floorSeen { shot.spot = WallSpot(along: at.along, up: at.up) }
            }
            done(shot)
            dismiss()
        }
    }
}

/// Прицел в середине кадра: белый — ищем, жёлтый — место известно.
struct Aim: View {
    let on: Bool

    var body: some View {
        ZStack {
            Circle().strokeBorder(on ? Theme.sceneAccent : Theme.onScene.opacity(0.85), lineWidth: 3).frame(width: 46, height: 46)
            Circle().fill(on ? Theme.sceneAccent : Theme.onScene).frame(width: 6, height: 6)
        }
        .shadow(color: .black.opacity(0.4), radius: 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(.easeOut(duration: 0.2), value: on)
    }
}

// MARK: - Метки на стенах

/// Мастер (или хозяин) поднимает телефон: метки висят там, где их поставили. Подошёл, исправил, снял.
struct RemarkFinderView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    /// Комната, откуда пришли; nil — телефон поймёт сам.
    var room: UUID?

    @StateObject private var stage = CameraStage()
    @StateObject private var finder = RoomFinder()
    @State private var picked: UUID?
    @State private var near: Near?
    @State private var trouble: String?
    @State private var busy = false

    /// Ближайшая метка: куда повернуть и сколько до неё.
    private struct Near: Equatable {
        var id: UUID
        /// Русский ключ: «слева», «справа», «перед вами», «сзади».
        var side: String
        var metres: Double
    }

    /// Открытые замечания комнаты, у которых известна стена.
    private var list: [Remark] {
        store.objectWorks.remarks.filter { $0.roomID == finder.room && $0.wall != nil && !$0.isClosed && !$0.awaitsCheck }.sorted { $0.number < $1.number }
    }
    private var loose: Int { store.objectWorks.remarks.filter { $0.roomID == finder.room && $0.wall == nil && !$0.isClosed && !$0.awaitsCheck }.count }

    var body: some View {
        let shown = list
        CameraStageScreen(stage: stage, title: "Метки на стенах", hint: trouble ?? hint(shown), icon: finder.corner == nil ? "mappin.and.ellipse" : "scope", place: .remarks, close: { dismiss() }) {
            ZStack {
                CameraCanvas(stage: stage) { context, screen in draw(context, screen, shown) }
                GeometryReader { box in
                    Color.clear.contentShape(Rectangle()).onTapGesture { place in tap(place, shown, box.size) }
                }
                if finder.corner != nil { Aim(on: true) }
            }
        } bottom: {
            VStack(spacing: 10) {
                if finder.corner != nil {
                    CornerMarkBar(finder: finder, stage: stage, trouble: $trouble)
                } else {
                    if let remark = shown.first(where: { $0.id == picked }) { card(remark) }
                    RoomFinderBar(finder: finder, detail: count(shown))
                }
            }
        }
        .onAppear {
            finder.start(store.floorPlans, first: room, on: stage)
            stage.onTick = { frame in
                finder.tick(frame)
                measure()
            }
        }
        .helperScreen("Метки на стенах")
    }

    private func hint(_ shown: [Remark]) -> String? {
        switch finder.corner {
        case .left?: return "Наведите прицел на левый угол стены у самого пола"
        case .right?: return "Теперь — на правый угол этой же стены"
        case nil: break
        }
        guard case .found = finder.phase else { return finder.needsHelp ? "Стены гладкие? Нажмите на комнату и покажите стену сами" : "Покажите камере две стены — она поймёт, где вы" }
        guard !shown.isEmpty else { return "В этой комнате меток нет" }
        return picked == nil ? "Коснитесь метки" : nil
    }

    private func count(_ shown: [Remark]) -> String? {
        guard case .found = finder.phase else { return nil }
        var parts = [String(format: "Меток: %lld".tr, shown.count)]
        if let near { parts.append(near.side.tr + ", " + Units.length(near.metres)) }
        if loose > 0 { parts.append(String(format: "без места: %lld".tr, loose)) }
        return parts.joined(separator: " · ")
    }

    // MARK: Метки

    /// Где висит метка: точное место, а если его не сняли камерой — середина стены на уровне глаз.
    private func point(_ remark: Remark) -> SIMD3<Double>? {
        guard let fit = finder.fit, let wall = finder.walls.first(where: { $0.index == remark.wall }) else { return nil }
        let spot = remark.spot ?? WallSpot(along: wall.length / 2, up: min(1.5, wall.height * 0.6))
        return PlanLocator.point(on: wall, along: spot.along, up: spot.up, pose: fit.pose, floor: finder.floor)
    }

    private func draw(_ context: GraphicsContext, _ screen: ScreenView, _ shown: [Remark]) {
        for remark in shown {
            guard let place = point(remark), let at = screen.point(place) else { continue }
            let on = remark.id == picked, side: CGFloat = on ? 46 : 38
            let box = CGRect(x: at.x - side / 2, y: at.y - side / 2, width: side, height: side)
            context.fill(Path(ellipseIn: box.insetBy(dx: -4, dy: -4)), with: .color(Theme.onScene))
            context.fill(Path(ellipseIn: box), with: .color(Theme.sceneDanger))
            context.draw(Text(verbatim: "\(remark.number)").font(.system(size: on ? 20 : 17, weight: .semibold)).foregroundColor(Theme.onScene), at: at)
            context.plate(String(remark.title.prefix(26)) + (remark.title.count > 26 ? "…" : ""), at: CGPoint(x: at.x, y: at.y + side / 2 + 24))
        }
    }

    private func tap(_ place: CGPoint, _ shown: [Remark], _ size: CGSize) {
        guard finder.corner == nil, let screen = stage.screen else { return }
        let hit = shown.compactMap { remark -> (id: UUID, gap: CGFloat)? in
            guard let place3 = point(remark), let at = screen.point(place3) else { return nil }
            return (remark.id, min(hypot(at.x - place.x, at.y - place.y), hypot(at.x - place.x, at.y + 42 - place.y)))
        }.min { $0.gap < $1.gap }
        withAnimation(.snappy) { picked = hit.flatMap { $0.gap < 60 ? $0.id : nil } }
        if picked != nil { Haptics.selection() }
    }

    private func measure() {
        guard let hit = stage.ray(stage.middle), !list.isEmpty else { if near != nil { near = nil }; return }
        var best: Near?
        for remark in list {
            guard let place = point(remark) else { continue }
            let dx = place.x - hit.eye.x, dz = place.z - hit.eye.z, far = (dx * dx + dz * dz).squareRoot()
            guard far < (best?.metres ?? .infinity) else { continue }
            // Куда повернуться: угол между взглядом и меткой, если смотреть сверху.
            let turn = atan2(hit.ray.x * dz - hit.ray.z * dx, hit.ray.x * dx + hit.ray.z * dz) * 180 / .pi
            let side = abs(turn) < 25 ? "перед вами" : (abs(turn) > 140 ? "сзади" : (turn > 0 ? "справа" : "слева"))
            best = Near(id: remark.id, side: side, metres: (far * 10).rounded() / 10)
        }
        if best != near { near = best }
    }

    // MARK: Замечание

    private func card(_ remark: Remark) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                ProjectPhotoByID(id: remark.beforePhoto, maxPixel: 300).frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "\(remark.number). " + remark.title).font(.headline).foregroundStyle(Theme.ink).lineLimit(3)
                    if !remark.place.isEmpty { Text(verbatim: remark.place).font(.subheadline).foregroundStyle(Theme.muted) }
                    if !remark.detail.isEmpty { Text(verbatim: remark.detail).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(2) }
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            PrimaryButton(title: busy ? "Сохраняем…" : "Исправил — снять", icon: "camera.fill") { fixed(remark) }.disabled(busy)
            MaketLink("Открыть замечание") { dismiss(); AppNavigator.shared.open(.remark(remark.id)) }
        }
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    /// Снимок «стало» с этого же места: замечание уходит хозяину на проверку.
    private func fixed(_ remark: Remark) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            guard let image = await stage.photo() else { Haptics.warning(); return }
            do {
                let caption = String(format: "Замечание %lld".tr, remark.number) + " — " + "стало".tr
                let photo = try store.addProjectPhoto(image, caption: caption, roomID: remark.roomID, wall: remark.wall, hidden: nil, takenAt: Date())
                store.changeRemark(remark.id) { $0.fix(photo: photo) }
                Haptics.success()
                withAnimation(.snappy) { picked = nil }
                UndoCenter.shared.saved(String(format: "Замечание %lld: снимок «стало» записан".tr, remark.number), button: "Открыть") {
                    dismiss()
                    AppNavigator.shared.open(.remark(remark.id))
                }
            } catch {
                HelperCenter.shared.failed(error)
            }
        }
    }
}
