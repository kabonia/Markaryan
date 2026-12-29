import Foundation

// MARK: - Инженерные сети объекта: сборка, проверка по нормам и спецификация.
// `Engineering.plan` — весь расчёт (в фоне, не на главном потоке). Проверка работает и для правок человека: перенёс
// розетку к ванне — замечание «розетка в зоне 2» появляется сразу.

enum Engineering {
    static func plan(_ input: EngineeringInput) -> EngineeringPlan {
        let kind = input.kind ?? .apartment
        let rules = EngRules(input.standard)
        var plan = EngineeringPlan()
        plan.kind = kind
        plan.standard = input.standard
        let rooms = EngLayout.rooms(input.plans)
        guard !rooms.isEmpty else { return plan }
        plan.rooms = rooms
        plan.levels = Array(Set(rooms.map(\.level))).sorted()
        var routers: [Int: EngRouter] = [:]
        for level in plan.levels { routers[level] = EngRouter(rooms: rooms.filter { $0.level == level }) }
        // Есть ли газ: ответ человека в настройках схемы, без ответа — по плану и дизайну.
        plan.hasGas = input.options.gas ?? EngGas.detect(rooms)

        // Вода и канализация, вентиляция, отопление, газ; стояки, решётки и котёл — там, где их уточнил человек.
        let water = EngPlumbing.build(rooms: rooms, kind: input.kind, routers: routers, edits: input.edits)
        let vent = EngVent.build(rooms: rooms, risers: water.risers, gas: plan.hasGas, rules: rules, edits: input.edits)
        let heating = EngHeating.build(rooms: rooms, kind: kind, routers: routers, edits: input.edits)
        let gas: (devices: [EngDevice], runs: [EngRun], assumptions: [EngAssumption]) = plan.hasGas ? EngGas.build(rooms: rooms, edits: input.edits) : ([], [], [])
        plan.devices = water.devices + vent.devices.filter { $0.kind != .fan } + heating.devices + gas.devices
        plan.runs = water.runs + vent.runs + heating.runs + gas.runs
        plan.issues = slopes(water.issues, runs: water.runs, rules: rules)
        plan.assumptions = water.assumptions + vent.assumptions + heating.assumptions + gas.assumptions
        if plan.hasGas {
            plan.issues.append(EngIssue(id: "gas-works", severity: .note, code: "gasWorks",
                                        message: "Газовое оборудование переносит и подключает только газовая служба.", layer: .gas,
                                        roomID: nil, level: plan.levels.first ?? 0, at: nil, norm: EngNorms.gasWorks))
        }

        // Стояки — препятствия для кабеля: трасса обходит их другой стороной комнаты.
        let vertical: Set<EngDevice.Kind> = [.sewerRiser, .waterRiser, .heatingRiser, .gasRiser]
        for level in plan.levels {
            guard var router = routers[level] else { continue }
            for (index, room) in router.rooms.enumerated() {
                let points = plan.devices.filter { vertical.contains($0.kind) && $0.roomID == room.id }.map(\.position)
                    + MEPChecks.pipes(room.plan).map { MEPGeometry.project($0.center, on: room.outline).point }
                if !points.isEmpty { router.obstacles[index] = points }
            }
            routers[level] = router
        }

        // Электрика: точки комнат, правки, щит и группы, трассы.
        var built = EngElectric.devices(rooms: rooms, options: input.options, gas: plan.hasGas)
        // США, NEC 210.52(A): розетки вдоль стен жилых комнат — не дальше 1,8 м от любой точки стены.
        if let spacing = rules.wallSpacing {
            for room in rooms where room.living {
                let existing = built.devices.filter { $0.roomID == room.id && EngElectric.isReceptacle($0.kind) }.map(\.position)
                let openings = room.plan.doors + room.plan.windows
                for (index, point) in EngElectric.receptacleGaps(room: room, receptacles: existing, spacing: spacing).enumerated() {
                    // Стена из окон в пол или проём: розетку на стене не поставить (спуск прошёл бы через проём) — участок
                    // остаётся в проверке «розеток мало» (там нужна напольная розетка, NEC 210.52(A)(3)).
                    if openings.contains(where: { MEPGeometry.distance(point, toSegment: $0.start, $0.end) < EngChecks.cornerGap + 0.02 }) { continue }
                    let id = "nec-\(room.id.uuidString)-\(index)"
                    built.devices.append(EngDevice(id: id, kind: .socket, roomID: room.id, level: room.level, position: point,
                                                   height: ElectricPlanner.socketHeight, facing: EngWalls.side(at: point, in: room)?.inward,
                                                   purpose: "вдоль стены по NEC 210.52", movable: true,
                                                   wall: MEPGeometry.project(point, on: room.outline).side))
                    built.duties[id] = .sockets
                }
            }
        }
        // Перенесённая общая розетка стоит на стене на самом деле: мебель закрыла норму — розетка остаётся.
        for room in rooms {
            for (id, purpose) in EngElectric.kept(input.edits, in: room) where !built.devices.contains(where: { $0.id == id }) {
                guard let point = input.edits.target(id, in: room) else { continue }
                built.devices.append(EngDevice(id: id, kind: .socket, roomID: room.id, level: room.level, position: point, height: ElectricPlanner.socketHeight, purpose: purpose, movable: true))
                built.duties[id] = room.kind == .kitchen ? .kitchen : .sockets
            }
        }
        for fan in vent.devices where fan.kind == .fan {
            built.devices.append(fan)
            built.duties[fan.id] = .lighting
            built.wet.insert(fan.id)
        }
        var electric = built.devices
        apply(input.edits, to: &electric, rooms: rooms)
        if plan.hasGas { keepAway(&electric, from: gas.runs, rooms: rooms) }
        guard let spot = EngElectric.panelSpot(rooms: rooms, routers: routers, edits: input.edits) else {
            plan.devices += electric
            return finish(plan)
        }
        let panel = EngElectric.panel(devices: &electric, duties: built.duties, wet: built.wet, rooms: rooms, kind: kind, options: input.options, spot: spot,
                                      rules: rules)
        plan.panel = panel
        let panelCeiling = spot.room.ceiling
        plan.devices.append(EngDevice(id: "panel", kind: .panel, roomID: spot.room.id, level: spot.room.level, position: spot.point,
                                      height: EngElectric.panelHeight, facing: EngWalls.side(at: spot.point, in: spot.room)?.inward,
                                      purpose: "квартирный щит", detail: String(format: "%ld модулей", panel.enclosure), movable: true, assumed: spot.assumed,
                                      moved: input.edits.panel != nil || input.edits.panelLocal != nil))
        if spot.assumed {
            plan.assumptions.append(EngAssumption(code: "panelAssumed", message: "Щит поставлен у входной двери — уточните, где он на самом деле.",
                                                  layer: .power, level: spot.room.level, at: spot.point, target: "panel"))
        }
        if panel.powerAssumed {
            plan.assumptions.append(EngAssumption(code: "powerAssumed", message: "Разрешённая мощность принята типовой — уточните по договору с сетевой компанией.",
                                                  layer: .power, level: spot.room.level, at: nil))
        }
        // Подъём кабелей на другие этажи — над щитом.
        var risers: [Int: EngDevice] = [:]
        for level in plan.levels where level != spot.room.level {
            let storey = rooms.filter { $0.level == level }
            guard let host = storey.min(by: { MEPGeometry.project(spot.point, on: $0.outline).point.distance(to: spot.point)
                < MEPGeometry.project(spot.point, on: $1.outline).point.distance(to: spot.point) }) else { continue }
            let riser = EngDevice(id: "riser-\(level)", kind: .cableRiser, roomID: host.id, level: level,
                                  position: MEPGeometry.project(spot.point, on: host.outline).point, height: 0, purpose: "кабели от щита", assumed: true)
            risers[level] = riser
            plan.devices.append(riser)
        }
        var assumptions = plan.assumptions
        for circuit in panel.circuits {
            guard let router = routers[circuit.level] else { continue }
            plan.runs += EngElectric.routes(for: circuit, devices: electric, panel: panel, router: router, rooms: rooms,
                                            riser: risers[circuit.level], panelCeiling: panelCeiling, assumptions: &assumptions, gas: gas.runs,
                                            pipes: plan.runs.filter { $0.layer.isPipe && $0.layer != .gas })
        }
        plan.assumptions = assumptions
        plan.devices += electric
        // Слаботочка.
        var low = EngElectric.lowVoltage(devices: electric, rooms: rooms, panel: panel, router: routers[panel.level], options: input.options)
        apply(input.edits, to: &low, rooms: rooms)
        if let lowPanel = low.first(where: { $0.kind == .lowPanel }) {
            plan.runs += EngElectric.lowRoutes(devices: low, panel: lowPanel, routers: routers, risers: risers, rooms: rooms,
                                               panelLevel: panel.level, panelCeiling: panelCeiling)
        }
        plan.devices += low
        return finish(plan)
    }

