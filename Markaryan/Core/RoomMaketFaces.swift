import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Макет комнаты: что рисовать, в каком порядке и куда коснулись
// Изометрия: пол, дальние стены целиком с окнами и дверями, ближние — низкой кромкой, мебель — коробками.
// Чистый Foundation (Tests/Room): экран только переводит точки в `CGPoint`, заливает своими цветами и ставит подписи.

/// Грань макета: точки плана с высотой на макете (уже с поправкой `RoomMaket.lift`).
struct RoomMaketFace: Equatable {
    struct Corner: Equatable {
        let at: PlanPoint
        let z: Double
    }

    enum Kind: Equatable {
        case floor
        /// Ковёр: лежит на полу.
        case rug
        /// Дальняя стена целиком и ближняя — кромкой.
        case wall, rim
        /// На дальней стене — в полный рост, на ближней — кусок кромки своего цвета.
        case window, door, gap
        /// Перегородка внутри комнаты — по пояс, с проходами; колонна — до потолка (бок, верх — `top`).
        case partition, column
        /// Бок и верх предмета.
        case side, top
    }

    let kind: Kind
    let corners: [Corner]
    /// Номер стены (`RoomWall.index`) или предмета (`RoomMaketItem.id`); у перегородки и колонны — по порядку в плане.
    let index: Int
    /// Светлее соседней: соседние грани угла одного цвета сливаются.
    var lit = false

    var isWall: Bool { [.wall, .rim, .window, .door, .gap].contains(kind) }
}

/// Что стоит в комнате: стены с проёмами, мебель, перегородки и колонны. Собрать это дороже всего (мебель проверяется на
/// стены и двери), поэтому собираем один раз на вид комнаты (`FloorPlan.lookStamp`), а за пальцем только поворачиваем.
struct RoomMaketScene {
    let outline: [PlanPoint]
    let ceiling: Double
    let walls: [RoomWall]
    let items: [RoomMaketItem]
    /// Перегородки кусками между проходами.
    fileprivate let partitions: [(start: PlanPoint, end: PlanPoint, pieces: [(PlanPoint, PlanPoint)])]
    fileprivate let columns: [(center: PlanPoint, footprint: [PlanPoint])]

    init(_ plan: FloorPlan) {
        outline = plan.outline
        ceiling = plan.ceilingHeight
        walls = RoomWalls.list(plan)
        items = plan.maketItems
        partitions = plan.partitions.map { ($0.start, $0.end, RoomMaket.passages($0, plan)) }
        columns = plan.columns.map { ($0.center, $0.footprint) }
    }

    /// Грани от дальних к ближним — в таком порядке их и рисовать. `turn` — поворот макета пальцем, радианы; `low` — дальние
    /// стены, которые всё равно рисуем кромкой: у квартиры за ними стоит соседняя комната.
    func faces(turn: Double, low: Set<Int> = []) -> [RoomMaketFace] { RoomMaket.faces(self, turn: turn, low: low) }
}

enum RoomMaket {
    /// Высота кромки ближних стен, м.
    static let rim = 0.12
    /// Высота перегородок, м: видно и саму перегородку, и комнату за ней.
    static let low = 1.1

    /// Высота на макете: стены чуть ниже настоящих — так виден весь пол.
    static func lift(_ z: Double) -> Double { min(max(z, 0), 3) * 0.8 }

    /// То же для одного кадра. Макет крутят или он в списке — держите `RoomMaketScene`.
    static func faces(_ plan: FloorPlan, turn: Double) -> [RoomMaketFace] { RoomMaketScene(plan).faces(turn: turn) }

