import Foundation

// MARK: - Инженерные листы: ЭОМ (ГОСТ 21.608/21.613, знаки ГОСТ 21.210), ВК (ГОСТ 21.601, обозначения ГОСТ 21.205),
// ОВ (ГОСТ 21.602): планы с трассами, однолинейная схема щита, аксонометрические схемы, спецификации (ГОСТ 21.110).
// Только Foundation — проверяется тестами на Linux (Tests/Drawings).

extension DrawingComposer {
    static func block(_ k: DrawingMEPPoint.Kind) -> String {
        switch k {
        case .socket: return "EL_SOCKET"
        case .doubleSocket: return "EL_SOCKET2"
        case .wetSocket: return "EL_SOCKET_IP44"
        case .powerOutlet: return "EL_POWER"
        case .switchOne: return "EL_SWITCH"
        case .switchTwo: return "EL_SWITCH2"
        case .thermostat: return "EL_THERMO"
        case .heatingMat: return "EL_HEATMAT"
        case .ceilingLight: return "EL_LIGHT"
        case .downlight: return "EL_DOWNLIGHT"
        case .wallLight: return "EL_WALLLIGHT"
        case .fan: return "EL_FAN"
        case .panel: return "EL_PANEL"
        case .junctionBox: return "EL_JBOX"
        case .cableRiser: return "EL_RISER"
        case .lowPanel: return "SS_PANEL"
        case .dataSocket: return "EL_DATA"
        case .tvOutlet: return "SS_TV"
        case .intercom: return "SS_INTERCOM"
        case .motionSensor: return "SS_MOTION"
        case .doorContact: return "SS_CONTACT"
        case .waterOutlet, .drainOutlet: return "VK_OUTLET"
        case .riser: return "VK_RISER"
        case .valve: return "VK_VALVE"
        case .collector: return "VK_COLLECTOR"
        case .radiator: return "OV_RADIATOR"
        case .towelRail: return "OV_TOWEL"
        case .heatingRiser: return "OV_RISER"
        case .heatingCollector: return "OV_COLLECTOR"
        case .boiler: return "OV_BOILER"
        case .grille: return "OV_GRILLE"
        case .hood: return "OV_HOOD"
        case .supplyValve: return "OV_SUPPLY"
        }
    }

    static func layer(_ k: DrawingMEPPoint.Kind) -> DLayer {
        switch k {
        case .socket, .doubleSocket, .wetSocket, .powerOutlet, .thermostat, .heatingMat: return .power
        case .lowPanel, .dataSocket, .tvOutlet, .intercom, .motionSensor, .doorContact: return .lowVoltage
        case .switchOne, .switchTwo: return .switchDevice
        case .ceilingLight, .downlight, .wallLight, .fan: return .lighting
        case .panel, .junctionBox, .cableRiser: return .panel
        case .waterOutlet, .drainOutlet, .valve, .collector: return .plumbingFixture
        case .riser: return .riser
        case .radiator, .towelRail, .heatingRiser, .heatingCollector, .boiler: return .radiator
        case .grille, .hood, .supplyValve: return .ventilation
        }
    }

    /// Название знака для условных обозначений и спецификаций (ключ каталога строк).
    static func title(_ k: DrawingMEPPoint.Kind) -> String {
        switch k {
        case .socket: return "Розетка с заземляющим контактом"
        case .doubleSocket: return "Розетка двойная с заземляющим контактом"
        case .wetSocket: return "Розетка влагозащищённая IP44"
        case .powerOutlet: return "Вывод кабеля для стационарного электроприёмника"
        case .switchOne: return "Выключатель одноклавишный"
        case .switchTwo: return "Выключатель двухклавишный"
        case .thermostat: return "Терморегулятор тёплого пола"
        case .heatingMat: return "Электрический тёплый пол"
        case .ceilingLight: return "Светильник потолочный"
        case .downlight: return "Светильник точечный"
        case .wallLight: return "Светильник настенный"
        case .fan: return "Вытяжной вентилятор"
        case .panel: return "Щит распределительный"
        case .junctionBox: return "Коробка распаечная"
        case .cableRiser: return "Подъём кабелей на этаж"
        case .lowPanel: return "Слаботочный щит"
        case .dataSocket: return "Розетка интернета RJ45"
        case .tvOutlet: return "Розетка ТВ"
        case .intercom: return "Трубка домофона"
        case .motionSensor: return "Датчик движения"
        case .doorContact: return "Датчик открытия двери"
        case .waterOutlet: return "Вывод под прибор"
        case .drainOutlet: return "Выпуск канализации"
        case .riser: return "Стояк"
        case .valve: return "Кран шаровой"
        case .collector: return "Коллектор ХВС и ГВС"
        case .radiator: return "Радиатор отопления"
        case .towelRail: return "Полотенцесушитель"
        case .heatingRiser: return "Стояк отопления"
        case .heatingCollector: return "Коллектор отопления"
        case .boiler: return "Котёл отопления"
        case .grille: return "Решётка вытяжная"
        case .hood: return "Кухонная вытяжка"
        case .supplyValve: return "Приточный клапан"
        }
    }

    static func color(_ s: DrawingSystem) -> (Double, Double, Double) {
        switch s {
        case .power: return (0.78, 0.1, 0.12)
        case .lighting: return (0.85, 0.5, 0.0)
        case .lowVoltage: return (0.3, 0.3, 0.75)
        case .coldWater: return (0.0, 0.35, 0.8)
        case .hotWater: return (0.85, 0.12, 0.1)
        case .hotWaterReturn: return (0.85, 0.4, 0.6)
        case .sewer: return (0.42, 0.28, 0.12)
        case .heating: return (0.8, 0.15, 0.15)
        case .heatingReturn: return (0.2, 0.35, 0.8)
        case .heatingFloor: return (0.9, 0.4, 0.2)
        case .ventilation: return (0.1, 0.55, 0.45)
        }
    }

    // MARK: План сетей

