import Foundation

// MARK: - «Участок»: что прочитали в выписке ЕГРН
//
// PDF с Госуслуг хранит текст: номер, площадь, категорию и таблицу углов читаем на iPhone — бесплатно и без ошибок зрения.
// Скан или фото бумаги читает ИИ (платно, по той же форме ответа). Координаты в выписке — местная система (МСК): X — на
// север, Y — на восток, метры. Без перевода в градусы они дают верную форму и размеры, но не место на карте.
// Чистый Foundation — Tests/Parcel. Фамилию владельца не читаем и не храним.

struct ParcelExtract: Codable, Equatable {
    /// В чём координаты углов.
    enum System: String, Codable { case local, degrees }

    var number: String?
    var address: String?
    var area: Double?
    var category: String?
    var use: String?
    /// Название системы, как в выписке: «МСК‑50, зона 2».
    var systemName: String?
    var system: System?
    /// Углы внешней границы: МСК — [X на север, Y на восток], градусы — [широта, долгота].
    var points: [[Double]] = []
    /// Сколько ещё частей у участка: берём самую большую.
    var otherParts = 0
    /// Прочитал ИИ (а не текст PDF).
    var byAI = false

    init() {}

    var isEmpty: Bool { number == nil && area == nil && category == nil && use == nil && points.isEmpty }
    var hasBorders: Bool { points.count >= 3 }
    /// Углы есть, а места на карте они не дают: местная система без перевода в градусы.
    var outlineIsMissing: Bool { hasBorders && system != .degrees }

    /// Чертёж участка; nil — углов в выписке нет.
    var plan: ParcelPlan? {
        guard hasBorders else { return nil }
        if system == .degrees { return ParcelPlan(outline: points, way: .document) }
        let flat = points.map { SIMD2($0[1], $0[0]) }
        return ParcelPlan(corners: ParcelShape.centered(flat).map(ParcelPoint.init), way: .document)
    }

    // MARK: Приведение к порядку

    /// Углы из таблицы: одинаковые подряд и замыкающий — убрать, части — разделить, взять самую большую.
    mutating func take(_ rows: [[Double]]) {
        let rows = rows.filter { $0.count >= 2 && $0[0].isFinite && $0[1].isFinite }
        guard rows.count >= 3 else { points = []; system = nil; return }
        // Градусы: обе графы в пределах глобуса, а участок — меньше сотой доли градуса. Иначе это метры, даже если числа малы.
        func spread(_ i: Int) -> Double { (rows.map { $0[i] }.max() ?? 0) - (rows.map { $0[i] }.min() ?? 0) }
        let degrees = rows.allSatisfy { abs($0[0]) <= 180 && abs($0[1]) <= 180 } && spread(0) < 0.2 && spread(1) < 0.2
        var list = rows.map { [$0[0], $0[1]] }
        // Долгота первой: 37.6 и 55.7 — в России широта не меньше 41°.
        if degrees, abs(list[0][0]) > 90 || (list[0][0] < 41 && (41...82).contains(list[0][1])) { list = list.map { [$0[1], $0[0]] } }
        system = degrees ? .degrees : .local
        let parts = Self.parts(list, near: degrees ? 1e-7 : 0.005).filter { $0.count >= 3 }
        // Вырез внутри участка или вторая часть — меньше внешней границы.
        let sized = parts.map { (points: $0, area: Self.area($0, degrees)) }.sorted { $0.area > $1.area }
        points = sized.first?.points ?? []
        otherParts = max(0, sized.count - 1)
        if points.isEmpty { system = nil }
    }

    private static func area(_ points: [[Double]], _ degrees: Bool) -> Double {
        degrees ? ParcelPlan(outline: points, way: .document).area : GeoMath.area(points.map { SIMD2($0[1], $0[0]) })
    }

    /// Контур в выписке замыкается первой точкой — по ней и видно, где кончилась часть.
    private static func parts(_ rows: [[Double]], near: Double) -> [[[Double]]] {
        func same(_ a: [Double], _ b: [Double]) -> Bool { abs(a[0] - b[0]) <= near && abs(a[1] - b[1]) <= near }
        var done: [[[Double]]] = [], current: [[Double]] = []
        for row in rows {
            if let last = current.last, same(last, row) { continue }
            if let first = current.first, current.count >= 3, same(first, row) {
                done.append(current)
                current = []
                continue
            }
            current.append(row)
        }
        // Незамкнутый хвост: единственный контур без повтора первой точки — или обрывок уже прочитанной части.
        if current.count >= 3 { done.append(current) }
        return done
    }

    // MARK: Текст PDF

