import Foundation

// MARK: - Инженерные сети на листах: один источник — модель «Инженерных сетей» (`Engineering.plan`)
// Тот же расчёт, что на экране «Инженерные сети» и в его выгрузке: комнаты объекта, правки (перенесённые точки, место
// щита) и настройки схемы. Нормы — выбранные на экране, «авто» — по стандарту листов (СПДС → РФ, ISO → ЕС или
// Испания, США → NEC, GB → Китай). Из модели — точки, трассы, группы щита, УЗО, ввод, спецификация, нормы и
// допущения; условные обозначения и оформление — по стандарту листов. Модель считает в координатах объекта, чертёж —
// в координатах этажа: каждая комната переносится своим сдвигом и поворотом (контур в модели → контур на чертеже).
// Только Foundation — проверяется тестами на Linux (Tests/Drawings).

/// Что считать: комнаты, правки и настройки — как у экрана «Инженерные сети».
struct DrawingEngineeringInput {
    /// Комнаты объекта (каждая в своих координатах), как их получает экран «Инженерные сети».
    var plans: [FloorPlan]
    /// Квартира, дом или помещение; nil — как квартира.
    var kind: ProjectKind?
    var options = EngineeringOptions()
    var edits = EngineeringEdits()
}

extension EngStandard {
    /// Нормы сетей под стандарт листов: СПДС — РФ, США — NEC, GB — Китай, ISO — Испания (листы на испанском) или IEC.
    static func forDrawing(_ std: DrawingStandard) -> EngStandard {
        switch std.kind {
        case .spds: return .ru
        case .us: return .us
        case .gb: return .cn
        case .iso: return std.language == .es ? .es : .iec
        }
    }
}

extension DrawingProject {
    /// Нормы, по которым считать сети для листов этого стандарта: выбранные на экране «Инженерные сети» или по стандарту.
    func engineeringStandard(for std: DrawingStandard) -> EngStandard {
        engineeringInput?.options.standard ?? EngStandard.forDrawing(std)
    }

    /// Проект с инженерными сетями, посчитанными моделью под стандарт листов (если их не задали явно).
    func withEngineering(_ std: DrawingStandard) -> DrawingProject {
        guard engineering == nil, let input = engineeringInput, !input.plans.isEmpty else { return self }
        var copy = self
        let plan = Engineering.plan(EngineeringInput(plans: input.plans, kind: input.kind, options: input.options, edits: input.edits,
                                                     standard: engineeringStandard(for: std)))
        copy.engineering = plan.isEmpty ? nil : DrawingPlanEngineering(plan: plan, project: self)
        return copy
    }
}

// MARK: - Перенос из координат объекта на этаж чертежа

/// Поворот и сдвиг: p' = R·p + d.
struct DrawingMove {
    var c = 1.0, s = 0.0, dx = 0.0, dy = 0.0

    func apply(_ p: PlanPoint) -> PlanPoint { PlanPoint(x: p.x * c - p.y * s + dx, y: p.x * s + p.y * c + dy) }
    func turn(_ v: PlanPoint) -> PlanPoint { PlanPoint(x: v.x * c - v.y * s, y: v.x * s + v.y * c) }

    /// Как совместить точки `from` с точками `to` (одна комната: те же вершины в том же порядке). nil — не совпали.
    static func matching(_ from: [PlanPoint], _ to: [PlanPoint], tolerance: Double = 0.02) -> DrawingMove? {
        guard from.count == to.count, let a = from.first, let a2 = to.first else { return nil }
        // Вторая опорная — самая далёкая от первой: поворот точнее.
        guard let k = from.indices.max(by: { from[$0].distance(to: a) < from[$1].distance(to: a) }) else { return nil }
        var move = DrawingMove()
        if from[k].distance(to: a) > 0.05 {
            let u = from[k] - a, v = to[k] - a2
            let angle = atan2(v.y, v.x) - atan2(u.y, u.x)
            move.c = cos(angle)
            move.s = sin(angle)
        }
        let r = move.turn(a)
        move.dx = a2.x - r.x
        move.dy = a2.y - r.y
        for (p, q) in zip(from, to) where move.apply(p).distance(to: q) > tolerance { return nil }
        return move
    }

    /// Комната модели → та же комната на чертеже: по стенам и проёмам, по контуру пола, иначе — сдвиг по рамке.
    static func room(_ model: FloorPlan, _ drawing: FloorPlan) -> DrawingMove {
        if let m = matching(model.segments.flatMap { [$0.start, $0.end] }, drawing.segments.flatMap { [$0.start, $0.end] }) { return m }
        if let m = matching(model.outline, drawing.outline) { return m }
        let a = model.bounds, b = drawing.bounds
        return DrawingMove(dx: (b.minX + b.maxX - a.minX - a.maxX) / 2, dy: (b.minY + b.maxY - a.minY - a.maxY) / 2)
    }
}