    /// Инженерный план: подложка (стены тонко), знаки, трассы с подписями групп или диаметров.
    func mepPlanItems(_ level: DrawingProject.Level, systems: Set<DrawingSystem>, kinds: Set<DrawingMEPPoint.Kind>, scale: Double) -> [DItem] {
        var style = PlanStyle()
        style.background = true
        style.dims = .overall
        style.inner = false
        style.marks = false
        style.tags = .name
        style.furniture = systems.contains(.coldWater) || systems.contains(.sewer) ? .fixtures : .ghost
        style.levelMark = false
        var it = planItems(level, style: style, scale: scale)
        guard let src = project.engineering else { return it }
        let k = scale
        // Занятые места листа: знаки и подписи — новые подписи их обходят.
        var taken: [DRect] = []
        let all = src.points(level: level.index)
        // Мат тёплого пола модель ставит в точку подписи помещения — на плане он под названием помещения.
        func spot(_ p: DrawingMEPPoint) -> DPoint { p.kind == .heatingMat ? m(p.at) + DPoint(0, -9 * k) : m(p.at) }
        for p in all where kinds.contains(p.kind) {
            let at = spot(p)
            taken.append(DRect(minX: at.x - 3 * k, minY: at.y - 3 * k, maxX: at.x + 3 * k, maxY: at.y + 3 * k))
        }
        // Названия помещений (подложка плана) — тоже заняты.
        for room in level.rooms {
            taken.append(textBox(std.caps(room.name), at: m(room.label) + DPoint(0, 0.8 * k), height: std.hNormal, k: k, h: .center, v: .middle, angle: 0))
        }
        // Размерные цепочки, кружки осей и надписи подложки — подписи сетей их не перекрывают.
        taken += obstacles(it, k: k)
        func free(_ r: DRect) -> Bool { !taken.contains { $0.intersects(r) } }
        // Знаки и их подписи (группа, высота, щит, стояк) — первыми: выноски и подписи трасс их обходят.
        // Рисуются поверх трасс (в конце списка).
        var marks: [DItem] = []
        var groupsLabelled = Set<String>()
        var heightNoted: [String: [PlanPoint]] = [:]
        let groupKinds: Set<DrawingMEPPoint.Kind> = [.socket, .doubleSocket, .wetSocket, .powerOutlet, .ceilingLight, .downlight, .wallLight, .fan, .heatingMat]
        let noteOffsets: [(Double, Double)] = [(5.5, 0), (5.5, 4), (5.5, -4), (9, 0), (9, 5), (9, -5), (12.5, 0), (12.5, 7), (12.5, -7), (16, 0),
                                               (16, 8), (16, -8), (20, 0), (20, 10), (20, -10), (24, 0)]
        // Сколько уже занятого места перекрывает рамка (мм² модели): свободного места нет — подпись туда, где перекрытие меньше.
        func overlap(_ r: DRect) -> Double {
            var sum = 0.0
            for t in taken {
                let w = min(r.maxX, t.maxX) - max(r.minX, t.minX)
                let h = min(r.maxY, t.maxY) - max(r.minY, t.minY)
                if w > 0 && h > 0 { sum += w * h }
            }
            return sum
        }
        for p in all where kinds.contains(p.kind) {
            let at = spot(p)
            let kindShown = ceilingKind(p, level: level, points: all)
            var rot = 0.0
            if let f = p.facing { rot = DPoint(f.x, -f.y).angle - 90 }
            marks.insert(Self.block(kindShown), at, Self.layer(p.kind), rotation: rot)
            // Высота, если не типовая; номер группы — у розеток и светильников.
            var standardH: Double?
            if p.kind == .socket || p.kind == .doubleSocket || p.kind == .wetSocket { standardH = 0.3 }
            if p.kind == .switchOne || p.kind == .switchTwo { standardH = 0.9 }
            var note: [String] = []
            // Номер группы — у первой точки группы в помещении (дальше по шлейфу он тот же).
            if let c = p.circuit, groupKinds.contains(p.kind) {
                let key = "\(p.room?.uuidString ?? "")-\(c)-\(p.system == .lighting)"
                if !groupsLabelled.contains(key) { groupsLabelled.insert(key); note.append(std.t("гр.") + "\(c)") }
            }
            if let sh = standardH, abs(p.height - sh) > 0.05 {
                // Одинаковые розетки на одной высоте рядом (столешница) — высота один раз на группу знаков.
                let centimeters = Int((p.height * 100).rounded())
                let key = "\(p.room?.uuidString ?? "")-\(p.kind.rawValue)-\(centimeters)"
                if !(heightNoted[key] ?? []).contains(where: { $0.distance(to: p.at) < 1.6 }) { note.append("h=" + std.length(p.height * 1000)) }
                heightNoted[key, default: []].append(p.at)
            }
            switch p.kind {
            case .panel: note.append(std.panelTag(low: false))
            case .lowPanel: note.append(std.panelTag(low: true))
            case .riser, .heatingRiser: note.append(std.riserTag(p.label, system: p.system))
            case .radiator, .grille, .supplyValve: if !p.label.isEmpty { note.append(std.data(p.label)) }
            case .heatingMat: if let watts = p.value { note.append(std.decimal(watts / 1000, 2) + " " + std.t("кВт")) }
            default: break
            }
            if p.assumed { note.append("*") }
            if !note.isEmpty {
                // Подпись — от стены в помещение; занято — дальше, вбок, иначе на выноске.
                let text = note.joined(separator: " ")
                let dir = p.facing.map { DPoint($0.x, -$0.y) } ?? DPoint(1, 1).unit
                let side = DPoint(-dir.y, dir.x)
                var q = at
                var box = DRect.empty
                var least = Double.infinity
                for (forward, sideways) in noteOffsets {
                    let d = dir * forward + side * sideways
                    let candidate = at + d * k + DPoint(1.2 * k, 0)
                    let candidateBox = textBox(text, at: candidate, height: std.hSmall, k: k, h: .left, v: .middle, angle: 0)
                    let covered = overlap(candidateBox)
                    if covered < least {
                        least = covered
                        q = candidate
                        box = candidateBox
                    }
                    if covered == 0 { break }
                }
                if q.distance(at) > 8 * k { marks.line(at + (q - at).unit * (3 * k), q - DPoint(0.6 * k, 0), .symbolText, pen: .hair) }
                marks.text(text, q, std.hSmall, .symbolText, v: .middle)
                taken.append(box)
            }
        }
        // Кабели одной трассы (коридор): одна выноска со списком групп, а не подпись у каждого кабеля.
        var bundled = Set<Int>()
        if systems.contains(.power) || systems.contains(.lighting) {
            // Полка и текст выноски не пересекают стены, окна и кабели плана: список групп — в свободном месте помещения
            // или снаружи плана.
            var blocked = wallSegments(it)
            for run in src.runs(level: level.index) where systems.contains(run.system) {
                var previous: DPoint?
                for (p, _) in run.path {
                    let q = m(p)
                    if let a = previous { blocked.append((a, q)) }
                    previous = q
                }
            }
            func clear(_ r: DRect) -> Bool {
                if !free(r) { return false }
                return !blocked.contains { Self.segment($0.0, $0.1, hits: r) }
            }
            var shown: [CableBundle] = []
            // Сначала — участки, где вместе идёт больше всего групп: их выноска покрывает и соседние участки трассы.
            let found = cableBundles(level, systems: systems, scale: k)
            let order = found.indices.sorted { i, j in
                let a = found[i].circuits.count
                let b = found[j].circuits.count
                return a != b ? a > b : i < j
            }
            for index in order {
                let bundle = found[index]
                // Те же группы на соседнем участке той же трассы (поворот коридора) уже подписаны — второй выноски нет.
                let groups = Set(bundle.circuits.keys)
                let repeated = shown.contains { groups.isSubset(of: Set($0.circuits.keys)) && $0.distance(to: bundle) < 12 * k }
                if repeated { continue }
                if let items = bundleLabel(bundle, scale: k, free: clear) {
                    it += items.items
                    taken.append(items.box)
                    bundled.formUnion(bundle.circuits.keys)
                    shown.append(bundle)
                }
            }
        }
        // Трассы.
        var labelled = Set<String>()
        for run in src.runs(level: level.index) where systems.contains(run.system) {
            // Т3 идёт рядом с В1, обратка Т2 — рядом с подачей Т1: сдвиг на 0,8 мм листа, чтобы линии не сливались.
            var lines: [(DrawingSystem, DPoint)] = []
            if run.paired && run.system == .heating {
                lines = [(.heating, .zero), (.heatingReturn, DPoint(1.0, 1.0) * k)]
            } else {
                var shift = DPoint.zero
                if run.system == .hotWater || run.system == .heatingReturn { shift = DPoint(0.8, 0.8) * k }
                if run.system == .hotWaterReturn { shift = DPoint(1.6, 1.6) * k }
                lines = [(run.system, shift)]
            }
            var pts: [DPoint] = []
            for (system, shift) in lines {
                var line: [DPoint] = []
                for (p, _) in run.path { let q = m(p) + shift; if line.last.map({ $0.distance(q) > 5 }) ?? true { line.append(q) } }
                guard line.count >= 2 else { continue }
                // Кабель в стяжке пола (питание снизу) — пунктиром, как прокладка в полу.
                let inFloorCable = run.inFloor && system.section == "EOM"
                it.append(DItem(.polyline(line, closed: false), system.layer, pen: .medium, lineType: inFloorCable ? .dashed : nil, color: Self.color(system)))
                if pts.isEmpty { pts = line }
            }
            guard pts.count >= 2 else { continue }
            // Подпись: группа и кабель (ЭОМ), кабель слаботочки, «В1 Ø20», «К1 Ø110 i=0,02», «Т1, Т2 PEX 16×2,0» —
            // у длинного отрезка, где свободно, один раз на группу (трубу) в помещении.
            var segments: [(Int, Double)] = []
            for i in 0..<(pts.count - 1) {
                let length: Double = pts[i].distance(pts[i + 1])
                if length > 14 * k { segments.append((i, length)) }
            }
            segments.sort { $0.1 > $1.1 }
            guard !segments.isEmpty else { continue }
            var label: String
            let key: String
            let room = run.room?.uuidString ?? ""
            if run.system == .power || run.system == .lighting {
                key = "c\(run.circuit ?? 0)-\(level.index)"
                label = (run.circuit.map { std.t("гр.") + "\($0)" } ?? "") + " " + std.cable(run.size)
            } else if run.system == .lowVoltage {
                key = "lv-" + run.size + room
                label = std.cable(run.size)
            } else {
                key = "\(run.system.rawValue)-\(run.size)-\(run.paired)" + room
                let code = run.paired ? std.pipeCode(.heating) + ", " + std.pipeCode(.heatingReturn) : std.pipeCode(run.system)
                label = code + " " + std.cable(run.size)
                if let s = run.slope { label += " i=" + std.decimal(s, 3) }
            }
            if labelled.contains(key) { continue }
            if let c = run.circuit, bundled.contains(c) { continue }
            label = label.trimmingCharacters(in: .whitespaces)
            let width = DrawingText.width(label, height: std.hSmall) * k
            // Вдоль отрезка у линии; занято (кабели одной трассой) — дальше от линии на выноске; места нет — без подписи
            // (номер группы есть у точек, кабель — в однолинейной схеме).
            var placed: (at: DPoint, angle: Double, box: DRect, foot: DPoint?)?
            search: for (i, length) in segments where length > width + 4 * k {
                let a = pts[i], b = pts[i + 1]
                let ang = normalAngle((b - a).angle)
                for offset in [1.6, 5.5, 9.5] {
                    for t in [0.5, 0.3, 0.7] {
                        for side in [1.0, -1.0] {
                            let base = a + (b - a) * t
                            let at = base + DPoint.polar(ang).left * ((side > 0 ? offset : -offset - std.hSmall) * k)
                            let box = textBox(label, at: at, height: std.hSmall, k: k, h: .center, v: .baseline, angle: ang)
                            if free(box) { placed = (at, ang, box, offset > 2 ? base : nil); break search }
                        }
                    }
                }
            }
            if let placed {
                labelled.insert(key)
                it.text(label, placed.at, std.hSmall, .symbolText, h: .center, angle: placed.angle)
                if let foot = placed.foot { it.line(foot, placed.at - DPoint.polar(placed.angle).left * (0.6 * k), .symbolText, pen: .hair) }
                taken.append(placed.box)
            }
        }
        it += marks
        return it
    }

