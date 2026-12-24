import Foundation

// MARK: - Колонны и пилоны по сетке лидара
// RoomPlan видит стены, двери, окна и мебель, но не колонны. Их ищем по сетке ARKit (`LidarChunk`): сплошное тело
// от пола почти до потолка, стоящее перед стенами, а не мебель скана. Только Foundation — проверяется тестом (Tests/Scan).

/// Точка вертикальной поверхности сетки лидара в координатах скана (x, z — пол; y — высота) с горизонтальной нормалью (nx, nz).
struct ScanSurfacePoint: Equatable { var x: Float; var y: Float; var z: Float; var nx: Float; var nz: Float }

enum ColumnFinder {
    /// Из кусков сетки (`LidarChunk`, Core/LidarMesher.swift) — точки вертикальных поверхностей в мировых координатах:
    /// центр треугольника, если |нормаль.y| < 0,35; не больше `limit` точек (равномерно прореживает).
    static func surfacePoints(_ chunks: [LidarChunk], limit: Int = 400_000) -> [ScanSurfacePoint] {
        guard limit > 0 else { return [] }
        var out: [ScanSurfacePoint] = []
        for chunk in chunks where chunk.transform.count == 16 {
            let world = chunk.vertices.map { LidarMesher.apply(chunk.transform, $0) }
            // Нормали ARKit говорят, где «снаружи»: по ним выбираем сторону нормали треугольника.
            let hasNormals = chunk.normals.count == chunk.vertices.count
            var k = 0
            while k + 2 < chunk.faces.count {
                let ia = Int(chunk.faces[k]), ib = Int(chunk.faces[k + 1]), ic = Int(chunk.faces[k + 2])
                k += 3
                guard ia < world.count, ib < world.count, ic < world.count else { continue }
                let a = world[ia], b = world[ib], c = world[ic]
                var normal = LidarMesher.cross(b - a, c - a)
                let length = LidarMesher.length(normal)
                guard length > 1e-12 else { continue }
                normal = normal / length
                guard abs(normal.y) < 0.35 else { continue }
                if hasNormals {
                    let hint = LidarMesher.rotate(chunk.transform, chunk.normals[ia] + chunk.normals[ib] + chunk.normals[ic])
                    if LidarMesher.dot(normal, hint) < 0 { normal = normal * -1 }
                }
                let flat = (normal.x * normal.x + normal.z * normal.z).squareRoot()
                guard flat > 1e-6 else { continue }
                let centre = (a + b + c) / 3
                out.append(ScanSurfacePoint(x: centre.x, y: centre.y, z: centre.z, nx: normal.x / flat, nz: normal.z / flat))
            }
        }
        guard out.count > limit else { return out }
        var thin: [ScanSurfacePoint] = []
        thin.reserveCapacity(limit)
        let step = Double(out.count) / Double(limit)
        for i in 0..<limit { thin.append(out[min(out.count - 1, Int(Double(i) * step))]) }
        return thin
    }