// MARK: - Обёртка модели

/// Инженерные сети модели для листов: точки, трассы и группы в координатах этажей чертежа, только помещения чертежа.
struct DrawingPlanEngineering: DrawingEngineeringSource {
    let plan: EngineeringPlan
    private var byLevel: [Int: (points: [DrawingMEPPoint], runs: [DrawingMEPRun])] = [:]
    private var groups: [DrawingCircuit] = []
    private var groupRCDs: [DrawingRCD] = []

    init(plan: EngineeringPlan, project: DrawingProject) {
        self.plan = plan
        // Комнаты чертежа: перенос из модели, этаж чертежа, рамки (для обрезки трасс из комнат вне чертежа).
        var moves: [UUID: DrawingMove] = [:]
        var levelOf: [Int: Int] = [:]
        var frames: [Int: [(minX: Double, minY: Double, maxX: Double, maxY: Double)]] = [:]
        var partial = Set<Int>()
        for level in project.levels {
            for room in level.rooms {
                guard let model = plan.room(room.id) else { continue }
                moves[room.id] = DrawingMove.room(model.plan, room.plan)
                levelOf[model.level] = level.index
                let b = room.plan.bounds
                frames[level.index, default: []].append((b.minX - 0.35, b.minY - 0.35, b.maxX + 0.35, b.maxY + 0.35))
            }
        }
        for (modelLevel, index) in levelOf where plan.rooms(level: modelLevel).contains(where: { moves[$0.id] == nil }) { partial.insert(index) }
        func inside(_ p: PlanPoint, _ index: Int) -> Bool {
            (frames[index] ?? []).contains { p.x >= $0.minX && p.x <= $0.maxX && p.y >= $0.minY && p.y <= $0.maxY }
        }
        var shownCircuits = Set<Int>()
        for (modelLevel, index) in levelOf {
            let fallback = plan.rooms(level: modelLevel).compactMap { moves[$0.id] }.first ?? DrawingMove()
            var points: [DrawingMEPPoint] = []
            for p in plan.sheetPoints(level: modelLevel) {
                guard let kind = Self.kind(p.detail) else { continue }
                let move: DrawingMove
                if let id = p.roomID { guard let m = moves[id] else { continue }; move = m } else { move = fallback }
                let at = move.apply(p.at)
                if p.roomID == nil && !inside(at, index) { continue }
                let device = plan.device(p.id)
                var point = DrawingMEPPoint(kind: kind, level: index, at: at, facing: p.facing.map(move.turn), height: p.height, label: p.label,
                                            circuit: p.circuit, system: p.system.flatMap { DrawingSystem(rawValue: $0.rawValue) }, room: p.roomID)
                point.detail = device?.detail ?? ""
                point.value = device?.value
                point.assumed = p.assumed
                if let c = p.circuit { shownCircuits.insert(c) }
                points.append(point)
            }
            // Электрический тёплый пол: в модели — площадь (в точках листа его нет); на плане — знак мата с мощностью.
            for d in plan.devices(level: modelLevel) where d.kind == .floorHeating {
                guard let id = d.roomID, let move = moves[id] else { continue }
                var mat = DrawingMEPPoint(kind: .heatingMat, level: index, at: move.apply(d.position), facing: nil, height: 0, label: d.detail,
                                          circuit: d.circuit, system: .power, room: id)
                mat.detail = d.detail
                mat.value = d.value
                if let c = d.circuit { shownCircuits.insert(c) }
                points.append(mat)
            }
            var runs: [DrawingMEPRun] = []
            for r in plan.sheetRuns(level: modelLevel) {
                guard var system = DrawingSystem(rawValue: r.system.rawValue), let id = plan.run(r.id)?.roomID, let move = moves[id] else { continue }
                // Отопление от стояков — подача и обратка отдельными трубами («…-s», «…-r»).
                if system == .heating && r.id.hasSuffix("-r") { system = .heatingReturn }
                var path = r.path.map { (move.apply($0.0), $0.1) }
                if partial.contains(index) { path = Self.clip(path) { inside($0, index) } }
                guard path.count >= 2 else { continue }
                var run = DrawingMEPRun(system: system, level: index, path: path, size: r.size, circuit: r.circuit, slope: r.slope, target: r.target, room: id)
                run.paired = r.paired
                run.inFloor = r.inFloor
                (run.fixtureAt, run.riserAt) = Self.ends(r.id, system: system)
                if let c = r.circuit { shownCircuits.insert(c) }
                runs.append(run)
            }
            byLevel[index] = (points, runs)
        }
        // Группы щита: на чертеже части объекта — только те, что питают его помещения.
        let everything = partial.isEmpty && levelOf.count == plan.levels.count
        groups = plan.sheetCircuits().filter { everything || shownCircuits.contains($0.number) }.map { c in
            var g = DrawingCircuit(number: c.number, title: c.title, breaker: c.breaker, rcd: c.rcd, cable: c.cable, power: c.power, length: c.length)
            g.label = c.label
            g.place = c.place
            g.floor = c.floor
            g.part = c.part
            g.phase = c.phase
            g.poles = c.poles
            g.voltage = c.voltage
            g.powerFactor = plan.circuit(c.number)?.powerFactor ?? 0.95
            g.rcdNumber = c.rcdNumber
            g.leakage = c.leakage
            g.afci = c.afci
            g.gfci = plan.circuit(c.number)?.gfci ?? false
            g.lighting = plan.circuit(c.number)?.duty == .lighting
            return g
        }
        let numbers = Set(groups.map(\.number))
        groupRCDs = (plan.panel?.rcds ?? []).compactMap { r in
            let list = r.circuits.filter { numbers.contains($0) }
            return list.isEmpty ? nil : DrawingRCD(number: r.number, rating: r.rating, leakage: r.leakage, type: r.type, circuits: list, phase: r.phase)
        }
    }