    /// Проверка и спецификация готового плана; ссылки на нормы — из набора страны.
    static func finish(_ input: EngineeringPlan) -> EngineeringPlan {
        var plan = input
        plan.issues = EngChecks.dedupe(plan.issues + EngChecks.all(plan)).map { issue in
            var localized = issue
            localized.norm = EngNorms.localized(issue.norm, plan.standard)
            return localized
        }
        plan.spec = EngSpec.lines(plan)
        return plan
    }

    /// Уклоны канализации по нормам страны: США — IPC 704.1 (до 65 мм — 2 %, больше — 1 %), замечание остаётся, только
    /// если уклон меньше; в остальных странах значения СП 30 — рекомендация.
    static func slopes(_ issues: [EngIssue], runs: [EngRun], rules: EngRules) -> [EngIssue] {
        guard rules.standard != .ru else { return issues }
        return issues.compactMap { issue in
            guard issue.code == "slopeLow" else { return issue }
            let message: String
            if rules.standard == .us {
                let run = runs.first { run in
                    run.layer == .sewer && run.nodes.contains { node in issue.at.map { $0.distance(to: node) < 0.01 } ?? false }
                }
                if let value = issue.value, value >= rules.minSlope(diameter: run?.diameter ?? 50) - 1e-4 { return nil }
                message = "Уклон канализации меньше нормы IPC: до 65 мм — 2 %, от 75 мм — 1 %."
            } else {
                message = "Уклон канализации меньше рекомендуемого: Ø50 — 3 %, Ø110 — 2 %."
            }
            var changed = EngIssue(id: issue.id, severity: issue.severity, code: issue.code, message: message, layer: issue.layer,
                                   roomID: issue.roomID, level: issue.level, at: issue.at, norm: issue.norm, value: issue.value, target: issue.target)
            changed.detail = issue.detail
            return changed
        }
    }

    /// Ручные правки: точка на стене — на стену своей комнаты, свет на потолке — в пределах комнаты.
    static func apply(_ edits: EngineeringEdits, to devices: inout [EngDevice], rooms: [EngRoom]) {
        guard !edits.moved.isEmpty || !edits.local.isEmpty else { return }
        for k in devices.indices where devices[k].movable {
            guard let room = rooms.first(where: { $0.id == devices[k].roomID }), let target = edits.target(devices[k].id, in: room) ?? devices[k].was.flatMap({ edits.target($0, in: room) }) else { continue }
            if devices[k].onCeiling {
                guard room.contains(target) else { continue }
                devices[k].position = target
            } else {
                let point = MEPGeometry.project(target, on: room.outline).point
                devices[k].position = point
                devices[k].facing = EngWalls.side(at: point, in: room)?.inward ?? devices[k].facing
            }
            devices[k].moved = true
        }
    }

    /// Газ: розетки и выключатели — не ближе 0,5 м к газопроводу (ПУЭ‑7, п. 7.1.50): сдвигаем вдоль стены
    /// (кроме перенесённых вручную — у них будет замечание).
    static func keepAway(_ devices: inout [EngDevice], from gas: [EngRun], rooms: [EngRoom]) {
        let segments = gas.flatMap { run in zip(run.nodes, run.nodes.dropFirst()).map { (a: $0.0, b: $0.1) } }
        guard !segments.isEmpty else { return }
        func distance(_ node: MEPNode) -> Double {
            segments.map { MEPGeometry.distance(node, node, to: $0.a, $0.b).distance }.min() ?? .infinity
        }
        for k in devices.indices where !devices[k].moved && !devices[k].onCeiling && EngChecks.isFitting(devices[k].kind) {
            guard distance(devices[k].node) < EngChecks.gasDistance, let room = rooms.first(where: { $0.id == devices[k].roomID }),
                  let side = EngWalls.side(at: devices[k].position, in: room) else { continue }
            let length = side.start.distance(to: side.end)
            let others = devices.enumerated().filter { $0.offset != k }.map { $0.element.position }
            let openings = room.plan.doors + room.plan.windows
            var found: PlanPoint?
            search: for step in stride(from: 0.1, through: 1.5, by: 0.05) {
                for sign in [1.0, -1.0] {
                    let t = side.t + sign * step
                    guard t >= 0.15, t <= length - 0.15 else { continue }
                    let q = side.start + side.direction * t
                    if openings.contains(where: { MEPGeometry.distance(q, toSegment: $0.start, $0.end) < 0.12 }) { continue }
                    if others.contains(where: { $0.distance(to: q) < 0.1 }) { continue }
                    if distance(MEPNode(q, z: devices[k].height)) >= EngChecks.gasDistance + 0.05 { found = q; break search }
                }
            }
            if let found { devices[k].position = found }
        }
    }
}

// MARK: - Проверка

enum EngChecks {
    /// Розетки и выключатели — не ближе 0,5 м к газопроводу.
    static let gasDistance = 0.5
    /// Зоны ванной: зона 1 — до 2,25 м над полом, зона 2 — 0,6 м вокруг (ГОСТ Р 50571.7.701).
    static let zoneHeight = 2.25
    static let zone2Width = 0.6
    /// Вертикальный спуск кабеля — не ближе 100 мм к углу и проёму (рекомендация).
    static let cornerGap = 0.1

