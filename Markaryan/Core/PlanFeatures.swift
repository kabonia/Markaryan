import Foundation

// MARK: - Детали помещения: выступы, короба, балки, арки, ступени, рейки и прочие мелочи
// Скан (сетка лидара) и разбор кадров скана ИИ находят то, чего RoomPlan не видит: короба и выступы у стен,
// балки и поперечины под потолком, уровни потолка, арки, ступени и подиумы, ниши, карнизы, плинтусы, профили,
// трубы, радиаторы, точки света. Каждая деталь — запись `PlanFeature` в `FloorPlan.features`.
// Только Foundation — проверяется тестами (Tests/Scan).

struct PlanFeature: Codable, Identifiable, Hashable {
    /// Что это за деталь. Неизвестное значение из будущих версий читается как `.other`.
    enum Kind: String, Codable, CaseIterable {
        // Стены
        case box            // короб у стены (от пола до потолка или до низа другого короба)
        case protrusion     // выступ стены
        case ledge          // полка/уступ на высоте (выступ не до потолка, сверху горизонталь)
        case niche          // ниша в стене
        case pilasterTrim   // обрамление/наличник выступа
        // Потолок
        case beam           // балка под потолком
        case crossbar       // поперечина/ригель от стены до стены
        case ceilingLevel   // перепад уровня потолка
        case ceilingBox     // короб на потолке
        case slopedCeiling  // скат потолка (мансарда), скос под лестницей
        case cornice        // потолочный плинтус/карниз/молдинг у потолка
        // Проёмы
        case arch           // арка (скруглённый верх проёма)
        case transom        // фрамуга/узкое окно над мебелью или дверью
        case windowSill     // подоконник
        // Пол
        case step           // ступень, перепад пола
        case podium         // подиум
        case threshold      // порог, стык покрытий
        case skirting       // плинтус
        // Отделка
        case molding        // молдинг на стене
        case rail           // рейка, профиль панелей
        case cornerProfile  // уголок, угловой профиль
        case panelJoint     // стык панелей, раскладка
        case tileLedge      // уступ/полка в плитке, фартук
        // Инженерия
        case pipe           // труба
        case riser          // стояк
        case radiator       // радиатор
        case radiatorBox    // короб/экран радиатора
        case vent           // вентрешётка, вытяжка
        case socket         // розетка
        case lightSwitch    // выключатель
        case spotlight      // точечный светильник
        case lamp           // люстра, бра
        case curtainRail    // карниз для штор
        case other

        init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = Kind(rawValue: raw) ?? .other
        }
    }

    /// Группа для списка «Детали помещения».
    enum Group: String, CaseIterable {
        case walls, ceiling, openings, floor, trim, engineering, other
    }

    /// Откуда взялась: сетка лидара, разбор кадров скана ИИ или добавил человек.
    enum Source: String, Codable {
        case lidar, photo, manual
        init(from decoder: Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = Source(rawValue: raw) ?? .manual
        }
    }

    var id = UUID()
    var kind: Kind
    /// Своё название («Короб под стояк», «Арка в кухню»); нет — берётся название вида.
    var title: String?
    /// Номер стены по `PlanWalls.numbered` (с 1); nil — не у стены (балка, подиум, точка на потолке).
    var wall: Int?
    /// Где на плане: центр детали в координатах комнаты (метры), если известен.
    var center: PlanPoint?
    /// Поворот детали на плане (радианы, как у PlanColumn).
    var rotation: Double = 0
    /// Размеры, метры, в осях детали (ось x — по `rotation`: вдоль стены у деталей стен, вдоль балки у балок и коробов
    /// потолка, вдоль плинтуса и карниза у погонных). width — по оси x, depth — по оси y (выступ от стены, глубина ниши,
    /// ширина балки поперёк, толщина карниза), height — по вертикали (у балки и короба потолка — на сколько опущены,
    /// у арки — подъём над пятой, у ступени — её высота), length — погонная длина линейных деталей (плинтус, карниз,
    /// рейка, балка, короб потолка: = width), у вертикальных реек, уголков и стыков — их длина по вертикали.
    var width: Double?
    var depth: Double?
    var height: Double?
    var length: Double?
    /// Низ детали от пола, метры (у балки — низ балки, у полки — её верх считается bottom + height).
    var bottom: Double?
    /// Сколько штук (точки света, розетки, уголки); по умолчанию 1.
    var count: Int = 1
    var source: Source = .manual
    /// Уверенность находки 0…1 (для lidar/photo).
    var confidence: Double = 1
    /// Размер или само наличие стоит проверить глазами/рулеткой.
    var needsCheck = false
    /// Человек подтвердил находку.
    var confirmed = false
    var note: String?
    /// Проём плана (`PlanSegment.id`), к которому относится деталь: дверь или проём у арки, окно у фрамуги.
    var opening: UUID?
    /// Форма, если она не прямоугольная: у арки — полуциркульная, эллиптическая, лучковая, «романтика», трапеция,
    /// полуарка; у короба в углу — скошенный (треугольный на плане). nil — обычная (у арки — по подъёму).
    var shape: Shape?
    /// Радиус скругления углов «романтики», размер скоса трапеции, вынос скругления полуарки, м.
    var radius: Double?

    /// Форма детали. Неизвестное значение из будущих версий читается как nil (обычная форма).
    enum Shape: String, Codable, CaseIterable {
        case semicircle     // полуциркульная арка (подъём = половина ширины)
        case ellipse        // эллиптическая (подъём меньше или больше половины ширины, касается откосов)
        case segmental      // лучковая (дуга окружности, входит в откосы под углом)
        case romance        // «романтика»: прямой верх, скруглённые углы
        case trapezoid      // трапеция: прямой верх, скошенные углы
        case halfArchStart  // полуарка: скругление у начала стены (по номеру стены — слева)
        case halfArchEnd    // полуарка: скругление у конца стены
        case bevel          // скошенный короб в углу: треугольник на плане, прямой угол — у начала (−x, у стены −y);
                            // катеты — width (по стене детали) и depth (по соседней стене)
        case bevelEnd       // то же, прямой угол — у конца (+x)

        var isBevel: Bool { self == .bevel || self == .bevelEnd }
    }

    init(id: UUID = UUID(), kind: Kind, title: String? = nil, wall: Int? = nil, center: PlanPoint? = nil, rotation: Double = 0,
         width: Double? = nil, depth: Double? = nil, height: Double? = nil, length: Double? = nil, bottom: Double? = nil,
         count: Int = 1, source: Source = .manual, confidence: Double = 1, needsCheck: Bool = false, confirmed: Bool = false,
         note: String? = nil, opening: UUID? = nil, shape: Shape? = nil, radius: Double? = nil) {
        self.id = id
        self.kind = kind
        self.title = title
        self.wall = wall
        self.center = center
        self.rotation = rotation
        self.width = width
        self.depth = depth
        self.height = height
        self.length = length
        self.bottom = bottom
        self.count = max(1, count)
        self.source = source
        self.confidence = min(1, max(0, confidence))
        self.needsCheck = needsCheck
        self.confirmed = confirmed
        self.note = note
        self.opening = opening
        self.shape = shape
        self.radius = radius
    }

    /// Мягкое чтение: всё, кроме вида, необязательно.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        kind = (try? c.decodeIfPresent(Kind.self, forKey: .kind)) ?? .other
        title = try? c.decodeIfPresent(String.self, forKey: .title)
        wall = try? c.decodeIfPresent(Int.self, forKey: .wall)
        center = try? c.decodeIfPresent(PlanPoint.self, forKey: .center)
        rotation = (try? c.decodeIfPresent(Double.self, forKey: .rotation)) ?? 0
        width = try? c.decodeIfPresent(Double.self, forKey: .width)
        depth = try? c.decodeIfPresent(Double.self, forKey: .depth)
        height = try? c.decodeIfPresent(Double.self, forKey: .height)
        length = try? c.decodeIfPresent(Double.self, forKey: .length)
        bottom = try? c.decodeIfPresent(Double.self, forKey: .bottom)
        count = max(1, (try? c.decodeIfPresent(Int.self, forKey: .count)) ?? 1)
        source = (try? c.decodeIfPresent(Source.self, forKey: .source)) ?? .manual
        confidence = min(1, max(0, (try? c.decodeIfPresent(Double.self, forKey: .confidence)) ?? 1))
        needsCheck = (try? c.decodeIfPresent(Bool.self, forKey: .needsCheck)) ?? false
        confirmed = (try? c.decodeIfPresent(Bool.self, forKey: .confirmed)) ?? false
        note = try? c.decodeIfPresent(String.self, forKey: .note)
        opening = try? c.decodeIfPresent(UUID.self, forKey: .opening)
        shape = (try? c.decodeIfPresent(String.self, forKey: .shape)).flatMap { Shape(rawValue: $0) }
        radius = try? c.decodeIfPresent(Double.self, forKey: .radius)
    }

    /// Та же деталь в других координатах плана (поворот/сдвиг/масштаб плана): точка через `map`,
    /// размеры по плану (width, depth, length) умножаются на `scale`, поворот плана добавляется к `rotation`;
    /// высоты, стена и проём (`opening`) — как были.
    func mapped(_ map: (PlanPoint) -> PlanPoint, scale: Double = 1, turn: Double = 0) -> PlanFeature {
        var f = self
        f.center = center.map(map)
        f.rotation = rotation + turn
        if scale != 1 {
            f.width = width.map { $0 * scale }
            f.depth = depth.map { $0 * scale }
            f.length = length.map { $0 * scale }
            f.radius = radius.map { $0 * scale }
        }
        return f
    }
}

// MARK: - Тексты: перевод, числа, русские формы