    /// Колонны и пилоны комнаты `plan` (после normalize и PlanCleanup): сплошные тела от пола почти до потолка,
    /// которых нет среди стен и предметов скана. `floorY` — высота пола в координатах скана.
    /// Точки скана переводятся в координаты комнаты через `plan.placement?.unapply` (нет placement — как есть).
    /// Возвращает только новые колонны (не пересекающиеся с уже имеющимися в plan.columns), source = .scan.
    static func find(in points: [ScanSurfacePoint], plan: FloorPlan, floorY: Float) -> [PlanColumn] {
        let outline = plan.outline
        guard points.count >= 25, outline.count >= 3 else { return [] }
        let ceiling = plan.ceilingHeight
        let placement = plan.placement
        let turn = placement?.rotation ?? 0
        let cosTurn = cos(turn), sinTurn = sin(turn)

        // Что не колонна: стены и контур (ближе 4 см), мебель скана (+6 см), проёмы (ближе 12 см), уже известные колонны (+5 см).
        var walls: [(PlanPoint, PlanPoint)] = outline.indices.map { (outline[$0], outline[($0 + 1) % outline.count]) }
        for wall in plan.walls { walls.append((wall.start, wall.end)) }
        let openings = plan.segments.filter { $0.kind != .wall }
        let objects = plan.objects.map { PlanRect(center: $0.center, width: $0.width, depth: $0.depth, rotation: $0.rotation) }
        let existing = plan.columns
        func allowed(_ p: PlanPoint) -> Bool {
            for wall in walls where PlanMath.distance(p, toSegment: wall.0, wall.1) < 0.04 { return false }
            for rect in objects where rect.contains(p, margin: 0.06) { return false }
            for opening in openings where PlanMath.distance(p, toSegment: opening.start, opening.end) < 0.12 { return false }
            for column in existing where column.contains(p, margin: 0.05) { return false }
            return PlanMath.contains(outline, p)
        }

        // Высокая комната (до 8 м): лидар iPhone достаёт около 5 м — верхний пояс под верхом видимой части стен
        // (99,5 % точек не дальше 25 см от стен ниже, не ниже 2,4 м), а не под потолком, которого сетка не видит.
        var heights = [Int](repeating: 0, count: 240)
        var counted = 0
        for point in points {
            let h = Double(point.y - floorY)
            guard h >= 0, h.isFinite else { continue }
            let scan = PlanPoint(x: Double(point.x), y: Double(point.z))
            let p = placement?.unapply(scan) ?? scan
            guard walls.contains(where: { PlanMath.distance(p, toSegment: $0.0, $0.1) <= 0.25 }) else { continue }
            heights[min(239, Int(h / 0.05))] += 1
            counted += 1
        }
        var seenTop = ceiling
        if counted >= 100 {
            var sum = 0
            for (i, value) in heights.enumerated() {
                sum += value
                if Double(sum) >= 0.995 * Double(counted) { seenTop = Double(i + 1) * 0.05; break }
            }
        }
        let top = seenTop >= 2.4 && seenTop < ceiling - 0.5 ? seenTop : ceiling
        let useHigh = top > 2.1
        let highFrom = top - 0.6, highTo = top - 0.15

        // Сетка 3 см над планом (+0,2 м).
        let b = plan.bounds
        let spanX = b.maxX - b.minX + 0.4, spanY = b.maxY - b.minY + 0.4
        guard spanX.isFinite, spanY.isFinite, spanX > 0, spanY > 0 else { return [] }
        let cell = max(0.03, (spanX * spanY / 4_000_000).squareRoot())
        let grid = Grid(originX: b.minX - 0.2, originY: b.minY - 0.2, cell: cell,
                        width: max(1, Int((spanX / cell).rounded(.up))), height: max(1, Int((spanY / cell).rounded(.up))))
        let total = grid.width * grid.height
        var lowCount = [Int32](repeating: 0, count: total)
        var highCount = [Int32](repeating: 0, count: total)
        var midCount = [Int32](repeating: 0, count: total)
        var midX: [Double] = [], midY: [Double] = [], midNX: [Double] = [], midNY: [Double] = []
        var midCell: [Int] = []

        // Пояса высоты: низ 0,25–0,75 м, середина 0,9–1,7 м, верх — от потолка −0,6 до −0,15 м.
        for point in points {
            let h = Double(point.y - floorY)
            let band: Int
            if h >= 0.9 && h <= 1.7 {
                band = 2
            } else if h >= 0.25 && h <= 0.75 {
                band = 1
            } else if useHigh && h >= highFrom && h <= highTo {
                band = 3
            } else {
                continue
            }
            let scan = PlanPoint(x: Double(point.x), y: Double(point.z))
            let p = placement?.unapply(scan) ?? scan
            guard let index = grid.index(p), allowed(p) else { continue }
            switch band {
            case 1:
                lowCount[index] += 1
            case 3:
                highCount[index] += 1
            default:
                midCount[index] += 1
                let nx = Double(point.nx), nz = Double(point.nz)
                midX.append(p.x)
                midY.append(p.y)
                midNX.append(nx * cosTurn + nz * sinTurn)
                midNY.append(-nx * sinTurn + nz * cosTurn)
                midCell.append(index)
            }
        }
        guard midX.count >= 25 else { return [] }

        // Связные куски (8 соседей) после расширения на одну клетку.
        var grown = [Bool](repeating: false, count: total)
        for j in 0..<grid.height {
            for i in 0..<grid.width where midCount[j * grid.width + i] > 0 {
                for dj in -1...1 {
                    for di in -1...1 {
                        let x = i + di, y = j + dj
                        if x >= 0, y >= 0, x < grid.width, y < grid.height { grown[y * grid.width + x] = true }
                    }
                }
            }
        }
        var label = [Int32](repeating: -1, count: total)
        var components: Int32 = 0
        var stack: [Int] = []
        for start in 0..<total where grown[start] && label[start] < 0 {
            label[start] = components
            stack.append(start)
            while let current = stack.popLast() {
                let i = current % grid.width, j = current / grid.width
                for dj in -1...1 {
                    for di in -1...1 {
                        let x = i + di, y = j + dj
                        guard x >= 0, y >= 0, x < grid.width, y < grid.height else { continue }
                        let next = y * grid.width + x
                        if grown[next] && label[next] < 0 {
                            label[next] = components
                            stack.append(next)
                        }
                    }
                }
            }
            components += 1
        }
        var members = [[Int]](repeating: [], count: Int(components))
        for k in midCell.indices {
            let component = label[midCell[k]]
            if component >= 0 { members[Int(component)].append(k) }
        }

        let frameLines: [(PlanPoint, PlanPoint)] = plan.walls.isEmpty ? walls : plan.walls.map { ($0.start, $0.end) }
        let frame = PlanCleanup.dominantAngle(frameLines, tolerance: 3 * Double.pi / 180)
        var found: [(column: PlanColumn, weight: Int)] = []
        for group in members where group.count >= 25 {
            var x0 = Double.infinity, y0 = Double.infinity, x1 = -Double.infinity, y1 = -Double.infinity
            for k in group {
                x0 = min(x0, midX[k]); x1 = max(x1, midX[k])
                y0 = min(y0, midY[k]); y1 = max(y1, midY[k])
            }
            guard x1 - x0 <= 2.2, y1 - y0 <= 2.2 else { continue }
            // От пола до потолка: внизу (и вверху, если потолок известен) тоже есть точки тела.
            let need = max(3, group.count / 20)
            guard grid.sum(lowCount, x0 - 0.04, y0 - 0.04, x1 + 0.04, y1 + 0.04) >= need else { continue }
            if useHigh {
                guard grid.sum(highCount, x0 - 0.04, y0 - 0.04, x1 + 0.04, y1 + 0.04) >= need else { continue }
            }
            let xs = group.map { midX[$0] }, ys = group.map { midY[$0] }
            let nxs = group.map { midNX[$0] }, nys = group.map { midNY[$0] }
            guard let column = fit(xs, ys, nxs, nys, frame: frame, walls: walls), PlanMath.contains(outline, column.center) else { continue }
            found.append((column, group.count))
        }

        // Пересекающиеся находки — одна (по большему числу точек); уже известные колонны — не повторять.
        found.sort { $0.weight > $1.weight }
        var result: [PlanColumn] = []
        for item in found {
            let rect = item.column.rect
            if result.contains(where: { $0.rect.overlaps(rect) }) { continue }
            if existing.contains(where: { $0.rect.grown(by: 0.05).overlaps(rect) }) { continue }
            result.append(item.column)
        }
        return result
    }

