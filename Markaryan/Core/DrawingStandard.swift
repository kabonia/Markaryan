import Foundation

// MARK: - Стандарты оформления: РФ/СНГ (СПДС), международный/ЕС (ISO), США (NCS/AIA), Китай (GB/T)
// Только Foundation — проверяется тестами на Linux (Tests/Drawings).
//
// РФ: ГОСТ Р 21.101‑2020 (рамка 20/5, основная надпись формы 3 и 6, отметки «0,000», оси без Ё З Й О Х Ц Ч Щ Ъ Ы Ь),
//     ГОСТ 2.301 (форматы), 2.302 (масштабы), 2.303 (линии), 2.304 (шрифт тип Б), 2.306 (штриховки), 2.307 (размеры),
//     ГОСТ 21.501‑2018 (АР), 21.608/21.613/21.210 (ЭОМ), 21.601/21.205 (ВК), 21.602 (ОВ).
// ISO: ISO 5457 (форматы и рамка), ISO 5455 (масштабы), ISO 128 (линии), ISO 129‑1 (размеры), ISO 3098 (шрифт),
//      ISO 7200 (основная надпись), ISO 13567 (слои), ISO 4157 (обозначения помещений).
// США: National CAD Standard v6 / AIA CAD Layer Guidelines (слои A‑WALL…), UDS (номера листов A‑101), ANSI/ARCH форматы,
//      футы‑дюймы с дробями до 1/16″.
// Китай: GB/T 50001‑2017 (рамка, 图签, шрифт 长仿宋, засечки, отметки без «+»), GB/T 50104‑2010 (архитектурные знаки).

enum DrawingStandardKind: String, CaseIterable, Codable, Identifiable {
    case spds, iso, us, gb
    var id: String { rawValue }

    /// Подпись в настройках выгрузки (ключ каталога строк).
    var title: String {
        switch self {
        case .spds: return "РФ и СНГ — СПДС (ГОСТ)"
        case .iso: return "Международный и ЕС — ISO"
        case .us: return "США — NCS/AIA"
        case .gb: return "Китай — GB/T 50001"
        }
    }

    /// Стандарт по стране объекта (код ISO 3166) или языку: РФ и СНГ — СПДС, США — NCS, Китай — GB, остальные — ISO.
    static func automatic(countryCode: String?, language: String) -> DrawingStandardKind {
        let cis: Set<String> = ["RU", "BY", "KZ", "KG", "AM", "UZ", "TJ", "AZ", "MD"]
        if let c = countryCode?.uppercased(), !c.isEmpty {
            if cis.contains(c) { return .spds }
            if c == "US" { return .us }
            if c == "CN" { return .gb }
            return .iso
        }
        let lang = language.lowercased()
        if lang.hasPrefix("ru") { return .spds }
        if lang.hasPrefix("zh") { return .gb }
        if lang == "en-us" || lang == "en_us" { return .us }
        return .iso
    }
}

/// Язык надписей на листах (не языка интерфейса — у американского листа английский, у китайского — китайский).
enum DrawingLanguage: String, CaseIterable { case ru, en, es, zh }

struct DrawingStandard {
    let kind: DrawingStandardKind
    let language: DrawingLanguage

    init(_ kind: DrawingStandardKind, language: DrawingLanguage? = nil) {
        self.kind = kind
        switch kind {
        case .spds: self.language = .ru
        case .us: self.language = .en
        case .gb: self.language = .zh
        case .iso: self.language = language.map { $0 == .ru || $0 == .zh ? .en : $0 } ?? .en
        }
    }

    var imperial: Bool { kind == .us }

    // MARK: Шрифт (ГОСТ 2.304 / ISO 3098 / GB/T 50001)

    /// Ряд высот шрифта, мм.
    var textHeights: [Double] {
        switch kind {
        case .spds, .iso: return [2.5, 3.5, 5, 7, 10, 14]
        case .us: return [2.5, 3.2, 4.8, 6.4, 9.5, 12.7]      // 3/32″ ≈ 2,4 мм — минимум NCS; 1/8″, 3/16″, 1/4″, 3/8″, 1/2″
        case .gb: return [3.5, 5, 7, 10, 14, 20]
        }
    }
    /// Высоты по назначению: мелкий (размеры, таблицы), обычный, подписи помещений, заголовки видов, крупный.
    var hSmall: Double { kind == .gb ? 3.5 : kind == .us ? 2.5 : 2.5 }
    var hNormal: Double { kind == .gb ? 3.5 : kind == .us ? 3.2 : 3.5 }
    var hLabel: Double { kind == .gb ? 5 : kind == .us ? 3.2 : 3.5 }
    var hTitle: Double { kind == .gb ? 7 : kind == .us ? 4.8 : 5 }
    var hLarge: Double { kind == .gb ? 10 : kind == .us ? 6.4 : 7 }

