import SceneKit
import SwiftUI
import UIKit

// MARK: - Слой «Сети» в студии: проводка и трубы из «Инженерных сетей» прямо на плане и в 3D.
// Схема считается тем же расчётом, что и экран «Инженерные сети» (`Engineering.plan`), в фоне. Точки схемы — в
// координатах объекта (`EngRoom.toObject`); в студии каждая комната стоит по-своему (`StudioRoom.toApartment`), поэтому
// точка переводится через свою комнату: объект → комната → квартира студии.

/// Что нарисовать на 2D‑плане: линии трасс и точки приборов в координатах квартиры студии.
struct StudioNetworkDrawing: Equatable {
    struct Line: Equatable {
        let layer: EngLayer
        let points: [PlanPoint]
    }
    struct Dot: Equatable {
        let layer: EngLayer
        let point: PlanPoint
    }
    var lines: [Line] = []
    var dots: [Dot] = []
    /// +1 при каждом пересчёте — ключ перерисовки плана.
    var token = 0

    var isEmpty: Bool { lines.isEmpty && dots.isEmpty }

    static func == (a: StudioNetworkDrawing, b: StudioNetworkDrawing) -> Bool { a.token == b.token }
}

enum StudioNetworks {
    /// Цвета слоёв для 3D (те же оттенки, что у дневной палитры экрана «Инженерные сети»).
    static func uiColor(_ layer: EngLayer) -> UIColor {
        switch layer {
        case .power: return UIColor(red: 0.84, green: 0.16, blue: 0.22, alpha: 1)
        case .lighting: return UIColor(red: 0.90, green: 0.60, blue: 0.0, alpha: 1)
        case .lowVoltage: return UIColor(red: 0.42, green: 0.33, blue: 0.84, alpha: 1)
        case .coldWater: return UIColor(red: 0.10, green: 0.40, blue: 0.82, alpha: 1)
        case .hotWater: return UIColor(red: 0.93, green: 0.42, blue: 0.10, alpha: 1)
        case .sewer: return UIColor(red: 0.43, green: 0.39, blue: 0.35, alpha: 1)
        case .heating: return UIColor(red: 0.78, green: 0.18, blue: 0.50, alpha: 1)
        case .ventilation: return UIColor(red: 0.0, green: 0.53, blue: 0.52, alpha: 1)
        case .gas: return UIColor(red: 0.72, green: 0.60, blue: 0.0, alpha: 1)
        }
    }

    /// Толщина трассы в 3D, м: кабели тонкие, трубы толще, канализация и вентиляция — толще всех.
    static func radius(_ layer: EngLayer) -> CGFloat {
        switch layer {
        case .power, .lighting, .lowVoltage: return 0.028
        case .coldWater, .hotWater, .heating, .gas: return 0.038
        case .sewer: return 0.055
        case .ventilation: return 0.06
        }
    }

    /// Перевод точки схемы (координаты объекта) в координаты квартиры студии через комнату.
    struct Mapper {
        private let engRooms: [UUID: EngRoom]
        private let studioRooms: [UUID: StudioRoom]
        /// Комната по умолчанию — для трасс без своей комнаты (магистрали от щита).
        private let fallback: UUID?

        init(plan: EngineeringPlan, rooms: [StudioRoom], level: Int) {
            var eng: [UUID: EngRoom] = [:]
            for room in plan.rooms where room.level == level { eng[room.id] = room }
            var studio: [UUID: StudioRoom] = [:]
            for room in rooms where eng[room.id] != nil { studio[room.id] = room }
            engRooms = eng
            studioRooms = studio
            fallback = rooms.first { eng[$0.id] != nil }?.id
        }

        var isEmpty: Bool { studioRooms.isEmpty }

        func map(_ p: PlanPoint, room id: UUID?) -> PlanPoint? {
            let key = id.flatMap { studioRooms[$0] != nil ? $0 : nil } ?? fallback
            guard let key, let eng = engRooms[key], let studio = studioRooms[key] else { return nil }
            // Объект → комната: обратный поворот и сдвиг `EngRoom.toObject`.
            let c = cos(eng.turn), s = sin(eng.turn), x = p.x - eng.shift.x, y = p.y - eng.shift.y
            let local = PlanPoint(x: x * c + y * s, y: -x * s + y * c)
            return studio.toApartment(local)
        }
    }

    /// Схема для расчёта: все этажи проекта, а у текущего — комнаты, как они сейчас в студии (с правками).
    static func input(plans: [FloorPlan], rooms: [StudioRoom], kind: ProjectKind) -> EngineeringInput {
        let current = Set(rooms.map(\.id))
        let all = plans.filter { !current.contains($0.id) } + rooms.map(\.plan)
        let standard = EngStandard.detect(region: Locale.current.region?.identifier, language: AppLanguage.code)
        return EngineeringInput(plans: all, kind: kind, standard: standard)
    }

