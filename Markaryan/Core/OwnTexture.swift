import Foundation

// MARK: - «Добавить своё»: из фото — отделка в настоящем размере
// Что это (обои, плитка, ламинат…), что попало в рамку и как снимок стелется без видимых швов. Чистый Foundation, проверяется
// тестами (Tests/OwnTexture); камеру, рамку и показ на стене рисует Views/AddOwnSheet.swift.

/// Что добавляют.
enum OwnKind: String, CaseIterable, Identifiable {
    case wallpaper, wallTile, panel, paint, laminate, floorTile, carpet, fabric

    enum Surface: Equatable { case wall, floor, furniture }

    var id: String { rawValue }

    /// Куда ложится.
    var surface: Surface {
        switch self {
        case .wallpaper, .wallTile, .panel, .paint: return .wall
        case .laminate, .floorTile, .carpet: return .floor
        case .fabric: return .furniture
        }
    }

    /// Русские ключи.
    var title: String {
        switch self {
        case .wallpaper: return "Обои"
        case .wallTile: return "Плитка"
        case .panel: return "Панели, кирпич"
        case .paint: return "Краска"
        case .laminate: return "Ламинат, паркет"
        case .floorTile: return "Плитка на пол"
        case .carpet: return "Ковролин"
        case .fabric: return "Ткань, дерево"
        }
    }

    /// Надпись кнопки: что сейчас произойдёт.
    var button: String {
        switch self {
        case .wallpaper: return "Поклеить на стены"
        case .wallTile, .panel: return "Выложить на стены"
        case .paint: return "Покрасить стены"
        case .laminate, .floorTile, .carpet: return "Постелить на пол"
        case .fabric: return "Обтянуть предмет"
        }
    }

    /// Как снимать.
    var hint: String {
        switch self {
        case .wallpaper: return "Прямо и близко, чтобы был виден весь рисунок. Подойдёт и картинка с сайта магазина."
        case .wallTile, .floorTile: return "Одну плитку, прямо сверху и при ровном свете. Подойдёт и картинка с сайта магазина."
        case .panel: return "Кусок стены или одну панель, прямо. Подойдёт и картинка с сайта магазина."
        case .laminate: return "Одну доску или кусок пола, прямо сверху. Подойдёт и картинка с сайта магазина."
        case .carpet, .fabric: return "Близко и при ровном свете, без складок. Подойдёт и картинка с сайта магазина."
        case .paint: return "Фото крашеной стены, карточки цвета или любой вещи: коснитесь на нём нужного цвета."
        }
    }

    /// Что может быть в рамке: от частого к редкому; первое — уже выбрано.
    var sizes: [OwnSize] {
        switch self {
        case .wallpaper: return [OwnSize("Рулон 53 см", 53, 53, .soft), OwnSize("Рулон 106 см", 106, 106, .soft), OwnSize("Кусочек 25 см", 25, 25, .soft), OwnSize("Фотообои на стену", 300, 260, .none)]
        case .wallTile: return [OwnSize("Плитка 30×60", 30, 60, .joint), OwnSize("20×30", 20, 30, .joint), OwnSize("60×120", 60, 120, .joint), OwnSize("10×30", 10, 30, .joint), OwnSize("10×10", 10, 10, .joint)]
        case .panel: return [OwnSize("Кусок 60×60", 60, 60, .soft), OwnSize("Кусок 1×1 м", 100, 100, .soft), OwnSize("Панель 25×270", 25, 270, .gap)]
        case .paint: return []
        case .laminate: return [OwnSize("Кусок 1×1 м", 100, 100, .soft), OwnSize("Доска 19×128", 19, 128, .gap), OwnSize("Доска 14×90", 14, 90, .gap), OwnSize("Паркет 7×42", 7, 42, .gap)]
        case .floorTile: return [OwnSize("Плитка 60×60", 60, 60, .joint), OwnSize("30×30", 30, 30, .joint), OwnSize("60×120", 60, 120, .joint), OwnSize("20×20", 20, 20, .joint)]
        case .carpet: return [OwnSize("Кусок 50×50", 50, 50, .soft), OwnSize("Кусок 1×1 м", 100, 100, .soft), OwnSize("Кусочек 25 см", 25, 25, .soft)]
        case .fabric: return [OwnSize("Кусок 30×30", 30, 30, .soft), OwnSize("Кусок 50×50", 50, 50, .soft)]
        }
    }