    // MARK: - Сетка

    private struct Grid {
        let originX: Double
        let originY: Double
        let cell: Double
        let width: Int
        let height: Int

        func index(_ p: PlanPoint) -> Int? {
            let fx = (p.x - originX) / cell, fy = (p.y - originY) / cell
            guard fx >= 0, fy >= 0, fx < Double(width), fy < Double(height) else { return nil }
            return Int(fy) * width + Int(fx)
        }

        /// Сумма счётчиков клеток, задевающих прямоугольник.
        func sum(_ counts: [Int32], _ minX: Double, _ minY: Double, _ maxX: Double, _ maxY: Double) -> Int {
            let i0 = clamp((minX - originX) / cell, width), i1 = clamp((maxX - originX) / cell, width)
            let j0 = clamp((minY - originY) / cell, height), j1 = clamp((maxY - originY) / cell, height)
            guard i0 <= i1, j0 <= j1 else { return 0 }
            var total = 0
            for j in j0...j1 {
                for i in i0...i1 { total += Int(counts[j * width + i]) }
            }
            return total
        }

        private func clamp(_ value: Double, _ size: Int) -> Int {
            let v = value.rounded(.down)
            guard v.isFinite else { return 0 }
            return Int(max(0, min(Double(size - 1), v)))
        }
    }