    /// Прочитать текст выписки. Не выписка или скан без текста — пустой ответ.
    static func read(_ text: String) -> ParcelExtract {
        var out = ParcelExtract()
        let clean = text.replacingOccurrences(of: "\u{00a0}", with: " ").replacingOccurrences(of: "\u{202f}", with: " ").replacingOccurrences(of: "\r", with: "\n")
        out.number = number(in: clean)
        out.area = area(in: clean)
        out.category = value(after: ["Категория земель"], in: clean).map(tidy)
        out.use = value(after: ["Виды разрешенного использования", "Виды разрешённого использования", "Вид разрешенного использования",
                                "Вид разрешённого использования", "Разрешенное использование"], in: clean).map(tidy)
        out.address = value(after: ["Адрес (местоположение)", "Местоположение"], in: clean).map(tidy)
        out.systemName = first(#"МСК\s*[-–‑]?\s*\d{1,3}(?:\s*,?\s*зона\s*\d)?"#, in: clean)?.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        out.take(coordinates(in: clean))
        return out
    }

    static func number(in text: String) -> String? {
        first(#"\b\d{2}\s?:\s?\d{2}\s?:\s?\d{6,7}\s?:\s?\d{1,6}\b"#, in: text)?.replacingOccurrences(of: " ", with: "")
    }

    /// «Площадь: 1200 +/- 24», «Площадь, м²: 612 ± 9 кв. м».
    static func area(in text: String) -> Double? {
        guard let line = first(#"Площадь[^\d\n]{0,40}\n?[^\d\n]{0,10}\d[\d ]*(?:[.,]\d+)?"#, in: text),
              let digits = first(#"\d[\d ]*(?:[.,]\d+)?$"#, in: line) else { return nil }
        let value = decimal(digits)
        return value.flatMap { $0 > 0 ? $0 : nil }
    }

    /// Значение после подписи: на той же строке или на следующих — до следующей подписи с двоеточием.
    private static func value(after labels: [String], in text: String) -> String? {
        let lines = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        for label in labels {
            for (index, line) in lines.enumerated() {
                guard let range = line.range(of: label, options: .caseInsensitive), range.lowerBound == line.startIndex else { continue }
                var parts = [String(line[range.upperBound...])]
                for next in lines.dropFirst(index + 1).prefix(4) {
                    // Следующая графа таблицы или конец значения.
                    if next.isEmpty || next.contains(":") || next.range(of: #"^(Категори|Вид|Статус|Особые|Площадь|Кадастров|Сведения|Получатель|Правообладат|Лист|Раздел)"#, options: .regularExpression) != nil { break }
                    parts.append(next)
                }
                let value = parts.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " :;.,\t"))
                if !value.isEmpty, value.lowercased() != "данные отсутствуют" { return String(value.prefix(300)) }
            }
        }
        return nil
    }

    private static func tidy(_ text: String) -> String {
        let one = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        // «земли населенных пунктов» — с большой буквы: это заголовок строки.
        return one.prefix(1).uppercased() + one.dropFirst()
    }

    /// Строки таблицы углов: номер, X, Y, дальше закрепление и погрешность. Градусы — «55.7558 37.6173» или 55°45'20.8".
    static func coordinates(in text: String) -> [[Double]] {
        var rows: [[Double]] = []
        for line in text.components(separatedBy: "\n") {
            if let pair = degrees(in: line) { rows.append(pair); continue }
            // Два числа с дробной частью рядом: у площади, номеров и дат такого нет.
            guard let found = groups(#"(?:^|[^\d.,:])(-?\d{1,8}[.,]\d{2,8})\s+(-?\d{1,8}[.,]\d{2,8})(?=$|[^\d:])"#, in: line),
                  let x = decimal(found[0]), let y = decimal(found[1]) else { continue }
            let flat = abs(x) > 1000 && abs(y) > 1000
            let globe = (41...82).contains(x) && (19...180).contains(y) || (19...180).contains(x) && (41...82).contains(y)
            if flat || (globe && found[0].count > 6 && found[1].count > 6) { rows.append([x, y]) }
        }
        return rows
    }

    private static func degrees(in line: String) -> [Double]? {
        let one = #"(\d{2,3})\s*°\s*(\d{1,2})\s*['′’]\s*(\d{1,2}(?:[.,]\d+)?)\s*["″”]?"#
        guard let g = groups(one + #"[^\d]{1,8}"# + one, in: line) else { return nil }
        let n = g.compactMap(decimal)
        guard n.count == 6 else { return nil }
        return [n[0] + n[1] / 60 + n[2] / 3600, n[3] + n[4] / 60 + n[5] / 3600]
    }

    private static func decimal(_ text: String) -> Double? {
        Double(text.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: ",", with: "."))
    }

    private static func first(_ pattern: String, in text: String) -> String? {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]).map { String(text[$0]) }
    }

    private static func groups(_ pattern: String, in text: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern), let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<m.numberOfRanges).compactMap { Range(m.range(at: $0), in: text).map { String(text[$0]) } }
    }

    // MARK: Ответ ИИ