    /// Наклон букв: ГОСТ 2.304 тип Б с наклоном 75° (на 15° вправо) — как в отечественной практике; ISO и США — прямой.
    var slant: Double { kind == .spds ? 15 : 0 }
    /// США — только прописные (обычай чертежей NCS).
    var uppercase: Bool { kind == .us }
    /// Длинный шрифт 长仿宋 у иероглифов: ширина ≈ 0,7 высоты (GB/T 50001, 4.0.4).
    var cjkWidthFactor: Double { 0.7 }

    func caps(_ s: String) -> String { uppercase ? s.uppercased() : s }

    // MARK: Линии (ГОСТ 2.303 / ISO 128‑2 / NCS / GB/T 50001)

    /// Основная толстая s, средняя, тонкая (s/3…s/2), очень тонкая — мм.
    var thick: Double { kind == .us ? 0.5 : kind == .gb ? 0.7 : 0.6 }
    var medium: Double { kind == .us ? 0.35 : kind == .gb ? 0.35 : 0.35 }
    var thin: Double { kind == .us ? 0.18 : kind == .gb ? 0.18 : 0.2 }
    var hair: Double { 0.13 }

    func width(_ pen: DPen) -> Double {
        switch pen {
        case .thick: return thick
        case .medium: return medium
        case .thin: return thin
        case .hair: return hair
        case .mm(let v): return v
        }
    }

    // MARK: Размеры (ГОСТ 2.307 и ГОСТ Р 21.101 / ISO 129‑1 / NCS / GB/T 50001)

    struct DimStyle {
        /// Засечка: длина по диагонали, мм (ГОСТ Р 21.101: 2–4 мм под 45°; GB: 2–3 мм; США: architectural tick).
        var tick: Double
        /// Вылет выносной линии за размерную, мм.
        var extBeyond: Double
        /// Зазор от объекта до выносной линии, мм.
        var extOffset: Double
        /// Выход размерной линии за крайние выносные, мм (при засечках).
        var lineBeyond: Double
        /// Текст над линией: высота и зазор.
        var textHeight: Double
        var textGap: Double
        /// От контура до первой размерной линии и между цепочками, мм бумаги.
        var firstOffset: Double
        var chainStep: Double
    }

    var dim: DimStyle {
        switch kind {
        case .spds: return DimStyle(tick: 3, extBeyond: 2, extOffset: 1.5, lineBeyond: 2, textHeight: 2.5, textGap: 0.8, firstOffset: 10, chainStep: 10)
        case .iso: return DimStyle(tick: 3, extBeyond: 2, extOffset: 1.5, lineBeyond: 2, textHeight: 2.5, textGap: 0.8, firstOffset: 10, chainStep: 10)
        case .us: return DimStyle(tick: 2.5, extBeyond: 1.6, extOffset: 1.6, lineBeyond: 1.6, textHeight: 2.5, textGap: 0.8, firstOffset: 10, chainStep: 10)
        case .gb: return DimStyle(tick: 2.5, extBeyond: 2.5, extOffset: 2, lineBeyond: 2.5, textHeight: 3.5, textGap: 0.8, firstOffset: 10, chainStep: 12)
        }
    }

    // MARK: Оси

    /// Кружок оси, мм (ГОСТ Р 21.101: 6–12; GB/T 50001: 8–10; NCS: ½″ ≈ 12,7).
    var axisBubble: Double { kind == .us ? 11 : kind == .gb ? 9 : 9 }

    /// Буквенные оси (снизу вверх). РФ — без Ё З Й О Х Ц Ч Щ Ъ Ы Ь; ISO, США, КНР — латиница без I, O (КНР — и без Z).
    var axisLetters: [String] {
        switch kind {
        case .spds:
            return ["А", "Б", "В", "Г", "Д", "Е", "Ж", "И", "К", "Л", "М", "Н", "П", "Р", "С", "Т", "У", "Ф", "Ш", "Э", "Ю", "Я"]
        case .gb:
            return "ABCDEFGHJKLMNPQRSTUVWXY".map(String.init)
        case .iso, .us:
            return "ABCDEFGHJKLMNPQRSTUVWXYZ".map(String.init)
        }
    }

