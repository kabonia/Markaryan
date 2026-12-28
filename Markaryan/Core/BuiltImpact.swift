import Foundation

// MARK: - «Что это меняет»: построили не по плану — что не встанет и какой размер заказывать
// Отклонения считает AsBuiltCheck, здесь — чем они грозят: двери, окну, шкафу и кухне вдоль стены, высокому шкафу под потолком.
// Говорим только о том, что есть в плане и в выбранном дизайне комнаты. Только Foundation — Tests/AsBuilt.

struct BuiltImpact: Identifiable, Equatable, Sendable {
    enum Verdict: Int, Equatable, Sendable { case wontFit, order, fits }
    enum Thing: Equatable, Sendable {
        /// Номер двери или окна, как в списке отклонений.
        case door(Int), window(Int)
        /// Предмет из дизайна — его имя.
        case item(String)
    }

    let id: String
    let thing: Thing
    let verdict: Verdict
    /// Что сказать под названием (русский текст, уже собран через `ScreenText`).
    let text: String
    /// «3,96 м», «70 см» — крупно справа; nil — писать нечего.
    let size: String?

    // MARK: Правила

    /// Полотна дверей, м.
    static let leaves = [0.6, 0.7, 0.8, 0.9]
    /// Проём шире полотна: коробка по 3–3,5 см с двух сторон и щель под пену.
    static let doorNeeds = 0.09
    /// Шире этого щель пеной и наличником уже не закрыть.
    static let doorMost = 0.14
    /// Между мебелью «от стены до стены» и стенами оставляют на неровность, м.
    static let fitGap = 0.01

    /// Полотно для проёма такой ширины; nil — уже самой узкой двери.
    static func leaf(for opening: Double) -> Double? { leaves.last { $0 + doorNeeds <= opening + 1e-6 } }

    /// `furniture` — предметы выбранного дизайна; план и дизайн — в одних координатах.
    static func list(design: FloorPlan, report: AsBuiltReport, furniture: [DesignFurniture] = []) -> [BuiltImpact] {
        let found = openings(report) + along(design, report, furniture) + tall(design, report, furniture)
        // Один предмет не встаёт и по стене, и по высоте — показываем худшее.
        var best: [String: BuiltImpact] = [:], order: [String] = []
        for item in found {
            if best[item.id] == nil { order.append(item.id) }
            if let old = best[item.id], old.verdict.rawValue <= item.verdict.rawValue { continue }
            best[item.id] = item
        }
        return order.compactMap { best[$0] }.enumerated().sorted { a, b in
            a.element.verdict.rawValue != b.element.verdict.rawValue ? a.element.verdict.rawValue < b.element.verdict.rawValue : a.offset < b.offset
        }.map(\.element)
    }

    // MARK: Двери и окна

    private static func openings(_ report: AsBuiltReport) -> [BuiltImpact] {
        report.findings.compactMap { f -> BuiltImpact? in
            guard f.kind == .opening, let planned = f.design, let built = f.actual, planned > 0.3, built > 0.3 else { return nil }
            guard f.isDoor else {
                // Окно делают по замеру проёма: сошлось с точностью до сантиметра — заказ прежний.
                guard abs(f.widthDelta ?? 0) >= 10 || abs(f.heightDelta ?? 0) >= 10 else { return nil }
                return BuiltImpact(id: f.id, thing: .window(f.number), verdict: .order, text: ScreenText.tr("Проём другой: окно заказывайте по нему, а не по плану."),
                                   size: ScreenText.length(built))
            }
            guard let wanted = leaf(for: planned) else { return nil }
            let real = leaf(for: built)
            if real == nil || real! < wanted - 1e-6 {
                let need = ScreenText.fill("Проём %@, а двери %@ нужно не уже %@.", ScreenText.length(built), centimetres(wanted), ScreenText.length(wanted + doorNeeds))
                let way = real.map { ScreenText.fill("Расширить проём или взять дверь %@.", centimetres($0)) } ?? ScreenText.tr("Проём придётся расширить.")
                return BuiltImpact(id: f.id, thing: .door(f.number), verdict: .wontFit, text: need + " " + way, size: real.map(centimetres))
            }
            if built - wanted > doorMost, planned - wanted <= doorMost + 1e-6 {
                if let real, real > wanted + 1e-6 {
                    return BuiltImpact(id: f.id, thing: .door(f.number), verdict: .order, text: ScreenText.fill("Проём шире плана: подойдёт дверь %@.", centimetres(real)), size: centimetres(real))
                }
                return BuiltImpact(id: f.id, thing: .door(f.number), verdict: .order,
                                   text: ScreenText.fill("Вокруг двери %@ останется щель: её надо заложить до установки.", centimetres(wanted)), size: centimetres(wanted))
            }
            guard f.status != .ok else { return nil }
            return BuiltImpact(id: f.id, thing: .door(f.number), verdict: .fits, text: ScreenText.fill("Дверь %@ встанет.", centimetres(wanted)), size: nil)
        }
    }