    /// Участок трассы, по которому идут кабели нескольких групп: прямая (по x или по y), отрезок вдоль неё,
    /// группы и их кабели.
    struct CableBundle {
        var horizontal: Bool
        /// Положение прямой (y у горизонтальной, x у вертикальной) и участок вдоль неё, мм модели.
        var coord: Double
        var from: Double
        var to: Double
        var circuits: [Int: String]

        /// Концы участка, мм модели.
        var ends: (DPoint, DPoint) {
            horizontal ? (DPoint(from, coord), DPoint(to, coord)) : (DPoint(coord, from), DPoint(coord, to))
        }

        /// Наименьшее расстояние между участками (0 — пересекаются).
        func distance(to other: CableBundle) -> Double {
            if horizontal != other.horizontal {
                let h = horizontal ? self : other
                let v = horizontal ? other : self
                let crossX = v.coord >= h.from && v.coord <= h.to
                let crossY = h.coord >= v.from && h.coord <= v.to
                if crossX && crossY { return 0 }
            }
            let (a1, a2) = ends
            let (b1, b2) = other.ends
            let fromSelf = min(Self.gap(a1, b1, b2), Self.gap(a2, b1, b2))
            let fromOther = min(Self.gap(b1, a1, a2), Self.gap(b2, a1, a2))
            return min(fromSelf, fromOther)
        }

        /// Расстояние от точки до отрезка по оси x или y (ближайшая точка — в рамке отрезка).
        static func gap(_ p: DPoint, _ a: DPoint, _ b: DPoint) -> Double {
            let x = min(max(p.x, min(a.x, b.x)), max(a.x, b.x))
            let y = min(max(p.y, min(a.y, b.y)), max(a.y, b.y))
            return p.distance(DPoint(x, y))
        }
    }