    // MARK: - Форма колонны

    /// Круг (Kåsa) или прямоугольник по граням; пилон — когда видна одна передняя грань, а за ней ближе 0,8 м стена.
    /// Труба у стены и короб в углу — не колонны: их меряет ScanFeatureFinder (стояк, короб).
    private static func fit(_ xs: [Double], _ ys: [Double], _ nxs: [Double], _ nys: [Double], frame: Double,
                            walls: [(PlanPoint, PlanPoint)]) -> PlanColumn? {
        let count = xs.count
        guard count >= 3 else { return nil }
        if let round = circle(xs, ys), round.radius >= 0.015, round.radius <= 0.7, round.rms < 0.012 + 0.04 * round.radius {
            var away = 0
            var alignment = 0.0
            var bins = [Bool](repeating: false, count: 36)
            for i in 0..<count {
                let dx = xs[i] - round.center.x, dy = ys[i] - round.center.y
                let r = (dx * dx + dy * dy).squareRoot()
                guard r > 1e-9 else { continue }
                let dot = (dx * nxs[i] + dy * nys[i]) / r
                if dot > 0 { away += 1 }
                alignment += abs(dot)
                let bin = Int(max(0, min(35, ((atan2(dy, dx) + Double.pi) / (2 * Double.pi) * 36).rounded(.down))))
                bins[bin] = true
            }
            // Нормали смотрят от центра (≥ 70 %) и по радиусу (у плоской грани они параллельны — это не круг).
            // Тоньше 14 см — круг, только если нормали строго по радиусу (≥ 95 %): у маленькой квадратной колонны
            // они к углам отклоняются, в среднем на 0,88.
            let thin = round.radius < 0.07
            if Double(away) >= 0.7 * Double(count) && alignment >= (thin ? 0.95 : 0.9) * Double(count) {
                let seen = bins.filter { $0 }.count
                let diameter = round.radius * 2
                // Труба у стены (до 16 см, дальний край не дальше 33 см от стены) — стояк: его меряет ScanFeatureFinder
                // (стояк, труба), а пилон из него вышел бы и не той формы, и не на своём месте.
                let gap = walls.map { PlanMath.distance(round.center, toSegment: $0.0, $0.1) }.min() ?? .infinity
                if diameter <= 0.16 && gap + round.radius <= 0.33 { return nil }
                // Тонкий столб посреди комнаты (от 6 см) — круглая колонна, сверить; ещё тоньше — не колонна.
                if thin {
                    guard diameter >= 0.06 else { return nil }
                    return PlanColumn(shape: .round, center: round.center, width: diameter, depth: diameter, source: .scan, needsCheck: true)
                }
                return PlanColumn(shape: .round, center: round.center, width: diameter, depth: diameter, source: .scan, needsCheck: seen < 18)
            }
        }

        // Оси: как стены комнаты, а если грани повёрнуты иначе (больше 10°) — по самим граням.
        let quarter = Double.pi / 2
        var s4 = 0.0, c4 = 0.0
        for i in 0..<count {
            let a = atan2(nys[i], nxs[i])
            s4 += sin(4 * a)
            c4 += cos(4 * a)
        }
        var turn = frame
        if abs(s4) + abs(c4) > 1e-9 {
            let own = (atan2(s4, c4) / 4).remainder(dividingBy: quarter)
            if abs((own - frame).remainder(dividingBy: quarter)) > 10 * Double.pi / 180 { turn = own }
        }
        let u = PlanPoint(x: cos(turn), y: sin(turn)), v = PlanPoint(x: -sin(turn), y: cos(turn))
        var uPlus: [Double] = [], uMinus: [Double] = [], vPlus: [Double] = [], vMinus: [Double] = []
        var uLateral: [Double] = [], vLateral: [Double] = []
        for i in 0..<count {
            let p = PlanPoint(x: xs[i], y: ys[i]), n = PlanPoint(x: nxs[i], y: nys[i])
            let pu = p.dot(u), pv = p.dot(v), nu = n.dot(u), nv = n.dot(v)
            if nu >= 0.85 {
                uPlus.append(pu)
                vLateral.append(pv)
            } else if nu <= -0.85 {
                uMinus.append(pu)
                vLateral.append(pv)
            } else if nv >= 0.85 {
                vPlus.append(pv)
                uLateral.append(pu)
            } else if nv <= -0.85 {
                vMinus.append(pv)
                uLateral.append(pu)
            }
        }
        let minFace = max(6, count / 25)
        // Грани колонны плоские: волнистое (шторы, складки) — не колонна.
        for side in [uPlus, uMinus, vPlus, vMinus] where side.count >= minFace && !isFlat(side) { return nil }
        var au = axis(plus: uPlus, minus: uMinus, lateral: uLateral, minFace: minFace)
        var av = axis(plus: vPlus, minus: vMinus, lateral: vLateral, minFace: minFace)

        // Пилон: поперёк одной оси видна одна грань, за ней ближе 0,8 м стена, а боковые грани доходят почти до неё.
        var pilaster: PlanColumn? = nil
        var pilasterDepth = Double.infinity
        let options: [(main: Axis, other: Axis, a: PlanPoint, b: PlanPoint)] = [(au, av, u, v), (av, au, v, u)]
        for option in options where option.main.faces == 1 && option.other.known {
            let main = option.main, other = option.other
            guard let depth = wallBehind(main, axis: option.a, across: option.b, span: (other.lo, other.hi), walls: walls) else { continue }
            if main.known && main.reach < depth - 0.12 { continue }
            guard depth < pilasterDepth else { continue }
            let width = other.hi - other.lo
            guard width >= 0.08, width <= 1.5, depth >= 0.08, depth <= 1.5 else { continue }
            // Видна только передняя грань и совсем близко к стене — скорее сама стена, снятая на пару сантиметров иначе.
            if other.faces == 0 && depth < 0.12 { continue }
            // Тело упирается в поперечную стену — короб в углу, а не пилон. Его меряет ScanFeatureFinder от обеих стен;
            // пилоном он вышел бы уже на полосу, которую сетка не видит у стены, и с зазором до угла.
            if inCorner(other, across: option.b, depth: option.a, from: main.face, to: main.face - main.outward * depth, walls: walls) {
                return nil
            }
            let inward = option.a * main.outward
            let center = option.a * (main.face - main.outward * depth / 2) + option.b * ((other.lo + other.hi) / 2)
            pilaster = PlanColumn(shape: .box, center: center, width: width, depth: depth, rotation: atan2(-inward.x, inward.y),
                                  attached: true, source: .scan, needsCheck: other.faces < 2)
            pilasterDepth = depth
        }
        if let pilaster { return pilaster }

        // Отдельная колонна. Видна одна грань без боковых — квадрат (глубина = ширине), «?» — сверить.
        var needsCheck = au.faces + av.faces < 4
        if !au.known && au.faces == 1 && av.known {
            let size = av.hi - av.lo
            guard size <= 0.6 else { return nil }
            // Тело за гранью упёрлось бы в стену — это не отдельная колонна.
            if let wall = wallBehind(au, axis: u, across: v, span: (av.lo, av.hi), walls: walls), wall < size + 0.04 { return nil }
            let far = au.face - au.outward * size
            au = Axis(lo: min(au.face, far), hi: max(au.face, far), faces: 1, known: true, face: au.face, outward: au.outward, reach: size)
            needsCheck = true
        } else if !av.known && av.faces == 1 && au.known {
            let size = au.hi - au.lo
            guard size <= 0.6 else { return nil }
            if let wall = wallBehind(av, axis: v, across: u, span: (au.lo, au.hi), walls: walls), wall < size + 0.04 { return nil }
            let far = av.face - av.outward * size
            av = Axis(lo: min(av.face, far), hi: max(av.face, far), faces: 1, known: true, face: av.face, outward: av.outward, reach: size)
            needsCheck = true
        }
        guard au.known, av.known else { return nil }
        let width = au.hi - au.lo, depth = av.hi - av.lo
        guard width >= 0.08, depth >= 0.08, width <= 1.5, depth <= 1.5 else { return nil }
        // Тонкое и длинное (стеклянная перегородка) — не колонна.
        if min(width, depth) < 0.06 && max(width, depth) > 0.6 { return nil }
        let center = u * ((au.lo + au.hi) / 2) + v * ((av.lo + av.hi) / 2)
        return PlanColumn(shape: .box, center: center, width: width, depth: depth, rotation: turn, source: .scan, needsCheck: needsCheck)
    }