    /// Свой размер: край — как у обычного для этой отделки.
    func own(_ width: Double, _ height: Double) -> OwnSize { OwnSize("Свой размер", width, height, sizes.first?.edge ?? .soft) }
}

/// Сколько настоящих сантиметров в рамке и что делать с краями.
struct OwnSize: Equatable, Hashable {
    enum Edge: String { case soft, joint, gap, none }
    /// Русский ключ.
    let title: String
    let width: Double
    let height: Double
    /// `soft` — края переходят друг в друга; `joint` — светлый шов плитки; `gap` — тёмная щель доски; `none` — как есть.
    let edge: Edge

    init(_ title: String, _ width: Double, _ height: Double, _ edge: Edge) {
        self.title = title
        self.width = width
        self.height = height
        self.edge = edge
    }

    /// Ширина к высоте — такая же у рамки на фото.
    var ratio: Double { width / max(height, 0.1) }
}

// MARK: - Рамка на фото

/// Фото под рамкой: насколько увеличено и куда сдвинуто. Рамка стоит, фото двигают пальцем.
struct OwnCrop: Equatable {
    /// 1 — фото ровно накрывает рамку.
    var zoom = 1.0
    /// Сдвиг середины, в долях ширины и высоты рамки.
    var x = 0.0, y = 0.0

    static let zooms = 1.0...6.0

    /// Чем накрыта рамка: прямоугольник в точках фото. `ratio` — ширина к высоте рамки.
    func rect(photo width: Double, _ height: Double, ratio: Double) -> (x: Double, y: Double, width: Double, height: Double) {
        let zoom = min(max(self.zoom, Self.zooms.lowerBound), Self.zooms.upperBound)
        // Самая большая рамка этой формы, какая влезает в фото.
        let full = width / height > ratio ? (height * ratio, height) : (width, width / ratio)
        let w = full.0 / zoom, h = full.1 / zoom
        let left = width / 2 - w / 2 - x * w, top = height / 2 - h / 2 - y * h
        return (min(max(left, 0), width - w), min(max(top, 0), height - h), w, h)
    }

    /// За край фото рамка не выходит: сдвиг, который она на самом деле получила.
    func held(photo width: Double, _ height: Double, ratio: Double) -> OwnCrop {
        let r = rect(photo: width, height, ratio: ratio)
        var out = self
        out.zoom = min(max(zoom, Self.zooms.lowerBound), Self.zooms.upperBound)
        out.x = (width / 2 - r.width / 2 - r.x) / r.width
        out.y = (height / 2 - r.height / 2 - r.y) / r.height
        return out
    }
}

// MARK: - Картинка

/// Точки снимка: по четыре числа на точку, слева направо, сверху вниз.
struct OwnPixels: Equatable {
    var width: Int
    var height: Int
    var data: [UInt8]

    init(width: Int, height: Int, data: [UInt8]) {
        self.width = width
        self.height = height
        self.data = data
    }

    private func light(_ i: Int) -> Double { 0.299 * Double(data[i]) + 0.587 * Double(data[i + 1]) + 0.114 * Double(data[i + 2]) }

