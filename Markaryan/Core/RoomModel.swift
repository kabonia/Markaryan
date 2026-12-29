import Foundation

// MARK: - «3D‑модель как есть»: цветная модель комнаты по слоям
// Комната (стены, пол, потолок) — ровно по плану, с фотографией с кадров. Всё остальное — сеткой лидара по слоям:
// части здания (выступы, ниши, балки, батареи), мебель, техника, сантехника и «остальное». Людей и следы движения не берём вовсе.
// Только стандартная библиотека (без simd/ARKit): считается и проверяется тестом где угодно.
// Координаты комнаты: x и z — как x и y плана, y — вверх от пола. Матрицы — 16 чисел по столбцам, камера смотрит в −z.

/// Кадр съёмки: камера, глубина лидара и маска людей. Сама картинка грузится по номеру кадра — в памяти их держать не нужно.
struct RoomModelView {
    /// Размер цветной картинки и оптика для неё, в пикселях.
    var width: Int
    var height: Int
    var fx: Float
    var fy: Float
    var cx: Float
    var cy: Float
    var cameraToWorld: [Float]
    /// Глубина лидара, м (0 — нет данных); пусто — глубины нет.
    var depthWidth = 0
    var depthHeight = 0
    var depth: [Float] = []
    /// Люди и животные в кадре: ≥ 128 — человек. Пусто — никого не искали.
    var maskWidth = 0
    var maskHeight = 0
    var mask: [UInt8] = []
}

/// Картинка кадра: RGBA по строкам сверху вниз.
struct RoomModelImage {
    var width: Int
    var height: Int
    var rgba: [UInt8]
}

struct RoomModelWall {
    var a: SIMD2<Float>
    var b: SIMD2<Float>
    var height: Float
}

/// Дверь, окно или проём без двери: отрезок по плану и высоты низа и верха от пола.
struct RoomModelOpening {
    enum Kind { case door, window, opening }
    var kind: Kind
    var a: SIMD2<Float>
    var b: SIMD2<Float>
    var bottom: Float
    var top: Float
}

/// Предмет, который узнал RoomPlan (или колонна плана): коробка в координатах комнаты.
struct RoomModelBox {
    var layer: RoomModelItem.Layer
    var name: String
    /// Середина коробки (y — от пола).
    var center: SIMD3<Float>
    /// Ширина (вдоль своей оси x), высота, глубина.
    var size: SIMD3<Float>
    /// Поворот вокруг вертикали, радианы: своя ось x = (cos, 0, sin).
    var rotation: Float = 0
}

/// Комната по плану: по ней режется и раскладывается сетка лидара.
struct RoomModelRoom {
    /// Контур пола (x, z).
    var polygon: [SIMD2<Float>]
    var height: Float
    var walls: [RoomModelWall]
    var openings: [RoomModelOpening] = []
    var boxes: [RoomModelBox] = []
    /// Мир (ARKit) → комната.
    var worldToRoom: [Float] = LidarMesher.identity
}

/// Стена, пол или потолок: ровная плоскость по плану с фотографией.
struct RoomModelSurface {
    enum Kind: String, Codable { case floor, ceiling, wall }
    var kind: Kind
    /// Номер стены по плану (у пола и потолка — 0).
    var index = 0
    /// Левый верхний угол текстуры, оси и размер в метрах: точка (s, t) = origin + u·s + v·t. Всегда u × v = −normal.
    var origin: SIMD3<Float>
    var u: SIMD3<Float>
    var v: SIMD3<Float>
    var width: Float
    var height: Float
    /// В комнату.
    var normal: SIMD3<Float>
    /// Сплошные куски стены (s0, t0, s1, t1), м: вся стена без ниш и проёмов. У пола и потолка пусто — берётся контур.
    var quads: [SIMD4<Float>] = []
    /// Контур пола или потолка в (s, t).
    var outline: [SIMD2<Float>] = []
    var textureWidth = 0
    var textureHeight = 0
    /// RGB по строкам сверху вниз: строка — t, столбец — s.
    var rgb: [UInt8] = []
    /// Доля поверхности, снятая в цвете (остальное дорисовано по соседним местам).
    var seen: Float = 0