/// Перевод русского ключа каталога строк — то же, что `.tr` (Core/L10n.swift тянет SwiftUI и не собирается в тестах
/// на Linux): Localizable.xcstrings приложения, а где его нет (тесты) — сам ключ.
enum FeatureText {
    static var localize: (String) -> String = { Bundle.main.localizedString(forKey: $0, value: $0, table: nil) }
    /// Десятичная запятая («3,2 м») — русский и испанский; иначе точка.
    static var decimalComma: Bool = {
        let code = Bundle.main.preferredLocalizations.first ?? "ru"
        return code.hasPrefix("ru") || code.hasPrefix("es")
    }()

    static func tr(_ key: String) -> String { localize(key) }

    /// Американские единицы (футы, дюймы): приложение ставит по выбору «м / ft» (`Units.imperial`); в Core и тестах —
    /// метрические.
    static var imperial: () -> Bool = { false }

    /// Малый размер (неровность, завал, просвет): «4 мм» или «0.16″».
    static func fine(_ meters: Double) -> String {
        guard imperial() else { return "\(Int((abs(meters) * 1000).rounded())) " + tr("мм") }
        guard meters.isFinite, abs(meters) < 1_000 else { return "?" }
        let inches = abs(meters) / 0.0254
        let text = String(format: inches < 1 ? "%.2f" : "%.1f", inches)
        return (decimalComma ? text.replacingOccurrences(of: ".", with: ",") : text) + "″"
    }

    /// Длина: «2,7 м» или «8′ 10″».
    static func span(_ meters: Double) -> String {
        guard imperial() else { return m(meters) + " " + tr("м") }
        guard meters.isFinite, abs(meters) < 100_000 else { return "?" }
        let inches = Int((abs(meters) / 0.0254).rounded())
        return inches >= 12 ? "\(inches / 12)′ \(inches % 12)″" : "\(inches)″"
    }

    /// Перевод шаблона и подстановка «%@» по порядку (без String(format:): неверный перевод не уронит приложение).
    static func fill(_ key: String, _ args: String...) -> String {
        let parts = tr(key).components(separatedBy: "%@")
        var out = parts[0]
        for index in 1..<max(1, parts.count) { out += (index - 1 < args.count ? args[index - 1] : "") + parts[index] }
        return out
    }

    /// Целые сантиметры: «30».
    static func cm(_ meters: Double) -> String {
        guard meters.isFinite, abs(meters) < 100_000 else { return "?" }
        return "\(Int((meters * 100).rounded()))"
    }

    /// Метры до десятых, без «,0»: «14», «3,2».
    static func m(_ meters: Double) -> String {
        guard meters.isFinite, abs(meters) < 1_000_000 else { return "?" }
        let tenths = Int((abs(meters) * 10).rounded())
        let sign = meters < 0 && tenths > 0 ? "−" : ""
        if tenths % 10 == 0 { return sign + "\(tenths / 10)" }
        return sign + "\(tenths / 10)" + (decimalComma ? "," : ".") + "\(tenths % 10)"
    }

    /// «1 короб, 2 короба, 5 коробов» по-русски; в переводе (форма «один» переведена) — 1 → «один», иначе перевод
    /// формы «2» (у переводов две формы: «box» — «boxes»).
    static func plural(_ n: Int, _ forms: PlanFeature.Kind.Forms) -> String {
        guard localize(forms.one) == forms.one else { return tr(n == 1 ? forms.one : forms.few) }
        let a = abs(n) % 100, b = abs(n) % 10
        if b == 1 && a != 11 { return forms.one }
        if (2...4).contains(b) && !(12...14).contains(a) { return forms.few }
        return forms.many
    }
}

// MARK: - Вид детали: название, группа, значок

extension PlanFeature.Kind {
    /// Русские формы для счёта: «короб» — «2 короба» — «5 коробов»; «один» и «2» — ключи каталога строк (в переводе — «box», «boxes»).
    struct Forms {
        let one: String
        let few: String
        let many: String
    }

    /// Название по-русски — ключ каталога строк (на экране — `PlanFeature.displayTitle`; в чертежах — как есть).
    var title: String {
        switch self {
        case .box: return "Короб"
        case .protrusion: return "Выступ стены"
        case .ledge: return "Уступ у стены"
        case .niche: return "Ниша"
        case .pilasterTrim: return "Обрамление выступа"
        case .beam: return "Балка"
        case .crossbar: return "Поперечина"
        case .ceilingLevel: return "Перепад потолка"
        case .ceilingBox: return "Короб на потолке"
        case .slopedCeiling: return "Скат потолка"
        case .cornice: return "Потолочный плинтус"
        case .arch: return "Арка"
        case .transom: return "Фрамуга"
        case .windowSill: return "Подоконник"
        case .step: return "Ступень"
        case .podium: return "Подиум"
        case .threshold: return "Порог"
        case .skirting: return "Плинтус"
        case .molding: return "Молдинг"
        case .rail: return "Рейка"
        case .cornerProfile: return "Угловой профиль"
        case .panelJoint: return "Стык панелей"
        case .tileLedge: return "Уступ в плитке"
        case .pipe: return "Труба"
        case .riser: return "Стояк"
        case .radiator: return "Радиатор"
        case .radiatorBox: return "Короб радиатора"
        case .vent: return "Вентрешётка"
        case .socket: return "Розетка"
        case .lightSwitch: return "Выключатель"
        case .spotlight: return "Точечный светильник"
        case .lamp: return "Светильник"
        case .curtainRail: return "Карниз для штор"
        case .other: return "Деталь"
        }
    }

    var forms: Forms {
        switch self {
        case .box: return Forms(one: "короб", few: "короба", many: "коробов")
        case .protrusion: return Forms(one: "выступ стены", few: "выступа стены", many: "выступов стены")
        case .ledge: return Forms(one: "уступ у стены", few: "уступа у стены", many: "уступов у стены")
        case .niche: return Forms(one: "ниша", few: "ниши", many: "ниш")
        case .pilasterTrim: return Forms(one: "обрамление выступа", few: "обрамления выступа", many: "обрамлений выступа")
        case .beam: return Forms(one: "балка", few: "балки", many: "балок")
        case .crossbar: return Forms(one: "поперечина", few: "поперечины", many: "поперечин")
        case .ceilingLevel: return Forms(one: "перепад потолка", few: "перепада потолка", many: "перепадов потолка")
        case .ceilingBox: return Forms(one: "короб на потолке", few: "короба на потолке", many: "коробов на потолке")
        case .slopedCeiling: return Forms(one: "скат потолка", few: "ската потолка", many: "скатов потолка")
        case .cornice: return Forms(one: "потолочный плинтус", few: "потолочных плинтуса", many: "потолочных плинтусов")
        case .arch: return Forms(one: "арка", few: "арки", many: "арок")
        case .transom: return Forms(one: "фрамуга", few: "фрамуги", many: "фрамуг")
        case .windowSill: return Forms(one: "подоконник", few: "подоконника", many: "подоконников")
        case .step: return Forms(one: "ступень", few: "ступени", many: "ступеней")
        case .podium: return Forms(one: "подиум", few: "подиума", many: "подиумов")
        case .threshold: return Forms(one: "порог", few: "порога", many: "порогов")
        case .skirting: return Forms(one: "плинтус", few: "плинтуса", many: "плинтусов")
        case .molding: return Forms(one: "молдинг", few: "молдинга", many: "молдингов")
        case .rail: return Forms(one: "рейка", few: "рейки", many: "реек")
        case .cornerProfile: return Forms(one: "угловой профиль", few: "угловых профиля", many: "угловых профилей")
        case .panelJoint: return Forms(one: "стык панелей", few: "стыка панелей", many: "стыков панелей")
        case .tileLedge: return Forms(one: "уступ в плитке", few: "уступа в плитке", many: "уступов в плитке")
        case .pipe: return Forms(one: "труба", few: "трубы", many: "труб")
        case .riser: return Forms(one: "стояк", few: "стояка", many: "стояков")
        case .radiator: return Forms(one: "радиатор", few: "радиатора", many: "радиаторов")
        case .radiatorBox: return Forms(one: "короб радиатора", few: "короба радиатора", many: "коробов радиатора")
        case .vent: return Forms(one: "вентрешётка", few: "вентрешётки", many: "вентрешёток")
        case .socket: return Forms(one: "розетка", few: "розетки", many: "розеток")
        case .lightSwitch: return Forms(one: "выключатель", few: "выключателя", many: "выключателей")
        case .spotlight: return Forms(one: "точечный светильник", few: "точечных светильника", many: "точечных светильников")
        case .lamp: return Forms(one: "светильник", few: "светильника", many: "светильников")
        case .curtainRail: return Forms(one: "карниз для штор", few: "карниза для штор", many: "карнизов для штор")
        case .other: return Forms(one: "деталь", few: "детали", many: "деталей")
        }
    }

    var group: PlanFeature.Group {
        switch self {
        case .box, .protrusion, .ledge, .niche, .pilasterTrim: return .walls
        case .beam, .crossbar, .ceilingLevel, .ceilingBox, .slopedCeiling, .cornice: return .ceiling
        case .arch, .transom, .windowSill: return .openings
        case .step, .podium, .threshold, .skirting: return .floor
        case .molding, .rail, .cornerProfile, .panelJoint, .tileLedge, .curtainRail: return .trim
        case .pipe, .riser, .radiator, .radiatorBox, .vent, .socket, .lightSwitch, .spotlight, .lamp: return .engineering
        case .other: return .other
        }
    }