    /// Форма ответа: числа — строкой или числом, лишнего не требуем.
    private struct Answer: Decodable {
        struct Point: Decodable {
            var x: Double
            var y: Double
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: Key.self)
                x = try Self.number(c, .x)
                y = try Self.number(c, .y)
            }
            private enum Key: String, CodingKey { case x, y }
            private static func number(_ c: KeyedDecodingContainer<Key>, _ key: Key) throws -> Double {
                if let value = try? c.decode(Double.self, forKey: key) { return value }
                let text = try c.decode(String.self, forKey: key)
                if let value = ParcelExtract.decimal(text) { return value }
                if let g = ParcelExtract.groups(#"(\d{2,3})\s*°\s*(\d{1,2})\s*['′’]\s*(\d{1,2}(?:[.,]\d+)?)"#, in: text) {
                    let n = g.compactMap(ParcelExtract.decimal)
                    if n.count == 3 { return n[0] + n[1] / 60 + n[2] / 3600 }
                }
                throw DecodingError.dataCorruptedError(forKey: key, in: c, debugDescription: "not a number")
            }
        }
        struct Kept: Decodable {
            let value: Point?
            init(from decoder: Decoder) throws { value = try? Point(from: decoder) }
        }
        var found: Bool?
        var number: String?
        var address: String?
        var area: Double?
        var category: String?
        var use: String?
        var system: String?
        var points: [Kept]?

        private enum Key: String, CodingKey { case found, number, address, area, category, use, system, points }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            func text(_ key: Key) -> String? {
                let raw = ((try? c.decodeIfPresent(String.self, forKey: key)) ?? nil)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return raw.isEmpty || ["нет", "null", "-", "—"].contains(raw.lowercased()) ? nil : raw
            }
            found = (try? c.decodeIfPresent(Bool.self, forKey: .found)) ?? nil
            number = text(.number); address = text(.address); category = text(.category); use = text(.use); system = text(.system)
            area = ((try? c.decodeIfPresent(Double.self, forKey: .area)) ?? nil) ?? text(.area).flatMap(ParcelExtract.decimal)
            points = (try? c.decodeIfPresent([Kept].self, forKey: .points)) ?? nil
        }
    }

    /// Разобрать ответ. Бросает `DecodingError`, если ответ не по форме; «ничего не нашли» — пустая выписка.
    static func decode(_ data: Data) throws -> ParcelExtract {
        let answer = try JSONDecoder().decode(Answer.self, from: data)
        var out = ParcelExtract()
        out.byAI = true
        out.number = answer.number.flatMap { number(in: $0) }
        out.address = answer.address.map(tidy)
        out.area = answer.area.flatMap { $0 > 0 ? $0 : nil }
        out.category = answer.category.map(tidy)
        out.use = answer.use.map(tidy)
        out.systemName = answer.system
        out.take((answer.points ?? []).compactMap(\.value).map { [$0.x, $0.y] })
        return out
    }

    static let system = """
    Ты читаешь выписку из ЕГРН или межевой план земельного участка по фотографии или скану. Верни только то, что видно на листах, \
    ничего не додумывай: не видно — пустая строка или пустой список.
    number — кадастровый номер участка вида 50:12:0101010:123.
    area — площадь участка в квадратных метрах числом, без погрешности.
    category — категория земель; use — вид разрешённого использования, дословно; address — адрес или местоположение.
    system — система координат, как написано («МСК-50, зона 2», «WGS 84»).
    points — таблица характерных точек границы по порядку строк, все строки со всех листов: x — графа X (или широта), y — графа Y \
    (или долгота). Цифры переписывай точно, с дробной частью. Контур в таблице заканчивается повтором первой точки — перепиши и её. \
    Таблицу чужих участков, частей и зон ограничений не бери.
    Имён, фамилий, паспортных данных и прав владельцев не возвращай.
    found — false, если на листах нет сведений об участке.
    """

    static var schema: [String: Any] {
        let text: [String: Any] = ["type": "string"]
        let point: [String: Any] = ["type": "object", "properties": ["x": ["type": "number"], "y": ["type": "number"]], "required": ["x", "y"]]
        let fields: [String: Any] = ["found": ["type": "boolean"], "number": text, "address": text, "area": ["type": "number"], "category": text,
                                     "use": text, "system": text, "points": ["type": "array", "items": point]]
        return ["type": "object", "properties": fields, "required": ["found", "number", "area", "category", "use", "points"]]
    }

    // MARK: В участок

    /// Записать прочитанное: пустое в выписке не стирает того, что человек уже вписал.
    func fill(_ parcel: inout CadastralParcel) {
        if let number { parcel.cadNumber = number }
        if let address { parcel.address = address }
        if let area { parcel.areaDocument = area }
        if let category { parcel.category = category }
        if let use { parcel.permittedUse = use }
        if let plan { parcel.setPlan(ParcelShape.replaced(parcel.layout, by: plan)) }
        parcel.source = "Выписка ЕГРН"
        parcel.fetchedAt = Date()
    }
}