    func point(_ s: Float, _ t: Float) -> SIMD3<Float> { origin + u * s + v * t }

    /// Треугольники поверхности лицом в комнату: точки, координаты текстуры (0…1) и номера.
    func mesh() -> (positions: [SIMD3<Float>], uvs: [SIMD2<Float>], indices: [UInt32]) {
        var positions: [SIMD3<Float>] = [], uvs: [SIMD2<Float>] = [], indices: [UInt32] = []
        let w = max(width, 1e-6), h = max(height, 1e-6)
        if !quads.isEmpty {
            for q in quads {
                let base = UInt32(positions.count)
                // Глядя из комнаты: u — вправо, v — вниз. Против часовой: левый верх → левый низ → правый низ → правый верх.
                for (s, t) in [(q.x, q.y), (q.x, q.w), (q.z, q.w), (q.z, q.y)] {
                    positions.append(point(s, t)); uvs.append(SIMD2(s / w, t / h))
                }
                indices += [base, base + 1, base + 2, base, base + 2, base + 3]
            }
        } else if outline.count >= 3 {
            for p in outline { positions.append(point(p.x, p.y)); uvs.append(SIMD2(p.x / w, p.y / h)) }
            for t in RoomModelGeometry.triangulate(outline) { indices += [UInt32(t.x), UInt32(t.y), UInt32(t.z)] }
        }
        return (positions, uvs, indices)
    }
}

/// Предмет или часть здания, снятые сеткой лидара.
struct RoomModelItem {
    /// Слой: части здания показаны всегда, остальные включаются и выключаются.
    enum Layer: String, Codable, CaseIterable { case structure, furniture, appliance, plumbing, other }
    var id: Int
    var layer: Layer
    /// Что это: «Диван», «Холодильник». Пусто — не опознано.
    var name = ""
    var mesh = LidarMesh()
    var min = SIMD3<Float>(0, 0, 0)
    var max = SIMD3<Float>(0, 0, 0)
    /// Лежит на этом предмете: скрывается вместе с ним.
    var parent: Int? = nil
}

/// Место на стене, полу или потолке, которое не попало в кадр (или его закрыл человек): его стоит доснять.
struct RoomModelGap: Codable, Equatable {
    enum Reason: String, Codable { case unseen, person }
    var surface: Int
    var reason: Reason
    var x: Float
    var y: Float
    var z: Float
    /// м².
    var area: Float
}

struct RoomModelStats: Codable, Equatable {
    /// Доля стен, пола и потолка, снятая в цвете.
    var seen: Float = 0
    /// Сколько треугольников сетки убрано: люди и следы движения.
    var people = 0
    var ghosts = 0
    /// Треугольников в предметах и частях здания.
    var triangles = 0
    var gaps: [RoomModelGap] = []
}

struct RoomModel {
    var height: Float = 0
    var surfaces: [RoomModelSurface] = []
    var items: [RoomModelItem] = []
    var stats = RoomModelStats()

    func count(_ layer: RoomModelItem.Layer) -> Int { items.filter { $0.layer == layer }.count }
}

// MARK: - Сверка с рулеткой: план растянут по горизонтали — модель растягивается вместе с ним

extension RoomModelRoom {
    /// Комната, растянутая по горизонтали в `factor` раз вокруг точки плана `c` (высоты не меняются). Сверка с рулеткой
    /// растягивает план — а сетка лидара осталась в масштабе скана: комната для сборки сжимается обратно (1 / factor).
    func scaled(_ factor: Float, around c: SIMD2<Float>) -> RoomModelRoom {
        func flat(_ p: SIMD2<Float>) -> SIMD2<Float> { c + (p - c) * factor }
        var room = self
        room.polygon = polygon.map(flat)
        room.walls = walls.map { RoomModelWall(a: flat($0.a), b: flat($0.b), height: $0.height) }
        room.openings = openings.map { var o = $0; o.a = flat($0.a); o.b = flat($0.b); return o }
        room.boxes = boxes.map { box in
            var b = box
            let p = flat(SIMD2(box.center.x, box.center.z))
            b.center = SIMD3(p.x, box.center.y, p.y)
            b.size = SIMD3(box.size.x * factor, box.size.y, box.size.z * factor)
            return b
        }
        return room
    }
}

