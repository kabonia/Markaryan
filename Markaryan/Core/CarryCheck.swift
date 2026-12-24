import Foundation

// MARK: - «Пронесём?»: пройдёт ли вещь в двери и повернёт ли в коридоре
// Вещь — ящик: длина, ширина, высота в метрах. Двери — с плана. Наклон в самом проёме не считаем: ответ «пройдёт» — с запасом.

struct CarryItem: Identifiable, Equatable {
    let id: String
    /// Русский ключ.
    let title: String
    let symbol: String
    /// Как стоит: длина, глубина, высота.
    var length: Double, depth: Double, height: Double
    /// Можно класть на бок и ставить на торец.
    var tilts = true
    /// Ножки снимаются: столько уйдёт от высоты.
    var legs = 0.0

    static let all: [CarryItem] = [
        CarryItem(id: "sofa", title: "Диван", symbol: "sofa", length: 2.3, depth: 0.95, height: 0.85, legs: 0.1),
        CarryItem(id: "fridge", title: "Холодильник", symbol: "refrigerator", length: 0.6, depth: 0.65, height: 2.0, tilts: false),
        CarryItem(id: "wardrobe", title: "Шкаф", symbol: "cabinet", length: 1.2, depth: 0.6, height: 2.2),
        CarryItem(id: "washer", title: "Стиральная", symbol: "washer", length: 0.6, depth: 0.6, height: 0.85),
        CarryItem(id: "mattress", title: "Матрас", symbol: "bed.double", length: 2.0, depth: 1.6, height: 0.25),
        CarryItem(id: "table", title: "Стол", symbol: "table.furniture", length: 1.6, depth: 0.9, height: 0.75, legs: 0.7),
    ]
}

struct CarryDoor: Identifiable, Equatable {
    let id: String
    /// Комната, чья это дверь.
    let room: String
    let width: Double, height: Double
}

struct CarryCheck: Equatable {
    enum Way: Equatable {
        /// Как стоит, не наклоняя.
        case upright
        /// На боку или на торце.
        case side
        /// Только без ножек.
        case noLegs
        /// Не хватает стольких метров.
        case no(Double)

        var passes: Bool { if case .no = self { return false } else { return true } }
    }

    struct Line: Identifiable, Equatable {
        let door: CarryDoor
        let way: Way
        /// Сколько останется по ширине, м; для «не пройдёт» — ноль.
        let spare: Double
        var id: String { door.id }
    }

    /// Запас на руки и наличник, м.
    static let gap = 0.03

    /// Узкие двери — первыми.
    let lines: [Line]
    /// Коридор такой ширины нужен, чтобы повернуть на 90°, м.
    let turn: Double

    var passes: Bool { lines.allSatisfy(\.way.passes) }
    /// Где не пройдёт — или самое тесное место.
    var worst: Line? { lines.first { !$0.way.passes } ?? lines.min { $0.spare < $1.spare } }

    init(_ item: CarryItem, doors: [CarryDoor]) {
        lines = doors.sorted { ($0.width, $0.id) < ($1.width, $1.id) }.map { door in
            let (way, spare) = Self.way(item, door)
            return Line(door: door, way: way, spare: spare)
        }
        // Несут стоя, если высокая вещь выше своей длины, иначе — вдоль: поворачивают длину и ширину в плане.
        let sides = [item.length, item.depth, item.height].sorted()
        let long = item.tilts ? sides[2] : max(item.length, item.depth), wide = item.tilts ? sides[0] : min(item.length, item.depth)
        // Уголок равных коридоров: L = 2√2·A − 2w.
        turn = max((long + 2 * wide) / (2 * 2.0.squareRoot()), wide) + Self.gap
    }

    private static func way(_ item: CarryItem, _ door: CarryDoor) -> (Way, Double) {
        let room = door.width - gap, top = door.height - gap
        let front = min(item.length, item.depth)
        if front <= room, item.height <= top { return (.upright, door.width - front) }
        if item.tilts, let spare = best([item.length, item.depth, item.height], door) { return (.side, spare) }
        if item.legs > 0, let spare = best([item.length, item.depth, max(item.height - item.legs, 0.05)], door) { return (.noLegs, spare) }
        // Не хватает: сколько добавить двери в самом удачном положении.
        let sides = item.tilts ? [item.length, item.depth, max(item.height - item.legs, 0.05)].sorted() : [front, item.height]
        let short = item.tilts ? max(sides[0] - room, sides[1] - top) : max(front - room, item.height - top)
        return (.no(max(short, 0.01)), 0)
    }

    /// Вещь несут вдоль самой длинной стороны: в проём смотрят две другие.
    private static func best(_ sides: [Double], _ door: CarryDoor) -> Double? {
        let sorted = sides.sorted(), room = door.width - gap, top = door.height - gap
        return sorted[0] <= room && sorted[1] <= top ? door.width - sorted[0] : nil
    }
}