    /// Значок SF Symbols (iOS 17).
    var symbol: String {
        switch self {
        case .box: return "shippingbox"
        case .protrusion: return "rectangle.lefthalf.filled"
        case .ledge: return "rectangle.bottomhalf.filled"
        case .niche: return "square.dashed"
        case .pilasterTrim: return "rectangle.inset.filled"
        case .beam: return "rectangle.tophalf.filled"
        case .crossbar: return "minus.rectangle"
        case .ceilingLevel: return "square.split.1x2"
        case .ceilingBox: return "rectangle.topthird.inset.filled"
        case .slopedCeiling: return "triangle.lefthalf.filled"
        case .cornice: return "line.diagonal"
        case .arch: return "door.french.open"
        case .transom: return "window.horizontal"
        case .windowSill: return "window.vertical.closed"
        case .step: return "stairs"
        case .podium: return "square.stack.3d.up"
        case .threshold: return "minus"
        case .skirting: return "ruler"
        case .molding: return "line.3.horizontal"
        case .rail: return "rectangle.split.3x1"
        case .cornerProfile: return "angle"
        case .panelJoint: return "rectangle.split.2x1"
        case .tileLedge: return "square.grid.3x3"
        case .pipe, .riser: return "pipe.and.drop"
        case .radiator: return "heater.vertical"
        case .radiatorBox: return "heater.vertical.fill"
        case .vent: return "fan"
        case .socket: return "poweroutlet.type.f"
        case .lightSwitch: return "lightswitch.on"
        case .spotlight: return "light.recessed"
        case .lamp: return "lamp.ceiling"
        case .curtainRail: return "curtains.closed"
        case .other: return "questionmark.square"
        }
    }

    /// Погонная деталь: считается метрами (плинтус, карниз, молдинг…).
    var isLinear: Bool { [.cornice, .skirting, .molding, .curtainRail, .threshold].contains(self) }
    /// Длина — по вертикали (рейка, уголок, стык панелей).
    var isVerticalRun: Bool { [.rail, .cornerProfile, .panelJoint].contains(self) }
    /// Считается штуками (розетки, светильники, решётки).
    var isCountable: Bool { [.vent, .socket, .lightSwitch, .spotlight, .lamp, .radiator, .pipe, .riser].contains(self) }
}

extension PlanFeature.Shape {
    /// Название формы по-русски (ключ каталога строк).
    var title: String {
        switch self {
        case .semicircle: return "полуциркульная"
        case .ellipse: return "эллиптическая"
        case .segmental: return "лучковая"
        case .romance: return "романтика"
        case .trapezoid: return "трапеция"
        case .halfArchStart, .halfArchEnd: return "полуарка"
        case .bevel, .bevelEnd: return "скошенный"
        }
    }
}

extension PlanFeature.Group {
    /// Название группы по-русски (ключ каталога строк).
    var title: String {
        switch self {
        case .walls: return "Стены"
        case .ceiling: return "Потолок"
        case .openings: return "Проёмы"
        case .floor: return "Пол"
        case .trim: return "Отделка"
        case .engineering: return "Инженерия"
        case .other: return "Другое"
        }
    }

    var displayTitle: String { FeatureText.tr(title) }
}

// MARK: - Деталь: подписи и место на плане

extension PlanFeature {
    /// Своё название, иначе название вида. Название, которое дало приложение («Газовый стояк» — по нему стояк узнаёт
    /// схема сетей), хранится русским ключом и переводится; своё, набранное человеком, остаётся как есть.
    var displayTitle: String {
        if let own = title?.trimmingCharacters(in: .whitespacesAndNewlines), !own.isEmpty { return FeatureText.tr(own) }
        return FeatureText.tr(kind.title)
    }

    var group: Group { kind.group }
    var symbol: String { kind.symbol }

    /// Уклон ската, градусы от горизонтали: подъём (`height`) на заложение (`depth`); nil — не скат или нет размеров.
    var slopeAngle: Double? {
        guard kind == .slopedCeiling, let rise = height, let run = depth, rise.isFinite, run.isFinite, rise > 0, run > 0 else { return nil }
        return atan2(rise, run) * 180 / .pi
    }

    /// Верх детали от пола, м (низ + высота).
    var top: Double? {
        guard let bottom, let height else { return nil }
        return bottom + height
    }

    /// Идёт в расчёт площадей и материалов: лидар и добавленные человеком; с фото — только подтверждённые.
    var countsInEstimate: Bool { source != .photo || confirmed }

    /// Прямоугольник детали на плане: width × depth в осях детали (у погонных без width — length × depth).
    var planRect: PlanRect? {
        guard let center, center.x.isFinite, center.y.isFinite, rotation.isFinite else { return nil }
        let along = width ?? (kind.isVerticalRun ? 0.03 : length) ?? 0.05
        guard along.isFinite, along > 0 else { return nil }
        let across = depth.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 0.02
        return PlanRect(center: center, width: along, depth: across, rotation: rotation)
    }

    /// Размер коротко, в переводе: «30×25 см», «25×20 см, 6 м», «высота 12 см», «14 м», «6 шт.».
    var sizeText: String {
        let cmUnit = FeatureText.tr("см"), mUnit = FeatureText.tr("м")
        func ok(_ value: Double?) -> Double? { value.flatMap { $0.isFinite && $0 > 0.001 ? $0 : nil } }
        func cm(_ value: Double?) -> String? { ok(value).map { "\(FeatureText.cm($0)) \(cmUnit)" } }
        func meters(_ value: Double?) -> String? { ok(value).map { "\(FeatureText.m($0)) \(mUnit)" } }
        func sizes(_ values: Double?...) -> String? {
            let known = values.compactMap(ok)
            guard !known.isEmpty else { return nil }
            return known.map(FeatureText.cm).joined(separator: "×") + " " + cmUnit
        }
        func labeled(_ key: String, _ value: Double?) -> String? { cm(value).map { FeatureText.fill(key, $0) } }
        func pieces() -> String? { count > 1 ? "\(count) " + FeatureText.tr("шт.") : nil }
        var parts: [String?]
        switch kind {
        case .box, .protrusion, .pilasterTrim, .pipe, .riser, .other:
            parts = [shape.map { FeatureText.tr($0.title) }, sizes(width, depth), pieces()]
        case .ledge, .radiatorBox, .radiator, .tileLedge, .podium:
            parts = [sizes(width, depth, height), pieces()]
        case .niche:
            parts = [sizes(width, height), labeled("глубина %@", depth)]
        case .beam, .crossbar, .ceilingBox:
            parts = [sizes(depth, height), meters(length ?? width)]
        case .ceilingLevel:
            parts = [labeled("перепад %@", height)]
        case .arch:
            parts = [shape.map { FeatureText.tr($0.title) }, cm(width), labeled("подъём %@", height)]
        case .slopedCeiling:
            parts = [meters(width), slopeAngle.map { FeatureText.fill("уклон %@°", "\(Int($0.rounded()))") },
                     ok(bottom).map { FeatureText.fill("низ %@", "\(FeatureText.m($0)) \(mUnit)") }]
        case .transom:
            parts = [sizes(width, height)]
        case .windowSill:
            parts = [sizes(width, depth)]
        case .step:
            parts = [(bottom ?? 0) < -0.005 ? labeled("ниже пола на %@", height) : labeled("высота %@", height)]
        case .threshold where (note ?? "").hasPrefix("за проёмом пол"):
            // Перепад пола в проёме по лидару: высота — разница уровней, заметка — выше или ниже за проёмом.
            parts = [meters(length ?? width), labeled("перепад %@", height)]
        case .threshold, .skirting, .cornice, .molding, .curtainRail:
            parts = [meters(length ?? width), labeled("высота %@", height)]
        case .rail, .cornerProfile, .panelJoint:
            parts = [pieces(), meters(length)]
        case .vent, .socket, .lightSwitch, .spotlight, .lamp:
            parts = [pieces()]
        }
        return parts.compactMap { $0 }.joined(separator: ", ")
    }
}

// MARK: - Список деталей: слияние, стены, сводка, расчёт

enum PlanFeatures {
    /// Новые находки в список деталей без повторов. Одна и та же деталь (тот же или родственный вид, та же стена,
    /// места пересекаются; без места — тот же вид у той же стены) — одна запись, `id` прежний.
    /// Подтверждённые и добавленные человеком остаются (вид, название, заметка, источник, подтверждение), находка
    /// только дополняет их: см. `completed`. Размеры и место лидара важнее фото; фото добавляет то,
    /// чего лидар не видит (рейки, плинтус, профили, розетки, светильники…), и своё место (`center`, `wall`), если у
    /// лидара его нет. Штук — больше из двух (одну группу светильников снимают с разных кадров).
    static func merge(_ existing: [PlanFeature], adding: [PlanFeature]) -> [PlanFeature] {
        var result = existing
        for item in adding {
            guard let index = result.firstIndex(where: { same($0, item) }) else {
                result.append(item)
                continue
            }
            let old = result[index]
            if old.confirmed || old.source == .manual {
                result[index] = completed(old, by: item)
                continue
            }
            result[index] = combined(old, item)
        }
        return result
    }

    /// Уточнённые находки вместо показанных раньше (`shown`): нетронутые заменяются, исправленные человеком остаются,
    /// убранные им не возвращаются.
    static func updated(_ list: [PlanFeature], shown: [PlanFeature], by found: [PlanFeature]) -> [PlanFeature] {
        let before = Dictionary(shown.map { ($0.id, $0) }) { first, _ in first }
        let untouched = Set(list.filter { before[$0.id] == $0 }.map(\.id))
        return merge(list.filter { !untouched.contains($0.id) }, adding: found.filter { before[$0.id] == nil || untouched.contains($0.id) })
    }