extension RoomModel {
    /// Готовая модель, растянутая по горизонтали в `factor` раз вокруг точки плана `c`: встаёт на план после сверки с рулеткой.
    func scaled(_ factor: Float, around c: SIMD2<Float>) -> RoomModel {
        guard abs(factor - 1) > 1e-6 else { return self }
        func point(_ p: SIMD3<Float>) -> SIMD3<Float> { SIMD3(c.x + (p.x - c.x) * factor, p.y, c.y + (p.z - c.y) * factor) }
        func stretch(_ axis: SIMD3<Float>) -> (axis: SIMD3<Float>, by: Float) {
            let moved = SIMD3(axis.x * factor, axis.y, axis.z * factor)
            let length = RoomModelGeometry.length(moved)
            return length > 1e-6 ? (moved / length, length) : (axis, 1)
        }
        var model = self
        model.surfaces = surfaces.map { surface in
            var s = surface
            let u = stretch(surface.u), v = stretch(surface.v)
            s.origin = point(surface.origin)
            s.u = u.axis; s.v = v.axis
            s.width = surface.width * u.by; s.height = surface.height * v.by
            s.quads = surface.quads.map { SIMD4($0.x * u.by, $0.y * v.by, $0.z * u.by, $0.w * v.by) }
            s.outline = surface.outline.map { SIMD2($0.x * u.by, $0.y * v.by) }
            return s
        }
        model.items = items.map { item in
            var i = item
            i.mesh.positions = item.mesh.positions.map(point)
            i.min = point(item.min); i.max = point(item.max)
            return i
        }
        model.stats.gaps = stats.gaps.map { gap in
            var g = gap
            let p = point(SIMD3(gap.x, gap.y, gap.z))
            g.x = p.x; g.z = p.z
            return g
        }
        return model
    }
}

// MARK: - Геометрия на плоскости

enum RoomModelGeometry {
    static func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float { (a * b).sum() }
    static func cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> { LidarMesher.cross(a, b) }
    static func length(_ a: SIMD3<Float>) -> Float { (a * a).sum().squareRoot() }
    static func normalized(_ a: SIMD3<Float>) -> SIMD3<Float> {
        let l = length(a)
        return l > 1e-12 ? a / l : SIMD3(0, 1, 0)
    }

    /// Произведение матриц 4 × 4 (по столбцам): сначала b, потом a.
    static func multiply(_ a: [Float], _ b: [Float]) -> [Float] {
        var r = [Float](repeating: 0, count: 16)
        for c in 0..<4 { for row in 0..<4 {
            var sum: Float = 0
            for k in 0..<4 { sum += a[k * 4 + row] * b[c * 4 + k] }
            r[c * 4 + row] = sum
        } }
        return r
    }

    /// Мир → комната: поворот вокруг вертикали на −rotation после сдвига на (−x, −floor, −z).
    /// `x, z, rotation` — где комната стоит в координатах скана (как PlanPlacement), `floor` — высота пола в мире.
    static func worldToRoom(x: Float, z: Float, rotation: Float, floor: Float) -> [Float] {
        let c = cos(rotation), s = sin(rotation)
        // план = R(−rotation)·(скан − сдвиг): X = c·dx + s·dz, Z = −s·dx + c·dz.
        var m = LidarMesher.identity
        m[0] = c; m[2] = -s
        m[8] = s; m[10] = c
        m[12] = -(c * x + s * z)
        m[13] = -floor
        m[14] = -(-s * x + c * z)
        return m
    }

