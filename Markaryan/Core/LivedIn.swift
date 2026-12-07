import Foundation

// MARK: - «Обжитой» дом: мелочи на мебели — книги, подушки, плед, ваза, миска, растение, полотенца, лампа, картина.
// Только Foundation — проверяется тестами (Tests/DemoVilla). Предметы ставятся детерминированно (одно и то же зерно —
// одни и те же предметы), только на верх мебели (с отступом 5 см от края) или на стену над диваном и кроватью, и
// никогда — на пол, где ходят. 3D строит их примитивами (`Room3DBuilder.scene(…, livedIn: true)`), а ИИ лишь делает их
// настоящими: геометрия кадра не меняется.
//
// Координаты — метры плана (x вправо, y вниз), как у мебели концепции. `base` — высота низа предмета над полом сцены
// (мебель в 3D стоит на 2 см выше пола — это учтено). `rotation` — градусы по часовой, как у `DesignFurniture`:
// локальная ширина — вдоль оси x предмета, глубина — вдоль его оси y («лицом» к +y).

struct LivedInItem: Equatable {
    enum Kind: String { case books, cushion, blanket, vase, bowl, plant, towel, frame, lamp, tray }
    let kind: Kind
    let x: Double
    let y: Double
    let base: Double
    let width: Double
    let depth: Double
    let height: Double
    let rotation: Double
    /// Цвет #RRGGBB.
    let color: String
}

enum LivedIn {
    /// Насколько мебель в 3D стоит выше пола сцены, м.
    static let lift = 0.02
    /// Не больше стольких мелочей в одной комнате.
    static let perRoom = 14
    /// Отступ от края мебели, м.
    static let inset = 0.05
    /// Перед дверью или проёмом — свободно на столько, м.
    static let doorClear = 0.9

    // MARK: Зерно

    /// Зерно комнаты: FNV‑1a от id плана (id не меняется при раскладке квартиры и при перестановке комнат).
    static func seed(for plan: FloorPlan) -> UInt64 {
        fnv(plan.id.uuidString)
    }

    static func fnv(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return hash
    }

    /// Повторяемый генератор (splitmix64).
    struct Dice {
        var state: UInt64
        init(_ seed: UInt64) { state = seed }
        mutating func next() -> Double {
            state = state &+ 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            z = z ^ (z >> 31)
            return Double(z >> 11) / Double(1 << 53)
        }
        mutating func pick<T>(_ list: [T]) -> T { list[min(list.count - 1, Int(next() * Double(list.count)))] }
        mutating func range(_ low: Double, _ high: Double) -> Double { low + (high - low) * next() }
    }

    // MARK: Мебель: что это и где у неё верх (так же, как её строит 3D)

    /// Открытый стеллаж или книжный шкаф: 3D рисует полки, на них ставятся книги.
    static func isOpenShelving(_ name: String) -> Bool {
        let n = name.lowercased()
        return n.contains("стеллаж") || n.contains("книжн") || n.contains("bookcase") || n.contains("shelving")
    }

    /// Верх каждой полки открытого стеллажа (низ полки — 2,5 см ниже), м от низа стеллажа. Последняя — верхняя крышка.
    static func shelves(height: Double) -> [Double] {
        let count = max(2, Int(((height - 0.05) / 0.38).rounded()))
        let pitch = (height - 0.025) / Double(count)
        return (0...count).map { min(height, Double($0) * pitch + 0.025) }
    }

    /// Высота и низ шкафа или тумбы — как у модели «storage» в 3D (название, высота концепции, потолок).
    static func storage(_ item: DesignFurniture, ceiling: Double) -> (base: Double, height: Double) {
        let lower = item.name.lowercased()
        let wallHung = lower.contains("навесн") || lower.contains("подвесн")
        let byName: Double = lower.contains("прикроват") ? 0.55 : (lower.contains("тумб") || lower.contains("комод") ? 0.85
            : (lower.contains("обувниц") ? 1.0 : (lower.contains("консол") ? 0.8 : (lower.contains("банкетк") || lower.contains("пуф") ? 0.45
            : (lower.contains("полк") ? 0.4 : (lower.contains("пенал") ? 1.6 : (lower.contains("стеллаж") ? 2.0 : 2.2)))))))
        let height = item.height.map { min(max($0, 0.2), max(0.4, ceiling - 0.1)) } ?? byName
        let base: Double = wallHung || lower.contains("полк") ? 1.3 : (lower.contains("пенал") ? 0.25 : 0)
        return (base, height)
    }