    /// Общие участки кабелей разных групп на плане этажа: на каждой прямой — участок, где вместе идёт больше всего групп
    /// (от двух), длиной не меньше 15 мм листа.
    func cableBundles(_ level: DrawingProject.Level, systems: Set<DrawingSystem>, scale k: Double) -> [CableBundle] {
        guard let src = project.engineering else { return [] }
        struct Piece { var circuit: Int; var size: String; var a: Double; var b: Double }
        var tracks: [String: (horizontal: Bool, coord: Double, pieces: [Piece])] = [:]
        for run in src.runs(level: level.index) where systems.contains(run.system) {
            guard let circuit = run.circuit else { continue }
            var previous: DPoint?
            for (p, _) in run.path {
                let q = m(p)
                defer { previous = q }
                guard let a = previous, a.distance(q) > 5 * k else { continue }
                if abs(a.y - q.y) < 1 {
                    let key = "h\(Int((a.y / 60).rounded()))"
                    var track = tracks[key] ?? (horizontal: true, coord: a.y, pieces: [Piece]())
                    track.pieces.append(Piece(circuit: circuit, size: run.size, a: min(a.x, q.x), b: max(a.x, q.x)))
                    tracks[key] = track
                } else if abs(a.x - q.x) < 1 {
                    let key = "v\(Int((a.x / 60).rounded()))"
                    var track = tracks[key] ?? (horizontal: false, coord: a.x, pieces: [Piece]())
                    track.pieces.append(Piece(circuit: circuit, size: run.size, a: min(a.y, q.y), b: max(a.y, q.y)))
                    tracks[key] = track
                }
            }
        }
        var out: [CableBundle] = []
        for key in tracks.keys.sorted() {
            guard let track = tracks[key] else { continue }
            let cuts = Set(track.pieces.flatMap { [$0.a, $0.b] }).sorted()
            guard cuts.count >= 2 else { continue }
            // Участки между соседними концами: на каждом — какие группы идут вместе.
            var spans: [(a: Double, b: Double, circuits: [Int: String])] = []
            for i in 0..<(cuts.count - 1) {
                let a = cuts[i], b = cuts[i + 1]
                let middle = (a + b) / 2
                var active: [Int: String] = [:]
                for piece in track.pieces where piece.a <= middle && piece.b >= middle { active[piece.circuit] = piece.size }
                spans.append((a, b, active))
            }
            guard let best = spans.filter({ $0.circuits.count >= 2 }).max(by: { lhs, rhs in
                lhs.circuits.count != rhs.circuits.count ? lhs.circuits.count < rhs.circuits.count : (lhs.b - lhs.a) < (rhs.b - rhs.a)
            }) else { continue }
            // Участок продлевается, пока все эти группы идут вместе.
            let set = Set(best.circuits.keys)
            guard let index = spans.firstIndex(where: { $0.a == best.a }) else { continue }
            var lower = index, upper = index
            while lower > 0, set.isSubset(of: Set(spans[lower - 1].circuits.keys)) { lower -= 1 }
            while upper + 1 < spans.count, set.isSubset(of: Set(spans[upper + 1].circuits.keys)) { upper += 1 }
            let from = spans[lower].a, to = spans[upper].b
            guard to - from >= 15 * k else { continue }
            out.append(CableBundle(horizontal: track.horizontal, coord: track.coord, from: from, to: to, circuits: best.circuits))
        }
        return out
    }

    /// Выноска пучка (ГОСТ 2.316): наклонная линия от трассы к полке; над полкой — номера групп «гр.3, 5, 7»
    /// (длинный список — в несколько строк), под полкой — марка кабеля. Кабели разных марок — строками
    /// «гр.3, 5 — ВВГнг(А)‑LS 3×2,5» над полкой. Место — где свободно; совсем негде — nil.
    func bundleLabel(_ bundle: CableBundle, scale k: Double, free: (DRect) -> Bool) -> (items: [DItem], box: DRect)? {
        var bySize: [String: [Int]] = [:]
        for (circuit, size) in bundle.circuits { bySize[size, default: []].append(circuit) }
        let sizes = bySize.keys.sorted()
        let h = std.hSmall
        // Основная марка — у большинства групп: номера над полкой (в несколько строк), марка под полкой;
        // остальные марки — отдельными строками «гр.27 — ВВГнг(А)‑LS 5×6» над ними.
        var main = sizes.first ?? ""
        var mainCount = 0
        for size in sizes {
            let count = bySize[size]?.count ?? 0
            if count > mainCount {
                main = size
                mainCount = count
            }
        }
        var above: [String] = []
        for size in sizes where size != main {
            let numbers = (bySize[size] ?? []).sorted().map { "\($0)" }.joined(separator: ", ")
            above.append(std.t("гр.") + numbers + " — " + std.cable(size))
        }
        above += groupLines(bySize[main] ?? [], height: h, maxWidth: 30)
        let below = [std.cable(main)]
        let step = h * 1.7
        var widest = 0.0
        for line in above + below { widest = max(widest, DrawingText.width(line, height: h)) }
        let width = (widest + 1.5) * k
        let top = (Double(above.count) * step + 0.6) * k
        let bottom = below.isEmpty ? 0.6 * k : (h + 1.6) * k
        for t in [0.5, 0.3, 0.7, 0.15, 0.85] {
            let along = bundle.from + (bundle.to - bundle.from) * t
            let foot = bundle.horizontal ? DPoint(along, bundle.coord) : DPoint(bundle.coord, along)
            for distance in [7.0, 11.0, 15.0, 20.0] {
                for side in [1.0, -1.0] {
                    for toRight in [true, false] {
                        let normal = bundle.horizontal ? DPoint(0, side) : DPoint(side, 0)
                        let shift = DPoint(toRight ? 3 * k : -3 * k, side * 2 * k)
                        let elbow = foot + normal * (distance * k) + shift
                        let left = toRight ? elbow.x : elbow.x - width
                        let box = DRect(minX: left, minY: elbow.y - bottom, maxX: left + width, maxY: elbow.y + top)
                        guard free(box) else { continue }
                        var items: [DItem] = []
                        items.line(foot, elbow, .symbolText, pen: .hair)
                        items.line(DPoint(left, elbow.y), DPoint(left + width, elbow.y), .symbolText, pen: .thin)
                        items.circle(foot, 0.5 * k, .symbolText, pen: .thin)
                        for (i, line) in above.reversed().enumerated() {
                            let y = elbow.y + (0.8 + Double(i) * step) * k
                            items.text(line, DPoint(left + 0.6 * k, y), h, .symbolText)
                        }
                        for (i, line) in below.enumerated() {
                            let y = elbow.y - (h + 0.9 + Double(i) * step) * k
                            items.text(line, DPoint(left + 0.6 * k, y), h, .symbolText)
                        }
                        return (items, box)
                    }
                }
            }
        }
        return nil
    }

    /// «гр.7, 8, 9, 11,» / «19, 20, 21» — номера групп строками не шире `maxWidth` мм листа.
    func groupLines(_ circuits: [Int], height h: Double, maxWidth: Double) -> [String] {
        var lines: [String] = []
        var current = ""
        for number in circuits.sorted() {
            if current.isEmpty {
                current = (lines.isEmpty ? std.t("гр.") : "") + "\(number)"
                continue
            }
            let candidate = current + ", \(number)"
            if DrawingText.width(candidate, height: h) > maxWidth {
                lines.append(current + ",")
                current = "\(number)"
            } else {
                current = candidate
            }
        }
        if !current.isEmpty { lines.append(current) }
        return lines
    }

    /// Стены (контуры заливки), колонны и окна подложки — отрезками: полка выноски их не пересекает.
    func wallSegments(_ items: [DItem]) -> [(DPoint, DPoint)] {
        var out: [(DPoint, DPoint)] = []
        func ring(_ loop: [DPoint]) {
            guard loop.count >= 2 else { return }
            for i in loop.indices { out.append((loop[i], loop[(i + 1) % loop.count])) }
        }
        for item in items {
            switch item.element {
            case .fill(let loops, gray: _) where item.layer == .wallHatch:
                for loop in loops { ring(loop) }
            case .hatch(let hatch) where item.layer == .wallHatch:
                for loop in hatch.loops { ring(loop) }
            case .line(let a, let b) where item.layer == .window:
                out.append((a, b))
            case .polyline(let pts, closed: _) where item.layer == .window && pts.count >= 2:
                for i in 1..<pts.count { out.append((pts[i - 1], pts[i])) }
            default:
                break
            }
        }
        return out
    }