    /// Буквенная ось номер `index` (0…): когда букв не хватает — сдвоенные (АА, ББ…), как велит ГОСТ Р 21.101.
    func axisLetter(_ index: Int) -> String {
        let list = axisLetters
        if index < list.count { return list[index] }
        let k = index - list.count
        let letter = list[k % list.count]
        return String(repeating: letter, count: 2 + k / list.count)
    }

    // MARK: Числа

    var decimalComma: Bool { kind == .spds || (kind == .iso && language == .es) }

    func decimal(_ value: Double, _ digits: Int) -> String {
        var s = String(format: "%.\(digits)f", value)
        if s.hasPrefix("-") { s = "\u{2212}" + s.dropFirst() }
        if s == "\u{2212}" + String(format: "%.\(digits)f", 0.0) { s = String(s.dropFirst()) }
        return decimalComma ? s.replacingOccurrences(of: ".", with: ",") : s
    }

    /// Линейный размер на чертеже: мм целым числом без единиц (ГОСТ 2.307, ISO 129‑1, GB) или футы‑дюймы (США).
    func length(_ mm: Double) -> String {
        if imperial { return Self.feetInches(mm) }
        return String(Int(mm.rounded()))
    }

    /// 3962,4 мм → «13'-0"»; дроби до 1/16″, нули дюймов пишутся («10'-0"»).
    static func feetInches(_ mm: Double, denominator: Int = 16) -> String {
        let negative = mm < 0
        let units: Double = abs(mm) / 25.4 * Double(denominator)
        let totalUnits = Int(units.rounded())
        let feet = totalUnits / (12 * denominator)
        let restUnits = totalUnits % (12 * denominator)
        let inches = restUnits / denominator
        var frac = restUnits % denominator
        var den = denominator
        while frac > 0 && frac % 2 == 0 { frac /= 2; den /= 2 }
        let inchText = frac == 0 ? "\(inches)" : (inches == 0 ? "\(frac)/\(den)" : "\(inches) \(frac)/\(den)")
        let body = feet > 0 ? "\(feet)'-\(inchText)\"" : "\(inchText)\""
        return (negative ? "\u{2212}" : "") + body
    }

    /// Отметка уровня (м от ±0,000): РФ «0,000», «+3,000», «−0,450»; ISO «±0.000», «+3.000»; КНР «±0.000», «3.000», «-0.450»;
    /// США «EL. 10'-0"».
    func level(_ meters: Double) -> String {
        let v = (meters * 1000).rounded() / 1000
        switch kind {
        case .us:
            return "EL. " + (abs(v) < 0.0005 ? "0'-0\"" : Self.feetInches(v * 1000))
        case .spds:
            if abs(v) < 0.0005 { return decimal(0, 3) }          // ГОСТ Р 21.101‑2020: нулевая отметка — без знака
            return (v > 0 ? "+" : "") + decimal(v, 3)
        case .iso:
            if abs(v) < 0.0005 { return "±" + decimal(0, 3) }
            return (v > 0 ? "+" : "") + decimal(v, 3)
        case .gb:
            if abs(v) < 0.0005 { return "±0.000" }
            return v > 0 ? String(format: "%.3f", v) : "-" + String(format: "%.3f", -v)
        }
    }

    /// Площадь: РФ «18,45», ISO «18.45 m²», США «199 SF», КНР «18.45».
    func area(_ m2: Double, unit: Bool = false) -> String {
        if imperial { return "\(Int((m2 * 10.7639).rounded())) SF" }
        let s = decimal(m2, 2)
        return unit ? s + (kind == .gb ? "㎡" : " m²") : s
    }

    /// Масштаб: «М 1:100» (ГОСТ 2.302 — в основной надписи без «М», у изображения — «М 1:100»), «1:100», «1/4" = 1'-0"».
    func scaleLabel(_ n: Double) -> String {
        if imperial, let us = Self.usScales.first(where: { abs($0.ratio - n) < 0.5 }) { return us.label }
        switch kind {
        case .spds: return "М 1:\(Int(n))"
        case .gb: return "1:\(Int(n))"
        default: return "1:\(Int(n))"
        }
    }

