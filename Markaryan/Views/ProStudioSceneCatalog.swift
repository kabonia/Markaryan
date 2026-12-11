import SwiftUI
import SceneKit

// MARK: - Студия: каталог в 3D, «сюда встанет», выбор и размер за угол рамки, «Скрыть мебель», камера для «360° здесь»
// «Сюда встанет» (`landing`) — где встанет предмет каталога по касанию плитки: тот же расчёт, что у самой постановки
// (`centerPlacement`), и та же комната (`catalogTargetRoom`). Плитку ведут над 3D — пунктир под пальцем (`dropGhost`),
// отпустили — предмет на то, что видно под пальцем (`placeCatalogItem`).

@MainActor
extension ProStudioController {
    /// Угол рамки под пальцем: номер угла (как у `PlanRect.corners`), предмет, он до начала, масштаб его узла и была ли
    /// правка (вся правка — один шаг «Отменить»).
    typealias ResizeGrip = (corner: Int, room: Int, item: Int, start: DesignFurniture, scale: SCNVector3, changed: Bool)

    /// Синий выбора (#2563EB) — как рамка и подпись размера на плане.
    static let selectionBlue = UIColor(red: 0.145, green: 0.388, blue: 0.922, alpha: 1)

    /// Место «вообще», пока плитку не выбрали: 0,6 × 0,6 м, стоит на полу.
    private static let landingPlaceholder = DesignFurniture(name: "", kind: "object", x: 0, y: 0, width: 0.6, depth: 0.6, rotation: 0)

    /// Подписи «Диван · сюда встанет» для 3D — по тексту (их немного: записи каталога и язык).
    private static var landingLabels: [String: UIImage] = [:]

    // MARK: «Сюда встанет»

    /// Комната, куда встанет предмет каталога по касанию плитки: та, что обведена «сюда встанет»; без пунктира — та,
    /// что сейчас видна (`visibleRoom`). nil — комнат нет.
    var catalogTargetRoom: Int? {
        if let landing, rooms.indices.contains(landing.room) { return landing.room }
        return freshTargetRoom
    }

    /// Видимая сейчас комната: в 3D — где камера у глаз или что в середине свободной области, иначе — в фокусе.
    private var freshTargetRoom: Int? { rooms.isEmpty ? nil : visibleRoom() }

    /// Где встанет предмет каталога по касанию плитки — тем же расчётом, что и сама постановка (`centerPlacement`):
    /// свободное место ближе к середине видимой комнаты, настенное — у свободной стены. nil‑запись — место «вообще»
    /// 0,6 × 0,6 м. Запись запоминается: место пересчитывается само (камера встала, правка, другая комната или этаж).
    func landingSpot(for entry: FurnitureCatalog.Entry?) -> StudioLanding? {
        landingEntry = entry
        guard let room = freshTargetRoom, rooms.indices.contains(room) else { return nil }
        let placed = centerPlacement(entry?.item ?? Self.landingPlaceholder, room: room)
        return StudioLanding(room: room, center: PlanPoint(x: placed.x, y: placed.y), width: placed.width, depth: placed.depth,
                             rotation: placed.rotation, title: entry?.name)
    }

    /// Предмет в комнату по касанию: свободное место ближе к середине, настенное — у свободной стены. Один расчёт у
    /// «сюда встанет» и у постановки (`add`); у комнаты без дизайна мешают предметы скана — они и станут её мебелью.
    func centerPlacement(_ item: DesignFurniture, room: Int) -> DesignFurniture {
        guard rooms.indices.contains(room) else { return item }
        return FurnitureEditor.placeNew(item, plan: rooms[room].plan, furniture: voiceFurniture(room))
    }