    static func area(_ polygon: [SIMD2<Float>]) -> Float {
        guard polygon.count >= 3 else { return 0 }
        var sum: Float = 0
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i + 1) % polygon.count]
            sum += a.x * b.y - b.x * a.y
        }
        return sum / 2
    }

    static func contains(_ polygon: [SIMD2<Float>], _ p: SIMD2<Float>) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let a = polygon[i], b = polygon[j]
            if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            j = i
        }
        return inside
    }

    static func distance(_ p: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
        let ab = b - a, ap = p - a
        let l2 = (ab * ab).sum()
        let k = l2 > 1e-12 ? Swift.max(0, Swift.min(1, (ap * ab).sum() / l2)) : 0
        let d = ap - ab * k
        return (d * d).sum().squareRoot()
    }

    /// Точка внутри контура или не дальше `margin` от его края.
    static func contains(_ polygon: [SIMD2<Float>], _ p: SIMD2<Float>, margin: Float) -> Bool {
        if contains(polygon, p) { return true }
        guard margin > 0 else { return false }
        for i in polygon.indices where distance(p, polygon[i], polygon[(i + 1) % polygon.count]) <= margin { return true }
        return false
    }

    /// Треугольники простого многоугольника («отрезание ушей»). Обход треугольников — как у u × v = −normal:
    /// глядя со стороны нормали (s вправо, t вниз) — против часовой.
    static func triangulate(_ polygon: [SIMD2<Float>]) -> [SIMD3<Int>] {
        let n = polygon.count
        guard n >= 3 else { return [] }
        // На экране (t вниз) «против часовой» = отрицательная площадь в обычных осях (t вверх) наоборот: приводим обход к area > 0 в (s, t).
        var order = Array(0..<n)
        if area(polygon) < 0 { order.reverse() }
        func cross2(_ o: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x) }
        func inside(_ p: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>) -> Bool {
            cross2(a, b, p) >= -1e-7 && cross2(b, c, p) >= -1e-7 && cross2(c, a, p) >= -1e-7
        }
        var result: [SIMD3<Int>] = []
        var guardCount = 0
        while order.count > 3, guardCount < n * n {
            guardCount += 1
            var cut = false
            for i in order.indices {
                let ia = order[(i + order.count - 1) % order.count], ib = order[i], ic = order[(i + 1) % order.count]
                let a = polygon[ia], b = polygon[ib], c = polygon[ic]
                guard cross2(a, b, c) > 1e-9 else { continue }
                var free = true
                for k in order where k != ia && k != ib && k != ic {
                    if inside(polygon[k], a, b, c) { free = false; break }
                }
                guard free else { continue }
                // (s, t) с t вниз: area > 0 — это по часовой на экране; лицом к нормали нужен обратный порядок.
                result.append(SIMD3(ia, ic, ib))
                order.remove(at: i)
                cut = true
                break
            }
            if !cut {
                // Вырожденный контур (точки на одной прямой): убираем самую «плоскую» вершину.
                var flat = 0
                var least = Float.greatestFiniteMagnitude
                for i in order.indices {
                    let a = polygon[order[(i + order.count - 1) % order.count]], b = polygon[order[i]], c = polygon[order[(i + 1) % order.count]]
                    let value = abs(cross2(a, b, c))
                    if value < least { least = value; flat = i }
                }
                order.remove(at: flat)
            }
        }
        if order.count == 3 { result.append(SIMD3(order[0], order[2], order[1])) }
        return result
    }
}

// MARK: - Живое покрытие: что уже снято в цвете и куда смотреть дальше

/// Сколько стен, пола и потолка уже попало в кадры — считается прямо во время съёмки (сотни клеток × десятки кадров).
/// Клетка снята, если хоть в одном кадре видна прямо и ничем не закрыта. Клетка, которую в упор закрывает предмет
/// (шкаф у стены), снять нельзя — она не считается пропуском. Клетка, которую закрывал человек, — пропуск с пометкой.
struct RoomModelCoverage {
    enum Hint: String { case ceiling, floor, wallLeft, wallRight, wallBehind, wallAhead }

