import Foundation

// MARK: - Вещи на картинке: что где стоит, чтобы нажать и найти похожее
// Нейросеть на iPhone размечает картинку по классам COCO; здесь пятна одного класса становятся вещами из каталога.
// Чистый Foundation (Tests/Dizain).

struct PhotoThing: Identifiable, Equatable {
    var id: Int
    /// Название из каталога мебели — русский ключ: «Диван», «Люстра».
    let name: String
    /// Рамка на картинке, доли 0…1.
    let x: Double, y: Double, width: Double, height: Double
    /// Точка на самой вещи (середина рамки у дивана буквой «Г» — уже ковёр).
    let spotX: Double, spotY: Double

    /// Класс COCO → чем это бывает в комнате. `top` — вещь в верхней половине кадра.
    static func name(label: Int32, top: Bool, wide: Double) -> String? {
        switch label {
        case 62: return wide > 0.2 ? "Кресло" : "Стул"
        case 63: return "Диван"
        case 64: return "Растение"
        case 65: return "Кровать 160×200"
        case 67: return "Обеденный стол"
        case 189: return "Журнальный столик"
        case 70: return "Унитаз"
        case 72: return "ТВ‑тумба с телевизором"
        case 81: return "Раковина с тумбой"
        case 82: return "Холодильник"
        case 79: return "Духовой шкаф в колонне"
        case 130: return top ? "Люстра" : "Торшер"
        case 133: return "Зеркало"
        case 156: return "Стеллаж"
        case 188: return top ? "Шкаф" : "Комод"
        case 200: return "Ковёр"
        default: return nil
        }
    }

    /// Метки сетки `width × height` → не больше `limit` вещей, крупные первыми.
    static func find(width: Int, height: Int, labels: [Int32], limit: Int = 6) -> [PhotoThing] {
        guard width > 4, height > 4, labels.count == width * height else { return [] }
        var seen = [Bool](repeating: false, count: labels.count)
        var found: [(size: Int, thing: PhotoThing)] = []
        var stack: [Int] = []
        for start in labels.indices where !seen[start] {
            let label = labels[start]
            seen[start] = true
            guard name(label: label, top: false, wide: 0) != nil else { continue }
            stack = [start]
            var cells: [Int] = []
            while let i = stack.popLast() {
                cells.append(i)
                let x = i % width, y = i / width
                for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] where nx >= 0 && ny >= 0 && nx < width && ny < height {
                    let j = ny * width + nx
                    if !seen[j], labels[j] == label { seen[j] = true; stack.append(j) }
                }
            }
            // Крошки меньше 0,4 % кадра — шум разметки.
            guard cells.count * 250 >= labels.count else { continue }
            var x0 = width, x1 = 0, y0 = height, y1 = 0
            for i in cells { let x = i % width, y = i / width; x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) }
            let box = (x: Double(x0) / Double(width), y: Double(y0) / Double(height), w: Double(x1 - x0 + 1) / Double(width), h: Double(y1 - y0 + 1) / Double(height))
            guard let title = name(label: label, top: box.y + box.h / 2 < 0.42, wide: box.w) else { continue }
            let mx = (x0 + x1) / 2, my = (y0 + y1) / 2
            let spot = cells.min { a, b in
                let ax = a % width - mx, ay = a / width - my, bx = b % width - mx, by = b / width - my
                return ax * ax + ay * ay < bx * bx + by * by
            } ?? cells[0]
            found.append((cells.count, PhotoThing(id: 0, name: title, x: box.x, y: box.y, width: box.w, height: box.h,
                                                  spotX: (Double(spot % width) + 0.5) / Double(width), spotY: (Double(spot / width) + 0.5) / Double(height))))
        }
        var out: [PhotoThing] = []
        for item in found.sorted(by: { $0.size > $1.size }) {
            // Две точки рядом не нажать: остаётся крупная вещь.
            guard out.allSatisfy({ abs($0.spotX - item.thing.spotX) > 0.09 || abs($0.spotY - item.thing.spotY) > 0.07 }) else { continue }
            guard out.filter({ $0.name == item.thing.name }).count < 2 else { continue }
            var thing = item.thing
            thing.id = out.count
            out.append(thing)
            if out.count == limit { break }
        }
        return out
    }
}
