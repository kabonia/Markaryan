import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Счёт по фото: арматура, трубы, доски, брус и любая мелочь по снимку торцов. ИИ ставит метку на каждый предмет,
// человек поправляет касанием, приложение переводит штуки в тонны, метры и кубы. Счёт с правками лежит на диске
// (SavedResults/count/<id>/) и открывается снова. Съёмка и запросы — PhotoCount+App.swift. Только Foundation
// (Tests/SavedResults).

/// Что считаем.
enum CountMaterial: String, CaseIterable, Identifiable {
    case rebar, pipe, board, timber, other
    var id: String { rawValue }
    var title: String {
        switch self {
        case .rebar: return "Арматура"
        case .pipe: return "Трубы"
        case .board: return "Доски"
        case .timber: return "Брус"
        case .other: return "Любое"
        }
    }
    var icon: String {
        switch self {
        case .rebar: return "circle.grid.3x3.fill"
        case .pipe: return "circle.circle"
        case .board: return "rectangle.split.3x1"
        case .timber: return "square.grid.3x3.square"
        case .other: return "number.circle"
        }
    }
    var aiObject: String {
        switch self {
        case .rebar: return "пачка арматуры, торцы круглых стержней"
        case .pipe: return "пачка труб, круглые торцы труб"
        case .board: return "штабель досок, прямоугольные торцы досок"
        case .timber: return "штабель бруса, квадратные или прямоугольные торцы бруса"
        case .other: return "предметы"
        }
    }
    var usesSection: Bool { self == .board || self == .timber }
}

/// Ходовой размер: нажали — и вес с метрами посчитаны.
struct CountSize: Hashable, Identifiable {
    /// «Ø12», «57×3,5», «50×150».
    let title: String
    let first: String
    let second: String
    var id: String { title }

    /// Арматура — диаметр, трубы стальные — наружный диаметр и стенка (ГОСТ 3262 и 10704), доски и брус — толщина и ширина. Мм.
    static func common(_ material: CountMaterial) -> [CountSize] {
        func pair(_ a: String, _ b: String) -> CountSize { CountSize(title: a + "×" + b, first: a, second: b) }
        switch material {
        case .rebar: return ["8", "10", "12", "14", "16", "18", "20"].map { CountSize(title: "Ø" + $0, first: $0, second: "") }
        case .pipe: return [pair("21,3", "2,8"), pair("26,8", "2,8"), pair("33,5", "3,2"), pair("42,3", "3,2"), pair("57", "3,5"), pair("76", "3,5"), pair("89", "3,5"), pair("108", "4"), pair("159", "4,5")]
        case .board: return [pair("25", "100"), pair("25", "150"), pair("40", "150"), pair("50", "100"), pair("50", "150"), pair("50", "200")]
        case .timber: return [pair("50", "50"), pair("100", "100"), pair("100", "150"), pair("150", "150"), pair("200", "200")]
        case .other: return []
        }
    }
}

extension PhotoCountRecord.Sizes {
    mutating func take(_ size: CountSize, for material: CountMaterial) {
        if material.usesSection { (thickness, width) = (size.first, size.second) } else { (diameter, shell) = (size.first, size.second) }
        chosen = true
    }

    func has(_ size: CountSize, for material: CountMaterial) -> Bool {
        guard chosen else { return false }
        return material.usesSection ? thickness == size.first && width == size.second : diameter == size.first && (material != .pipe || shell == size.second)
    }
}

/// Метки на снимке: координаты — доли снимка 0…1.
enum CountMarks {
    /// Касание метки — убрать её, пустого места — поставить новую. `radius` — в долях снимка: на увеличенном снимке меньше.
    static func toggle(_ points: [CGPoint], at place: CGPoint, radius: CGFloat = 0.025) -> [CGPoint] {
        var out = points
        func distance(_ i: Int) -> CGFloat { hypot(points[i].x - place.x, points[i].y - place.y) }
        if let nearest = points.indices.min(by: { distance($0) < distance($1) }), distance(nearest) < radius {
            out.remove(at: nearest)
        } else {
            out.append(place)
        }
        return out
    }

