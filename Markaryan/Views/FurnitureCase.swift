//
//  FurnitureCase.swift
//  Markaryan
//
//  Корпусная мебель, столы, ТВ, кухни и техника на наборе `FurnitureKit`: шкафы и купе, комоды, тумбы, стеллажи
//  с книгами, витрины, стенки, консоли, пеналы, навесные шкафы и полки, электрокамин, аквариум, пианино; столы
//  обеденные, журнальные, приставные, барные, рабочие; ТВ‑тумба с телевизором; кухонный гарнитур; холодильник,
//  посудомоечная машина, духовой шкаф, плита.
//

import SceneKit
import UIKit
import simd

/// Модели корпусной мебели, столов, ТВ, кухонь и техники. Оси — как у набора: x — ширина (по центру), z — глубина
/// (спинка у стены на −z, лицо к +z), y — вверх от пола. Габарит в плане — ровно width × depth: ручки, кромки и
/// свесы — внутри него. Главные поверхности — материал с diffuse ровно `spec.color`.
enum FurnitureCase {
    /// Готовая модель предмета группы (storage, table, desk, tv, kitchen, appliance) или nil — предмет не отсюда.
    static func build(_ spec: FurnitureSpec) -> SCNNode? {
        guard spec.width.isFinite, spec.depth.isFinite, spec.width > 0.02, spec.depth > 0.01, spec.ceiling.isFinite,
              spec.given?.isFinite ?? true else { return nil }
        switch spec.model {
        case "storage":
            return storage(spec)
        case "table", "desk":
            return table(spec)
        case "tv":
            return television(spec)
        case "kitchen":
            return kitchen(spec)
        case "appliance":
            return appliance(spec)
        case "plant":
            return plant(spec)
        case "mirror":
            // «Шкаф‑купе с зеркалом», «Шкаф с зеркалом» — шкаф с зеркальными дверьми; «Туалетный столик с зеркалом» — столик.
            if spec.kind == "storage", spec.has("шкаф", "купе", "гардероб") { return storage(spec) }
            if spec.kind == "table" || spec.kind == "desk", spec.has("стол", "трюмо") { return dressingTable(spec) }
            return nil
        default:
            return nil
        }
    }

    // MARK: - Материалы предмета

    /// Материалы одного предмета: создаются один раз и делятся между деталями.
    private struct Look {
        /// Главный (diffuse ровно spec.color); у дерева волокна вдоль u — крышки, полки, ящики.
        let main: SCNMaterial
        /// Главный для высоких деталей (двери, боковины, стойки): у дерева волокна вдоль v; у краски — тот же, что main.
        let tall: SCNMaterial
        /// Ручки и фурнитура.
        let grip: SCNMaterial
        /// Теневой зазор, цоколь, глубина ниш.
        let shadow: SCNMaterial
        let style: FurnitureKit.FrontStyle
        let handle: FurnitureKit.Handle
        /// Корпус светлый (по яркости цвета).
        let light: Bool
        let wood: Bool
    }

    /// Материалы по названию: дерево (шпон, массив) — рельеф волокон, глянец и эмаль — лак, иначе крашеный корпус.
    private static func materials(_ spec: FurnitureSpec, handle fallback: FurnitureKit.Handle = .bar, wood preferWood: Bool = false) -> Look {
        let wood = isWood(spec) || (preferWood && !isPainted(spec))
        let main: SCNMaterial
        let tall: SCNMaterial
        if wood {
            main = FurnitureLook.veneer(spec.color)
            tall = FurnitureLook.veneer(spec.color, vertical: true)
        } else {
            main = paint(spec)
            tall = main
        }
        let bright = luminance(spec.color)
        return Look(main: main, tall: tall, grip: grip(spec, bright: bright), shadow: FurnitureLook.gap(), style: frontStyle(spec),
                    handle: handleStyle(spec, fallback), light: bright > 0.55, wood: wood)
    }

    /// Крашеная поверхность цвета предмета: глянец, эмаль, матовая или полуматовая.
    private static func paint(_ spec: FurnitureSpec) -> SCNMaterial {
        if spec.has("глянц", "gloss") { return FurnitureLook.lacquer(spec.color, gloss: true) }
        if spec.has("эмал", "лакир", "лаков") { return FurnitureLook.lacquer(spec.color) }
        if spec.has("матов", "matte") { return FurnitureLook.body(spec.color, .matte) }
        return FurnitureLook.body(spec.color, .satin)
    }

    private static func isWood(_ spec: FurnitureSpec) -> Bool {
        spec.has("дуб", "орех", "дерев", "массив", "шпон", "ясен", "сосн", "берёз", "берез", "венге", "клён", "клен", "вишн",
                 "акаци", "wood", "oak", "walnut") || spec.hasWord("бук", "тик")
    }

    private static func isPainted(_ spec: FurnitureSpec) -> Bool {
        spec.has("глянц", "gloss", "эмал", "лакир", "лаков", "крашен", "мдф", "лдсп", "пластик", "бел")
    }