    /// Клетка, которую стоит доснять: середина, оси и половины сторон (в координатах комнаты).
    struct Cell {
        var center: SIMD3<Float>
        var u: SIMD3<Float>
        var v: SIMD3<Float>
        var normal: SIMD3<Float>
        var half: SIMD2<Float>
        /// В кадре на этом месте стоял человек.
        var person = false
    }

    /// Доля снятого, 0…1.
    var fraction: Float = 0
    var walls: Float = 0
    var floor: Float = 0
    var ceiling: Float = 0
    /// Куда повернуться, чтобы снять самое большое пропущенное место (nil — всё снято или камеры нет).
    var hint: Hint? = nil
    /// Середина этого места в координатах скана: туда показывает стрелка (`ScanArrow`).
    var target: SIMD3<Float>? = nil
    /// Клетки этого места: пока идёт скан, на камере мигают они, а не всё неснятое сразу.
    var worst: [Cell] = []
    /// Что ещё не снято — для отметок на камере.
    var missing: [Cell] = []
    /// Сколько из пропусков закрывал человек.
    var blockedByPerson: Int { missing.filter { $0.person }.count }
    /// Секторов в кольце снятого (как у «Обхода дома»).
    static let sectors = 12
    /// Снятое по сторонам вокруг середины комнаты, 0…1 (−1 — в этой стороне снимать нечего): стены и отдельно пол
    /// с потолком. Сектор 0 смотрит по оси x скана, дальше — к оси z (как на мини‑карте: x вправо, z вниз).
    var wallSectors: [Float] = []
    var flatSectors: [Float] = []
    /// Сектор, куда смотрит камера (nil — камеры нет или луч не попал в комнату).
    var facing: Int? = nil