    /// Номера идут как читают: ряд за рядом, слева направо. Иначе «37» оказывается рядом с «4», и пропуск не заметить.
    static func ordered(_ points: [CGPoint]) -> [CGPoint] {
        guard points.count > 2 else { return points.sorted { $0.x < $1.x } }
        let gap = spacing(points) * 0.55
        var rows: [(level: CGFloat, points: [CGPoint])] = []
        for point in points.sorted(by: { $0.y < $1.y }) {
            // Пачку снимают чуть под углом: ряд ведём по последним точкам, а не по первой.
            if let last = rows.last, point.y - last.level < gap {
                rows[rows.count - 1].points.append(point)
                rows[rows.count - 1].level = last.level * 0.7 + point.y * 0.3
            } else {
                rows.append((point.y, [point]))
            }
        }
        return rows.flatMap { $0.points.sorted { $0.x < $1.x } }
    }

    /// Обычное расстояние между соседями, доли снимка: от него — размер метки.
    static func spacing(_ points: [CGPoint]) -> CGFloat {
        guard points.count > 1 else { return 0.2 }
        // Больше полутора сотен точек сравнивать каждую с каждой незачем: берём через одну, две, три…
        let picked = stride(from: 0, to: points.count, by: max(1, points.count / 150)).map { points[$0] }
        let near = picked.map { a -> CGFloat in
            var best = CGFloat.infinity
            for b in points { let gap = hypot(a.x - b.x, a.y - b.y); if gap > 1e-6 { best = min(best, gap) } }
            return best
        }.filter(\.isFinite).sorted()
        return near.isEmpty ? 0.2 : near[near.count / 2]
    }

    /// Подряд x и y: в JSON втрое короче, чем список точек. Четыре знака — десятая доля точки экрана.
    static func pack(_ points: [CGPoint]) -> [Double] {
        points.flatMap { [(Double($0.x) * 10_000).rounded() / 10_000, (Double($0.y) * 10_000).rounded() / 10_000] }
    }

    static func unpack(_ marks: [Double]) -> [CGPoint] {
        stride(from: 0, to: marks.count - 1, by: 2).map { CGPoint(x: marks[$0], y: marks[$0 + 1]) }
    }
}

/// Ответ ИИ на один снимок. Точки приходят в тысячных долях снимка от левого верхнего угла.
struct CountAnswer: Decodable {
    var points: [CGPoint]
    /// Похоже, но ИИ не уверен: в счёт не идёт, пока человек не скажет «есть».
    var doubts: [CGPoint] = []
    var note: String
    /// CountMaterial.rawValue.
    var kind: String
    var name: String

    private struct Point: Decodable { let x: Double; let y: Double; let sure: Bool? }
    private struct Soft: Decodable {
        let point: Point?
        init(from decoder: Decoder) throws { point = try? Point(from: decoder) }
    }
    private enum CodingKeys: String, CodingKey { case points, note, kind, objectName }

    /// Одна кривая точка не стоит всего оплаченного счёта.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let all = try c.decode([Soft].self, forKey: .points).compactMap(\.point).filter { (0...1000).contains($0.x) && (0...1000).contains($0.y) }
        func places(_ list: [Point]) -> [CGPoint] { CountMarks.ordered(list.map { CGPoint(x: $0.x / 1000, y: $0.y / 1000) }) }
        points = places(all.filter { $0.sure != false })
        doubts = places(all.filter { $0.sure == false })
        note = (try? c.decode(String.self, forKey: .note)) ?? ""
        kind = (try? c.decode(String.self, forKey: .kind)) ?? CountMaterial.other.rawValue
        name = (try? c.decode(String.self, forKey: .objectName)) ?? ""
    }
}

struct PhotoCountRecord: SavedRecord, Hashable {
    static let savedKind = SavedResultKind.count

    /// Один снимок: большую пачку снимают по частям.
    struct Part: Codable, Identifiable, Hashable {
        var id: UUID
        /// Снимок в папке счёта.
        var photo: String
        /// Метки (`CountMarks.pack`) — вместе с правками руками.
        var marks: [Double]
        /// Места под вопросом: ещё не посчитаны.
        var doubts: [Double]
        /// false — снимок ещё не посчитан: пропала связь, приложение закрыли.
        var counted: Bool
        /// «Заново» отправлено, а ответа нет: метки прежние, повтор — с тем же ключом даже после закрытия приложения.
        var asked: Bool
        var note: String
        /// Который раз считаем этот снимок: «Заново» — новый платный счёт, повтор после обрыва — тот же.
        var run: Int

        var count: Int { marks.count / 2 }
        /// Ответ на последний запрос ещё не приходил. Пришёл — второй раз тот же ответ правки руками не затирает.
        var awaits: Bool { !counted || asked }