    // MARK: Вдоль стены

    private static func along(_ design: FloorPlan, _ report: AsBuiltReport, _ furniture: [DesignFurniture]) -> [BuiltImpact] {
        var out: [BuiltImpact] = []
        for side in PlanWalls.numbered(design) where !side.isPartition {
            guard let f = report.finding("wall-\(side.number)"), f.kind == .wall, let change = f.lengthDelta.map({ $0 / 1000 }), abs(change) >= 0.01, abs(change) < 0.5 else { continue }
            let row = furniture.enumerated().compactMap { index, item -> (index: Int, item: DesignFurniture, from: Double, to: Double)? in
                span(item, on: side).map { (index, item, $0.from, $0.to) }
            }.sorted { $0.from < $1.from }
            guard let widest = row.max(by: { $0.to - $0.from < $1.to - $1.from }) else { continue }
            // Сколько свободного вдоль этой стены по плану и сколько стало.
            let taken = row.reduce(0) { $0 + $1.to - $1.from }, free = side.length - taken, left = free + change
            let width = widest.to - widest.from, id = "item-\(widest.index)"
            if left < fitGap - 1e-6, change < 0 {
                let order = ((width + left - fitGap) * 100).rounded(.down) / 100
                guard order > 0.3 else { continue }
                out.append(BuiltImpact(id: id, thing: .item(widest.item.name), verdict: .wontFit,
                                       text: ScreenText.fill("Стена короче плана на %@. По плану здесь %@, встанет %@.", centimetres(-change), ScreenText.length(width), ScreenText.length(order)),
                                       size: ScreenText.length(order)))
            } else if free < 0.12, change > 0 {
                out.append(BuiltImpact(id: id, thing: .item(widest.item.name), verdict: .order,
                                       text: ScreenText.fill("Стена длиннее плана на %@: закажите шире или закройте щель планкой.", centimetres(change)),
                                       size: ScreenText.length(((width + change) * 100).rounded(.down) / 100)))
            } else {
                out.append(BuiltImpact(id: id, thing: .item(widest.item.name), verdict: .fits, text: ScreenText.fill("Войдёт, останется %@.", centimetres(left)), size: nil))
            }
        }
        return out
    }

    /// Предмет стоит спиной к этой стене: откуда и докуда вдоль неё.
    private static func span(_ item: DesignFurniture, on side: WallSide) -> (from: Double, to: Double)? {
        guard !item.isFlat, item.width > 0.2, item.depth > 0.05, item.elevation ?? 0 < 1.9 else { return nil }
        let place = side.project(PlanPoint(x: item.x, y: item.y)), turn = (item.rotation - side.itemRotation) * .pi / 180
        guard abs(sin(turn)) < 0.1, cos(turn) > 0, place.offset > 0, place.offset - item.depth / 2 < 0.12 else { return nil }
        let from = place.along - item.width / 2, to = place.along + item.width / 2
        guard to > 0.05, from < side.length - 0.05 else { return nil }
        return (max(0, from), min(side.length, to))
    }

    // MARK: Под потолок