    func points(level: Int) -> [DrawingMEPPoint] { byLevel[level]?.points ?? [] }
    func runs(level: Int) -> [DrawingMEPRun] { byLevel[level]?.runs ?? [] }
    func circuits() -> [DrawingCircuit] { groups }
    func rcds() -> [DrawingRCD] { groupRCDs }
    /// Ввод: «1ф 230 В, Р = 10 кВт, вводной 2P C50, реле напряжения» (США — «2P 200 A»).
    var inlet: String { plan.sheetInlet }
    var normsTitle: String { plan.standard.title }
    var normsShort: String { plan.standard.short }

    var panel: DrawingPanel? {
        guard let p = plan.panel else { return nil }
        return DrawingPanel(phases: p.phases, allowedPower: p.allowedPower, powerAssumed: p.powerAssumed, main: p.mainTitle, voltageRelay: p.voltageRelay,
                            enclosure: p.enclosure, modules: p.modules, assumed: p.assumed, spaces: plan.standard == .us)
    }

    /// Раздел листов для раздела модели.
    static func section(_ s: EngSection) -> String? {
        switch s {
        case .electric, .lowVoltage: return "EOM"
        case .plumbing: return "VK"
        case .hvac: return "OV"
        case .gas: return nil
        }
    }

    func spec(_ section: String) -> [DrawingSpecLine] {
        plan.spec.filter { Self.section($0.section) == section }.map {
            DrawingSpecLine(section: section, part: $0.section.title, group: $0.group, name: $0.name, variant: $0.variant, unit: $0.unit,
                            quantity: $0.quantity, note: $0.note)
        }
    }

    /// Правило модели → раздел листов (по id российского правила; правила других стран сохраняют его id).
    static func normSection(_ id: String) -> String {
        if ["sp30-17.3", "zhk-36", "practice-collector", "practice-sink"].contains(id) { return "VK" }
        if ["sp60-radiators", "practice-heat", "sp54-vent", "sp54-supply"].contains(id) { return "OV" }
        if id == "pp-410" { return "GAS" }
        return "EOM"
    }

    func norms(_ section: String) -> [DrawingNormLine] {
        EngNorms.list(for: plan.standard).filter { Self.normSection($0.id) == section }.map {
            DrawingNormLine(source: $0.source, rule: $0.rule, recommendation: $0.status == .recommendation)
        }
    }

    func assumptions(_ section: String) -> [String] {
        var seen = Set<String>()
        return plan.assumptions.filter { Self.section($0.layer.section) == section }.map(\.message).filter { seen.insert($0).inserted }
    }

    func issues(_ section: String) -> [String] {
        var seen = Set<String>()
        return plan.issues.filter { $0.severity != .note && Self.section($0.layer.section) == section }.map(\.message).filter { seen.insert($0).inserted }
    }

    // MARK: Виды точек и концы трасс