        init(id: UUID = UUID(), photo: String, marks: [Double] = [], doubts: [Double] = [], counted: Bool = false, asked: Bool = false, note: String = "", run: Int = 0) {
            self.id = id
            self.photo = photo
            self.marks = marks
            self.doubts = doubts
            self.counted = counted
            self.asked = asked
            self.note = note
            self.run = run
        }

        private enum CodingKeys: String, CodingKey { case id, photo, marks, doubts, counted, asked, note, run }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let marks = (try? c.decode([Double].self, forKey: .marks)) ?? []
            self.init(id: (try? c.decode(UUID.self, forKey: .id)) ?? UUID(), photo: (try? c.decode(String.self, forKey: .photo)) ?? "",
                      marks: marks, doubts: (try? c.decode([Double].self, forKey: .doubts)) ?? [], counted: (try? c.decode(Bool.self, forKey: .counted)) ?? !marks.isEmpty,
                      asked: (try? c.decode(Bool.self, forKey: .asked)) ?? false,
                      note: (try? c.decode(String.self, forKey: .note)) ?? "", run: (try? c.decode(Int.self, forKey: .run)) ?? 0)
        }
    }

    /// Поля «Диаметр», «Толщина»… — как вписал человек.
    struct Sizes: Codable, Hashable {
        var diameter = "12"
        var thickness = "50"
        var width = "150"
        var length = "6"
        var price = ""
        /// Стенка стальной трубы, мм; пусто — труба не стальная или не знают: вес не считаем.
        var shell = ""
        /// Сколько штук по накладной; пусто — сверять не с чем.
        var ordered = ""
        /// Размер назвал человек. Пока нет — в полях стоит пример: вес, длину и накладную по нему не считаем.
        var chosen = false

        init(diameter: String = "12", thickness: String = "50", width: String = "150", length: String = "6", price: String = "", shell: String = "", ordered: String = "", chosen: Bool? = nil) {
            self.shell = shell
            self.ordered = ordered
            self.diameter = diameter
            self.thickness = thickness
            self.width = width
            self.length = length
            self.price = price
            // У прежних счетов признака нет: свой размер или цена — значит, на них смотрели.
            self.chosen = chosen ?? ([diameter, thickness, width, length, price, shell] != ["12", "50", "150", "6", "", ""])
        }

        private enum CodingKeys: String, CodingKey { case diameter, thickness, width, length, price, shell, ordered, chosen }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let usual = Sizes()
            func text(_ key: CodingKeys, _ fallback: String) -> String { (try? c.decode(String.self, forKey: key)) ?? fallback }
            self.init(diameter: text(.diameter, usual.diameter), thickness: text(.thickness, usual.thickness), width: text(.width, usual.width),
                      length: text(.length, usual.length), price: text(.price, usual.price), shell: text(.shell, usual.shell), ordered: text(.ordered, usual.ordered),
                      chosen: try? c.decode(Bool.self, forKey: .chosen))
        }
    }

    var kind = SavedResultKind.count
    var id: UUID
    var createdAt: Date
    var editedAt: Date
    var object: UUID?
    /// «ИИ определит сам»; false — материал выбрал человек.
    var autoDetect: Bool
    /// CountMaterial.rawValue.
    var material: String
    /// «Что считать», если материал — «Любое».
    var customObject: String
    /// Как назвал ИИ: «Арматура», «Гайки М12».
    var detectedName: String
    var sizes: Sizes
    var parts: [Part]

    init(id: UUID = UUID(), createdAt: Date = Date(), editedAt: Date = Date(), object: UUID? = nil, autoDetect: Bool = true,
         material: CountMaterial = .rebar, customObject: String = "", detectedName: String = "", sizes: Sizes = Sizes(), parts: [Part] = []) {
        self.id = id
        self.createdAt = createdAt
        self.editedAt = editedAt
        self.object = object
        self.autoDetect = autoDetect
        self.material = material.rawValue
        self.customObject = customObject
        self.detectedName = detectedName
        self.sizes = sizes
        self.parts = parts
    }

    private enum CodingKeys: String, CodingKey {
        case kind, id, createdAt, editedAt, object, autoDetect, material, customObject, detectedName, sizes, parts
    }

    /// Обязателен только номер: запись прежней или будущей версии открывается с тем, что в ней есть.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String { (try? c.decode(String.self, forKey: key)) ?? "" }
        let made = (try? c.decode(Date.self, forKey: .createdAt)) ?? .distantPast
        self.init(id: try c.decode(UUID.self, forKey: .id), createdAt: made, editedAt: (try? c.decode(Date.self, forKey: .editedAt)) ?? made,
                  object: try? c.decode(UUID.self, forKey: .object), autoDetect: (try? c.decode(Bool.self, forKey: .autoDetect)) ?? true,
                  material: CountMaterial(rawValue: text(.material)) ?? .other, customObject: text(.customObject),
                  detectedName: text(.detectedName), sizes: (try? c.decode(Sizes.self, forKey: .sizes)) ?? Sizes(),
                  parts: (try? c.decode([Part].self, forKey: .parts)) ?? [])
    }

    /// Ключ платного счёта снимка: повтор с ним сервер отдаёт без второй оплаты.
    func requestKey(_ part: Part) -> String { [SavedResults.request(.count, id), part.id.uuidString, String(part.run)].joined(separator: ":") }

    /// Дописать ответ на снимок; у первого — и что это за предметы.
    mutating func apply(_ answer: CountAnswer, to part: UUID) {
        guard let index = parts.firstIndex(where: { $0.id == part }) else { return }
        parts[index].marks = CountMarks.pack(answer.points)
        parts[index].doubts = CountMarks.pack(answer.doubts)
        parts[index].counted = true
        parts[index].asked = false
        parts[index].note = answer.note
        guard autoDetect, detectedName.isEmpty else { return }
        material = (CountMaterial(rawValue: answer.kind) ?? .other).rawValue
        detectedName = answer.name
        if countMaterial == .other { customObject = answer.name }
    }

    // MARK: Итог

    var countMaterial: CountMaterial { CountMaterial(rawValue: material) ?? .other }
    var total: Int { parts.reduce(0) { $0 + $1.count } }
    /// Места, про которые ИИ не уверен, а человек ещё не сказал.
    var doubtful: Int { parts.reduce(0) { $0 + $1.doubts.count / 2 } }
    /// Снимки, которые ещё не посчитаны.
    var waiting: Int { parts.filter { !$0.counted }.count }
    /// Ни один снимок ещё не посчитан.
    var isDraft: Bool { !parts.contains(where: \.counted) }

    /// Что посчитали: как назвал ИИ, а выбрал человек сам — материал или его слова.
    func title(_ text: ResultText) -> String {
        if autoDetect, !detectedName.isEmpty { return detectedName }
        let own = customObject.trimmingCharacters(in: .whitespacesAndNewlines)
        if countMaterial == .other { return own.isEmpty ? text.tr("Предметы") : own }
        return text.tr(countMaterial.title)
    }

    /// Вторая строка в списке: «148 шт.», «148 шт. · не посчитано снимков: 2».
    func headline(_ text: ResultText) -> String {
        let count = String(total) + " " + text.tr("шт.")
        return waiting == 0 ? count : count + " · " + String(format: text.tr("не посчитано снимков: %lld"), waiting)
    }

    private func number(_ text: String) -> Double { max(0, CalculationEngine.parse(text) ?? 0) }

    /// Общая длина, м.
    var totalLength: Double { sizes.chosen ? Double(total) * number(sizes.length) : 0 }

    /// Масса по размеру и длине, кг (сталь 7850 кг/м³): арматура — сплошная, труба — кольцо со стенкой. Стенку не назвали или она
    /// толще самой трубы — нуль.
    var massKg: Double { metreKg * totalLength }

    /// Вес метра, кг.
    var metreKg: Double {
        let d = number(sizes.diameter) / 1000
        guard countMaterial == .pipe else { return Double.pi * d * d / 4 * 7850 }
        let wall = number(sizes.shell) / 1000
        return wall > 0 && wall < d / 2 ? Double.pi * (d - wall) * wall * 7850 : 0
    }

    // MARK: Сверка с накладной

    /// Сколько штук не довезли; минус — привезли больше; nil — накладной нет.
    var missing: Int? {
        let ordered = number(sizes.ordered).rounded()
        return ordered > 0 && ordered < 10_000_000 ? Int(ordered) - total : nil
    }

    /// Сколько стоит то, чего не хватает; nil — цены нет или всё на месте.
    var missingCost: Double? {
        guard let missing, missing > 0, let cost, total > 0 else { return nil }
        return cost / Double(total) * Double(missing)
    }

    /// Накладная по фото → штуки: трубы и арматуру продают и метрами, и тоннами. nil — перевести нечем: размер ещё не назвали, а у
    /// «Любого» его и нет.
    func pieces(_ bill: Waybill) -> Int? {
        guard bill.unit == .piece || (sizes.chosen && countMaterial != .other) else { return nil }
        let length = number(sizes.length)
        let count: Double
        switch bill.unit {
        case .piece: count = bill.quantity
        case .metre: count = length > 0 ? bill.quantity / length : 0
        case .ton: count = metreKg > 0 && length > 0 && (countMaterial == .rebar || countMaterial == .pipe) ? bill.quantity * 1000 / (metreKg * length) : 0
        case .cubic: count = countMaterial.usesSection && volume > 0 && total > 0 ? bill.quantity / (volume / Double(total)) : 0
        }
        return count >= 1 && count < 1_000_000 ? Int(count.rounded()) : nil
    }

    /// Цена из накладной, если она за ту же меру, что и поле «Ваша цена».
    func price(_ bill: Waybill) -> Double? {
        let same: Bool
        switch countMaterial {
        case .rebar: same = bill.unit == .ton
        case .pipe: same = bill.unit == .metre
        case .board, .timber: same = bill.unit == .cubic
        case .other: same = bill.unit == .piece
        }
        return same ? bill.price : nil
    }

    /// Письмо продавцу: что насчитали и чего не хватает; nil — всё на месте или накладной нет.
    func claim(_ text: ResultText) -> String? {
        guard let missing, missing > 0 else { return nil }
        let tr = text.tr
        var lines = [tr("Здравствуйте! Сверяю поставку с накладной."),
                     String(format: tr("%@: по накладной %lld шт., привезли %lld."), title(text), total + missing, total)]
        let gap = String(format: tr("Не хватает %lld шт."), missing)
        lines.append(missingCost.map { gap + " " + String(format: tr("Это %@."), text.money($0)) } ?? gap)
        lines.append(tr("Прошу довезти недостающее или вернуть разницу."))
        return lines.joined(separator: "\n")
    }

    /// Объём досок и бруса, м³.
    var volume: Double { number(sizes.thickness) / 1000 * number(sizes.width) / 1000 * totalLength }

    /// Стоимость по цене человека: арматура — за тонну, трубы — за метр, доски и брус — за куб, остальное — за штуку.
    var cost: Double? {
        let price = number(sizes.price)
        guard price > 0, countMaterial == .other || sizes.chosen else { return nil }
        switch countMaterial {
        case .rebar: return massKg / 1000 * price
        case .pipe: return totalLength * price
        case .board, .timber: return volume * price
        case .other: return Double(total) * price
        }
    }

    /// Счёт словами — то, что уходит по «Отправить» вместе со снимками.
    func report(_ text: ResultText) -> String {
        let tr = text.tr
        func n(_ value: Double) -> String { CalculationEngine.format(value) }
        var lines = [title(text), String(format: tr("Количество: %lld шт., снимков: %lld"), total, parts.count)]
        if countMaterial != .other, sizes.chosen {
            lines.append(String(format: tr("Длина: %@ м, общая длина %@ м"), sizes.length, n((totalLength * 10).rounded() / 10)))
        }
        switch countMaterial {
        case _ where !sizes.chosen: break
        case .rebar: lines.append(String(format: tr("Диаметр %@ мм, масса ≈ %@ кг"), sizes.diameter, n(massKg.rounded())))
        case .pipe:
            if massKg > 0 { lines.append(String(format: tr("Труба %@×%@ мм, масса ≈ %@ кг"), sizes.diameter, sizes.shell, n(massKg.rounded()))) }
        case .other: break
        case .board, .timber:
            let size = String(format: tr("Сечение %@×%@ мм, объём ≈ %@ м³"), sizes.thickness, sizes.width, n((volume * 1000).rounded() / 1000))
            lines.append(size)
        }
        if let cost { lines.append(String(format: tr("Стоимость: %@"), text.money(cost))) }
        if let missing, missing != 0 {
            let ordered = total + missing
            lines.append(String(format: tr(missing > 0 ? "В накладной %lld шт., не хватает %lld" : "В накладной %lld шт., больше на %lld"), ordered, abs(missing)))
        }
        if doubtful > 0 { lines.append(String(format: tr("под вопросом: %lld"), doubtful)) }
        if waiting > 0 { lines.append(String(format: tr("не посчитано снимков: %lld"), waiting)) }
        lines.append(tr("Подсчёт по фото с проверкой вручную, ориентировочно."))
        return lines.joined(separator: "\n")
    }

    /// Все счета, свежие первыми; пустые (снимки удалили) не показываем.
    static func all() -> [PhotoCountRecord] {
        SavedResults.list(PhotoCountRecord.self).filter { !$0.parts.isEmpty }.sorted { $0.editedAt > $1.editedAt }
    }
}