    static func all(_ plan: EngineeringPlan) -> [EngIssue] {
        var issues: [EngIssue] = []
        let rules = plan.rules
        issues += rules.standard == .us ? usZones(devices: plan.devices, rooms: plan.rooms) : zones(devices: plan.devices, rooms: plan.rooms)
        if let panel = plan.panel { issues += self.panel(panel, devices: plan.devices, rooms: plan.rooms, rules: rules) }
        issues += receptacles(devices: plan.devices, rooms: plan.rooms, rules: rules)
        issues += wiring(runs: plan.runs, rooms: plan.rooms)
        issues += clearances(runs: plan.runs, rooms: plan.rooms)
        issues += gas(devices: plan.devices, runs: plan.runs, rooms: plan.rooms)
        issues += heating(devices: plan.devices, rooms: plan.rooms)
        issues += ventilation(devices: plan.devices, rooms: plan.rooms)
        return issues
    }

    static func issue(_ code: String, _ severity: MEPSeverity, _ message: String, layer: EngLayer, room: UUID?, level: Int,
                      at: MEPNode?, norm: EngNorm?, detail: String = "", target: String? = nil, value: Double? = nil) -> EngIssue {
        let place = at.map { String(format: "%.2f:%.2f:%.2f", $0.x, $0.y, $0.z) } ?? (target ?? detail)
        var made = EngIssue(id: code + "|" + place + "|" + (target ?? ""), severity: severity, code: code, message: message, layer: layer,
                            roomID: room, level: level, at: at, norm: norm, value: value, target: target)
        made.detail = detail
        return made
    }

    /// Одно и то же замечание в одном месте — один раз; сначала ошибки.
    static func dedupe(_ issues: [EngIssue]) -> [EngIssue] {
        var out: [EngIssue] = []
        var seen = Set<String>()
        for issue in issues {
            let near = out.contains { other in
                other.code == issue.code && other.level == issue.level && other.target == issue.target
                    && (other.at.map { a in issue.at.map { a.distance(to: $0) < 0.05 } ?? false } ?? (issue.at == nil))
            }
            guard !near, !seen.contains(issue.id) else { continue }
            seen.insert(issue.id)
            out.append(issue)
        }
        return out.sorted { $0.severity == $1.severity ? $0.level < $1.level : $0.severity < $1.severity }
    }

    // MARK: Ванная: зоны 0–2

    /// Зона ванной для точки на высоте `height`: 0 — в ванне или поддоне, 1 — над ними до 2,25 м, 2 — ещё 0,6 м вокруг;
    /// nil — вне зон. Стена над ванной (ближе 10 см к ней по плану) — зона 1.
    static func bathZone(_ p: PlanPoint, height: Double, fixtures: [DesignFurniture]) -> Int? {
        var best: Int?
        for item in fixtures where item.model == "bathtub" || item.model == "shower" {
            let rect = item.footprint
            let gap = rect.distance(to: p)
            let rim = item.model == "bathtub" ? max(0.45, min(item.estimatedHeight, 0.7)) : 0.1
            if rect.contains(p) && height <= rim { return 0 }
            guard height <= zoneHeight + 1e-9 else { continue }
            if gap <= 0.1 + 1e-9 {
                best = min(best ?? 1, 1)
            } else if gap <= zone2Width + 1e-9 {
                best = min(best ?? 2, 2)
            }
        }
        return best
    }

    static func zones(devices: [EngDevice], rooms: [EngRoom]) -> [EngIssue] {
        var issues: [EngIssue] = []
        for room in rooms where room.wet {
            let fixtures = room.furniture.filter { $0.model == "bathtub" || $0.model == "shower" }
            for device in devices where device.level == room.level && (device.roomID == room.id || room.contains(device.position)) {
                let zone = fixtures.isEmpty ? nil : bathZone(device.position, height: device.height, fixtures: fixtures)
                let at = device.node
                if device.kind.isSocket, let zone {
                    issues.append(issue("bathZone", .error, zone <= 1 ? "Розетка в зоне 1 ванной — над ванной или в душе." : "Розетка в зоне 2 ванной — ближе 0,6 м к ванне или душу.",
                                        layer: .power, room: room.id, level: room.level, at: at, norm: EngNorms.bathZones, detail: room.name, target: device.id,
                                        value: Double(zone)))
                } else if device.kind.isSwitch, let zone {
                    issues.append(issue("bathZone", .error, "Выключатель в зонах 0–2 ванной — вынесите за зоны или за дверь.",
                                        layer: device.layer, room: room.id, level: room.level, at: at, norm: EngNorms.bathZones, detail: room.name,
                                        target: device.id, value: Double(zone)))
                } else if device.kind.isLight || device.kind == .fan, let zone {
                    issues.append(issue("bathIP", .warning, "Светильник или вентилятор в зонах 1–2 ванной — степень защиты не ниже IPX4.",
                                        layer: .lighting, room: room.id, level: room.level, at: at, norm: EngNorms.bathIP, detail: room.name, target: device.id,
                                        value: Double(zone)))
                }
                if device.kind.isSocket && device.kind != .wetSocket && device.roomID == room.id {
                    issues.append(issue("wetSocketIP", .warning, "Розетка в санузле — IP44 с крышкой.", layer: .power, room: room.id, level: room.level,
                                        at: at, norm: EngNorms.bathIP, detail: room.name, target: device.id))
                }
            }
        }
        return issues
    }

    // MARK: Щит

    /// Группа питает санузел или технику с водой — нужен дифавтомат или УЗО 30 мА.
    static func needsRCD(_ circuit: EngCircuit, devices: [EngDevice], rooms: [EngRoom]) -> Bool {
        if circuit.duty.wet || circuit.duty == .bathroom { return true }
        let wet = Set(rooms.filter(\.wet).map(\.id))
        return devices.contains { device in device.circuit == circuit.number && (device.roomID.map { id in wet.contains(id) } ?? false) }
    }