    /// Пересекает ли отрезок прямоугольник (отсечение Лианга — Барски).
    static func segment(_ a: DPoint, _ b: DPoint, hits r: DRect) -> Bool {
        let loX = min(a.x, b.x), hiX = max(a.x, b.x)
        let loY = min(a.y, b.y), hiY = max(a.y, b.y)
        if hiX < r.minX || loX > r.maxX || hiY < r.minY || loY > r.maxY { return false }
        var t0 = 0.0
        var t1 = 1.0
        func clip(_ p: Double, _ q: Double) -> Bool {
            if p == 0 { return q >= 0 }
            let t = q / p
            if p < 0 {
                if t > t1 { return false }
                t0 = max(t0, t)
            } else {
                if t < t0 { return false }
                t1 = min(t1, t)
            }
            return true
        }
        let dx = b.x - a.x
        let dy = b.y - a.y
        return clip(-dx, a.x - r.minX) && clip(dx, r.maxX - a.x) && clip(-dy, a.y - r.minY) && clip(dy, r.maxY - a.y)
    }

    /// Занятые места подложки плана (мм модели): размеры — выносные и размерные линии с текстом, кружки осей, надписи.
    func obstacles(_ items: [DItem], k: Double) -> [DRect] {
        var out: [DRect] = []
        for item in items {
            if case .dimension(let d) = item.element {
                for var part in DrawingExpand.dimension(d, std: std, k: k, unit: 1) {
                    // Высота текста размера здесь уже в мм модели (× k), у подписей плана — в мм листа.
                    if case .text(var t) = part.element {
                        t.height /= k
                        part.element = .text(t)
                    }
                    if let box = obstacle(part, k: k) { out.append(box) }
                }
            } else if let box = obstacle(item, k: k) {
                out.append(box)
            }
        }
        return out
    }

    private func obstacle(_ item: DItem, k: Double) -> DRect? {
        switch item.element {
        case .text(let t):
            return textBox(t.string, at: t.position, height: t.height, k: k, h: t.h, v: t.v, angle: t.angle)
        case .line(let a, let b) where item.layer == .dimension:
            let pad = 0.5 * k
            return DRect(minX: min(a.x, b.x) - pad, minY: min(a.y, b.y) - pad, maxX: max(a.x, b.x) + pad, maxY: max(a.y, b.y) + pad)
        case .insert(let ins) where item.layer == .axisBubble:
            let r = std.axisBubble / 2 * k
            return DRect(minX: ins.at.x - r, minY: ins.at.y - r, maxX: ins.at.x + r, maxY: ins.at.y + r)
        default:
            return nil
        }
    }

    /// Рамка подписи в координатах модели (для обхода наложений): ширина по шрифту, поворот — по углу текста.
    func textBox(_ s: String, at p: DPoint, height h: Double, k: Double, h align: DHAlign, v: DVAlign, angle: Double) -> DRect {
        let w = DrawingText.width(s, height: h) * k
        let hh = h * k
        let x0: Double = align == .left ? 0 : align == .center ? -w / 2 : -w
        let y0: Double
        switch v {
        case .baseline: y0 = -0.3 * hh
        case .bottom: y0 = 0
        case .middle: y0 = -0.65 * hh
        case .top: y0 = -1.3 * hh
        }
        let corners = [DPoint(x0, y0), DPoint(x0 + w, y0), DPoint(x0 + w, y0 + 1.3 * hh), DPoint(x0, y0 + 1.3 * hh)]
        let a = angle * .pi / 180, cs = cos(a), sn = sin(a)
        var box = DRect.empty
        for q in corners { box = box.union(DPoint(p.x + q.x * cs - q.y * sn, p.y + q.x * sn + q.y * cs)) }
        // Зазор между подписями — 0,8 мм листа.
        return DRect(minX: box.minX - 0.8 * k, minY: box.minY - 0.4 * k, maxX: box.maxX + 0.8 * k, maxY: box.maxY + 0.4 * k)
    }

    // MARK: Однолинейная схема щита (ГОСТ 21.613, форма таблицы под схемой)

    /// Столбцы схемы: сначала группы без УЗО (освещение сухих комнат), потом группы за каждым УЗО, потом дифавтоматы.
    func diagramColumns() -> [(circuit: DrawingCircuit, rcd: DrawingRCD?)] {
        guard let src = project.engineering else { return [] }
        let groups = src.circuits()
        let rcds = src.rcds()
        var out: [(circuit: DrawingCircuit, rcd: DrawingRCD?)] = groups.filter { $0.rcdNumber == nil && $0.leakage == nil }.map { ($0, nil) }
        for r in rcds { out += groups.filter { $0.rcdNumber == r.number }.map { ($0, r) } }
        out += groups.filter { g in !out.contains { $0.circuit.number == g.number } }.map { ($0, nil) }
        return out
    }

    /// Сколько групп помещается на лист схемы.
    func diagramCapacity(_ area: DRect) -> Int { max(4, Int((area.width - 40) / 13)) }

