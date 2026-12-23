import Foundation

// MARK: - «Переснять», пока раздел «Комната» не влит
// Те же вызовы есть в разделе «Комната» (RoomDesigns+App.swift) — полнее: буквы стен у фото, поздние детали и 3D‑модель скана.
// Вольётся — этот файл удалить целиком, экраны менять не нужно.

@MainActor private enum LastRetake {
    /// Комната до пересъёмки и стены её фото — для «Отменить».
    static var before: FloorPlan?
    static var photoWalls: [UUID: Int] = [:]
}

extension AppStore {
    /// Съёмка `scan`, сохранённая новой комнатой, даёт размеры комнате `room`; второй комнаты не остаётся. Имя, дизайн, место в
    /// квартире и сам номер комнаты прежние — за него держатся фото, задачи и замечания. false — одной из комнат уже нет.
    @discardableResult
    func retakeRoom(_ room: FloorPlan.ID, with scan: FloorPlan.ID) -> Bool {
        guard room != scan, let before = floorPlans.first(where: { $0.id == room }), let fresh = floorPlans.first(where: { $0.id == scan }) else { return false }
        LastRetake.before = before
        LastRetake.photoWalls = Dictionary(projectPhotos.compactMap { photo in photo.roomID == room ? photo.wall.map { (photo.id, $0) } : nil }, uniquingKeysWith: { $1 })
        var plan = before
        plan.source = fresh.source
        plan.floorPolygon = fresh.floorPolygon
        plan.segments = fresh.segments
        plan.objects = fresh.objects
        plan.columns = fresh.columns
        plan.features = fresh.features
        plan.ceilingHeight = fresh.ceilingHeight
        plan.survey = fresh.survey
        plan.modelFilename = fresh.modelFilename
        plan.scan3D = fresh.scan3D
        plan.measure = fresh.measure
        plan.proposals = before.proposals.map { $0.placed(in: plan) }
        plan.editedAt = Date()
        floorPlans = floorPlans.compactMap { $0.id == scan ? nil : ($0.id == room ? plan : $0) }
        return true
    }

    /// «Отменить» сразу после «Переснять»: прежние размеры и модель; дизайн, который пришёл за эти секунды, остаётся.
    @discardableResult
    func undoRetake(_ room: FloorPlan.ID) -> Bool {
        guard var plan = LastRetake.before, plan.id == room, let now = planInAnyObject(room) else { return false }
        let known = Set(plan.proposals.map(\.id))
        plan.proposals += now.proposals.filter { !known.contains($0.id) }.map { $0.placed(in: plan) }
        plan.editedAt = Date()
        updatePlanInAnyObject(plan)
        for (photo, wall) in LastRetake.photoWalls {
            if let index = projectPhotos.firstIndex(where: { $0.id == photo }) { projectPhotos[index].wall = wall }
        }
        LastRetake.before = nil
        return true
    }
}
