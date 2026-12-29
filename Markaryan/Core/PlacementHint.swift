import Foundation

// MARK: - Пока предмет ведут пальцем: встанет ли он тут удобно
// Те же правила, что у проверки готовой расстановки (`LayoutCheck`), но об одном предмете, сразу и с сантиметрами.

struct PlacementHint: Equatable {
    /// Русский ключ каталога; `%lld` в нём — сантиметры.
    let key: String
    var centimetres: Int? = nil
    /// Всё хорошо (зелёная подсказка), иначе — мешает.
    let good: Bool

    /// Уже этого люди протискиваются боком.
    static let narrow = LayoutRules.passage
    /// Щель меньше этой — не проход: предмет стоит почти вплотную, и мимо него не ходят.
    static let slit = 0.25
    /// Дальше — просторно, говорить не о чем.
    static let roomy = 1.4

    /// Что сказать о предмете `index`; nil — ничего: стоит свободно посреди комнаты.
    static func of(_ index: Int, space: LayoutSpace, furniture: [DesignFurniture]) -> PlacementHint? {
        guard furniture.indices.contains(index) else { return nil }
        let item = furniture[index]
        if space.blocksDoor(item) { return PlacementHint(key: "Дверь не откроется", good: false) }
        guard item.blocksFloor else { return nil }
        let body = item.footprint.grown(by: -0.03)
        let others = furniture.indices.filter { $0 != index && furniture[$0].blocksFloor }
        if !space.isInsideWalls(item.footprint) || space.columnUnder(body) != nil { return PlacementHint(key: "Сюда не встанет", good: false) }
        if others.contains(where: { furniture[$0].footprint.grown(by: -0.03).overlaps(body) }) { return PlacementHint(key: "Заходит на соседний предмет", good: false) }
        if let hint = front(of: item, space: space, furniture: others.map { furniture[$0] }) { return hint }
        // Свой предмет мог закрыть место перед соседом: дверцы шкафа упрутся в него.
        for other in others {
            guard let zone = space.frontZone(of: furniture[other]), !LayoutRules.isMovable(item), zone.grown(by: -0.01).overlaps(item.footprint) else { continue }
            let free = furniture[other].footprint.gap(to: item.footprint)
            return PlacementHint(key: opens(furniture[other]) ? "Дверцы соседа не откроются: %lld см" : "Перед соседом тесно: %lld см", centimetres: cm(free), good: false)
        }
        if space.blocksWindow(item) { return PlacementHint(key: "Закроет окно", good: false) }
        guard let gap = passage(item, space: space, furniture: others.map { furniture[$0] }) else { return nil }
        if gap < narrow { return PlacementHint(key: "Проход %lld см — узко", centimetres: cm(gap), good: false) }
        return gap <= roomy ? PlacementHint(key: "Проход %lld см — удобно", centimetres: cm(gap), good: true) : nil
    }

    static func of(_ index: Int, plan: FloorPlan, furniture: [DesignFurniture]) -> PlacementHint? {
        of(index, space: LayoutSpace(plan: plan), furniture: furniture)
    }

    /// Самый узкий проход вдоль предмета — до стены и до соседей; щели, где не ходят, не считаются. nil — рядом никого.
    static func passage(_ item: DesignFurniture, space: LayoutSpace, furniture: [DesignFurniture]) -> Double? {
        var gaps: [Double] = furniture.filter { !LayoutRules.isMovable($0) }.map { $0.footprint.gap(to: item.footprint) }
        // До стены — по каждой стороне предмета, прямо от её середины: косой угол до дальней стены проходом не считается.
        let box = item.footprint
        let sides: [(PlanPoint, Double)] = [(box.axisX, box.width / 2), (box.axisX * -1, box.width / 2), (box.axisY, box.depth / 2), (box.axisY * -1, box.depth / 2)]
        for (way, half) in sides {
            if let far = space.free(from: box.center + way * half, toward: way) { gaps.append(far) }
        }
        return gaps.filter { $0 >= slit }.min()
    }

    /// Дверцы и ящики: у шкафа, кухни и техники — «не откроются», у остального — просто тесно.
    private static func opens(_ item: DesignFurniture) -> Bool { ["storage", "kitchen", "appliance", "washer"].contains(item.model) }

    private static func front(of item: DesignFurniture, space: LayoutSpace, furniture: [DesignFurniture]) -> PlacementHint? {
        guard let zone = space.frontZone(of: item) else { return nil }
        let core = zone.grown(by: -0.01), box = item.footprint
        var free = space.free(from: box.center + box.axisY * (box.depth / 2), toward: box.axisY) ?? 9
        for other in furniture where !LayoutRules.isMovable(other) && other.footprint.overlaps(core) { free = min(free, other.footprint.gap(to: box)) }
        guard free < LayoutRules.frontClearance(item) - 0.01 else { return nil }
        return PlacementHint(key: opens(item) ? "Дверцы не откроются: спереди %lld см" : "Спереди тесно: %lld см", centimetres: cm(free), good: false)
    }

    private static func cm(_ metres: Double) -> Int { Int((max(0, metres) * 100).rounded()) }
}

extension LayoutSpace {
    /// Сколько свободно от точки до ближайшей стены в эту сторону, м; nil — стены там нет.
    func free(from point: PlanPoint, toward way: PlanPoint) -> Double? {
        var best: Double?
        for i in outline.indices {
            let a = outline[i], b = outline[(i + 1) % outline.count]
            let along = b - a, across = a - point
            let turn = way.x * along.y - way.y * along.x
            guard abs(turn) > 1e-9 else { continue }
            let far = (across.x * along.y - across.y * along.x) / turn
            let at = (across.x * way.y - across.y * way.x) / turn
            guard far >= -0.02, at >= -1e-6, at <= 1 + 1e-6 else { continue }
            best = min(best ?? .infinity, max(0, far))
        }
        return best
    }
}

extension PlanRect {
    /// Наименьшее расстояние между двумя прямоугольниками; 0 — касаются или один заходит на другой.
    func gap(to other: PlanRect) -> Double {
        if overlaps(other) { return 0 }
        let mine = corners.map { other.distance(to: $0) }.min() ?? 0
        let theirs = other.corners.map { distance(to: $0) }.min() ?? 0
        return min(mine, theirs)
    }
}