    /// Метка человека (ручная или подтверждённая) и находка той же детали: метка остаётся — вид, название, заметка,
    /// источник, подтверждение, уверенность; размеры, которых у метки нет, — из находки (штук — если у метки одна).
    /// Находка лидара точнее точки касания на экране: её место, поворот и стена. «Проверить» снимается, только если
    /// находка лидара сама не «проверить» (фото и детали выше дальности лидара — остаются «проверить»).
    static func completed(_ mark: PlanFeature, by find: PlanFeature) -> PlanFeature {
        var out = mark
        let lidar = find.source == .lidar
        if lidar, let center = find.center {
            out.center = center
            out.rotation = find.rotation
            out.wall = find.wall ?? mark.wall
        } else if out.center == nil, let center = find.center {
            out.center = center
            out.rotation = find.rotation
        }
        out.wall = out.wall ?? find.wall
        out.opening = out.opening ?? find.opening
        out.width = out.width ?? find.width
        out.depth = out.depth ?? find.depth
        out.height = out.height ?? find.height
        out.length = out.length ?? find.length
        out.bottom = out.bottom ?? find.bottom
        out.shape = out.shape ?? find.shape
        if out.shape == find.shape { out.radius = out.radius ?? find.radius }
        if out.count <= 1 { out.count = max(1, find.count) }
        out.note = mark.note ?? find.note
        if lidar && !find.needsCheck { out.needsCheck = false }
        return out
    }

    /// Номер стены (`PlanWalls.numbered`) у точки плана: ближайшая стена не дальше 1,2 м; nil — далеко от стен.
    static func wallNumber(at point: PlanPoint, in plan: FloorPlan) -> Int? {
        wallNumber(at: point, facing: nil, walls: PlanWalls.numbered(plan))
    }

    /// То же по готовому списку стен; `facing` — ось детали в комнату (+y): сначала стены, смотрящие так же.
    static func wallNumber(at point: PlanPoint, facing: PlanPoint?, walls: [WallSide]) -> Int? {
        func gap(_ wall: WallSide) -> Double { PlanMath.distance(point, toSegment: wall.start, wall.end) }
        var candidates = walls
        if let facing, facing.length > 1e-9 {
            let unit = facing * (1 / facing.length)
            let aligned = walls.filter { $0.normal.dot(unit) > 0.9 && gap($0) <= 1.2 }
            if !aligned.isEmpty { candidates = aligned }
        }
        guard let best = candidates.min(by: { gap($0) < gap($1) }), gap(best) <= 1.2 else { return nil }
        return best.number
    }

    /// Номера стен деталей заново (после правки стен): у деталей со стеной и местом — по месту и направлению.
    static func renumbered(_ features: [PlanFeature], in plan: FloorPlan) -> [PlanFeature] {
        guard features.contains(where: { $0.wall != nil && $0.center != nil }) else { return features }
        let walls = PlanWalls.numbered(plan)
        guard !walls.isEmpty else { return features }
        return features.map { feature in
            guard feature.wall != nil, let center = feature.center else { return feature }
            var renamed = feature
            let facing = PlanPoint(x: -sin(feature.rotation), y: cos(feature.rotation))
            renamed.wall = wallNumber(at: center, facing: facing, walls: walls) ?? feature.wall
            return renamed
        }
    }

    /// Сводка по-человечески, в переводе: «2 короба 30×25 см, балка 20 см, арка, ступень 12 см, плинтус 14 м,
    /// 6 точечных светильников». Пустой список — пустая строка.
    static func summary(_ features: [PlanFeature]) -> String {
        var parts: [String] = []
        for kind in PlanFeature.Kind.allCases {
            let items = features.filter { $0.kind == kind }
            guard !items.isEmpty else { continue }
            let count = items.reduce(0) { $0 + max(1, $1.count) }
            if kind.isLinear || kind.isVerticalRun {
                let run = items.reduce(0.0) { total, item in
                    let value = kind.isVerticalRun ? (item.length ?? 0) * Double(max(1, item.count)) : (item.length ?? item.width ?? 0)
                    return total + (value.isFinite ? max(0, value) : 0)
                }
                if run >= 0.05 && !kind.isVerticalRun {
                    parts.append(FeatureText.tr(kind.forms.one) + " " + FeatureText.m(run) + " " + FeatureText.tr("м"))
                    continue
                }
            }
            var text = (count > 1 ? "\(count) " : "") + FeatureText.plural(count, kind.forms)
            var seen: [String] = []
            for item in items {
                if let size = keySize(item), !seen.contains(size) { seen.append(size) }
            }
            if seen.count == 1 {
                text += " " + seen[0] + " " + FeatureText.tr("см")
            } else if seen.count > 1 {
                text += " (" + seen.prefix(3).joined(separator: ", ") + (seen.count > 3 ? "…" : "") + " " + FeatureText.tr("см") + ")"
            }
            parts.append(text)
        }
        return parts.joined(separator: ", ")
    }

    /// Главный размер для сводки, см, без единиц: короб — «30×25», балка — «20» (ширина), ступень — «12» (высота).
    private static func keySize(_ f: PlanFeature) -> String? {
        func ok(_ value: Double?) -> Double? { value.flatMap { $0.isFinite && $0 > 0.001 ? $0 : nil } }
        func pair(_ a: Double?, _ b: Double?) -> String? {
            guard let a = ok(a) else { return ok(b).map(FeatureText.cm) }
            guard let b = ok(b) else { return FeatureText.cm(a) }
            return FeatureText.cm(a) + "×" + FeatureText.cm(b)
        }
        switch f.kind {
        case .box, .protrusion, .ledge, .radiatorBox, .tileLedge, .riser, .pipe, .pilasterTrim: return pair(f.width, f.depth)
        case .niche: return pair(f.width, f.height)
        case .beam, .crossbar, .ceilingBox: return ok(f.depth).map(FeatureText.cm)
        case .ceilingLevel, .step, .podium: return ok(f.height).map(FeatureText.cm)
        default: return nil
        }
    }

    // MARK: Слияние

    /// Родственные виды: одно и то же тело могут назвать по-разному (лидар — «уступ», фото — «короб радиатора»).
    private static func family(_ kind: PlanFeature.Kind) -> Int {
        switch kind {
        case .box, .protrusion, .ledge, .radiatorBox, .tileLedge, .pilasterTrim: return 1
        case .riser, .pipe: return 2
        case .beam, .crossbar, .ceilingBox, .ceilingLevel: return 3
        case .step, .podium, .threshold: return 4
        default: return 100 + (PlanFeature.Kind.allCases.firstIndex(of: kind) ?? 0)
        }
    }

    /// Один и тот же скат. Соседние скаты всегда касаются (конёк, ендова, излом мансарды): один и тот же — только
    /// смотрит туда же и заметно перекрывается (тот же скат с нового прохода сдвинут на сантиметры). Отметка без
    /// размеров (со скана: поворот не знает) — тот скат, на который показали.
    static func sameSlope(_ a: PlanFeature, _ b: PlanFeature) -> Bool {
        guard let ra = a.planRect, let rb = b.planRect else { return false }
        let sized = a.width != nil && a.depth != nil && b.width != nil && b.depth != nil
        if sized && cos(a.rotation - b.rotation) <= 0.9 { return false }
        return ra.grown(by: -0.1).overlaps(rb.grown(by: -0.1))
    }

    private static func same(_ a: PlanFeature, _ b: PlanFeature) -> Bool {
        guard family(a.kind) == family(b.kind) else { return false }
        if let x = a.opening, let y = b.opening { return x == y && a.kind == b.kind }
        if a.kind == .slopedCeiling, b.kind == .slopedCeiling, a.planRect != nil, b.planRect != nil { return sameSlope(a, b) }
        if let ra = a.planRect, let rb = b.planRect {
            // Обе на плане: места пересекаются (мелкие и штучные — рядом).
            if ra.grown(by: 0.05).overlaps(rb.grown(by: 0.05)) { return true }
            let small = max(ra.width, ra.depth, rb.width, rb.depth) < 0.5
            return a.kind == b.kind && (small || a.kind.isCountable) && ra.center.distance(to: rb.center) < (a.kind.isCountable ? 1.0 : 0.3)
        }
        // Хотя бы одна без места: тот же вид у той же стены (или стена неизвестна).
        if let x = a.wall, let y = b.wall, x != y { return false }
        return a.kind == b.kind || family(a.kind) <= 4
    }

    /// Что фото различает точнее лидара: уступ у стены бывает коробом радиатора или уступом в плитке.
    private static let specific: Set<PlanFeature.Kind> = [.radiatorBox, .tileLedge]

    private static func combined(_ old: PlanFeature, _ new: PlanFeature) -> PlanFeature {
        var out: PlanFeature
        let person = new.source == .manual || new.confirmed
        if !person && old.source == .lidar && new.source == .photo {
            // Лидар остаётся: его место и размеры; фото дополняет то, чего у лидара нет.
            out = old
            fill(&out, from: new)
            if old.kind == .ledge, specific.contains(new.kind) { out.kind = new.kind }
            out.title = old.title ?? new.title
            out.note = old.note ?? new.note
            out.confidence = max(old.confidence, new.confidence)
        } else {
            // Лидар вместо фото, повторный скан, ручная правка: новое, но `id` прежний и пробелы — из прежнего.
            out = new
            out.id = old.id
            fill(&out, from: old)
            if new.source == .lidar {
                // Форма — по новому скану как есть: nil у лидара — простая (прямоугольный короб, арка по подъёму), а не
                // «не знаю»; скругление прежней формы к новой не относится.
                out.shape = new.shape
                out.radius = new.radius
            }
            if old.source == .photo && new.source == .lidar && new.kind == .ledge && specific.contains(old.kind) { out.kind = old.kind }
            out.title = new.title ?? old.title
            out.note = new.note ?? old.note
            out.confidence = person ? new.confidence : max(old.confidence, new.confidence)
        }
        out.count = max(old.count, new.count)
        return out
    }

