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

    init(id: UUID = UUID(), kind: Kind, title: String? = nil, wall: Int? = nil, center: PlanPoint? = nil, rotation: Double = 0,
         width: Double? = nil, depth: Double? = nil, height: Double? = nil, length: Double? = nil, bottom: Double? = nil,
         count: Int = 1, source: Source = .manual, confidence: Double = 1, needsCheck: Bool = false, confirmed: Bool = false,
         note: String? = nil, opening: UUID? = nil) {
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
        case .beam, .crossbar, .ceilingLevel, .ceilingBox, .cornice: return .ceiling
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
    /// Своё название, иначе название вида — в переводе.
    var displayTitle: String {
        if let own = title?.trimmingCharacters(in: .whitespacesAndNewlines), !own.isEmpty { return own }
        return FeatureText.tr(kind.title)
    }

    var group: Group { kind.group }
    var symbol: String { kind.symbol }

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
            parts = [sizes(width, depth), pieces()]
        case .ledge, .radiatorBox, .radiator, .tileLedge, .podium:
            parts = [sizes(width, depth, height), pieces()]
        case .niche:
            parts = [sizes(width, height), labeled("глубина %@", depth)]
        case .beam, .crossbar, .ceilingBox:
            parts = [sizes(depth, height), meters(length ?? width)]
        case .ceilingLevel:
            parts = [labeled("перепад %@", height)]
        case .arch:
            parts = [cm(width), labeled("подъём %@", height)]
        case .transom:
            parts = [sizes(width, height)]
        case .windowSill:
            parts = [sizes(width, depth)]
        case .step:
            parts = [labeled("высота %@", height)]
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

    private static func same(_ a: PlanFeature, _ b: PlanFeature) -> Bool {
        guard family(a.kind) == family(b.kind) else { return false }
        if let x = a.opening, let y = b.opening { return x == y && a.kind == b.kind }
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

        var isEmpty: Bool { self == Extras() }
    }

    static func extras(_ plan: FloorPlan) -> Extras {
        var x = Extras()
        let items = plan.features.filter(\.countsInEstimate)
        guard !items.isEmpty else { return x }
        let outline = plan.outline
        let walls = plan.walls.map { ($0.start, $0.end) }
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
                let toCeiling = bottom + h >= ceiling - 0.05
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
            case .beam, .crossbar, .ceilingBox, .ceilingLevel:
                guard let rect = f.planRect, let drop = ok(f.height) else { continue }
                let free = freeEdges(rect)
                x.ceilingArea += n * free * drop
                x.outerCorners += n * free
            case .arch:
                x.arches += Int(n)
                let w = ok(f.width) ?? 0.9, rise = ok(f.height) ?? 0
                let a = w / 2
                x.archEdge += n * 2 * Double.pi * ((a * a + rise * rise) / 2).squareRoot()
                let segment = f.opening.flatMap { id in plan.segments.first { $0.id == id } }
                    ?? f.center.flatMap { c in plan.doors.first { PlanMath.distance(c, toSegment: $0.start, $0.end) < 0.3 } }
                if let segment {
                    // Проём уже вычтен прямоугольником: верх дуги над ним — ещё проём, углы под ним — стена.
                    let spring = f.bottom ?? (segment.elevation ?? 0) + segment.height - rise
                    let top = (segment.elevation ?? 0) + segment.height
                    let covered = rise > 0.01 ? min(1, max(0, (top - spring) / rise)) : 1
                    x.wallOpenings += n * (Double.pi / 4 * w * rise - covered * w * rise)
                } else {
                    x.wallOpenings += n * (w * (ok(f.bottom) ?? 2.0) + Double.pi / 4 * w * rise)
                }
            case .step, .podium:
                if let rect = f.planRect { x.nosing += n * freeEdges(rect) } else { x.nosing += n * (ok(f.length) ?? ok(f.width) ?? 0) }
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