    /// Ряд масштабов для планов, разрезов, фасадов: ГОСТ 2.302 / ISO 5455 / GB — 1:20…1:200; США — архитектурные.
    var scales: [Double] {
        if imperial { return Self.usScales.map(\.ratio) }
        return [20, 25, 50, 75, 100, 150, 200]
    }

    static let usScales: [(ratio: Double, label: String)] = [
        (12, "1\" = 1'-0\""), (16, "3/4\" = 1'-0\""), (24, "1/2\" = 1'-0\""), (32, "3/8\" = 1'-0\""),
        (48, "1/4\" = 1'-0\""), (64, "3/16\" = 1'-0\""), (96, "1/8\" = 1'-0\""), (192, "1/16\" = 1'-0\"")
    ]

    /// Самый крупный масштаб ряда, при котором `size` (мм натуры) входит в `box` (мм бумаги).
    func scale(fitting size: (Double, Double), into box: (Double, Double), preferred: [Double]? = nil) -> Double {
        let list = preferred ?? scales
        return list.first { size.0 / $0 <= box.0 && size.1 / $0 <= box.1 } ?? (list.last ?? 200) * 2
    }

    // MARK: Форматы и рамка

    /// Основной формат комплекта.
    var paper: DPaper { kind == .us ? .ansiB : .a3 }
    /// Крупный формат для большого дома.
    var bigPaper: DPaper { kind == .us ? .archD : .a2 }

    /// Поля рамки: левое, нижнее, правое, верхнее (ГОСТ 2.301/Р 21.101: 20/5/5/5; ISO 5457: 20 слева, 10 (A3: 10) остальные;
    /// GB/T 50001: a = 25 у подшивки, c = 5 у A3/A4 и 10 у A2…A0; США — 12,7 со всех сторон).
    func margins(_ paper: DPaper) -> (left: Double, bottom: Double, right: Double, top: Double) {
        switch kind {
        case .spds: return (20, 5, 5, 5)
        case .iso: return (20, 10, 10, 10)
        case .us: return (12.7, 12.7, 12.7, 12.7)
        case .gb:
            let c: Double = paper.width >= 594 ? 10 : 5
            return (25, c, c, c)
        }
    }

    func frame(_ paper: DPaper) -> DRect {
        let m = margins(paper)
        return DRect(minX: m.left, minY: m.bottom, maxX: paper.width - m.right, maxY: paper.height - m.top)
    }

    // MARK: Слои (ISO 13567 / AIA NCS / СПДС‑практика / GB)

    struct LayerStyle {
        var name: String
        /// Цвет AutoCAD (ACI).
        var color: Int
        var weight: Double
        var type: DLineType
        var plot = true
    }

    func layer(_ l: DLayer) -> LayerStyle {
        let (ru, us, aci, pen, type) = Self.layerTable[l] ?? ("0", "0", 7, DPen.thin, DLineType.continuous)
        let name: String
        switch kind {
        case .spds: name = ru
        case .us: name = us
        case .iso: name = Self.isoName(us)
        case .gb: name = Self.gbName(us)
        }
        return LayerStyle(name: name, color: aci, weight: width(pen), type: type, plot: l != .viewport)
    }

    /// ISO 13567: агент (A — архитектор, E — электрика, P — сантехника, M — ОВ), элемент по SfB‑подобному коду, представление.
    private static func isoName(_ aia: String) -> String {
        let parts = aia.split(separator: "-").map(String.init)
        guard parts.count >= 2 else { return aia }
        return parts.joined(separator: "_")
    }

    private static func gbName(_ aia: String) -> String {
        let map = ["A-WALL": "WALL", "A-WALL-PATT": "WALL-HATCH", "A-DOOR": "DOOR", "A-GLAZ": "WINDOW", "A-ANNO-DIMS": "DIM",
                   "A-ANNO-TEXT": "TEXT", "S-GRID": "AXIS", "S-GRID-IDEN": "AXIS-TEXT", "A-FURN": "FURN", "A-FLOR-LEVL": "LEVEL"]
        return map[aia] ?? aia
    }