    /// Пустые поля `target` — из `source` (место, стена, проём, размеры).
    private static func fill(_ target: inout PlanFeature, from source: PlanFeature) {
        if target.center == nil {
            target.center = source.center
            target.rotation = source.rotation
        }
        target.wall = target.wall ?? source.wall
        target.opening = target.opening ?? source.opening
        target.width = target.width ?? source.width
        target.depth = target.depth ?? source.depth
        target.height = target.height ?? source.height
        target.length = target.length ?? source.length
        target.bottom = target.bottom ?? source.bottom
        target.shape = target.shape ?? source.shape
        // Скругление или скос — только той же формы (у «романтики» R 150 не переносится на эллипс).
        if target.shape == source.shape { target.radius = target.radius ?? source.radius }
    }
}

// MARK: - Детали в расчёте площадей и материалов

extension PlanFeatures {
    /// Что детали помещения добавляют к расчёту комнаты. Считаются только `countsInEstimate` (лидар, ручные,
    /// подтверждённые с фото); короба и уступы — только внутри контура комнаты (если контур скана уже обходит короб,
    /// его стороны и так в периметре).
    struct Extras: Equatable {
        /// Пол под коробами, выступами и уступами, стоящими на полу, м².
        var floorTaken = 0.0
        /// Потолок над коробами и выступами до потолка, м².
        var ceilingTaken = 0.0
        /// Добавочная площадь стен: открытые стороны коробов, выступов и уступов минус закрытые ими стены (у короба
        /// посреди стены — две боковины, в углу — 0), верх уступов, откосы ниш, м².
        var wallArea = 0.0
        /// Проёмы арок сверх проёмов плана (арка без проёма — как дверь; скруглённый верх над проёмом), м².
        /// Меньше нуля — углы над аркой в прямоугольном проёме плана остаются стеной.
        var wallOpenings = 0.0
        /// Боковины балок, поперечин, коробов на потолке и перепадов потолка, м².
        var ceilingArea = 0.0
        /// Плинтус: открытые стороны коробов и уступов на полу минус закрытые ими стены, м.
        var skirting = 0.0
        /// Наружные углы под уголок: коробы, выступы, уступы, ниши, балки, короба потолка, м.
        var outerCorners = 0.0
        /// Край ступеней, подиумов и порогов (профиль, порожек), м.
        var nosing = 0.0
        /// Потолочный плинтус (карниз), м.
        var cornice = 0.0
        /// Арочные проёмы, шт., и их дуги с обеих сторон стены (арочный уголок), м.
        var arches = 0
        var archEdge = 0.0
        /// Объём, который детали забирают у комнаты (короба, уступы, балки, короба и перепады потолка, ступени,
        /// подиумы, пространство над скатами), м³, и который добавляют ниши, м³.
        var volumeTaken = 0.0
        var volumeAdded = 0.0

        var isEmpty: Bool { self == Extras() }
    }

    static func extras(_ plan: FloorPlan) -> Extras {
        var x = Extras()
        let items = plan.features.filter(\.countsInEstimate)
        guard !items.isEmpty else { return x }
        let outline = plan.outline
        let walls = plan.walls.map { ($0.start, $0.end) }
        let numbered = items.contains { $0.kind == .slopedCeiling && $0.wall != nil } ? PlanWalls.numbered(plan) : []
        let ceiling = plan.ceilingHeight
        func onWall(_ p: PlanPoint, _ tolerance: Double) -> Bool {
            walls.contains { PlanMath.distance(p, toSegment: $0.0, $0.1) < tolerance }
        }
        func ok(_ value: Double?) -> Double? { value.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } }
        /// Стороны прямоугольника детали, которые не лежат на стенах, — их длина.
        func freeEdges(_ rect: PlanRect) -> Double {
            let c = rect.corners
            var free = 0.0
            for i in 0..<4 {
                let a = c[i], b = c[(i + 1) % 4]
                if !onWall((a + b) * 0.5, 0.06) { free += a.distance(to: b) }
            }
            return free
        }
        for f in items {
            let n = Double(max(1, f.count))
            switch f.kind {
            case .box, .protrusion, .ledge, .radiatorBox, .tileLedge:
                guard let rect = f.planRect, let w = ok(f.width), let d = ok(f.depth), PlanMath.contains(outline, rect.center) else { continue }
                let bottom = max(0, f.bottom ?? 0)
                let partial = f.kind == .ledge || f.kind == .radiatorBox || f.kind == .tileLedge
                guard let h = ok(f.height) ?? (partial ? nil : ok(ceiling - bottom)) else { continue }
                // До потолка — или до низа короба на потолке, балки, перепада потолка прямо над ним (кухонный угол: стояк
                // в коробе под коробом вдоль стены): верх закрыт, его не отделывать и уголком не обходить.
                let top = bottom + h
                let toCeiling = top >= ceiling - 0.05 || (!partial && items.contains { g in
                    guard [.ceilingBox, .ceilingLevel, .beam, .crossbar].contains(g.kind), let above = g.planRect, let drop = ok(g.height) else {
                        return false
                    }
                    return abs((g.bottom ?? ceiling - drop) - top) <= 0.05 && above.grown(by: 0.03).overlaps(rect)
                })
                if f.shape?.isBevel == true {
                    // Скошенный короб в углу: катеты по двум стенам закрыты, отделывается гипотенуза (углы 135° — без уголка).
                    let face = (w * w + d * d).squareRoot()
                    x.wallArea += n * ((face - w - d) * h + (toCeiling ? 0 : w * d / 2))
                    x.outerCorners += n * (toCeiling ? 0 : face)
                    if bottom < 0.05 {
                        x.floorTaken += n * w * d / 2
                        x.skirting += n * (face - w - d)
                    }
                    if toCeiling { x.ceilingTaken += n * w * d / 2 }
                    x.volumeTaken += n * w * d / 2 * h
                    continue
                }
                x.volumeTaken += n * w * d * h
                // Открытые стороны (не на стене) отделываются вместо стен, которые короб закрыл: у короба посреди
                // стены прибавляются две боковины, у короба в углу — ничего (боковина вместо куска соседней стены).
                let c = rect.corners
                let free = (0..<4).map { !onWall((c[$0] + c[($0 + 1) % 4]) * 0.5, 0.04) }
                var freeLength = 0.0, wallLength = 0.0
                for i in 0..<4 {
                    let length = c[i].distance(to: c[(i + 1) % 4])
                    if free[i] { freeLength += length } else { wallLength += length }
                }
                // Наружный угол — между двумя открытыми сторонами.
                let convex = Double((0..<4).filter { free[$0] && free[($0 + 3) % 4] }.count)
                x.wallArea += n * ((freeLength - wallLength) * h + (toCeiling ? 0 : w * d))
                x.outerCorners += n * (convex * h + (toCeiling ? 0 : freeLength))
                if bottom < 0.05 {
                    x.floorTaken += n * w * d
                    x.skirting += n * (freeLength - wallLength)
                }
                if toCeiling { x.ceilingTaken += n * w * d }
            case .niche:
                guard let w = ok(f.width), let h = ok(f.height), let d = ok(f.depth) else { continue }
                x.wallArea += n * 2 * (w + h) * d
                x.outerCorners += n * 2 * (w + h)
                x.volumeAdded += n * w * h * d
            case .beam, .crossbar, .ceilingBox, .ceilingLevel:
                guard let rect = f.planRect, let drop = ok(f.height) else { continue }
                let free = freeEdges(rect)
                x.ceilingArea += n * free * drop
                x.outerCorners += n * free
                x.volumeTaken += n * rect.width * rect.depth * drop
            case .slopedCeiling:
                // Скат: вместо плоского потолка над ним — наклонная плоскость; над скатом (до потолка плана) — не
                // комната: стена у нижнего края выше него и треугольники торцевых стен не отделываются.
                guard let rect = f.planRect, let w = ok(f.width), let run = ok(f.depth), let rise = ok(f.height) else { continue }
                let low = max(0, f.bottom ?? max(0, ceiling - rise))
                let slope = (run * run + rise * rise).squareRoot()
                let above = run * max(0, ceiling - low - rise / 2)
                x.ceilingArea += n * w * (slope - run)
                x.volumeTaken += n * w * above
                let c = rect.corners
                // Стороны прямоугольника: 0 — нижний край (−y детали), 1 — торец +x, 2 — верхний край, 3 — торец −x.
                // Стена под скатом («колено») — у нижнего края или записанная у ската (лидар записывает её до 30 см).
                let lowEdge = (c[0] + c[1]) * 0.5
                let knee = onWall(lowEdge, 0.15) || f.wall.flatMap { number in numbered.first { $0.number == number } }
                    .map { PlanMath.distance(lowEdge, toSegment: $0.start, $0.end) < 0.3 } == true
                if knee { x.wallArea -= n * w * max(0, ceiling - low) }
                for side in [1, 3] where onWall((c[side] + c[(side + 1) % 4]) * 0.5, 0.15) { x.wallArea -= n * above }
                // Верхний край у плоского потолка — внутренний угол, без уголка. Скат кончается ниже потолка (больше чем на
                // 5 см: измеренный верх ската ложится в сантиметре-двух от потолка) — от его верха до потолка вертикальная
                // грань (отделка как у боковин коробов на потолке) и наружный угол.
                let drop = ceiling - low - rise
                if drop > 0.05 && !onWall((c[2] + c[3]) * 0.5, 0.15) {
                    x.outerCorners += n * w
                    x.ceilingArea += n * w * drop
                }
            case .arch:
                x.arches += Int(n)
                let w = ok(f.width) ?? 0.9, rise = ok(f.height) ?? 0
                let a = w / 2
                let rounded = f.shape == nil || f.shape == .ellipse || f.shape == .semicircle
                // Эллипс — по формуле Рамануджана попроще (как раньше); иные формы — по линии свода.
                let curve = rounded ? Double.pi * ((a * a + rise * rise) / 2).squareRoot()
                    : ArchProfile.length(shape: f.shape, halfWidth: a, rise: rise, radius: f.radius)
                let under = rounded ? Double.pi / 4 * w * rise : ArchProfile.area(shape: f.shape, halfWidth: a, rise: rise, radius: f.radius)
                x.archEdge += n * 2 * curve
                // Свод арки на толщину стены (лидар её видел) отделывается, как откос.
                if f.source == .lidar, let depth = ok(f.depth), depth >= 0.05 {
                    x.wallArea += n * curve * depth
                }
                let segment = f.opening.flatMap { id in plan.segments.first { $0.id == id } }
                    ?? f.center.flatMap { c in plan.doors.first { PlanMath.distance(c, toSegment: $0.start, $0.end) < 0.3 } }
                if let segment {
                    // Проём уже вычтен прямоугольником: верх дуги над ним — ещё проём, углы под ним — стена.
                    let spring = f.bottom ?? (segment.elevation ?? 0) + segment.height - rise
                    let top = (segment.elevation ?? 0) + segment.height
                    let covered = rise > 0.01 ? min(1, max(0, (top - spring) / rise)) : 1
                    x.wallOpenings += n * (under - covered * w * rise)
                } else {
                    x.wallOpenings += n * (w * (ok(f.bottom) ?? 2.0) + under)
                }
            case .step, .podium:
                if let rect = f.planRect {
                    x.nosing += n * freeEdges(rect)
                    // Утопленная часть пола (низ ниже пола комнаты) — объём прибавляется, а не занят.
                    let volume = n * rect.width * rect.depth * (ok(f.height) ?? 0)
                    if (f.bottom ?? 0) < -0.005 { x.volumeAdded += volume } else { x.volumeTaken += volume }
                } else { x.nosing += n * (ok(f.length) ?? ok(f.width) ?? 0) }
            case .threshold:
                x.nosing += n * (ok(f.length) ?? ok(f.width) ?? 0)
            case .cornice:
                x.cornice += n * (ok(f.length) ?? ok(f.width) ?? (f.wall == nil ? plan.perimeter : 0))
            default:
                break
            }
        }
        return x
    }
}

