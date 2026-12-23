import Foundation

// MARK: - «Переснять», пока раздел «Комната» не влит
// Тот же вызов есть в разделе «Комната» (RoomDesigns+App.swift) — полнее: буквы стен у фото, поздние детали и 3D‑модель скана.
// Вольётся — этот файл удалить целиком, экраны менять не нужно.

extension AppStore {
    /// Съёмка `scan`, сохранённая новой комнатой, даёт размеры комнате `room`; второй комнаты не остаётся. Имя, дизайн, место в
    /// квартире и сам номер комнаты прежние — за него держатся фото, задачи и замечания. false — одной из комнат уже нет.
    @discardableResult
    func retakeRoom(_ room: FloorPlan.ID, with scan: FloorPlan.ID) -> Bool {
        guard room != scan, let before = floorPlans.first(where: { $0.id == room }), let fresh = floorPlans.first(where: { $0.id == scan }) else { return false }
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
}