    static func panel(_ panel: EngPanel, devices: [EngDevice], rooms: [EngRoom], rules: EngRules = EngRules(.ru)) -> [EngIssue] {
        var issues: [EngIssue] = []
        let level = panel.level
        let at = MEPNode(panel.position, z: EngElectric.panelHeight)
        for circuit in panel.circuits {
            let tag = "\(circuit.number). " + circuit.title
            let target = "circuit-\(circuit.number)"
            switch rules.standard {
            case .us:
                // NEC 210.8: GFCI — ванные, кухня, прачечная, посудомоечная машина, тёплый пол; 210.12: AFCI — жилые комнаты.
                let wetIDs = Set(rooms.filter(\.wet).map(\.id))
                let wetSockets = devices.contains { device in
                    device.circuit == circuit.number && device.kind.isSocket && (device.roomID.map { wetIDs.contains($0) } ?? false)
                }
                // Розетки 120 В в мокрых комнатах — GFCI; линии 240 В (водонагреватель, кондиционер) — по своим правилам.
                if circuit.poles == 1 && (rules.needsGFCI(circuit.duty) || wetSockets) && !circuit.gfci {
                    issues.append(issue("noGFCI", .error, "Нет GFCI на группе ванной, кухни или прачечной.", layer: circuit.layer, room: nil, level: level,
                                        at: at, norm: EngNorms.socketRCD, detail: tag, target: target))
                }
                if rules.afci(circuit.duty) && !circuit.afci {
                    issues.append(issue("noAFCI", .error, "Нет AFCI на группе жилых комнат.", layer: circuit.layer, room: nil, level: level,
                                        at: at, norm: EngNorms.afci, detail: tag, target: target))
                }
            case .es:
                // ITC‑BT‑25: каждая цепь — за дифференциальным выключателем 30 мА.
                if !circuit.hasRCD {
                    issues.append(issue("noRCD", .error, "Цепь без дифференциального выключателя 30 мА.", layer: circuit.layer, room: nil, level: level,
                                        at: at, norm: EngNorms.socketRCD, detail: tag, target: target))
                }
            case .ru, .iec, .cn:
                if needsRCD(circuit, devices: devices, rooms: rooms) && !circuit.hasRCD {
                    issues.append(issue("noRCD", .error, "Нет УЗО 30 мА на группе санузла или техники с водой.", layer: circuit.layer, room: nil, level: level,
                                        at: at, norm: EngNorms.bathRCD, detail: tag, target: target))
                } else if rules.needsLeakage(circuit.duty) && circuit.duty != .lighting && !circuit.hasRCD {
                    issues.append(issue("socketNoRCD", .error, "Розеточная группа без УЗО 30 мА.", layer: .power, room: nil, level: level, at: at,
                                        norm: EngNorms.socketRCD, detail: tag, target: target))
                }
            }
            let limit = rules.ampacity(circuit.section)
            if circuit.breaker > limit {
                let section = String(format: "%.1f", circuit.section).replacingOccurrences(of: ".", with: ",")
                issues.append(issue("breakerCable", .error, "Автомат больше допустимого тока кабеля — кабель не защищён.", layer: circuit.layer, room: nil,
                                    level: level, at: at, norm: EngNorms.breakerCable,
                                    detail: tag + " · " + circuit.breakerTitle + " · " + section + " мм² (≈ \(limit) А)", target: "circuit-\(circuit.number)"))
            }
            if circuit.current > Double(circuit.breaker) + 1e-6 {
                issues.append(issue("groupOverload", .warning, "Нагрузка группы больше номинала автомата — разделите группу.", layer: circuit.layer, room: nil,
                                    level: level, at: at, norm: EngNorms.cableSizes, detail: tag, target: "circuit-\(circuit.number)", value: circuit.current))
            }
            let sockets = devices.filter { $0.circuit == circuit.number && $0.kind.isSocket }.count
            let spanishWet = rules.standard == .es && circuit.duty == .bathroom
            let socketLimit = spanishWet ? rules.wetSocketsPerGroup : rules.socketsPerGroup
            if (circuit.duty == .sockets || circuit.duty == .kitchen || spanishWet) && sockets > socketLimit {
                issues.append(issue("groupSize", .note, "Больше розеток на одной группе, чем советуют нормы, — лучше разделить.", layer: .power, room: nil,
                                    level: level, at: at, norm: EngNorms.groupSize, detail: tag, target: target, value: Double(sockets)))
            }
            // Мощная техника — на своей линии.
            if !circuit.duty.dedicated {
                let heavy = devices.filter { d in
                    d.circuit == circuit.number && (d.kind == .powerSocket || d.kind == .acSocket
                        || ["духовой шкаф", "посудомоечная машина", "стиральная машина", "водонагреватель"].contains(d.purpose))
                }
                for device in heavy {
                    issues.append(issue("dedicated", .warning, "Мощная техника не на своей линии.", layer: .power, room: device.roomID, level: device.level,
                                        at: device.node, norm: EngNorms.dedicatedLines, detail: tag, target: device.id))
                }
            }
        }
        for rcd in panel.rcds where rcd.circuits.count > rules.groupsPerRCD {
            issues.append(issue("rcdLoad", .note, rules.standard == .es ? "Больше пяти цепей на одном дифференциальном выключателе." : "Больше трёх групп на одном УЗО — лучше добавить УЗО.",
                                layer: .power, room: nil, level: level, at: at, norm: EngNorms.groupSize, detail: "УЗО \(rcd.number)", target: "rcd-\(rcd.number)"))
        }
        // США, NEC 210.11(C)(1): розетки столешницы кухни — не меньше двух групп 20 А.
        if rules.standard == .us {
            for room in rooms where room.isKitchen {
                let kitchen = Set(devices.filter { $0.roomID == room.id && $0.kind.isSocket }.compactMap(\.circuit))
                let groups = panel.circuits.filter { kitchen.contains($0.number) && $0.duty == .kitchen }.count
                if groups == 1 {
                    issues.append(issue("kitchenCircuits", .warning, "На кухне меньше двух групп 20 А для розеток столешницы.", layer: .power, room: room.id,
                                        level: room.level, at: MEPNode(room.label, z: 1.1), norm: EngNorms.cableSizes, detail: room.name, target: room.id.uuidString))
                }
            }
        }
        if Double(panel.reserve) < Double(panel.enclosure) * 0.2 - 1e-9 {
            issues.append(issue("panelReserve", .note, "В щите меньше 20 % свободного места.", layer: .power, room: nil, level: level, at: at,
                                norm: EngNorms.panelPlace, target: "panel"))
        }
        return issues
    }

    // MARK: Трассы кабеля