    /// `camera` — где сейчас телефон (камера → мир), для подсказки «слева / справа / позади».
    static func compute(room: RoomModelRoom, views: [RoomModelView], camera: [Float]? = nil, step: Float = 0.3) -> RoomModelCoverage {
        let cams = views.compactMap { RoomModelBuilder.Camera($0, worldToRoom: room.worldToRoom) }
        var total = [Int](repeating: 0, count: 3), seen = [Int](repeating: 0, count: 3)
        var lost: [(kind: RoomModelSurface.Kind, sum: SIMD3<Float>, count: Int, cells: Range<Int>)] = []
        var result = RoomModelCoverage()
        // Стороны — вокруг середины комнаты, в осях скана (комната в скане повёрнута на `turn`).
        let middle = Self.middle(room.polygon)
        let toWorld = LidarMesher.rigidInverse(room.worldToRoom)
        let turn = atan2(toWorld[2], toWorld[0])
        func sector(_ x: Float, _ z: Float) -> Int { Self.sector(atan2(z - middle.y, x - middle.x) + turn) }
        var sectorTotal = [[Int]](repeating: [Int](repeating: 0, count: sectors), count: 2)
        var sectorSeen = sectorTotal
        for surface in RoomModelBuilder.surfaces(of: room) {
            let slot = surface.kind == .wall ? 0 : surface.kind == .floor ? 1 : 2
            var lostSum = SIMD3<Float>(0, 0, 0)
            var lostCount = 0
            let firstCell = result.missing.count
            let nu = Swift.max(1, Int((surface.width / step).rounded())), nv = Swift.max(1, Int((surface.height / step).rounded()))
            let half = SIMD2<Float>(surface.width / Float(nu) / 2, surface.height / Float(nv) / 2)
            for j in 0..<nv { for i in 0..<nu {
                let s = (Float(i) + 0.5) * surface.width / Float(nu), t = (Float(j) + 0.5) * surface.height / Float(nv)
                if !surface.outline.isEmpty, !RoomModelGeometry.contains(surface.outline, SIMD2(s, t)) { continue }
                let p = surface.point(s, t)
                var good = false, person = false, blocked = false
                for cam in cams {
                    switch RoomModelBuilder.look(cam, p, normal: surface.normal) {
                    case .good: good = true
                    case .person: person = true
                    case .hidden:
                        // Закрыто предметом, если так видно и в упор; вскользь — ещё стоит посмотреть прямо.
                        let toCamera = cam.position - p
                        let distance = Swift.max(RoomModelGeometry.length(toCamera), 1e-4)
                        if RoomModelGeometry.dot(surface.normal, toCamera) / distance > 0.5 { blocked = true }
                    case .none: break
                    }
                    if good { break }
                }
                if !good && !person && blocked { continue }
                total[slot] += 1
                let band = slot == 0 ? 0 : 1, side = sector(p.x, p.z)
                sectorTotal[band][side] += 1
                if good { sectorSeen[band][side] += 1 }
                if good { seen[slot] += 1; continue }
                lostSum += p; lostCount += 1
                result.missing.append(Cell(center: p, u: surface.u, v: surface.v, normal: surface.normal, half: half, person: person))
            } }
            if lostCount > 0 { lost.append((surface.kind, lostSum, lostCount, firstCell..<result.missing.count)) }
        }
        func share(_ slot: Int) -> Float { total[slot] > 0 ? Float(seen[slot]) / Float(total[slot]) : 1 }
        result.walls = share(0); result.floor = share(1); result.ceiling = share(2)
        let all = total.reduce(0, +)
        result.fraction = all > 0 ? Float(seen.reduce(0, +)) / Float(all) : 0
        func shares(_ band: Int) -> [Float] {
            (0..<sectors).map { k in sectorTotal[band][k] > 0 ? Float(sectorSeen[band][k]) / Float(sectorTotal[band][k]) : -1 }
        }
        result.wallSectors = shares(0)
        result.flatSectors = shares(1)
        if let camera, camera.count == 16, let hit = Self.aim(room, camera: camera) { result.facing = sector(hit.x, hit.y) }
        guard let worst = lost.max(by: { $0.count < $1.count }), worst.count * 25 >= Swift.max(all, 1) else { return result }
        result.target = LidarMesher.apply(toWorld, worst.sum / Float(worst.count))
        result.worst = Array(result.missing[worst.cells])
        switch worst.kind {
        case .ceiling: result.hint = .ceiling
        case .floor: result.hint = .floor
        case .wall:
            guard let camera, camera.count == 16 else { result.hint = .wallAhead; break }
            let toRoom = RoomModelGeometry.multiply(room.worldToRoom, camera)
            let position = SIMD3<Float>(toRoom[12], toRoom[13], toRoom[14])
            // Вперёд камеры — −z; вправо — поперёк взгляда по горизонтали. Своя ось x камеры не годится: у телефона, который
            // держат вертикально, она смотрит вниз.
            let forward = SIMD2<Float>(-toRoom[8], -toRoom[10]), right = SIMD2<Float>(-forward.y, forward.x)
            let target = worst.sum / Float(worst.count) - position
            let flat = SIMD2<Float>(target.x, target.z)
            let ahead = (flat * forward).sum(), side = (flat * right).sum()
            if abs(side) > abs(ahead) { result.hint = side > 0 ? .wallRight : .wallLeft } else { result.hint = ahead >= 0 ? .wallAhead : .wallBehind }
        }
        return result
    }

    /// Сектор по углу в осях скана (радианы, от оси x к оси z).
    static func sector(_ angle: Float) -> Int {
        let full = 2 * Float.pi
        var a = angle.truncatingRemainder(dividingBy: full)
        if a < 0 { a += full }
        return Swift.min(sectors - 1, Swift.max(0, Int(a / full * Float(sectors))))
    }

    /// Середина комнаты: центр рамки контура.
    static func middle(_ polygon: [SIMD2<Float>]) -> SIMD2<Float> {
        guard let first = polygon.first else { return SIMD2<Float>(0, 0) }
        var lo = first, hi = first
        for p in polygon { lo = pointwiseMin(lo, p); hi = pointwiseMax(hi, p) }
        return (lo + hi) / 2
    }