// MARK: - Свод арки по форме

/// Линия свода арки: высота над пятой в каждой точке проёма для всех форм (полуциркульная, эллипс, лучковая,
/// «романтика», трапеция, полуарка). Нужна поиску по сетке (подбор формы), расчёту (дуга под уголок, площадь
/// проёма, свод под отделку) и 3D. x — от середины проёма вдоль оси детали (−a…a), a — половина ширины.
enum ArchProfile {
    /// Форма, если не записана (арка с фото или вручную): подъём почти в половину ширины — эллипс (полукруг),
    /// меньше — лучковая; так её рисовала и 3D.
    static func resolved(_ shape: PlanFeature.Shape?, halfWidth a: Double, rise: Double) -> PlanFeature.Shape {
        if let shape, !shape.isBevel { return shape }
        return rise >= a * 0.9 ? .ellipse : .segmental
    }

    /// Скругление или скос угла по горизонтали, м: записанный `radius`, иначе подъём (скругление на 90°).
    static func corner(_ shape: PlanFeature.Shape, radius: Double?, halfWidth a: Double, rise: Double) -> Double {
        let limit = shape == .halfArchStart || shape == .halfArchEnd ? 2 * a : a
        let value = radius.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? (shape == .halfArchStart || shape == .halfArchEnd ? a : rise)
        return min(limit, max(0.02, value))
    }

    /// Высота свода над пятой в точке `x`, м (0 — у пяты, `rise` — в замке).
    static func lift(_ x: Double, shape: PlanFeature.Shape?, halfWidth a: Double, rise: Double, radius: Double?) -> Double {
        guard a > 1e-6, rise > 1e-6, x.isFinite else { return 0 }
        let x = min(a, max(-a, x)), t = abs(x)
        let form = resolved(shape, halfWidth: a, rise: rise)
        switch form {
        case .semicircle, .ellipse, .bevel, .bevelEnd:
            let u = x / a
            return rise * max(0, 1 - u * u).squareRoot()
        case .segmental:
            let r = (a * a + rise * rise) / (2 * rise)
            return max(0, rise - r + max(0, r * r - x * x).squareRoot())
        case .romance:
            let rx = corner(form, radius: radius, halfWidth: a, rise: rise)
            let edge = t - (a - rx)
            guard edge > 0 else { return rise }
            let u = edge / rx
            return rise * max(0, 1 - u * u).squareRoot()
        case .trapezoid:
            let c = corner(form, radius: radius, halfWidth: a, rise: rise)
            let edge = t - (a - c)
            guard edge > 0 else { return rise }
            return rise * max(0, 1 - edge / c)
        case .halfArchStart, .halfArchEnd:
            let rx = corner(form, radius: radius, halfWidth: a, rise: rise)
            let fromJamb = form == .halfArchStart ? x + a : a - x
            guard fromJamb < rx else { return rise }
            let u = (rx - fromJamb) / rx
            return rise * max(0, 1 - u * u).squareRoot()
        }
    }

    /// Точки свода от +a до −a: x — вдоль проёма от середины, y — высота от пола (`spring` + подъём).
    static func curve(shape: PlanFeature.Shape?, halfWidth a: Double, spring: Double, rise: Double, radius: Double?,
                      steps: Int = 48) -> [PlanPoint] {
        let n = max(4, steps)
        return (0...n).map { i in
            let x = a - 2 * a * Double(i) / Double(n)
            return PlanPoint(x: x, y: spring + lift(x, shape: shape, halfWidth: a, rise: rise, radius: radius))
        }
    }

    /// Длина свода (от пяты до пяты), м — под арочный уголок и развёртку свода.
    static func length(shape: PlanFeature.Shape?, halfWidth a: Double, rise: Double, radius: Double?) -> Double {
        let points = curve(shape: shape, halfWidth: a, spring: 0, rise: rise, radius: radius, steps: 400)
        return zip(points, points.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
    }

    /// Площадь проёма между пятой и сводом, м².
    static func area(shape: PlanFeature.Shape?, halfWidth a: Double, rise: Double, radius: Double?) -> Double {
        let n = 400
        let dx = 2 * a / Double(n)
        return (0..<n).reduce(0) { total, i in
            total + lift(-a + (Double(i) + 0.5) * dx, shape: shape, halfWidth: a, rise: rise, radius: radius) * dx
        }
    }
}

// MARK: - Объём детали

extension PlanFeature {
    /// Объём детали, м³: тело короба, уступа, балки, ступени, подиума (скошенный короб — половина прямоугольника),
    /// пустота ниши, труба; у ската — пространство над ним до потолка комнаты `ceiling`. nil — объёма нет (розетка,
    /// плинтус, арка) или не хватает размеров.
    func volume(ceiling: Double) -> Double? {
        func ok(_ value: Double?) -> Double? { value.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } }
        let n = Double(max(1, count))
        switch kind {
        case .box, .protrusion, .ledge, .radiatorBox, .tileLedge, .pilasterTrim, .podium, .step:
            guard let w = ok(width), let d = ok(depth) else { return nil }
            let bottom = max(0, self.bottom ?? 0)
            // Без высоты до потолка — только короб, выступ и обрамление пилястры; уступ, ступень, подиум — неизвестно.
            let toCeiling = kind == .box || kind == .protrusion || kind == .pilasterTrim
            guard let h = ok(height) ?? (toCeiling ? ok(ceiling - bottom) : nil) else { return nil }
            return n * w * d * h * (shape?.isBevel == true ? 0.5 : 1)
        case .niche:
            guard let w = ok(width), let d = ok(depth), let h = ok(height) else { return nil }
            return n * w * d * h
        case .beam, .crossbar, .ceilingBox, .ceilingLevel:
            guard let l = ok(kind == .ceilingLevel ? width : (length ?? width)), let d = ok(depth), let h = ok(height) else { return nil }
            return n * l * d * h
        case .slopedCeiling:
            guard let w = ok(width), let run = ok(depth), let rise = ok(height) else { return nil }
            let low = max(0, bottom ?? max(0, ceiling - rise))
            return n * w * run * max(0, ceiling - low - rise / 2)
        case .pipe, .riser:
            guard let diameter = ok(width) else { return nil }
            let bottom = max(0, self.bottom ?? 0)
            guard let h = ok(height) ?? ok(ceiling - bottom) else { return nil }
            return n * Double.pi * diameter * diameter / 4 * h
        default:
            return nil
        }
    }

    /// Площадь отделки, которую добавляет сама деталь, м²: наклонная плоскость ската, свод арки (развёртка × толщина
    /// стены). nil — у других деталей (их стороны — в стенах и потолке, см. `PlanFeatures.extras`).
    var faceArea: Double? {
        func ok(_ value: Double?) -> Double? { value.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } }
        switch kind {
        case .slopedCeiling:
            guard let w = ok(width), let run = ok(depth), let rise = ok(height) else { return nil }
            return Double(max(1, count)) * w * (run * run + rise * rise).squareRoot()
        case .arch:
            guard let w = ok(width), let rise = ok(height), let d = ok(depth) else { return nil }
            return ArchProfile.length(shape: shape, halfWidth: w / 2, rise: rise, radius: radius) * d
        default:
            return nil
        }
    }
}

