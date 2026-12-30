import SwiftUI
import SceneKit

// MARK: - Студия: комнаты этажа — добавить рядом с остальными, переименовать, удалить (с «Отменить»), показать в кадре
// Новая комната — настоящий план проекта (та же квартира и этаж, сохраняется как остальные); место, дверь к соседу и окно
// считает `StudioRoomPlacement` (Core, проверяется тестами). Любая из этих правок — один шаг «Отменить».

@MainActor
extension ProStudioController {
    /// «Добавить комнату»: прямоугольник `width × depth` (м) встаёт рядом с комнатами этажа (лучше — у комнаты в фокусе)
    /// через стену 12 см, с дверью к соседу и окном на свободной стене. Это план проекта: та же квартира и этаж, сохраняется
    /// через `onSave`, один шаг «Отменить». Комната становится текущей и встаёт в кадр. Возвращает её номер на этаже;
    /// nil — комнат на этаже нет, места нет или размеры вне 0,8…50 м.
    @discardableResult func addRoom(name: String, width: Double, depth: Double) -> Int? {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rooms.isEmpty, !clean.isEmpty else { return nil }
        let source = rooms.indices.contains(focus) ? focus : 0
        let ceiling = rooms[source].plan.ceilingHeight > 1.5 ? rooms[source].plan.ceilingHeight : 2.7
        let onLevel = Set(rooms.map(\.id))
        let placed = rooms.map { StudioRoomPlacement.Placed(plan: $0.plan, turn: $0.turn, shift: $0.shift, furniture: $0.furniture) }
        guard let made = StudioRoomPlacement.place(name: clean, width: width, depth: depth, ceiling: ceiling, beside: placed,
                                                   prefer: source, others: plans.filter { !onLevel.contains($0.id) }) else { return nil }
        pushHistory()
        let shown = rooms
        selection = nil
        clearMeasure()
        voiceWall = nil
        if wholeHouse { exitHouse() }

        var changed: Set<Int> = []
        // Дверь в новую комнату прорезана в стене соседа — его план с этой дверью.
        if let cut = made.neighbour, rooms.indices.contains(cut.index), rooms[cut.index].id == cut.plan.id {
            rooms[cut.index].plan = cut.plan
            rooms[cut.index].revision += 1
            changed.insert(cut.index)
        }
        // Комнаты одной квартиры (дома, помещения) — одна квартира и в списке проектов, и при новом открытии студии.
        // Была одна комната без квартиры — теперь их две: квартира заводится, как после обмера нескольких комнат.
        let apartmentID = rooms.compactMap(\.plan.apartmentID).first ?? plans.compactMap(\.apartmentID).first ?? UUID()
        let apartmentName = rooms.compactMap(\.plan.apartmentName).first ?? plans.compactMap(\.apartmentName).first ?? setting.kind.title.tr
        for index in rooms.indices where rooms[index].plan.apartmentID == nil {
            rooms[index].plan.apartmentID = apartmentID
            if rooms[index].plan.apartmentName == nil { rooms[index].plan.apartmentName = apartmentName }
            changed.insert(index)
        }
        for i in plans.indices where plans[i].apartmentID == nil && !onLevel.contains(plans[i].id) {
            plans[i].apartmentID = apartmentID
            if plans[i].apartmentName == nil { plans[i].apartmentName = apartmentName }
            onSave?(plans[i])
        }

        var plan = made.room.plan
        plan.apartmentID = apartmentID
        plan.apartmentName = apartmentName
        plan.level = rooms[source].plan.level
        rooms.append(StudioRoom(plan: plan, proposalID: nil, turn: made.room.turn, shift: made.room.shift))
        let index = rooms.count - 1
        changed.insert(index)
        deletedRooms.removeAll { $0.id == plan.id }
        for room in changed.sorted() {
            syncPlan(room)
            onSave?(rooms[room].plan)
        }
        roomsChanged(from: shown)
        buildRooms()
        houseEdited(walls: true)
        revision += 1
        issues = [:]
        refreshDerived()
        frameRoom(index)
        refreshLanding()
        return index
    }

    /// Новое название комнаты (свой текст, тип комнаты, голос) — один шаг «Отменить», сохраняется сразу.
    func renameRoom(at index: Int, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard rooms.indices.contains(index), !clean.isEmpty, clean != rooms[index].plan.name else { return }
        pushHistory()
        let old = rooms[index].plan.name
        rooms[index].plan.name = clean
        rooms[index].plan.editedAt = Date()
        // Проект из одной комнаты называется по ней (как «Переименовать проект» у одной комнаты).
        if rooms.count == 1, plans.count <= 1, rooms[index].plan.apartmentID == nil, title == old || title == old.tr { title = clean }
        syncPlan(index)
        // По названию 3D узнаёт тип комнаты (кухня, санузел) — комната перестраивается, замечания — заново.
        rebuildRoom(index)
        onSave?(rooms[index].plan)
        revision += 1
        refreshDerived(rooms: [index])
        houseEdited(walls: false)
    }