    /// Куда смотрит камера: первая точка луча на стенах (по контуру), полу или потолке — x/z в координатах комнаты.
    static func aim(_ room: RoomModelRoom, camera: [Float]) -> SIMD2<Float>? {
        let toRoom = RoomModelGeometry.multiply(room.worldToRoom, camera)
        let eye = SIMD3<Float>(toRoom[12], toRoom[13], toRoom[14])
        let look = RoomModelGeometry.normalized(SIMD3<Float>(-toRoom[8], -toRoom[9], -toRoom[10]))
        var best = Float.greatestFiniteMagnitude
        if abs(look.y) > 1e-4 {
            for level in [Float(0), room.height] {
                let t = (level - eye.y) / look.y
                if t > 0.05, t < best { best = t }
            }
        }
        let origin = SIMD2<Float>(eye.x, eye.z), direction = SIMD2<Float>(look.x, look.z)
        func cross(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { a.x * b.y - a.y * b.x }
        let n = room.polygon.count
        for i in 0..<n {
            let a = room.polygon[i], edge = room.polygon[(i + 1) % n] - a
            let d = cross(direction, edge)
            guard abs(d) > 1e-6 else { continue }
            let t = cross(a - origin, edge) / d, s = cross(a - origin, direction) / d
            if t > 0.05, s >= 0, s <= 1, t < best { best = t }
        }
        guard best < 100 else { return nil }
        let hit = eye + look * best
        return SIMD2<Float>(hit.x, hit.z)
    }
}

// MARK: - Файл модели: описание (JSON) и сетки одним куском; текстуры стен лежат рядом картинками

struct RoomModelManifest: Codable {
    struct Surface: Codable {
        var kind: RoomModelSurface.Kind
        var index: Int
        var origin: SIMD3<Float>
        var u: SIMD3<Float>
        var v: SIMD3<Float>
        var width: Float
        var height: Float
        var normal: SIMD3<Float>
        var quads: [SIMD4<Float>]
        var outline: [SIMD2<Float>]
        var textureWidth: Int
        var textureHeight: Int
        var seen: Float
    }
    struct Item: Codable {
        var id: Int
        var layer: RoomModelItem.Layer
        var name: String
        var min: SIMD3<Float>
        var max: SIMD3<Float>
        var parent: Int?
        var vertices: Int
        var triangles: Int
        var cell: Int
        /// Смещение в общем куске: точки, нормали (по 12 байт), цвета (3 байта), номера (по 4), клетки текстуры.
        var offset: Int
    }
    var version = 1
    var height: Float
    var surfaces: [Surface]
    var items: [Item]
    var stats: RoomModelStats
}

enum RoomModelFile {
    /// Описание и общий кусок сеток. Текстуры стен (`surface.rgb`) сохраняются отдельно — картинками.
    static func pack(_ model: RoomModel) -> (manifest: RoomModelManifest, blob: Data) {
        var blob = Data()
        var items: [RoomModelManifest.Item] = []
        for item in model.items {
            let mesh = item.mesh
            let offset = blob.count
            append(&blob, mesh.positions.flatMap { [$0.x, $0.y, $0.z] })
            let normals = mesh.normals.count == mesh.positions.count ? mesh.normals : [SIMD3<Float>](repeating: SIMD3(0, 1, 0), count: mesh.positions.count)
            append(&blob, normals.flatMap { [$0.x, $0.y, $0.z] })
            var colors = [UInt8]()
            colors.reserveCapacity(mesh.positions.count * 3)
            for i in mesh.positions.indices {
                let c = mesh.colors.indices.contains(i) ? mesh.colors[i] : SIMD3<Float>(0.72, 0.72, 0.72)
                colors.append(byte(c.x)); colors.append(byte(c.y)); colors.append(byte(c.z))
            }
            blob.append(contentsOf: colors)
            append(&blob, mesh.indices)
            let cell = mesh.texels.count == mesh.triangleCount * mesh.cell * mesh.cell * 3 ? mesh.cell : 0
            if cell > 0 { blob.append(contentsOf: mesh.texels) }
            items.append(.init(id: item.id, layer: item.layer, name: item.name, min: item.min, max: item.max, parent: item.parent,
                               vertices: mesh.positions.count, triangles: mesh.triangleCount, cell: cell, offset: offset))
        }
        let surfaces = model.surfaces.map {
            RoomModelManifest.Surface(kind: $0.kind, index: $0.index, origin: $0.origin, u: $0.u, v: $0.v, width: $0.width, height: $0.height, normal: $0.normal,
                                      quads: $0.quads, outline: $0.outline, textureWidth: $0.textureWidth, textureHeight: $0.textureHeight, seen: $0.seen)
        }
        return (RoomModelManifest(height: model.height, surfaces: surfaces, items: items, stats: model.stats), blob)
    }

