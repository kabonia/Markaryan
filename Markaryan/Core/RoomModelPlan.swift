import Foundation

// MARK: - План комнаты → вход для «3D‑модели как есть»

extension RoomModelItem.Layer {
    /// Слой предмета по названию RoomPlan (как в `FloorPlanBuilder.objectName`).
    static func of(name: String) -> RoomModelItem.Layer {
        switch name {
        case "Холодильник", "Плита", "Духовка", "Посудомойка", "Стиральная машина", "Телевизор": return .appliance
        case "Раковина", "Ванна", "Унитаз": return .plumbing
        case "Камин", "Лестница": return .structure
        default: return .furniture
        }
    }
}

extension RoomModelRoom {
    /// Комната по плану. `objects` — предметы RoomPlan с настоящими высотами над полом (телевизор на стене, навесной шкаф);
    /// без них берутся предметы плана — они считаются стоящими на полу.
    init(plan: FloorPlan, worldToRoom: [Float], objects: [RoomModelBox]? = nil) {
        func flat(_ p: PlanPoint) -> SIMD2<Float> { SIMD2(Float(p.x), Float(p.y)) }
        let height = Float(plan.ceilingHeight)
        var openings: [RoomModelOpening] = []
        for segment in plan.segments where segment.kind != .wall {
            let bottom = Float(segment.elevation ?? (segment.kind == .window ? 0.85 : 0))
            let kind: RoomModelOpening.Kind = segment.kind == .window ? .window : segment.kind == .door ? .door : .opening
            openings.append(RoomModelOpening(kind: kind, a: flat(segment.start), b: flat(segment.end), bottom: bottom, top: Swift.min(height, bottom + Float(segment.height))))
        }
        var boxes = objects ?? plan.objects.map { object in
            let tall = Float(object.height ?? 0.9)
            return RoomModelBox(layer: .of(name: object.name), name: object.name, center: SIMD3(Float(object.center.x), tall / 2, Float(object.center.y)),
                                size: SIMD3(Float(object.width), tall, Float(object.depth)), rotation: Float(object.rotation))
        }
        // Колонны и пилоны плана — часть здания от пола до потолка.
        for column in plan.columns {
            boxes.append(RoomModelBox(layer: .structure, name: "", center: SIMD3(Float(column.center.x), height / 2, Float(column.center.y)),
                                      size: SIMD3(Float(column.width), height, Float(column.depth)), rotation: Float(column.rotation)))
        }
        self.init(polygon: plan.floorPolygon.map(flat), height: height,
                  walls: plan.walls.map { RoomModelWall(a: flat($0.start), b: flat($0.end), height: Float($0.height)) },
                  openings: openings, boxes: boxes, worldToRoom: worldToRoom)
    }

    /// Мир (ARKit) → комната по плану: где план стоит в координатах скана (`placement`) и на какой высоте пол.
    static func worldToRoom(plan: FloorPlan, floor: Float) -> [Float] {
        let placement = plan.placement ?? .identity
        return RoomModelGeometry.worldToRoom(x: Float(placement.x), z: Float(placement.y), rotation: Float(placement.rotation), floor: floor)
    }
}

extension RoomScan3D {
    /// Модель → нынешний план (16 чисел по столбцам): поворот вокруг вертикали и сдвиг по полу.
    var matrix: [Float] {
        let c = Float(cos(pose.rotation)), s = Float(sin(pose.rotation))
        var m = LidarMesher.identity
        m[0] = c; m[2] = s
        m[8] = -s; m[10] = c
        m[12] = Float(pose.x); m[14] = Float(pose.y)
        return m
    }
}