    /// Высота столешницы стола — как у модели «table»/«desk» в 3D.
    static func tableSurface(_ item: DesignFurniture) -> Double {
        let lower = item.name.lowercased()
        if lower.contains("журнальн") || lower.contains("кофейн") || lower.contains("coffee") { return 0.45 }
        if lower.contains("барн") { return 1.05 }
        if let given = item.height, given >= 0.3, given <= 1.15 { return given }
        return 0.74
    }

    private static func isArmchair(_ item: DesignFurniture) -> Bool {
        let lower = item.name.lowercased()
        return item.model == "chair" && lower.contains("кресл") && !lower.contains("офисн") && !lower.contains("компьютерн") && !lower.contains("рабоч")
            && !lower.contains("мешок")
    }

    // MARK: Предметы

    /// Мелочи комнаты. `furniture` — мебель в координатах плана (как её рисует 3D, `placed(in:)`).
    static func items(plan: FloorPlan, furniture: [DesignFurniture], seed: UInt64) -> [LivedInItem] {
        let proposal = plan.proposals.last
        let room = RoomKind.detect(plan: plan, proposal: proposal)
        // Склады, гаражи и магазины — без домашних мелочей.
        guard ![RoomKind.garage, .warehouse, .shop].contains(room) else { return [] }
        var dice = Dice(seed ^ 0x5EED_11FE)
        let palette = (proposal?.palette ?? []).filter { $0.hasPrefix("#") && $0.count == 7 }
        let accent = palette.count > 3 ? palette[3] : (palette.last ?? "#C97A4A")
        let soft = palette.count > 1 ? palette[1] : "#D8D2C8"
        let books = ["#7A4E3A", "#3F5A6B", "#C9B79C", "#5E6B4E", "#9C3E33", "#E3DCCF", "#2F3134", "#B98B5E", "#8A8F7A"]
        let ceramics = ["#ECE7DE", "#D9D2C5", "#5C6F68", "#B8A58C", "#2F3134"]
        let ceiling = max(2.2, min(plan.ceilingHeight, 8))
        var out: [LivedInItem] = []

        /// Точка в осях предмета: `lx` — вдоль ширины, `ly` — к лицу (+) или к спинке (−).
        func at(_ f: DesignFurniture, _ lx: Double, _ ly: Double) -> PlanPoint {
            let angle = f.rotation * .pi / 180, c = cos(angle), s = sin(angle)
            return PlanPoint(x: f.x + lx * c - ly * s, y: f.y + lx * s + ly * c)
        }
        /// Предмет на мебели `f`: центр в её осях, размеры не выходят за край с отступом.
        func put(_ kind: LivedInItem.Kind, on f: DesignFurniture, lx: Double, ly: Double, base: Double, width: Double, depth: Double,
                 height: Double, color: String, turn: Double = 0, margin: Double = LivedIn.inset) {
            let halfW = f.width / 2 - margin, halfD = f.depth / 2 - margin
            guard halfW > 0.02, halfD > 0.02 else { return }
            let w = min(width, halfW * 2), d = min(depth, halfD * 2)
            let x = max(-halfW + w / 2, min(halfW - w / 2, lx)), y = max(-halfD + d / 2, min(halfD - d / 2, ly))
            let p = at(f, x, y)
            out.append(LivedInItem(kind: kind, x: p.x, y: p.y, base: base, width: w, depth: d, height: height,
                                   rotation: f.rotation + turn, color: color))
        }

        let usable = furniture.filter { $0.asset == nil && ($0.elevation ?? 0) < 0.01 }
        for f in usable {
            let lower = f.name.lowercased()
            let w = f.width, d = f.depth
            switch f.model {
            case "sofa":
                // Подушки — к спинке на сиденье, справа (слева уже лежит подушка модели); плед — на краю сиденья.
                let seat = 0.54 + lift
                let count = w >= 2.6 ? 3 : (w >= 1.6 ? 2 : 1)
                for k in 0..<count {
                    let x = w / 2 - 0.45 - Double(k) * 0.47
                    guard x > -w / 2 + 0.9 || k == 0 else { break }
                    put(.cushion, on: f, lx: x, ly: -d / 2 + 0.28, base: seat, width: 0.42, depth: 0.14, height: 0.4,
                        color: k == 1 ? soft : accent, turn: dice.range(-6, 6))
                }
                if w >= 1.4 {
                    put(.blanket, on: f, lx: w / 2 - 0.53, ly: d * 0.12 + 0.06, base: seat, width: 0.6, depth: 0.55, height: 0.035,
                        color: dice.pick(["#D9D1C4", "#8C8478", "#B9A48A", "#6F7A72"]), turn: dice.range(-8, 8))
                }
            case "bed":
                // Две декоративные подушки перед подушками для сна, плед поперёк изножья.
                let mattress = 0.52 + lift, duvet = 0.58 + lift
                if w >= 1.2 {
                    for side in [-1.0, 1.0] {
                        put(.cushion, on: f, lx: side * w / 5, ly: -d / 2 + 0.52, base: mattress, width: 0.45, depth: 0.15, height: 0.38,
                            color: side < 0 ? accent : soft, turn: side * 4)
                    }
                } else {
                    put(.cushion, on: f, lx: 0, ly: -d / 2 + 0.52, base: mattress, width: 0.42, depth: 0.15, height: 0.36, color: accent)
                }
                put(.blanket, on: f, lx: 0, ly: d / 2 - 0.35, base: duvet, width: w - 0.04, depth: 0.5, height: 0.03,
                    color: dice.pick(["#B9A48A", "#8C8478", "#C97A4A", "#6F7A72"]))
            case "chair" where isArmchair(f):
                put(.cushion, on: f, lx: 0, ly: -d / 2 + 0.26, base: 0.5 + lift, width: min(0.38, w - 0.32), depth: 0.13, height: 0.34,
                    color: soft, turn: dice.range(-8, 8))
            case "table", "desk":
                let top = tableSurface(f) + 0.02 + lift
                let coffee = lower.contains("журнальн") || lower.contains("кофейн") || lower.contains("coffee")
                if f.model == "desk" || lower.contains("рабоч") || lower.contains("письмен") {
                    put(.books, on: f, lx: -w / 2 + 0.2, ly: -d / 2 + 0.16, base: top, width: 0.24, depth: 0.18, height: 0.09, color: dice.pick(books))
                    put(.lamp, on: f, lx: w / 2 - 0.18, ly: -d / 2 + 0.16, base: top, width: 0.2, depth: 0.2, height: 0.42, color: "#2F3134")
                } else if coffee {
                    put(.books, on: f, lx: -w * 0.22, ly: 0, base: top, width: 0.26, depth: 0.2, height: 0.08, color: dice.pick(books), turn: dice.range(-12, 12))
                    put(.tray, on: f, lx: w * 0.2, ly: 0, base: top, width: 0.4, depth: 0.28, height: 0.03, color: "#6B4B33")
                    put(.vase, on: f, lx: w * 0.2, ly: 0, base: top + 0.03, width: 0.11, depth: 0.11, height: 0.2, color: dice.pick(ceramics))
                } else if lower.contains("барн") {
                    put(.bowl, on: f, lx: 0, ly: 0, base: top, width: 0.28, depth: 0.28, height: 0.11, color: "#ECE7DE")
                } else {
                    // Обеденный стол: миска с фруктами посередине, у длинного — ещё ваза с веточками.
                    put(.bowl, on: f, lx: w >= 1.6 ? -0.25 : 0, ly: 0, base: top, width: 0.32, depth: 0.32, height: 0.12, color: dice.pick(["#ECE7DE", "#D9D2C5", "#5C6F68"]))
                    if w >= 1.6 {
                        put(.vase, on: f, lx: 0.3, ly: 0.02, base: top, width: 0.13, depth: 0.13, height: 0.32, color: dice.pick(ceramics))
                    }
                }
            case "storage":
                let size = storage(f, ceiling: ceiling)
                let top = size.base + size.height + lift
                if isOpenShelving(f.name), size.height >= 1.0, size.base < 0.05 {
                    // Открытые полки: ряды книг, на одной полке — ваза или растение.
                    let levels = shelves(height: size.height)
                    let rows = Array(levels.dropLast())
                    let clearHeight = levels.count > 1 ? levels[1] - levels[0] - 0.025 : 0.3
                    let bookDepth = min(d - 0.06, 0.22)
                    let backY = -d / 2 + 0.015 + 0.01 + bookDepth / 2
                    var placed = 0
                    for (k, level) in rows.enumerated() where placed < 6 && level < 2.1 {
                        // Самую нижнюю полку у пола и каждую третью оставляем свободнее.
                        if k == 0 && rows.count > 3 { continue }
                        let span = w - 0.08
                        let share = dice.range(0.35, 0.62)
                        let rowWidth = span * share
                        let left = dice.next() < 0.5
                        let rowX = left ? -span / 2 + rowWidth / 2 : span / 2 - rowWidth / 2
                        put(.books, on: f, lx: rowX, ly: backY, base: level + lift, width: rowWidth, depth: bookDepth,
                            height: min(clearHeight - 0.04, dice.range(0.2, 0.28)), color: dice.pick(books))
                        placed += 1
                        let free = span - rowWidth
                        if free > 0.35, placed < 6, k % 2 == 1 {
                            let ox = left ? span / 2 - free / 2 : -span / 2 + free / 2
                            let plant = room != .kids && dice.next() < 0.4
                            put(plant ? .plant : .vase, on: f, lx: ox, ly: backY, base: level + lift, width: 0.14, depth: 0.14,
                                height: min(clearHeight - 0.05, plant ? 0.26 : 0.22), color: plant ? "#4E6B3A" : dice.pick(ceramics))
                            placed += 1
                        }
                    }
                } else if size.base < 0.05, top < 1.35 {
                    if lower.contains("прикроват") {
                        // Узкая тумба — только лампа; широкая — лампа и книга рядом.
                        let wide = w >= 0.6
                        put(.lamp, on: f, lx: wide ? -w / 2 + 0.16 : 0, ly: -0.02, base: top, width: 0.22, depth: 0.22, height: 0.45, color: "#E9E1D3")
                        if wide {
                            put(.books, on: f, lx: w / 2 - 0.16, ly: 0.02, base: top, width: 0.2, depth: 0.15, height: 0.06, color: dice.pick(books), turn: dice.range(-10, 10))
                        }
                    } else if lower.contains("остров") {
                        put(.bowl, on: f, lx: -w * 0.18, ly: 0, base: top, width: 0.32, depth: 0.32, height: 0.12, color: "#ECE7DE")
                        put(.tray, on: f, lx: w * 0.22, ly: 0.05, base: top, width: 0.42, depth: 0.3, height: 0.025, color: "#6B4B33")
                    } else if room == .bathroom {
                        put(.towel, on: f, lx: w / 2 - 0.2, ly: 0, base: top, width: 0.3, depth: 0.22, height: 0.12, color: "#F2EFEA")
                    } else if w >= 0.6 {
                        // Комод, тумба, консоль: ваза и стопка книг.
                        put(.vase, on: f, lx: -w / 2 + 0.16, ly: -d / 2 + 0.14, base: top, width: 0.14, depth: 0.14, height: 0.3, color: dice.pick(ceramics))
                        put(.books, on: f, lx: w / 2 - 0.2, ly: 0, base: top, width: 0.24, depth: 0.18, height: 0.08, color: dice.pick(books), turn: dice.range(-10, 10))
                    }
                }
            case "kitchen":
                // На столешнице: доска‑поднос у края и травы в горшке у другого (мойка и варочная — посередине).
                let counter = 0.9 + lift
                if w >= 1.2 {
                    put(.tray, on: f, lx: -w / 2 + 0.3, ly: 0.06, base: counter, width: 0.4, depth: 0.28, height: 0.025, color: "#8A6A4A", turn: dice.range(-8, 8))
                    put(.plant, on: f, lx: w / 2 - 0.22, ly: 0.02, base: counter, width: 0.14, depth: 0.14, height: 0.24, color: "#4E6B3A")
                }
            case "sink":
                // Тумба с раковиной: полотенце — сбоку от чаши, если есть место.
                let basin = min(w * 0.62, 0.55) / 2
                if w / 2 - basin >= 0.2 {
                    put(.towel, on: f, lx: (basin + w / 2) / 2, ly: 0, base: 0.86 + lift, width: min(0.26, w / 2 - basin - 0.04), depth: 0.2,
                        height: 0.09, color: dice.pick(["#F2EFEA", "#C9D3D6", "#D9D1C4"]))
                }
            case "towel":
                // Полотенцесушитель: полотенце висит на перекладинах.
                put(.towel, on: f, lx: 0, ly: 0, base: 1.0 + lift, width: max(0.2, w - 0.12), depth: 0.04, height: 0.48,
                    color: dice.pick(["#F2EFEA", "#C9D3D6", "#D9D1C4"]), margin: 0.01)
            case "tv":
                // Тумба под ТВ: ваза или растение у края (экран — у задней кромки).
                let stand = max(w, 1.2)
                if stand >= 1.2 {
                    put(dice.next() < 0.5 ? .plant : .vase, on: f, lx: min(w, stand) / 2 - 0.16, ly: d / 2 - 0.15, base: 0.45 + lift,
                        width: 0.14, depth: 0.14, height: 0.26, color: dice.next() < 0.5 ? "#4E6B3A" : dice.pick(ceramics))
                }
            default:
                break
            }
        }

        // Картина над диваном или кроватью, если они стоят спинкой к глухой стене (без окна и двери) от 1,4 м.
        let outline = plan.outline
        let openings = plan.segments.filter { $0.kind != .wall }
        for f in usable where (f.model == "sofa" || f.model == "bed") && out.filter({ $0.kind == .frame }).count < 2 {
            let angle = f.rotation * .pi / 180
            let axisX = PlanPoint(x: cos(angle), y: sin(angle)), axisY = PlanPoint(x: -sin(angle), y: cos(angle))
            let back = PlanPoint(x: f.x, y: f.y) - axisY * (f.depth / 2)
            guard outline.count >= 3 else { break }
            var wall: (a: PlanPoint, u: PlanPoint, length: Double)?
            for i in outline.indices {
                let a = outline[i], b = outline[(i + 1) % outline.count]
                let length = a.distance(to: b)
                guard length >= 1.4 else { continue }
                let u = (b - a) * (1 / length)
                guard abs(u.cross(axisX)) < 0.08 else { continue }
                if PlanMath.distance(back, toSegment: a, b) <= 0.3 { wall = (a, u, length); break }
            }
            guard let wall else { continue }
            let along = (back - wall.a).dot(wall.u)
            let printWidth = min(1.0, max(0.5, f.width * 0.45))
            let low = along - printWidth / 2, high = along + printWidth / 2
            guard low > 0.2, high < wall.length - 0.2 else { continue }
            let blocked = openings.contains { s in
                let s0 = s.start - wall.a, s1 = s.end - wall.a
                guard abs(s0.cross(wall.u)) < 0.15, abs(s1.cross(wall.u)) < 0.15 else { return false }
                let lo = min(s0.dot(wall.u), s1.dot(wall.u)), hi = max(s0.dot(wall.u), s1.dot(wall.u))
                return hi > low - 0.15 && lo < high + 0.15
            }
            guard !blocked else { continue }
            let onWall = wall.a + wall.u * along
            let center = onWall + axisY * 0.025
            let base = f.model == "sofa" ? 1.25 : 1.35
            let height = f.model == "sofa" ? 0.62 : 0.52
            guard base + height <= ceiling - 0.25 else { continue }
            out.append(LivedInItem(kind: .frame, x: center.x, y: center.y, base: base, width: printWidth, depth: 0.03, height: height,
                                   rotation: f.rotation, color: dice.pick(["#2F3134", "#B98B5E", "#E9E4DA"])))
        }

        // Ничего вне комнаты и перед дверями и проёмами (там ходят).
        let doors = plan.doors
        let kept = out.filter { item in
            let p = PlanPoint(x: item.x, y: item.y)
            guard plan.contains(p) else { return false }
            return !doors.contains { door in
                let length = door.length
                guard length > 0.05 else { return false }
                let m = (door.start + door.end) * 0.5, u = (door.end - door.start) * (1 / length)
                var n = PlanPoint(x: -u.y, y: u.x)
                if !plan.contains(m + n * 0.3) { n = n * -1 }
                let along = (p - m).dot(u), depth = (p - m).dot(n)
                return abs(along) <= length / 2 + 0.1 && depth >= -0.05 && depth <= doorClear
            }
        }
        return Array(kept.prefix(perRoom))
    }
}