    /// Предмет в точку комнаты (её координаты), брошенный на план или в 3D: у стены — вплотную и ровно, как пальцем.
    func pointPlacement(_ item: DesignFurniture, room: Int, at point: PlanPoint) -> DesignFurniture {
        var copy = item
        copy.x = point.x
        copy.y = point.y
        guard rooms.indices.contains(room) else { return copy }
        return FurnitureEditor.move(copy, to: point, walls: PlanWalls.numbered(rooms[room].plan), snap: snapsToWalls)
    }

    /// «Сюда встанет» заново: другая комната или этаж, правка, «Отменить». Без пунктира — ничего; в 3D — ещё раз,
    /// когда камера долетит (перелёт к комнате или предмету меняет видимую комнату).
    func refreshLanding() {
        refreshLandingNow()
        guard landing != nil, mode == .inside else { return }
        landingRecheck += 1
        let token = landingRecheck
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard let self, self.landingRecheck == token else { return }
            self.refreshLandingNow()
        }
    }

    /// Камера встала после жеста: «сюда встанет» — в комнате, которая теперь в кадре.
    func cameraSettled() { refreshLandingNow() }

    private func refreshLandingNow() {
        guard let current = landing else { return }
        let entry = current.title.flatMap { title in landingEntry?.name == title ? landingEntry : StudioCatalogMemory.entry(title) }
        let spot = landingSpot(for: entry)
        if spot != landing { landing = spot }
    }

    // MARK: Плитка каталога — в 3D

    /// Куда ляжет предмет, брошенный в точку экрана 3D: на то, что видно под пальцем (пол, предмет; стена — на 5 см
    /// в комнату), иначе на пол под пальцем. Комната и точка в координатах квартиры; nil — мимо комнат.
    func catalogDropTarget(at point: CGPoint) -> (room: Int, point: PlanPoint)? {
        guard mode == .inside, let view else { return nil }
        var candidates: [PlanPoint] = []
        let hits = view.hitTest(point, options: [.searchMode: SCNHitTestSearchMode.all.rawValue, .ignoreHiddenNodes: true])
        if let hit = hits.first(where: { !Self.isMark($0.node) }) {
            let p = hit.worldCoordinates, n = hit.worldNormal
            // У стены точка лежит на её лице — чуть в комнату, иначе она «в стене», а не в комнате.
            let inward: Float = abs(n.y) < 0.5 ? 0.05 : 0
            candidates.append(PlanPoint(x: Double(p.x + n.x * inward), y: Double(p.z + n.z * inward)))
        }
        if let floor = floorPoint(point) { candidates.append(floor) }
        for candidate in candidates {
            if let r = room(at: candidate) { return (r, candidate) }
        }
        return nil
    }

    /// Сетка «Вид и привязки» для брошенного предмета: центр на сетке 10 см, как при сбросе на план.
    private func gridded(_ point: PlanPoint) -> PlanPoint {
        StudioPrefs.shared.snapGrid ? StudioPrefs.snappedToGrid(point) : point
    }

    /// Предмет каталога брошен в 3D (точка экрана сцены): на то, что видно под пальцем, у стены — вплотную, как пальцем;
    /// выбран, в «Недавних», один шаг «Отменить». Мимо комнат — подсказка, ничего не ставится (nil).
    @discardableResult func placeCatalogItem(_ entry: FurnitureCatalog.Entry, atScreen point: CGPoint) -> DesignFurniture? {
        if dropGhost != nil { dropGhost = nil }
        guard mode == .inside, !rooms.isEmpty else { return nil }
        guard let target = catalogDropTarget(at: point), rooms.indices.contains(target.room) else {
            toast = "Отпустите внутри комнаты".tr
            return nil
        }
        if tool != .select { tool = .select }
        add(entry.item, room: target.room, at: rooms[target.room].toRoom(gridded(target.point)))
        guard let s = selection, s.room == target.room, rooms[target.room].furniture.indices.contains(s.item) else { return nil }
        let placed = rooms[target.room].furniture[s.item]
        StudioCatalogMemory.shared.noteUsed(entry.name)
        StudioCatalogMemory.shared.noteAdded()
        toast = String(format: "%@ — в комнате «%@»".tr, placed.name.tr, rooms[target.room].plan.name.tr)
        return placed
    }

    /// Плитку ведут над 3D (точка экрана сцены): пунктир «сюда встанет» — там, куда предмет ляжет, если отпустить.
    /// nil — плитку увели или отпустили: снова место по касанию.
    func previewCatalogDrop(at point: CGPoint?) {
        guard let point, mode == .inside, let key = StudioCatalogDrag.shared.key, let entry = StudioCatalogMemory.entry(key),
              let target = catalogDropTarget(at: point), rooms.indices.contains(target.room) else {
            if dropGhost != nil { dropGhost = nil }
            return
        }
        let placed = pointPlacement(entry.item, room: target.room, at: rooms[target.room].toRoom(gridded(target.point)))
        let ghost = StudioLanding(room: target.room, center: PlanPoint(x: placed.x, y: placed.y), width: placed.width,
                                  depth: placed.depth, rotation: placed.rotation, title: entry.name)
        if dropGhost != ghost { dropGhost = ghost }
    }

    // MARK: Выбор

    /// Выбор сменился (касание, план, голос, «Отменить»): рамка с ручками в 3D, подпись размера и меню — следом; новый
    /// выбранный встаёт в свободную область над листом. Начатую за угол правку прежнего предмета палец уже не ведёт —
    /// она сохраняется как есть.
    func selectionChanged(from old: Selection?) {
        guard selection != old else { return }
        pendingCorner = nil
        if let grip = resizing, selection != Selection(room: grip.room, item: grip.item) { finishResize() }
        refreshMarkers()
        revealSoon()
    }

    /// Новый выбранный — в свободную область (над листом и под верхними кнопками), когда кадр устоится: удержание,
    /// которое сразу повело предмет, камеру не сдвигает.
    private func revealSoon() {
        guard mode == .inside, let chosen = selection else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard let self, self.selection == chosen, self.mode == .inside else { return }
            self.revealSelection()
        }
    }

    // MARK: Размер за угол рамки (3D)

    /// Палец взял угол рамки выбранного (номер — как у `PlanRect.corners`): дальше `resizeDrag` тянет размер.
    func startResize(_ corner: Int) {
        guard resizing == nil, mode == .inside, tool == .select, (0..<4).contains(corner), let s = selection,
              rooms.indices.contains(s.room), rooms[s.room].furniture.indices.contains(s.item) else { return }
        let item = rooms[s.room].furniture[s.item]
        var scale = SCNVector3(1, 1, 1)
        if let node = furnitureNode(s) {
            // Предмет ещё «приземляется»: анимация кончается сразу, иначе спорила бы с размером под пальцем.
            if node.hasActions {
                node.removeAllActions()
                node.opacity = 1
                let side: Float = node.scale.x < 0 ? -1 : 1
                node.scale = SCNVector3(side, 1, 1)
                let floor: Float = item.asset == nil ? 0.02 : 0.005
                node.position.y = floor + Float(item.elevation ?? 0)
            }
            scale = node.scale
        }
        resizing = (corner: corner, room: s.room, item: s.item, start: item, scale: scale, changed: false)
        snapEngaged = false
        Haptics.selection()
    }

    /// Угол рамки ведут пальцем — как на плане: противоположный угол стоит, шаг 1 см (с сеткой — 10 см), 3 см…12 м;
    /// «Пропорции: Держать» — ширина, глубина и высота одним множителем. Край у стены встаёт к ней вплотную, у соседа —
    /// по его краю (привязки «Вид и привязки»). Узел тянется сразу, модель перестраивается, когда палец отпустит;
    /// вся правка — один шаг «Отменить».
    func resizeDrag(_ point: CGPoint, ended: Bool) {
        guard let grip = resizing else { return }
        guard rooms.indices.contains(grip.room), rooms[grip.room].furniture.indices.contains(grip.item) else {
            resizing = nil
            return
        }
        let lift = Float(grip.start.elevation ?? 0) + 0.02
        if let floor = floorPoint(point, height: lift) {
            let result = resized(grip, toward: rooms[grip.room].toRoom(floor), tolerance: snapTolerance(at: point, height: lift))
            if result.engaged && !snapEngaged { Haptics.tap() }
            snapEngaged = result.engaged
            if result.item != rooms[grip.room].furniture[grip.item] {
                if !grip.changed {
                    pushHistory()
                    resizing = (corner: grip.corner, room: grip.room, item: grip.item, start: grip.start, scale: grip.scale, changed: true)
                }
                setFurnitureLive(result.item, room: grip.room, item: grip.item)
                stretchNode(grip, to: result.item)
                refreshMarkers()
            }
        }
        if ended { finishResize() }
    }

    /// Палец отпустил угол: была правка — комната перестраивается и сохраняется (один шаг «Отменить»).
    private func finishResize() {
        guard let grip = resizing else { return }
        resizing = nil
        pendingCorner = nil
        snapEngaged = false
        if grip.changed { commit(grip.room) } else { refreshMarkers() }
    }

    /// Размер предмета, когда угол `grip.corner` ведут к точке `target` (координаты комнаты); `tolerance` — 8 точек экрана
    /// у пальца, в метрах. `engaged` — край встал к стене или к соседу.
    private func resized(_ grip: ResizeGrip, toward target: PlanPoint, tolerance: Double) -> (item: DesignFurniture, engaged: Bool) {
        let original = grip.start
        let signs: [(Double, Double)] = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
        let corner = signs[max(0, min(3, grip.corner))]
        let rect = original.footprint
        let fixed = rect.center + rect.axisX * (-corner.0 * rect.width / 2) + rect.axisY * (-corner.1 * rect.depth / 2)
        let prefs = StudioPrefs.shared
        let step = prefs.snapGrid ? StudioPrefs.gridStep : 0.01
        var goal = target
        var engaged = false
        // Подвижный угол — к стенам, параллельным сторонам предмета (со стороны, куда его ведут).
        if snapsToWalls, rooms.indices.contains(grip.room) {
            for side in PlanWalls.numbered(rooms[grip.room].plan) {
                let normal = side.normal
                for (axis, sign) in [(rect.axisX, corner.0), (rect.axisY, corner.1)] where abs(abs(normal.dot(axis)) - 1) < 0.02 {
                    guard normal.dot(axis * sign) < 0 else { continue }
                    let gap = (goal - side.start).dot(normal) - LayoutRules.wallGap
                    if abs(gap) < tolerance, PlanMath.distance(goal, toSegment: side.start, side.end) < 0.6 {
                        goal = goal - normal * gap
                        engaged = true
                    }
                }
            }
        }
        let d = goal - fixed
        func clamp(_ v: Double) -> Double { min(12, max(0.03, v)) }
        func snap(_ v: Double) -> Double { clamp((v / step).rounded() * step) }
        func centimetres(_ v: Double) -> Double { (v * 100).rounded() / 100 }
        var width = snap(abs(d.dot(rect.axisX))), depth = snap(abs(d.dot(rect.axisY)))
        var value = original
        if prefs.keepProportions, original.width > 0.001, original.depth > 0.001 {
            let k = max(width / original.width, depth / original.depth)
            let factor = min(12 / max(original.width, original.depth), max(0.03 / min(original.width, original.depth), k))
            width = clamp(centimetres(original.width * factor))
            depth = clamp(centimetres(original.depth * factor))
            value.height = min(8, max(0.02, centimetres(original.estimatedHeight * factor)))
        } else if snapsToObjects, rooms.indices.contains(grip.room) {
            // Соседи, стоящие так же ровно: край предмета встаёт по их краю.
            let others = rooms[grip.room].furniture.enumerated().filter { $0.offset != grip.item }.map(\.element)
            for (axis, sign, isWidth) in [(rect.axisX, corner.0, true), (rect.axisY, corner.1, false)] {
                let edge = fixed + axis * (sign * (isWidth ? width : depth))
                search: for other in others {
                    let o = other.footprint
                    let c = abs(o.axisX.dot(axis))
                    guard c < 0.02 || c > 0.98 else { continue }
                    for oc in o.corners {
                        let delta = (oc - edge).dot(axis)
                        guard abs(delta) < tolerance else { continue }
                        let snapped = clamp((isWidth ? width : depth) + delta * sign)
                        if isWidth { width = snapped } else { depth = snapped }
                        engaged = true
                        break search
                    }
                }
            }
        }
        let center = fixed + rect.axisX * (corner.0 * width / 2) + rect.axisY * (corner.1 * depth / 2)
        value.width = width
        value.depth = depth
        value.x = center.x
        value.y = center.y
        value.wall = original.wall
        return (value, engaged)
    }

    /// Узел предмета тянется под новый размер сразу, до перестройки модели: ширина и глубина — по осям предмета,
    /// высота — когда меняется («Держать пропорции»); середина — на новом месте.
    private func stretchNode(_ grip: ResizeGrip, to value: DesignFurniture) {
        guard let node = furnitureNode(Selection(room: grip.room, item: grip.item)) else { return }
        let start = grip.start
        let kx = Float(value.width / max(0.001, start.width))
        let kz = Float(value.depth / max(0.001, start.depth))
        let ky = Float(value.estimatedHeight / max(0.001, start.estimatedHeight))
        node.scale = SCNVector3(grip.scale.x * kx, grip.scale.y * ky, grip.scale.z * kz)
        node.position = SCNVector3(Float(value.x), node.position.y, Float(value.y))
    }

    private func furnitureNode(_ s: Selection) -> SCNNode? {
        roomsNode.childNode(withName: "room-\(s.room)", recursively: false)?.childNode(withName: "furniture-\(s.item)", recursively: false)
    }

    /// 8 точек экрана у пальца — в метрах на высоте рамки (привязка к стенам и соседям, как на плане).
    private func snapTolerance(at point: CGPoint, height: Float) -> Double {
        guard let a = floorPoint(point, height: height), let b = floorPoint(CGPoint(x: point.x + 8, y: point.y), height: height) else {
            return 0.05
        }
        return min(0.25, max(0.01, a.distance(to: b)))
    }

    // MARK: «Скрыть мебель»

    /// «Скрыть мебель» («Вид и привязки») прячет предметы этой студии (не витрины на главной) — для плашки «Мебель скрыта».
    var furnitureHiddenByPrefs: Bool { followsViewPrefs && StudioPrefs.shared.hideFurniture }

    // MARK: Камера для «360° здесь»

    /// Где камера студии и куда смотрит — в координатах комнаты. У глаз внутри комнаты — эта комната и точка под камерой;
    /// сверху — комната и точка в середине свободной области (что в кадре); иначе — видимая комната и точка под камерой.
    /// `yaw` — радианы, взгляд (cos, sin) по полу комнаты; камера смотрит отвесно вниз — куда смотрит верх кадра.
    /// nil — не 3D комнат (2D, «Снаружи», «Весь дом» снаружи) или комнат нет.
    func eyePosition() -> StudioEyePosition? {
        guard mode == .inside, !rooms.isEmpty, !(wholeHouse && housePreset == .outside) else { return nil }
        let pov = camera.presentation
        let eye = pov.simdWorldPosition
        let standing = PlanPoint(x: Double(eye.x), y: Double(eye.z))
        let front = pov.simdWorldFront
        var heading = PlanPoint(x: Double(front.x), y: Double(front.z))
        if heading.length < 0.15 {
            let up = pov.simdWorldUp
            heading = PlanPoint(x: Double(up.x), y: Double(up.z))
        }
        var index: Int?
        var point = standing
        if eye.y < 2.4, let r = room(at: standing) {
            index = r
        } else if let centre = stageCenter(), let floor = floorPoint(centre), let r = room(at: floor) {
            index = r
            point = floor
        }
        let chosen = index ?? visibleRoom()
        guard rooms.indices.contains(chosen) else { return nil }
        let room = rooms[chosen]
        // Направление квартиры → комнаты: минус поворот комнаты в квартире.
        let turned = (heading.length > 1e-6 ? atan2(heading.y, heading.x) : 0) - room.turn
        return StudioEyePosition(room: chosen, point: room.toRoom(point), yaw: atan2(sin(turned), cos(turned)))
    }

    // MARK: Метки

    /// Подпись места в 3D — как на плане: белая капсула, зелёный текст «Диван · сюда встанет» (без записи — «сюда встанет»).
    static func landingLabel(_ title: String?) -> UIImage {
        var text = "сюда встанет".tr
        if let title, !title.isEmpty { text = title.tr + " · " + text }
        if let made = landingLabels[text] { return made }
        let font = UIFont.systemFont(ofSize: 34, weight: .bold)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor(Theme.accentDeep)]
        let textSize = (text as NSString).size(withAttributes: attributes)
        let size = CGSize(width: ceil(textSize.width) + 56, height: 80)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            let pill = CGRect(x: 4, y: 4, width: size.width - 8, height: size.height - 12)
            UIColor.black.withAlphaComponent(0.14).setFill()
            UIBezierPath(roundedRect: pill.offsetBy(dx: 0, dy: 4), cornerRadius: pill.height / 2).fill()
            let shape = UIBezierPath(roundedRect: pill, cornerRadius: pill.height / 2)
            UIColor.white.setFill()
            shape.fill()
            shape.lineWidth = 2
            UIColor(Theme.accent).withAlphaComponent(0.45).setStroke()
            shape.stroke()
            (text as NSString).draw(at: CGPoint(x: pill.minX + 24, y: pill.midY - textSize.height / 2), withAttributes: attributes)
        }
        if landingLabels.count >= 32 { landingLabels.removeAll() }
        landingLabels[text] = image
        return image
    }
}