    /// Роль → (имя РФ, имя AIA/NCS, цвет ACI, перо, тип линии).
    private static let layerTable: [DLayer: (String, String, Int, DPen, DLineType)] = [
        .frame: ("Рамка", "G-ANNO-TTLB", 7, .thick, .continuous),
        .titleBlock: ("Штамп", "G-ANNO-TTLB-TEXT", 7, .thin, .continuous),
        .table: ("Таблицы", "G-ANNO-SCHD", 7, .thin, .continuous),
        .viewTitle: ("Названия видов", "A-ANNO-TITL", 7, .thin, .continuous),
        .note: ("Примечания", "A-ANNO-NOTE", 7, .thin, .continuous),
        .axis: ("Оси", "S-GRID", 1, .thin, .dashDot),
        .axisBubble: ("Оси-марки", "S-GRID-IDEN", 1, .thin, .continuous),
        .dimension: ("Размеры", "A-ANNO-DIMS", 3, .thin, .continuous),
        .level: ("Отметки", "A-ANNO-LEVL", 3, .thin, .continuous),
        .text: ("Текст", "A-ANNO-TEXT", 7, .thin, .continuous),
        .mark: ("Марки", "A-ANNO-SYMB", 3, .thin, .continuous),
        .roomTag: ("Помещения", "A-AREA-IDEN", 2, .thin, .continuous),
        .symbolText: ("Подписи знаков", "A-ANNO-SYMB-TEXT", 7, .thin, .continuous),
        .wall: ("Стены", "A-WALL", 7, .thick, .continuous),
        .wallHatch: ("Стены-штриховка", "A-WALL-PATT", 8, .hair, .continuous),
        .wallNew: ("Перегородки-монтаж", "A-WALL-NEWW", 5, .thick, .continuous),
        .wallDemolish: ("Перегородки-демонтаж", "A-WALL-DEMO", 1, .medium, .dashed),
        .partition: ("Перегородки", "A-WALL-PRHT", 7, .medium, .continuous),
        .column: ("Колонны", "A-COLS", 7, .thick, .continuous),
        .slab: ("Перекрытия", "A-FLOR-SLAB", 7, .thick, .continuous),
        .door: ("Двери", "A-DOOR", 4, .thin, .continuous),
        .window: ("Окна", "A-GLAZ", 4, .thin, .continuous),
        .opening: ("Проёмы", "A-WALL-OPNG", 4, .thin, .continuous),
        .stair: ("Лестницы", "A-FLOR-STRS", 6, .thin, .continuous),
        .railing: ("Ограждения", "A-FLOR-HRAL", 6, .thin, .continuous),
        .furniture: ("Мебель", "A-FURN", 30, .thin, .continuous),
        .kitchen: ("Кухня", "A-FLOR-CASE", 30, .thin, .continuous),
        .sanitary: ("Сантехприборы", "P-FIXT", 4, .thin, .continuous),
        .equipment: ("Оборудование", "A-EQPM", 30, .thin, .continuous),
        .floorFinish: ("Полы", "A-FLOR-PATT", 8, .hair, .continuous),
        .floorTile: ("Плитка-пол", "A-FLOR-TILE", 8, .hair, .continuous),
        .wallTile: ("Плитка-стены", "A-WALL-TILE", 8, .hair, .continuous),
        .ceiling: ("Потолки", "A-CLNG", 6, .thin, .continuous),
        .ceilingGrid: ("Потолки-сетка", "A-CLNG-GRID", 8, .hair, .continuous),
        .roof: ("Кровля", "A-ROOF", 2, .medium, .continuous),
        .roofLine: ("Кровля-линии", "A-ROOF-OTLN", 2, .thin, .continuous),
        .gutter: ("Водосток", "A-ROOF-GUTR", 5, .thin, .continuous),
        .facade: ("Фасады", "A-ELEV", 7, .medium, .continuous),
        .facadeOpening: ("Фасады-проёмы", "A-ELEV-OPNG", 4, .thin, .continuous),
        .ground: ("Земля", "A-ELEV-GRND", 7, .thick, .continuous),
        .groundHatch: ("Земля-штриховка", "A-ELEV-GRND-PATT", 8, .hair, .continuous),
        .sectionCut: ("Разрез-сечение", "A-SECT-MCUT", 7, .thick, .continuous),
        .beyond: ("Разрез-за плоскостью", "A-SECT-MBND", 7, .thin, .continuous),
        .hidden: ("Невидимые", "A-ANNO-HIDD", 8, .thin, .dashed),
        .lighting: ("ЭО-светильники", "E-LITE", 2, .thin, .continuous),
        .lightingWire: ("ЭО-сети", "E-LITE-CIRC", 2, .medium, .continuous),
        .power: ("ЭМ-розетки", "E-POWR", 1, .thin, .continuous),
        .powerWire: ("ЭМ-сети", "E-POWR-CIRC", 1, .medium, .continuous),
        .switchDevice: ("ЭО-выключатели", "E-LITE-SWCH", 2, .thin, .continuous),
        .lowVoltage: ("СС-слаботочка", "T-COMM", 6, .thin, .continuous),
        .lowVoltageWire: ("СС-сети", "T-COMM-CABL", 6, .medium, .dashed),
        .panel: ("ЭМ-щиты", "E-POWR-PANL", 1, .medium, .continuous),
        .earthing: ("ЭМ-заземление", "E-GRND", 3, .thin, .dashDot),
        .waterCold: ("В1-водопровод", "P-DOMW-CPIP", 5, .medium, .continuous),
        .waterHot: ("Т3-горячая вода", "P-DOMW-HPIP", 1, .medium, .continuous),
        .waterHotReturn: ("Т4-циркуляция", "P-DOMW-RPIP", 6, .medium, .dashed),
        .sewer: ("К1-канализация", "P-SANR-PIPE", 32, .medium, .continuous),
        .rainDrain: ("К2-водосток", "P-STRM-PIPE", 4, .medium, .continuous),
        .plumbingFixture: ("ВК-приборы", "P-SANR-FIXT", 4, .thin, .continuous),
        .riser: ("ВК-стояки", "P-SANR-RISR", 32, .medium, .continuous),
        .heating: ("Т1-отопление подача", "M-HOTW-PIPE", 1, .medium, .continuous),
        .heatingReturn: ("Т2-отопление обратка", "M-HOTW-RPIP", 5, .medium, .dashed),
        .heatingFloor: ("ОВ-тёплый пол", "M-HOTW-FLOR", 1, .thin, .continuous),
        .ventilation: ("ОВ-вентиляция", "M-HVAC-DUCT", 4, .medium, .continuous),
        .radiator: ("ОВ-приборы", "M-HOTW-EQPM", 1, .thin, .continuous),
        .viewport: ("Видовые экраны", "G-ANNO-NPLT", 8, .hair, .continuous)
    ]