    /// Точка модели → знак листа; nil — не рисуем (газ — только газовая служба).
    static func kind(_ k: EngDevice.Kind) -> DrawingMEPPoint.Kind? {
        switch k {
        case .socket, .acSocket: return .socket
        case .doubleSocket, .tvBlock: return .doubleSocket
        case .wetSocket: return .wetSocket
        case .powerSocket: return .powerOutlet
        case .switchOne: return .switchOne
        case .switchTwo: return .switchTwo
        case .thermostat: return .thermostat
        case .floorHeating: return .heatingMat
        case .ceilingLight, .pendant: return .ceilingLight
        case .wallLight: return .wallLight
        case .fan: return .fan
        case .panel: return .panel
        case .cableRiser: return .cableRiser
        case .lowPanel: return .lowPanel
        case .rj45: return .dataSocket
        case .tvOutlet: return .tvOutlet
        case .intercom: return .intercom
        case .alarmSensor: return .motionSensor
        case .doorContact: return .doorContact
        case .coldOutlet, .hotOutlet: return .waterOutlet
        case .drainOutlet: return .drainOutlet
        case .sewerRiser, .waterRiser: return .riser
        case .collector: return .collector
        case .radiator: return .radiator
        case .towelRail: return .towelRail
        case .heatingRiser: return .heatingRiser
        case .heatingCollector: return .heatingCollector
        case .boiler: return .boiler
        case .exhaust: return .grille
        case .hood: return .hood
        case .supplyValve: return .supplyValve
        case .gasRiser, .gasStove: return nil
        }
    }

    /// Где на трассе прибор и где стояк (коллектор) — по виду трассы модели (`MEPPlumbing`: «cold‑1», «sewer‑2»,
    /// «sewer‑main‑1‑1»; подводка от коллектора в стяжке — «pl‑main‑…»).
    static func ends(_ id: String, system: DrawingSystem) -> (DrawingMEPRun.End, DrawingMEPRun.End) {
        guard system.section == "VK" else { return (.end, .start) }
        if id.hasPrefix("pl-main-") { return (.none, .none) }
        // Магистраль: «…sewer-main-<сторона>-<участок>», первый участок — от стояка.
        if let r = id.range(of: "sewer-main-") { return (.none, id[r.upperBound...].hasSuffix("-1") ? .end : .none) }
        if id.range(of: "sewer-") != nil { return (.start, .none) }
        return (.end, .start)
    }

    /// Часть трассы внутри помещений чертежа (трасса из комнаты вне чертежа обрывается у его стены).
    static func clip(_ path: [(PlanPoint, Double)], inside: (PlanPoint) -> Bool) -> [(PlanPoint, Double)] {
        guard let lastInside = path.lastIndex(where: { inside($0.0) }) else { return [] }
        var start = lastInside
        while start > 0 && inside(path[start - 1].0) { start -= 1 }
        var out = Array(path[start...lastInside])
        // Вход трассы: точка на границе между последней точкой снаружи и первой внутри.
        if start > 0 {
            let a = path[start - 1], b = path[start]
            var lo = 0.0, hi = 1.0
            for _ in 0..<20 {
                let t = (lo + hi) / 2
                if inside(a.0 + (b.0 - a.0) * t) { hi = t } else { lo = t }
            }
            out.insert((a.0 + (b.0 - a.0) * hi, a.1 + (b.1 - a.1) * hi), at: 0)
        }
        return out
    }
}

// MARK: - Надписи модели на языке листа: каталог строк приложения

/// Перевод надписей модели (группы щита, назначение точек, спецификация, нормы) из каталога строк приложения
/// (Localizable.xcstrings, ключи — русские). В приложении — из бандла на языке листа, в тестах и образцах — из файла.
final class DrawingCatalog: @unchecked Sendable {
    static let shared = DrawingCatalog()
    private let lock = NSLock()
    private var lookup: ((String, DrawingLanguage) -> String?)?

    /// Подключить каталог: перевод ключа на язык листа или nil.
    func use(_ lookup: ((String, DrawingLanguage) -> String?)?) {
        lock.lock(); defer { lock.unlock() }
        self.lookup = lookup
    }

    func translate(_ key: String, _ language: DrawingLanguage) -> String? {
        lock.lock()
        let f = lookup
        lock.unlock()
        guard language != .ru, let value = f?(key, language), !value.isEmpty, value != key else { return nil }
        return value
    }

    /// Переводы из файла каталога (.xcstrings): ключ → язык → строка.
    static func table(xcstrings data: Data) -> [String: [DrawingLanguage: String]] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let strings = root["strings"] as? [String: Any] else { return [:] }
        var out: [String: [DrawingLanguage: String]] = [:]
        for (key, entry) in strings {
            guard let localizations = (entry as? [String: Any])?["localizations"] as? [String: Any] else { continue }
            var row: [DrawingLanguage: String] = [:]
            for (code, language) in [("en", DrawingLanguage.en), ("es", .es), ("zh-Hans", .zh)] {
                if let unit = (localizations[code] as? [String: Any])?["stringUnit"] as? [String: Any], let value = unit["value"] as? String { row[language] = value }
            }
            if !row.isEmpty { out[key] = row }
        }
        return out
    }
}