    /// Модель из файла; текстуры стен (rgb) не читаются — их отдельно грузит показ.
    static func unpack(_ manifest: RoomModelManifest, blob: Data) -> RoomModel? {
        var model = RoomModel(height: manifest.height, stats: manifest.stats)
        model.surfaces = manifest.surfaces.map {
            RoomModelSurface(kind: $0.kind, index: $0.index, origin: $0.origin, u: $0.u, v: $0.v, width: $0.width, height: $0.height, normal: $0.normal,
                             quads: $0.quads, outline: $0.outline, textureWidth: $0.textureWidth, textureHeight: $0.textureHeight, seen: $0.seen)
        }
        for entry in manifest.items {
            guard entry.vertices >= 0, entry.triangles >= 0, entry.cell >= 0, entry.offset >= 0 else { return nil }
            let floats = entry.vertices * 3
            let texels = entry.triangles * entry.cell * entry.cell * 3
            let size = floats * 4 * 2 + entry.vertices * 3 + entry.triangles * 3 * 4 + texels
            guard entry.offset + size <= blob.count else { return nil }
            var at = entry.offset
            let positions: [Float] = read(blob, &at, count: floats)
            let normals: [Float] = read(blob, &at, count: floats)
            let colors: [UInt8] = read(blob, &at, count: entry.vertices * 3)
            let indices: [UInt32] = read(blob, &at, count: entry.triangles * 3)
            guard !indices.contains(where: { Int($0) >= entry.vertices }) else { return nil }
            var mesh = LidarMesh()
            // Типы — явно: иначе компилятор Xcode не успевает их вывести.
            mesh.positions = (0..<entry.vertices).map { (i: Int) -> SIMD3<Float> in
                SIMD3<Float>(positions[i * 3], positions[i * 3 + 1], positions[i * 3 + 2])
            }
            mesh.normals = (0..<entry.vertices).map { (i: Int) -> SIMD3<Float> in
                SIMD3<Float>(normals[i * 3], normals[i * 3 + 1], normals[i * 3 + 2])
            }
            mesh.colors = (0..<entry.vertices).map { (i: Int) -> SIMD3<Float> in
                let r = Float(colors[i * 3]), g = Float(colors[i * 3 + 1]), b = Float(colors[i * 3 + 2])
                return SIMD3<Float>(r, g, b) / Float(255)
            }
            mesh.indices = indices
            if texels > 0 { mesh.cell = entry.cell; mesh.texels = read(blob, &at, count: texels) }
            model.items.append(RoomModelItem(id: entry.id, layer: entry.layer, name: entry.name, mesh: mesh, min: entry.min, max: entry.max, parent: entry.parent))
        }
        return model
    }

    private static func byte(_ value: Float) -> UInt8 { UInt8(Swift.max(0, Swift.min(255, value * 255 + 0.5))) }

    private static func append<T>(_ data: inout Data, _ values: [T]) {
        values.withUnsafeBytes { data.append(contentsOf: $0) }
    }

    private static func read<T>(_ data: Data, _ at: inout Int, count: Int) -> [T] {
        let bytes = count * MemoryLayout<T>.stride
        defer { at += bytes }
        guard count > 0 else { return [] }
        let from = at
        return [T](unsafeUninitializedCapacity: count) { buffer, initialized in
            data.withUnsafeBytes { raw in
                UnsafeMutableRawBufferPointer(buffer).copyMemory(from: UnsafeRawBufferPointer(rebasing: raw[from..<(from + bytes)]))
            }
            initialized = count
        }
    }
}