    /// Яркость цвета 0…1.
    private static func luminance(_ color: UIColor) -> CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        if color.getRed(&r, green: &g, blue: &b, alpha: &a) { return 0.2126 * r + 0.7152 * g + 0.0722 * b }
        var white: CGFloat = 0
        if color.getWhite(&white, alpha: &a) { return white }
        return 0.5
    }

    /// Ручки: металл по названию, иначе чёрные на светлом корпусе и шлифованная сталь на тёмном.
    private static func grip(_ spec: FurnitureSpec, bright: CGFloat) -> SCNMaterial {
        if spec.has("латун", "золот", "бронз", "brass", "gold") { return FurnitureLook.metal(.brass) }
        if spec.has("хром", "никел", "chrome") { return FurnitureLook.metal(.chrome) }
        if spec.has("лофт", "loft"), bright > 0.3 { return FurnitureLook.metal(.black) }
        return bright > 0.55 ? FurnitureLook.metal(.black) : FurnitureLook.metal(.brushed)
    }

    /// Фасады: классика — рамочные (филёнка), «рифлёные»/«реечные» — с ламелями, иначе гладкие.
    private static func frontStyle(_ spec: FurnitureSpec) -> FurnitureKit.FrontStyle {
        if spec.has("классич", "классик", "прованс", "кантри", "филён", "филен", "шейкер", "shaker", "неоклас") { return .framed }
        if spec.has("рифл", "реечн", "реек", "ламел", "fluted") { return .fluted }
        return .flat
    }

    /// Ручки: «без ручек» и Gola — нажатием, классика — кнопки, иначе fallback.
    private static func handleStyle(_ spec: FurnitureSpec, _ fallback: FurnitureKit.Handle) -> FurnitureKit.Handle {
        if spec.has("без ручек", "push", "tip-on", "гола", "gola") { return .push }
        if spec.has("прованс", "кантри", "классич", "классик", "винтаж", "ретро") { return .knob }
        return fallback
    }

    /// Ножки и каркас: «лофт»/«металл» — чёрный металл, у дерева — то же дерево, у крашеного — дерево по названию.
    private static func legMaterial(_ spec: FurnitureSpec, _ look: Look) -> SCNMaterial {
        if spec.has("лофт", "loft", "металл") { return FurnitureLook.metal(.black) }
        if spec.has("хром", "chrome") { return FurnitureLook.metal(.chrome) }
        if spec.has("латун", "золот", "brass", "gold") { return FurnitureLook.metal(.brass) }
        return look.wood ? look.tall : FurnitureLook.wood(spec.woodTone, vertical: true)
    }

    /// Вынос ручки от лица фасада: лицо отступает на столько от передней кромки габарита.
    private static func reach(_ handle: FurnitureKit.Handle) -> CGFloat {
        switch handle {
        case .bar: return 0.038
        case .knob: return 0.033
        case .edge: return 0.023
        case .push: return 0
        }
    }

    // MARK: - Детали

    private static let gap = FurnitureKit.Size.gap
    private static let boardT = FurnitureKit.Size.board
    private static let frontT = FurnitureKit.Size.front

    private static func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { max(low, min(high, value)) }

    /// Узел детали в точке (x, y, z), добавленный в root.
    @discardableResult
    private static func add(_ root: SCNNode, _ geometry: SCNGeometry, _ material: SCNMaterial,
                            _ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> SCNNode {
        let node = FurnitureKit.node(geometry, material, x: x, y: y, z: z)
        root.addChildNode(node)
        return node
    }

    /// Доска или брусок со скруглёнными рёбрами (1,5 мм), центр — в середине.
    private static func board(_ width: CGFloat, _ height: CGFloat, _ depth: CGFloat, radius: CGFloat = 0.0015) -> SCNGeometry {
        FurnitureMesh.roundedBox(max(0.002, width), max(0.002, height), max(0.002, depth), radius: radius, segments: 2)
    }

    /// Острый брусок (12 треугольников) — детали в тени и внутри.
    private static func block(_ width: CGFloat, _ height: CGFloat, _ depth: CGFloat) -> SCNGeometry {
        FurnitureMesh.box(max(0.002, width), max(0.002, height), max(0.002, depth))
    }

    /// Пустая группа в точке (x, y, z), повёрнутая вокруг y на yaw (лицо группы +z смотрит в (sin yaw, 0, cos yaw)).
    private static func mount(_ root: SCNNode, _ x: CGFloat, _ y: CGFloat, _ z: CGFloat, yaw: CGFloat = 0) -> SCNNode {
        let node = SCNNode()
        node.position = FurnitureKit.point(x, y, z)
        if yaw != 0 { node.eulerAngles.y = Float(yaw) }
        root.addChildNode(node)
        return node
    }

    /// Корпус: брусок от задней плоскости back глубиной depth (до задней стороны фасадов) и тёмная подложка по лицу —
    /// зазоры между фасадами читаются тенью.
    private static func carcass(_ root: SCNNode, _ look: Look, x: CGFloat = 0, from y0: CGFloat, to y1: CGFloat,
                                width: CGFloat, back: CGFloat, depth: CGFloat) {
        let h = max(0.02, y1 - y0), d = max(0.01, depth - 0.002), y = (y0 + y1) / 2
        add(root, board(width, h, d), look.tall, x, y, back + d / 2)
        add(root, block(width - 0.004, h - 0.004, 0.0015), look.shadow, x, y, back + depth - 0.00125)
    }

    /// Фасад (дверь, ящик): середина — (x, y), лицо — на z = face; ручка — at от середины фасада.
    @discardableResult
    private static func front(_ root: SCNNode, _ look: Look, x: CGFloat, y: CGFloat, face: CGFloat, width: CGFloat, height: CGFloat,
                              handle: FurnitureKit.Handle? = nil, at: CGPoint = .zero, length: CGFloat = 0.16, vertical: Bool = false,
                              style: FurnitureKit.FrontStyle? = nil, material: SCNMaterial? = nil) -> SCNNode {
        let w = max(0.03, width), h = max(0.03, height)
        let node = FurnitureKit.front(width: w, height: h, thickness: frontT, style: style ?? look.style,
                                      material: material ?? (h > w ? look.tall : look.main), handle: handle ?? look.handle,
                                      handleAt: at, handleLength: length, vertical: vertical, handleMaterial: look.grip)
        node.position = FurnitureKit.point(x, y, face - frontT)
        root.addChildNode(node)
        return node
    }

    /// Цоколь в тени: сзади — у стены (back), спереди — на recess глубже лица фасадов (face).
    private static func plinth(_ root: SCNNode, x: CGFloat = 0, y: CGFloat = 0, width: CGFloat, back: CGFloat, face: CGFloat,
                               height: CGFloat, recess: CGFloat = FurnitureKit.Size.plinthRecess, material: SCNMaterial? = nil) {
        let depth = max(0.06, face - back)
        let node = FurnitureKit.plinth(width: width, depth: depth, height: height, recess: recess, material: material)
        node.position = SCNVector3(node.position.x + Float(x), node.position.y + Float(y), node.position.z + Float(back + depth / 2))
        root.addChildNode(node)
    }

    /// Четыре деревянные конические ножки с лёгким развалом: верх — на высоте height, середина опоры — z.
    private static func taperedLegs(_ root: SCNNode, _ material: SCNMaterial, width: CGFloat, depth: CGFloat, height: CGFloat,
                                    z: CGFloat = 0, inset: CGFloat = 0.05, splay: CGFloat = 0.07, top: CGFloat = 0.04,
                                    bottom: CGFloat = 0.026, square: Bool = false) {
        let length = FurnitureKit.legLength(drop: height, splay: splay)
        let legs = FurnitureKit.legs(FurnitureMesh.taperedLeg(top: top, bottom: bottom, height: length, square: square, segments: 12),
                                     material, width: width, depth: depth, inset: inset, top: height, length: length, splay: splay)
        legs.position = FurnitureKit.point(0, 0, z)
        root.addChildNode(legs)
    }

    /// Опоры шкафа: «лофт»/«металл» — прямые металлические, иначе деревянные конические.
    private static func cabinetLegs(_ root: SCNNode, _ spec: FurnitureSpec, _ look: Look, width: CGFloat, depth: CGFloat,
                                    height: CGFloat, z: CGFloat = 0, inset: CGFloat = 0.05) {
        let material = legMaterial(spec, look)
        if spec.has("лофт", "loft", "металл") {
            taperedLegs(root, material, width: width, depth: depth, height: height, z: z, inset: inset, splay: 0, top: 0.022,
                        bottom: 0.022, square: true)
        } else {
            taperedLegs(root, material, width: width, depth: depth, height: height, z: z, inset: inset)
        }
    }

    /// Плита (крышка, полка, столешница): верх — на y, центр в плане — (x, z).
    @discardableResult
    private static func slab(_ root: SCNNode, _ material: SCNMaterial, width: CGFloat, depth: CGFloat, thickness: CGFloat,
                             top y: CGFloat, x: CGFloat = 0, z: CGFloat = 0, corner: CGFloat = 0.003, edge: CGFloat = 0.003) -> SCNNode {
        let t = max(0.004, thickness)
        let geometry = FurnitureMesh.slab(max(0.02, width), max(0.02, depth), thickness: t, corner: corner, edge: min(edge, t / 2),
                                          bottomEdge: min(0.0015, t / 4))
        return add(root, geometry, material, x, y - t / 2, z)
    }

    /// Стеклянная дверь: рамка в цвет корпуса и стекло; лицо — на z = face.
    private static func glassDoor(_ root: SCNNode, _ look: Look, glass: SCNMaterial, x: CGFloat, y: CGFloat, face: CGFloat,
                                  width: CGFloat, height: CGFloat, frame: CGFloat = 0.045, knobSide: CGFloat = 0) {
        let t = frontT, z = face - t / 2
        let f = min(frame, min(width, height) * 0.3)
        for side in [CGFloat(-1), 1] {
            add(root, board(f, height, t), look.tall, x + side * (width / 2 - f / 2), y, z)
        }
        for side in [CGFloat(-1), 1] {
            add(root, board(width - f * 2, f, t), look.main, x, y + side * (height / 2 - f / 2), z)
        }
        add(root, block(width - f * 2 + 0.006, height - f * 2 + 0.006, 0.005), glass, x, y, z - 0.002)
        if knobSide != 0, look.handle != .push {
            let grip = FurnitureKit.handle(look.handle == .knob ? .knob : .bar, length: 0.12, vertical: true, material: look.grip)
            grip.position = FurnitureKit.point(x + knobSide * (width / 2 - f / 2), y, face)
            root.addChildNode(grip)
        }
    }

    // MARK: - Растение

    /// Растение в кашпо: стебли в стороны, широкие листья по спирали — нижние лежат, верхние стоят. Пальма — один ствол и длинные
    /// узкие листья у макушки.
    private static func plant(_ spec: FurnitureSpec) -> SCNNode? {
        let size = min(max(min(spec.width, spec.depth), 0.1), 0.9), k = size / 0.5
        let tall = min(max(spec.given ?? 1.1, size * 0.8), spec.ceiling - 0.05)
        let palm = spec.has("пальм", "драцен", "юкк")
        let root = SCNNode(), r = size * 0.3, rim = min(0.38, tall * 0.32)
        var chance = Chance(spec, 23)
        let clay = FurnitureLook.ceramic(spec.color, glazed: false)
        let pot: [(CGFloat, CGFloat)] = [(0, 0), (r * 0.74, 0), (r * 0.78, 0.008), (r, rim - 0.012), (r, rim), (r * 0.92, rim), (r * 0.9, rim - 0.03)]
        add(root, FurnitureMesh.lathe(pot, segments: 32), clay, 0, 0, 0)
        add(root, FurnitureMesh.lathe([(r * 0.92, 0), (0, 0.006)], segments: 24), FurnitureLook.soil(), 0, rim - 0.028, 0)
        let bark = FurnitureLook.body(UIColor(red: 0.33, green: 0.27, blue: 0.18, alpha: 1), .matte)
        let leaves = [FurnitureLook.leaf(0), FurnitureLook.leaf(1)]
        for s in 0..<(palm ? 1 : size < 0.25 ? 2 : 3) {
            let foot = mount(root, 0, rim - 0.04, 0, yaw: CGFloat(s) * 2.2 + chance.range(-0.3, 0.3))
            let stem = mount(foot, palm ? 0 : 0.03 * k, 0, 0)
            stem.eulerAngles.z = -Float(palm ? 0.03 : chance.range(0.05, 0.16))
            let long = (tall - rim) * [0.9, 0.7, 0.52][s] * (palm ? 0.86 : 1), thick = (palm ? 0.02 : 0.009) * k
            add(stem, FurnitureMesh.lathe([(thick, 0), (thick * 0.6, long)], segments: 10), bark, 0, 0, 0)
            let count = palm ? 18 : 10 - s * 2
            for i in 0..<count {
                let t = CGFloat(i) / CGFloat(count - 1)
                let reach = (palm ? 0.44 - 0.1 * t : 0.23 - 0.08 * t) * k * chance.range(0.88, 1.08)
                let length = max(0.03, (reach * 100).rounded() / 100)
                let holder = mount(stem, 0, long * (palm ? 0.9 + 0.1 * t : 0.22 + 0.78 * t), 0, yaw: CGFloat(i) * 2.4 + chance.range(-0.25, 0.25))
                let leaf = FurnitureMesh.leaf(length: length, width: max(0.016, length * (palm ? 0.15 : 0.56)), fold: 0.3, curl: (palm ? 1.3 : 0.9) - 0.5 * t)
                let blade = add(holder, leaf, leaves[(i + s) % 2], 0, 0, thick * 0.6)
                blade.eulerAngles.x = -Float(0.25 + 0.85 * t + chance.range(-0.12, 0.12))
            }
        }
        return root
    }

    // MARK: - Сводная сетка

    /// Сводная сетка из брусков и призм (книги, клавиши, папки, одежда, товары): одна геометрия на материал,
    /// нормали плоские, UV в метрах.
    private struct Blocks {
        private(set) var positions: [SCNVector3] = []
        private(set) var normals: [SCNVector3] = []
        private(set) var coords: [CGPoint] = []
        private(set) var indices: [UInt32] = []

        var isEmpty: Bool { indices.isEmpty }

        /// Грани бруска: нормаль и оси u, v (u × v = нормаль, обход против часовой снаружи).
        private static let faces: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = [
            (SIMD3<Float>(0, 0, 1), SIMD3<Float>(1, 0, 0), SIMD3<Float>(0, 1, 0)),
            (SIMD3<Float>(0, 0, -1), SIMD3<Float>(-1, 0, 0), SIMD3<Float>(0, 1, 0)),
            (SIMD3<Float>(1, 0, 0), SIMD3<Float>(0, 0, -1), SIMD3<Float>(0, 1, 0)),
            (SIMD3<Float>(-1, 0, 0), SIMD3<Float>(0, 0, 1), SIMD3<Float>(0, 1, 0)),
            (SIMD3<Float>(0, 1, 0), SIMD3<Float>(1, 0, 0), SIMD3<Float>(0, 0, -1)),
            (SIMD3<Float>(0, -1, 0), SIMD3<Float>(1, 0, 0), SIMD3<Float>(0, 0, 1)),
        ]

        private mutating func quad(_ corners: [SIMD3<Float>], normal: SIMD3<Float>, uv: [CGPoint]) {
            let start = UInt32(positions.count)
            for i in 0..<4 {
                positions.append(SCNVector3(corners[i].x, corners[i].y, corners[i].z))
                normals.append(SCNVector3(normal.x, normal.y, normal.z))
                coords.append(uv[i])
            }
            indices += [start, start + 1, start + 2, start, start + 2, start + 3]
        }

        /// Брусок: центр, размеры; поворот вокруг y (yaw), перед ним наклон вокруг z (roll; плюс — верх к −x).
        mutating func box(_ cx: CGFloat, _ cy: CGFloat, _ cz: CGFloat, _ sx: CGFloat, _ sy: CGFloat, _ sz: CGFloat,
                          yaw: CGFloat = 0, roll: CGFloat = 0) {
            let half = SIMD3<Float>(Float(max(0.001, sx) / 2), Float(max(0.001, sy) / 2), Float(max(0.001, sz) / 2))
            let cosYaw = Float(cos(yaw)), sinYaw = Float(sin(yaw)), cosRoll = Float(cos(roll)), sinRoll = Float(sin(roll))
            let center = SIMD3<Float>(Float(cx), Float(cy), Float(cz))
            // Выражения с векторами — по шагам и с типами: одной строкой компилятор разбирает их слишком долго.
            func turn(_ v: SIMD3<Float>) -> SIMD3<Float> {
                let rx: Float = cosRoll * v.x - sinRoll * v.y
                let ry: Float = sinRoll * v.x + cosRoll * v.y
                let tx: Float = cosYaw * rx + sinYaw * v.z
                let tz: Float = cosYaw * v.z - sinYaw * rx
                return SIMD3<Float>(tx, ry, tz)
            }
            for (n, u, v) in Blocks.faces {
                let hn: Float = simd_dot(simd_abs(n), half), hu: Float = simd_dot(simd_abs(u), half), hv: Float = simd_dot(simd_abs(v), half)
                let base: SIMD3<Float> = n * hn, du: SIMD3<Float> = u * hu, dv: SIMD3<Float> = v * hv
                let left: SIMD3<Float> = base - du, right: SIMD3<Float> = base + du
                let local: [SIMD3<Float>] = [left - dv, right - dv, right + dv, left + dv]
                let uv = [CGPoint(x: CGFloat(-hu), y: CGFloat(hv)), CGPoint(x: CGFloat(hu), y: CGFloat(hv)),
                          CGPoint(x: CGFloat(hu), y: CGFloat(-hv)), CGPoint(x: CGFloat(-hu), y: CGFloat(-hv))]
                quad(local.map { turn($0) + center }, normal: turn(n), uv: uv)
            }
        }

        /// Призма по контуру в плане [(x, z)] (выпуклый многоугольник) от y0 до y1: стенки и крышки.
        mutating func prism(_ outline: [(CGFloat, CGFloat)], from y0: CGFloat, to y1: CGFloat) {
            let count = outline.count
            guard count >= 3 else { return }
            let points = outline.map { SIMD2<Float>(Float($0.0), Float($0.1)) }
            let centre = points.reduce(SIMD2<Float>(0, 0), +) / Float(count)
            let low = Float(y0), high = Float(y1)
            var run: Float = 0
            for i in 0..<count {
                let p = points[i], q = points[(i + 1) % count]
                let length = simd_length(q - p)
                if length < 1e-5 { continue }
                var n = SIMD3<Float>((q.y - p.y) / length, 0, -(q.x - p.x) / length)
                let mid = (p + q) / 2 - centre
                if n.x * mid.x + n.z * mid.y < 0 { n = -n }
                var corners = [SIMD3<Float>(p.x, low, p.y), SIMD3<Float>(q.x, low, q.y), SIMD3<Float>(q.x, high, q.y), SIMD3<Float>(p.x, high, p.y)]
                if simd_dot(simd_cross(corners[1] - corners[0], corners[2] - corners[0]), n) < 0 {
                    corners = [corners[1], corners[0], corners[3], corners[2]]
                }
                let uv = [CGPoint(x: CGFloat(run), y: CGFloat(-low)), CGPoint(x: CGFloat(run + length), y: CGFloat(-low)),
                          CGPoint(x: CGFloat(run + length), y: CGFloat(-high)), CGPoint(x: CGFloat(run), y: CGFloat(-high))]
                quad(corners, normal: n, uv: uv)
                run += length
            }
            for (y, up) in [(high, true), (low, false)] {
                let n = SIMD3<Float>(0, up ? 1 : -1, 0)
                let start = UInt32(positions.count)
                positions.append(SCNVector3(centre.x, y, centre.y))
                normals.append(SCNVector3(n.x, n.y, n.z))
                coords.append(CGPoint(x: CGFloat(centre.x), y: CGFloat(-centre.y)))
                for p in points {
                    positions.append(SCNVector3(p.x, y, p.y))
                    normals.append(SCNVector3(n.x, n.y, n.z))
                    coords.append(CGPoint(x: CGFloat(p.x), y: CGFloat(-p.y)))
                }
                for i in 0..<count {
                    let a = points[i] - centre, b = points[(i + 1) % count] - centre
                    // Знак y векторного произведения (a, 0, b) × … — по нему порядок обхода лицом к n.
                    let turn = a.y * b.x - a.x * b.y
                    let ia = start + 1 + UInt32(i), ib = start + 1 + UInt32((i + 1) % count)
                    if (turn > 0) == up { indices += [start, ia, ib] } else { indices += [start, ib, ia] }
                }
            }
        }

        func geometry() -> SCNGeometry {
            guard !indices.isEmpty else { return SCNGeometry() }
            let element: SCNGeometryElement
            if positions.count <= Int(UInt16.max) {
                element = SCNGeometryElement(indices: indices.map { UInt16($0) }, primitiveType: .triangles)
            } else {
                element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
            }
            return SCNGeometry(sources: [SCNGeometrySource(vertices: positions), SCNGeometrySource(normals: normals),
                                         SCNGeometrySource(textureCoordinates: coords)], elements: [element])
        }

        /// Узел сводной сетки в root (если она не пустая).
        func attach(_ root: SCNNode, _ material: SCNMaterial) {
            guard !isEmpty else { return }
            root.addChildNode(FurnitureKit.node(geometry(), material))
        }
    }

    /// Повторяемые случайности предмета (книги, листья, бутылки): одинаковые при каждой сборке.
    private struct Chance {
        private var dice: LivedIn.Dice
        init(_ spec: FurnitureSpec, _ k: Int) { dice = LivedIn.Dice(UInt64(spec.jitter(k) * 9_007_199_254_740_992)) }
        mutating func next() -> CGFloat { CGFloat(dice.next()) }
        mutating func range(_ low: CGFloat, _ high: CGFloat) -> CGFloat { low + (high - low) * CGFloat(dice.next()) }
        mutating func index(_ count: Int) -> Int { max(0, min(count - 1, Int(next() * CGFloat(count)))) }
    }

    /// Материалы корешков книг (сводных сеток по цвету).
    private static func bookMaterials() -> [SCNMaterial] { [0, 1, 2, 3, 5, 7].map { FurnitureLook.book($0) } }

    /// Ряд книг на полке от x0 до x1: группы стоя (4…12), стопки лёжа, наклонённая книга, пустоты.
    /// y — верх полки, back — задняя граница книг, maxH и maxD — предел высоты и глубины книг.
    private static func bookRow(_ groups: inout [Blocks], _ chance: inout Chance, from x0: CGFloat, to x1: CGFloat, y: CGFloat,
                                back: CGFloat, maxH: CGFloat, maxD: CGFloat) {
        guard maxH > 0.06, maxD > 0.05, x1 - x0 > 0.06, !groups.isEmpty else { return }
        var x = x0 + chance.range(0, 0.03)
        while x < x1 - 0.03 {
            let r = chance.next()
            if r < 0.1 && x1 - x > 0.3 {
                x += chance.range(0.06, 0.14)
                continue
            }
            if r < 0.24 && x1 - x > 0.28 {
                // Стопка: книги лежат, чуть развёрнуты.
                let width = chance.range(0.17, min(0.26, maxD + 0.04))
                let depth = min(maxD, width * 0.75)
                let count = Int(chance.range(2, 5))
                var level = y
                for _ in 0..<count {
                    let t = chance.range(0.022, 0.04)
                    if level + t > y + maxH * 0.6 { break }
                    let g = chance.index(groups.count)
                    groups[g].box(x + width / 2 + chance.range(-0.01, 0.01), level + t / 2, back + depth / 2, width, t, depth,
                                  yaw: chance.range(-0.1, 0.1))
                    level += t
                }
                x += width + 0.03
                continue
            }
            let count = Int(chance.range(4, 13))
            var lowest = maxH
            for _ in 0..<count {
                let t = chance.range(0.016, 0.042), h = maxH * chance.range(0.66, 0.97), d = maxD * chance.range(0.72, 1.0)
                if x + t > x1 { break }
                lowest = min(lowest, h)
                let g = chance.index(groups.count)
                groups[g].box(x + t / 2, y + h / 2, back + d / 2, t, h, d)
                x += t + 0.0012
            }
            if chance.next() < 0.35 && x1 - x > 0.12 {
                // Книга, прислонённая к соседней.
                let angle = chance.range(0.18, 0.4), t = chance.range(0.018, 0.03)
                let h = min(lowest, maxH * 0.8), d = maxD * 0.85
                let run = t * cos(angle) + h * sin(angle)
                if x + run < x1 {
                    let g = chance.index(groups.count)
                    groups[g].box(x + t / 2 * cos(angle) + h / 2 * sin(angle), y + t / 2 * sin(angle) + h / 2 * cos(angle),
                                  back + d / 2, t, h, d, roll: angle)
                    x += run + 0.02
                }
            }
            x += chance.range(0.01, 0.05)
        }
    }

    /// Керамика на полке (ваза, кувшин, чаша) — точёный силуэт.
    private static func vessel(_ root: SCNNode, _ material: SCNMaterial, x: CGFloat, y: CGFloat, z: CGFloat, height: CGFloat, kind: Int) {
        let h = max(0.05, height)
        let profile: [(CGFloat, CGFloat)]
        switch kind % 3 {
        case 0: profile = [(0, 0), (0.035, 0), (0.05, h * 0.35), (0.04, h * 0.75), (0.022, h * 0.92), (0.026, h), (0, h)]
        case 1: profile = [(0, 0), (0.05, 0), (0.07, h * 0.3), (0.075, h * 0.6), (0.06, h * 0.9), (0.055, h), (0, h)]
        default: profile = [(0, 0), (0.04, 0), (0.08, h * 0.55), (0.1, h), (0, h)]
        }
        add(root, FurnitureMesh.lathe(profile, segments: 14), material, x, y, z)
    }

    // MARK: - Шкафы, комоды, тумбы

    private static func storage(_ spec: FurnitureSpec) -> SCNNode {
        if spec.has("камин") { return fireplace(spec) }
        if spec.has("аквариум") { return aquarium(spec) }
        if spec.has("пианино", "фортепиан", "piano") { return piano(spec) }
        if spec.has("сейф") { return safe(spec) }
        if spec.has("сундук") { return chest(spec) }
        if spec.has("ширм") { return foldingScreen(spec) }
        if spec.has("шведск") { return wallBars(spec) }
        if spec.has("бегов") { return treadmill(spec) }
        if spec.has("велотренаж", "тренажер", "тренажёр") { return exerciseBike(spec) }
        if spec.has("сушилк") { return dryingRack(spec) }
        if spec.has("вешалк") { return coatStand(spec) }
        if spec.hasWord("шин", "шины", "колёс", "колес") { return tyreRack(spec) }
        if spec.has("гардеробн", "одежд") { return clothesSystem(spec) }
        if spec.has("инструмент") { return toolCabinet(spec) }
        if spec.has("документ", "архив", "картотек") { return documentCabinet(spec) }
        if spec.has("принтер") { return printerStand(spec) }
        if spec.has("тумб"), spec.has("офисн", "мобильн", "колёс", "колес") { return officePedestal(spec) }
        if spec.has("витрин") { return displayCabinet(spec) }
        if spec.has("буфет", "сервант") { return buffet(spec) }
        if spec.has("стенк") { return mediaWall(spec) }
        if spec.has("консол") { return console(spec) }
        if spec.has("пенал") { return tallUnit(spec) }
        if spec.has("прихож") { return hallWardrobe(spec) }
        if spec.has("купе") { return slidingWardrobe(spec, mirror: spec.has("зеркал")) }
        if spec.has("углов"), spec.width > 0.75, spec.depth > 0.75 { return cornerWardrobe(spec) }
        if spec.has("комод") { return dresser(spec) }
        if spec.has("обув") { return shoeCabinet(spec) }
        if spec.has("прикроват") { return nightstand(spec) }
        if spec.has("банкетк", "скамь") { return bench(spec) }
        if spec.isOpenShelving { return shelving(spec) }
        if spec.has("полк") { return wallShelf(spec) }
        let (base, top) = extent(spec)
        if base > 0.05 { return wallCabinet(spec) }
        if top - base >= 1.4 { return wardrobe(spec, mirror: spec.has("зеркал")) }
        return cabinet(spec)
    }

    /// Низ и верх по сегодняшним правилам (`spec.storage`, на верх ставит мелочи `LivedIn`), не выше потолка без 3 см.
    /// Навесной шкаф без высоты — 0,72 м (по названию «шкаф» вышло бы 2,2 м над отметкой 1,3 м).
    private static func extent(_ spec: FurnitureSpec) -> (base: CGFloat, top: CGFloat) {
        let s = spec.storage
        var height = s.height
        if s.base > 0.5, spec.given == nil, !spec.has("полк") { height = min(height, 0.72) }
        let top = min(s.base + height, spec.ceiling - 0.03)
        let base = min(s.base, max(0, top - 0.15))
        return (base, top)
    }

    /// Низ и верх предмета особой формы (камин, аквариум, пианино, сейф, сундук, сушилка, ширма): с высотой из
    /// концепции — как `extent`; без неё сегодняшнее правило дало бы 2,2 м, поэтому — естественная высота по виду.
    /// `LivedIn` на такие предметы без высоты мелочи не ставит (по его правилу верх 2,2 м), расхождения нет.
    private static func naturalExtent(_ spec: FurnitureSpec, height: CGFloat) -> (base: CGFloat, top: CGFloat) {
        let (base, top) = extent(spec)
        guard spec.given == nil else { return (base, top) }
        let natural = min(base + height, spec.ceiling - 0.03)
        return (min(base, max(0, natural - 0.15)), natural)
    }

    /// Распашной шкаф: цоколь в тени, двери по ~50 см с вертикальными ручками, антресоль от 2,27 м корпуса,
    /// два ряда ящиков внизу («с ящиками»), зеркальные вставки («с зеркалом»).
    private static func wardrobe(_ spec: FurnitureSpec, mirror: Bool) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec, handle: .bar)
        let w = spec.width
        let (base, top) = extent(spec)
        let face = spec.front - reach(look.handle)
        let socle: CGFloat = base < 0.05 ? 0.08 : 0
        let y0 = base + socle
        if socle > 0 { plinth(root, width: w, back: spec.back, face: face, height: socle) }
        carcass(root, look, from: y0, to: top, width: w, back: spec.back, depth: face - frontT - spec.back)
        let count = max(1, Int((w / 0.5).rounded()))
        let body = top - y0
        let mezzanine: CGFloat = body >= 2.27 ? clamp(body - 1.95, 0.32, 0.5) : 0
        let rows = spec.has("ящик") && body > 1.2 ? 2 : 0
        let drawer: CGFloat = 0.2
        let doorBottom = y0 + CGFloat(rows) * drawer
        let doorTop = top - mezzanine
        let glass: SCNMaterial? = mirror ? FurnitureLook.mirror() : nil
        let inset: CGFloat = look.handle == .knob ? 0.05 : 0.045
        for (i, column) in FurnitureKit.split(w, count: count).enumerated() {
            let side: CGFloat = count == 1 ? 1 : (i % 2 == 0 && i + 1 < count ? 1 : -1)
            let h = doorTop - doorBottom - gap
            let cy = (doorTop + doorBottom) / 2
            let hy = clamp(1.05, doorBottom + 0.22, doorTop - 0.22) - cy
            front(root, look, x: column.center, y: cy, face: face, width: column.width, height: h,
                  at: CGPoint(x: side * (column.width / 2 - inset), y: hy), length: 0.32, vertical: true)
            if let glass, mirrorDoor(i, count), column.width > 0.2 {
                add(root, block(column.width - 0.1, h - 0.16, 0.004), glass, column.center, cy, face + 0.002)
            }
            if mezzanine > 0 {
                let mh = mezzanine - gap
                front(root, look, x: column.center, y: doorTop + mezzanine / 2, face: face, width: column.width, height: mh,
                      at: CGPoint(x: side * (column.width / 2 - inset), y: -mh / 2 + 0.09), length: 0.12, vertical: true)
            }
        }
        for r in 0..<rows {
            let cy = y0 + drawer * (CGFloat(r) + 0.5)
            for column in FurnitureKit.split(w, count: max(1, (count + 1) / 2)) {
                front(root, look, x: column.center, y: cy, face: face, width: column.width, height: drawer - gap, length: 0.16,
                      material: look.main)
            }
        }
        return root
    }

    /// Зеркальные двери: одна — она, две — правая, три — средняя, больше — вторая и предпоследняя.
    private static func mirrorDoor(_ i: Int, _ count: Int) -> Bool {
        if count <= 2 { return i == count - 1 }
        if count == 3 { return i == 1 }
        return i == 1 || i == count - 2
    }

    /// Шкаф‑купе: боковины и крыша на всю глубину, цоколь в цвет корпуса, направляющие, двери в два ряда
    /// в алюминиевом профиле с раскладкой; «с зеркалом» — зеркальные двери через одну.
    private static func slidingWardrobe(_ spec: FurnitureSpec, mirror: Bool) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec)
        let w = spec.width, d = spec.depth
        let (base, top) = extent(spec)
        let profile = spec.has("чёрн", "черн", "лофт") ? FurnitureLook.metal(.black) : FurnitureLook.metal(.brushed)
        let h = top - base
        for sx in [CGFloat(-1), 1] {
            add(root, board(boardT, h, d), look.tall, sx * (w / 2 - boardT / 2), base + h / 2, 0)
        }
        let inner = w - boardT * 2
        add(root, board(inner, boardT, d), look.main, 0, top - boardT / 2, 0)
        let socle: CGFloat = base < 0.05 ? 0.07 : 0.02
        add(root, board(inner, socle, d - 0.012), look.main, 0, base + socle / 2, -0.006)
        let bodyH = top - boardT - base - socle
        add(root, block(inner, bodyH, d - 0.1), look.main, 0, base + socle + bodyH / 2, spec.back + (d - 0.1) / 2)
        // Направляющие сверху и снизу.
        add(root, board(inner, 0.012, 0.075, radius: 0.001), profile, 0, top - boardT - 0.006, spec.front - 0.045)
        add(root, board(inner, 0.008, 0.075, radius: 0.001), profile, 0, base + socle + 0.004, spec.front - 0.045)
        let count = max(2, Int((w / 0.95).rounded()))
        let overlap: CGFloat = 0.03
        let pw = (inner + CGFloat(count - 1) * overlap) / CGFloat(count)
        let y0 = base + socle + 0.008, y1 = top - boardT - 0.012
        let ph = y1 - y0
        let frame: CGFloat = 0.022
        let glass: SCNMaterial? = mirror ? FurnitureLook.mirror() : nil
        for i in 0..<count {
            let cx = -inner / 2 + pw / 2 + CGFloat(i) * (pw - overlap)
            let zc = spec.front - (i % 2 == 0 ? 0.018 : 0.05)
            let panel = mount(root, cx, y0 + ph / 2, zc)
            let mirrored = glass != nil && (count == 2 ? i == 1 : i % 2 == 1)
            add(panel, block(pw - frame * 2 + 0.004, ph - 0.06, 0.008), mirrored ? (glass ?? look.tall) : look.tall, 0, 0, 0)
            for sx in [CGFloat(-1), 1] {
                add(panel, board(frame, ph, 0.034, radius: 0.003), profile, sx * (pw / 2 - frame / 2), 0, 0)
            }
            for sy in [CGFloat(-1), 1] {
                add(panel, board(pw - frame * 2, 0.03, 0.022, radius: 0.001), profile, 0, sy * (ph / 2 - 0.015), 0)
            }
            if !mirrored {
                // Раскладка вставок: разделительные профили.
                for k in [CGFloat(-1), 1] {
                    add(panel, board(pw - frame * 2, 0.012, 0.016, radius: 0.001), profile, 0, k * ph * 0.3, 0)
                }
            }
        }
        return root
    }

    /// Угловой шкаф: пятигранный корпус (угол у стен — сзади слева), двери на скошенной грани, цоколь в тени.
    private static func cornerWardrobe(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec, handle: .bar)
        let w = spec.width, d = spec.depth
        let (base, top) = extent(spec)
        let wing = clamp(min(w, d) * 0.5, 0.35, 0.6)
        // Скос от B (слева у лица) к A (справа у бока); n — его внешняя нормаль.
        let ax = w / 2, az = -d / 2 + wing, bx = -w / 2 + wing, bz = d / 2
        let dx = ax - bx, dz = az - bz
        let length = max(0.01, (dx * dx + dz * dz).squareRoot())
        let nx = -dz / length, nz = dx / length
        let line = nx * ax + nz * az
        // Контур, у которого скос отодвинут внутрь на inset, а бок и лицо — на edge.
        func outline(_ inset: CGFloat, _ edge: CGFloat) -> [(CGFloat, CGFloat)] {
            let xr = w / 2 - edge, zf = d / 2 - edge
            let c = line - inset
            return [(-w / 2 + edge, -d / 2), (xr, -d / 2), (xr, (c - nx * xr) / nz), ((c - nz * zf) / nx, zf), (-w / 2 + edge, zf)]
        }
        let r = reach(look.handle)
        let socle: CGFloat = base < 0.05 ? 0.08 : 0
        let y0 = base + socle
        var body = Blocks()
        body.prism(outline(r + frontT, 0), from: y0, to: top)
        body.attach(root, look.tall)
        if socle > 0 {
            var foot = Blocks()
            foot.prism(outline(r + frontT + 0.05, 0.01), from: base, to: y0)
            foot.attach(root, look.shadow)
        }
        // Двери на скосе: узел в середине линии лица, его +z — нормаль скоса.
        let faceLine = line - r
        let fa = (w / 2, (faceLine - nx * w / 2) / nz), fb = ((faceLine - nz * d / 2) / nx, d / 2)
        let span = max(0.2, ((fa.0 - fb.0) * (fa.0 - fb.0) + (fa.1 - fb.1) * (fa.1 - fb.1)).squareRoot() - 0.05)
        let mid = mount(root, (fa.0 + fb.0) / 2, 0, (fa.1 + fb.1) / 2, yaw: atan2(nx, nz))
        let count = max(1, Int((span / 0.45).rounded()))
        let h = top - y0 - gap
        for (i, column) in FurnitureKit.split(span, count: count).enumerated() {
            let side: CGFloat = count == 1 ? -1 : (i % 2 == 0 && i + 1 < count ? 1 : -1)
            front(mid, look, x: column.center, y: y0 + h / 2 + gap / 2, face: 0, width: column.width, height: h,
                  at: CGPoint(x: side * (column.width / 2 - 0.045), y: clamp(1.05, y0 + 0.3, top - 0.3) - (y0 + h / 2)),
                  length: 0.32, vertical: true)
        }
        return root
    }

    /// Гардероб в прихожую: закрытый шкаф слева и открытая секция — штанга‑крючки с одеждой, полка для шапок,
    /// сиденье и полка для обуви.
    private static func hallWardrobe(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec, handle: .bar)
        let w = spec.width, d = spec.depth
        let (base, top) = extent(spec)
        let face = spec.front - reach(look.handle)
        let socle: CGFloat = base < 0.05 ? 0.06 : 0
        let closedW: CGFloat = w >= 1.0 ? clamp(w * 0.45, 0.45, 0.9) : 0
        let openW = w - closedW
        if closedW > 0 {
            let cx = -w / 2 + closedW / 2
            if socle > 0 { plinth(root, x: cx, width: closedW, back: spec.back, face: face, height: socle) }
            carcass(root, look, x: cx, from: base + socle, to: top, width: closedW, back: spec.back, depth: face - frontT - spec.back)
            let doors = closedW > 0.65 ? 2 : 1
            let cy = (base + socle + top) / 2
            for (i, column) in FurnitureKit.split(closedW, count: doors).enumerated() {
                let side: CGFloat = doors == 1 ? 1 : (i == 0 ? 1 : -1)
                front(root, look, x: cx + column.center, y: cy, face: face, width: column.width, height: top - base - socle - gap,
                      at: CGPoint(x: side * (column.width / 2 - 0.045), y: clamp(1.05 - cy, -0.4, 0.4)), length: 0.32, vertical: true)
            }
        }
        // Открытая секция.
        let ox = w / 2 - openW / 2
        let h = top - base
        add(root, board(boardT, h, d), look.tall, w / 2 - boardT / 2, base + h / 2, 0)
        if closedW == 0 { add(root, board(boardT, h, d), look.tall, -w / 2 + boardT / 2, base + h / 2, 0) }
        let inner = openW - boardT * (closedW == 0 ? 2 : 1)
        let ix = closedW == 0 ? 0 : ox - boardT / 2
        add(root, board(inner, boardT, d), look.main, ix, top - boardT / 2, 0)
        add(root, block(inner, h - boardT, 0.012), look.main, ix, base + (h - boardT) / 2, spec.back + 0.006)
        let hat = min(top - 0.28, base + 1.85)
        add(root, board(inner, boardT, d - 0.012), look.main, ix, hat - boardT / 2, 0.006)
        let seat = base + 0.47
        add(root, board(inner, 0.03, d - 0.012), look.main, ix, seat - 0.015, 0.006)
        add(root, board(inner, boardT, d - 0.012), look.main, ix, base + 0.1, 0.006)
        // Крючки и одежда.
        let hooks = max(2, Int(inner / 0.22))
        let chrome = FurnitureLook.metal(.chrome)
        var coats = [Blocks(), Blocks()]
        var chance = Chance(spec, 7)
        let hookY = hat - 0.14
        for k in 0..<hooks {
            let hx = ix - inner / 2 + inner * (CGFloat(k) + 0.5) / CGFloat(hooks)
            let points = [FurnitureKit.point(0, 0, 0), FurnitureKit.point(0, 0, 0.05), FurnitureKit.point(0, 0.03, 0.07)]
            add(root, FurnitureMesh.tube(points, radius: 0.005, bend: 0.015, sides: 8), chrome, hx, hookY, spec.back + 0.012)
            if k % 2 == 0, hookY - seat > 0.75 {
                let long = chance.range(0.62, min(0.9, hookY - seat - 0.08))
                let room = min(hx - (ix - inner / 2), ix + inner / 2 - hx) * 2 - 0.02
                let g = chance.index(coats.count)
                coats[g].box(hx, hookY + 0.02 - long / 2, spec.back + 0.08, min(chance.range(0.36, 0.44), room), long, 0.11)
                coats[g].box(hx, hookY + 0.015, spec.back + 0.06, 0.16, 0.06, 0.08)
            }
        }
        coats[0].attach(root, FurnitureLook.fabric(UIColor(red: 0.24, green: 0.27, blue: 0.33, alpha: 1), .linen, scale: 1.6))
        coats[1].attach(root, FurnitureLook.fabric(UIColor(red: 0.55, green: 0.47, blue: 0.38, alpha: 1), .linen, scale: 1.6))
        var shoes = [Blocks(), Blocks()]
        shoeRow(&shoes, &chance, from: ix - inner / 2 + 0.03, to: ix + inner / 2 - 0.03, y: base + 0.1 + boardT / 2, front: spec.front - 0.02,
                depth: d - 0.06, room: seat - 0.03 - base - 0.1)
        attachShoes(root, shoes)
        return root
    }

    /// Пары обуви носками к лицу на полке y (верх полки) от x0 до x1; room — свободная высота над полкой.
    private static func shoeRow(_ shoes: inout [Blocks], _ chance: inout Chance, from x0: CGFloat, to x1: CGFloat, y: CGFloat,
                                front: CGFloat, depth: CGFloat, room: CGFloat) {
        guard room > 0.06, depth > 0.15 else { return }
        var x = x0
        while x + 0.2 < x1 {
            if chance.next() < 0.25 {
                x += 0.12
                continue
            }
            let g = chance.index(shoes.count)
            let length = min(depth, chance.range(0.24, 0.28)), tall = min(room - 0.01, chance.range(0.06, 0.12))
            let zc = front - length / 2
            for s in 0..<2 {
                let sx = x + 0.045 + CGFloat(s) * 0.1
                shoes[g].box(sx, y + 0.012, zc, 0.085, 0.024, length)
                shoes[g].box(sx, y + 0.024 + tall / 2, zc - length * 0.22, 0.08, tall, length * 0.5)
                shoes[g].box(sx, y + 0.024 + tall * 0.25, zc + length * 0.25, 0.08, tall * 0.5, length * 0.45)
            }
            x += 0.22
        }
    }

    private static func attachShoes(_ root: SCNNode, _ shoes: [Blocks]) {
        let looks = [FurnitureLook.leather(UIColor(red: 0.2, green: 0.14, blue: 0.1, alpha: 1)),
                     FurnitureLook.plastic(UIColor(white: 0.9, alpha: 1), roughness: 0.6),
                     FurnitureLook.leather(UIColor(white: 0.12, alpha: 1))]
        for (i, group) in shoes.enumerated() { group.attach(root, looks[i % looks.count]) }
    }

    /// Комод: ножки, крышка со свесом, ряды ящиков (верхний ниже, нижний выше), от 1,1 м — два столбца;
    /// «пеленальный» — бортики над крышкой и матрасик.
    private static func dresser(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec, handle: .bar)
        let w = spec.width
        let (base, top) = extent(spec)
        let face = spec.front - max(0.012, reach(look.handle))
        let legH: CGFloat = base > 0.05 ? 0 : (top - base >= 0.6 ? 0.12 : 0.08)
        if legH > 0 {
            cabinetLegs(root, spec, look, width: w - 0.02, depth: face - spec.back, height: base + legH, z: (face + spec.back) / 2,
                        inset: 0.045)
        }
        let topT: CGFloat = 0.022
        let topDepth = face + 0.012 - spec.back
        slab(root, look.main, width: w, depth: topDepth, thickness: topT, top: top, z: spec.back + topDepth / 2, corner: 0.004)
        let y0 = base + legH, y1 = top - topT
        carcass(root, look, from: y0, to: y1, width: w - 0.02, back: spec.back, depth: face - frontT - spec.back)
        let bodyH = y1 - y0
        let rows = max(2, Int((bodyH / 0.22).rounded()))
        var weights = [CGFloat](repeating: 1, count: rows)
        weights[0] = 0.82
        weights[rows - 1] = 1.12
        let total = weights.reduce(0, +)
        var y = y1
        for r in 0..<rows {
            let h = bodyH * weights[r] / total
            let columns = (w >= 1.1 || (r == 0 && w >= 0.8)) ? 2 : 1
            for column in FurnitureKit.split(w - 0.02, count: columns) {
                front(root, look, x: column.center, y: y - h / 2, face: face, width: column.width, height: h - gap,
                      length: column.width < 0.5 ? 0.128 : 0.16, material: look.main)
            }
            y -= h
        }
        if spec.has("пеленальн") {
            // Бортики сзади и по бокам над крышкой, матрасик слева (справа остаётся место для мелочей).
            let rim: CGFloat = 0.09
            add(root, board(w, rim, boardT), look.main, 0, top + rim / 2, spec.back + boardT / 2)
            for sx in [CGFloat(-1), 1] {
                add(root, board(boardT, rim, topDepth - boardT), look.main, sx * (w / 2 - boardT / 2), top + rim / 2,
                    spec.back + boardT + (topDepth - boardT) / 2)
            }
            let padW = (w - boardT * 2) * 0.62, padD = topDepth - boardT - 0.01
            add(root, FurnitureMesh.cushion(padW, 0.03, padD, radius: 0.012, bulge: 0.006), FurnitureLook.bedding(),
                -w / 2 + boardT + padW / 2, top + 0.015, spec.back + boardT + padD / 2)
        }
        return root
    }

    /// Прикроватная тумба: ножки, крышка, один‑два ящика сверху и открытая ниша внизу.
    private static func nightstand(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec, handle: .bar)
        let w = spec.width
        let (base, top) = extent(spec)
        let height = top - base
        let face = spec.front - max(0.012, reach(look.handle))
        let legH: CGFloat = base > 0.05 ? 0 : clamp(height * 0.27, 0.1, 0.18)
        if legH > 0 {
            cabinetLegs(root, spec, look, width: w - 0.01, depth: face - spec.back, height: base + legH, z: (face + spec.back) / 2,
                        inset: 0.04)
        }
        let topT: CGFloat = 0.02
        let topDepth = face + 0.012 - spec.back
        slab(root, look.main, width: w, depth: topDepth, thickness: topT, top: top, z: spec.back + topDepth / 2, corner: 0.004)
        let y0 = base + legH, y1 = top - topT
        let inner = w - 0.02
        let depth = face - spec.back
        let zMid = spec.back + depth / 2
        for sx in [CGFloat(-1), 1] {
            add(root, board(boardT, y1 - y0, depth), look.tall, sx * (inner / 2 - boardT / 2), (y0 + y1) / 2, zMid)
        }
        let span = inner - boardT * 2
        add(root, board(span, boardT, depth), look.main, 0, y0 + boardT / 2, zMid)
        add(root, block(span, y1 - y0, 0.01), look.main, 0, (y0 + y1) / 2, spec.back + 0.005)
        let drawers = w >= 0.6 && height >= 0.5 ? 2 : 1
        let dh = clamp((y1 - y0) * 0.42, 0.12, 0.2)
        let shelf = max(y0 + 0.1, y1 - dh * CGFloat(drawers))
        add(root, board(span, boardT, depth - 0.002), look.main, 0, shelf - boardT / 2, zMid - 0.001)
        carcass(root, look, from: shelf, to: y1, width: span, back: spec.back, depth: depth - frontT - 0.0015)
        let fh = (y1 - shelf) / CGFloat(drawers)
        for k in 0..<drawers {
            front(root, look, x: 0, y: y1 - fh * (CGFloat(k) + 0.5), face: face - 0.0015, width: span - 0.004, height: fh - gap,
                  length: 0.128, material: look.main)
        }
        return root
    }

    /// Тумба, низкий шкаф, хайборд: ножки (до 1 м) или цоколь, крышка, ряд ящиков сверху, двери ниже.
    private static func cabinet(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec, handle: .bar)
        let w = spec.width
        let (base, top) = extent(spec)
        let height = top - base
        let face = spec.front - max(0.012, reach(look.handle))
        let onLegs = height <= 1.0 && !spec.has("цокол")
        let support: CGFloat = onLegs ? clamp(height * 0.16, 0.08, 0.15) : 0.07
        if onLegs {
            cabinetLegs(root, spec, look, width: w - 0.02, depth: face - spec.back, height: base + support, z: (face + spec.back) / 2,
                        inset: 0.045)
        } else {
            plinth(root, y: base, width: w, back: spec.back, face: face, height: support)
        }
        let topT: CGFloat = height <= 1.4 ? 0.022 : 0
        if topT > 0 {
            let topDepth = face + 0.012 - spec.back
            slab(root, look.main, width: w, depth: topDepth, thickness: topT, top: top, z: spec.back + topDepth / 2, corner: 0.004)
        }
        let y0 = base + support, y1 = top - topT
        let bodyW = topT > 0 ? w - 0.02 : w
        carcass(root, look, from: y0, to: y1, width: bodyW, back: spec.back, depth: face - frontT - spec.back)
        let bodyH = y1 - y0
        let doors = w <= 0.6 ? 1 : (w <= 1.3 ? 2 : (w <= 1.9 ? 3 : 4))
        let drawerH: CGFloat = bodyH >= 0.5 && !spec.has("без ящ") ? clamp(bodyH * 0.22, 0.13, 0.2) : 0
        let columns = FurnitureKit.split(bodyW, count: doors)
        if drawerH > 0 {
            for column in columns {
                front(root, look, x: column.center, y: y1 - drawerH / 2, face: face, width: column.width, height: drawerH - gap,
                      length: column.width < 0.5 ? 0.128 : 0.16, material: look.main)
            }
        }
        let dh = y1 - drawerH - y0
        let hy = min(dh / 2 - 0.1, max(0, 0.95 - (y0 + dh / 2)))
        for (i, column) in columns.enumerated() {
            let side: CGFloat = doors == 1 ? 1 : (i % 2 == 0 && i + 1 < doors ? 1 : -1)
            front(root, look, x: column.center, y: y0 + dh / 2, face: face, width: column.width, height: dh - gap,
                  at: CGPoint(x: side * (column.width / 2 - 0.04), y: hy), length: dh > 0.5 ? 0.16 : 0.128, vertical: true)
        }
        return root
    }

    /// Навесной шкаф: корпус на стене, двери с ручкой у нижнего края; широкий и низкий — подъёмный фасад;
    /// «стекл»/«витрин» — стеклянные двери.
    private static func wallCabinet(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec, handle: .bar)
        let w = spec.width
        let (base, top) = extent(spec)
        let h = top - base
        let face = spec.front - reach(look.handle)
        carcass(root, look, from: base, to: top, width: w, back: spec.back, depth: face - frontT - spec.back)
        let glass: SCNMaterial? = spec.has("стекл", "витрин") ? FurnitureLook.glass() : nil
        if w > 0.9, h < 0.5, glass == nil {
            front(root, look, x: 0, y: base + h / 2, face: face, width: w - gap, height: h - gap,
                  at: CGPoint(x: 0, y: -h / 2 + 0.04), length: min(0.4, w * 0.4), material: look.main)
            return root
        }
        let doors = w <= 0.6 ? 1 : max(2, Int((w / 0.5).rounded()))
        for (i, column) in FurnitureKit.split(w, count: doors).enumerated() {
            let side: CGFloat = doors == 1 ? 1 : (i % 2 == 0 && i + 1 < doors ? 1 : -1)
            if let glass {
                glassDoor(root, look, glass: glass, x: column.center, y: base + h / 2, face: face, width: column.width, height: h - gap,
                          knobSide: side)
            } else {
                front(root, look, x: column.center, y: base + h / 2, face: face, width: column.width, height: h - gap,
                      at: CGPoint(x: side * (column.width / 2 - 0.04), y: -h / 2 + 0.1), length: 0.128, vertical: true)
            }
        }
        return root
    }

    /// Обувница: цоколь, крышка, откидные секции с профилем‑ручкой сверху. «Скамья с обувницей», «полка для обуви» —
    /// открытая этажерка с обувью.
    private static func shoeCabinet(_ spec: FurnitureSpec) -> SCNNode {
        let look = materials(spec, handle: .edge)
        let (base, top) = extent(spec)
        if spec.has("скамь", "банкетк") || (spec.has("полк") && !spec.has("обувниц")) {
            return shoeRack(spec, look, base: base, top: top, seat: spec.has("скамь", "банкетк"))
        }
        let root = SCNNode()
        let w = spec.width
        let face = spec.front - max(0.012, reach(look.handle))
        let socle: CGFloat = base < 0.05 ? 0.06 : 0
        if socle > 0 { plinth(root, width: w, back: spec.back, face: face, height: socle, recess: 0.03) }
        let topT: CGFloat = 0.022
        let topDepth = face + 0.012 - spec.back
        slab(root, look.main, width: w, depth: topDepth, thickness: topT, top: top, z: spec.back + topDepth / 2, corner: 0.003)
        let y0 = base + socle, y1 = top - topT
        carcass(root, look, from: y0, to: y1, width: w - 0.01, back: spec.back, depth: face - frontT - spec.back)
        let bodyH = y1 - y0
        let rows = max(1, Int((bodyH / 0.32).rounded()))
        let h = bodyH / CGFloat(rows)
        let columns = FurnitureKit.split(w - 0.01, count: w >= 1.0 ? 2 : 1)
        for r in 0..<rows {
            for column in columns {
                front(root, look, x: column.center, y: y1 - h * (CGFloat(r) + 0.5), face: face, width: column.width, height: h - gap,
                      at: CGPoint(x: 0, y: h / 2 - 0.035), length: min(0.3, column.width * 0.5), material: look.main)
            }
        }
        return root
    }

    /// Открытая обувная этажерка или скамья: боковины, полки с парами обуви, сверху — крышка или сиденье.
    private static func shoeRack(_ spec: FurnitureSpec, _ look: Look, base: CGFloat, top: CGFloat, seat: Bool) -> SCNNode {
        let root = SCNNode()
        let w = spec.width, d = spec.depth
        let h = top - base
        for sx in [CGFloat(-1), 1] {
            add(root, board(boardT, h, d), look.tall, sx * (w / 2 - boardT / 2), base + h / 2, 0)
        }
        let inner = w - boardT * 2
        let topT: CGFloat = seat ? 0.03 : boardT
        add(root, board(inner, topT, d), look.main, 0, top - topT / 2, 0)
        let levels = max(1, Int(((h - topT - 0.04) / 0.2).rounded(.down)))
        let pitch = (h - topT - 0.04) / CGFloat(levels)
        var shoes = [Blocks(), Blocks(), Blocks()]
        var chance = Chance(spec, 5)
        for k in 0..<levels {
            let y = base + 0.04 + CGFloat(k) * pitch
            add(root, board(inner, 0.016, d - 0.02), look.main, 0, y - 0.008, 0)
            shoeRow(&shoes, &chance, from: -inner / 2 + 0.03, to: inner / 2 - 0.02, y: y, front: d / 2 - 0.025, depth: d - 0.05,
                    room: pitch - 0.02)
        }
        attachShoes(root, shoes)
        return root
    }

    /// Банкетка: мягкое сиденье цвета предмета на деревянной царге и ножках.
    private static func bench(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let w = spec.width, d = spec.depth
        let (base, top) = extent(spec)
        let wood = FurnitureLook.wood(spec.woodTone)
        let pad = clamp((top - base) * 0.28, 0.06, 0.12)
        let frameTop = top - pad
        add(root, board(w - 0.02, 0.06, d - 0.02, radius: 0.003), wood, 0, frameTop - 0.03, 0)
        taperedLegs(root, FurnitureLook.wood(spec.woodTone, vertical: true), width: w - 0.02, depth: d - 0.02,
                    height: frameTop - 0.06, inset: 0.04, splay: 0.05, top: 0.035, bottom: 0.024)
        add(root, FurnitureMesh.cushion(w, pad - 0.01, d, radius: 0.025, bulge: 0.01), spec.upholstery(), 0, frameTop + (pad - 0.01) / 2, 0)
        return root
    }

    // MARK: - Стеллажи и полки

    /// Стеллаж: металлический или лофт — на стойках, для игрушек — с корзинами, иначе книжный (у книжного шкафа
    /// нижний ряд за дверьми).
    private static func shelving(_ spec: FurnitureSpec) -> SCNNode {
        if spec.has("металл", "лофт", "loft") { return metalShelving(spec) }
        return bookcase(spec, doors: spec.has("шкаф"), toys: spec.has("игруш", "детск"))
    }

    /// Открытый короб стеллажа: боковины, задняя стенка и полки ровно на отметках `LivedIn.shelves` (верх полки).
    private static func openFrame(_ root: SCNNode, _ look: Look, _ spec: FurnitureSpec, base: CGFloat, height: CGFloat,
                                  backT: CGFloat) -> [CGFloat] {
        let w = spec.width, d = spec.depth
        let side: CGFloat = 0.022
        let levels = LivedIn.shelves(height: Double(height)).map { CGFloat($0) }
        for sx in [CGFloat(-1), 1] {
            add(root, board(side, height, d), look.tall, sx * (w / 2 - side / 2), base + height / 2, 0)
        }
        let inner = w - side * 2
        add(root, block(inner, height, backT), look.main, 0, base + height / 2, spec.back + backT / 2)
        let shelfD = d - backT
        for level in levels {
            add(root, board(inner, 0.025, shelfD), look.main, 0, base + level - 0.0125, spec.back + backT + shelfD / 2)
        }
        return levels
    }

    /// Книжный стеллаж: ряды книг не до конца (место для вазы или растения); «для игрушек» — ячейки с корзинами.
    private static func bookcase(_ spec: FurnitureSpec, doors: Bool, toys: Bool) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec, handle: .knob, wood: !toys)
        let w = spec.width, d = spec.depth
        let (base, top) = extent(spec)
        let height = top - base
        let backT: CGFloat = 0.015
        let levels = openFrame(root, look, spec, base: base, height: height, backT: backT)
        let inner = w - 0.044
        let shelfD = d - backT
        let rows = levels.count - 1
        var chance = Chance(spec, 3)
        if toys {
            // Перегородки и тканевые корзины в ячейках.
            let columns = max(1, Int((inner / 0.36).rounded()))
            let pitch = inner / CGFloat(columns)
            for c in 1..<max(1, columns) {
                let x = -inner / 2 + pitch * CGFloat(c)
                for k in 0..<rows {
                    let clear = levels[k + 1] - 0.025 - levels[k]
                    add(root, board(boardT, clear, shelfD), look.tall, x, base + levels[k] + clear / 2, spec.back + backT + shelfD / 2)
                }
            }
            let palette = [spec.accent, UIColor(red: 0.62, green: 0.72, blue: 0.78, alpha: 1), UIColor(red: 0.86, green: 0.8, blue: 0.68, alpha: 1),
                           UIColor(red: 0.6, green: 0.68, blue: 0.56, alpha: 1)]
            var bins = [Blocks](repeating: Blocks(), count: palette.count)
            for k in 0..<rows {
                let clear = levels[k + 1] - 0.025 - levels[k]
                for c in 0..<columns where clear > 0.12 {
                    if chance.next() < 0.3 { continue }
                    let x = -inner / 2 + pitch * (CGFloat(c) + 0.5)
                    let bh = min(clear - 0.03, 0.28)
                    bins[(k + c) % palette.count].box(x, base + levels[k] + bh / 2, spec.back + backT + shelfD / 2 + 0.01,
                                                      pitch - 0.04, bh, shelfD - 0.04)
                }
            }
            for (i, group) in bins.enumerated() { group.attach(root, FurnitureLook.fabric(palette[i], .linen, scale: 1.4)) }
            return root
        }
        let closed = doors && rows > 3 ? 1 : 0
        var groups = [Blocks](repeating: Blocks(), count: 6)
        let maxD = min(shelfD - 0.03, 0.23)
        for k in closed..<rows {
            let clear = levels[k + 1] - 0.025 - levels[k]
            if clear < 0.12 { continue }
            let span = inner - 0.02
            let fill = span * chance.range(0.5, 0.88)
            let x0 = chance.next() < 0.5 ? -span / 2 : span / 2 - fill
            bookRow(&groups, &chance, from: x0, to: x0 + fill, y: base + levels[k], back: spec.back + backT + 0.006,
                    maxH: min(clear - 0.025, 0.33), maxD: maxD)
        }
        let paper = bookMaterials()
        for (i, group) in groups.enumerated() { group.attach(root, paper[i % paper.count]) }
        if closed > 0 {
            let y0 = base + levels[0], y1 = base + levels[1] - 0.025
            let face = spec.front - reach(look.handle)
            add(root, block(inner, y1 - y0, 0.0015), look.shadow, 0, (y0 + y1) / 2, face - frontT - 0.001)
            let count = inner > 0.6 ? 2 : 1
            for (i, column) in FurnitureKit.split(inner, count: count).enumerated() {
                let side: CGFloat = count == 1 ? 1 : (i == 0 ? 1 : -1)
                front(root, look, x: column.center, y: (y0 + y1) / 2, face: face, width: column.width, height: y1 - y0 - gap,
                      at: CGPoint(x: side * (column.width / 2 - 0.045), y: (y1 - y0) / 2 - 0.08), length: 0.128, vertical: true)
            }
        }
        return root
    }

    /// Стеллаж на металлических стойках: полки цвета предмета на отметках `LivedIn.shelves`; «металлический» — короба
    /// и контейнеры, лофт — книги.
    private static func metalShelving(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let utility = spec.has("металлич", "гараж", "склад", "кладов")
        let look = materials(spec, wood: !utility)
        let w = spec.width, d = spec.depth
        let (base, top) = extent(spec)
        let height = top - base
        let levels = LivedIn.shelves(height: Double(height)).map { CGFloat($0) }
        let post = FurnitureLook.metal(spec.has("оцинк", "хром", "сталь") ? .brushed : .black)
        for sx in [CGFloat(-1), 1] {
            for sz in [CGFloat(-1), 1] {
                add(root, board(0.03, height, 0.03, radius: 0.002), post, sx * (w / 2 - 0.015), base + height / 2, sz * (d / 2 - 0.015))
            }
        }
        for level in levels {
            add(root, board(w - 0.004, 0.025, d - 0.004, radius: 0.002), look.main, 0, base + level - 0.0125, 0)
        }
        // Связи сзади крест‑накрест.
        let ya = base + levels[0], yb = base + levels[levels.count - 1] - 0.03
        for flip in [CGFloat(-1), 1] {
            let points = [FurnitureKit.point(-flip * (w / 2 - 0.03), ya, 0), FurnitureKit.point(flip * (w / 2 - 0.03), yb, 0)]
            add(root, FurnitureMesh.tube(points, radius: 0.004, sides: 6), post, 0, 0, spec.back + 0.008)
        }
        var chance = Chance(spec, 4)
        if utility {
            var boxes = [Blocks(), Blocks()]
            for k in 0..<(levels.count - 1) {
                let clear = levels[k + 1] - 0.025 - levels[k]
                if clear < 0.12 { continue }
                var x = -w / 2 + 0.05
                while x < w / 2 - 0.2 {
                    let bw = min(w / 2 - 0.04 - x, chance.range(0.22, 0.4))
                    let bh = min(clear - 0.03, chance.range(0.16, 0.28))
                    if chance.next() < 0.8 {
                        boxes[chance.index(2)].box(x + bw / 2, base + levels[k] + bh / 2, 0, bw, bh, d - 0.07)
                    }
                    x += bw + chance.range(0.02, 0.06)
                }
            }
            boxes[0].attach(root, FurnitureLook.plastic(UIColor(red: 0.62, green: 0.47, blue: 0.32, alpha: 1), roughness: 0.85))
            boxes[1].attach(root, FurnitureLook.plastic(UIColor(white: 0.32, alpha: 1), roughness: 0.5))
        } else {
            var groups = [Blocks](repeating: Blocks(), count: 6)
            for k in 0..<(levels.count - 1) {
                let clear = levels[k + 1] - 0.025 - levels[k]
                if clear < 0.12 { continue }
                let span = w - 0.08
                let fill = span * chance.range(0.45, 0.85)
                let x0 = chance.next() < 0.5 ? -span / 2 : span / 2 - fill
                bookRow(&groups, &chance, from: x0, to: x0 + fill, y: base + levels[k], back: spec.back + 0.02,
                        maxH: min(clear - 0.025, 0.33), maxD: min(d - 0.05, 0.23))
            }
            let paper = bookMaterials()
            for (i, group) in groups.enumerated() { group.attach(root, paper[i % paper.count]) }
        }
        return root
    }

    /// Полка на стене: открытый короб с книгами (глубже 15 см) или парящая доска.
    private static func wallShelf(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec, wood: true)
        let w = spec.width, d = spec.depth
        let (base, top) = extent(spec)
        let h = top - base
        if h < 0.12 || spec.has("парящ", "доска") {
            slab(root, look.main, width: w, depth: d, thickness: min(0.04, h), top: top, corner: 0.002)
            return root
        }
        for sx in [CGFloat(-1), 1] {
            add(root, board(boardT, h, d), look.tall, sx * (w / 2 - boardT / 2), base + h / 2, 0)
        }
        let inner = w - boardT * 2
        add(root, board(inner, boardT, d), look.main, 0, base + boardT / 2, 0)
        add(root, board(inner, boardT, d), look.main, 0, top - boardT / 2, 0)
        add(root, block(inner, h - boardT * 2, 0.008), look.main, 0, base + h / 2, spec.back + 0.004)
        if d >= 0.15, h >= 0.2 {
            var groups = [Blocks](repeating: Blocks(), count: 6)
            var chance = Chance(spec, 3)
            let fill = inner * chance.range(0.45, 0.75)
            bookRow(&groups, &chance, from: -inner / 2 + 0.01, to: -inner / 2 + fill, y: base + boardT, back: spec.back + 0.012,
                    maxH: min(h - boardT * 2 - 0.02, 0.3), maxD: min(d - 0.03, 0.22))
            let paper = bookMaterials()
            for (i, group) in groups.enumerated() { group.attach(root, paper[i % paper.count]) }
        }
        return root
    }

    // MARK: - Витрины, буфеты, стенки, консоли

    /// Открытый короб (витрина, ниша): боковины, дно и задняя стенка.
    private static func shell(_ root: SCNNode, _ look: Look, x: CGFloat = 0, from y0: CGFloat, to y1: CGFloat, width: CGFloat,
                              back: CGFloat, depth: CGFloat) {
        let h = max(0.05, y1 - y0)
        for sx in [CGFloat(-1), 1] {
            add(root, board(boardT, h, depth), look.tall, x + sx * (width / 2 - boardT / 2), y0 + h / 2, back + depth / 2)
        }
        add(root, board(width - boardT * 2, boardT, depth), look.main, x, y0 + boardT / 2, back + depth / 2)
        add(root, block(width - boardT * 2, h - boardT, 0.01), look.main, x, y0 + boardT + (h - boardT) / 2, back + 0.005)
    }

    /// Витрина: ножки, крышка, остеклённые двери, стеклянные полки с керамикой, ящик внизу у высокой.
    private static func displayCabinet(_ spec: FurnitureSpec) -> SCNNode {
        let (base, top) = extent(spec)
        if top - base < 0.6 { return cabinet(spec) }
        let root = SCNNode()
        let look = materials(spec, handle: .knob)
        let w = spec.width
        let face = spec.front - reach(look.handle)
        let legH: CGFloat = base < 0.05 ? 0.12 : 0
        if legH > 0 {
            cabinetLegs(root, spec, look, width: w - 0.02, depth: face - spec.back, height: base + legH, z: (face + spec.back) / 2,
                        inset: 0.04)
        }
        let topT: CGFloat = 0.025
        let topDepth = face + 0.012 - spec.back
        slab(root, look.main, width: w, depth: topDepth, thickness: topT, top: top, z: spec.back + topDepth / 2, corner: 0.004)
        let y0 = base + legH, y1 = top - topT
        let depth = face - frontT - spec.back
        let drawerH: CGFloat = y1 - y0 > 1.2 ? 0.18 : 0
        let low = y0 + drawerH
        shell(root, look, from: low, to: y1, width: w - 0.02, back: spec.back, depth: depth)
        if drawerH > 0 {
            carcass(root, look, from: y0, to: low, width: w - 0.02, back: spec.back, depth: depth)
            front(root, look, x: 0, y: y0 + drawerH / 2, face: face, width: w - 0.02 - gap, height: drawerH - gap, length: 0.16,
                  material: look.main)
        }
        let glass = FurnitureLook.glass()
        let inner = w - 0.02 - boardT * 2
        let clear = y1 - low - boardT
        let shelves = max(1, Int((clear / 0.36).rounded()) - 1)
        let pitch = clear / CGFloat(shelves + 1)
        let ceramic = FurnitureLook.ceramic()
        let accent = FurnitureLook.ceramic(spec.accent, glazed: false)
        var chance = Chance(spec, 11)
        let slots = max(1, Int(inner / 0.24))
        for k in 0...shelves {
            let y = low + boardT + CGFloat(k) * pitch
            if k > 0 {
                add(root, FurnitureMesh.slab(inner - 0.004, depth - 0.03, thickness: 0.008, edge: 0.002), glass, 0, y - 0.004,
                    spec.back + 0.015 + (depth - 0.03) / 2)
            }
            let room = min(pitch - 0.05, 0.3)
            for i in 0..<slots {
                if chance.next() > 0.75 { continue }
                let x = -inner / 2 + inner * (CGFloat(i) + 0.5) / CGFloat(slots) + chance.range(-0.02, 0.02)
                vessel(root, i % 2 == 0 ? ceramic : accent, x: x, y: y, z: spec.back + depth * 0.45, height: room * chance.range(0.55, 0.95),
                       kind: i + k)
            }
        }
        let doors = w > 0.6 ? 2 : 1
        for (i, column) in FurnitureKit.split(w - 0.02, count: doors).enumerated() {
            let side: CGFloat = doors == 1 ? 1 : (i == 0 ? 1 : -1)
            glassDoor(root, look, glass: glass, x: column.center, y: (low + y1) / 2, face: face, width: column.width,
                      height: y1 - low - gap, knobSide: side)
        }
        return root
    }

    /// Буфет и сервант: тумба с ящиками и дверьми, столешница, верх у стены с остеклёнными дверьми и тарелками
    /// (ниже 1,2 м — тумба).
    private static func buffet(_ spec: FurnitureSpec) -> SCNNode {
        let (base, top) = extent(spec)
        if top - base < 1.2 { return cabinet(spec) }
        let root = SCNNode()
        let look = materials(spec, handle: .knob)
        let w = spec.width
        let face = spec.front - reach(look.handle)
        let socle: CGFloat = 0.08
        plinth(root, y: base, width: w, back: spec.back, face: face, height: socle)
        let counter = base + min(0.86, (top - base) * 0.48)
        let topT: CGFloat = 0.025
        let topDepth = face + 0.012 - spec.back
        slab(root, look.main, width: w, depth: topDepth, thickness: topT, top: counter, z: spec.back + topDepth / 2, corner: 0.004)
        let y0 = base + socle, y1 = counter - topT
        carcass(root, look, from: y0, to: y1, width: w - 0.02, back: spec.back, depth: face - frontT - spec.back)
        let doors = w <= 0.7 ? 1 : (w <= 1.4 ? 2 : 3)
        let drawerH: CGFloat = 0.15
        let dh = y1 - drawerH - y0
        for (i, column) in FurnitureKit.split(w - 0.02, count: doors).enumerated() {
            front(root, look, x: column.center, y: y1 - drawerH / 2, face: face, width: column.width, height: drawerH - gap, length: 0.128,
                  material: look.main)
            let side: CGFloat = doors == 1 ? 1 : (i % 2 == 0 && i + 1 < doors ? 1 : -1)
            front(root, look, x: column.center, y: y0 + dh / 2, face: face, width: column.width, height: dh - gap,
                  at: CGPoint(x: side * (column.width / 2 - 0.05), y: dh / 2 - 0.08), length: 0.12, vertical: true)
        }
        // Верх: неглубокий шкаф у стены.
        let upperD = min(0.34, spec.depth * 0.68)
        let u0 = counter, u1 = top - 0.03
        slab(root, look.main, width: w - 0.01, depth: upperD + 0.012, thickness: 0.03, top: top, z: spec.back + (upperD + 0.012) / 2,
             corner: 0.003)
        let inside = upperD - frontT
        shell(root, look, from: u0, to: u1, width: w - 0.02, back: spec.back, depth: inside)
        let inner = w - 0.02 - boardT * 2
        let middle = u0 + (u1 - u0) * 0.5
        add(root, board(inner, boardT, inside - 0.01), look.main, 0, middle, spec.back + 0.005 + (inside - 0.01) / 2)
        // Тарелки стоят у задней стенки с наклоном.
        let ceramic = FurnitureLook.ceramic()
        let radius = min(0.12, (u1 - u0) * 0.5 / 2 - 0.03)
        let count = max(2, Int(inner / 0.27))
        let tilt: CGFloat = 0.2
        for level in [u0 + boardT, middle + boardT / 2] where radius > 0.05 {
            for i in 0..<count {
                let x = -inner / 2 + inner * (CGFloat(i) + 0.5) / CGFloat(count)
                let plate = add(root, FurnitureMesh.cylinder(radius: radius, height: 0.012, edge: 0.003, segments: 20), ceramic, x,
                                level + radius * cos(tilt) + 0.003, spec.back + 0.05)
                plate.eulerAngles.x = Float(CGFloat.pi / 2 - tilt)
            }
        }
        let glass = FurnitureLook.glass()
        let upperDoors = w > 0.7 ? 2 : 1
        for (i, column) in FurnitureKit.split(w - 0.02, count: upperDoors).enumerated() {
            let side: CGFloat = upperDoors == 1 ? 1 : (i == 0 ? 1 : -1)
            glassDoor(root, look, glass: glass, x: column.center, y: (u0 + u1) / 2, face: spec.back + upperD, width: column.width,
                      height: u1 - u0 - gap, knobSide: side)
        }
        return root
    }

    /// Плоский телевизор: панель в рамке (тёмной или casing) с экраном; задняя сторона — на z = back, низ — на y.
    /// Возвращает высоту.
    @discardableResult
    private static func tvPanel(_ root: SCNNode, width: CGFloat, x: CGFloat = 0, bottom y: CGFloat, back z: CGFloat,
                                casing: SCNMaterial? = nil) -> CGFloat {
        let w = max(0.3, width), h = w * 9 / 16
        let body: CGFloat = 0.028
        add(root, board(w, h, body, radius: 0.003), casing ?? FurnitureLook.plastic(UIColor(white: 0.07, alpha: 1), roughness: 0.4), x,
            y + h / 2, z + body / 2)
        add(root, block(w - 0.012, h - 0.018, 0.002), FurnitureLook.screen(), x, y + h / 2 + 0.003, z + body - 0.0005)
        return h
    }

    /// Стенка под ТВ: колонны по краям, низкая тумба и мост‑полка между ними, задняя панель ниши с телевизором.
    private static func mediaWall(_ spec: FurnitureSpec) -> SCNNode {
        let (base, top) = extent(spec)
        if spec.width < 1.8 || top - base < 1.4 { return cabinet(spec) }
        let root = SCNNode()
        let look = materials(spec, handle: .push)
        let w = spec.width, d = spec.depth
        let face = spec.front - reach(look.handle)
        let socle: CGFloat = 0.08
        let towerW = clamp(w * 0.18, 0.4, 0.6)
        let towerX = w / 2 - towerW / 2
        let lowTop = base + 0.5
        let bridgeH = min(0.4, (top - base) * 0.17)
        let nicheW = w - towerW * 2
        plinth(root, y: base, width: w, back: spec.back, face: face, height: socle)
        // Колонны: нижняя дверь до 1,1 м, верхняя выше.
        for sx in [CGFloat(-1), 1] {
            let x = sx * towerX
            carcass(root, look, x: x, from: base + socle, to: top, width: towerW, back: spec.back, depth: face - frontT - spec.back)
            let split = base + 1.1
            front(root, look, x: x, y: (base + socle + split) / 2, face: face, width: towerW - gap, height: split - base - socle - gap)
            front(root, look, x: x, y: (split + top) / 2, face: face, width: towerW - gap, height: top - split - gap)
        }
        // Низкая тумба: откидные фасады.
        let lowFace = face
        carcass(root, look, from: base + socle, to: lowTop, width: nicheW, back: spec.back, depth: lowFace - frontT - spec.back)
        let flaps = max(1, Int((nicheW / 0.6).rounded()))
        for column in FurnitureKit.split(nicheW, count: flaps) {
            front(root, look, x: column.center, y: (base + socle + lowTop) / 2, face: lowFace, width: column.width,
                  height: lowTop - base - socle - gap, material: look.main)
        }
        // Мост сверху: неглубокий, с откидными фасадами.
        let bridgeD = min(0.36, d)
        carcass(root, look, from: top - bridgeH, to: top, width: nicheW, back: spec.back, depth: bridgeD - frontT)
        for column in FurnitureKit.split(nicheW, count: max(1, flaps)) {
            front(root, look, x: column.center, y: top - bridgeH / 2, face: spec.back + bridgeD, width: column.width, height: bridgeH - gap,
                  material: look.main)
        }
        // Задняя панель ниши и телевизор.
        let panelH = top - bridgeH - lowTop
        add(root, board(nicheW - 0.004, panelH, 0.016), look.tall, 0, lowTop + panelH / 2, spec.back + 0.008)
        let tvW = min(nicheW - 0.24, 1.45)
        if tvW > 0.5 {
            tvPanel(root, width: tvW, bottom: lowTop + 0.14, back: spec.back + 0.05)
        }
        return root
    }

    /// Консоль: тонкая крышка, ножки или рама, ящики в царге и полка внизу; подвесная — короб с ящиками на стене.
    private static func console(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec, handle: .knob, wood: true)
        let w = spec.width, d = spec.depth
        let (base, top) = extent(spec)
        let topT: CGFloat = 0.03
        let topMaterial = spec.has("мрамор") ? FurnitureLook.marble() : look.main
        slab(root, topMaterial, width: w, depth: d, thickness: topT, top: top, corner: 0.004, edge: 0.004)
        let r = reach(look.handle)
        let apronH: CGFloat = min(0.13, (top - base) * 0.2)
        let face = spec.front - 0.03 - r
        let y1 = top - topT
        let floating = base > 0.05
        let bodyW = floating ? w - 0.02 : w - 0.1
        carcass(root, look, from: y1 - apronH, to: y1, width: bodyW, back: spec.back + 0.02, depth: face - frontT - spec.back - 0.02)
        let drawers = w >= 0.9 ? 2 : 1
        for column in FurnitureKit.split(bodyW, count: drawers) {
            front(root, look, x: column.center, y: y1 - apronH / 2, face: face, width: column.width, height: apronH - gap, length: 0.128,
                  material: look.main)
        }
        if floating { return root }
        let legs = legMaterial(spec, look)
        taperedLegs(root, legs, width: w, depth: d, height: y1, inset: 0.035, splay: 0, top: 0.04, bottom: 0.026, square: true)
        let shelfY = base + min(0.2, (top - base) * 0.25)
        add(root, board(w - 0.1, 0.022, d - 0.1), look.main, 0, shelfY, 0)
        return root
    }

    /// Пенал: кухонный — на цоколе от пола, двери в два‑три яруса; иначе (для ванной) — подвесной с открытой нишей
    /// и полотенцами между дверьми.
    private static func tallUnit(_ spec: FurnitureSpec, kitchen forced: Bool = false) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec, handle: .bar)
        let w = spec.width
        let kitchen = forced || spec.has("кухон", "кухн", "холодильн")
        var (base, top) = extent(spec)
        if kitchen {
            base = 0
            top = min(max(1.2, spec.given ?? (spec.model == "appliance" ? spec.applianceHeight : 2.2)), spec.ceiling - 0.03)
        }
        let face = spec.front - reach(look.handle)
        let socle: CGFloat = base < 0.05 ? 0.1 : 0
        if socle > 0 { plinth(root, width: w, back: spec.back, face: face, height: socle) }
        let y0 = base + socle
        let depth = face - frontT - spec.back
        if kitchen || top - y0 < 1.0 {
            carcass(root, look, from: y0, to: top, width: w, back: spec.back, depth: depth)
            let tiers: [CGFloat] = top - y0 > 1.9 ? [0.0, 0.42, 0.78, 1.0] : [0.0, 0.5, 1.0]
            for t in 0..<(tiers.count - 1) {
                let a = y0 + (top - y0) * tiers[t], b = y0 + (top - y0) * tiers[t + 1]
                let hy: CGFloat = t == 0 ? (b - a) / 2 - 0.12 : -(b - a) / 2 + 0.12
                front(root, look, x: 0, y: (a + b) / 2, face: face, width: w - gap, height: b - a - gap,
                      at: CGPoint(x: w / 2 - 0.045, y: hy), length: 0.16, vertical: true)
            }
            return root
        }
        // Подвесной пенал: верхняя и нижняя двери, между ними ниша с полотенцами.
        let nicheH = clamp((top - y0) * 0.2, 0.22, 0.34)
        let n0 = y0 + (top - y0) * 0.42, n1 = n0 + nicheH
        carcass(root, look, from: y0, to: n0, width: w, back: spec.back, depth: depth)
        carcass(root, look, from: n1, to: top, width: w, back: spec.back, depth: depth)
        shell(root, look, from: n0, to: n1, width: w, back: spec.back, depth: depth + frontT)
        front(root, look, x: 0, y: (y0 + n0) / 2, face: face, width: w - gap, height: n0 - y0 - gap,
              at: CGPoint(x: w / 2 - 0.045, y: (n0 - y0) / 2 - 0.1), length: 0.128, vertical: true)
        front(root, look, x: 0, y: (n1 + top) / 2, face: face, width: w - gap, height: top - n1 - gap,
              at: CGPoint(x: w / 2 - 0.045, y: -(top - n1) / 2 + 0.1), length: 0.128, vertical: true)
        let towel = FurnitureLook.bedding()
        let roll = min(0.05, (nicheH - boardT) / 2 - 0.01, (w - boardT * 2) / 6 - 0.005)
        let rolls = max(1, Int((w - boardT * 2) / (roll * 2 + 0.01)))
        for i in 0..<min(3, rolls) {
            let x = -(CGFloat(min(3, rolls)) - 1) * (roll + 0.006) + CGFloat(i) * (roll * 2 + 0.012)
            let node = add(root, FurnitureMesh.cylinder(radius: roll, height: depth * 0.8, edge: 0.01, segments: 16), towel, x,
                           n0 + boardT + roll, spec.back + depth * 0.15)
            node.eulerAngles.x = Float.pi / 2
        }
        return root
    }

    // MARK: - Офис и хозяйство

    /// Шкаф для документов: закрытый низ, сверху стеклянные двери, за ними полки с папками.
    private static func documentCabinet(_ spec: FurnitureSpec) -> SCNNode {
        let (base, top) = extent(spec)
        if top - base < 1.2 { return cabinet(spec) }
        let root = SCNNode()
        let look = materials(spec, handle: .bar)
        let w = spec.width
        let face = spec.front - reach(look.handle)
        let socle: CGFloat = 0.06
        plinth(root, y: base, width: w, back: spec.back, face: face, height: socle)
        let y0 = base + socle
        let split = y0 + min(0.78, (top - y0) * 0.4)
        let depth = face - frontT - spec.back
        carcass(root, look, from: y0, to: split, width: w, back: spec.back, depth: depth)
        let doors = w > 0.6 ? 2 : 1
        let columns = FurnitureKit.split(w, count: doors)
        for (i, column) in columns.enumerated() {
            let side: CGFloat = doors == 1 ? 1 : (i == 0 ? 1 : -1)
            front(root, look, x: column.center, y: (y0 + split) / 2, face: face, width: column.width, height: split - y0 - gap,
                  at: CGPoint(x: side * (column.width / 2 - 0.045), y: (split - y0) / 2 - 0.12), length: 0.128, vertical: true)
        }
        shell(root, look, from: split, to: top - boardT, width: w, back: spec.back, depth: depth)
        add(root, board(w, boardT, depth + frontT), look.main, 0, top - boardT / 2, spec.back + (depth + frontT) / 2)
        // Полки и папки‑регистраторы.
        let inner = w - boardT * 2
        let clear = top - boardT - split - boardT
        let shelves = max(1, Int((clear / 0.36).rounded()))
        let pitch = clear / CGFloat(shelves)
        let palette = [UIColor(red: 0.16, green: 0.22, blue: 0.36, alpha: 1), UIColor(white: 0.14, alpha: 1), UIColor(white: 0.85, alpha: 1)]
        var binders = [Blocks](repeating: Blocks(), count: palette.count)
        var chance = Chance(spec, 13)
        for k in 0..<shelves {
            let y = split + boardT + CGFloat(k) * pitch
            if k > 0 { add(root, board(inner, boardT, depth - 0.012), look.main, 0, y - boardT / 2, spec.back + 0.01 + (depth - 0.012) / 2) }
            let bh = min(pitch - 0.04, 0.32)
            var x = -inner / 2 + 0.01
            let end = -inner / 2 + inner * chance.range(0.6, 0.95)
            let tone = chance.index(palette.count)
            while x + 0.05 < end {
                binders[chance.next() < 0.75 ? tone : chance.index(palette.count)].box(x + 0.0255, y + bh / 2, spec.back + 0.01 + 0.15, 0.05, bh,
                                                                                         min(0.29, depth - 0.03))
                x += 0.052
            }
        }
        for (i, group) in binders.enumerated() { group.attach(root, FurnitureLook.plastic(palette[i], roughness: 0.55)) }
        let glass = FurnitureLook.glass()
        for (i, column) in columns.enumerated() {
            let side: CGFloat = doors == 1 ? 1 : (i == 0 ? 1 : -1)
            glassDoor(root, look, glass: glass, x: column.center, y: (split + top - boardT) / 2, face: face, width: column.width,
                      height: top - boardT - split - gap, knobSide: side)
        }
        return root
    }

    /// Инструментальный шкаф: стальной корпус цвета предмета, ящики с профилем‑ручкой внизу, двухстворчатый верх.
    private static func toolCabinet(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec, handle: .edge)
        let w = spec.width
        let (base, top) = extent(spec)
        let face = spec.front - reach(.edge)
        let socle: CGFloat = 0.05
        plinth(root, y: base, width: w, back: spec.back, face: face, height: socle, recess: 0.02)
        let y0 = base + socle
        carcass(root, look, from: y0, to: top, width: w, back: spec.back, depth: face - frontT - spec.back)
        let split = y0 + min(0.9, (top - y0) * 0.48)
        let rows = max(3, Int(((split - y0) / 0.15).rounded()))
        let h = (split - y0) / CGFloat(rows)
        for r in 0..<rows {
            front(root, look, x: 0, y: split - h * (CGFloat(r) + 0.5), face: face, width: w - gap, height: h - gap, handle: .edge,
                  at: CGPoint(x: 0, y: h / 2 - 0.02), length: w * 0.8, material: look.main)
        }
        let lever = FurnitureLook.metal(.chrome)
        for (i, column) in FurnitureKit.split(w, count: 2).enumerated() {
            front(root, look, x: column.center, y: (split + top) / 2, face: face, width: column.width, height: top - split - gap,
                  handle: .push, material: look.main)
            if i == 0 {
                // Рычаг замка: вынос 14 мм + радиус 7 мм — в пределах выноса профиля‑ручки (23 мм).
                let points = [FurnitureKit.point(0, 0, 0), FurnitureKit.point(0, 0, 0.014), FurnitureKit.point(0, -0.1, 0.014)]
                add(root, FurnitureMesh.tube(points, radius: 0.007, bend: 0.008, sides: 8), lever, column.center + column.width / 2 - 0.05,
                    (split + top) / 2 + 0.05, face)
            }
            // Вентиляционные прорези.
            for k in 0..<4 {
                add(root, block(column.width * 0.5, 0.008, 0.002), look.shadow, column.center, top - 0.12 - CGFloat(k) * 0.025, face + 0.0005)
            }
        }
        return root
    }

    /// Тумба под принтер: открытая ниша сверху с принтером, ящик и дверь ниже.
    private static func printerStand(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec, handle: .bar)
        let w = spec.width
        let (base, top) = extent(spec)
        let face = spec.front - max(0.012, reach(look.handle))
        let castor: CGFloat = base < 0.05 ? 0.05 : 0
        castors(root, width: w, back: spec.back, face: face, height: castor, y: base)
        let y0 = base + castor
        let topT: CGFloat = 0.022
        let topDepth = face + 0.012 - spec.back
        slab(root, look.main, width: w, depth: topDepth, thickness: topT, top: top, z: spec.back + topDepth / 2, corner: 0.003)
        let y1 = top - topT
        let depth = face - frontT - spec.back
        let niche = min(0.3, (y1 - y0) * 0.45)
        shell(root, look, from: y1 - niche, to: y1, width: w, back: spec.back, depth: depth + frontT)
        carcass(root, look, from: y0, to: y1 - niche, width: w, back: spec.back, depth: depth)
        let drawerH: CGFloat = 0.14
        let low = y1 - niche
        front(root, look, x: 0, y: low - drawerH / 2, face: face, width: w - gap, height: drawerH - gap, length: 0.128, material: look.main)
        let dh = low - drawerH - y0
        if dh > 0.12 {
            front(root, look, x: 0, y: y0 + dh / 2, face: face, width: w - gap, height: dh - gap,
                  at: CGPoint(x: w / 2 - 0.045, y: dh / 2 - 0.08), length: 0.128, vertical: true)
        }
        // Принтер в нише.
        let pw = min(w - boardT * 2 - 0.04, 0.42), ph = min(niche - boardT - 0.03, 0.2), pd = min(depth - 0.04, 0.36)
        if ph > 0.08 {
            let body = FurnitureLook.plastic(UIColor(white: 0.88, alpha: 1), roughness: 0.5)
            let py = low + boardT + ph / 2
            let pz = spec.back + 0.02 + pd / 2
            add(root, board(pw, ph, pd, radius: 0.01), body, 0, py, pz)
            add(root, block(pw * 0.7, 0.006, 0.06), FurnitureLook.plastic(UIColor(white: 0.2, alpha: 1)), 0, py - ph * 0.15, pz + pd / 2 - 0.02)
            add(root, block(pw * 0.25, 0.004, 0.05), FurnitureLook.screen(), pw * 0.28, py + ph / 2 + 0.002, pz + pd / 2 - 0.05)
        }
        return root
    }

    /// Колёсики под корпусом (тумба офисная, под принтер).
    private static func castors(_ root: SCNNode, width: CGFloat, back: CGFloat, face: CGFloat, height: CGFloat, y: CGFloat) {
        guard height > 0.01 else { return }
        let rubber = FurnitureLook.rubber()
        let r = height * 0.42
        for sx in [CGFloat(-1), 1] {
            for zz in [back + 0.05, face - 0.06] {
                let wheel = add(root, FurnitureMesh.cylinder(radius: r, height: 0.022, edge: 0.004, segments: 12), rubber, sx * (width / 2 - 0.05) + 0.011,
                                y + r, zz)
                wheel.eulerAngles.z = Float.pi / 2
                add(root, block(0.03, height - r, 0.03), FurnitureLook.metal(.black), sx * (width / 2 - 0.05), y + r + (height - r) / 2, zz)
            }
        }
    }

    /// Тумба офисная: три ящика (пенальный, средний, картотечный) на колёсиках.
    private static func officePedestal(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec, handle: .bar)
        let w = spec.width
        let (base, top) = extent(spec)
        let face = spec.front - max(0.012, reach(look.handle))
        let castor: CGFloat = base < 0.05 ? 0.055 : 0
        castors(root, width: w, back: spec.back, face: face, height: castor, y: base)
        let y0 = base + castor
        let topT: CGFloat = 0.022
        let topDepth = face + 0.012 - spec.back
        slab(root, look.main, width: w, depth: topDepth, thickness: topT, top: top, z: spec.back + topDepth / 2, corner: 0.003)
        let y1 = top - topT
        carcass(root, look, from: y0, to: y1, width: w - 0.01, back: spec.back, depth: face - frontT - spec.back)
        let bodyH = y1 - y0
        let parts: [CGFloat] = [0.2, 0.3, 0.5]
        var y = y1
        for share in parts {
            let h = bodyH * share
            front(root, look, x: 0, y: y - h / 2, face: face, width: w - 0.01 - gap, height: h - gap, at: CGPoint(x: 0, y: h / 2 - 0.045),
                  length: 0.128, material: look.main)
            y -= h
        }
        return root
    }

    /// Гардеробная система и стеллаж для одежды: открытые секции, штанги с одеждой, полки со стопками вещей.
    private static func clothesSystem(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec)
        let w = spec.width, d = spec.depth
        let (base, top) = extent(spec)
        let h = top - base
        let sections = max(1, Int((w / 0.8).rounded()))
        let pitch = (w - boardT) / CGFloat(sections)
        for i in 0...sections {
            add(root, board(boardT, h, d), look.tall, -w / 2 + boardT / 2 + CGFloat(i) * pitch, base + h / 2, 0)
        }
        let chrome = FurnitureLook.metal(.chrome)
        let topShelf = top - min(0.32, h * 0.15)
        var garments = [Blocks](repeating: Blocks(), count: 4)
        var folded = [Blocks](repeating: Blocks(), count: 3)
        var chance = Chance(spec, 9)
        for s in 0..<sections {
            let x0 = -w / 2 + boardT + CGFloat(s) * pitch, x1 = x0 + pitch - boardT
            let cx = (x0 + x1) / 2, span = x1 - x0
            add(root, board(span, boardT, d), look.main, cx, top - boardT / 2, 0)
            add(root, board(span, boardT, d - 0.01), look.main, cx, topShelf - boardT / 2, -0.005)
            add(root, board(span, boardT, d - 0.01), look.main, cx, base + 0.08, -0.005)
            if s % 2 == 0 || sections == 1 {
                // Штанга и одежда на плечиках.
                let railY = topShelf - 0.07
                add(root, FurnitureMesh.tube([FurnitureKit.point(x0, 0, 0), FurnitureKit.point(x1, 0, 0)], radius: 0.012, sides: 12), chrome,
                    0, railY, 0)
                let limit = railY - (base + 0.14)
                var x = x0 + 0.04
                while x < x1 - 0.05, limit > 0.3 {
                    let t = chance.range(0.025, 0.06)
                    let long = min(limit, chance.range(0.6, 1.1))
                    garments[chance.index(garments.count)].box(x + t / 2, railY - 0.03 - long / 2, 0, t, long, min(d - 0.06, chance.range(0.42, 0.5)))
                    x += t + chance.range(0.005, 0.03)
                }
            } else {
                // Полки со стопками сложенных вещей.
                let count = max(2, Int(((topShelf - base - 0.1) / 0.35).rounded()))
                let step = (topShelf - base - 0.08) / CGFloat(count)
                for k in 0..<count {
                    let y = base + 0.08 + boardT / 2 + CGFloat(k) * step
                    if k > 0 { add(root, board(span, boardT, d - 0.01), look.main, cx, y - boardT / 2, -0.005) }
                    let stackW = min(0.32, span / 2 - 0.03)
                    for side in [CGFloat(-1), 1] where stackW > 0.12 {
                        var level = y
                        let items = Int(chance.range(3, 7))
                        let g = chance.index(folded.count)
                        for _ in 0..<items {
                            let t = chance.range(0.03, 0.05)
                            if level + t > y + step - 0.06 { break }
                            folded[g].box(cx + side * (span / 4) + chance.range(-0.01, 0.01), level + t / 2, 0.02, stackW, t, min(d - 0.1, 0.3))
                            level += t
                        }
                    }
                }
            }
        }
        let cloth = [UIColor(red: 0.22, green: 0.25, blue: 0.32, alpha: 1), UIColor(red: 0.86, green: 0.83, blue: 0.77, alpha: 1),
                     UIColor(red: 0.55, green: 0.36, blue: 0.3, alpha: 1), UIColor(red: 0.4, green: 0.46, blue: 0.4, alpha: 1)]
        for (i, group) in garments.enumerated() { group.attach(root, FurnitureLook.fabric(cloth[i], .linen, scale: 1.5)) }
        for (i, group) in folded.enumerated() { group.attach(root, FurnitureLook.fabric(cloth[(i + 1) % cloth.count], .boucle, scale: 0.8)) }
        return root
    }

    /// Вешалка напольная: стойка с крючками‑рожками на круглом основании; широкая — штанга на раме с одеждой.
    private static func coatStand(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec, wood: true)
        let w = spec.width, d = spec.depth
        let (base, top) = extent(spec)
        let height = min(top - base, 1.9)
        if w >= 0.8 {
            // Штанга на раме: две стойки на опорах, перекладина, одежда.
            let metal = spec.has("дерев", "дуб", "орех") ? look.tall : FurnitureLook.metal(.black)
            for sx in [CGFloat(-1), 1] {
                let x = sx * (w / 2 - 0.03)
                add(root, FurnitureMesh.tube([FurnitureKit.point(x, 0.02, 0), FurnitureKit.point(x, height, 0)], radius: 0.014, sides: 12), metal, 0, base, 0)
                add(root, board(0.04, 0.03, d - 0.02, radius: 0.004), metal, x, base + 0.015, 0)
            }
            add(root, FurnitureMesh.tube([FurnitureKit.point(-w / 2 + 0.03, 0, 0), FurnitureKit.point(w / 2 - 0.03, 0, 0)], radius: 0.013, sides: 12),
                metal, 0, base + height - 0.015, 0)
            add(root, board(w - 0.1, 0.02, d - 0.06), look.main, 0, base + 0.17, 0)
            var garments = [Blocks](repeating: Blocks(), count: 3)
            var chance = Chance(spec, 9)
            var x = -w / 2 + 0.08
            while x < w / 2 - 0.1 {
                let t = chance.range(0.03, 0.06), long = chance.range(0.6, min(1.05, height - 0.4))
                garments[chance.index(3)].box(x + t / 2, base + height - 0.05 - long / 2, 0, t, long, min(d - 0.04, 0.46))
                x += t + chance.range(0.01, 0.04)
            }
            let cloth = [UIColor(red: 0.22, green: 0.25, blue: 0.32, alpha: 1), UIColor(red: 0.86, green: 0.83, blue: 0.77, alpha: 1),
                         UIColor(red: 0.55, green: 0.36, blue: 0.3, alpha: 1)]
            for (i, group) in garments.enumerated() { group.attach(root, FurnitureLook.fabric(cloth[i], .linen, scale: 1.5)) }
            return root
        }
        let radius = min(w, d) / 2
        add(root, FurnitureMesh.cylinder(radius: radius * 0.82, height: 0.025, edge: 0.008, segments: 28), look.main, 0, base, 0)
        add(root, FurnitureMesh.taperedLeg(top: 0.032, bottom: 0.045, height: height - 0.05, segments: 16), look.tall, 0, base + 0.025, 0)
        add(root, FurnitureMesh.lathe([(0, 0), (0.024, 0.012), (0.02, 0.035), (0, 0.045)], segments: 14), look.tall, 0, base + height - 0.045, 0)
        let hookY = base + height - 0.16
        let hooks = 6
        for k in 0..<hooks {
            let a = CGFloat(k) / CGFloat(hooks) * CGFloat.pi * 2 + 0.3
            let c = cos(a), s = sin(a)
            let reachOut = min(0.13, radius - 0.02)
            let points = [FurnitureKit.point(c * 0.012, 0, s * 0.012), FurnitureKit.point(c * reachOut * 0.7, 0.03, s * reachOut * 0.7),
                          FurnitureKit.point(c * reachOut, 0.09, s * reachOut)]
            add(root, FurnitureMesh.tube(points, radius: 0.008, bend: 0.03, sides: 8), look.tall, 0, hookY - CGFloat(k % 2) * 0.12, 0)
        }
        // Пальто на одном крючке.
        let coat = FurnitureLook.fabric(UIColor(red: 0.3, green: 0.3, blue: 0.33, alpha: 1), .linen, scale: 1.6)
        let coatH = min(0.95, height - 0.6)
        let coatAngle = CGFloat.pi / 2
        let cx = cos(coatAngle) * 0.11, cz = sin(coatAngle) * 0.11
        add(root, board(0.36, coatH, 0.1, radius: 0.03), coat, cx, hookY + 0.04 - coatH / 2, cz)
        return root
    }

    /// Стеллаж для шин: металлическая рама с двумя ярусами, на каждом шины лицом вперёд.
    private static func tyreRack(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec)
        let w = spec.width, d = spec.depth
        let (base, top) = extent(spec)
        let h = top - base
        for sx in [CGFloat(-1), 1] {
            for sz in [CGFloat(-1), 1] {
                add(root, board(0.035, h, 0.035, radius: 0.002), look.tall, sx * (w / 2 - 0.0175), base + h / 2, sz * (d / 2 - 0.0175))
            }
        }
        let rubber = FurnitureLook.rubber()
        let rim = FurnitureLook.metal(.brushed)
        let tierH = (h - 0.06) / 2
        let diameter = min(tierH - 0.06, (w - 0.08) / 2 - 0.01, 0.66)
        let tread = min(0.2, (d - 0.04) / 2)
        let radius = diameter / 2, inner = radius * 0.62
        let tyre: [(CGFloat, CGFloat)] = [(inner, 0.02), (inner + 0.012, 0), (radius - 0.03, 0), (radius, 0.03), (radius, tread - 0.03),
                                          (radius - 0.03, tread), (inner + 0.012, tread), (inner, tread - 0.02), (inner, 0.02)]
        for tier in 0..<2 {
            let y = base + 0.04 + CGFloat(tier) * (tierH + 0.02)
            // Две трубы‑ложемента вдоль яруса.
            for sz in [CGFloat(-1), 1] {
                add(root, FurnitureMesh.tube([FurnitureKit.point(-w / 2 + 0.035, 0, 0), FurnitureKit.point(w / 2 - 0.035, 0, 0)], radius: 0.014,
                                             sides: 10), look.main, 0, y, sz * (d / 2 - 0.0175))
            }
            guard diameter > 0.2, tread > 0.08 else { continue }
            let perRow = max(1, Int((w - 0.08) / (diameter + 0.01)))
            for i in 0..<perRow {
                let x = -(CGFloat(perRow) - 1) / 2 * (diameter + 0.01) + CGFloat(i) * (diameter + 0.01)
                for k in 0..<2 {
                    let z = -d / 2 + 0.02 + CGFloat(k) * tread
                    let wheel = add(root, FurnitureMesh.lathe(tyre, segments: 18, caps: false), rubber, x, y + 0.016 + radius, z)
                    wheel.eulerAngles.x = Float.pi / 2
                    let disc = add(root, FurnitureMesh.cylinder(radius: inner + 0.002, height: tread * 0.7, segments: 14), rim, x,
                                   y + 0.016 + radius, z + tread * 0.15)
                    disc.eulerAngles.x = Float.pi / 2
                }
            }
        }
        return root
    }

    /// Сушилка для белья: X‑опоры по краям, решётка струн сверху, откинутые крылья, полотенце.
    private static func dryingRack(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let w = spec.width, d = spec.depth
        let (base, top) = naturalExtent(spec, height: 1.0)
        let rail = FurnitureLook.lacquer(spec.color)
        let frame = FurnitureLook.metal(.brushed)
        let core = min(0.2, d / 2 - 0.08)
        let x0 = -w / 2 + 0.02, x1 = w / 2 - 0.02
        let y = top - 0.012
        // Рамка центральной решётки и струны.
        let outline = [FurnitureKit.point(x0, 0, -core), FurnitureKit.point(x1, 0, -core), FurnitureKit.point(x1, 0, core), FurnitureKit.point(x0, 0, core)]
        add(root, FurnitureMesh.tube(outline, radius: 0.01, bend: 0.02, closed: true, sides: 10), frame, 0, y, 0)
        let strings = max(3, Int(core * 2 / 0.06))
        for k in 1..<strings {
            let z = -core + core * 2 * CGFloat(k) / CGFloat(strings)
            add(root, FurnitureMesh.tube([FurnitureKit.point(x0, 0, 0), FurnitureKit.point(x1, 0, 0)], radius: 0.004, sides: 6), rail, 0, y, z)
        }
        // Крылья: опущены наружу.
        for side in [CGFloat(-1), 1] {
            for k in 1...3 {
                let t = CGFloat(k) / 3
                let z = side * (core + (d / 2 - 0.02 - core) * t)
                add(root, FurnitureMesh.tube([FurnitureKit.point(x0, 0, 0), FurnitureKit.point(x1, 0, 0)], radius: 0.004, sides: 6), rail, 0,
                    y - 0.16 * t, z)
            }
            let edgeZ = side * (d / 2 - 0.02)
            for x in [x0, x1] {
                add(root, FurnitureMesh.tube([FurnitureKit.point(x, y, side * core), FurnitureKit.point(x, y - 0.16, edgeZ)], radius: 0.006, sides: 8),
                    frame, 0, 0, 0)
            }
        }
        // X‑опоры.
        for x in [x0 + 0.03, x1 - 0.03] {
            for side in [CGFloat(-1), 1] {
                add(root, FurnitureMesh.tube([FurnitureKit.point(x, base + 0.01, side * (d / 2 - 0.04)), FurnitureKit.point(x, y, -side * core)],
                                             radius: 0.008, sides: 8), frame, 0, 0, 0)
            }
        }
        // Полотенце через струну.
        let towel = FurnitureLook.fabric(spec.accent, .linen, scale: 1.2)
        let path: [(CGFloat, CGFloat)] = [(-0.05, -0.3), (-0.012, -0.004), (0.012, -0.004), (0.05, -0.26)]
        add(root, FurnitureMesh.sheet(path, width: min(0.5, w * 0.3), thickness: 0.006, bend: 0.02), towel, -w * 0.18, y, 0)
        return root
    }

    /// Шведская стенка: две стойки на кронштейнах у стены, перекладины через 16 см.
    private static func wallBars(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec, wood: true)
        let w = spec.width, d = spec.depth
        let (base, top) = extent(spec)
        let h = top - base
        let stileD = min(0.09, d * 0.6), stileT: CGFloat = 0.035
        let stand = max(0.0, d - stileD - 0.005)
        let zc = spec.back + stand + stileD / 2
        for sx in [CGFloat(-1), 1] {
            add(root, board(stileT, h, stileD, radius: 0.004), look.tall, sx * (w / 2 - stileT / 2), base + h / 2, zc)
            if stand > 0.01 {
                for y in [base + 0.25, top - 0.15] {
                    add(root, block(0.03, 0.06, stand), look.main, sx * (w / 2 - stileT / 2), y, spec.back + stand / 2)
                }
            }
        }
        let span = w - stileT * 2 + 0.01
        let rungs = max(3, Int(((h - 0.25) / 0.16).rounded(.down)))
        for k in 0..<rungs {
            let rung = add(root, FurnitureMesh.cylinder(radius: 0.016, height: span, segments: 12), look.main, span / 2, base + 0.15 + CGFloat(k) * 0.16, zc)
            rung.eulerAngles.z = Float.pi / 2
        }
        return root
    }

    /// Беговая дорожка: дека с полотном, кожух мотора цвета предмета, стойки с поручнями и пульт (пульт — к +x).
    private static func treadmill(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let w = spec.width, d = spec.depth
        let (base, top) = extent(spec)
        let shell = FurnitureLook.plastic(spec.color, roughness: 0.4)
        let dark = FurnitureLook.plastic(UIColor(white: 0.1, alpha: 1), roughness: 0.5)
        let metal = FurnitureLook.metal(.black)
        let deckTop = base + 0.2
        let hoodL = min(0.34, w * 0.2)
        let deckL = w - hoodL
        let deckX = -w / 2 + deckL / 2
        add(root, board(deckL, 0.12, d - 0.06, radius: 0.01), dark, deckX, deckTop - 0.07, 0)
        add(root, block(deckL - 0.08, 0.01, d - 0.22), FurnitureLook.rubber(), deckX, deckTop - 0.005, 0)
        for sz in [CGFloat(-1), 1] {
            add(root, board(deckL, 0.03, 0.07, radius: 0.006), shell, deckX, deckTop - 0.01, sz * (d / 2 - 0.065))
        }
        add(root, board(hoodL, 0.2, d - 0.04, radius: 0.04), shell, w / 2 - hoodL / 2, base + 0.1, 0)
        let postX0 = w / 2 - hoodL * 0.5, postX1 = w / 2 - hoodL - 0.05
        let consoleY = min(top - 0.08, base + 1.3)
        for sz in [CGFloat(-1), 1] {
            let z = sz * (d / 2 - 0.05)
            add(root, FurnitureMesh.tube([FurnitureKit.point(postX0, base + 0.15, z), FurnitureKit.point(postX1, consoleY - 0.05, z)], radius: 0.025,
                                         sides: 12), shell, 0, 0, 0)
            add(root, FurnitureMesh.tube([FurnitureKit.point(postX1, consoleY - 0.2, z), FurnitureKit.point(postX1 - 0.32, consoleY - 0.24, z)],
                                         radius: 0.016, sides: 10), metal, 0, 0, 0)
        }
        add(root, board(0.2, 0.1, d - 0.1, radius: 0.02), shell, postX1 - 0.02, consoleY, 0)
        add(root, block(0.004, 0.06, min(0.3, d - 0.2)), FurnitureLook.screen(), postX1 - 0.122, consoleY + 0.005, 0)
        let roller = add(root, FurnitureMesh.cylinder(radius: 0.035, height: d - 0.08, segments: 14), dark, -w / 2 + 0.04, base + 0.04,
                         -(d - 0.08) / 2)
        roller.eulerAngles.x = Float.pi / 2
        return root
    }

    /// Велотренажёр: опоры‑полозья, рама, маховик в кожухе цвета предмета, седло, руль с пультом (руль — к +x).
    private static func exerciseBike(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let w = spec.width, d = spec.depth
        let (base, top) = extent(spec)
        let shell = FurnitureLook.plastic(spec.color, roughness: 0.4)
        let metal = FurnitureLook.metal(.black)
        let chrome = FurnitureLook.metal(.chrome)
        let height = min(top - base, 1.35)
        let foot = min(0.24, d / 2 - 0.02)
        for x in [-w / 2 + 0.05, w / 2 - 0.05] {
            add(root, FurnitureMesh.bar([FurnitureKit.point(x, 0.03, -foot), FurnitureKit.point(x, 0.03, foot)], width: 0.06, height: 0.05,
                                        corner: 0.01), metal, 0, base, 0)
        }
        let seatX = -w / 2 + w * 0.3
        let hubX = w / 2 - w * 0.3, hubY = base + 0.3
        let frame = [FurnitureKit.point(-w / 2 + 0.05, base + 0.05, 0), FurnitureKit.point(seatX + 0.04, base + 0.42, 0),
                     FurnitureKit.point(hubX, hubY + 0.1, 0), FurnitureKit.point(w / 2 - 0.05, base + 0.05, 0)]
        add(root, FurnitureMesh.tube(frame, radius: 0.025, bend: 0.06, sides: 12), shell, 0, 0, 0)
        let wheelR = min(0.26, hubY - base - 0.04)
        let housing = add(root, FurnitureMesh.cylinder(radius: wheelR, height: 0.09, edge: 0.02, segments: 28), shell, hubX, hubY, -0.045)
        housing.eulerAngles.x = Float.pi / 2
        for side in [CGFloat(-1), 1] {
            add(root, block(0.03, 0.16, 0.02), chrome, hubX - 0.05, hubY - 0.05, side * 0.06)
            add(root, block(0.1, 0.025, 0.06), FurnitureLook.rubber(), hubX - 0.08, hubY - 0.13, side * 0.1)
        }
        let seatY = base + height * 0.66
        add(root, FurnitureMesh.tube([FurnitureKit.point(seatX + 0.04, base + 0.42, 0), FurnitureKit.point(seatX, seatY - 0.03, 0)], radius: 0.018,
                                     sides: 10), chrome, 0, 0, 0)
        add(root, FurnitureMesh.cushion(0.27, 0.06, 0.2, radius: 0.025, bulge: 0.012), FurnitureLook.leather(UIColor(white: 0.08, alpha: 1)),
            seatX, seatY, 0)
        let barX = w / 2 - 0.12, barY = base + height - 0.12
        add(root, FurnitureMesh.tube([FurnitureKit.point(hubX + 0.06, hubY + 0.15, 0), FurnitureKit.point(barX, barY, 0)], radius: 0.022,
                                     sides: 10), shell, 0, 0, 0)
        let gz = min(0.2, d / 2 - 0.03)
        let grip = [FurnitureKit.point(barX - 0.14, barY - 0.02, -gz), FurnitureKit.point(barX, barY, -gz + 0.02),
                    FurnitureKit.point(barX, barY, gz - 0.02), FurnitureKit.point(barX - 0.14, barY - 0.02, gz)]
        add(root, FurnitureMesh.tube(grip, radius: 0.014, bend: 0.04, sides: 10), metal, 0, 0, 0)
        add(root, board(0.08, 0.1, 0.2, radius: 0.015), shell, barX + 0.02, barY + 0.07, 0)
        add(root, block(0.004, 0.06, 0.14), FurnitureLook.screen(), barX - 0.022, barY + 0.075, 0)
        return root
    }

    /// Сейф: стальной корпус цвета предмета, дверь с зазором по контуру, кодовая панель, ручка и петли.
    private static func safe(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let w = spec.width
        let (base, top) = naturalExtent(spec, height: clamp(spec.width * 1.35, 0.45, 1.5))
        let body = FurnitureLook.body(spec.color, .matte)
        let face = spec.front - 0.045
        let h = top - base, cy = base + h / 2
        add(root, board(w, h, face - spec.back, radius: 0.006), body, 0, cy, (spec.back + face) / 2)
        let doorW = w - 0.05, doorH = h - 0.05
        add(root, block(doorW + 0.006, doorH + 0.006, 0.002), FurnitureLook.gap(), 0, cy, face + 0.0005)
        add(root, board(doorW, doorH, 0.012, radius: 0.003), body, 0, cy, face + 0.006)
        let doorFace = face + 0.012
        let px = doorW * 0.18
        add(root, board(0.08, 0.1, 0.008, radius: 0.004), FurnitureLook.plastic(UIColor(white: 0.12, alpha: 1)), px, cy + 0.1, doorFace + 0.004)
        add(root, block(0.06, 0.025, 0.002), FurnitureLook.screen(), px, cy + 0.13, doorFace + 0.0085)
        let chrome = FurnitureLook.metal(.chrome)
        let hub = add(root, FurnitureMesh.cylinder(radius: 0.025, height: 0.012, edge: 0.003, segments: 18), chrome, px, cy - 0.06, doorFace)
        hub.eulerAngles.x = Float.pi / 2
        let lever = [FurnitureKit.point(0, 0, 0.01), FurnitureKit.point(0, 0, 0.022), FurnitureKit.point(0.09, 0, 0.022)]
        add(root, FurnitureMesh.tube(lever, radius: 0.008, bend: 0.01, sides: 8), chrome, px, cy - 0.06, doorFace)
        for y in [base + 0.12, top - 0.12] {
            add(root, FurnitureMesh.cylinder(radius: 0.011, height: 0.06, segments: 10), FurnitureLook.metal(.black), -doorW / 2 - 0.004, y - 0.03,
                face + 0.006)
        }
        return root
    }

    /// Сундук: короб с крышкой (плоский верх на высоте предмета), металлические уголки и полосы, замок, ручки по бокам.
    private static func chest(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec, wood: true)
        let w = spec.width, d = spec.depth
        let (base, top) = naturalExtent(spec, height: 0.5)
        let metal = spec.has("латун", "золот", "бронз") ? FurnitureLook.metal(.brass) : FurnitureLook.metal(.black)
        let lidH = min(0.08, (top - base) * 0.18)
        let bodyW = w - 0.05, bodyD = d - 0.016
        let bodyTop = top - lidH - 0.003
        let bodyH = bodyTop - base
        add(root, board(bodyW, bodyH, bodyD, radius: 0.006), look.main, 0, base + bodyH / 2, -0.004)
        add(root, board(bodyW + 0.012, lidH, bodyD + 0.008, radius: 0.01), look.main, 0, top - lidH / 2, -0.004)
        add(root, block(bodyW - 0.01, 0.003, bodyD - 0.01), look.shadow, 0, bodyTop + 0.0015, -0.004)
        for sx in [CGFloat(-1), 1] {
            for sz in [CGFloat(-1), 1] {
                add(root, block(0.03, bodyH - 0.01, 0.03), metal, sx * (bodyW / 2 - 0.012), base + bodyH / 2, -0.004 + sz * (bodyD / 2 - 0.012))
            }
            let x = sx * bodyW * 0.28
            add(root, block(0.04, bodyH - 0.02, 0.004), metal, x, base + bodyH / 2, -0.004 + bodyD / 2 + 0.002)
            add(root, block(0.04, lidH - 0.01, 0.004), metal, x, top - lidH / 2, -0.004 + (bodyD + 0.008) / 2 + 0.002)
            let handle = [FurnitureKit.point(0, 0, -0.06), FurnitureKit.point(sx * 0.017, 0, -0.06), FurnitureKit.point(sx * 0.017, 0, 0.06),
                          FurnitureKit.point(0, 0, 0.06)]
            add(root, FurnitureMesh.tube(handle, radius: 0.006, bend: 0.01, sides: 8), metal, sx * bodyW / 2, bodyTop - 0.1, -0.004)
        }
        add(root, block(0.07, 0.09, 0.006), metal, 0, bodyTop - 0.05, -0.004 + bodyD / 2 + 0.003)
        return root
    }

    /// Ширма: створки в деревянной раме с тканью цвета предмета, зигзагом в пределах глубины.
    private static func foldingScreen(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let w = spec.width, d = spec.depth
        let (base, top) = naturalExtent(spec, height: 1.75)
        let h = top - base - 0.02
        let stile = FurnitureLook.wood(spec.woodTone, vertical: true)
        let rail = FurnitureLook.wood(spec.woodTone)
        let cloth = FurnitureLook.fabric(spec.color, .linen, scale: 1.2)
        let panels = max(2, Int((w / 0.5).rounded()))
        let t: CGFloat = 0.022
        let rise = max(0, d - t - 0.004)
        // Шаг створок — с запасом на толщину крайних: повёрнутая створка шире своей проекции на t·sin.
        let first = atan(rise / (w / CGFloat(panels)))
        let pw = (w - t * sin(first)) / CGFloat(panels)
        let angle = atan(rise / pw)
        let length = pw / cos(angle) - 0.006
        for i in 0..<panels {
            let panel = mount(root, pw * (CGFloat(i) + 0.5 - CGFloat(panels) / 2), base + 0.02, 0, yaw: i % 2 == 0 ? angle : -angle)
            for sx in [CGFloat(-1), 1] {
                add(panel, board(0.03, h, t, radius: 0.003), stile, sx * (length / 2 - 0.015), h / 2, 0)
            }
            for y in [0.03, h - 0.03, h * 0.28] {
                add(panel, board(length - 0.06, 0.035, t * 0.8, radius: 0.003), rail, 0, y, 0)
            }
            add(panel, block(length - 0.06, h - 0.1, 0.004), cloth, 0, h / 2, 0)
        }
        return root
    }

    /// Пламя камина: светится само (без источника света и без имени "lamp").
    private static func flame(_ color: UIColor, _ intensity: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = UIColor(red: 0.12, green: 0.04, blue: 0.01, alpha: 1)
        m.emission.contents = color
        m.emission.intensity = intensity
        m.roughness.contents = 0.9
        m.metalness.contents = 0.0
        m.isDoubleSided = true
        return m
    }

    /// Электрокамин: портал цвета предмета (пилястры, перемычка, полка — верх на высоте предмета), очаг с чёрными
    /// стенками, поленья, угли и пламя за стеклом.
    private static func fireplace(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec)
        let w = spec.width, d = spec.depth
        let (base, top) = naturalExtent(spec, height: spec.has("портал") ? 1.1 : 0.9)
        let mantelT: CGFloat = 0.045
        slab(root, look.main, width: w, depth: d, thickness: mantelT, top: top, corner: 0.004, edge: 0.008)
        let portalD = d - 0.025
        let pz = spec.back + portalD / 2
        let hearthH: CGFloat = 0.05
        let stone = spec.has("мрамор") ? FurnitureLook.marble() : FurnitureLook.quartz(UIColor(white: 0.22, alpha: 1))
        slab(root, stone, width: w - 0.04, depth: d - 0.01, thickness: hearthH, top: base + hearthH, z: -0.005, corner: 0.003)
        let pil = clamp(w * 0.17, 0.1, 0.3)
        let y0 = base + hearthH, y1 = top - mantelT
        let lintel = clamp((y1 - y0) * 0.22, 0.08, 0.2)
        for sx in [CGFloat(-1), 1] {
            add(root, board(pil, y1 - y0, portalD, radius: 0.003), look.tall, sx * (w / 2 - 0.02 - pil / 2), (y0 + y1) / 2, pz)
        }
        let openW = w - 0.04 - pil * 2
        add(root, board(openW, lintel, portalD, radius: 0.003), look.main, 0, y1 - lintel / 2, pz)
        let openH = y1 - lintel - y0
        let inside = portalD - 0.03
        let black = FurnitureLook.screen()
        add(root, block(openW, openH, 0.01), black, 0, y0 + openH / 2, spec.back + 0.005)
        for sx in [CGFloat(-1), 1] {
            add(root, block(0.01, openH, inside), black, sx * (openW / 2 - 0.005), y0 + openH / 2, spec.back + inside / 2)
        }
        add(root, block(openW, 0.01, inside), black, 0, y0 + 0.005, spec.back + inside / 2)
        // Поленья и угли.
        let logL = openW * 0.55
        let logs = FurnitureLook.wood(.dark)
        let logR = min(0.032, openH * 0.08)
        for (k, z) in [spec.back + inside * 0.35, spec.back + inside * 0.62].enumerated() {
            let log = add(root, FurnitureMesh.cylinder(radius: logR, height: logL, segments: 12), logs, logL / 2 + CGFloat(k) * 0.03 - 0.015,
                          y0 + 0.01 + logR, z)
            log.eulerAngles.z = Float.pi / 2
        }
        add(root, block(openW * 0.72, 0.012, min(0.14, inside - 0.06)), flame(UIColor(red: 1, green: 0.32, blue: 0.08, alpha: 1), 0.9), 0,
            y0 + 0.016, spec.back + inside * 0.5)
        // Пламя: язычки‑листья вверх, внешние оранжевые, внутренние жёлтые.
        let outer = flame(UIColor(red: 1, green: 0.5, blue: 0.12, alpha: 1), 1.0)
        let core = flame(UIColor(red: 1, green: 0.8, blue: 0.35, alpha: 1), 1.15)
        var chance = Chance(spec, 19)
        let tongues = max(4, Int(openW / 0.08))
        for i in 0..<tongues {
            let x = -logL / 2 + logL * (CGFloat(i) + 0.5) / CGFloat(tongues) + chance.range(-0.015, 0.015)
            let inner = i % 2 == 1
            let length = min(openH * 0.55, chance.range(0.1, 0.2)) * (inner ? 0.7 : 1)
            let holder = mount(root, x, y0 + 0.01 + logR * 1.6, spec.back + inside * (inner ? 0.56 : 0.48), yaw: chance.range(-0.4, 0.4))
            let tongue = add(holder, FurnitureMesh.leaf(length: length, width: chance.range(0.04, 0.07), fold: 0.15, curl: 0.1),
                             inner ? core : outer, 0, 0, 0)
            tongue.eulerAngles.x = Float(-CGFloat.pi / 2 + chance.range(-0.15, 0.15))
        }
        add(root, block(openW - 0.01, openH - 0.01, 0.004), FurnitureLook.glass(), 0, y0 + openH / 2, spec.back + portalD - 0.012)
        return root
    }

    /// Аквариум на тумбе: тумба цвета предмета с дверцами, стеклянный бак с водой, грунтом, растениями, камнями
    /// и рыбками, крышка сверху (верх — на высоте предмета).
    private static func aquarium(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec, handle: .bar)
        let w = spec.width, d = spec.depth
        let (base, top) = naturalExtent(spec, height: 1.3)
        let h = top - base
        let standTop = base + (h > 1.0 ? clamp(h * 0.55, 0.6, 0.8) : 0)
        let lidH = min(0.09, h * 0.08)
        let face = spec.front - reach(look.handle)
        if standTop > base + 0.1 {
            let socle: CGFloat = 0.07
            plinth(root, y: base, width: w, back: spec.back, face: face, height: socle)
            carcass(root, look, from: base + socle, to: standTop - 0.025, width: w, back: spec.back, depth: face - frontT - spec.back)
            slab(root, look.main, width: w, depth: d, thickness: 0.025, top: standTop, corner: 0.003)
            let dh = standTop - 0.025 - base - socle
            let doors = w > 0.7 ? 2 : 1
            for (i, column) in FurnitureKit.split(w, count: doors).enumerated() {
                let side: CGFloat = doors == 1 ? 1 : (i == 0 ? 1 : -1)
                front(root, look, x: column.center, y: base + socle + dh / 2, face: face, width: column.width, height: dh - gap,
                      at: CGPoint(x: side * (column.width / 2 - 0.045), y: dh / 2 - 0.08), length: 0.128, vertical: true)
            }
        }
        let tankW = w - 0.02, tankD = d - 0.02
        let t0 = standTop, t1 = top - lidH
        let tankH = t1 - t0
        let trim = FurnitureLook.plastic(UIColor(white: 0.08, alpha: 1), roughness: 0.4)
        add(root, board(tankW, 0.025, tankD, radius: 0.002), trim, 0, t0 + 0.0125, 0)
        for sx in [CGFloat(-1), 1] {
            for sz in [CGFloat(-1), 1] {
                add(root, block(0.012, tankH - 0.025, 0.012), trim, sx * (tankW / 2 - 0.006), t0 + 0.025 + (tankH - 0.025) / 2, sz * (tankD / 2 - 0.006))
            }
        }
        let sandH = min(0.06, tankH * 0.12)
        let floor = t0 + 0.025
        add(root, block(tankW - 0.02, sandH, tankD - 0.02), FurnitureLook.ceramic(UIColor(red: 0.84, green: 0.76, blue: 0.6, alpha: 1), glazed: false),
            0, floor + sandH / 2, 0)
        let water = FurnitureLook.glass(opacity: 0.28, tint: UIColor(red: 0.45, green: 0.75, blue: 0.8, alpha: 1))
        let waterH = tankH - 0.025 - 0.03
        add(root, block(tankW - 0.006, waterH, tankD - 0.006), water, 0, floor + waterH / 2, 0)
        // Растения, камни, рыбки.
        var chance = Chance(spec, 17)
        let leaves = [FurnitureLook.leaf(0), FurnitureLook.leaf(1)]
        let plantFloor = floor + sandH
        let clusters = max(2, Int(tankW / 0.3))
        for c in 0..<clusters {
            let cx = -tankW / 2 + tankW * (CGFloat(c) + 0.5) / CGFloat(clusters) + chance.range(-0.05, 0.05)
            let cz = -tankD / 2 + tankD * chance.range(0.22, 0.42)
            for k in 0..<3 {
                let length = max(0.06, min(waterH - sandH - 0.06, chance.range(0.15, 0.35)))
                let stem = mount(root, cx + chance.range(-0.03, 0.03), plantFloor, cz + chance.range(-0.03, 0.03), yaw: chance.range(-3, 3))
                let blade = add(stem, FurnitureMesh.leaf(length: length, width: chance.range(0.025, 0.045), fold: 0.2, curl: 0.15),
                                leaves[(c + k) % 2], 0, 0, 0)
                blade.eulerAngles.x = Float(-CGFloat.pi / 2 + chance.range(0.05, 0.3))
            }
        }
        let pebble = FurnitureLook.ceramic(UIColor(white: 0.45, alpha: 1), glazed: false)
        for k in 0..<3 {
            let r = chance.range(0.03, 0.05)
            add(root, FurnitureMesh.lathe([(0, 0), (r, r * 0.4), (r * 0.8, r * 0.9), (0, r)], segments: 12), pebble,
                -tankW / 2 + tankW * (0.2 + 0.3 * CGFloat(k)), plantFloor - 0.005, chance.range(-0.05, 0.08))
        }
        let fishMaterial = FurnitureLook.ceramic(UIColor(red: 0.98, green: 0.52, blue: 0.16, alpha: 1))
        let fishBody: [(CGFloat, CGFloat)] = [(0, 0), (0.008, 0.008), (0.012, 0.025), (0.008, 0.045), (0, 0.055)]
        for _ in 0..<5 {
            let fish = add(root, FurnitureMesh.lathe(fishBody, segments: 10), fishMaterial, chance.range(-tankW / 2 + 0.1, tankW / 2 - 0.1),
                           plantFloor + chance.range(0.08, max(0.1, waterH - sandH - 0.06)), chance.range(-tankD / 2 + 0.06, tankD / 2 - 0.06))
            fish.eulerAngles.z = Float(chance.next() < 0.5 ? CGFloat.pi / 2 : -CGFloat.pi / 2)
        }
        add(root, board(w, lidH, d, radius: 0.004), look.main, 0, top - lidH / 2, 0)
        return root
    }

    /// Пианино: корпус (лак или шпон цвета предмета), щёки с консолями, клавиатура 88 клавиш, пюпитр, нижняя
    /// панель с педалями, крышка сверху (верх — на высоте предмета).
    private static func piano(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let w = spec.width, d = spec.depth
        let (base, top) = naturalExtent(spec, height: 1.25)
        let wood = isWood(spec)
        let main = wood ? FurnitureLook.veneer(spec.color) : FurnitureLook.lacquer(spec.color, gloss: true)
        let tall = wood ? FurnitureLook.veneer(spec.color, vertical: true) : main
        let h = top - base
        let upperD = clamp(d * 0.58, 0.24, 0.4)
        let upperFront = spec.back + upperD
        let cheek: CGFloat = 0.035
        let inner = w - cheek * 2
        let keyTop = base + min(0.74, h * 0.6)
        let keyL = max(0.06, min(0.15, spec.front - upperFront - 0.05))
        let keyFront = spec.front - 0.02
        let lidT: CGFloat = 0.025
        // Корпус, щёки, крышка.
        add(root, board(inner, h - lidT, upperD - 0.03), tall, 0, base + (h - lidT) / 2, spec.back + (upperD - 0.03) / 2)
        for sx in [CGFloat(-1), 1] {
            let x = sx * (w / 2 - cheek / 2)
            add(root, board(cheek, h - lidT, upperD, radius: 0.004), tall, x, base + (h - lidT) / 2, spec.back + upperD / 2)
            let armD = keyFront + 0.01 - upperFront
            add(root, board(cheek, 0.1, armD, radius: 0.006), main, x, keyTop - 0.03, upperFront + armD / 2)
            add(root, board(0.045, keyTop - 0.08 - base - 0.05, 0.05, radius: 0.006), tall, sx * (w / 2 - 0.03), base + 0.05 + (keyTop - 0.08 - base - 0.05) / 2,
                keyFront - 0.04)
            add(root, board(0.06, 0.05, armD, radius: 0.006), main, sx * (w / 2 - 0.03), base + 0.025, upperFront + armD / 2)
        }
        slab(root, main, width: w, depth: upperD, thickness: lidT, top: top, z: spec.back + upperD / 2, corner: 0.003, edge: 0.004)
        // Клавиатура: дно, планка спереди, клавиши.
        let bedD = keyFront - upperFront
        add(root, board(inner, 0.05, bedD), main, 0, keyTop - 0.022 - 0.025, upperFront + bedD / 2)
        add(root, board(inner, 0.03, 0.012), main, 0, keyTop - 0.03, keyFront + 0.004)
        let white = FurnitureLook.plastic(UIColor(red: 0.97, green: 0.96, blue: 0.93, alpha: 1), roughness: 0.3)
        let ebony = FurnitureLook.plastic(UIColor(white: 0.04, alpha: 1), roughness: 0.3)
        var whites = Blocks(), blacks = Blocks()
        let keys = 52
        let kw = (inner - 0.02) / CGFloat(keys)
        let x0 = -(inner - 0.02) / 2
        let names = Array("ABCDEFG")
        for i in 0..<keys {
            let x = x0 + kw * (CGFloat(i) + 0.5)
            whites.box(x, keyTop - 0.011, keyFront - keyL / 2, kw - 0.0012, 0.022, keyL)
            let note = names[i % 7]
            if i < keys - 1, note != "B", note != "E" {
                let bl = keyL * 0.62
                blacks.box(x + kw / 2, keyTop + 0.006, keyFront - keyL + bl / 2, kw * 0.55, 0.014, bl)
            }
        }
        whites.attach(root, white)
        blacks.attach(root, ebony)
        // Фронт над клавишами: откинутая крышка клавиатуры, панель, пюпитр.
        add(root, board(inner, 0.09, 0.012), main, 0, keyTop + 0.05, upperFront - 0.006 + 0.012)
        let panelH = top - lidT - (keyTop + 0.1)
        if panelH > 0.1 {
            add(root, board(inner - 0.02, panelH, 0.02), main, 0, keyTop + 0.1 + panelH / 2, upperFront - 0.02)
            add(root, board(min(0.8, inner * 0.6), 0.018, 0.06), main, 0, keyTop + 0.1 + min(0.12, panelH * 0.3), upperFront + 0.02)
        }
        // Нижняя панель и педали.
        let kneeTop = keyTop - 0.08
        add(root, board(inner - 0.02, kneeTop - base - 0.07, 0.02), main, 0, base + 0.07 + (kneeTop - base - 0.07) / 2, upperFront - 0.025)
        let brass = FurnitureLook.metal(.brass)
        add(root, block(0.32, 0.05, 0.04), main, 0, base + 0.025, upperFront - 0.02)
        for k in -1...1 {
            add(root, board(0.025, 0.012, 0.09, radius: 0.004), brass, CGFloat(k) * 0.065, base + 0.06, upperFront + 0.025)
        }
        return root
    }

    // MARK: - Столы

    private static func table(_ spec: FurnitureSpec) -> SCNNode {
        if spec.has("остров") { return islandTable(spec) }
        if spec.isBarCounter { return barCounter(spec) }
        if spec.has("прилав", "кассов", "ресепш", "стойк") { return shopCounter(spec) }
        if spec.has("верстак") { return workbench(spec) }
        if spec.has("гладил") { return ironingBoard(spec) }
        if spec.has("туалетн", "трюмо", "макияж", "косметич") { return dressingTable(spec) }
        if spec.isCoffeeTable { return coffeeTable(spec) }
        if spec.has("приставн", "придиван", "прикроват") { return sideTable(spec) }
        if spec.model == "desk" || spec.has("письменн", "рабоч", "компьютер", "офисн", "регулир", "подъём", "подъем", "детск", "парт") {
            return desk(spec)
        }
        return diningTable(spec)
    }

    private enum TopShape { case rect, round, oval }

    /// Форма столешницы по названию: «овальный», «круглый» (при неравных сторонах — овал), иначе прямоугольник.
    private static func shape(_ spec: FurnitureSpec) -> TopShape {
        if spec.has("овал") { return .oval }
        if spec.has("кругл") { return abs(spec.width - spec.depth) < 0.05 ? .round : .oval }
        return .rect
    }

    /// Столешница: верх — ровно на `spec.tableTop` (на нём стоят мелочи `LivedIn`), в плане — ровно width × depth.
    private static func tabletop(_ root: SCNNode, _ material: SCNMaterial, _ spec: FurnitureSpec, _ form: TopShape, thickness t: CGFloat,
                                 edge: CGFloat = 0.004) {
        let w = spec.width, d = spec.depth
        let geometry: SCNGeometry
        switch form {
        case .rect:
            geometry = FurnitureMesh.slab(w, d, thickness: t, corner: 0.008, edge: min(edge, t / 2), bottomEdge: 0.0015)
        case .round:
            geometry = FurnitureMesh.slab(w, d, thickness: t, corner: min(w, d) / 2, edge: min(edge, t / 2), bottomEdge: 0.0015)
        case .oval:
            geometry = FurnitureMesh.slab(w, d, thickness: t, edge: min(edge, t / 2), bottomEdge: 0.0015, oval: true)
        }
        add(root, geometry, material, 0, spec.tableTop - t / 2, 0)
    }

    /// Обеденный стол: прямоугольный — царга и четыре ножки, «лофт» — П‑образные рамы; круглый и овальный до 1,25 м
    /// и «кафе» — на одной опоре (тюльпан или крестовина); «стекл»/«мрамор» — столешница из них, опоры цвета предмета.
    private static func diningTable(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec, wood: true)
        let w = spec.width, d = spec.depth
        let form = shape(spec)
        let glassTop = spec.has("стекл"), marbleTop = spec.has("мрамор")
        let topMaterial = glassTop ? FurnitureLook.glass(opacity: 0.2) : (marbleTop ? FurnitureLook.marble() : look.main)
        let cafe = spec.has("кафе")
        let t: CGFloat = glassTop ? 0.012 : (cafe ? 0.03 : 0.04)
        tabletop(root, topMaterial, spec, form, thickness: t)
        let under = spec.tableTop - t
        let loft = spec.has("лофт", "loft", "металл")
        let support: SCNMaterial = glassTop || marbleTop ? look.tall : legMaterial(spec, look)
        if cafe || (form != .rect && max(w, d) <= 1.25) {
            let foot = min(w, d) * (cafe ? 0.36 : 0.3)
            if cafe || loft {
                // Колонна и крестовина.
                add(root, FurnitureMesh.cylinder(radius: 0.032, height: under - 0.03, segments: 16), support, 0, 0.03, 0)
                for k in 0..<4 {
                    let a = CGFloat(k) * CGFloat.pi / 2 + CGFloat.pi / 4
                    let tip = FurnitureKit.point(cos(a) * foot, 0.015, sin(a) * foot)
                    add(root, FurnitureMesh.bar([FurnitureKit.point(0, 0.015, 0), tip], width: 0.05, height: 0.03, corner: 0.004), support, 0, 0, 0)
                }
                add(root, FurnitureMesh.cylinder(radius: 0.09, height: 0.012, segments: 20), support, 0, under - 0.012, 0)
            } else {
                // Тюльпан: широкий диск, плавный переход в колонну, площадка под столешницей.
                let neck = min(0.32, under * 0.42)
                let mid = max(neck + 0.02, under - 0.06)
                let profile: [(CGFloat, CGFloat)] = [(0, 0), (foot, 0), (foot, 0.012), (foot * 0.55, 0.04), (0.06, neck * 0.5), (0.04, neck),
                                                     (0.04, mid), (0.09, max(mid + 0.004, under - 0.01)), (0.09, under), (0, under)]
                add(root, FurnitureMesh.lathe(profile, segments: 32), support, 0, 0, 0)
            }
            return root
        }
        if loft {
            // Две П‑образные рамы из квадратной трубы и продольная перекладина внизу.
            let inset: CGFloat = 0.07
            for sx in [CGFloat(-1), 1] {
                let x = sx * (w / 2 - inset)
                let frame = [FurnitureKit.point(x, 0, -(d / 2 - inset)), FurnitureKit.point(x, under, -(d / 2 - inset)),
                             FurnitureKit.point(x, under, d / 2 - inset), FurnitureKit.point(x, 0, d / 2 - inset)]
                add(root, FurnitureMesh.bar(frame, width: 0.05, height: 0.05, corner: 0.003, up: SCNVector3(1, 0, 0)), support, 0, 0, 0)
            }
            add(root, FurnitureMesh.bar([FurnitureKit.point(-(w / 2 - inset), 0.15, 0), FurnitureKit.point(w / 2 - inset, 0.15, 0)], width: 0.04,
                                        height: 0.04, corner: 0.003), support, 0, 0, 0)
            return root
        }
        if form != .rect {
            // Большой круглый или овальный: четыре ножки внутри контура и кольцевая царга.
            taperedLegs(root, support, width: w * 0.62, depth: d * 0.62, height: under, inset: 0, splay: 0, top: 0.055, bottom: 0.038)
            add(root, FurnitureMesh.slab(w * 0.7, d * 0.7, thickness: 0.07, edge: 0.003, bottomEdge: 0.003, oval: true), look.main, 0,
                under - 0.035, 0)
            return root
        }
        // Прямоугольный: царга и четыре ножки.
        let legSize: CGFloat = 0.055
        let inset: CGFloat = 0.06 + legSize / 2
        let apronH: CGFloat = 0.08
        let ax = w / 2 - inset, az = d / 2 - inset
        for sz in [CGFloat(-1), 1] {
            add(root, board(ax * 2, apronH, 0.02), look.main, 0, under - apronH / 2, sz * az)
        }
        for sx in [CGFloat(-1), 1] {
            add(root, board(0.02, apronH, az * 2), look.tall, sx * ax, under - apronH / 2, 0)
        }
        taperedLegs(root, support, width: w, depth: d, height: under, inset: inset, splay: 0, top: legSize, bottom: legSize * 0.65, square: true)
        return root
    }

    /// Журнальный столик: прямоугольный — ножки и нижняя полка; круглый и овальный — на трёх ножках.
    private static func coffeeTable(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec, wood: true)
        let w = spec.width, d = spec.depth
        let form = shape(spec)
        let glassTop = spec.has("стекл"), marbleTop = spec.has("мрамор")
        let topMaterial = glassTop ? FurnitureLook.glass(opacity: 0.2) : (marbleTop ? FurnitureLook.marble() : look.main)
        let t: CGFloat = glassTop ? 0.01 : 0.03
        tabletop(root, topMaterial, spec, form, thickness: t)
        let under = spec.tableTop - t
        let support: SCNMaterial = glassTop || marbleTop ? look.tall : legMaterial(spec, look)
        if form == .rect {
            taperedLegs(root, support, width: w, depth: d, height: under, inset: 0.05, splay: 0, top: 0.045, bottom: 0.032, square: true)
            add(root, FurnitureMesh.slab(w - 0.14, d - 0.12, thickness: 0.018, corner: 0.004, edge: 0.002), look.main, 0, min(0.12, under * 0.3), 0)
        } else {
            let rx = w / 2 * 0.6, rz = d / 2 * 0.6
            for k in 0..<3 {
                let a = CGFloat(k) * 2 * CGFloat.pi / 3 + CGFloat.pi / 2
                add(root, FurnitureMesh.taperedLeg(top: 0.042, bottom: 0.028, height: under, segments: 12), support, cos(a) * rx, 0, sin(a) * rz)
            }
            add(root, FurnitureMesh.slab(w * 0.66, d * 0.66, thickness: 0.05, edge: 0.003, bottomEdge: 0.003, oval: true), look.main, 0,
                under - 0.025, 0)
        }
        return root
    }

    /// Приставной столик: круглый — на тонкой опоре с диском, «придиванный» — C‑образная рама, иначе на четырёх ножках.
    private static func sideTable(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec, wood: true)
        let w = spec.width, d = spec.depth
        let t: CGFloat = 0.025
        let round = abs(w - d) < 0.08 && !spec.has("квадрат", "прямоуг", "придиван")
        tabletop(root, look.main, spec, round ? .round : .rect, thickness: t)
        let under = spec.tableTop - t
        let support = legMaterial(spec, look)
        if spec.has("придиван") {
            for sz in [CGFloat(-1), 1] {
                let z = sz * (d / 2 - 0.05)
                let frame = [FurnitureKit.point(-w / 2 + 0.03, 0.012, z), FurnitureKit.point(w / 2 - 0.02, 0.012, z),
                             FurnitureKit.point(w / 2 - 0.02, under - 0.012, z), FurnitureKit.point(-w / 2 + 0.06, under - 0.012, z)]
                add(root, FurnitureMesh.bar(frame, width: 0.024, height: 0.024, corner: 0.003, bend: 0.02, up: SCNVector3(0, 0, 1)), support, 0, 0, 0)
            }
            return root
        }
        if round {
            let r = min(w, d)
            add(root, FurnitureMesh.cylinder(radius: r * 0.32, height: 0.018, edge: 0.005, segments: 28), support, 0, 0, 0)
            add(root, FurnitureMesh.cylinder(radius: 0.02, height: under - 0.018, segments: 14), support, 0, 0.018, 0)
        } else {
            taperedLegs(root, support, width: w, depth: d, height: under, inset: 0.035, splay: 0, top: 0.035, bottom: 0.025, square: true)
        }
        return root
    }

    /// Рабочий стол: столешница (верх — `tableTop`), тумба с ящиками справа, слева — боковина или рама, заглушка сзади;
    /// угловой — Г‑образный; «регулируемый» — на двух телескопических колоннах; маленький — на ножках с ящиком.
    private static func desk(_ spec: FurnitureSpec) -> SCNNode {
        let look = materials(spec, handle: .bar, wood: true)
        let w = spec.width, d = spec.depth
        if spec.has("углов"), d >= 0.9, w >= 0.9 { return cornerDesk(spec, look) }
        let root = SCNNode()
        let t: CGFloat = 0.025
        tabletop(root, look.main, spec, .rect, thickness: t)
        let under = spec.tableTop - t
        let loft = spec.has("лофт", "loft", "металл")
        if spec.has("регулир", "подъём", "подъем", "стоя") {
            let frame = spec.has("бел") ? FurnitureLook.plastic(UIColor(white: 0.92, alpha: 1), roughness: 0.4) : FurnitureLook.metal(.black)
            let lower = min(0.42, under * 0.55)
            for sx in [CGFloat(-1), 1] {
                let x = sx * (w / 2 - 0.12)
                add(root, board(0.07, 0.03, d - 0.06, radius: 0.006), frame, x, 0.015, 0)
                add(root, board(0.08, lower - 0.03, 0.055, radius: 0.004), frame, x, 0.03 + (lower - 0.03) / 2, 0)
                add(root, board(0.07, under - 0.03 - lower + 0.04, 0.045, radius: 0.004), frame, x, lower - 0.04 + (under - 0.03 - lower + 0.04) / 2, 0)
                add(root, board(0.05, 0.03, d - 0.12, radius: 0.003), frame, x, under - 0.015, 0)
            }
            add(root, board(w - 0.24, 0.03, 0.05, radius: 0.003), frame, 0, under - 0.015, 0)
            add(root, board(0.1, 0.025, 0.05, radius: 0.006), FurnitureLook.plastic(UIColor(white: 0.12, alpha: 1)), w / 2 - 0.25, under - 0.0125,
                d / 2 - 0.06)
            return root
        }
        let face = spec.front - 0.03 - reach(look.handle)
        if w < 0.9 || under < 0.5 {
            // Маленький стол: ножки и неглубокий ящик под столешницей.
            taperedLegs(root, legMaterial(spec, look), width: w, depth: d, height: under, inset: 0.035, splay: 0, top: 0.04, bottom: 0.028,
                        square: true)
            let apronH: CGFloat = 0.1
            carcass(root, look, from: under - apronH, to: under, width: w - 0.11, back: spec.back + 0.04, depth: face - frontT - spec.back - 0.04)
            front(root, look, x: 0, y: under - apronH / 2, face: face, width: w - 0.11, height: apronH - gap, length: 0.128, material: look.main)
            return root
        }
        // Тумба справа: три ящика.
        let pedW = clamp(w * 0.33, 0.36, 0.45)
        let px = w / 2 - 0.02 - pedW / 2
        let socle: CGFloat = 0.04
        plinth(root, x: px, width: pedW, back: spec.back + 0.02, face: face, height: socle, recess: 0.02)
        carcass(root, look, x: px, from: socle, to: under, width: pedW, back: spec.back + 0.02, depth: face - frontT - spec.back - 0.02)
        var y = under
        for share in [CGFloat(0.22), 0.3, 0.48] {
            let h = (under - socle) * share
            front(root, look, x: px, y: y - h / 2, face: face, width: pedW - gap, height: h - gap, at: CGPoint(x: 0, y: h / 2 - 0.045),
                  length: 0.128, material: look.main)
            y -= h
        }
        // Слева — боковина или рама, сзади — заглушка.
        if loft {
            let x = -w / 2 + 0.05
            let frame = [FurnitureKit.point(x, 0, -(d / 2 - 0.05)), FurnitureKit.point(x, under, -(d / 2 - 0.05)),
                         FurnitureKit.point(x, under, d / 2 - 0.05), FurnitureKit.point(x, 0, d / 2 - 0.05)]
            add(root, FurnitureMesh.bar(frame, width: 0.04, height: 0.04, corner: 0.003, up: SCNVector3(1, 0, 0)), FurnitureLook.metal(.black), 0, 0, 0)
        } else {
            add(root, board(0.025, under, d - 0.04), look.tall, -w / 2 + 0.0125 + 0.01, under / 2, 0)
        }
        let modesty = w - pedW - 0.09
        add(root, board(modesty, 0.3, 0.018), look.main, -w / 2 + 0.035 + modesty / 2, under - 0.15, spec.back + 0.06)
        return root
    }

    /// Угловой рабочий стол: Г‑образная столешница (крыло вдоль стены и крыло справа к лицу), тумба слева,
    /// боковина справа во всю глубину, ножка у свободного угла.
    private static func cornerDesk(_ spec: FurnitureSpec, _ look: Look) -> SCNNode {
        let root = SCNNode()
        let w = spec.width, d = spec.depth
        let t: CGFloat = 0.025
        let topY = spec.tableTop
        let under = topY - t
        let arm = clamp(min(w, d) * 0.5, 0.5, 0.7)
        slab(root, look.main, width: w, depth: arm, thickness: t, top: topY, z: spec.back + arm / 2, corner: 0.004)
        slab(root, look.main, width: arm, depth: d - arm, thickness: t, top: topY, x: w / 2 - arm / 2, z: spec.back + arm + (d - arm) / 2,
             corner: 0.004)
        add(root, board(0.025, under, d - 0.02), look.tall, w / 2 - 0.0225, under / 2, 0.0)
        add(root, board(0.04, under, 0.04, radius: 0.003), legMaterial(spec, look), w / 2 - arm + 0.03, under / 2, spec.front - 0.03)
        let face = spec.back + arm - 0.03 - reach(look.handle)
        let pedW = clamp(w * 0.25, 0.36, 0.45)
        let px = -w / 2 + 0.02 + pedW / 2
        let socle: CGFloat = 0.04
        plinth(root, x: px, width: pedW, back: spec.back + 0.02, face: face, height: socle, recess: 0.02)
        carcass(root, look, x: px, from: socle, to: under, width: pedW, back: spec.back + 0.02, depth: face - frontT - spec.back - 0.02)
        var y = under
        for share in [CGFloat(0.22), 0.3, 0.48] {
            let h = (under - socle) * share
            front(root, look, x: px, y: y - h / 2, face: face, width: pedW - gap, height: h - gap, at: CGPoint(x: 0, y: h / 2 - 0.045),
                  length: 0.128, material: look.main)
            y -= h
        }
        let modesty = w - pedW - 0.07
        add(root, board(modesty, 0.3, 0.018), look.main, -w / 2 + 0.04 + pedW + modesty / 2 - 0.02, under - 0.15, spec.back + 0.05)
        return root
    }

    /// Туалетный столик: тонкая столешница, ящики в царге, стройные ножки, зеркало у стены на подставке.
    private static func dressingTable(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec, handle: .knob, wood: true)
        let w = spec.width, d = spec.depth
        let t: CGFloat = 0.025
        tabletop(root, look.main, spec, .rect, thickness: t)
        let topY = spec.tableTop
        let under = topY - t
        let apronH: CGFloat = 0.12
        let face = spec.front - 0.025 - reach(look.handle)
        carcass(root, look, from: under - apronH, to: under, width: w - 0.07, back: spec.back + 0.02, depth: face - frontT - spec.back - 0.02)
        for column in FurnitureKit.split(w - 0.07, count: w >= 0.9 ? 3 : 2) {
            front(root, look, x: column.center, y: under - apronH / 2, face: face, width: column.width, height: apronH - gap, length: 0.096,
                  material: look.main)
        }
        taperedLegs(root, legMaterial(spec, look), width: w, depth: d, height: under, inset: 0.04, splay: 0.04, top: 0.04, bottom: 0.024)
        // Зеркало на подставке у стены.
        let mirrorW = min(0.7, w * 0.62), mirrorH = min(0.8, mirrorW * 1.2)
        let mz = spec.back + 0.035
        add(root, board(mirrorW * 0.5, 0.02, 0.07, radius: 0.004), look.main, 0, topY + 0.01, mz + 0.01)
        add(root, board(mirrorW, mirrorH, 0.025, radius: 0.006), look.main, 0, topY + 0.02 + mirrorH / 2, mz)
        add(root, block(mirrorW - 0.05, mirrorH - 0.05, 0.004), FurnitureLook.mirror(), 0, topY + 0.02 + mirrorH / 2, mz + 0.0135)
        return root
    }

    /// Барная стойка: корпус у стены (−z) с рифлёной лицевой панелью, столешница со свесом к лицу для колен
    /// (верх — `tableTop`), подставка для ног.
    private static func barCounter(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec, wood: true)
        let w = spec.width, d = spec.depth
        let t: CGFloat = 0.04
        let topY = spec.tableTop
        let overhang = clamp(d * 0.4, 0.12, 0.28)
        let face = spec.front - overhang
        let socle: CGFloat = 0.08
        plinth(root, width: w - 0.02, back: spec.back, face: face, height: socle, recess: 0.03)
        let bodyH = topY - t - socle
        add(root, board(w - 0.02, bodyH, face - 0.016 - spec.back), look.tall, 0, socle + bodyH / 2, spec.back + (face - 0.016 - spec.back) / 2)
        let panel = spec.has("гладк") ? board(w - 0.03, bodyH - 0.01, 0.016) : FurnitureMesh.flutedPanel(w - 0.03, bodyH - 0.01, thickness: 0.016)
        add(root, panel, look.tall, 0, socle + bodyH / 2, face - 0.008)
        let topMaterial = spec.has("мрамор") ? FurnitureLook.marble() : look.main
        slab(root, topMaterial, width: w, depth: d, thickness: t, top: topY, corner: 0.006, edge: 0.006)
        let chrome = spec.has("латун", "золот") ? FurnitureLook.metal(.brass) : FurnitureLook.metal(.chrome)
        let rz = face + min(0.08, overhang - 0.03)
        add(root, FurnitureMesh.tube([FurnitureKit.point(-w / 2 + 0.08, 0, 0), FurnitureKit.point(w / 2 - 0.08, 0, 0)], radius: 0.016, sides: 12),
            chrome, 0, 0.25, rz)
        for sx in [CGFloat(-1), 1] {
            add(root, FurnitureMesh.tube([FurnitureKit.point(0, 0, face), FurnitureKit.point(0, 0, rz)], radius: 0.01, sides: 8), chrome,
                sx * (w / 2 - 0.12), 0.25, 0)
        }
        return root
    }

    /// Прилавок, кассовая стойка, ресепшн: корпус с лицевой панелью к +z и столешница (верх — `tableTop`);
    /// «прилавок» — с витриной под стеклом и товаром, иначе — с полкой‑барьером у лица.
    private static func shopCounter(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec)
        let w = spec.width, d = spec.depth
        let topY = spec.tableTop
        let socle: CGFloat = 0.08
        plinth(root, width: w, back: spec.back, face: spec.front - 0.02, height: socle, recess: 0.03)
        if spec.has("прилав") {
            let caseBottom = max(socle + 0.3, topY - 0.4)
            add(root, board(w, caseBottom - socle, d - 0.02), look.tall, 0, socle + (caseBottom - socle) / 2, -0.01)
            let steel = FurnitureLook.metal(.brushed)
            let glass = FurnitureLook.glass()
            let ch = topY - caseBottom
            for sx in [CGFloat(-1), 1] {
                for sz in [CGFloat(-1), 1] {
                    add(root, block(0.02, ch, 0.02), steel, sx * (w / 2 - 0.01), caseBottom + ch / 2, sz * (d / 2 - 0.02))
                }
                add(root, block(0.006, ch - 0.02, d - 0.06), glass, sx * (w / 2 - 0.01), caseBottom + ch / 2, 0)
            }
            add(root, block(w - 0.04, ch - 0.02, 0.006), glass, 0, caseBottom + ch / 2, d / 2 - 0.02)
            add(root, FurnitureMesh.slab(w, d - 0.02, thickness: 0.01, edge: 0.002), glass, 0, topY - 0.005, -0.01)
            add(root, block(w - 0.04, 0.012, d - 0.08), steel, 0, caseBottom + 0.006, -0.01)
            // Товар на поддоне.
            var goods = [Blocks(), Blocks(), Blocks()]
            var chance = Chance(spec, 23)
            var x = -w / 2 + 0.06
            while x < w / 2 - 0.12 {
                let gw = chance.range(0.08, 0.16), gh = min(ch - 0.1, chance.range(0.04, 0.12)), gd = chance.range(0.1, min(0.25, d - 0.15))
                guard x + gw <= w / 2 - 0.04 else { break }
                goods[chance.index(3)].box(x + gw / 2, caseBottom + 0.012 + gh / 2, chance.range(-0.05, 0.05), gw, gh, gd)
                x += gw + chance.range(0.02, 0.06)
            }
            let tones = [UIColor(red: 0.85, green: 0.62, blue: 0.4, alpha: 1), UIColor(red: 0.95, green: 0.9, blue: 0.8, alpha: 1),
                         UIColor(red: 0.62, green: 0.25, blue: 0.22, alpha: 1)]
            for (i, group) in goods.enumerated() { group.attach(root, FurnitureLook.plastic(tones[i], roughness: 0.6)) }
            return root
        }
        let t: CGFloat = 0.03
        add(root, board(w, topY - t - socle, d - 0.04), look.tall, 0, socle + (topY - t - socle) / 2, -0.02)
        slab(root, look.main, width: w, depth: d, thickness: t, top: topY, corner: 0.004)
        // Барьер у лица: стенка и полка над столешницей.
        let barrier = min(0.22, max(0.12, 1.15 - topY))
        add(root, board(w, barrier, 0.025), look.tall, 0, topY + barrier / 2, spec.front - 0.0125)
        slab(root, look.main, width: w, depth: min(0.16, d * 0.3), thickness: 0.025, top: topY + barrier + 0.025, z: spec.front - min(0.16, d * 0.3) / 2,
             corner: 0.004)
        return root
    }

    /// Верстак: толстая столешница цвета предмета (верх — `tableTop`), стальная рама с полкой, тумба с ящиками, тиски.
    private static func workbench(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec, handle: .edge, wood: true)
        let w = spec.width, d = spec.depth
        let t: CGFloat = 0.05
        tabletop(root, look.main, spec, .rect, thickness: t, edge: 0.003)
        let topY = spec.tableTop
        let under = topY - t
        let steel = FurnitureLook.metal(.black)
        taperedLegs(root, steel, width: w - 0.02, depth: d - 0.02, height: under, inset: 0.035, splay: 0, top: 0.05, bottom: 0.05, square: true)
        for y in [under - 0.02, CGFloat(0.16)] {
            for sz in [CGFloat(-1), 1] {
                add(root, block(w - 0.1, 0.04, 0.03), steel, 0, y, sz * (d / 2 - 0.045))
            }
        }
        add(root, board(w - 0.1, 0.02, d - 0.1), look.main, 0, 0.19, 0)
        // Тумба с ящиками под правым краем.
        let unit = FurnitureLook.body(UIColor(red: 0.3, green: 0.36, blue: 0.42, alpha: 1), .matte)
        let unitLook = Look(main: unit, tall: unit, grip: FurnitureLook.metal(.brushed), shadow: look.shadow, style: .flat, handle: .edge,
                            light: false, wood: false)
        let pedW = min(0.45, w * 0.3)
        let px = w / 2 - 0.08 - pedW / 2
        let face = spec.front - 0.06
        let unitBottom = under - min(0.36, under * 0.45)
        carcass(root, unitLook, x: px, from: unitBottom, to: under, width: pedW, back: spec.back + 0.06, depth: face - frontT - spec.back - 0.06)
        let rows = 3
        let h = (under - unitBottom) / CGFloat(rows)
        for r in 0..<rows {
            front(root, unitLook, x: px, y: under - h * (CGFloat(r) + 0.5), face: face, width: pedW - gap, height: h - gap,
                  at: CGPoint(x: 0, y: h / 2 - 0.02), length: pedW * 0.7)
        }
        // Тиски на левом краю.
        let vise = FurnitureLook.plastic(UIColor(red: 0.18, green: 0.3, blue: 0.45, alpha: 1), roughness: 0.4)
        let vx = -w / 2 + 0.22, vz = spec.front - 0.09
        add(root, board(0.14, 0.05, 0.16, radius: 0.006), vise, vx, topY + 0.025, vz - 0.02)
        add(root, board(0.14, 0.06, 0.03, radius: 0.004), vise, vx, topY + 0.08, vz + 0.045)
        add(root, board(0.14, 0.06, 0.03, radius: 0.004), vise, vx, topY + 0.08, vz - 0.04)
        add(root, FurnitureMesh.tube([FurnitureKit.point(-0.07, 0, 0), FurnitureKit.point(0.07, 0, 0)], radius: 0.006, sides: 8),
            FurnitureLook.metal(.chrome), vx, topY + 0.07, vz + 0.075)
        return root
    }

    /// Гладильная доска: доска с носиком (чехол цвета предмета, верх — `tableTop`), X‑опоры с ножками‑перекладинами.
    private static func ironingBoard(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let w = spec.width, d = spec.depth
        let topY = spec.tableTop
        let cover = FurnitureLook.fabric(spec.color, .linen, scale: 1.3)
        let frame = FurnitureLook.metal(.chrome)
        let half = d / 2 - 0.005
        let nose = min(0.35, w * 0.3)
        let start = w / 2 - nose
        var outline: [(CGFloat, CGFloat)] = [(-w / 2, half), (-w / 2, -half)]
        for k in 0...8 {
            let a = -CGFloat.pi / 2 + CGFloat.pi * CGFloat(k) / 8
            outline.append((start + nose * cos(a), half * sin(a)))
        }
        var plate = Blocks()
        plate.prism(outline, from: topY - 0.03, to: topY)
        plate.attach(root, cover)
        let legY = topY - 0.035
        let ax = -w * 0.3, bx = w * 0.18
        let spread = min(0.15, half - 0.02)
        for z in [-spread, spread] {
            add(root, FurnitureMesh.tube([FurnitureKit.point(ax, 0.012, z), FurnitureKit.point(bx, legY, z)], radius: 0.01, sides: 8), frame, 0, 0, 0)
            add(root, FurnitureMesh.tube([FurnitureKit.point(bx, 0.012, z), FurnitureKit.point(ax, legY, z)], radius: 0.01, sides: 8), frame, 0, 0, 0)
        }
        for x in [ax, bx] {
            add(root, FurnitureMesh.tube([FurnitureKit.point(x, 0.012, -spread - 0.02), FurnitureKit.point(x, 0.012, spread + 0.02)], radius: 0.012,
                                         sides: 8), FurnitureLook.rubber(), 0, 0, 0)
        }
        return root
    }

    /// Остров (стол): столешница и боковины‑водопад цвета предмета (верх — `tableTop`), корпус с ящиками к +z,
    /// свес для табуретов к −z.
    private static func islandTable(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let w = spec.width, d = spec.depth
        let stone = FurnitureLook.lacquer(spec.color)
        let t: CGFloat = 0.04
        let topY = spec.tableTop
        slab(root, stone, width: w, depth: d, thickness: t, top: topY, corner: 0.002, edge: 0.003)
        for sx in [CGFloat(-1), 1] {
            add(root, board(t, topY - t, d, radius: 0.002), stone, sx * (w / 2 - t / 2), (topY - t) / 2, 0)
        }
        let tone: CGFloat = luminance(spec.color) > 0.6 ? 0.22 : 0.92
        let paintMaterial = FurnitureLook.lacquer(UIColor(white: tone, alpha: 1))
        let bodyLook = Look(main: paintMaterial, tall: paintMaterial, grip: FurnitureLook.metal(.brushed), shadow: FurnitureLook.gap(),
                            style: frontStyle(spec), handle: handleStyle(spec, .push), light: tone > 0.5, wood: false)
        let overhang: CGFloat = d >= 0.8 ? clamp(d - 0.62, 0.2, 0.32) : 0
        let back = spec.back + overhang
        let face = spec.front - max(0.02, reach(bodyLook.handle))
        let bodyW = w - t * 2 - 0.004
        let socle: CGFloat = 0.08
        plinth(root, width: bodyW, back: back, face: face, height: socle)
        carcass(root, bodyLook, from: socle, to: topY - t, width: bodyW, back: back, depth: face - frontT - back)
        let columns = max(1, Int((bodyW / 0.6).rounded()))
        let bodyH = topY - t - socle
        for column in FurnitureKit.split(bodyW, count: columns) {
            var y = topY - t
            for share in [CGFloat(0.24), 0.34, 0.42] {
                let h = bodyH * share
                front(root, bodyLook, x: column.center, y: y - h / 2, face: face, width: column.width, height: h - gap,
                      at: CGPoint(x: 0, y: h / 2 - 0.045), length: 0.16, material: paintMaterial)
                y -= h
            }
        }
        if overhang > 0 {
            add(root, board(bodyW, bodyH, 0.016), paintMaterial, 0, socle + bodyH / 2, back - 0.008)
        }
        return root
    }

    // MARK: - ТВ

    /// ТВ‑зона: тумба ровно по габариту (верх — `Decor.tvStand`, на нём ваза `LivedIn`) и телевизор на подставке у задней
    /// кромки; «подвесная» — тумба парит (низ 0,15 м), телевизор висит над ней на стене; тонкий предмет (скан телевизора) —
    /// только телевизор на кронштейне во всю ширину.
    private static func television(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let w = spec.width, d = spec.depth
        let black = FurnitureLook.metal(.black)
        if d < 0.2 {
            let h = max(0.3, w) * 9 / 16
            let panelBack = min(spec.back + 0.03, spec.front - 0.03)
            let bottom = max(0.3, min(1.1 - h / 2, spec.ceiling - 0.12 - h))
            let mountDepth = max(0.004, panelBack - spec.back)
            add(root, block(min(0.3, w * 0.4), min(0.2, h * 0.4), mountDepth), black, 0, bottom + h / 2, spec.back + mountDepth / 2)
            // Телевизор — сам предмет: корпус цвета предмета.
            tvPanel(root, width: w, bottom: bottom, back: panelBack, casing: FurnitureLook.plastic(spec.color, roughness: 0.4))
            return root
        }
        let look = materials(spec, handle: .push)
        let top = FurnitureSpec.Decor.tvStand
        let floating = spec.isWallHung
        let topT: CGFloat = 0.022
        let face = spec.front - 0.012 - reach(look.handle)
        let onLegs = !floating && (look.wood || spec.has("ножк", "скандин", "лофт", "loft", "ретро", "винтаж", "металл"))
        let y0: CGFloat = floating ? 0.15 : (onLegs ? 0.14 : 0.07)
        if onLegs {
            cabinetLegs(root, spec, look, width: w - 0.02, depth: face - spec.back, height: y0, z: (face + spec.back) / 2, inset: 0.05)
        } else if !floating {
            plinth(root, width: w, back: spec.back, face: face, height: y0, recess: 0.03)
        }
        slab(root, look.main, width: w, depth: d, thickness: topT, top: top, corner: 0.003)
        let y1 = top - topT
        let bodyW = w - 0.01
        let bodyH = y1 - y0
        let count = max(1, Int((bodyW / 0.6).rounded()))
        let niche = count >= 3 && count % 2 == 1 ? count / 2 : -1
        let pitch = bodyW / CGFloat(count)
        for (i, column) in FurnitureKit.split(bodyW, count: count).enumerated() {
            if i == niche {
                // Открытая ниша посередине с приставкой.
                shell(root, look, x: column.center, from: y0, to: y1, width: pitch, back: spec.back, depth: face - spec.back)
                let boxD = max(0.08, min(0.22, face - spec.back - 0.06))
                add(root, board(min(0.3, pitch - 0.08), 0.045, boxD, radius: 0.004), FurnitureLook.plastic(UIColor(white: 0.08, alpha: 1), roughness: 0.35),
                    column.center, y0 + boardT + 0.0225, spec.back + 0.03 + boxD / 2)
                continue
            }
            carcass(root, look, x: column.center, from: y0, to: y1, width: pitch, back: spec.back, depth: face - frontT - spec.back)
            front(root, look, x: column.center, y: y0 + bodyH / 2, face: face, width: column.width, height: bodyH - gap,
                  at: CGPoint(x: 0, y: bodyH / 2 - 0.04), length: min(0.3, column.width * 0.4), material: look.main)
        }
        guard !spec.has("без телевиз", "без тв") else { return root }
        let tvW = min(w, max(0.6, min(w * 0.85, 1.65)))
        let tvH = tvW * 9 / 16
        if floating {
            // Телевизор на стене: середина экрана — около 1,15 м, не ниже 0,2 м над тумбой.
            let bottom = max(top + 0.2, min(1.15 - tvH / 2, spec.ceiling - 0.15 - tvH))
            add(root, block(min(0.4, tvW * 0.35), min(0.3, tvH * 0.4), 0.03), black, 0, bottom + tvH / 2, spec.back + 0.015)
            tvPanel(root, width: tvW, bottom: bottom, back: spec.back + 0.03)
            return root
        }
        // Телевизор на тумбе: опорная пластина, стойка за экраном, у широкой тумбы — саундбар.
        let lift: CGFloat = 0.07
        let plateD = min(0.22, d - 0.06)
        add(root, board(min(0.42, tvW * 0.4), 0.012, plateD, radius: 0.004), black, 0, top + 0.006, spec.back + 0.02 + plateD / 2)
        let neck = lift + tvH * 0.35
        add(root, board(0.07, neck, 0.02, radius: 0.003), black, 0, top + neck / 2, spec.back + 0.03)
        tvPanel(root, width: tvW, bottom: top + lift, back: spec.back + 0.04)
        let barZ = spec.back + 0.02 + plateD + 0.045
        if w >= 1.4, barZ + 0.04 <= spec.front {
            add(root, board(min(0.9, tvW * 0.6), 0.055, 0.075, radius: 0.012), FurnitureLook.fabric(UIColor(white: 0.12, alpha: 1), .linen, scale: 0.6),
                0, top + 0.0275, barZ)
        }
        return root
    }

    // MARK: - Кухня

    /// Верх столешницы кухни (на нём мелочи `LivedIn`), толщина столешницы, высота цоколя.
    private static let counterTop = FurnitureSpec.Decor.kitchenCounter
    private static let worktopT = FurnitureKit.Size.worktop
    private static let kitchenPlinth = FurnitureKit.Size.plinth

    /// Нижний модуль гарнитура.
    private enum BayKind { case drawers, doors, sink, hob, dishwasher, bottle }

    /// Модуль от x0 до x1.
    private struct Bay {
        var kind: BayKind
        var x0: CGFloat
        var x1: CGFloat
        var center: CGFloat { (x0 + x1) / 2 }
        var width: CGFloat { x1 - x0 }
    }

    /// Вырез под мойку: центр и размер в плане.
    private typealias Hole = (x: CGFloat, z: CGFloat, w: CGFloat, d: CGFloat)

    /// Кухня по названию: отдельная плита, остров, колонна или духовой шкаф, пенал, техника, вытяжка; мелкий
    /// (до 45 см) или «навесные шкафы» — только верхний ряд; иначе гарнитур в линию.
    private static func kitchen(_ spec: FurnitureSpec) -> SCNNode {
        let suite = spec.has("гарнитур", "кухня", "кухни")
        if !suite {
            if spec.has("плит"), !spec.has("вароч"), spec.width <= 1.0 { return cooker(spec) }
            if spec.has("остров") { return kitchenIsland(spec) }
            if spec.has("колонн") { return ovenColumn(spec) }
            if spec.has("духов") { return spec.applianceHeight >= 1.2 ? ovenColumn(spec) : builtInOven(spec) }
            if spec.has("пенал") { return tallUnit(spec, kitchen: true) }
            if spec.has("холодильн", "морозил", "посудомо", "микроволн", "свч", "винн") { return appliance(spec) }
            if spec.has("вытяж") { return hoodUnit(spec) }
        }
        // Мелкий (до 45 см) или «навесные шкафы» без нижних — только верхний ряд: под мойку и плиту глубины нет.
        if spec.depth < 0.45 || (spec.has("навесн", "верхн") && !spec.has("нижн", "с навесн", "с верхн")) { return kitchenWall(spec) }
        return kitchenRun(spec)
    }

    /// Ручки кухни: «скобы»/«рейлинги» — скобы, «с ручками» — профиль по кромке, иначе без ручек (профиль Gola).
    private static func kitchenHandle(_ spec: FurnitureSpec) -> FurnitureKit.Handle {
        if spec.has("скоб", "рейлинг") { return .bar }
        if spec.has("ручк") { return .edge }
        return .push
    }

    /// Столешница: «мрамор», «бетон», «гранит», «камень»/«кварц», деревянная по названию; иначе к цвету фасадов:
    /// к деревянным — светлый или тёмный кварц, к светлым — дуб, к тёмным — белый мрамор, к остальным — светлый кварц.
    private static func worktopMaterial(_ spec: FurnitureSpec, _ look: Look) -> SCNMaterial {
        if spec.has("мрамор") { return FurnitureLook.marble() }
        if spec.has("бетон") { return FurnitureLook.quartz(UIColor(white: 0.58, alpha: 1)) }
        if spec.has("гранит") { return FurnitureLook.quartz(UIColor(white: 0.16, alpha: 1)) }
        if spec.has("столешниц"), spec.has("дерев", "массив", "дуб", "орех") { return FurnitureLook.wood(spec.woodTone) }
        if spec.has("камен", "кварц") { return FurnitureLook.quartz() }
        let bright = luminance(spec.color)
        if look.wood { return FurnitureLook.quartz(UIColor(white: bright > 0.4 ? 0.93 : 0.2, alpha: 1)) }
        if bright > 0.72 { return FurnitureLook.wood(spec.woodTone) }
        if bright < 0.3 { return FurnitureLook.marble() }
        return FurnitureLook.quartz()
    }

    /// Раскладка нижних модулей шириной w: мойка и варочная — ближе к середине (поднос и травы `LivedIn` стоят по краям:
    /// 0,5 м слева и 0,3 м справа), между ними у длинного гарнитура — посудомойка; по краям — ящики у торцов, двери,
    /// узкие — бутылочницы.
    private static func kitchenBays(width w: CGFloat, sink: Bool, hob: Bool) -> [Bay] {
        let left = -w / 2, right = w / 2
        if w < 0.9 { return [Bay(kind: sink ? .sink : (hob ? .hob : .drawers), x0: left, x1: right)] }
        if w < 1.25 {
            return [Bay(kind: sink ? .sink : .drawers, x0: left, x1: 0), Bay(kind: hob ? .hob : .doors, x0: 0, x1: right)]
        }
        let lo = left + 0.5, hi = right - 0.3
        var core: [BayKind] = []
        if sink { core.append(.sink) }
        if sink, hi - lo >= (hob ? 1.8 : 1.2) { core.append(.dishwasher) }
        if hob { core.append(.hob) }
        if core.isEmpty { return fillerBays(from: left, to: right, outerLeft: true, outerRight: true) }
        let cooking = CGFloat(core.filter { $0 != .dishwasher }.count)
        let size: CGFloat = core.contains(.dishwasher) ? 0.6 : min(0.6, max(0.45, (hi - lo) / cooking))
        let coreWidth = size * CGFloat(core.count)
        var start = coreWidth <= hi - lo ? min(max(-coreWidth / 2, lo), hi - coreWidth) : (lo + hi) / 2 - coreWidth / 2
        start = min(max(start, left), right - coreWidth)
        var bays: [Bay] = []
        var cursor = start
        for kind in core {
            bays.append(Bay(kind: kind, x0: cursor, x1: cursor + size))
            cursor += size
        }
        // Остаток у торца меньше 12 см — к соседнему модулю.
        if right - cursor < 0.12 {
            bays[bays.count - 1].x1 = right
        } else {
            bays += fillerBays(from: cursor, to: right, outerLeft: false, outerRight: true)
        }
        if start - left < 0.12 {
            bays[0].x0 = left
        } else {
            bays.insert(contentsOf: fillerBays(from: left, to: start, outerLeft: true, outerRight: false), at: 0)
        }
        return bays
    }

    /// Модули от a до b по ≈ 0,6 м: у торца гарнитура — ящики, внутри — двери, узкие (до 35 см) — бутылочницы.
    private static func fillerBays(from a: CGFloat, to b: CGFloat, outerLeft: Bool, outerRight: Bool) -> [Bay] {
        let n = max(1, Int(((b - a) / 0.6).rounded()))
        let pitch = (b - a) / CGFloat(n)
        return (0..<n).map { i in
            let outer = (outerLeft && i == 0) || (outerRight && i == n - 1)
            let kind: BayKind = pitch < 0.35 ? .bottle : (outer ? .drawers : .doors)
            return Bay(kind: kind, x0: a + pitch * CGFloat(i), x1: a + pitch * CGFloat(i + 1))
        }
    }

    /// Корпус кухонного модуля (острый брусок: виден только торец гарнитура) и тёмная подложка по лицу.
    private static func kitchenCarcass(_ root: SCNNode, _ look: Look, x: CGFloat, from y0: CGFloat, to y1: CGFloat, width: CGFloat,
                                       back: CGFloat, depth: CGFloat) {
        let h = max(0.02, y1 - y0), d = max(0.01, depth - 0.002), y = (y0 + y1) / 2
        add(root, block(width, h, d), look.tall, x, y, back + d / 2)
        add(root, block(width - 0.004, h - 0.004, 0.0015), look.shadow, x, y, back + depth - 0.00125)
    }

    /// Нижние модули: корпуса (у мойки — только боковины выше чаши), фасады, духовой шкаф под варочной, профиль Gola.
    private static func lowerRun(_ root: SCNNode, _ look: Look, _ spec: FurnitureSpec, bays: [Bay], back: CGFloat, face: CGFloat) {
        let bodyTop = counterTop - worktopT
        let gola = look.handle == .push
        let channel: CGFloat = gola ? 0.032 : 0
        let frontTop = bodyTop - channel
        let y0 = kitchenPlinth + gap / 2
        let depth = face - frontT - back
        let edge = look.handle == .edge
        let wide: CGFloat = 0.32, narrow: CGFloat = 0.16
        for bay in bays {
            let fw = bay.width - gap
            if bay.kind == .sink {
                let below = counterTop - 0.21
                kitchenCarcass(root, look, x: bay.center, from: kitchenPlinth, to: below, width: bay.width, back: back, depth: depth)
                let h = bodyTop - below
                for sx in [CGFloat(-1), 1] {
                    add(root, block(boardT, h, depth - 0.002), look.tall, bay.center + sx * (bay.width / 2 - boardT / 2), below + h / 2,
                        back + (depth - 0.002) / 2)
                }
                add(root, block(bay.width - 0.004, h, 0.0015), look.shadow, bay.center, below + h / 2, back + depth - 0.00125)
            } else {
                kitchenCarcass(root, look, x: bay.center, from: kitchenPlinth, to: bodyTop, width: bay.width, back: back, depth: depth)
            }
            switch bay.kind {
            case .drawers:
                var y = frontTop
                for h in [CGFloat(0.16), 0.28, frontTop - y0 - 0.44] {
                    front(root, look, x: bay.center, y: y - h / 2, face: face, width: fw, height: h - gap,
                          at: CGPoint(x: 0, y: edge ? h / 2 - 0.008 : h / 2 - min(0.045, h * 0.3)), length: fw >= 0.5 ? wide : narrow,
                          material: look.main)
                    y -= h
                }
            case .hob where fw >= 0.42 && !spec.has("без духов"):
                let ovenTop = frontTop - 0.004
                let ovenBottom = ovenTop - 0.595
                oven(root, x: bay.center, from: ovenBottom, to: ovenTop, width: fw - 0.004, face: face - 0.006)
                let h = ovenBottom - gap - y0
                if h > 0.05 {
                    front(root, look, x: bay.center, y: y0 + h / 2, face: face, width: fw, height: h,
                          at: CGPoint(x: 0, y: edge ? h / 2 - 0.008 : h / 2 - min(0.04, h * 0.3)), length: fw >= 0.5 ? wide : narrow,
                          material: look.main)
                }
            case .dishwasher, .bottle:
                let h = frontTop - y0
                front(root, look, x: bay.center, y: y0 + h / 2 - gap / 2, face: face, width: fw, height: h - gap,
                      at: CGPoint(x: 0, y: edge ? h / 2 - 0.008 : h / 2 - 0.05), length: min(wide, fw * 0.6))
            default:
                // Двери (и мойка, и узкая варочная без духовки): ручка у верхнего угла со стороны открывания.
                let h = frontTop - y0
                let count = fw > 0.65 ? 2 : 1
                for (i, column) in FurnitureKit.split(bay.width, count: count).enumerated() {
                    let side: CGFloat = count == 1 ? 1 : (i == 0 ? 1 : -1)
                    front(root, look, x: bay.center + column.center, y: y0 + h / 2 - gap / 2, face: face, width: column.width,
                          height: h - gap, at: CGPoint(x: side * (column.width / 2 - (edge ? 0.008 : 0.04)), y: h / 2 - (edge ? 0.1 : 0.12)),
                          length: narrow, vertical: true)
                }
            }
        }
        if gola, let first = bays.first, let last = bays.last {
            // Профиль Gola: тёмный канал под столешницей с алюминиевой кромкой.
            let w = last.x1 - first.x0, cx = (last.x1 + first.x0) / 2
            add(root, block(w, channel, 0.02), look.shadow, cx, bodyTop - channel / 2, face - 0.015)
            add(root, block(w, 0.004, 0.024), FurnitureLook.metal(.brushed), cx, bodyTop - 0.002, face - 0.013)
        }
    }

    /// Вырез под мойку в модуле bay: чаша у стены (за ней — смеситель), depth — глубина столешницы над корпусом.
    private static func sinkHole(_ bay: Bay, back: CGFloat, depth: CGFloat) -> Hole {
        let bw = clamp(bay.width - 0.14, 0.32, 0.55)
        let bd = max(0.15, min(clamp(depth - 0.2, 0.3, 0.42), depth - 0.14))
        return (bay.center, back + 0.08 + bd / 2, bw, bd)
    }

    /// Столешница (верх — 0,9 м) от back глубиной depth; с вырезом под мойку — из четырёх частей.
    private static func worktop(_ root: SCNNode, _ material: SCNMaterial, width w: CGFloat, back: CGFloat, depth d: CGFloat, hole: Hole?) {
        let t = worktopT
        let y = counterTop - t / 2
        func piece(_ x0: CGFloat, _ x1: CGFloat, _ z0: CGFloat, _ z1: CGFloat, edge: CGFloat) {
            guard x1 - x0 > 0.002, z1 - z0 > 0.002 else { return }
            add(root, FurnitureMesh.slab(x1 - x0, z1 - z0, thickness: t, edge: edge, bottomEdge: 0.001), material, (x0 + x1) / 2, y, (z0 + z1) / 2)
        }
        guard let hole else {
            piece(-w / 2, w / 2, back, back + d, edge: 0.003)
            return
        }
        // Части стыкуются без скругления (иначе на стыках — бороздки).
        piece(-w / 2, hole.x - hole.w / 2, back, back + d, edge: 0.001)
        piece(hole.x + hole.w / 2, w / 2, back, back + d, edge: 0.001)
        piece(hole.x - hole.w / 2, hole.x + hole.w / 2, back, hole.z - hole.d / 2, edge: 0.001)
        piece(hole.x - hole.w / 2, hole.x + hole.w / 2, hole.z + hole.d / 2, back + d, edge: 0.001)
    }

    /// Мойка: стальная чаша вровень со столешницей, слив, смеситель с высоким изливом за чашей.
    private static func sink(_ root: SCNNode, _ hole: Hole, faucetZ: CGFloat) {
        let steel = FurnitureLook.metal(.brushed)
        let chrome = FurnitureLook.metal(.chrome)
        let bowl: CGFloat = 0.19
        let base = counterTop - bowl + 0.0005
        add(root, FurnitureMesh.basin(hole.w, hole.d, height: bowl, wall: 0.008, corner: 0.035, floor: 0.006, segments: 4), steel, hole.x, base,
            hole.z)
        add(root, FurnitureMesh.disc(radius: 0.03, segments: 16), FurnitureLook.gap(), hole.x, base + 0.0065, hole.z)
        add(root, FurnitureMesh.cylinder(radius: 0.024, height: 0.05, edge: 0.004, segments: 16), chrome, hole.x, counterTop, faucetZ)
        let neck = [FurnitureKit.point(0, 0.04, 0), FurnitureKit.point(0, 0.3, 0), FurnitureKit.point(0, 0.3, 0.19), FurnitureKit.point(0, 0.22, 0.19)]
        add(root, FurnitureMesh.tube(neck, radius: 0.011, bend: 0.07, sides: 10), chrome, hole.x, counterTop, faucetZ)
        add(root, FurnitureMesh.tube([FurnitureKit.point(0, 0, 0), FurnitureKit.point(0.055, 0.03, 0)], radius: 0.006, sides: 8), chrome,
            hole.x + 0.006, counterTop + 0.1, faucetZ)
    }

    /// Варочная панель на поверхности surface: стеклокерамика с зонами и сенсорной полосой; «газ» — горелки под чугунными
    /// решётками. Узкая (до 40 см) — две зоны одна за другой.
    private static func hob(_ root: SCNNode, x: CGFloat, z: CGFloat, width w: CGFloat, depth d: CGFloat, gas: Bool,
                            surface: CGFloat = FurnitureSpec.Decor.kitchenCounter) {
        let t: CGFloat = 0.006
        let glassTop = surface + t - 0.001
        add(root, FurnitureMesh.slab(w, d, thickness: t, corner: 0.006, edge: 0.002, bottomEdge: 0.001), FurnitureLook.screen(), x, glassTop - t / 2, z)
        let narrow = w < 0.4
        // Зоны: доля ширины и глубины от середины, радиус.
        var zones: [(CGFloat, CGFloat, CGFloat)] = [(0, -0.22, 0.09), (0, 0.22, 0.075)]
        if !narrow { zones = [(-0.25, -0.22, 0.1), (0.25, -0.22, 0.08), (-0.25, 0.2, 0.085), (0.25, 0.22, 0.105)] }
        let scale = min(1, w / (narrow ? 0.3 : 0.58), d / 0.5)
        if gas {
            let iron = FurnitureLook.metal(.black)
            let steel = FurnitureLook.metal(.brushed)
            for (fx, fz, r) in zones {
                let radius = max(0.028, r * scale * 0.45)
                let px = x + fx * w * 0.95, pz = z + fz * d * 0.95
                add(root, FurnitureMesh.cylinder(radius: radius + 0.012, height: 0.008, segments: 16), steel, px, glassTop, pz)
                add(root, FurnitureMesh.cylinder(radius: radius, height: 0.016, edge: 0.003, segments: 16), iron, px, glassTop + 0.008, pz)
            }
            // Решётки: рама и перемычка между горелками, лежат на стекле.
            let parts = narrow ? 1 : 2
            let cell = w / CGFloat(parts)
            let y = glassTop + 0.012
            let hd = d / 2 - 0.015
            for k in 0..<parts {
                let cx = x - w / 2 + cell * (CGFloat(k) + 0.5)
                let hw = cell / 2 - 0.012
                let frame = [FurnitureKit.point(cx - hw, y, z - hd), FurnitureKit.point(cx + hw, y, z - hd), FurnitureKit.point(cx + hw, y, z + hd),
                             FurnitureKit.point(cx - hw, y, z + hd)]
                add(root, FurnitureMesh.bar(frame, width: 0.008, height: 0.024, corner: 0.002, closed: true), iron, 0, 0, 0)
                add(root, FurnitureMesh.bar([FurnitureKit.point(cx - hw, y, z), FurnitureKit.point(cx + hw, y, z)], width: 0.008, height: 0.024,
                                            corner: 0.002), iron, 0, 0, 0)
            }
            return
        }
        let marking = FurnitureLook.plastic(UIColor(white: 0.55, alpha: 1), roughness: 0.4)
        for (fx, fz, r) in zones {
            let radius = r * scale
            add(root, FurnitureMesh.lathe([(radius, 0), (radius - 0.004, 0)], segments: 24, caps: false), marking, x + fx * w * 0.95,
                glassTop + 0.0003, z + fz * d * 0.95)
        }
        add(root, block(w * 0.35, 0.001, 0.028), marking, x, glassTop + 0.0002, z + d / 2 - 0.035)
    }

    /// Встроенный духовой шкаф: панель управления (сталь) с дисплеем и ручками, дверь — тёмное стекло, ручка‑штанга.
    /// Лицо двери — на z = face, низ — y0, верх — y1.
    private static func oven(_ root: SCNNode, x: CGFloat, from y0: CGFloat, to y1: CGFloat, width: CGFloat, face: CGFloat) {
        let steel = FurnitureLook.metal(.brushed)
        let glass = FurnitureLook.screen()
        let panel: CGFloat = 0.09
        add(root, board(width, panel, 0.02, radius: 0.002), steel, x, y1 - panel / 2, face - 0.01)
        add(root, block(width * 0.22, 0.03, 0.002), glass, x, y1 - panel / 2, face + 0.0005)
        for k in [CGFloat(-1), 1] {
            let knob = add(root, FurnitureMesh.cylinder(radius: 0.017, height: 0.016, edge: 0.003, segments: 12), steel, x + k * width * 0.32,
                           y1 - panel / 2, face)
            knob.eulerAngles.x = Float.pi / 2
        }
        let door = y1 - y0 - panel - 0.004
        add(root, board(width, door, 0.022, radius: 0.003), glass, x, y0 + door / 2, face - 0.011)
        let l = width * 0.8
        let points = [FurnitureKit.point(-l / 2, 0, -0.002), FurnitureKit.point(-l / 2, 0, 0.02), FurnitureKit.point(l / 2, 0, 0.02),
                      FurnitureKit.point(l / 2, 0, -0.002)]
        add(root, FurnitureMesh.tube(points, radius: 0.007, bend: 0.012, sides: 10), steel, x, y0 + door - 0.05, face)
    }

    /// Встроенная микроволновая печь: стальная рамка, тёмное окно двери, панель справа.
    private static func microwavePanel(_ root: SCNNode, x: CGFloat, from y0: CGFloat, to y1: CGFloat, width: CGFloat, face: CGFloat) {
        let h = y1 - y0
        let glass = FurnitureLook.screen()
        add(root, board(width, h, 0.02, radius: 0.002), FurnitureLook.metal(.brushed), x, y0 + h / 2, face - 0.01)
        add(root, block(width * 0.68, h - 0.08, 0.003), glass, x - width * 0.1, y0 + h / 2, face + 0.0005)
        add(root, block(width * 0.12, 0.03, 0.003), glass, x + width * 0.36, y1 - 0.06, face + 0.0005)
    }

    /// Вытяжка: козырёк над варочной (низ — y0) с тёмным фильтром и короб до top.
    private static func hood(_ root: SCNNode, _ material: SCNMaterial, x: CGFloat, back: CGFloat, width: CGFloat, depth: CGFloat,
                             from y0: CGFloat, to top: CGFloat) {
        let canopy: CGFloat = 0.05
        add(root, board(width, canopy, depth, radius: 0.004), material, x, y0 + canopy / 2, back + depth / 2)
        add(root, block(width * 0.9, 0.002, depth * 0.8), FurnitureLook.gap(), x, y0 - 0.0005, back + depth / 2)
        let chimney = top - y0 - canopy
        if chimney > 0.05 {
            add(root, board(0.26, chimney, min(0.24, depth), radius: 0.003), material, x, y0 + canopy + chimney / 2, back + min(0.24, depth) / 2)
        }
    }

    /// Навесной кухонный модуль: корпус на стене и одна‑две двери; без ручек — фасад ниже корпуса на 18 мм (захват).
    private static func wallUnit(_ root: SCNNode, _ look: Look, x: CGFloat, width: CGFloat, from y0: CGFloat, to y1: CGFloat,
                                 back: CGFloat, depth: CGFloat) {
        let face = back + depth
        kitchenCarcass(root, look, x: x, from: y0, to: y1, width: width - 0.002, back: back, depth: depth - frontT)
        let lip: CGFloat = look.handle == .push ? 0.018 : 0
        let h = y1 - y0 + lip
        let count = width > 0.65 ? 2 : 1
        for (i, column) in FurnitureKit.split(width - 0.002, count: count).enumerated() {
            let side: CGFloat = count == 1 ? 1 : (i == 0 ? 1 : -1)
            front(root, look, x: x + column.center, y: y0 - lip + h / 2, face: face, width: column.width, height: h - gap,
                  at: CGPoint(x: side * (column.width / 2 - 0.04), y: -h / 2 + 0.1), length: 0.128, vertical: true)
        }
    }

    /// Кухонный гарнитур в линию: цоколь, нижние модули, столешница (верх — 0,9 м), мойка со смесителем, варочная
    /// с духовым шкафом, навесные шкафы (1,45…2,2 м) и вытяжка над плитой. Мойка и варочная есть по умолчанию;
    /// если названо что‑то одно («с мойкой», «с плитой») — только оно.
    private static func kitchenRun(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec, handle: kitchenHandle(spec))
        let w = spec.width
        let d = min(spec.depth, 0.9)
        let back = spec.back
        let face = back + d - max(0.022, reach(look.handle))
        let mentionsSink = spec.has("мойк", "раковин")
        let mentionsHob = spec.has("плит", "вароч", "духов")
        let explicit = mentionsSink || mentionsHob
        let sinkOn = (explicit ? mentionsSink : true) && !spec.has("без мойк")
        let hobOn = (explicit ? mentionsHob : w >= 1.0) && !spec.has("без плит", "без вароч")
        let bays = kitchenBays(width: w, sink: sinkOn, hob: hobOn)
        plinth(root, width: w, back: back, face: face, height: kitchenPlinth)
        lowerRun(root, look, spec, bays: bays, back: back, face: face)
        let hole = bays.first(where: { $0.kind == .sink }).map { sinkHole($0, back: back, depth: d) }
        worktop(root, worktopMaterial(spec, look), width: w, back: back, depth: d, hole: hole)
        if let hole { sink(root, hole, faucetZ: hole.z - hole.d / 2 - 0.045) }
        let hobBay = bays.first(where: { $0.kind == .hob })
        if let bay = hobBay {
            hob(root, x: bay.center, z: back + d / 2, width: clamp(bay.width - 0.03, 0.28, 0.6), depth: min(clamp(d - 0.08, 0.36, 0.52), d - 0.06),
                gas: spec.has("газ"))
        }
        // Навесные шкафы и вытяжка.
        let wallBottom: CGFloat = 1.45
        let wallTop = min(2.2, spec.ceiling - 0.03)
        let uppers = !spec.has("без верхн", "без навесн") && wallTop - wallBottom >= 0.4
        let hoodOn = hobBay != nil && !spec.has("без вытяж")
        let wd = min(0.33, d * 0.55)
        if uppers {
            for bay in bays where !(hoodOn && bay.kind == .hob) {
                wallUnit(root, look, x: bay.center, width: bay.width, from: wallBottom, to: wallTop, back: back, depth: wd)
            }
        }
        if hoodOn, let bay = hobBay {
            hood(root, FurnitureLook.metal(.brushed), x: bay.center, back: back, width: min(bay.width - 0.01, 0.6), depth: min(0.48, d - 0.05),
                 from: wallBottom + 0.17, to: uppers ? wallTop : spec.ceiling - 0.005)
        }
        return root
    }

    /// Кухонный остров: модули с ящиками к лицу (+z), сзади у глубокого — свес столешницы для табуретов; столешница
    /// во весь габарит (верх — 0,9 м); «с мойкой», «с варочной» — мойка или варочная панель.
    private static func kitchenIsland(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec, handle: kitchenHandle(spec))
        let w = spec.width, d = spec.depth
        let overhang: CGFloat = d >= 0.85 ? clamp(d - 0.62, 0.2, 0.35) : 0
        let ends: CGFloat = w >= 1.2 ? 0.025 : 0
        let back = spec.back + overhang
        let face = spec.front - max(0.022, reach(look.handle))
        let bodyW = w - ends * 2
        let bays = kitchenBays(width: bodyW, sink: spec.has("мойк"), hob: spec.has("плит", "вароч"))
        plinth(root, width: bodyW, back: back + 0.05, face: face, height: kitchenPlinth)
        lowerRun(root, look, spec, bays: bays, back: back, face: face)
        let depth = spec.front - back
        let hole = bays.first(where: { $0.kind == .sink }).map { sinkHole($0, back: back, depth: depth) }
        worktop(root, worktopMaterial(spec, look), width: w, back: spec.back, depth: d, hole: hole)
        if let hole { sink(root, hole, faucetZ: hole.z - hole.d / 2 - 0.045) }
        if let bay = bays.first(where: { $0.kind == .hob }) {
            hob(root, x: bay.center, z: back + depth / 2, width: clamp(bay.width - 0.03, 0.28, 0.6),
                depth: min(clamp(depth - 0.08, 0.36, 0.52), depth - 0.06), gas: spec.has("газ"))
        }
        return root
    }

    /// Только навесные шкафы (низ — 1,45 м, верх — 2,2 м или под потолком); «с вытяжкой» — вытяжка посередине.
    private static func kitchenWall(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec, handle: kitchenHandle(spec))
        let w = spec.width
        let depth = min(spec.depth, 0.4)
        let top = min(2.2, spec.ceiling - 0.03)
        let bottom = max(1.2, min(1.45, top - 0.4))
        let count = max(1, Int((w / 0.6).rounded()))
        let pitch = w / CGFloat(count)
        let hoodAt = spec.has("вытяж") && count >= 3 ? count / 2 : -1
        for i in 0..<count {
            let x = -w / 2 + pitch * (CGFloat(i) + 0.5)
            if i == hoodAt {
                hood(root, FurnitureLook.metal(.brushed), x: x, back: spec.back, width: min(pitch - 0.01, 0.6), depth: min(0.48, spec.depth),
                     from: bottom + 0.17, to: top)
            } else {
                wallUnit(root, look, x: x, width: pitch, from: bottom, to: top, back: spec.back, depth: depth)
            }
        }
        return root
    }

    /// Вытяжка отдельным предметом: козырёк цвета предмета на 1,62 м (над варочной) и короб до потолка.
    private static func hoodUnit(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let y0 = max(1.2, min(1.62, spec.ceiling - 0.45))
        hood(root, enamel(spec), x: 0, back: spec.back, width: spec.width, depth: min(spec.depth, 0.5), from: y0, to: spec.ceiling - 0.005)
        return root
    }

    // MARK: - Техника

    /// Техника по названию: холодильник (Side‑by‑Side, морозильник, ларь), винный шкаф, холодильная витрина,
    /// посудомоечная машина, плита, духовой шкаф (под столешницей или в колонне), микроволновая печь, вытяжка, кондиционер.
    private static func appliance(_ spec: FurnitureSpec) -> SCNNode {
        if spec.has("кондиционер", "сплит") { return airConditioner(spec) }
        if spec.has("вытяж") { return hoodUnit(spec) }
        if spec.has("витрин") { return displayFridge(spec) }
        if spec.has("винн", "вино", "вина") { return wineCooler(spec) }
        if spec.has("посудомо") { return dishwasher(spec) }
        if spec.has("вароч") { return kitchenRun(spec) }
        if spec.has("плит"), !spec.has("колонн") { return cooker(spec) }
        if spec.has("микроволн", "свч") { return microwave(spec) }
        if spec.has("колонн") || (spec.has("духов") && spec.applianceHeight >= 1.2) { return ovenColumn(spec) }
        if spec.has("духов") { return builtInOven(spec) }
        if spec.has("морозил"), spec.has("ларь") { return chestFreezer(spec) }
        if spec.has("морозил") { return fridge(spec, freezer: true) }
        if spec.has("холод") || spec.applianceHeight >= 1.2 { return fridge(spec, freezer: false) }
        return dishwasher(spec)
    }

    /// Техника без выбранного цвета — шлифованная сталь, а не случайный цвет палитры комнаты.
    static let steel = UIColor(red: 0.76, green: 0.77, blue: 0.78, alpha: 1)
    /// Кашпо без выбранного цвета — светлая глина.
    static let clay = UIColor(red: 0.86, green: 0.84, blue: 0.80, alpha: 1)

    /// Цвет предмета, пока его не выбрали сами: у техники и кашпо — свой, у остального — из палитры комнаты.
    static func plain(_ model: String, else palette: UIColor) -> UIColor {
        switch model {
        case "appliance": steel
        case "plant": clay
        default: palette
        }
    }

    /// Корпус техники цвета предмета: «нержавейка», «сталь», «металлик» — шлифованный металл, иначе эмаль (глянец,
    /// «матовая» — полуматовая).
    private static func enamel(_ spec: FurnitureSpec) -> SCNMaterial {
        if spec.color === steel || spec.has("нерж", "сталь", "стальн", "металл", "inox", "steel", "серебр") {
            let m = FurnitureLook.metal(.brushed)
            m.diffuse.contents = spec.color
            return m
        }
        return FurnitureLook.lacquer(spec.color, gloss: !spec.has("матов"))
    }

    /// Свечение без источника света и без имени "lamp": подсветка витрины и винного шкафа.
    private static func shine(_ color: UIColor, _ intensity: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = color
        m.emission.contents = color
        m.emission.intensity = intensity
        m.roughness.contents = 0.6
        m.metalness.contents = 0.0
        return m
    }

    /// Ручка‑скоба техники: от точки (x, y0) до (x, y1) на лице face (vertical) или горизонтальная длиной length.
    private static func applianceGrip(_ root: SCNNode, _ material: SCNMaterial, x: CGFloat, y: CGFloat, face: CGFloat, length: CGFloat,
                                      vertical: Bool, reach: CGFloat = 0.034, radius: CGFloat = 0.009) {
        let l = max(0.06, length)
        let points = vertical
            ? [FurnitureKit.point(0, -l / 2, 0), FurnitureKit.point(0, -l / 2, reach), FurnitureKit.point(0, l / 2, reach), FurnitureKit.point(0, l / 2, 0)]
            : [FurnitureKit.point(-l / 2, 0, 0), FurnitureKit.point(-l / 2, 0, reach), FurnitureKit.point(l / 2, 0, reach), FurnitureKit.point(l / 2, 0, 0)]
        add(root, FurnitureMesh.tube(points, radius: radius, bend: 0.015, sides: 10), material, x, y, face)
    }

    /// Холодильник: корпус и двери цвета предмета, решётка внизу, ручки‑скобы. Широкий или «Side‑by‑Side» — две двери
    /// рядом с диспенсером; высокий — морозильник внизу (36 % высоты); морозильник и низкий — одна дверь;
    /// «встраиваемый» — кухонный пенал с фасадами.
    private static func fridge(_ spec: FurnitureSpec, freezer: Bool) -> SCNNode {
        if spec.has("встраив", "встроен") { return tallUnit(spec, kitchen: true) }
        let root = SCNNode()
        let w = spec.width
        let h = max(0.5, min(spec.applianceHeight, spec.ceiling - 0.02))
        let shell = enamel(spec)
        let metal = FurnitureLook.metal(spec.has("чёрн", "черн") ? .black : .brushed)
        let doorT: CGFloat = 0.05
        let face = spec.front - 0.046
        let bodyD = max(0.2, face - doorT - spec.back)
        let foot: CGFloat = 0.012
        add(root, board(w - 0.004, h - foot, bodyD, radius: 0.006), shell, 0, foot + (h - foot) / 2, spec.back + bodyD / 2)
        // Решётка под дверьми.
        let doorsBottom: CGFloat = 0.07
        add(root, block(w - 0.004, doorsBottom - foot, doorT - 0.01), shell, 0, foot + (doorsBottom - foot) / 2, face - doorT / 2 - 0.005)
        add(root, block(w - 0.08, 0.025, 0.004), FurnitureLook.gap(), 0, foot + (doorsBottom - foot) / 2, face - 0.0125)
        func door(_ x: CGFloat, _ y0: CGFloat, _ y1: CGFloat, _ width: CGFloat) {
            add(root, board(width, y1 - y0, doorT, radius: 0.008), shell, x, (y0 + y1) / 2, face - doorT / 2)
        }
        let sideBySide = !freezer && h >= 1.4 && (w >= 0.8 || spec.has("side", "сайд", "двухдвер", "двустворч"))
        if sideBySide {
            let halves = FurnitureKit.split(w, count: 2)
            for (i, half) in halves.enumerated() {
                door(half.center, doorsBottom, h, half.width)
                let sx: CGFloat = i == 0 ? 1 : -1
                let gy0 = max(doorsBottom + 0.1, h * 0.38), gy1 = min(h - 0.08, h * 0.82)
                applianceGrip(root, metal, x: half.center + sx * (half.width / 2 - 0.045), y: (gy0 + gy1) / 2, face: face, length: gy1 - gy0,
                              vertical: true)
            }
            // Диспенсер льда и воды на левой двери.
            let left = halves[0]
            add(root, block(min(0.22, left.width * 0.55), 0.3, 0.004), FurnitureLook.gap(), left.center - 0.02, h * 0.6, face + 0.001)
            add(root, block(min(0.1, left.width * 0.25), 0.05, 0.003), FurnitureLook.screen(), left.center - 0.02, h * 0.6 + 0.2, face + 0.001)
            return root
        }
        let gx = w / 2 - 0.05
        if freezer || h < 1.4 {
            door(0, doorsBottom, h, w - 0.004)
            let length = min(0.45, (h - doorsBottom) * 0.35)
            applianceGrip(root, metal, x: gx, y: h - 0.08 - length / 2, face: face, length: length, vertical: true)
            return root
        }
        // Морозильная камера внизу, холодильная — сверху.
        let split = doorsBottom + (h - doorsBottom) * 0.36
        door(0, doorsBottom, split - gap / 2, w - 0.004)
        door(0, split + gap / 2, h, w - 0.004)
        applianceGrip(root, metal, x: gx, y: split - 0.06 - 0.12, face: face, length: 0.24, vertical: true)
        let upper = min(0.5, (h - split) * 0.45)
        applianceGrip(root, metal, x: gx, y: split + 0.08 + upper / 2, face: face, length: upper, vertical: true)
        return root
    }

    /// Морозильный ларь: низкий корпус, крышка во всю ширину с захватом спереди.
    private static func chestFreezer(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let w = spec.width, d = spec.depth
        let h = max(0.6, min(spec.applianceHeight, 1.0))
        let shell = enamel(spec)
        let lid: CGFloat = 0.07
        add(root, block(w - 0.06, 0.04, d - 0.06), FurnitureLook.gap(), 0, 0.02, 0)
        let bodyH = h - lid - 0.043
        add(root, board(w - 0.01, bodyH, d - 0.02, radius: 0.008), shell, 0, 0.04 + bodyH / 2, -0.01)
        add(root, board(w, lid, d, radius: 0.012), shell, 0, h - lid / 2, 0)
        add(root, board(min(0.3, w * 0.3), 0.015, 0.004, radius: 0.001), FurnitureLook.gap(), 0, h - lid + 0.02, spec.front - 0.0015)
        return root
    }

    /// Винный шкаф: корпус цвета предмета, стеклянная дверь в тёмной раме, внутри — подсветка и полки с лежащими
    /// бутылками (донышками к двери).
    private static func wineCooler(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let w = spec.width
        let h = max(0.45, min(spec.applianceHeight, spec.ceiling - 0.03))
        let shell = enamel(spec)
        let back = spec.back
        let doorT: CGFloat = 0.03
        let face = spec.front - 0.04
        let bodyD = face - doorT - back
        let side: CGFloat = 0.03, foot: CGFloat = 0.07, topT: CGFloat = 0.03
        let innerW = w - side * 2
        for sx in [CGFloat(-1), 1] {
            add(root, block(side, h - foot, bodyD), shell, sx * (w / 2 - side / 2), foot + (h - foot) / 2, back + bodyD / 2)
        }
        add(root, block(innerW, topT, bodyD), shell, 0, h - topT / 2, back + bodyD / 2)
        add(root, block(innerW, 0.03, bodyD), shell, 0, foot + 0.015, back + bodyD / 2)
        add(root, block(w - 0.004, foot, bodyD - 0.02), FurnitureLook.gap(), 0, foot / 2, back + (bodyD - 0.02) / 2)
        let innerBottom = foot + 0.03, innerTop = h - topT
        add(root, block(innerW, innerTop - innerBottom, 0.01), shine(UIColor(red: 0.95, green: 0.8, blue: 0.62, alpha: 1), 0.22), 0,
            (innerBottom + innerTop) / 2, back + 0.005)
        // Полки с бутылками.
        let wood = FurnitureLook.wood(.oak)
        let bottles = [FurnitureLook.plastic(UIColor(red: 0.07, green: 0.14, blue: 0.09, alpha: 1), roughness: 0.18),
                       FurnitureLook.plastic(UIColor(red: 0.2, green: 0.05, blue: 0.05, alpha: 1), roughness: 0.18)]
        let pitch: CGFloat = 0.1
        let rows = max(1, Int((innerTop - innerBottom - 0.02) / pitch))
        let perRow = max(1, Int((innerW - 0.01) / 0.08))
        let length = max(0.1, min(0.28, bodyD - 0.05))
        let shelfFront = back + bodyD - 0.005
        for r in 0..<rows {
            let y = innerBottom + 0.01 + CGFloat(r) * pitch
            add(root, block(innerW - 0.004, 0.025, 0.018), wood, 0, y + 0.0125, shelfFront - 0.009)
            for k in 0..<perRow {
                let x = -innerW / 2 + innerW * (CGFloat(k) + 0.5) / CGFloat(perRow)
                let bottle = add(root, FurnitureMesh.cylinder(radius: 0.036, height: length, segments: 10), bottles[(r + k) % 2], x, y + 0.025 + 0.036,
                                 shelfFront - 0.025 - length)
                bottle.eulerAngles.x = Float.pi / 2
            }
        }
        // Дверь: рама и тонированное стекло, ручка‑скоба.
        let frame = FurnitureLook.metal(.black)
        let doorH = h - foot - 0.004
        let f: CGFloat = 0.035
        let dz = face - doorT / 2
        for sx in [CGFloat(-1), 1] {
            add(root, block(f, doorH, doorT), frame, sx * (w / 2 - 0.002 - f / 2), foot + doorH / 2, dz)
        }
        for sy in [CGFloat(0), 1] {
            add(root, block(w - 0.004 - f * 2, f, doorT), frame, 0, foot + f / 2 + sy * (doorH - f), dz)
        }
        add(root, block(w - 0.004 - f * 2 + 0.004, doorH - f * 2 + 0.004, 0.006), FurnitureLook.glass(opacity: 0.3, tint: UIColor(white: 0.3, alpha: 1)),
            0, foot + doorH / 2, dz)
        applianceGrip(root, FurnitureLook.metal(.brushed), x: w / 2 - 0.02, y: foot + doorH * 0.6, face: face, length: min(0.35, doorH * 0.45),
                      vertical: true, reach: 0.028, radius: 0.007)
        return root
    }

    /// Холодильная витрина: низ цвета предмета на цоколе, выкладка на стальном поддоне, торцы‑трапеции, наклонное стекло
    /// к лицу, крыша с подсветкой и задняя стенка.
    private static func displayFridge(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let w = spec.width, d = spec.depth
        let h = max(0.9, min(spec.applianceHeight, spec.ceiling - 0.05))
        let shell = enamel(spec)
        let steel = FurnitureLook.metal(.brushed)
        let deck = max(0.5, min(0.85, h - 0.35))
        let socle: CGFloat = 0.1
        plinth(root, width: w, back: spec.back, face: spec.front, height: socle, recess: 0.04)
        add(root, board(w, deck - socle, d, radius: 0.004), shell, 0, socle + (deck - socle) / 2, 0)
        // Торцы: трапеции в плоскости y‑z (призма вдоль x — узел повёрнут: x ← y, y ← −x).
        let end: CGFloat = 0.03
        let roofBack = spec.back + min(0.3, d * 0.4)
        var ends = Blocks()
        let outline: [(CGFloat, CGFloat)] = [(-deck, spec.back), (-deck, spec.front), (-h, roofBack), (-h, spec.back)]
        ends.prism(outline, from: -w / 2, to: -w / 2 + end)
        ends.prism(outline, from: w / 2 - end, to: w / 2)
        let holder = SCNNode()
        holder.eulerAngles.z = -Float.pi / 2
        root.addChildNode(holder)
        ends.attach(holder, shell)
        let innerW = w - end * 2
        // Крыша с подсветкой снизу и задняя стенка.
        add(root, block(innerW, 0.03, roofBack - spec.back), shell, 0, h - 0.015, (spec.back + roofBack) / 2)
        add(root, block(innerW - 0.02, 0.004, 0.03), shine(UIColor(white: 0.95, alpha: 1), 0.5), 0, h - 0.032, roofBack - 0.03)
        add(root, block(innerW, h - deck - 0.03, 0.02), shell, 0, deck + (h - deck - 0.03) / 2, spec.back + 0.01)
        // Наклонное стекло от лица выкладки к краю крыши.
        let bottomY = deck + 0.01, bottomZ = spec.front - 0.012
        let topY = h - 0.03, topZ = roofBack - 0.004
        let dy = topY - bottomY, dz = topZ - bottomZ
        let pane = mount(root, 0, (bottomY + topY) / 2, (bottomZ + topZ) / 2)
        pane.eulerAngles.x = Float(atan2(dz, dy))
        pane.addChildNode(FurnitureKit.node(block(innerW, (dy * dy + dz * dz).squareRoot(), 0.008), FurnitureLook.glass(opacity: 0.14), x: 0, y: 0, z: 0))
        // Выкладка: стальной поддон и товар.
        let trayD = d - 0.1
        add(root, block(innerW - 0.02, 0.02, trayD), steel, 0, deck + 0.01, spec.back + 0.03 + trayD / 2)
        add(root, block(w, 0.03, 0.02), steel, 0, deck - 0.015, spec.front - 0.01)
        var goods = [Blocks(), Blocks(), Blocks()]
        var chance = Chance(spec, 31)
        let slope = dz / dy
        for row in 0..<2 {
            var x = -innerW / 2 + 0.04
            let z = spec.back + 0.08 + CGFloat(row) * min(0.25, trayD * 0.4)
            while x < innerW / 2 - 0.1 {
                let gw = chance.range(0.09, 0.18), gd = chance.range(0.08, 0.16)
                // Высота — не выше стекла над передним краем товара.
                let limit = (z + gd - bottomZ) / slope - 0.02
                let gh = min(max(0.03, limit), chance.range(0.04, 0.12))
                goods[chance.index(3)].box(x + gw / 2, deck + 0.02 + gh / 2, z + gd / 2, gw, gh, gd)
                x += gw + chance.range(0.02, 0.05)
            }
        }
        let tones = [UIColor(red: 0.86, green: 0.5, blue: 0.42, alpha: 1), UIColor(red: 0.95, green: 0.88, blue: 0.7, alpha: 1),
                     UIColor(red: 0.55, green: 0.66, blue: 0.4, alpha: 1)]
        for (i, group) in goods.enumerated() { group.attach(root, FurnitureLook.plastic(tones[i], roughness: 0.6)) }
        return root
    }

    /// Посудомоечная машина: корпус и дверь цвета предмета на цоколе в тени, панель управления сверху, ручка‑скоба,
    /// крышка во всю глубину.
    private static func dishwasher(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let w = spec.width
        let h = max(0.45, min(spec.applianceHeight, 1.0))
        let shell = enamel(spec)
        let doorT: CGFloat = 0.03
        let face = spec.front - 0.03
        let bodyD = max(0.2, face - doorT - spec.back)
        let foot: CGFloat = 0.08
        let topT: CGFloat = 0.02
        plinth(root, width: w, back: spec.back, face: face, height: foot, recess: 0.03)
        let bodyH = h - foot - topT
        add(root, board(w - 0.004, bodyH, bodyD, radius: 0.003), shell, 0, foot + bodyH / 2, spec.back + bodyD / 2)
        slab(root, shell, width: w, depth: spec.depth, thickness: topT, top: h, corner: 0.004)
        let panelH = min(0.1, bodyH * 0.15)
        let panelY = h - topT - panelH / 2
        add(root, board(w - 0.004, panelH - gap, doorT, radius: 0.002), FurnitureLook.plastic(UIColor(white: 0.14, alpha: 1), roughness: 0.35), 0,
            panelY, face - doorT / 2)
        add(root, block(min(0.14, w * 0.25), panelH * 0.4, 0.002), FurnitureLook.screen(), w * 0.18, panelY, face + 0.0005)
        let doorH = bodyH - panelH - gap
        add(root, board(w - 0.004, doorH, doorT, radius: 0.003), shell, 0, foot + doorH / 2, face - doorT / 2)
        applianceGrip(root, FurnitureLook.metal(.brushed), x: 0, y: foot + doorH - 0.05, face: face, length: min(0.4, w * 0.6), vertical: false,
                      reach: 0.022, radius: 0.007)
        return root
    }

    /// Отдельностоящая плита: корпус цвета предмета, варочная поверхность сверху (стеклокерамика или газ с решётками),
    /// панель с ручками, духовка со стеклянной дверью и ящик внизу.
    private static func cooker(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let w = spec.width
        let h = max(0.6, min(spec.applianceHeight, 1.0))
        let shell = enamel(spec)
        let steel = FurnitureLook.metal(.brushed)
        let doorT: CGFloat = 0.022
        let face = spec.front - 0.034
        let bodyD = max(0.2, face - doorT - spec.back)
        let foot: CGFloat = 0.04
        let top = h - 0.005
        add(root, block(w - 0.06, foot, bodyD - 0.04), FurnitureLook.gap(), 0, foot / 2, spec.back + (bodyD - 0.04) / 2)
        add(root, board(w, top - foot, bodyD, radius: 0.004), shell, 0, foot + (top - foot) / 2, spec.back + bodyD / 2)
        // Панель управления с ручками.
        let panelH: CGFloat = 0.1
        add(root, board(w, panelH, doorT, radius: 0.003), shell, 0, top - panelH / 2, face - doorT / 2)
        let knobs = w >= 0.55 ? 5 : 4
        let step = min(0.1, (w - 0.16) / CGFloat(knobs))
        for i in 0..<knobs {
            let knob = add(root, FurnitureMesh.cylinder(radius: 0.018, height: 0.022, edge: 0.004, segments: 12), steel,
                           (CGFloat(i) - CGFloat(knobs - 1) / 2) * step, top - panelH / 2, face)
            knob.eulerAngles.x = Float.pi / 2
        }
        // Духовка, ящик.
        let drawerH: CGFloat = h >= 0.8 ? 0.13 : 0
        let doorBottom = foot + drawerH + (drawerH > 0 ? gap : 0)
        let doorTop = top - panelH - gap
        let doorH = doorTop - doorBottom
        add(root, board(w, doorH, doorT, radius: 0.003), shell, 0, doorBottom + doorH / 2, face - doorT / 2)
        add(root, block(w - 0.12, max(0.05, doorH - 0.16), 0.003), FurnitureLook.screen(), 0, doorBottom + doorH / 2 - 0.02, face + 0.001)
        applianceGrip(root, steel, x: 0, y: doorTop - 0.04, face: face, length: w - 0.1, vertical: false, reach: 0.025, radius: 0.008)
        if drawerH > 0 {
            add(root, board(w, drawerH, doorT, radius: 0.003), shell, 0, foot + drawerH / 2, face - doorT / 2)
            add(root, block(w * 0.5, 0.012, 0.004), FurnitureLook.gap(), 0, foot + drawerH - 0.025, face + 0.001)
        }
        hob(root, x: 0, z: (spec.back + face) / 2, width: w - 0.004, depth: face - spec.back - 0.004, gas: spec.has("газ"), surface: top)
        return root
    }

    /// Духовой шкаф в колонне: пенал цвета предмета на цоколе, ящики внизу, духовка на уровне глаз, над ней —
    /// микроволновая печь (если хватает высоты) и откидной фасад.
    private static func ovenColumn(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let look = materials(spec, handle: kitchenHandle(spec))
        let w = spec.width
        let h = max(1.2, min(spec.applianceHeight, spec.ceiling - 0.03))
        let face = spec.front - max(0.022, reach(look.handle))
        plinth(root, width: w, back: spec.back, face: face, height: kitchenPlinth)
        kitchenCarcass(root, look, x: 0, from: kitchenPlinth, to: h, width: w, back: spec.back, depth: face - frontT - spec.back)
        let fw = w - gap
        let y0 = kitchenPlinth + gap / 2
        let ovenBottom = max(0.62, min(0.82, h - 1.1))
        let ovenTop = ovenBottom + 0.595
        let lower = ovenBottom - gap - y0
        let rows = lower > 0.45 ? 2 : 1
        let rowH = lower / CGFloat(rows)
        for r in 0..<rows {
            front(root, look, x: 0, y: ovenBottom - gap - rowH * (CGFloat(r) + 0.5), face: face, width: fw, height: rowH - gap,
                  at: CGPoint(x: 0, y: rowH / 2 - min(0.04, rowH * 0.3)), length: 0.32, material: look.main)
        }
        oven(root, x: 0, from: ovenBottom, to: ovenTop, width: fw - 0.004, face: face - 0.006)
        var y = ovenTop + gap
        if h - y >= 0.5 {
            microwavePanel(root, x: 0, from: y, to: y + 0.38, width: fw - 0.004, face: face - 0.006)
            y += 0.38 + gap
        }
        let rest = h - y
        if rest > 0.06 {
            front(root, look, x: 0, y: y + rest / 2, face: face, width: fw, height: rest - gap, at: CGPoint(x: 0, y: -rest / 2 + 0.04),
                  length: 0.32, material: look.main)
        }
        return root
    }

    /// Духовой шкаф под столешницей: модуль цвета предмета с духовкой и ящиком, столешница (верх — 0,9 м);
    /// ниже 0,75 м — сам шкаф без модуля.
    private static func builtInOven(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let w = spec.width
        let h = spec.applianceHeight
        if h < 0.75 {
            // Низкий (скан духовки): сам шкаф — корпус цвета предмета, лицо — панель и дверь во всю высоту.
            let face = spec.front - 0.028
            let bodyD = max(0.1, face - 0.022 - spec.back)
            add(root, board(w, h, bodyD, radius: 0.003), enamel(spec), 0, h / 2, spec.back + bodyD / 2)
            oven(root, x: 0, from: 0.004, to: h - 0.004, width: w - 0.008, face: face)
            return root
        }
        let look = materials(spec, handle: kitchenHandle(spec))
        let d = min(spec.depth, 0.9)
        let face = spec.back + d - max(0.022, reach(look.handle))
        plinth(root, width: w, back: spec.back, face: face, height: kitchenPlinth)
        lowerRun(root, look, spec, bays: [Bay(kind: .hob, x0: -w / 2, x1: w / 2)], back: spec.back, face: face)
        worktop(root, worktopMaterial(spec, look), width: w, back: spec.back, depth: d, hole: nil)
        return root
    }

    /// Микроволновая печь: высокий предмет — печь на тумбе со столешницей (верх 0,9 м), низкий — сама печь цвета предмета.
    private static func microwave(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let w = spec.width, d = spec.depth
        var base: CGFloat = 0
        var body = enamel(spec)
        if spec.applianceHeight >= 0.6 {
            let look = materials(spec, handle: kitchenHandle(spec))
            let depth = min(d, 0.9)
            let face = spec.back + depth - max(0.022, reach(look.handle))
            plinth(root, width: w, back: spec.back, face: face, height: kitchenPlinth)
            lowerRun(root, look, spec, bays: [Bay(kind: w > 0.65 ? .doors : .drawers, x0: -w / 2, x1: w / 2)], back: spec.back, face: face)
            worktop(root, worktopMaterial(spec, look), width: w, back: spec.back, depth: depth, hole: nil)
            base = counterTop
            body = FurnitureLook.metal(.brushed)
        }
        let mw = max(0.3, min(w - 0.04, 0.5)), mh = min(0.3, mw * 0.58), md = max(0.2, min(d - 0.08, 0.38))
        let z = spec.back + 0.03 + md / 2
        add(root, board(mw, mh, md, radius: 0.006), body, 0, base + 0.008 + mh / 2, z)
        for sx in [CGFloat(-1), 1] {
            add(root, block(0.03, 0.008, md - 0.06), FurnitureLook.rubber(), sx * (mw / 2 - 0.04), base + 0.004, z)
        }
        let faceZ = z + md / 2
        add(root, block(mw * 0.66, mh - 0.06, 0.003), FurnitureLook.screen(), -mw * 0.1, base + 0.008 + mh / 2, faceZ + 0.001)
        add(root, block(mw * 0.14, 0.025, 0.003), FurnitureLook.screen(), mw * 0.35, base + mh - 0.04, faceZ + 0.001)
        return root
    }

    /// Кондиционер: внутренний блок сплит‑системы под потолком, корпус цвета предмета, щель жалюзи снизу.
    private static func airConditioner(_ spec: FurnitureSpec) -> SCNNode {
        let root = SCNNode()
        let w = spec.width
        let d = max(0.1, min(spec.depth - 0.004, 0.26))
        let h: CGFloat = 0.29
        let top = max(h + 0.5, spec.ceiling - 0.1)
        let z = spec.back + d / 2
        add(root, FurnitureMesh.roundedBox(w, h, d, radius: 0.025, segments: 3), FurnitureLook.lacquer(spec.color), 0, top - h / 2, z)
        add(root, block(w - 0.1, 0.03, 0.012), FurnitureLook.gap(), 0, top - h + 0.045, spec.back + d - 0.004)
        add(root, block(min(0.06, w * 0.06), 0.012, 0.003), FurnitureLook.screen(), w / 2 - 0.12, top - 0.1, spec.back + d + 0.001)
        return root
    }
}