    /// Силовой кабель, свет и слаботочка: без диагоналей, горизонтали — в зоне под потолком и у стены,
    /// спуски — не ближе 100 мм к углам и проёмам и не через проём.
    static func wiring(runs: [EngRun], rooms: [EngRoom]) -> [EngIssue] {
        var issues: [EngIssue] = []
        let byLevel = Dictionary(grouping: rooms, by: \.level)
        for run in runs where (run.layer.isElectric || run.layer == .lowVoltage) && !run.inFloor {
            let storey = byLevel[run.level] ?? []
            let ceiling = storey.map(\.ceiling).min() ?? 2.7
            var codes = Set<String>()
            func add(_ made: EngIssue) {
                guard !codes.contains(made.code) else { return }
                codes.insert(made.code)
                issues.append(made)
            }
            for (a, b) in zip(run.nodes, run.nodes.dropFirst()) {
                let horizontal = abs(a.z - b.z) < 1e-6
                let vertical = a.plan.distance(to: b.plan) < 1e-6
                if !horizontal && !vertical {
                    add(issue("diagonal", .warning, "Трасса по диагонали — только вертикально и горизонтально.", layer: run.layer, room: run.roomID,
                              level: run.level, at: a, norm: EngNorms.wiringZones, target: run.id))
                    continue
                }
                if horizontal {
                    let onCeiling = storey.contains { room in a.z >= room.ceiling - 1e-6 && room.contains((a.plan + b.plan) * 0.5) }
                    if onCeiling { continue }
                    let middle = (a.plan + b.plan) * 0.5
                    let wallGap = storey.map { MEPGeometry.project(middle, on: $0.outline).point.distance(to: middle) }.min() ?? 0
                    if wallGap > 0.15 {
                        add(issue("offWall", .warning, "Трасса по стене отходит от стены.", layer: run.layer, room: run.roomID, level: run.level, at: a,
                                  norm: EngNorms.wiringZones, target: run.id))
                    }
                    if run.layer.isElectric && a.z < ceiling - EngElectric.zone - 1e-6 && a.z > MEPNorms.cableZone + 1e-6 {
                        add(issue("notInZone", .warning, "Горизонтальная трасса вне зоны 150 мм под потолком.", layer: run.layer, room: run.roomID,
                                  level: run.level, at: a, norm: EngNorms.wiringZones, target: run.id))
                    }
                    for room in storey {
                        for door in room.plan.doors where a.z < door.height + (door.elevation ?? 0) + 0.05 {
                            if MEPGeometry.crosses(a.plan, b.plan, door.start, door.end) || MEPChecks.alongDoor(a.plan, b.plan, door) {
                                add(issue("doorCrossing", .error, "Трасса проходит через дверной проём.", layer: run.layer, room: room.id, level: run.level,
                                          at: a, norm: EngNorms.wiringZones, target: run.id))
                            }
                        }
                    }
                } else if abs(a.z - b.z) > 0.05 {
                    // Спуск: ближайшая стена, углы и проёмы на ней.
                    let p = a.plan
                    let low = min(a.z, b.z), high = max(a.z, b.z)
                    guard let room = storey.min(by: { MEPGeometry.project(p, on: $0.outline).point.distance(to: p) < MEPGeometry.project(p, on: $1.outline).point.distance(to: p) }),
                          MEPGeometry.project(p, on: room.outline).point.distance(to: p) < 0.2 else { continue }
                    let outline = room.outline
                    let hit = MEPGeometry.project(p, on: outline)
                    let s = outline[hit.side], e = outline[(hit.side + 1) % outline.count]
                    if min(p.distance(to: s), p.distance(to: e)) < cornerGap - 1e-6 {
                        add(issue("cornerClearance", .warning, "Кабель ближе 100 мм к углу.", layer: run.layer, room: room.id, level: run.level,
                                  at: MEPNode(p, z: high), norm: EngNorms.wiringZones, target: run.id))
                    }
                    for opening in room.plan.doors + room.plan.windows {
                        // Проём на той же линии стены (по перпендикуляру к ней — ближе 5 см).
                        let d = opening.end - opening.start
                        let span = max(d.length, 1e-9)
                        guard abs(d.x * (p.y - opening.start.y) - d.y * (p.x - opening.start.x)) / span < 0.05 else { continue }
                        let bottom = opening.elevation ?? (opening.kind == .window ? 0.85 : 0)
                        let top = bottom + opening.height
                        let t = (p - opening.start).dot(d) / max(d.dot(d), 1e-9)
                        if t > 0.02 && t < 0.98 {
                            if low < top && high > bottom {
                                add(issue("openingCrossing", .error, "Спуск кабеля проходит через проём.", layer: run.layer, room: room.id, level: run.level,
                                          at: MEPNode(p, z: high), norm: EngNorms.wiringZones, target: run.id))
                            }
                        } else if min(p.distance(to: opening.start), p.distance(to: opening.end)) < cornerGap - 1e-6 && low < top {
                            add(issue("cornerClearance", .warning, "Кабель ближе 100 мм к проёму.", layer: run.layer, room: room.id, level: run.level,
                                      at: MEPNode(p, z: high), norm: EngNorms.wiringZones, target: run.id))
                        }
                    }
                }
            }
        }
        // Слаботочка рядом с силовым кабелем.
        let power = runs.filter { $0.layer.isElectric }
        for run in runs where run.layer == .lowVoltage {
            search: for (a, b) in zip(run.nodes, run.nodes.dropFirst()) {
                for other in power where other.level == run.level {
                    for (p, q) in zip(other.nodes, other.nodes.dropFirst()) where MEPGeometry.parallel(a, b, p, q) {
                        let near = MEPGeometry.distance(a, b, to: p, q)
                        if near.distance < 0.05 - 1e-6 {
                            issues.append(issue("lowNearPower", .warning, "Слаботочный кабель ближе 50 мм к силовому.", layer: .lowVoltage, room: run.roomID,
                                                level: run.level, at: near.at, norm: EngNorms.lowVoltage, target: run.id))
                            break search
                        }
                    }
                }
            }
        }
        return issues
    }

    // MARK: Кабель и трубы

    /// Кабель у труб воды, канализации, отопления и газа (ПУЭ‑7, пп. 2.1.56–2.1.57): по одному замечанию каждого вида
    /// на трассу — в самом близком месте.
    static func clearances(runs: [EngRun], rooms: [EngRoom]) -> [EngIssue] {
        struct Pipe { let a: MEPNode; let b: MEPNode; let radius: Double; let gas: Bool; let hot: Bool; let level: Int }
        var pipes: [Pipe] = []
        for run in runs where run.layer.isPipe {
            let radius = Double(run.diameter ?? 20) / 2000
            for (a, b) in zip(run.nodes, run.nodes.dropFirst()) {
                pipes.append(Pipe(a: a, b: b, radius: radius, gas: run.layer == .gas, hot: run.layer == .hotWater || run.layer == .heating, level: run.level))
            }
        }
        for room in rooms {
            for pipe in MEPChecks.pipes(room.plan) {
                pipes.append(Pipe(a: MEPNode(pipe.center, z: 0), b: MEPNode(pipe.center, z: room.ceiling), radius: pipe.radius, gas: pipe.gas, hot: pipe.hot,
                                  level: room.level))
            }
        }
        guard !pipes.isEmpty else { return [] }
        var issues: [EngIssue] = []
        for cable in runs where cable.layer.isElectric {
            var closest: [String: (gap: Double, issue: MEPIssue)] = [:]
            for (a, b) in zip(cable.nodes, cable.nodes.dropFirst()) {
                let minX = min(a.x, b.x) - 0.5, maxX = max(a.x, b.x) + 0.5, minY = min(a.y, b.y) - 0.5, maxY = max(a.y, b.y) + 0.5
                for pipe in pipes where pipe.level == cable.level {
                    guard max(pipe.a.x, pipe.b.x) >= minX, min(pipe.a.x, pipe.b.x) <= maxX,
                          max(pipe.a.y, pipe.b.y) >= minY, min(pipe.a.y, pipe.b.y) <= maxY else { continue }
                    let near = MEPGeometry.distance(a, b, to: pipe.a, pipe.b)
                    let gap = near.distance - pipe.radius - MEPNorms.cableRadius
                    guard gap < MEPNorms.crossingProtection else { continue }
                    let parallel = MEPGeometry.parallel(a, b, pipe.a, pipe.b)
                    if let found = MEPChecks.clearance(gap: gap, parallel: parallel, gas: pipe.gas, system: .power, at: near.at),
                       closest[found.code].map({ gap < $0.gap }) ?? true {
                        closest[found.code] = (gap, found)
                    }
                    if pipe.hot, closest["cableHeat"].map({ gap < $0.gap }) ?? true {
                        closest["cableHeat"] = (gap, MEPChecks.heat(.power, at: near.at))
                    }
                }
            }
            if closest["pipeCrossing"] != nil || closest["gasCrossing"] != nil { closest["cableProtection"] = nil }
            for code in closest.keys.sorted() {
                guard let found = closest[code]?.issue else { continue }
                issues.append(issue(found.code, found.severity, found.message, layer: cable.layer, room: cable.roomID, level: cable.level, at: found.at,
                                    norm: EngNorms.forCode(found.code), target: cable.id))
            }
        }
        return issues
    }