    /// «Тип комнаты»: название и тип (её самой и всех её концепций) — один шаг «Отменить». Тип концепции главнее названия
    /// (`RoomKind.detect`), поэтому меняется и он: значок, подбор «Для комнаты» и черновые работы сметы — по новому типу.
    func setRoomKind(at index: Int, kind: RoomKind, name: String) {
        guard rooms.indices.contains(index) else { return }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let old = rooms[index].plan.name
        pushHistory()
        if !clean.isEmpty { rooms[index].plan.name = clean }
        rooms[index].plan.kind = kind.rawValue
        for i in rooms[index].plan.proposals.indices {
            rooms[index].plan.proposals[i].roomKind = kind.rawValue
            rooms[index].plan.proposals[i].roomPurpose = kind.purposeTitle
        }
        rooms[index].plan.editedAt = Date()
        // Проект из одной комнаты называется по ней (как в `renameRoom`).
        if rooms.count == 1, plans.count <= 1, rooms[index].plan.apartmentID == nil, title == old || title == old.tr {
            title = rooms[index].plan.name
        }
        syncPlan(index)
        rebuildRoom(index)
        onSave?(rooms[index].plan)
        revision += 1
        refreshDerived(rooms: [index])
        houseEdited(walls: false)
    }

    /// Убрать комнату из проекта — один шаг «Отменить» (комната вернётся со всем, что в ней было). Её файлы (скан, рендеры)
    /// стираются, только когда студию закрывают (`deletedRooms`), — до тех пор «Отменить» её возвращает. Последнюю комнату
    /// этажа не убираем. false — не убрали.
    @discardableResult func deleteRoom(at index: Int) -> Bool {
        guard rooms.indices.contains(index), rooms.count > 1 else { return false }
        pushHistory()
        let shown = rooms
        selection = nil
        surfacePick = nil
        clearMeasure()
        voiceWall = nil
        if wholeHouse { exitHouse() }
        // Камера стояла «от двери» в этой комнате — после удаления весь этаж из угла; в другой — номер сдвигается.
        let wasInside = eyeRoom == index
        if let eye = eyeRoom { eyeRoom = eye == index ? nil : (eye > index ? eye - 1 : eye) }
        let plan = rooms.remove(at: index).plan
        plans.removeAll { $0.id == plan.id }
        if !deletedRooms.contains(where: { $0.id == plan.id }) { deletedRooms.append(plan) }
        onDelete?(plan)
        if focus > index { focus -= 1 } else if focus == index { focus = min(index, rooms.count - 1) }
        roomsChanged(from: shown)
        buildRooms()
        houseEdited(walls: true)
        revision += 1
        issues = [:]
        refreshDerived()
        if wasInside, mode == .inside { applyCamera(.corner, cycle: false) }
        refreshLanding()
        return true
    }

    /// Комната в кадре: она — в фокусе; на 2D‑плане холст её приближает (`roomFocusToken`), в 3D камера подлетает и
    /// вписывает её в свободную от панелей область — с той же стороны, что «Угол» (без анимации, если просили меньше движения).
    func frameRoom(_ index: Int) {
        guard rooms.indices.contains(index) else { return }
        if focus != index { focus = index }
        if mode == .plan { roomFocusToken += 1; return }
        guard !StudioReel.owns, mode == .inside, !(wholeHouse && housePreset == .outside) else { return }
        cameraRig.stop()
        setEyeRoom(nil)
        cameraPreset = nil
        setLens(StudioLens.overview, over: 0.6)
        let azimuth: Float = 0.42 + Float(corner) * .pi / 2, elevation: Float = 0.95
        let direction = SIMD3<Float>(sin(azimuth) * cos(elevation), sin(elevation), cos(azimuth) * cos(elevation))
        let pose: (eye: SIMD3<Float>, orientation: simd_quatf, pivot: SIMD3<Float>)
        if let fitted = fittedPose(modelPoints([index]), direction: direction) {
            pose = fitted
        } else {
            // Экран ещё не известен — середина комнаты с запасом по её размеру (как «В 3D»).
            let b = rooms[index].plan.bounds
            let center = rooms[index].toApartment(PlanPoint(x: (b.minX + b.maxX) / 2, y: (b.minY + b.maxY) / 2))
            let radius = Float(max(2.5, max(b.maxX - b.minX, b.maxY - b.minY) * 0.9))
            let aim = SIMD3<Float>(Float(center.x), 0.4, Float(center.y))
            let eye = aim + direction * (radius * 2.2)
            pose = (eye, simd_quatf(simd_float3x3(columns: lookBasis(from: eye, to: aim))), aim)
        }
        SCNTransaction.begin()
        SCNTransaction.animationDuration = StudioReel.span(reduceMotion ? 0 : 0.6)
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(controlPoints: 0.65, 0, 0.35, 1)
        camera.simdPosition = pose.eye
        camera.simdOrientation = pose.orientation
        SCNTransaction.commit()
        // Лист после этого опустится или поднимется — `stageInsetsChanged` впишет комнату заново, пока камеру не трогали.
        framedRoom = (rooms[index].id, pose.eye)
        pivot = SCNVector3(pose.pivot.x, pose.pivot.y, pose.pivot.z)
        view?.defaultCameraController.target = pivot
    }

