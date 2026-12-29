import Foundation

// MARK: - Ценники на комнате: строки сметы разложены по тому, на чём они висят
// Пол, стены, потолок, окна, двери, свет, вода. Чистый Foundation (Tests/RepairQuote); рисует Views/RoomPriceTags.swift.

enum RoomPriceSpot: String, CaseIterable, Identifiable {
    case ceiling, light, walls, window, door, water, floor, other
    var id: String { rawValue }

    /// Русский ключ.
    var title: String {
        switch self {
        case .ceiling: return "Потолок"
        case .light: return "Электрика"
        case .walls: return "Стены"
        case .window: return "Окна"
        case .door: return "Двери"
        case .water: return "Сантехника"
        case .floor: return "Пол"
        case .other: return "Остальное"
        }
    }

    /// На чём висит строка: сначала по виду работ, черновые и демонтаж — по коду.
    static func of(_ line: StudioEstimate.Line) -> RoomPriceSpot {
        switch line.group {
        case "Полы", "Плинтус": return .floor
        case "Стены": return .walls
        case "Потолок": return .ceiling
        case "Окна": return .window
        case "Двери": return .door
        case "Электрика": return .light
        case "Сантехника": return .water
        case "Демонтаж", "Черновые работы": break
        default: return .other
        }
        let code = line.code ?? ""
        func has(_ parts: String...) -> Bool { parts.contains { code.contains($0) } }
        if has("ceiling") { return .ceiling }
        if has("door") { return .door }
        if has("window") { return .window }
        if has("fixture") { return .water }
        if has("screed", "selfLeveling", "laminate", "waterproofing") { return .floor }
        return .walls
    }
}

/// Ценник: сумма и из чего она.
struct RoomPriceTag: Identifiable, Equatable {
    let spot: RoomPriceSpot
    let lines: [StudioEstimate.Line]
    var id: String { spot.id }
    var works: Double { lines.reduce(0) { $0 + $1.labor } }
    var materials: Double { lines.reduce(0) { $0 + $1.material } }
    var total: Double { works + materials }

    /// Ценники одной комнаты сверху вниз; мебель и общее на квартиру сюда не входят — их цена не на стенах.
    static func list(_ estimate: StudioEstimate, room: UUID) -> [RoomPriceTag] {
        var lines: [RoomPriceSpot: [StudioEstimate.Line]] = [:]
        for line in estimate.lines where line.roomID == room && line.group != "Мебель" && line.labor + line.material > 0 { lines[.of(line), default: []].append(line) }
        return RoomPriceSpot.allCases.compactMap { spot in lines[spot].map { RoomPriceTag(spot: spot, lines: $0) } }.filter { $0.total >= 100 }
    }
}

/// Куда поставить ценники, чтобы один не закрывал другой: где просили, а тесно — выше или ниже. Числа — в точках экрана.
enum TagLayout {
    struct Box: Equatable {
        /// Середина ценника.
        var x: Double, y: Double
        let width: Double, height: Double
        func touches(_ other: Box, gap: Double) -> Bool {
            abs(x - other.x) * 2 < width + other.width + gap * 2 && abs(y - other.y) * 2 < height + other.height + gap * 2
        }
    }

    static func spread(_ boxes: [Box], width: Double, height: Double, gap: Double = 5) -> [Box] {
        func inside(_ box: Box) -> Box {
            var box = box
            box.x = min(max(box.x, box.width / 2 + 2), max(box.width / 2 + 2, width - box.width / 2 - 2))
            box.y = min(max(box.y, box.height / 2 + 2), max(box.height / 2 + 2, height - box.height / 2 - 2))
            return box
        }
        var placed: [Box] = []
        for wanted in boxes {
            let start = inside(wanted)
            // Ближайшее свободное место по вертикали; нет ни одного — остаётся где просили.
            let steps = stride(from: 0.0, through: height, by: 4).flatMap { $0 == 0 ? [0] : [$0, -$0] }
            let free = steps.lazy.map { step -> Box in
                var box = start
                box.y += step
                return box
            }.first { box in inside(box) == box && !placed.contains { $0.touches(box, gap: gap) } }
            placed.append(free ?? start)
        }
        return placed
    }
}