    /// Линии и точки этажа для 2D.
    static func drawing(_ plan: EngineeringPlan, rooms: [StudioRoom], level: Int, token: Int) -> StudioNetworkDrawing {
        let mapper = Mapper(plan: plan, rooms: rooms, level: level)
        var out = StudioNetworkDrawing()
        out.token = token
        guard !mapper.isEmpty else { return out }
        for run in plan.runs(level: level) where run.layer != .ventilation {
            let points = run.nodes.compactMap { mapper.map($0.plan, room: run.roomID) }
            guard points.count > 1 else { continue }
            out.lines.append(.init(layer: run.layer, points: points))
        }
        for device in plan.devices(level: level) {
            guard let p = mapper.map(device.position, room: device.roomID) else { continue }
            out.dots.append(.init(layer: device.layer, point: p))
        }
        return out
    }

    /// Узел 3D: трубки трасс и шарики приборов этажа. «Рентген» — видны сквозь стены и мебель, как на схеме.
    static func node(_ plan: EngineeringPlan, rooms: [StudioRoom], level: Int) -> SCNNode {
        let root = SCNNode()
        root.name = "networks-level"
        let mapper = Mapper(plan: plan, rooms: rooms, level: level)
        guard !mapper.isEmpty else { return root }
        var materials: [EngLayer: SCNMaterial] = [:]
        func material(_ layer: EngLayer) -> SCNMaterial {
            if let m = materials[layer] { return m }
            let m = SCNMaterial()
            m.lightingModel = .constant
            m.diffuse.contents = uiColor(layer)
            m.readsFromDepthBuffer = false
            m.writesToDepthBuffer = false
            materials[layer] = m
            return m
        }
        for run in plan.runs(level: level) where run.layer != .ventilation {
            let points = run.nodes.compactMap { node -> SIMD3<Float>? in
                guard let p = mapper.map(node.plan, room: run.roomID) else { return nil }
                return SIMD3(Float(p.x), Float(max(0.02, node.z)), Float(p.y))
            }
            guard points.count > 1 else { continue }
            let r = radius(run.layer)
            for (a, b) in zip(points, points.dropFirst()) {
                let length = simd_distance(a, b)
                guard length > 0.005 else { continue }
                let tube = SCNCylinder(radius: r, height: CGFloat(length))
                tube.radialSegmentCount = 8
                tube.materials = [material(run.layer)]
                let piece = SCNNode(geometry: tube)
                piece.simdPosition = (a + b) / 2
                // Цилиндр стоит вдоль Y — повернуть его по отрезку.
                let up = SIMD3<Float>(0, 1, 0), dir = simd_normalize(b - a)
                let axis = simd_cross(up, dir)
                let angle = acos(max(-1, min(1, simd_dot(up, dir))))
                if simd_length(axis) > 1e-5 { piece.simdOrientation = simd_quatf(angle: angle, axis: simd_normalize(axis)) }
                else if dir.y < 0 { piece.simdOrientation = simd_quatf(angle: .pi, axis: SIMD3(1, 0, 0)) }
                piece.renderingOrder = 50
                root.addChildNode(piece)
                // Скругление на изломе.
                let joint = SCNNode(geometry: SCNSphere(radius: r))
                joint.geometry?.materials = [material(run.layer)]
                joint.simdPosition = b
                joint.renderingOrder = 50
                root.addChildNode(joint)
            }
        }
        for device in plan.devices(level: level) {
            guard let p = mapper.map(device.position, room: device.roomID) else { continue }
            let box = SCNBox(width: 0.14, height: 0.14, length: 0.14, chamferRadius: 0.035)
            box.materials = [material(device.layer)]
            let dot = SCNNode(geometry: box)
            dot.simdPosition = SIMD3(Float(p.x), Float(max(0.04, device.height)), Float(p.y))
            dot.renderingOrder = 51
            root.addChildNode(dot)
        }
        root.castsShadow = false
        root.enumerateChildNodes { node, _ in node.castsShadow = false }
        return root
    }

    /// 2D: трассы цветом слоя (штрих — как на экране «Инженерные сети»), приборы — точки.
    static func draw(_ context: inout GraphicsContext, _ drawing: StudioNetworkDrawing, _ t: StudioPlanTransform) {
        for line in drawing.lines {
            var path = Path()
            path.move(to: t.screen(line.points[0]))
            for p in line.points.dropFirst() { path.addLine(to: t.screen(p)) }
            context.stroke(path, with: .color(EngPalette.color(line.layer)), style: EngPalette.style(line.layer, scale: t.scale))
        }
        let r = max(2.5, min(5, t.scale * 0.06))
        for dot in drawing.dots {
            let c = t.screen(dot.point)
            let rect = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
            context.fill(Path(ellipseIn: rect), with: .color(Theme.panel))
            context.stroke(Path(ellipseIn: rect), with: .color(EngPalette.color(dot.layer)), lineWidth: 1.6)
        }
    }
}