    /// Размер колонны поперёк одной оси: две противоположные грани; одна грань (и докуда за ней видны боковые);
    /// или только боковые грани — их протяжённость.
    private struct Axis {
        var lo: Double
        var hi: Double
        var faces: Int
        var known: Bool
        var face: Double
        var outward: Double
        var reach: Double
    }

    private static func axis(plus: [Double], minus: [Double], lateral: [Double], minFace: Int) -> Axis {
        let hasPlus = plus.count >= minFace, hasMinus = minus.count >= minFace
        if hasPlus && hasMinus {
            let a = median(minus), b = median(plus)
            return Axis(lo: min(a, b), hi: max(a, b), faces: 2, known: true, face: 0, outward: 0, reach: 0)
        }
        if hasPlus || hasMinus {
            let face = hasPlus ? median(plus) : median(minus)
            let outward: Double = hasPlus ? 1 : -1
            // Боковые грани уходят от видимой грани вглубь (против её нормали): докуда (95 % точек).
            var behind = lateral.map { (face - $0) * outward }.filter { $0 > 0 }
            behind.sort()
            let reach = behind.isEmpty ? 0 : behind[min(behind.count - 1, Int(Double(behind.count) * 0.95))]
            if reach >= 0.08 {
                let far = face - outward * reach
                return Axis(lo: min(face, far), hi: max(face, far), faces: 1, known: true, face: face, outward: outward, reach: reach)
            }
            return Axis(lo: face, hi: face, faces: 1, known: false, face: face, outward: outward, reach: reach)
        }
        var sorted = lateral
        sorted.sort()
        guard sorted.count >= 2 else { return Axis(lo: 0, hi: 0, faces: 0, known: false, face: 0, outward: 0, reach: 0) }
        // Края по 2 % точек с каждой стороны — без случайных выбросов.
        let cut = Int(Double(sorted.count) * 0.02)
        let lo = sorted[cut], hi = sorted[sorted.count - 1 - cut]
        return Axis(lo: lo, hi: hi, faces: 0, known: true, face: 0, outward: 0, reach: 0)
    }