    /// Комнаты этажа добавились или ушли (правка, «Отменить», «Вернуть»); `shown` — комнаты, какими их видели до этого.
    /// У дома в несколько этажей раскладка общая для всех этажей: места комнат этажа считаются заново — так их ставит
    /// весь дом и новое открытие студии; остальные этажи дома перестроятся, когда понадобятся. У одного этажа места не
    /// меняются. Камера едет вместе с комнатами — вид на экране не прыгает. Заголовок — как при новом открытии: одна
    /// комната без квартиры называется по себе, несколько — по квартире.
    func roomsChanged(from shown: [StudioRoom]) {
        if levels.count > 1, !rooms.isEmpty {
            // Планы — по времени создания, как их отдаёт новое открытие студии («Отменить» удаления ставит комнату в конец `plans`).
            let fresh = StudioRoom.rooms(plans.sorted { $0.createdAt < $1.createdAt }, focus: nil, level: level)
            for index in rooms.indices {
                guard let next = fresh.first(where: { $0.id == rooms[index].id }) else { continue }
                rooms[index] = StudioRoom(plan: rooms[index].plan, proposalID: rooms[index].proposalID, turn: next.turn, shift: next.shift,
                                          revision: rooms[index].revision)
            }
            houseStage.edited(levels, walls: true)
        }
        followFrame(from: shown, to: rooms)
        let wasSingle = shown.count == 1 && shown[0].plan.apartmentID == nil
        let isSingle = rooms.count == 1 && plans.count <= 1 && rooms[0].plan.apartmentID == nil
        if wasSingle, !isSingle, let name = rooms.compactMap(\.plan.apartmentName).first,
           title == shown[0].plan.name || title == shown[0].plan.name.tr {
            title = name
        } else if isSingle, !wasSingle, let name = shown.compactMap(\.plan.apartmentName).first, title == name {
            title = rooms[0].plan.name
        }
    }

    /// Места комнат сдвинулись или повернулись (раскладка заново): камера, точка вращения и запомненные ракурсы — тем же
    /// движением, без анимации.
    func followFrame(from old: [StudioRoom], to new: [StudioRoom]) {
        guard let before = old.first(where: { room in new.contains { $0.id == room.id } }),
              let after = new.first(where: { $0.id == before.id }) else { return }
        let delta = after.turn - before.turn
        let origin = after.toApartment(before.toRoom(PlanPoint(x: 0, y: 0)))
        guard abs(remainder(delta, 2 * .pi)) > 1e-9 || origin.length > 1e-9 else { return }
        // План (x, y) — сцена (x, 0, y); поворот плана на delta — поворот сцены вокруг вертикали на −delta.
        let c = Float(cos(delta)), s = Float(sin(delta)), tx = Float(origin.x), tz = Float(origin.y)
        func carried(_ p: SIMD3<Float>) -> SIMD3<Float> { SIMD3<Float>(p.x * c - p.z * s + tx, p.y, p.x * s + p.z * c + tz) }
        let spin = simd_quatf(angle: -Float(delta), axis: SIMD3<Float>(0, 1, 0))
        cameraRig.stop()
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        camera.simdPosition = carried(camera.simdPosition)
        camera.simdOrientation = spin * camera.simdOrientation
        SCNTransaction.commit()
        let center = carried(SIMD3<Float>(pivot.x, pivot.y, pivot.z))
        pivot = SCNVector3(center.x, center.y, center.z)
        view?.defaultCameraController.target = pivot
        if let pose = framedPose { framedPose = (carried(pose.position), spin * pose.orientation) }
        if let home = morphHome {
            let homePivot = carried(SIMD3<Float>(home.pivot.x, home.pivot.y, home.pivot.z))
            morphHome = (carried(home.position), spin * home.orientation, SCNVector3(homePivot.x, homePivot.y, homePivot.z))
        }
    }
}