    // MARK: Газ

    /// Электроустановочное изделие: розетка, выключатель, бра, щит, терморегулятор, слаботочная розетка.
    static func isFitting(_ kind: EngDevice.Kind) -> Bool {
        kind.isSocket || kind.isSwitch || kind == .wallLight || kind == .panel || kind == .lowPanel || kind == .rj45 || kind == .tvOutlet || kind == .intercom
    }

    static func gas(devices: [EngDevice], runs: [EngRun], rooms: [EngRoom]) -> [EngIssue] {
        var segments: [(a: MEPNode, b: MEPNode, level: Int)] = []
        for run in runs where run.layer == .gas {
            for (a, b) in zip(run.nodes, run.nodes.dropFirst()) { segments.append((a: a, b: b, level: run.level)) }
        }
        for room in rooms {
            for pipe in MEPChecks.pipes(room.plan) where pipe.gas {
                segments.append((a: MEPNode(pipe.center, z: 0), b: MEPNode(pipe.center, z: room.ceiling), level: room.level))
            }
        }
        guard !segments.isEmpty else { return [] }
        var issues: [EngIssue] = []
        for device in devices where isFitting(device.kind) {
            let node = device.node
            let gap = segments.filter { $0.level == device.level }.map { MEPGeometry.distance(node, node, to: $0.a, $0.b).distance }.min() ?? .infinity
            if gap < gasDistance - 1e-6 {
                issues.append(issue("gasDevice", .error, "Розетка или выключатель ближе 0,5 м к газовой трубе.", layer: device.layer, room: device.roomID,
                                    level: device.level, at: node, norm: EngNorms.gasDevices, target: device.id, value: gap))
            }
        }
        return issues
    }

    // MARK: Отопление и вентиляция

    static func heating(devices: [EngDevice], rooms: [EngRoom]) -> [EngIssue] {
        var issues: [EngIssue] = []
        for room in rooms where EngHeating.heated(room) {
            let radiators = devices.filter { $0.kind == .radiator && $0.roomID == room.id }
            let need = EngHeating.demand(room)
            let have = radiators.compactMap(\.value).reduce(0, +)
            if radiators.isEmpty {
                issues.append(issue("noRadiator", .warning, "В комнате с окном нет радиатора.", layer: .heating, room: room.id, level: room.level,
                                    at: MEPNode(room.label, z: 0), norm: EngNorms.radiators, detail: room.name, target: room.id.uuidString))
            } else if have < need * 0.9 {
                issues.append(issue("heatPower", .warning, "Мощности радиаторов не хватает на комнату.", layer: .heating, room: room.id, level: room.level,
                                    at: radiators.first?.node, norm: EngNorms.heatPower, detail: room.name, target: radiators.first?.id, value: need - have))
            }
        }
        return issues
    }

    static func ventilation(devices: [EngDevice], rooms: [EngRoom]) -> [EngIssue] {
        var issues: [EngIssue] = []
        for room in rooms where room.wet || room.isKitchen {
            if !devices.contains(where: { $0.kind == .exhaust && $0.roomID == room.id }) {
                issues.append(issue("noExhaust", .error, "Нет вытяжки в кухне или санузле.", layer: .ventilation, room: room.id, level: room.level,
                                    at: MEPNode(room.label, z: room.ceiling - 0.2), norm: EngNorms.ventRates, detail: room.name, target: room.id.uuidString))
            }
        }
        return issues
    }
}

// MARK: - Спецификация

enum EngSpec {
    /// Запас кабеля 15 %, труб 10 % (рекомендация: подрезка, повороты, заводка в щит и коробки).
    static let cableReserve = 1.15
    static let pipeReserve = 1.1
    /// Хвост кабеля в щите на каждую группу, м.
    static let panelTail = 1.5