    fileprivate static func faces(_ scene: RoomMaketScene, turn: Double, low lowered: Set<Int>) -> [RoomMaketFace] {
        let outline = scene.outline
        guard outline.count >= 3 else { return [] }
        // Зритель — справа‑снизу от плана: туда макет «глубже».
        let viewer = PlanPoint(x: cos(turn) + sin(turn), y: cos(turn) - sin(turn)) * 0.5.squareRoot()
        func depth(_ p: PlanPoint) -> Double { p.dot(viewer) }
        func lit(_ a: PlanPoint, _ b: PlanPoint) -> Bool {
            let d = b - a
            return abs(d.x * cos(turn) - d.y * sin(turn)) >= abs(d.x * sin(turn) + d.y * cos(turn))
        }
        func upright(_ kind: RoomMaketFace.Kind, _ a: PlanPoint, _ b: PlanPoint, _ low: Double, _ high: Double, _ index: Int) -> RoomMaketFace {
            RoomMaketFace(kind: kind, corners: [.init(at: a, z: low), .init(at: b, z: low), .init(at: b, z: high), .init(at: a, z: high)], index: index, lit: lit(a, b))
        }

        /// Коробка: бока, повёрнутые к зрителю, и крышка.
        func box(_ corners: [PlanPoint], _ side: RoomMaketFace.Kind, _ low: Double, _ high: Double, _ index: Int) -> [RoomMaketFace] {
            let center = Self.center(corners)
            let sides = corners.indices.compactMap { i -> RoomMaketFace? in
                let a = corners[i], b = corners[(i + 1) % corners.count], d = b - a
                var normal = PlanPoint(x: d.y, y: -d.x)
                if normal.dot(a - center) < 0 { normal = normal * -1 }
                return normal.dot(viewer) > 1e-6 ? upright(side, a, b, low, high, index) : nil
            }
            return sides + [RoomMaketFace(kind: .top, corners: corners.map { .init(at: $0, z: high) }, index: index)]
        }

        let walls = scene.walls.sorted { depth($0.middle) < depth($1.middle) }
        let items = scene.items
        func isFull(_ wall: RoomWall) -> Bool { wall.isBack(turn: turn) && !lowered.contains(wall.index) }
        var out = [RoomMaketFace(kind: .floor, corners: outline.map { .init(at: $0, z: 0) }, index: 0)]
        out += items.filter(\.isFlat).map { item in
            RoomMaketFace(kind: .rug, corners: item.corners.map { .init(at: $0, z: 0) }, index: item.id)
        }
        // Мебель и колонны — от дальних к ближним, из стоящих друг на друге — нижнее раньше.
        var solids = items.filter { !$0.isFlat }.map { item in
            Solid(center: item.center, bottom: item.bottom, faces: box(item.corners, .side, lift(item.bottom), lift(item.top), item.id))
        }
        solids += scene.columns.enumerated().map { index, column in
            Solid(center: column.center, bottom: 0, faces: box(column.footprint, .column, 0, lift(scene.ceiling), index))
        }
        solids.sort { a, b in
            let one = depth(a.center), two = depth(b.center)
            return one == two ? a.bottom < b.bottom : one < two
        }
        var screens = walls.filter { isFull($0) }.map { wall -> Screen in
            let openings = wall.openings.map { opening in
                upright(kind(opening), wall.point(opening.from), wall.point(opening.to), lift(opening.bottom), lift(opening.top), wall.index)
            }
            return Screen(start: wall.start, end: wall.end, faces: [upright(.wall, wall.start, wall.end, 0, lift(wall.height), wall.index)] + openings)
        }
        screens += scene.partitions.enumerated().map { index, wall in
            Screen(start: wall.start, end: wall.end, faces: wall.pieces.map { upright(.partition, $0.0, $0.1, 0, lift(low), index) })
        }
        screens.sort { depth(($0.start + $0.end) * 0.5) < depth(($1.start + $1.end) * 0.5) }
        for screen in screens {
            // У П‑образной комнаты стена выступа закрывает предметы за собой: их рисуем раньше неё.
            for solid in solids where hides(screen.start, screen.end, solid.center, viewer) { out += solid.faces }
            solids.removeAll { hides(screen.start, screen.end, $0.center, viewer) }
            out += screen.faces
        }
        for solid in solids { out += solid.faces }
        for wall in walls where !isFull(wall) {
            var from = 0.0
            func piece(_ kind: RoomMaketFace.Kind, to end: Double) {
                if end - from > 0.01 { out.append(upright(kind, wall.point(from), wall.point(end), 0, rim, wall.index)) }
                from = max(from, end)
            }
            for opening in wall.openings {
                piece(.rim, to: opening.from)
                piece(kind(opening), to: opening.to)
            }
            piece(.rim, to: wall.length)
        }
        return out
    }

    /// Что стоит на полу.
    private struct Solid {
        let center: PlanPoint
        let bottom: Double
        let faces: [RoomMaketFace]
    }

    /// Что закрывает пол за собой: дальняя стена или перегородка.
    private struct Screen {
        let start: PlanPoint
        let end: PlanPoint
        let faces: [RoomMaketFace]
    }

    private static func kind(_ opening: RoomWall.Opening) -> RoomMaketFace.Kind {
        switch opening.kind {
        case .window: return .window
        case .door: return .door
        case .opening, .wall: return .gap
        }
    }