    /// Свет ровнее: с одной стороны от окна светлее — на стене это повторилось бы полосами. Убираем только плавный переход
    /// (плоскость и лёгкий изгиб), рисунок не трогаем.
    mutating func evenLight(_ strength: Double = 0.9) {
        guard width > 8, height > 8 else { return }
        let side = 48
        var normal = [[Double]](repeating: [Double](repeating: 0, count: 7), count: 6)
        var sum = 0.0
        for gy in 0..<side {
            for gx in 0..<side {
                let px = (gx * 2 + 1) * width / (side * 2), py = (gy * 2 + 1) * height / (side * 2)
                let value = light((py * width + px) * 4), row = Self.terms(px, py, width, height)
                sum += value
                for a in 0..<6 {
                    for b in 0..<6 { normal[a][b] += row[a] * row[b] }
                    normal[a][6] += row[a] * value
                }
            }
        }
        let mean = sum / Double(side * side)
        guard mean > 4, let plan = Self.solve(normal) else { return }
        for y in 0..<height {
            for x in 0..<width {
                let row = Self.terms(x, y, width, height)
                var here = 0.0
                for a in 0..<6 { here += plan[a] * row[a] }
                let gain = 1 + (min(max(mean / max(here, 1), 0.6), 1.7) - 1) * strength
                let i = (y * width + x) * 4
                for c in 0..<3 { data[i + c] = UInt8(min(255, max(0, (Double(data[i + c]) * gain).rounded()))) }
            }
        }
    }

    private static func terms(_ x: Int, _ y: Int, _ width: Int, _ height: Int) -> [Double] {
        let u = Double(x) / Double(width) * 2 - 1, v = Double(y) / Double(height) * 2 - 1
        return [1, u, v, u * u, v * v, u * v]
    }

    /// Шесть уравнений с шестью неизвестными (Гаусс с выбором строки).
    private static func solve(_ input: [[Double]]) -> [Double]? {
        var m = input
        for c in 0..<6 {
            guard let best = (c..<6).max(by: { abs(m[$0][c]) < abs(m[$1][c]) }), abs(m[best][c]) > 1e-9 else { return nil }
            m.swapAt(c, best)
            for r in 0..<6 where r != c {
                let k = m[r][c] / m[c][c]
                for i in c..<7 { m[r][i] -= k * m[c][i] }
            }
        }
        return (0..<6).map { m[$0][6] / m[$0][$0] }
    }

    /// Кусок `wide` × `tall`, который стелется без шва: лишняя полоса справа и снизу плавно ложится на начало. Лишнего нет — как есть.
    func seamless(_ wide: Int, _ tall: Int) -> OwnPixels {
        let extraX = min(width - wide, wide / 2), extraY = min(height - tall, tall / 2)
        guard wide > 0, tall > 0, extraX >= 0, extraY >= 0 else { return self }
        var across = OwnPixels(width: wide, height: tall + extraY, data: [UInt8](repeating: 255, count: wide * (tall + extraY) * 4))
        for y in 0..<across.height {
            for x in 0..<wide {
                let from = (y * width + x) * 4, to = (y * wide + x) * 4
                if x < extraX { Self.mix(data, (y * width + x + wide) * 4, data, from, Self.ease(x, extraX), &across.data, to) }
                else { for c in 0..<4 { across.data[to + c] = data[from + c] } }
            }
        }
        var out = OwnPixels(width: wide, height: tall, data: [UInt8](repeating: 255, count: wide * tall * 4))
        for y in 0..<tall {
            for x in 0..<wide {
                let i = (y * wide + x) * 4
                if y < extraY { Self.mix(across.data, ((y + tall) * wide + x) * 4, across.data, i, Self.ease(y, extraY), &out.data, i) }
                else { for c in 0..<4 { out.data[i + c] = across.data[i + c] } }
            }
        }
        return out
    }

    private static func ease(_ at: Int, _ span: Int) -> Double {
        let t = (Double(at) + 0.5) / Double(span)
        return t * t * (3 - 2 * t)
    }

    /// 0 — первая картинка, 1 — вторая.
    private static func mix(_ a: [UInt8], _ i: Int, _ b: [UInt8], _ j: Int, _ t: Double, _ out: inout [UInt8], _ to: Int) {
        for c in 0..<3 { out[to + c] = UInt8((Double(a[i + c]) * (1 - t) + Double(b[j + c]) * t).rounded()) }
        out[to + 3] = 255
    }

