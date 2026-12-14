import Foundation

// MARK: - Электрика: трассы кабеля от щита к точкам ElectricPlanner (сам план точек не меняется — только вызывается).
// Правила трассы: горизонтально — в полосе 0,15 м под потолком вдоль стен, вертикально — строго над точкой, повороты
// под 90°; к потолочному светильнику — по потолку перпендикулярно ближайшей стене. Точки одной группы щита идут
// цепочкой (шлейф через распаечные коробки), как обычно монтируют, а не каждая отдельным кабелем от щита.

enum MEPElectric {
    /// Щит: деталь плана с названием «Щит»/«Щиток» (или "panel") → её центр; нет — у входной двери, допущение «уточнить».
    static func panel(for plan: FloorPlan) -> (point: PlanPoint, assumed: Bool) {
        if let marked = plan.features.first(where: { f in
            f.center != nil && ["щит", "panel", "board"].contains { (f.title ?? "").lowercased().contains($0) }
        }), let center = marked.center {
            return (center, false)
        }
        if let door = plan.doors.first {
            // Рядом с дверью, в 0,3 м от её края по стене — обычное место квартирного щитка.
            let dir = door.end - door.start
            let len = max(dir.length, 1e-6)
            let p = door.start - dir * (0.3 / len)
            return (MEPGeometry.project(p, on: plan.outline).point, true)
        }
        return (plan.outline.first ?? PlanPoint(x: 0, y: 0), true)
    }

    /// Трассы всех точек комнаты. `panel` — своя точка щита (перетащили в слое); nil — `panel(for:)`.
    static func routes(plan: FloorPlan, electric: ElectricPlan, furniture: [DesignFurniture] = [], panel custom: PlanPoint? = nil) -> MEPPlan {
        let outline = plan.outline
        guard outline.count >= 3, !electric.points.isEmpty else { return MEPPlan() }
        let ceiling = plan.ceilingHeight
        let zone = ceiling - MEPNorms.cableZone
        let found = panel(for: plan)
        let panelPoint = custom ?? found.point
        var result = MEPPlan()
        if custom == nil && found.assumed {
            result.assumptions.append(MEPAssumption(code: "panelAssumed", message: "Щит поставлен у входной двери — уточните, где он на самом деле.",
                                                    at: MEPNode(panelPoint, z: MEPNorms.panelHeight)))
        }
        // Номер группы человек вводит сам — два одинаковых не роняют расчёт: берётся первая.
        let circuits = Dictionary(electric.circuits.map { ($0.number, $0) }, uniquingKeysWith: { first, _ in first })
        // Группы по порядку номеров; внутри группы — по пути вдоль стен от щита, ближние первыми.
        let groups = Dictionary(grouping: electric.points, by: \.circuit).sorted { $0.key < $1.key }
        for (number, points) in groups {
            let ordered = points.sorted { a, b in
                wallPath(from: panelPoint, to: a.position, outline) < wallPath(from: panelPoint, to: b.position, outline)
            }
            let cable = circuits[number]?.cable ?? "ВВГнг(А)‑LS 3×2,5"
            var from = MEPNode(panelPoint, z: MEPNorms.panelHeight)
            for (index, point) in ordered.enumerated() {
                let system: MEPSystem = point.kind.isSocket ? .power : .lighting
                let nodes = route(from: from, to: point, outline: outline, zone: zone, ceiling: ceiling)
                result.runs.append(MEPRun(id: "el-\(number)-\(index + 1)", system: system, size: cable, nodes: nodes,
                                          target: point.purpose, circuit: number))
                // Следующая точка группы — от этой: на потолке у светильника, у стены — в зоне над точкой.
                from = nodes.last.map { $0.z >= ceiling - 1e-6 ? $0 : MEPNode($0.x, $0.y, zone) } ?? from
            }
        }
        result.issues += MEPChecks.electric(result.runs, plan: plan, furniture: furniture, points: electric.points)
        return result
    }

    /// Трасса к одной точке от `from` (щит, предыдущая точка группы на стене или на потолке).
    static func route(from: MEPNode, to point: ElectricPoint, outline: [PlanPoint], zone: Double, ceiling: Double) -> [MEPNode] {
        var nodes: [MEPNode] = [from]
        var start = from.plan
        if from.z >= ceiling - 1e-6 {
            // С потолка (от светильника) — назад к ближайшей стене по перпендикуляру, там вниз в зону.
            let wall = MEPGeometry.project(start, on: outline).point
            nodes.append(MEPNode(wall, z: ceiling))
            nodes.append(MEPNode(wall, z: zone))
            start = wall
        } else {
            nodes.append(MEPNode(start, z: zone))
        }
        let onCeiling = point.wall == nil && point.kind.isLight && point.kind != .wallLight
        let target = onCeiling ? MEPGeometry.project(point.position, on: outline).point : point.position
        // Путь начинается с проекции на стену: точка за стеной (выключатель снаружи у двери) — сначала к стене, не наискось.
        for p in MEPGeometry.alongWalls(from: start, to: target, outline: outline) { nodes.append(MEPNode(p, z: zone)) }
        if onCeiling {
            nodes.append(MEPNode(target, z: ceiling))
            nodes.append(MEPNode(point.position, z: ceiling))
        } else {
            nodes.append(MEPNode(point.position, z: zone))
            nodes.append(MEPNode(point.position, z: point.height))
        }
        return MEPGeometry.dedupe(nodes)
    }

    private static func wallPath(from: PlanPoint, to: PlanPoint, _ outline: [PlanPoint]) -> Double {
        let path = MEPGeometry.alongWalls(from: from, to: to, outline: outline)
        return zip(path, path.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
    }
}
