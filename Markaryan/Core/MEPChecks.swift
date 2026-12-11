import Foundation

// MARK: - Проверки «как правильно» для трасс. Работают и для трасс, которые человек поправил руками в слое.

enum MEPChecks {
    /// Трубы и стояки плана (детали `.pipe`, `.riser` с центром): газ — `.pipe` с названием «Газ».
    struct Pipe: Equatable {
        let center: PlanPoint
        let radius: Double
        let gas: Bool
        let title: String
    }

    static func pipes(_ plan: FloorPlan) -> [Pipe] {
        plan.features.compactMap { f -> Pipe? in
            guard f.kind == .pipe || f.kind == .riser, let center = f.center else { return nil }
            let title = (f.title ?? "").lowercased()
            let gas = f.kind == .pipe && (title.contains("газ") || title.contains("gas"))
            let size = f.width ?? f.depth ?? (f.kind == .riser ? 0.11 : 0.05)
            return Pipe(center: center, radius: size / 2, gas: gas, title: f.title ?? (f.kind == .riser ? "Стояк" : "Труба"))
        }
    }

    /// Электрика: зоны прокладки, отступы от труб и газа, зоны ванной, дверные проёмы.
    static func electric(_ runs: [MEPRun], plan: FloorPlan, furniture: [DesignFurniture], points: [ElectricPoint]) -> [MEPIssue] {
        var issues: [MEPIssue] = []
        let ceiling = plan.ceilingHeight
        let outline = plan.outline
        let pipes = self.pipes(plan)
        for run in runs {
            for (a, b) in zip(run.nodes, run.nodes.dropFirst()) {
                let horizontal = abs(a.z - b.z) < 1e-6
                let vertical = a.plan.distance(to: b.plan) < 1e-6
                if !horizontal && !vertical {
                    issues.append(MEPIssue(severity: .error, code: "diagonal", message: "Кабель идёт наискось — только горизонтально и вертикально.", system: run.system, at: a))
                    continue
                }
                if horizontal {
                    let onCeiling = a.z >= ceiling - 1e-6
                    let inZone = onCeiling || a.z >= ceiling - MEPNorms.cableZone - 1e-6 || a.z <= MEPNorms.cableZone + 1e-6
                    if !inZone {
                        issues.append(MEPIssue(severity: .error, code: "notInZone", message: "Горизонтальная трасса вне зоны 15 см у потолка или пола.", system: run.system, at: a))
                    }
                    // По стене — только вдоль неё (на потолке можно поперёк комнаты).
                    if !onCeiling {
                        let mid = PlanPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                        if MEPGeometry.project(mid, on: outline).point.distance(to: mid) > 0.15 {
                            issues.append(MEPIssue(severity: .error, code: "offWall", message: "Трасса по стене отходит от стены.", system: run.system, at: a))
                        }
                    }
                    // Над дверью трасса должна идти выше проёма.
                    for door in plan.doors where a.z < door.height + (door.elevation ?? 0) + 0.05 {
                        if MEPGeometry.crosses(a.plan, b.plan, door.start, door.end) || alongDoor(a.plan, b.plan, door) {
                            issues.append(MEPIssue(severity: .error, code: "doorCrossing", message: "Трасса проходит через дверной проём.", system: run.system, at: a))
                        }
                    }
                } else {
                    // Вертикальный спуск в дверном проёме.
                    for door in plan.doors where MEPGeometry.distance(a.plan, toSegment: door.start, door.end) < 0.05 {
                        let along = (a.plan - door.start).dot(door.end - door.start) / max((door.end - door.start).dot(door.end - door.start), 1e-9)
                        if along > 0.02 && along < 0.98 {
                            issues.append(MEPIssue(severity: .error, code: "doorCrossing", message: "Спуск кабеля попадает в дверной проём.", system: run.system, at: a))
                        }
                    }
                }
                for pipe in pipes {
                    let gap = MEPGeometry.distance(pipe.center, toSegment: a.plan, b.plan) - pipe.radius
                    if pipe.gas && gap < MEPNorms.gasClearance {
                        issues.append(MEPIssue(severity: .error, code: "gasClearance", message: "Кабель ближе 40 см к газовой трубе — перенесите трассу (ПУЭ 2.1.56).", system: run.system, at: a))
                    } else if !pipe.gas && gap < MEPNorms.pipeClearance {
                        issues.append(MEPIssue(severity: .warning, code: "pipeClearance", message: "Кабель ближе 10 см к трубе или стояку (ПУЭ 2.1.56).", system: run.system, at: a))
                    }
                }
            }
        }
        // Розетки у ванны и душа: не ближе 0,6 м (зоны 0–2, ГОСТ Р 50571.7.701).
        let wet = furniture.filter { ["bathtub", "shower"].contains($0.model) }
        for point in points where point.kind.isSocket {
            if wet.contains(where: { $0.footprint.distance(to: point.position) < MEPNorms.bathSocketDistance - 1e-6 }) {
                issues.append(MEPIssue(severity: .error, code: "bathZone", message: "Розетка ближе 60 см к ванне или душу (ГОСТ Р 50571.7.701).", system: .power,
                                       at: MEPNode(point.position, z: point.height)))
            }
        }
        return dedupe(issues)
    }

    /// Отрезок идёт по линии двери (по той же стене) и перекрывает проём хотя бы на 2 см.
    static func alongDoor(_ a: PlanPoint, _ b: PlanPoint, _ door: PlanSegment) -> Bool {
        let d = door.end - door.start
        let len2 = d.dot(d)
        guard len2 > 1e-9 else { return false }
        let len = len2.squareRoot()
        func offLine(_ p: PlanPoint) -> Double { abs(d.x * (p.y - door.start.y) - d.y * (p.x - door.start.x)) / len }
        guard offLine(a) < 0.05, offLine(b) < 0.05 else { return false }
        let ta = (a - door.start).dot(d) / len, tb = (b - door.start).dot(d) / len
        return min(max(ta, tb), len) - max(min(ta, tb), 0) > 0.02
    }

    /// Одно и то же замечание в одном месте — один раз.
    static func dedupe(_ issues: [MEPIssue]) -> [MEPIssue] {
        var out: [MEPIssue] = []
        for issue in issues where !out.contains(where: { $0.code == issue.code && ($0.at.map { a in issue.at.map { a.distance(to: $0) < 0.05 } ?? false } ?? (issue.at == nil)) }) {
            out.append(issue)
        }
        return out.sorted { $0.severity < $1.severity }
    }
}