    /// Рамка по краю: шов плитки (светлый, 3 мм на стык) или щель доски (тёмная, 1 мм). `cm` — сколько сантиметров в ширину.
    mutating func border(_ edge: OwnSize.Edge, widthCM: Double, heightCM: Double) {
        guard edge == .joint || edge == .gap, width > 4, height > 4 else { return }
        let half = edge == .joint ? 0.15 : 0.06
        let across = max(1, Int((half / max(widthCM, 1) * Double(width)).rounded())), down = max(1, Int((half / max(heightCM, 1) * Double(height)).rounded()))
        for y in 0..<height {
            for x in 0..<width where x < across || x >= width - across || y < down || y >= height - down {
                let i = (y * width + x) * 4
                for c in 0..<3 { data[i + c] = edge == .joint ? [214, 210, 203][c] : UInt8(Double(data[i + c]) * 0.5) }
            }
        }
    }

    /// Доски рядами вразбежку: соседний ряд сдвинут по длине и чуть другого тона.
    func staggered(_ columns: Int) -> OwnPixels {
        guard columns > 1, width > 0, height > 0 else { return self }
        var out = OwnPixels(width: width * columns, height: height, data: [UInt8](repeating: 255, count: width * columns * height * 4))
        for column in 0..<columns {
            let shift = height * column / columns, tone = [1, 0.95, 1.04, 0.98][column % 4]
            for y in 0..<height {
                let from = (y + shift) % height
                for x in 0..<width {
                    let i = (from * width + x) * 4, to = (y * width * columns + column * width + x) * 4
                    for c in 0..<3 { out.data[to + c] = UInt8(min(255, (Double(data[i + c]) * tone).rounded())) }
                }
            }
        }
        return out
    }

    /// Цвет вокруг точки (доли ширины и высоты): «#RRGGBB».
    func color(x: Double, y: Double, reach: Double = 0.02) -> String {
        let r = max(1, Int(Double(min(width, height)) * reach)), cx = min(max(Int(x * Double(width)), 0), width - 1), cy = min(max(Int(y * Double(height)), 0), height - 1)
        var sum = [0, 0, 0], count = 0
        for py in max(0, cy - r)...min(height - 1, cy + r) {
            for px in max(0, cx - r)...min(width - 1, cx + r) {
                let i = (py * width + px) * 4
                for c in 0..<3 { sum[c] += Int(data[i + c]) }
                count += 1
            }
        }
        return "#" + sum.map { String(format: "%02X", $0 / count) }.joined()
    }
}

// MARK: - Своя краска

/// Свои цвета стен: последние сверху, не больше двенадцати. Строка «#RRGGBB=Имя;…» — в настройках телефона.
enum OwnPaints {
    static let key = "own.paints"
    static let limit = 12

    struct Paint: Equatable, Identifiable {
        let hex: String, name: String
        var id: String { hex }
    }

    static func read(_ saved: String) -> [Paint] {
        saved.split(separator: ";").compactMap { part in
            let pair = part.split(separator: "=", maxSplits: 1).map(String.init)
            guard let hex = pair.first, hex.count == 7, hex.hasPrefix("#"), UInt32(hex.dropFirst(), radix: 16) != nil else { return nil }
            return Paint(hex: hex.uppercased(), name: pair.count > 1 ? pair[1] : "")
        }
    }

    /// Новый цвет — первым; тот же ещё раз — не вторым, а наверх.
    static func adding(_ paint: Paint, to saved: String) -> String {
        let clean = Paint(hex: paint.hex.uppercased(), name: paint.name.filter { $0 != ";" && $0 != "=" }.trimmingCharacters(in: .whitespacesAndNewlines))
        return ([clean] + read(saved).filter { $0.hex != clean.hex }).prefix(limit).map { $0.hex + "=" + $0.name }.joined(separator: ";")
    }
}