    /// Однолинейная схема щита (ГОСТ 21.613; аппараты — ГОСТ 2.755): ввод и вводной аппарат, реле напряжения, шина,
    /// групповые УЗО со своими группами, дифавтоматы, автоматы; под схемой — таблица групп. `columns` — часть групп
    /// (большой щит — на нескольких листах), `first` — лист с вводом.
    func singleLineDiagram(in area: DRect, columns: [(circuit: DrawingCircuit, rcd: DrawingRCD?)], first: Bool = true) -> [DItem] {
        var it: [DItem] = []
        guard let src = project.engineering, !columns.isEmpty else { return it }
        let panel = src.panel
        let three = (panel?.phases ?? 1) == 3
        let L = DLayer.powerWire
        let headW = 36.0
        let colW = min(22, max(12, (area.width - headW - 4) / Double(columns.count)))
        var rows: [(String, Double)] = [("Обозначение", 8), ("Аппарат защиты", 14), ("Кабель, марка, сечение", 14), ("Длина, м", 8),
                                        ("Руст, кВт", 8), ("Iр, А", 8)]
        if three { rows.append(("Фаза", 8)) }
        rows.append(("Наименование", 26))
        let tableH = rows.reduce(0) { $0 + $1.1 }
        // По высоте — посередине поля: таблица, аппараты групп, УЗО, шина, ввод.
        let total = tableH + 62 + 36
        let tableTop = area.minY + max(2, (area.height - total) / 2) + tableH
        let busY = tableTop + 62
        let x0 = area.minX + headW
        let right = x0 + colW * Double(columns.count)
        let tag = std.panelTag(low: false)
        // Ввод: вводной аппарат, реле напряжения, шина.
        if first {
            let inX = area.minX + 6
            it.line(DPoint(inX, busY + 34), DPoint(inX, busY), L, pen: .medium)
            breaker(at: DPoint(inX, busY + 24), into: &it, layer: L)
            it.text("QF1", DPoint(inX + 3, busY + 25), std.hSmall, .symbolText)
            if let main = panel?.main { it.text(main, DPoint(inX + 3, busY + 21), std.hSmall, .symbolText) }
            if panel?.voltageRelay == true {
                it.rect(DRect(x: inX - 2.5, y: busY + 8, w: 5, h: 6), L, pen: .thin)
                it.text("U", DPoint(inX, busY + 11), 2.5, .symbolText, h: .center, v: .middle)
                it.text("KV1", DPoint(inX + 3.5, busY + 11), std.hSmall, .symbolText, v: .middle)
            }
            it.text(std.t("Ввод") + ": " + std.data(src.inlet), DPoint(inX + 3, busY + 31), std.hSmall, .symbolText, maxWidth: right - inX - 6)
            var title = std.t("Щит квартирный") + " " + tag
            if let p = panel {
                title += ", " + (p.spaces ? std.t("мест") : std.t("модулей")) + " \(p.enclosure) (" + std.t("занято") + " \(p.modules))"
            }
            it.text(title, DPoint(area.minX + 1, busY + 39), std.hNormal, .symbolText, maxWidth: right - area.minX - 2)
        } else {
            it.text(std.t("Щит квартирный") + " " + tag + " (" + std.t("продолжение") + ")", DPoint(area.minX + 1, busY + 39), std.hNormal, .symbolText)
        }
        it.line(DPoint(first ? area.minX + 6 : x0 - 4, busY), DPoint(right, busY), L, pen: .thick)
        // Группы: столбцы; у групп за общим УЗО — УЗО на отводе от шины и своя шинка.
        let breakerY = busY - 34
        var k = 0
        while k < columns.count {
            let rcd = columns[k].rcd
            var end = k
            while end + 1 < columns.count, let r = rcd, columns[end + 1].rcd?.number == r.number { end += 1 }
            let xa = x0 + colW * (Double(k) + 0.5), xb = x0 + colW * (Double(end) + 0.5)
            if let r = rcd {
                let xm = (xa + xb) / 2
                let subY = busY - 22
                it.line(DPoint(xm, busY), DPoint(xm, subY), L, pen: .medium)
                rcdSymbol(at: DPoint(xm, busY - 10), into: &it, layer: L)
                it.text("QD\(r.number)", DPoint(xm + 3.6, busY - 8), std.hSmall, .symbolText)
                it.text(std.data("\(r.rating) А, \(r.leakage) мА") + ", " + r.type, DPoint(xm + 3.6, busY - 12), std.hSmall, .symbolText,
                        maxWidth: max(colW * Double(end - k + 1) - 5, 16))
                it.line(DPoint(min(xa, xm), subY), DPoint(max(xb, xm), subY), L, pen: .medium)
                for i in k...end {
                    let x = x0 + colW * (Double(i) + 0.5)
                    it.line(DPoint(x, subY), DPoint(x, tableTop), L, pen: .medium)
                    breaker(at: DPoint(x, breakerY), into: &it, layer: L)
                }
            } else {
                let x = xa
                it.line(DPoint(x, busY), DPoint(x, tableTop), L, pen: .medium)
                breaker(at: DPoint(x, breakerY), into: &it, layer: L)
                if columns[k].circuit.rcdNumber == nil && (columns[k].circuit.leakage != nil || columns[k].circuit.gfci) {
                    // Дифавтомат: знак дифференциального тока рядом с аппаратом.
                    it.rect(DRect(x: x + 1.2, y: breakerY - 2, w: 3.2, h: 4), L, pen: .thin)
                    it.line(DPoint(x, breakerY), DPoint(x + 1.2, breakerY), L, pen: .thin)
                }
            }
            k = end + 1
        }
        for i in columns.indices {
            let x = x0 + colW * (Double(i) + 0.5)
            it.poly([DPoint(x - 1.2, tableTop + 3), DPoint(x, tableTop), DPoint(x + 1.2, tableTop + 3)], L, pen: .thin)
        }
        // Таблица групп.
        var y = tableTop
        it.line(DPoint(area.minX, y), DPoint(right, y), .table, pen: .thick)
        let phases = ["L1", "L2", "L3"]
        for (ri, row) in rows.enumerated() {
            let y1 = y - row.1
            it.text(std.t(row.0), DPoint(area.minX + 1.2, (y + y1) / 2), std.hSmall, .table, v: .middle, maxWidth: headW - 2.4)
            for (i, column) in columns.enumerated() {
                let g = column.circuit
                let cx = x0 + colW * (Double(i) + 0.5)
                let value: String
                switch row.0 {
                case "Обозначение": value = (column.rcd == nil && (g.leakage != nil || g.gfci) ? "QFD" : "QF") + "\(g.number + 1)"
                case "Аппарат защиты":
                    var v = g.breaker
                    if let mA = g.leakage, column.rcd == nil, !g.gfci { v += ", \(mA) " + std.t("мА") }
                    if g.gfci { v += " GFCI" }
                    if g.afci { v += " AFCI" }
                    value = std.data(v)
                case "Кабель, марка, сечение": value = std.cable(g.cable)
                case "Длина, м": value = g.length > 0 ? std.decimal(g.length * 1.15, 0) : ""
                case "Руст, кВт": value = g.power > 0 ? std.decimal(g.power, 2) : ""
                case "Iр, А": value = g.power > 0 ? std.decimal(g.power * 1000 / (g.voltage * g.powerFactor), 1) : ""
                case "Фаза": value = g.poles >= 2 ? "L1, L2" : phases[max(0, min(2, g.phase - 1))]
                default: value = std.t("гр.") + "\(g.number). " + std.circuitTitle(g)
                }
                let lines = DrawingText.wrap(value, height: std.hSmall, maxWidth: colW - 1.6)
                let n = Double(lines.count)
                for (li, line) in lines.prefix(Int(row.1 / 3.6)).enumerated() {
                    it.text(line, DPoint(cx, (y + y1) / 2 + (n - 1) / 2 * 3.6 - Double(li) * 3.6), std.hSmall, .table, h: .center, v: .middle, maxWidth: colW - 1.2)
                }
            }
            y = y1
            it.line(DPoint(area.minX, y), DPoint(right, y), .table, pen: ri == rows.count - 1 ? .thick : .thin)
        }
        for i in 0...columns.count {
            let x = x0 + colW * Double(i)
            it.line(DPoint(x, tableTop), DPoint(x, y), .table, pen: i == 0 || i == columns.count ? .thick : .thin)
        }
        it.line(DPoint(area.minX, tableTop), DPoint(area.minX, y), .table, pen: .thick)
        // Примечания под таблицей: длина кабеля с запасом, разрешённая мощность.
        var notes = [std.t("Длина кабеля — по трассам плана с запасом 15 %.")]
        if panel?.powerAssumed == true { notes.append(std.t("Разрешённая мощность принята типовой — уточните по договору с сетевой компанией.")) }
        for (i, line) in notes.enumerated() {
            it.text("\(i + 1). " + line, DPoint(area.minX, y - 5 - Double(i) * 4.5), std.hSmall, .note, maxWidth: right - area.minX)
        }
        return it
    }

    /// УЗО на линии (ГОСТ 2.755): контакт выключателя и знак дифференциального тока.
    private func rcdSymbol(at p: DPoint, into it: inout [DItem], layer: DLayer) {
        it.append(DItem(.fill([[p + DPoint(-0.9, -3), p + DPoint(0.9, -3), p + DPoint(0.9, 3), p + DPoint(-0.9, 3)]], gray: 1), layer))
        it.line(p + DPoint(0, -3), p + DPoint(-3, 3), layer, pen: .medium)
        it.rect(DRect(x: p.x - 3.4, y: p.y - 4.2, w: 6.8, h: 8.4), layer, pen: .thin, type: .dashed)
        it.line(p + DPoint(-3.4, 0), p + DPoint(-5.2, 0), layer, pen: .thin)
        it.circle(p + DPoint(-6.2, 0), 1, layer, pen: .thin)
    }