extension FloorPlan {
    /// Объём воздуха в комнате, м³: пол × высота (по сетке лидара — средняя высота, иначе высота плана) без колонн,
    /// коробов, уступов, балок, коробов и перепадов потолка, ступеней, подиумов и пространства над скатами, с нишами.
    /// Высоту плана поменяли вручную (разошлась со сканом больше чем на 10 см) — по ней.
    var airVolume: Double {
        let height = survey?.height.flatMap { $0.isFinite && $0 > 1 && abs($0 - ceilingHeight) <= 0.1 ? $0 : nil } ?? ceilingHeight
        let x = features.isEmpty ? PlanFeatures.Extras() : featureExtras
        return max(0, area * height - columnsFloorArea * height - x.volumeTaken + x.volumeAdded)
    }

    /// Высота стен «во всю высоту» — по самим стенам (`FloorPlanBuilder.ceilingHeight(walls:)`: без полустенок и стен
    /// под скатом); стен нет — высота потолка плана. У старых планов высота потолка — простое среднее всех стен (с
    /// мансардой оно ниже полных стен), поэтому стены сверяются с высотой полных стен, а не с высотой потолка.
    var fullWallHeight: Double {
        FloorPlanBuilder.ceilingHeight(walls: walls.map { (length: $0.length, height: $0.height) }) ?? ceilingHeight
    }

    /// Высота стены, когда потолок становится `ceiling`, а стены во всю высоту были `full`. Стена во всю высоту (от
    /// `full` − 10 см до `full` + 30 см: потолок неровный, над стеной ниша) — до нового потолка. Низкая (под скатом
    /// мансарды, полустенка, спинка острова) — как была, но не выше потолка. Высокая (фронтон, второй свет, проём
    /// лестницы) — как была, но не ниже потолка.
    static func wallHeight(_ height: Double, full: Double, ceiling: Double) -> Double {
        if height < full - 0.1 { return min(height, ceiling) }
        if height > full + 0.3 { return max(height, ceiling) }
        return ceiling
    }

    /// Высота потолка по сетке лидара (`RoomSurvey.height`, ровная часть потолка) — в план: она точнее высоты стен
    /// RoomPlan. Стены — по `wallHeight`, двери и окна — не выше потолка. Разница меньше 2 см или высота не похожа на
    /// потолок (1,8…8 м) — план как был.
    func withScannedCeiling(_ measured: Double?) -> FloorPlan {
        guard let measured, measured.isFinite, measured >= 1.8, measured <= 8, abs(measured - ceilingHeight) >= 0.02 else { return self }
        var plan = self
        let full = fullWallHeight
        plan.ceilingHeight = measured
        plan.segments = segments.map { segment in
            var s = segment
            switch s.kind {
            case .wall:
                s.height = Self.wallHeight(s.height, full: full, ceiling: measured)
            case .door, .opening:
                s.height = min(s.height, measured - 0.05)
            case .window:
                let sill = s.elevation ?? 0.85
                s.height = max(0.3, min(s.height, measured - 0.05 - sill))
            }
            return s
        }
        return plan
    }
}

// MARK: - Геометрия помещения по лидару

/// Насколько ровно и прямо помещение по сетке лидара: пол и потолок (перепад, уклон, просвет под 2‑метровым правилом,
/// сколько добрать до горизонтали), стены (завал, неровности, слой до ровной вертикальной стены), углы между стенами
/// и средняя высота. Карты отклонений клетками — для показа «где горб, где яма». Меряет `ScanSurvey` после скана;
/// точность — около 5 мм (шум лидара сглажен по клеткам 20 см). Только Foundation — проверяется тестами (Tests/Scan).
struct RoomSurvey: Codable, Equatable {
    /// Карта отклонений клетками `cell` м. У пола и потолка — по плану (x, y от `x0`, `y0`), у стены — вдоль стены от её
    /// начала (x) и по высоте от пола (y). Значения — мм от средней плоскости, «+» — выступает в комнату (горб пола,
    /// провис потолка, бугор стены); `Grid.unseen` — сетка не видела.
    struct Grid: Codable, Equatable {
        var x0: Double
        var y0: Double
        /// Поворот осей карты на плане, радианы (у стены — 0: x вдоль стены, y по высоте).
        var angle: Double = 0
        var cell: Double
        var columns: Int
        var rows: Int
        var mm: [Int16]
        /// У стены: во сколько раз клетка вдоль стены длиннее `cell` — план подогнали по рулетке (высоты не меняются);
        /// nil — как снято.
        var along: Double? = nil

        /// Шаг клеток вдоль стены (у пола и потолка — просто клетка), м.
        var alongCell: Double { cell * (along ?? 1) }

        static let unseen = Int16.min

        /// Отклонение клетки (i — столбец, j — строка), м; nil — не видно или вне карты.
        func value(_ i: Int, _ j: Int) -> Double? {
            guard i >= 0, j >= 0, i < columns, j < rows, j * columns + i < mm.count else { return nil }
            let v = mm[j * columns + i]
            return v == Self.unseen ? nil : Double(v) / 1000
        }

        /// Центр клетки в координатах карты (у пола и потолка — на плане).
        func center(_ i: Int, _ j: Int) -> PlanPoint {
            let u = (Double(i) + 0.5) * cell, v = (Double(j) + 0.5) * cell
            return PlanPoint(x: x0 + u * cos(angle) - v * sin(angle), y: y0 + u * sin(angle) + v * cos(angle))
        }

        /// Видимые клетки, м.
        var known: [Double] { mm.filter { $0 != Self.unseen }.map { Double($0) / 1000 } }
    }

    /// Пол или потолок.
    struct Plane: Codable, Equatable {
        /// Уклон: на сколько метров поверхность понижается на метр (у потолка — опускается к полу).
        var slope: Double
        /// Куда понижается, радианы на плане (направление (cos, sin)).
        var direction: Double
        /// Перепад высот по всей поверхности (без 1 % крайних клеток), м.
        var range: Double
        /// Наибольший просвет под 2‑метровым правилом, м (СП 71.13330: под ламинат — до 2 мм).
        var flatness: Double
        /// До горизонтали через самое выступающее место: средний и наибольший слой, м (без минимального слоя смеси).
        var fillMean: Double
        var fillMax: Double
        /// Где горб (самое выступающее место) и где самая глубокая яма — центры клеток на плане.
        var bump: PlanPoint?
        var dip: PlanPoint?
        /// Какую долю поверхности видела сетка (0…1).
        var coverage: Double
        var grid: Grid?
    }

    /// Стена по номеру (`PlanWalls.numbered`).
    struct Wall: Codable, Equatable {
        var number: Int
        /// Завал: на сколько верх стены отходит от низа на всю измеренную высоту `height`, м («+» — верх наклонён в комнату).
        var plumb: Double
        /// Высота, на которой мерили завал, м.
        var height: Double
        /// Перепад отклонений от средней плоскости (бугры − ямы), м.
        var range: Double
        /// Наибольший просвет под 2‑метровым правилом (по горизонтали и вертикали), м.
        var flatness: Double
        /// До ровной вертикальной стены через самое выступающее место: средний и наибольший слой, м.
        var fillMean: Double
        var fillMax: Double
        /// Какую долю стены (без проёмов и деталей) видела сетка.
        var coverage: Double
        var grid: Grid?
        /// Середина стены на плане и куда она смотрит (угол нормали в комнату, радианы) — чтобы найти номер стены
        /// заново, когда план повернули или стены перенумеровались.
        var middle: PlanPoint? = nil
        var facing: Double? = nil
    }

    /// Угол между соседними стенами.
    struct Corner: Codable, Equatable {
        var walls: [Int]
        var point: PlanPoint
        /// Угол в комнате, градусы (90 — прямой, 270 — внутренний угол Г‑образной комнаты).
        var angle: Double

        /// Задуманный угол — ближайший кратный 45°: 90 — прямой, 270 — внутренний угол Г‑образной комнаты, 135 — эркер.
        var nominal: Double { (angle / 45).rounded() * 45 }
        /// Насколько угол отходит от задуманного, градусы.
        var deviation: Double { abs(angle - nominal) }
    }

    var floor: Plane?
    var ceiling: Plane?
    var walls: [Wall] = []
    var corners: [Corner] = []
    /// Средняя высота помещения (от пола до потолка по сетке), м; nil — потолка не видно.
    var height: Double?

    /// Та же геометрия в других координатах плана (как `PlanFeature.mapped`): точки и начала карт пола и потолка —
    /// через `map`, поворот плана добавляется к осям карт и направлениям уклона, клетки — × `scale`. Карты стен — в осях
    /// своих стен, не меняются.
    func mapped(_ map: (PlanPoint) -> PlanPoint, scale: Double = 1, turn: Double = 0) -> RoomSurvey {
        func plane(_ p: Plane?) -> Plane? {
            guard var p else { return nil }
            p.direction += turn
            // Уклон — перепад на метр плана: план растянули — на метр приходится меньше.
            if scale > 0 { p.slope /= scale }
            p.bump = p.bump.map(map)
            p.dip = p.dip.map(map)
            if var grid = p.grid {
                let origin = map(PlanPoint(x: grid.x0, y: grid.y0))
                grid.x0 = origin.x
                grid.y0 = origin.y
                grid.angle += turn
                grid.cell *= scale
                p.grid = grid
            }
            return p
        }
        var out = self
        out.floor = plane(floor)
        out.ceiling = plane(ceiling)
        out.walls = walls.map { wall in
            var w = wall
            w.middle = wall.middle.map(map)
            w.facing = wall.facing.map { $0 + turn }
            if scale > 0, abs(scale - 1) > 1e-9, var grid = w.grid {
                grid.along = (grid.along ?? 1) * scale
                w.grid = grid
            }
            return w
        }
        out.corners = corners.map { corner in
            var c = corner
            c.point = map(c.point)
            return c
        }
        return out
    }
}

