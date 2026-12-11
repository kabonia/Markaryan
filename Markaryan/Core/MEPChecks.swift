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
                    // Вертикальный спуск в дверном проёме (над проёмом — можно).
                    for door in plan.doors where min(a.z, b.z) < door.height + (door.elevation ?? 0)
                        && MEPGeometry.distance(a.plan, toSegment: door.start, door.end) < 0.05 {
                        let along = (a.plan - door.start).dot(door.end - door.start) / max((door.end - door.start).dot(door.end - door.start), 1e-9)
                        if along > 0.02 && along < 0.98 {
                            issues.append(MEPIssue(severity: .error, code: "doorCrossing", message: "Спуск кабеля попадает в дверной проём.", system: run.system, at: a))
                        }
                    }
                }
                // Трубы и стояки плана вертикальные: спуск кабеля идёт вдоль них, горизонтальная трасса — пересекает.
                for pipe in pipes {
                    let gap = MEPGeometry.distance(pipe.center, toSegment: a.plan, b.plan) - pipe.radius - MEPNorms.cableRadius
                    if let issue = clearance(gap: gap, parallel: vertical, gas: pipe.gas, system: run.system, at: a) { issues.append(issue) }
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

    /// Кабель у трубы (ПУЭ, пп. 2.1.56–2.1.57): вдоль — не ближе 0,1 м (газ — 0,4 м), при пересечении — 50 мм (газ — 100 мм);
    /// ближе 250 мм при пересечении — защита кабеля на 250 мм в обе стороны.
    static func clearance(gap: Double, parallel: Bool, gas: Bool, system: MEPSystem, at: MEPNode) -> MEPIssue? {
        if parallel {
            if gas && gap < MEPNorms.gasClearance {
                return MEPIssue(severity: .error, code: "gasClearance", message: "Кабель вдоль газовой трубы ближе 40 см — перенесите трассу (ПУЭ, п. 2.1.57).", system: system, at: at)
            }
            if !gas && gap < MEPNorms.pipeClearance {
                return MEPIssue(severity: .warning, code: "pipeClearance", message: "Кабель вдоль трубы ближе 10 см — разнесите (ПУЭ, п. 2.1.57).", system: system, at: at)
            }
        } else {
            if gas && gap < MEPNorms.gasCrossing {
                return MEPIssue(severity: .error, code: "gasCrossing", message: "Кабель пересекает газовую трубу ближе 10 см — перенесите трассу (ПУЭ, п. 2.1.56).", system: system, at: at)
            }
            if !gas && gap < MEPNorms.pipeCrossing {
                return MEPIssue(severity: .warning, code: "pipeCrossing", message: "Кабель пересекает трубу ближе 5 см — разнесите (ПУЭ, п. 2.1.56).", system: system, at: at)
            }
            if gap < MEPNorms.crossingProtection {
                return MEPIssue(severity: .note, code: "cableProtection", message: "Кабель ближе 25 см к трубе: защитите его на 25 см в обе стороны (ПУЭ, п. 2.1.56).", system: system, at: at)
            }
        }
        return nil
    }

    /// Кабели рядом с трубами воды и канализации — по расстоянию между отрезками в пространстве. На отрезок кабеля —
    /// по одному замечанию каждого вида, в самом близком месте; защита кабеля не дублирует «пересекает ближе 5 см».
    static func cables(_ cables: [MEPRun], pipes: [MEPRun]) -> [MEPIssue] {
        var issues: [MEPIssue] = []
        for cable in cables where cable.system.layer == .electric {
            for (a, b) in zip(cable.nodes, cable.nodes.dropFirst()) {
                var closest: [String: (gap: Double, issue: MEPIssue)] = [:]
                func keep(_ issue: MEPIssue, _ gap: Double) {
                    if closest[issue.code].map({ gap < $0.gap }) ?? true { closest[issue.code] = (gap, issue) }
                }
                for pipe in pipes where pipe.system.layer != .electric {
                    let radius = Double(pipe.diameter ?? 20) / 2000
                    for (p, q) in zip(pipe.nodes, pipe.nodes.dropFirst()) {
                        let near = MEPGeometry.distance(a, b, to: p, q)
                        let gap = near.distance - radius - MEPNorms.cableRadius
                        guard gap < MEPNorms.crossingProtection else { continue }
                        let parallel = MEPGeometry.parallel(a, b, p, q)
                        if let issue = clearance(gap: gap, parallel: parallel, gas: false, system: cable.system, at: near.at) { keep(issue, gap) }
                        if pipe.system == .hotWater {
                            keep(MEPIssue(severity: .note, code: "cableHeat", message: "Рядом горячая труба: кабель — с защитой от нагрева (ПУЭ, п. 2.1.56).",
                                          system: cable.system, at: near.at), gap)
                        }
                    }
                }
                if closest["pipeCrossing"] != nil { closest["cableProtection"] = nil }
                issues += closest.values.map(\.issue)
            }
        }
        return dedupe(issues)
    }

    /// Вода и канализация: сток не идёт вверх, уклон не меньше нормы, трубы у пола — не через дверной проём.
    static func plumbing(_ runs: [MEPRun], plan: FloorPlan) -> [MEPIssue] {
        var issues: [MEPIssue] = []
        for run in runs where run.system.layer != .electric {
            for (a, b) in zip(run.nodes, run.nodes.dropFirst()) {
                let span = a.plan.distance(to: b.plan)
                if run.system == .sewer {
                    // Узлы канализации — по ходу стока.
                    if b.z > a.z + 1e-6 {
                        issues.append(MEPIssue(severity: .error, code: "uphill", message: "Канализация идёт вверх по ходу стока — вода не уйдёт.", system: .sewer, at: a))
                    } else if span > 0.01 {
                        let slope = (a.z - b.z) / span
                        if slope < MEPNorms.slope(run.diameter ?? 50) - 1e-4 {
                            issues.append(MEPIssue(severity: .warning, code: "slopeLow", message: "Уклон канализации меньше нормы: Ø50 — 3 %, Ø110 — 2 % (СП 30.13330.2020, п. 17.3).",
                                                   system: .sewer, at: a, value: slope))
                        }
                    }
                }
                guard span > 1e-6 else { continue }
                for door in plan.doors where min(a.z, b.z) < door.height + (door.elevation ?? 0) {
                    if MEPGeometry.crosses(a.plan, b.plan, door.start, door.end) || alongDoor(a.plan, b.plan, door) {
                        issues.append(MEPIssue(severity: .warning, code: "pipeDoor", message: "Труба проходит через дверной проём — только в полу (в стяжке) или в обход.",
                                               system: run.system, at: a))
                    }
                }
            }
        }
        return dedupe(issues)
    }

    /// Мокрые зоны над жилыми комнатами (ПП РФ № 47, п. 24; СП 54.13330.2022, пп. 7.20–7.21 и примечание к п. 7.20).
    /// Комнаты одной квартиры или дома на разных уровнях сравниваются по плану; что под комнатой у соседей — по отметке
    /// человека (`below`: id комнаты → что под ней). В частном доме нормы этого не запрещают — только подсказка.
    /// Ответ: id верхней комнаты → замечания (место — в её координатах).
    static func wetZones(_ plans: [FloorPlan], kind: ProjectKind?, below: [UUID: RoomKind] = [:]) -> [UUID: [MEPIssue]] {
        var out: [UUID: [MEPIssue]] = [:]
        let house = kind == .house
        func check(_ upper: FloorPlan, over lower: RoomKind, sameHome: Bool, at: PlanPoint?) {
            let living: Set<RoomKind> = [.living, .bedroom, .kids, .office]
            let wet = isWet(upper), kitchen = !wet && isKitchen(upper)
            let washer = !wet && !kitchen && (upper.proposals.last?.furniture ?? []).contains { $0.model == "washer" }
            var found: [(code: String, message: String)] = []
            if wet && living.contains(lower) {
                found.append(("wetOverLiving", "Санузел над жилой комнатой — запрещено (ПП РФ № 47, п. 24; СП 54.13330.2022, п. 7.20)."))
            }
            if wet && lower == .kitchen && !sameHome {
                found.append(("wetOverKitchen", "Санузел над кухней — запрещено, кроме двухуровневых квартир (СП 54.13330.2022, п. 7.20)."))
            }
            if kitchen && living.contains(lower) {
                found.append(("kitchenOverLiving", "Кухня над жилой комнатой — запрещено (ПП РФ № 47, п. 24; СП 54.13330.2022, п. 7.21)."))
            }
            if washer && living.contains(lower) {
                found.append(("washerOverLiving", "Стиральная машина над жилой комнатой — запрещено (СП 54.13330.2022, примечание к п. 7.20)."))
            }
            for item in found {
                out[upper.id, default: []].append(house
                    ? MEPIssue(severity: .note, code: item.code,
                               message: "Мокрая зона над жилой комнатой: в частном доме это не запрещено, но нужны надёжная гидро- и шумоизоляция.",
                               system: .sewer, at: at.map { MEPNode($0, z: 0) })
                    : MEPIssue(severity: .error, code: item.code, message: item.message, system: .sewer, at: at.map { MEPNode($0, z: 0) }))
            }
        }
        // Что под комнатой отметил человек (соседи снизу): весь пол комнаты, без геометрии.
        for plan in plans {
            if let lower = below[plan.id] { check(plan, over: lower, sameHome: false, at: nil) }
        }
        // Уровни одной квартиры или дома: где комнаты перекрываются в плане больше 0,3 м².
        for apartment in Apartment.group(plans) where apartment.levels.count > 1 {
            for upper in apartment.rooms {
                let level = upper.level ?? 0
                guard let lowerLevel = apartment.levels.filter({ $0 < level }).max() else { continue }
                for lower in apartment.rooms where (lower.level ?? 0) == lowerLevel {
                    guard let lowerKind = roomKind(lower) else { continue }
                    let shared = overlap(upper, lower)
                    guard shared.area > 0.3, let center = shared.center else { continue }
                    check(upper, over: lowerKind, sameHome: true, at: center)
                }
            }
        }
        return out.mapValues(dedupe)
    }

    /// Тип комнаты: из концепции, из назначения, из названия и скана; nil — неизвестно (не считаем жилой).
    static func roomKind(_ plan: FloorPlan) -> RoomKind? {
        plan.proposals.last?.roomKind.flatMap(RoomKind.init(rawValue:))
            ?? RoomKind.keyword(plan.proposals.last?.roomPurpose ?? "")
            ?? RoomKind.fromScan(plan)
    }

    /// Санузел, ванная, душевая, постирочная.
    static func isWet(_ plan: FloorPlan) -> Bool {
        let name = plan.name.lowercased()
        if ["постироч", "laundry"].contains(where: { name.contains($0) }) { return true }
        return roomKind(plan) == .bathroom
    }

    /// Кухня или кухня‑гостиная (студия с кухней).
    static func isKitchen(_ plan: FloorPlan) -> Bool {
        switch roomKind(plan) {
        case .kitchen?: return true
        case .living?:
            return RoomKind.kitchenAllowed(.living, text: plan.name + " " + (plan.proposals.last?.roomPurpose ?? ""))
                || (plan.proposals.last?.furniture ?? []).contains { $0.model == "kitchen" }
        default: return false
        }
    }

    /// Площадь перекрытия двух комнат в плане квартиры (сетка 0,2 м) и середина общего места — в координатах `a`.
    static func overlap(_ a: FloorPlan, _ b: FloorPlan, step: Double = 0.2) -> (area: Double, center: PlanPoint?) {
        let pa = a.placement ?? .identity, pb = b.placement ?? .identity
        let outerA = a.outline.map(pa.apply), outerB = b.outline.map(pb.apply)
        guard outerA.count >= 3, outerB.count >= 3 else { return (0, nil) }
        let xs = outerA.map(\.x), ys = outerA.map(\.y)
        var hits: [PlanPoint] = []
        var y = ys.min()! + step / 2
        while y < ys.max()! {
            var x = xs.min()! + step / 2
            while x < xs.max()! {
                let p = PlanPoint(x: x, y: y)
                if PlanMath.contains(outerA, p) && PlanMath.contains(outerB, p) { hits.append(p) }
                x += step
            }
            y += step
        }
        guard !hits.isEmpty else { return (0, nil) }
        let mean = hits.reduce(PlanPoint(x: 0, y: 0), +) * (1 / Double(hits.count))
        return (Double(hits.count) * step * step, pa.unapply(mean))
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