    private static func tall(_ design: FloorPlan, _ report: AsBuiltReport, _ furniture: [DesignFurniture]) -> [BuiltImpact] {
        guard let f = report.finding("ceiling"), let planned = f.design, let built = f.actual, built < planned - 0.005 else { return [] }
        return furniture.enumerated().compactMap { index, item -> BuiltImpact? in
            let top = (item.elevation ?? 0) + item.estimatedHeight
            // Не встаёт только то, что по плану вставало; люстра под потолком едет вместе с ним.
            guard item.estimatedHeight > 1.2, top <= planned + 0.01, top > built - 0.005 else { return nil }
            let order = ((built - (item.elevation ?? 0) - 0.02) * 100).rounded(.down) / 100
            return BuiltImpact(id: "item-\(index)", thing: .item(item.name), verdict: .wontFit,
                               text: ScreenText.fill("Потолок ниже плана: %@. Предмет такой высоты не поднять.", ScreenText.length(built)), size: ScreenText.length(order))
        }
    }

    /// «80 см», «4 см»: мелкое на стройке называют сантиметрами.
    private static func centimetres(_ metres: Double) -> String { ScreenText.fill("%@ см", ScreenText.number(metres * 100, digits: metres < 0.1 ? 1 : 0)) }
}

// MARK: - Кривая стена: сколько штукатурки

/// Измеренный кусок стены → смесь, чтобы вывести его в плоскость по самому высокому бугру.
struct WallPlaster: Equatable, Sendable {
    /// Измеренный кусок, м².
    let area: Double
    /// Средний слой, мм.
    let layer: Double

    /// Тоньше смесь не держится, мм.
    static let least = 3.0
    /// Гипсовая штукатурка: кг на м² при слое 1 мм, мешок — 30 кг (так на мешках Knauf Ротбанд и Волма).
    static let rate = 0.85, bag = 30.0

    /// `offs` — отклонения точек от средней плоскости, мм (плюс — бугор).
    init?(area: Double, offs: [Double]) {
        guard area > 0.05, offs.count > 20 else { return nil }
        let sorted = offs.sorted()
        // Одна шальная точка камеры не должна утолстить всю стену.
        let top = sorted[Int(Double(sorted.count - 1) * 0.98)]
        let gaps = offs.map { max(0, top - $0) }
        self.area = area
        layer = max(Self.least, gaps.reduce(0, +) / Double(gaps.count) + Self.least)
    }

    init(area: Double, layer: Double) {
        self.area = area
        self.layer = layer
    }

    var kilograms: Double { area * layer * Self.rate }
    var bags: Int { max(1, Int((kilograms / Self.bag).rounded(.up))) }
}

/// Где на снимке самый заметный бугор и яма: середины пятен, доли снимка.
enum BumpFinder {
    struct Bump: Equatable, Sendable {
        /// 0…1 от левого верхнего угла карты.
        var x: Double
        var y: Double
        /// мм; плюс — бугор, минус — яма.
        var mm: Double
    }

    /// `values` — отклонения построчно (нечисло — точки нет). Сглаживаем, чтобы подписать пятно, а не соринку.
    static func find(_ values: [Float], width: Int, height: Int, over limit: Double) -> [Bump] {
        guard width > 8, height > 8, values.count == width * height else { return [] }
        let cell = max(4, width / 24), columns = width / cell, rows = height / cell
        var best: Bump?, worst: Bump?
        for j in 0..<rows { for i in 0..<columns {
            var sum = 0.0, count = 0.0
            for y in (j * cell)..<((j + 1) * cell) { for x in (i * cell)..<((i + 1) * cell) {
                let value = values[y * width + x]
                if value.isFinite { sum += Double(value); count += 1 }
            } }
            guard count > Double(cell * cell) * 0.4 else { continue }
            let mean = sum / count, place = Bump(x: (Double(i) + 0.5) / Double(columns), y: (Double(j) + 0.5) / Double(rows), mm: mean)
            if mean > best?.mm ?? 0 { best = place }
            if mean < worst?.mm ?? 0 { worst = place }
        } }
        return [best, worst].compactMap { $0 }.filter { abs($0.mm) > limit }.sorted { abs($0.mm) > abs($1.mm) }
    }
}