    /// Перегородка кусками между проходами: где дверь или проём, стены нет.
    fileprivate static func passages(_ wall: PlanSegment, _ plan: FloorPlan) -> [(PlanPoint, PlanPoint)] {
        let length = wall.length, along = (wall.end - wall.start) * (1 / max(1e-9, length))
        let gaps = plan.partitionOpenings.filter { $0.kind != .window && PlanMath.distance(($0.start + $0.end) * 0.5, toSegment: wall.start, wall.end) < 0.25 }
            .map { opening -> (from: Double, to: Double) in
                let a = (opening.start - wall.start).dot(along), b = (opening.end - wall.start).dot(along)
                return (max(0, min(a, b)), min(length, max(a, b)))
            }.sorted { $0.from < $1.from }
        var pieces: [(PlanPoint, PlanPoint)] = [], from = 0.0
        for end in gaps + [(from: length, to: length)] {
            if end.from - from > 0.02 { pieces.append((wall.start + along * from, wall.start + along * end.from)) }
            from = max(from, end.to)
        }
        return pieces
    }

    static func center(_ corners: [PlanPoint]) -> PlanPoint { corners.reduce(PlanPoint(x: 0, y: 0), +) * (1 / Double(max(1, corners.count))) }

    /// Закрывает ли стена a—b точку пола: она на пути от точки к зрителю.
    private static func hides(_ a: PlanPoint, _ b: PlanPoint, _ point: PlanPoint, _ viewer: PlanPoint) -> Bool {
        let along = b - a, turn = viewer.cross(along)
        guard abs(turn) > 1e-9 else { return false }
        let to = a - point
        let distance = to.cross(along) / turn, place = to.cross(viewer) / turn
        return distance > 1e-6 && place >= 0 && place <= 1
    }

    /// Какой стены коснулись: верхняя грань под пальцем, а если попали мимо — ближняя стена не дальше 60 см (кромка тонкая).
    static func wall(atX x: Double, y: Double, faces: [RoomMaketFace], in projection: RoomMaketProjection) -> Int? {
        let touch = PlanPoint(x: x, y: y)
        for face in faces.reversed() where face.isWall {
            if PlanMath.contains(face.corners.map { projection.screen($0.at, z: $0.z) }, touch) { return face.index }
        }
        let floor = projection.floor(x: x, y: y)
        let near = faces.filter { $0.isWall && $0.corners.count == 4 }
            .map { (index: $0.index, distance: PlanMath.distance(floor, toSegment: $0.corners[0].at, $0.corners[1].at)) }
            .min { $0.distance < $1.distance }
        return near.flatMap { $0.distance < 0.6 ? $0.index : nil }
    }
}

extension RoomMaketItem {
    var center: PlanPoint { RoomMaket.center(corners) }
}

/// Изометрия макета комнаты: точка плана с высотой → точка экрана. Углы — те же, что у макета всего объекта
/// (`MaketProjection`), но без раскладки квартиры: координаты — самой комнаты.
struct RoomMaketProjection: Equatable {
    let turn: Double
    let center: PlanPoint
    private(set) var scale = 1.0
    private var shift = PlanPoint(x: 0, y: 0)

    /// Макет целиком — в прямоугольнике `width`×`height`: сверху место под подписи длин, по бокам — поля.
    init(_ plan: FloorPlan, turn: Double, width: Double, height: Double, top: Double = 34, side: Double = 16) {
        self.turn = turn
        let box = plan.bounds
        center = PlanPoint(x: (box.minX + box.maxX) / 2, y: (box.minY + box.maxY) / 2)
        let high = RoomMaket.lift(plan.ceilingHeight)
        let points = plan.outline.flatMap { [screen($0, z: 0), screen($0, z: high)] }
        guard let left = points.map(\.x).min(), let right = points.map(\.x).max(), let up = points.map(\.y).min(), let down = points.map(\.y).max() else { return }
        let fit = min(max(1, width - side * 2) / max(0.5, right - left), max(1, height - top - side) / max(0.5, down - up))
        scale = fit
        shift = PlanPoint(x: width / 2 - (left + right) / 2 * fit, y: top + (height - top - side) / 2 - (up + down) / 2 * fit)
    }

    func screen(_ p: PlanPoint, z: Double) -> PlanPoint {
        let d = p - center, c = cos(turn), s = sin(turn)
        let x = d.x * c - d.y * s, y = d.x * s + d.y * c
        return PlanPoint(x: (x - y) * 0.866, y: (x + y) * 0.58 - z * 0.95) * scale + shift
    }

    /// Точка пола под точкой экрана.
    func floor(x: Double, y: Double) -> PlanPoint {
        let raw = (PlanPoint(x: x, y: y) - shift) * (1 / scale)
        let a = raw.x / 0.866, b = raw.y / 0.58, c = cos(turn), s = sin(turn)
        let rx = (a + b) / 2, ry = (b - a) / 2
        return center + PlanPoint(x: rx * c + ry * s, y: -rx * s + ry * c)
    }
}