    static func lines(_ plan: EngineeringPlan) -> [EngSpecLine] {
        var lines: [EngSpecLine] = []
        func add(_ section: EngSection, _ group: String, _ name: String, _ variant: String, _ unit: String, _ quantity: Double, note: String = "") {
            guard quantity > 0.0001 else { return }
            if let k = lines.firstIndex(where: { $0.section == section && $0.group == group && $0.name == name && $0.variant == variant }) {
                lines[k].quantity += quantity
            } else {
                lines.append(EngSpecLine(section: section, group: group, name: name, variant: variant, unit: unit, quantity: quantity, note: note))
            }
        }
        func count(_ kind: EngDevice.Kind) -> Int { plan.devices.filter { $0.kind == kind }.count }
        func meters(_ value: Double, _ reserve: Double) -> Double { (value * reserve).rounded(.up) }

        // Электрика: кабель по сечениям, гофра на потолке, коробки, изделия, щит.
        let circuitsBySize = Dictionary(grouping: plan.panel?.circuits ?? [], by: \.cable)
        for size in Set(plan.runs.filter { $0.layer.isElectric }.map(\.size)).sorted() {
            let length = plan.runs.filter { $0.layer.isElectric && $0.size == size }.reduce(0) { $0 + $1.length }
            let tails = Double(circuitsBySize[size]?.count ?? 0) * panelTail
            add(.electric, "Кабель", "Кабель", size, "м", meters(length + tails, cableReserve), note: "с запасом 15 %")
        }
        var ceilingRun = 0.0
        for run in plan.runs where run.layer.isElectric {
            for (a, b) in zip(run.nodes, run.nodes.dropFirst()) where abs(a.z - b.z) < 1e-6 {
                if plan.rooms.contains(where: { $0.level == run.level && a.z >= $0.ceiling - 1e-6 && $0.contains((a.plan + b.plan) * 0.5) }) {
                    ceilingRun += a.distance(to: b)
                }
            }
        }
        add(.electric, "Кабель", "Гофра ПВХ для потолка", "Ø16", "м", meters(ceilingRun, pipeReserve), note: "трассы по потолку")
        var boxes = 0
        for device in plan.devices where device.layer.isElectric {
            switch device.kind {
            case .doubleSocket, .tvBlock: boxes += 2
            case .socket, .wetSocket, .powerSocket, .acSocket, .switchOne, .switchTwo, .wallLight, .thermostat: boxes += 1
            default: break
            }
        }
        add(.electric, "Монтаж", "Подрозетник", "", "шт", Double(boxes))
        let junctions = Set(plan.devices.compactMap { d in d.circuit.map { "\($0)|\(d.roomID?.uuidString ?? "")" } }).count
        add(.electric, "Монтаж", "Распаечная коробка", "", "шт", Double(junctions), note: "по группе в комнате")
        for kind in [EngDevice.Kind.socket, .doubleSocket, .wetSocket, .powerSocket, .tvBlock, .acSocket, .switchOne, .switchTwo, .ceilingLight, .pendant, .wallLight,
                     .fan, .thermostat] {
            add(.electric, "Изделия", kind.title, "", "шт", Double(count(kind)))
        }
        let heatedFloor = plan.devices.filter { $0.kind == .floorHeating }.compactMap(\.value).reduce(0, +) / 150
        add(.electric, "Изделия", "Нагревательный мат 150 Вт/м²", "", "м²", (heatedFloor * 10).rounded() / 10)
        if let panel = plan.panel {
            let us = plan.standard == .us
            add(.electric, "Щит", us ? "Щит, мест" : "Щит встраиваемый, модулей", "\(panel.enclosure)", "шт", 1)
            add(.electric, "Щит", "Вводной автомат", panel.mainTitle, "шт", 1)
            if panel.voltageRelay { add(.electric, "Щит", "Реле напряжения", "", "шт", 1, note: "рекомендация") }
            for rcd in panel.rcds {
                add(.electric, "Щит", plan.standard == .es ? "Дифференциальный выключатель 2P" : "УЗО 2P", rcd.title, "шт", 1)
            }
            for circuit in panel.circuits {
                if us {
                    // США: автоматы GFCI и AFCI (или двойного действия), для 240 В — двухполюсные.
                    let name: String
                    switch (circuit.gfci, circuit.afci) {
                    case (true, true): name = "Автомат AFCI/GFCI"
                    case (true, false): name = "Автомат GFCI"
                    case (false, true): name = "Автомат AFCI"
                    case (false, false): name = circuit.poles == 2 ? "Автомат 2P" : "Автомат 1P"
                    }
                    add(.electric, "Щит", name, circuit.breakerTitle, "шт", 1)
                } else if case .differential(let leakage) = circuit.protection {
                    add(.electric, "Щит", "Дифавтомат", "\(circuit.breakerTitle) · \(leakage) мА · A", "шт", 1)
                } else {
                    add(.electric, "Щит", "Автомат 1P", circuit.breakerTitle, "шт", 1)
                }
            }
            add(.electric, "Щит", us ? "Шины нейтрали и заземления, маркировка групп" : "Шины N и PE, DIN‑рейка, маркировка групп", "", "компл.", 1)
        }
        // Слаботочка.
        for size in [EngElectric.utp, EngElectric.coax, EngElectric.signal] {
            let length = plan.runs.filter { $0.layer == .lowVoltage && $0.size == size }.reduce(0) { $0 + $1.length }
            add(.lowVoltage, "Кабель", "Кабель", size, "м", meters(length, cableReserve), note: "с запасом 15 %")
        }
        let low = plan.runs.filter { $0.layer == .lowVoltage }.reduce(0) { $0 + $1.length }
        add(.lowVoltage, "Кабель", "Гофра ПВХ для слаботочки", "Ø20", "м", meters(low, pipeReserve))
        for kind in [EngDevice.Kind.lowPanel, .rj45, .tvOutlet, .intercom, .alarmSensor, .doorContact] {
            add(.lowVoltage, "Изделия", kind.title, "", "шт", Double(count(kind)))
        }
        add(.lowVoltage, "Монтаж", "Подрозетник", "", "шт", Double(count(.rj45) + count(.tvOutlet) + count(.intercom)))

        // Вода и канализация.
        for (layer, name) in [(EngLayer.coldWater, "Труба ПП PN20 (ХВС)"), (EngLayer.hotWater, "Труба ПП PN20 армированная (ГВС)")] {
            let length = plan.runs.filter { $0.layer == layer }.reduce(0) { $0 + $1.length }
            add(.plumbing, "Трубы", name, "Ø20", "м", meters(length, pipeReserve), note: "с запасом 10 %")
        }
        let screed = plan.runs.filter { ($0.layer == .coldWater || $0.layer == .hotWater) && $0.inFloor }.reduce(0) { $0 + $1.length }
        add(.plumbing, "Трубы", "Теплоизоляция трубы в стяжке", "Ø20", "м", meters(screed, pipeReserve))
        for diameter in [50, 110] {
            let pieces = plan.runs.filter { $0.layer == .sewer && $0.diameter == diameter }
            let length = pieces.reduce(0) { $0 + $1.length }
            add(.plumbing, "Трубы", "Труба канализационная ПП", "Ø\(diameter)", "м", meters(length, pipeReserve), note: "с запасом 10 %")
            add(.plumbing, "Фитинги", "Отвод канализационный", "Ø\(diameter)", "шт", Double(pieces.reduce(0) { $0 + turns($1) }))
        }
        let waterTurns = plan.runs.filter { $0.layer == .coldWater || $0.layer == .hotWater }.reduce(0) { $0 + turns($1) }
        add(.plumbing, "Фитинги", "Угольник 90°", "Ø20", "шт", Double(waterTurns))
        add(.plumbing, "Фитинги", "Водорозетка", "Ø20×½″", "шт", Double(count(.coldOutlet) + count(.hotOutlet)))
        add(.plumbing, "Фитинги", "Тройник канализационный", "", "шт", Double(count(.drainOutlet)))
        let cold = count(.coldOutlet), hot = count(.hotOutlet)
        if cold > 0 {
            add(.plumbing, "Узел ввода", "Коллектор ХВС, выходов", "\(cold)", "шт", 1)
            add(.plumbing, "Узел ввода", "Кран шаровой", "½″", "шт", Double(cold + hot))
            add(.plumbing, "Узел ввода", "Фильтр, редуктор давления, счётчик", "", "компл.", hot > 0 && plan.kind != .house ? 2 : 1)
        }
        if hot > 0 { add(.plumbing, "Узел ввода", "Коллектор ГВС, выходов", "\(hot)", "шт", 1) }

        // Отопление.
        let radiators = plan.devices.filter { $0.kind == .radiator }
        let sectionCount = radiators.filter { $0.height > 0 }.compactMap(\.value).map { EngHeating.sections($0) }.reduce(0, +)
        add(.hvac, "Отопление", "Радиатор биметаллический 500 мм", "", "секц.", Double(sectionCount), note: "≈ 180 Вт на секцию")
        add(.hvac, "Отопление", "Внутрипольный конвектор", "", "шт", Double(radiators.filter { $0.height <= 0 }.count))
        add(.hvac, "Отопление", "Кран радиаторный (вход и выход)", "", "шт", Double(radiators.count * 2))
        add(.hvac, "Отопление", "Кран Маевского", "", "шт", Double(radiators.count))
        add(.hvac, "Отопление", "Кронштейн радиатора", "", "шт", Double(radiators.filter { $0.height > 0 }.count * 3))
        for size in Set(plan.runs.filter { $0.layer == .heating }.map(\.size)).sorted() {
            let length = plan.runs.filter { $0.layer == .heating && $0.size == size }.reduce(0) { $0 + $1.materialLength }
            add(.hvac, "Отопление", "Труба отопления", size, "м", meters(length, pipeReserve), note: "подача и обратка")
        }
        add(.hvac, "Отопление", "Коллектор отопления", "", "шт", Double(count(.heatingCollector)))
        add(.hvac, "Отопление", "Котёл отопления", "", "шт", Double(count(.boiler)))
        add(.hvac, "Отопление", "Полотенцесушитель", "", "шт", Double(count(.towelRail)))
        // Вентиляция.
        add(.hvac, "Вентиляция", "Решётка вытяжная", "", "шт", Double(count(.exhaust)))
        add(.hvac, "Вентиляция", "Вентилятор с обратным клапаном", "Ø100", "шт", Double(count(.fan)))
        let duct = plan.runs.filter { $0.layer == .ventilation }.reduce(0) { $0 + $1.length }
        add(.hvac, "Вентиляция", "Воздуховод", "Ø125", "м", meters(duct, pipeReserve))
        add(.hvac, "Вентиляция", "Приточный клапан", "", "шт", Double(count(.supplyValve)))
        // Газ — только газовая служба.
        if plan.hasGas { add(.gas, "Газ", "Подключение плиты, кран, сильфонный шланг — газовая служба", "", "компл.", Double(max(1, count(.gasStove)))) }
        return lines
    }