    /// Точки грани лежат в одной плоскости: между 10 % и 90 % — не больше 4 см.
    private static func isFlat(_ values: [Double]) -> Bool {
        guard values.count >= 5 else { return true }
        let sorted = values.sorted()
        let lo = sorted[Int(Double(sorted.count - 1) * 0.1)], hi = sorted[Int(Double(sorted.count - 1) * 0.9)]
        return hi - lo <= 0.04
    }

    private static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }

    /// Расстояние от единственной видимой грани до стены за ней (против нормали грани): стена параллельна грани,
    /// не дальше 0,8 м и перекрывает колонну вдоль себя. nil — стены рядом нет.
    private static func wallBehind(_ main: Axis, axis a: PlanPoint, across b: PlanPoint, span: (Double, Double),
                                   walls: [(PlanPoint, PlanPoint)]) -> Double? {
        var best: Double? = nil
        let parallel = sin(10 * Double.pi / 180)
        for wall in walls {
            let d = wall.1 - wall.0
            let length = d.length
            guard length > 0.05, abs(d.dot(a)) / length <= parallel else { continue }
            let position = ((wall.0 + wall.1) * 0.5).dot(a)
            let distance = (main.face - position) * main.outward
            guard distance > 0.02, distance <= 0.8 else { continue }
            let w0 = min(wall.0.dot(b), wall.1.dot(b)), w1 = max(wall.0.dot(b), wall.1.dot(b))
            guard min(w1, span.1) - max(w0, span.0) > 0 else { continue }
            if let current = best, current <= distance { continue }
            best = distance
        }
        return best
    }

    /// Тело кончается у поперечной стены: с той стороны вдоль `across`, где боковой грани не видно, ближе 15 см стоит
    /// стена, которая идёт поперёк — вдоль глубины тела (`depth`, от `from` до `to`). Видны обе боковые грани — тело
    /// стоит отдельно от поперечных стен.
    private static func inCorner(_ other: Axis, across b: PlanPoint, depth a: PlanPoint, from: Double, to: Double,
                                 walls: [(PlanPoint, PlanPoint)]) -> Bool {
        guard other.faces < 2 else { return false }
        // Концы тела без боковой грани: положение и куда от него наружу.
        let ends: [(position: Double, out: Double)] = other.faces == 1
            ? [(other.face - other.outward * other.reach, -other.outward)]
            : [(other.lo, -1), (other.hi, 1)]
        let parallel = sin(10 * Double.pi / 180)
        let lo = min(from, to), hi = max(from, to)
        for wall in walls {
            let d = wall.1 - wall.0
            let length = d.length
            guard length > 0.05, abs(d.dot(b)) / length <= parallel else { continue }
            let w0 = min(wall.0.dot(a), wall.1.dot(a)), w1 = max(wall.0.dot(a), wall.1.dot(a))
            guard min(w1, hi) - max(w0, lo) > 0.05 else { continue }
            let position = ((wall.0 + wall.1) * 0.5).dot(b)
            if ends.contains(where: { end in (position - end.position) * end.out >= -0.04 && (position - end.position) * end.out <= 0.15 }) {
                return true
            }
        }
        return false
    }

    /// Окружность по точкам (алгебраическая, Kåsa) и средний разброс точек от неё.
    private static func circle(_ xs: [Double], _ ys: [Double]) -> (center: PlanPoint, radius: Double, rms: Double)? {
        let n = Double(xs.count)
        guard xs.count >= 3 else { return nil }
        var mx = 0.0, my = 0.0
        for i in xs.indices {
            mx += xs[i]
            my += ys[i]
        }
        mx /= n
        my /= n
        var sxx = 0.0, syy = 0.0, sxy = 0.0, sxz = 0.0, syz = 0.0, sz = 0.0
        for i in xs.indices {
            let x = xs[i] - mx, y = ys[i] - my
            let z = x * x + y * y
            sxx += x * x
            syy += y * y
            sxy += x * y
            sxz += x * z
            syz += y * z
            sz += z
        }
        let det = sxx * syy - sxy * sxy
        guard abs(det) > 1e-15 else { return nil }
        let d = (-sxz * syy + syz * sxy) / det
        let e = (-syz * sxx + sxz * sxy) / det
        let f = -sz / n
        let r2 = (d * d + e * e) / 4 - f
        guard r2 > 0 else { return nil }
        let radius = r2.squareRoot()
        let cx = mx - d / 2, cy = my - e / 2
        var sum = 0.0
        for i in xs.indices {
            let dx = xs[i] - cx, dy = ys[i] - cy
            let residual = (dx * dx + dy * dy).squareRoot() - radius
            sum += residual * residual
        }
        return (PlanPoint(x: cx, y: cy), radius, (sum / n).squareRoot())
    }
}