    /// Автоматический выключатель на вертикальной линии (ГОСТ 2.755: контакт с крестиком).
    private func breaker(at p: DPoint, into it: inout [DItem], layer: DLayer) {
        it.append(DItem(.fill([[p + DPoint(-0.9, -3), p + DPoint(0.9, -3), p + DPoint(0.9, 3), p + DPoint(-0.9, 3)]], gray: 1), layer))
        it.line(p + DPoint(0, -3), p + DPoint(-3, 3), layer, pen: .medium)
        it.line(p + DPoint(-0.9, 2.1), p + DPoint(0.9, 3.9), layer, pen: .thin)
        it.line(p + DPoint(-0.9, 3.9), p + DPoint(0.9, 2.1), layer, pen: .thin)
    }

    // MARK: Аксонометрические схемы узлов (фронтальная изометрия ГОСТ 2.317: ось y под 45°, без сокращения)

    /// Схема одного мокрого узла (санузел, кухня, постирочная): трассы помещения, диаметры и уклоны — по разу,
    /// у каждого прибора — название и отметка вывода.
    func roomScheme(_ room: DrawingProject.Room, level: DrawingProject.Level, systems: Set<DrawingSystem>, scale k: Double) -> (items: [DItem], box: DRect)? {
        guard let src = project.engineering else { return nil }
        let runs = src.runs(level: level.index).filter { $0.room == room.id && systems.contains($0.system) }
        guard !runs.isEmpty else { return nil }
        var it: [DItem] = []
        var box = DRect.empty
        let c = cos(Double.pi / 4), s = sin(Double.pi / 4)
        func P(_ p: PlanPoint, _ z: Double, _ sys: DrawingSystem) -> DPoint {
            let x = p.x * 1000, yN = -p.y * 1000
            // Т3 — рядом с В1 со сдвигом поперёк и горизонтальных, и вертикальных, и диагональных (45°) участков.
            let shift = sys == .hotWater ? DPoint(1.0, -1.0) * k : .zero
            return DPoint(x + yN * c, (level.elevation + z) * 1000 + yN * s) + shift
        }
        var labelled = Set<String>()
        var ends: [(DPoint, String, Double)] = []
        var starts: [(DPoint, DrawingSystem)] = []
        for run in runs {
            var pts: [DPoint] = []
            for (p, z) in run.path { let q = P(p, z, run.system); if pts.last.map({ $0.distance(q) > 5 }) ?? true { pts.append(q) } }
            guard pts.count >= 2 else { continue }
            it.append(DItem(.polyline(pts, closed: false), run.system.layer, pen: .medium, color: Self.color(run.system)))
            pts.forEach { box = box.union($0) }
            // Диаметр (и уклон) — один раз на систему и размер, у самого длинного отрезка.
            let key = run.system.code + run.size
            if !labelled.contains(key) {
                var best = (0, 0.0)
                for i in 0..<(pts.count - 1) { let l = pts[i].distance(pts[i + 1]); if l > best.1 { best = (i, l) } }
                if best.1 > 10 * k {
                    labelled.insert(key)
                    let a = pts[best.0], b = pts[best.0 + 1]
                    let ang = normalAngle((b - a).angle)
                    // Обозначение по стандарту листа: В1 (РФ), CW (США, ISO), J (КНР).
                    var label = std.pipeCode(run.system) + " " + std.cable(run.size)
                    if let sl = run.slope { label += " i=" + std.decimal(sl, 3) }
                    // В1 — над линией, Т3 — под своей (они идут парой).
                    let below = run.system == .hotWater
                    it.text(label, (a + b) * 0.5 + DPoint.polar(ang).left * ((below ? -1.4 - std.hSmall : 1.4) * k), std.hSmall, .symbolText, h: .center, angle: ang)
                }
            }
            switch run.fixtureAt {
            case .end: if let last = pts.last { ends.append((last, run.target, run.path.last?.1 ?? 0)) }
            case .start: if let first = pts.first { ends.append((first, run.target, run.path.first?.1 ?? 0)) }
            case .none: break
            }
            switch run.riserAt {
            case .start: if let first = pts.first { starts.append((first, run.system)) }
            case .end: if let last = pts.last { starts.append((last, run.system)) }
            case .none: break
            }
        }
        guard !box.isEmpty else { return nil }
        // Выводы без своей ветки (трап, выпуск прямо в тройник) — по точкам выводов помещения.
        for p in src.points(level: level.index) where p.room == room.id && (p.kind == .waterOutlet || p.kind == .drainOutlet) {
            guard let sys = p.system, systems.contains(sys) else { continue }
            let name = p.label.components(separatedBy: " Ø").first ?? p.label
            ends.append((P(p.at, p.height, sys), name, p.height))
        }
        // Приборы: одна подпись на прибор (у В1 и Т3 концы рядом), отметка вывода от ±0,000.
        var done: [DPoint] = []
        var tags: [DRect] = []
        for (p, fixture, z) in ends {
            let name = std.name(fixture)
            it.circle(p, 0.7 * k, .plumbingFixture, pen: .thin)
            if done.contains(where: { $0.distance(p) < 6 * k }) { continue }
            done.append(p)
            // Полка с названием прибора: вправо‑вверх; если рядом уже есть полка — влево‑вверх или выше.
            let w = DrawingText.width(name, height: std.hSmall) * k + 1 * k
            var tag = p + DPoint(3 * k, 4 * k)
            var left = false
            func clash(_ r: DRect) -> Bool { tags.contains { $0.intersects(r) } }
            var rect = DRect(x: tag.x, y: tag.y - std.hSmall * k - 1.5 * k, w: w, h: std.hSmall * 2 * k + 3 * k)
            if clash(rect) {
                tag = p + DPoint(-3 * k, 4 * k); left = true
                rect = DRect(x: tag.x - w, y: rect.minY, w: w, h: rect.height)
                if clash(rect) { tag = p + DPoint(3 * k, 11 * k); left = false; rect = DRect(x: tag.x, y: tag.y - std.hSmall * k - 1.5 * k, w: w, h: rect.height) }
            }
            tags.append(rect)
            it.line(p, tag, .symbolText, pen: .hair)
            it.line(tag, tag + DPoint(left ? -w : w, 0), .symbolText, pen: .hair)
            it.text(name, tag + DPoint(left ? -0.5 * k : 0.5 * k, 0.8 * k), std.hSmall, .symbolText, h: left ? .right : .left)
            it.text(std.level(level.elevation + z), tag + DPoint(left ? -0.5 * k : 0.5 * k, -std.hSmall * k - 0.8 * k), std.hSmall, .level, h: left ? .right : .left)
            box = box.union(rect.corners[0]).union(rect.corners[2])
        }
        // Начало трасс — стояк или коллектор (условно, «уточнить»).
        var startDone: [DPoint] = []
        for (p, sys) in starts where !startDone.contains(where: { $0.distance(p) < 6 * k }) {
            startDone.append(p)
            it.circle(p, 1.2 * k, .riser, pen: .medium)
            it.text(std.t("Ст") + " " + std.pipeCode(sys), p + DPoint(-2 * k, -5 * k), std.hSmall, .symbolText, h: .right)
            box = box.union(p + DPoint(-14 * k, -7 * k))
        }
        return (it, DRect(minX: box.minX - 6 * k, minY: box.minY - 6 * k, maxX: box.maxX + 6 * k, maxY: box.maxY + 6 * k))
    }