    /// Повороты трубы: смена направления больше 10° между соседними участками.
    static func turns(_ run: EngRun) -> Int {
        var count = 0
        let nodes = run.nodes
        guard nodes.count >= 3 else { return 0 }
        for k in 1..<(nodes.count - 1) {
            let u = (nodes[k].x - nodes[k - 1].x, nodes[k].y - nodes[k - 1].y, nodes[k].z - nodes[k - 1].z)
            let v = (nodes[k + 1].x - nodes[k].x, nodes[k + 1].y - nodes[k].y, nodes[k + 1].z - nodes[k].z)
            let lu = (u.0 * u.0 + u.1 * u.1 + u.2 * u.2).squareRoot(), lv = (v.0 * v.0 + v.1 * v.1 + v.2 * v.2).squareRoot()
            guard lu > 1e-6, lv > 1e-6 else { continue }
            let cosine = (u.0 * v.0 + u.1 * v.1 + u.2 * v.2) / (lu * lv)
            if cosine < 0.985 { count += 1 }
        }
        return count
    }
}

// MARK: - Проверки по нормам других стран

extension EngChecks {
    /// США: ванная по NEC — розетки не ближе 0,9 м к ванне или душу до высоты 2,5 м над бортом (406.9(C)), выключатели —
    /// не внутри ванны и душа (404.4(C)), светильники над ними — для влажных помещений (410.10(D)).
    static func usZones(devices: [EngDevice], rooms: [EngRoom]) -> [EngIssue] {
        var issues: [EngIssue] = []
        for room in rooms where room.wet {
            let fixtures = room.furniture.filter { $0.model == "bathtub" || $0.model == "shower" }
            guard !fixtures.isEmpty else { continue }
            for device in devices where device.level == room.level && (device.roomID == room.id || room.contains(device.position)) {
                var reach = Double.greatestFiniteMagnitude
                var top = 0.0
                for item in fixtures {
                    let rim = item.model == "bathtub" ? max(0.45, min(item.estimatedHeight, 0.7)) : 0.1
                    let gap = item.footprint.contains(device.position) ? 0 : item.footprint.distance(to: device.position)
                    if gap < reach { reach = gap; top = rim + EngRules.usBathHeight }
                }
                guard device.height <= top + 1e-9 else { continue }
                let at = device.node
                if device.kind.isSocket && reach <= EngRules.usBathReach + 1e-9 {
                    issues.append(issue("bathZone", .error, "Розетка ближе 0,9 м к ванне или душу.", layer: .power, room: room.id, level: room.level,
                                        at: at, norm: EngNorms.bathZones, detail: room.name, target: device.id, value: reach))
                } else if device.kind.isSwitch && reach <= 0.05 {
                    issues.append(issue("bathZone", .error, "Выключатель внутри ванны или душа.", layer: device.layer, room: room.id, level: room.level,
                                        at: at, norm: EngNorms.bathZones, detail: room.name, target: device.id, value: reach))
                } else if (device.kind.isLight || device.kind == .fan) && reach <= 0.05 {
                    issues.append(issue("bathIP", .warning, "Светильник или вентилятор над ванной или душем — для влажных помещений.", layer: .lighting,
                                        room: room.id, level: room.level, at: at, norm: EngNorms.bathIP, detail: room.name, target: device.id))
                }
            }
        }
        return issues
    }

    /// Розетки по нормам страны: США — шаг вдоль стен (NEC 210.52(A)) и над столешницей (210.52(C)); Испания и Китай —
    /// не меньше рекомендуемого числа в комнате.
    static func receptacles(devices: [EngDevice], rooms: [EngRoom], rules: EngRules) -> [EngIssue] {
        var issues: [EngIssue] = []
        if let spacing = rules.wallSpacing {
            for room in rooms where room.living {
                let existing = devices.filter { $0.roomID == room.id && EngElectric.isReceptacle($0.kind) }.map(\.position)
                for point in EngElectric.receptacleGaps(room: room, receptacles: existing, spacing: spacing) {
                    issues.append(issue("wallSpacing", .warning, "Розеток вдоль стены мало: от любой точки стены до розетки — не больше 1,8 м.",
                                        layer: .power, room: room.id, level: room.level, at: MEPNode(point, z: ElectricPlanner.socketHeight),
                                        norm: EngNorms.wallReceptacles, detail: room.name, target: room.id.uuidString))
                }
            }
        }
        if let reach = rules.counterSpacing {
            for room in rooms where room.isKitchen {
                guard let unit = room.furniture.filter({ $0.model == "kitchen" }).max(by: { $0.width < $1.width }), unit.width >= 0.3 else { continue }
                // Каждая розетка над столешницей закрывает по 0,6 м в обе стороны.
                let need = Int((unit.width / (reach * 2)).rounded(.up))
                let near = devices.filter { device in
                    device.roomID == room.id && device.kind.isSocket && device.height >= 0.85 && unit.footprint.distance(to: device.position) <= 0.7
                }.count
                if near < need {
                    issues.append(issue("counterSpacing", .warning, "Над столешницей мало розеток: до любой точки — не больше 0,6 м.", layer: .power,
                                        room: room.id, level: room.level, at: MEPNode(unit.footprint.center, z: 1.1), norm: EngNorms.counterReceptacles,
                                        detail: room.name, target: room.id.uuidString, value: Double(need - near)))
                }
            }
        }
        if rules.standard == .es || rules.standard == .cn {
            for room in rooms {
                let need: Int
                switch (rules.standard, room.kind) {
                case (.es, .living), (.es, .bedroom), (.es, .kids), (.es, .office): need = max(3, Int((room.plan.area / 6).rounded(.up)))
                case (.es, .bathroom): need = 1
                case (.cn, .living): need = 3
                case (.cn, .bedroom), (.cn, .kids), (.cn, .office), (.cn, .kitchen): need = 2
                case (.cn, .bathroom): need = 1
                default: need = 0
                }
                let have = devices.filter { $0.roomID == room.id && $0.kind.isSocket }.count
                guard need > 0, have < need else { continue }
                issues.append(issue("socketCount", .note, "Розеток меньше, чем советуют нормы для этой комнаты.", layer: .power, room: room.id,
                                    level: room.level, at: MEPNode(room.label, z: ElectricPlanner.socketHeight),
                                    norm: rules.standard == .es ? EngNorms.spanishSockets : EngNorms.chineseSockets, detail: room.name,
                                    target: room.id.uuidString, value: Double(need - have)))
            }
        }
        return issues
    }
}