    // MARK: Шифры и номера листов

    /// Марка раздела: РФ — АР, ЭОМ, ВК, ОВ; США/ISO — A, E, P, M; КНР — 建施, 电施, 水施, 暖施.
    func sectionCode(_ section: String) -> String {
        switch kind {
        case .spds: return ["AR": "АР", "EOM": "ЭОМ", "VK": "ВК", "OV": "ОВ", "IZ": "ОЗ"][section] ?? section
        case .gb: return ["AR": "建施", "EOM": "电施", "VK": "水施", "OV": "暖施", "IZ": "建施"][section] ?? section
        default: return ["AR": "A", "EOM": "E", "VK": "P", "OV": "M", "IZ": "A"][section] ?? section
        }
    }

    /// Серия листа по UDS (США): 0 — общие данные и нормы, 1 — планы, 2 — фасады, 3 — разрезы, 4 — развёртки и узлы,
    /// 6 — ведомости, спецификации и схемы.
    func sheetSeries(_ sheetKind: String) -> Int {
        let base = ["eom-", "vk-", "ov-"].first { sheetKind.hasPrefix($0) }.map { String(sheetKind.dropFirst($0.count)) } ?? sheetKind
        switch base {
        case "general", "norms": return 0
        case "plan", "ceiling", "floor", "furniture", "roof", "demo", "survey", "mount", "power", "light", "low": return 1
        case "facade": return 2
        case "section": return 3
        case "interior", "tile", "kitchen", "elevation": return 4
        case "schedule", "finish", "openings", "spec", "scheme", "diagram", "axon", "riser": return 6
        default: return 1
        }
    }

    /// Обозначение листа: РФ — номер листа внутри марки; США — A‑101 (UDS: тип листа + номер); ISO — A‑01; КНР — 建施‑01.
    func sheetCode(section: String, kind sheetKind: String, sequence: Int, number: Int) -> String {
        let code = sectionCode(section)
        switch kind {
        case .spds: return "\(number)"
        case .us: return "\(code)-\(sheetSeries(sheetKind))\(String(format: "%02d", sequence))"
        case .iso: return "\(code)-\(String(format: "%02d", number))"
        case .gb: return "\(code)-\(String(format: "%02d", number))"
        }
    }
}