extension RoomSurvey {
    /// Номера стен по-новому (`map`: старый номер → новый; nil — оставить), у углов — тоже. Номер стены — один:
    /// если две стены получили один номер (их слили в одну), остаётся перенумерованная, из равных — лучше увиденная;
    /// угол между ними (теперь внутри одной стены) убирается.
    func renumbered(_ map: (Int) -> Int?) -> RoomSurvey {
        var out = self
        var kept: [Int: (wall: Wall, mapped: Bool)] = [:]
        for wall in walls {
            var w = wall
            let new = map(wall.number), mapped = new != nil
            w.number = new ?? wall.number
            if let old = kept[w.number] {
                let better = mapped != old.mapped ? mapped : w.coverage > old.wall.coverage
                guard better else { continue }
            }
            kept[w.number] = (w, mapped)
        }
        out.walls = kept.values.map(\.wall).sorted { $0.number < $1.number }
        var pairs = Set<[Int]>()
        out.corners = corners.compactMap { corner in
            var c = corner
            c.walls = corner.walls.map { map($0) ?? $0 }.sorted()
            guard Set(c.walls).count == c.walls.count, pairs.insert(c.walls).inserted else { return nil }
            return c
        }
        return out
    }

    /// Без стен `numbers` (их убрали с плана) и без углов при них — до перенумерации, чтобы номер убранной стены
    /// не остался вторым у следующей.
    func removingWalls(_ numbers: Set<Int>) -> RoomSurvey {
        guard !numbers.isEmpty else { return self }
        var out = self
        out.walls.removeAll { numbers.contains($0.number) }
        out.corners.removeAll { !numbers.isDisjoint(with: $0.walls) }
        return out
    }

    /// Номера стен по месту и направлению (как у деталей, `PlanFeatures.renumbered`): после поворота плана или
    /// чистки контура «стена 1» могла стать другой.
    func renumbered(in plan: FloorPlan) -> RoomSurvey {
        let sides = PlanWalls.numbered(plan)
        guard !sides.isEmpty else { return self }
        var numbers: [Int: Int] = [:]
        for wall in walls {
            guard let middle = wall.middle, let facing = wall.facing else { continue }
            if let number = PlanFeatures.wallNumber(at: middle, facing: PlanPoint(x: cos(facing), y: sin(facing)), walls: sides) {
                numbers[wall.number] = number
            }
        }
        return numbers.isEmpty ? self : renumbered { numbers[$0] }
    }

    /// Оценка поверхности для списка: ровно (в пределах точности лидара), заметно, сильно.
    enum Grade: Int, Codable, Comparable {
        case good, fair, poor
        static func < (a: Grade, b: Grade) -> Bool { a.rawValue < b.rawValue }
    }

    /// Строка сводки: что (пол, потолок, стена N, углы, объём), значение и оценка — в переводе.
    struct Line: Equatable, Identifiable {
        var id: String
        var title: String
        var value: String
        var detail: String?
        var grade: Grade
    }

    /// Пол: перепад до 5 мм и просвет до 3 мм — ровно, до 20 мм — под наливной пол, больше — стяжка.
    static func grade(floor p: Plane) -> Grade {
        if p.range <= 0.005 && p.flatness <= 0.003 { return .good }
        return p.range <= 0.02 ? .fair : .poor
    }

    /// Стена: завал и неровности до 5 мм — ровно, до 15 мм — заметно, больше — сильно.
    static func grade(wall w: Wall) -> Grade {
        let worst = max(abs(w.plumb), w.range)
        if worst <= 0.005 { return .good }
        return worst <= 0.015 ? .fair : .poor
    }

    /// Угол: до 0,5° от задуманного (`Corner.nominal`) — ровно, до 1,5° — заметно (плитка и ламинат клином), больше — сильно.
    static func grade(corner c: Corner) -> Grade {
        if c.deviation <= 0.5 { return .good }
        return c.deviation <= 1.5 ? .fair : .poor
    }

    /// Средний слой штукатурки по стенам, м: до вертикальной ровной плоскости + минимальный слой `minimum`
    /// (взвешено по видимой площади); nil — стен не видно.
    func plasterLayer(minimum: Double, walls numbers: Set<Int>? = nil) -> Double? {
        let list = walls.filter { numbers?.contains($0.number) ?? true }
        guard !list.isEmpty else { return nil }
        // Площадь видимых клеток карты: короткая кривая стенка (короб шахты, щека эркера) не задаёт слой всей комнате.
        let weights = list.map { w in w.grid.map { Double($0.known.count) * $0.cell * $0.cell } ?? max(0.05, w.coverage) * max(0.5, w.height) }
        let total = weights.reduce(0, +)
        let mean = zip(list, weights).reduce(0) { $0 + $1.0.fillMean * $1.1 } / max(1e-9, total)
        return mean + minimum
    }

    /// Средний слой стяжки или наливного пола до горизонтали, м: + минимальный слой `minimum`; nil — пола не видно.
    func floorLayer(minimum: Double) -> Double? { floor.map { $0.fillMean + minimum } }

    /// Сводка в переводе: пол, потолок, высота, стены по номерам (худшие сверху не сортируются — по номерам), углы.
    func lines() -> [Line] {
        func millimetres(_ metres: Double) -> String { FeatureText.fine(metres) }
        // Уклон: на 1 м или (в американских единицах) на 10 футов.
        func slope(_ value: Double) -> String {
            FeatureText.imperial() ? FeatureText.fill("уклон %@ на 10 футов", FeatureText.fine(value * 3.048))
                : FeatureText.fill("уклон %@ на 1 м", millimetres(value))
        }
        var out: [Line] = []
        if let floor {
            var detail = [FeatureText.fill("просвет под 2‑м правилом %@", millimetres(floor.flatness))]
            if floor.slope * 1000 >= 1 {
                detail.append(slope(floor.slope))
            }
            detail.append(FeatureText.fill("до горизонтали в среднем %@", millimetres(floor.fillMean)))
            out.append(Line(id: "floor", title: FeatureText.tr("Пол"), value: FeatureText.fill("перепад %@", millimetres(floor.range)),
                            detail: detail.joined(separator: ", "), grade: Self.grade(floor: floor)))
        }
        if let ceiling {
            var detail: [String] = []
            if ceiling.slope * 1000 >= 1 { detail.append(slope(ceiling.slope)) }
            detail.append(FeatureText.fill("просвет под 2‑м правилом %@", millimetres(ceiling.flatness)))
            let grade: Grade = ceiling.range <= 0.005 ? .good : (ceiling.range <= 0.02 ? .fair : .poor)
            out.append(Line(id: "ceiling", title: FeatureText.tr("Потолок"), value: FeatureText.fill("перепад %@", millimetres(ceiling.range)),
                            detail: detail.joined(separator: ", "), grade: grade))
        }
        if let height {
            out.append(Line(id: "height", title: FeatureText.tr("Высота"), value: FeatureText.span(height), detail: nil, grade: .good))
        }
        // Низкую стену (под скатом, перегородку) мерили не до потолка — завал с высотой, на которую мерили. Высоты
        // комнаты нет (потолок и пол не сняты) — высота при каждой стене: дошли ли до потолка, неизвестно.
        let roomHeight = height ?? walls.map(\.height).max() ?? 0
        for wall in walls {
            let lean = wall.plumb >= 0 ? "верх в комнату" : "верх от комнаты"
            let size = height == nil || wall.height < roomHeight - 0.3
                ? FeatureText.fill("завал %@ на высоту %@", millimetres(wall.plumb), FeatureText.span(wall.height))
                : FeatureText.fill("завал %@", millimetres(wall.plumb))
            let plumb = abs(wall.plumb) >= 0.003 ? size + " (" + FeatureText.tr(lean) + ")" : FeatureText.tr("вертикальна")
            let detail = [FeatureText.fill("неровности %@", millimetres(wall.range)),
                          FeatureText.fill("просвет под 2‑м правилом %@", millimetres(wall.flatness)),
                          FeatureText.fill("до ровной стены в среднем %@", millimetres(wall.fillMean))].joined(separator: ", ")
            out.append(Line(id: "wall\(wall.number)", title: FeatureText.fill("Стена %@", "\(wall.number)"), value: plumb, detail: detail,
                            grade: Self.grade(wall: wall)))
        }
        let crooked = corners.filter { Self.grade(corner: $0) != .good }
        if !corners.isEmpty {
            let comma = FeatureText.decimalComma ? "," : "."
            func degrees(_ value: Double) -> String {
                let tenths = Int((value * 10).rounded())
                return "\(tenths / 10)" + (tenths % 10 == 0 ? "" : comma + "\(tenths % 10)") + "°"
            }
            let square = corners.allSatisfy { $0.nominal == 90 || $0.nominal == 270 }
            let value = crooked.isEmpty ? FeatureText.tr(square ? "все прямые" : "без отклонений")
                : crooked.map { "\($0.walls.map(String.init).joined(separator: "–")): " + degrees($0.angle) }.joined(separator: ", ")
            out.append(Line(id: "corners", title: FeatureText.tr("Углы"), value: value, detail: nil,
                            grade: crooked.map { Self.grade(corner: $0) }.max() ?? .good))
        }
        return out
    }
}