    /// Листы схем: узлы раскладываются ячейками по полю листа (масштаб 1:50 или мельче, пока не влезет).
    func schemeSheets(title: String, systems: Set<DrawingSystem>) -> [DSheet] {
        var nodes: [(DrawingProject.Room, DrawingProject.Level)] = []
        for level in project.levels { for room in level.rooms where roomScheme(room, level: level, systems: systems, scale: 50) != nil { nodes.append((room, level)) } }
        guard !nodes.isEmpty else { return [] }
        let paper = std.paper
        let f = field(paper, sideWidth: 0)
        let area = DRect(minX: f.main.minX, minY: f.main.minY, maxX: f.main.maxX, maxY: f.main.maxY - 14)
        let scales: [Double] = std.imperial ? [16, 24, 48, 96] : [20, 25, 50, 75, 100]
        // Самый крупный масштаб, при котором каждая схема помещается в свою ячейку: один узел — на всё поле,
        // два — в половину по ширине, больше — в четверть поля.
        let cols = nodes.count == 1 ? 1.0 : 2.0, rows = nodes.count <= 2 ? 1.0 : 2.0
        let scale = scales.first { s in nodes.allSatisfy { n in
            guard let r = roomScheme(n.0, level: n.1, systems: systems, scale: s) else { return true }
            return r.box.width / s <= area.width / cols - 6 && r.box.height / s + 10 <= area.height / rows
        } } ?? (scales.last ?? 100)
        var sheets: [DSheet] = []
        var sheet = DSheet(number: 0, code: "", title: title, paper: paper)
        var x = area.minX, y = area.maxY, rowH = 0.0
        func flush() {
            if !sheet.views.isEmpty {
                sheet.kind = "vk-axon"; sheet.section = "VK"
                sheet.items += viewTitle(title, scale: scale, at: DPoint(f.main.center.x, f.main.maxY - 6))
                sheet.contents = [title]
                sheet.scaleText = std.scaleLabel(scale).replacingOccurrences(of: "М ", with: "")
                sheets.append(sheet)
            }
            sheet = DSheet(number: 0, code: "", title: title, paper: paper)
            x = area.minX; y = area.maxY; rowH = 0
        }
        for (room, level) in nodes {
            guard let r = roomScheme(room, level: level, systems: systems, scale: scale) else { continue }
            let w = r.box.width / scale, h = r.box.height / scale + 9
            if x + w > area.maxX + 0.1 { x = area.minX; y -= rowH + 6; rowH = 0 }
            if y - h < area.minY - 0.1 { flush() }
            // Один узел — посередине поля.
            let origin = nodes.count == 1 ? DPoint(area.center.x - w / 2, area.center.y - h / 2) : DPoint(x, y - h)
            if nodes.count == 1 { x = origin.x; y = origin.y + h }
            sheet.views.append(DView(name: room.name, scale: scale, items: r.items, modelBox: r.box, paperOrigin: origin))
            sheet.items.text(room.number + " " + room.name, DPoint(x + w / 2, y - 4), std.hNormal, .viewTitle, h: .center, maxWidth: w)
            sheet.items.line(DPoint(x + 2, y - 5.2), DPoint(x + w - 2, y - 5.2), .viewTitle, pen: .hair)
            x += w + 8
            rowH = max(rowH, h)
        }
        flush()
        return sheets
    }

    // MARK: Спецификации (ГОСТ 21.110: Поз. | Наименование и техническая характеристика | Тип, марка | Код | Завод | Ед. | Кол. | Масса | Прим.)

    /// Графы спецификации: СПДС — форма 1 ГОСТ 21.110 во всю ширину поля (код, поставщик и масса — пустые: их нет в модели);
    /// ISO, США, КНР — позиция, наименование, тип, ед., кол., примечание.
    func specColumns(width: Double) -> [Column] {
        if std.kind == .spds {
            return [Column(title: std.t("Поз."), width: 20, align: .center), Column(title: std.t("Наименование и техническая характеристика"), width: max(90, width - 265)),
                    Column(title: std.t("Тип, марка, обозначение документа, опросного листа"), width: 60), Column(title: std.t("Код продукции"), width: 35, align: .center),
                    Column(title: std.t("Поставщик"), width: 45), Column(title: std.t("Ед. измерения"), width: 20, align: .center),
                    Column(title: std.t("Кол."), width: 20, align: .center), Column(title: std.t("Масса 1 ед., кг"), width: 25, align: .center),
                    Column(title: std.t("Примечание"), width: 40)]
        }
        return [Column(title: std.t("Поз."), width: 15, align: .center), Column(title: std.t("Наименование и техническая характеристика"), width: max(90, width - 165)),
                Column(title: std.t("Тип, марка, обозначение документа"), width: 60), Column(title: std.t("Ед. изм."), width: 18, align: .center),
                Column(title: std.t("Кол."), width: 22, align: .center), Column(title: std.t("Примечание"), width: 50)]
    }

    /// Строка спецификации под графы стандарта: [поз., наименование, тип, ед., кол., примечание].
    func specRow(_ r: [String]) -> [String] {
        guard std.kind == .spds, r.count == 6 else { return r }
        return [r[0], r[1], r[2], "", "", r[3], r[4], "", r[5]]
    }

    /// Строки спецификации раздела из модели: части раздела (электрика и слаботочка), группы («Кабель», «Щит»…), позиции.
    func specRows(_ section: String) -> [[String]] {
        guard let src = project.engineering else { return [] }
        let lines = src.spec(section)
        var rows: [[String]] = []
        let parts = Set(lines.map(\.part))
        var part = "", group = ""
        var pos = 0
        for line in lines {
            if parts.count > 1 && line.part != part {
                part = line.part
                group = ""
                rows.append(["", std.caps(std.t(part)), "", "", "", ""])
            }
            if line.group != group {
                group = line.group
                rows.append(["", std.t(group) + ":", "", "", "", ""])
            }
            pos += 1
            let q = line.quantity
            let quantity = abs(q - q.rounded()) < 1e-6 ? "\(Int(q.rounded()))" : std.decimal(q, 1)
            rows.append(["\(pos)", std.t(line.name), std.data(line.variant), std.t(line.unit), quantity, line.note.isEmpty ? "" : std.t(line.note)])
        }
        return rows
    }

    func pathLength(_ r: DrawingMEPRun) -> Double {
        var total = 0.0
        for i in 0..<max(0, r.path.count - 1) {
            let a = r.path[i], b = r.path[i + 1]
            let dx = a.0.x - b.0.x, dy = a.0.y - b.0.y, dz = a.1 - b.1
            total += (dx * dx + dy * dy + dz * dz).squareRoot()
        }
        return total
    }
}