// MARK: - Плитка каталога над 3D: пунктир «сюда встанет» под пальцем, отпустили — предмет на этом месте

extension ProStudioSceneView.Coordinator: UIDropInteractionDelegate {
    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
        MainActor.assumeIsolated { () -> Bool in
            studio.mode == .inside && session.localDragSession != nil && session.canLoadObjects(ofClass: NSString.self)
        }
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        MainActor.assumeIsolated { () -> UIDropProposal in
            guard studio.mode == .inside, let view = interaction.view else { return UIDropProposal(operation: .cancel) }
            studio.previewCatalogDrop(at: session.location(in: view))
            return UIDropProposal(operation: .copy)
        }
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidExit session: UIDropSession) {
        MainActor.assumeIsolated { studio.previewCatalogDrop(at: nil) }
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidEnd session: UIDropSession) {
        MainActor.assumeIsolated { studio.previewCatalogDrop(at: nil) }
    }

    /// Отпустили над 3D: ключ плитки (имя записи или «model:<ключ>») — в `StudioCatalogActions.dropIn3D`, как сброс на план.
    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
        MainActor.assumeIsolated {
            guard let view = interaction.view else { return }
            let point = session.location(in: view)
            let studio = self.studio
            studio.previewCatalogDrop(at: nil)
            _ = session.loadObjects(ofClass: NSString.self) { items in
                guard let key = (items.first as? NSString).map({ String($0) }), !key.isEmpty else { return }
                Task { @MainActor in StudioCatalogActions.dropIn3D(key, at: point, studio: studio) }
            }
        }
    }
}
