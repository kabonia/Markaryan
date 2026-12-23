import Foundation

// MARK: - «Макет · Обмер»: формы комнат по размерам, окна и двери на своих стенах, правка стены на плане,
// точность словами и цены ИИ‑функций с сервера.

/// Форма комнаты для обмера по размерам. Стены идут по часовой стрелке от верхней левой точки: А — верхняя,
/// Б — правая, дальше по кругу. Размеры — в метрах.
enum MaketRoomShape: String, CaseIterable, Identifiable {
    case rect, lShape, uShape, bevel

    var id: String { rawValue }

    /// Русский ключ.
    var title: String {
        switch self {
        case .rect: "Прямоугольная"
        case .lShape: "Г‑образная"
        case .uShape: "П‑образная"
        case .bevel: "Скошенный угол"
        }
    }

    var symbol: String {
        switch self {
        case .rect: "rectangle"
        case .lShape: "square.split.bottomrightquarter"
        case .uShape: "rectangle.split.3x1"
        case .bevel: "pentagon"
        }
    }

    /// Что вводит человек: подпись (русский ключ) и значение по умолчанию.
    struct Parameter: Identifiable {
        let id: Int
        let title: String
        let hint: String
        let value: Double
    }

    var parameters: [Parameter] {
        let base = [Parameter(id: 0, title: "Стена А", hint: "от угла А до угла Б", value: 4),
                    Parameter(id: 1, title: "Стена Б", hint: "от угла Б до угла В", value: 3.5)]
        switch self {
        case .rect: return base
        case .lShape: return base + [Parameter(id: 2, title: "Вырез · ширина", hint: "угол справа внизу", value: 1.5),
                                     Parameter(id: 3, title: "Вырез · глубина", hint: "угол справа внизу", value: 1.2)]
        case .uShape: return base + [Parameter(id: 2, title: "Ниша · ширина", hint: "посередине нижней стены", value: 1.4),
                                     Parameter(id: 3, title: "Ниша · глубина", hint: "посередине нижней стены", value: 0.8)]
        case .bevel: return base + [Parameter(id: 2, title: "Скос", hint: "катет срезанного угла справа внизу", value: 1)]
        }
    }

    /// Размеры для чертежа: введённые, а на месте пустых — пример, который помещается в уже введённые стены. Иначе вырез из
    /// примера (1,5 м) не влезал в узкую комнату, и дальше первой стены было не пройти.
    func filled(_ typed: [Double?]) -> [Double] {
        var out = parameters.map { $0.id < typed.count ? typed[$0.id] ?? $0.value : $0.value }
        func free(_ index: Int) -> Bool { index >= typed.count || typed[index] == nil }
        func fit(_ index: Int, _ most: Double) { if free(index) { out[index] = min(out[index], max(0.2, most)) } }
        switch self {
        case .rect: break
        case .lShape: fit(2, (out[0] - 0.6) * 0.9); fit(3, (out[1] - 0.6) * 0.9)
        case .uShape: fit(2, (out[0] - 0.6) * 0.9); fit(3, (out[1] - 0.6) * 0.9)
        case .bevel: fit(2, (min(out[0], out[1]) - 0.4) * 0.9)
        }
        return out
    }

    /// Контур пола по часовой стрелке (y — вниз), nil — размеры не складываются в комнату.
    func polygon(_ v: [Double]) -> [PlanPoint]? {
        guard v.count >= parameters.count else { return nil }
        let a = v[0], b = v[1]
        guard a >= 0.8, b >= 0.8, a <= 50, b <= 50 else { return nil }
        func p(_ x: Double, _ y: Double) -> PlanPoint { PlanPoint(x: x, y: y) }
        switch self {
        case .rect:
            return [p(0, 0), p(a, 0), p(a, b), p(0, b)]
        case .lShape:
            let w = v[2], d = v[3]
            guard w >= 0.3, d >= 0.3, w <= a - 0.6, d <= b - 0.6 else { return nil }
            return [p(0, 0), p(a, 0), p(a, b - d), p(a - w, b - d), p(a - w, b), p(0, b)]
        case .uShape:
            let w = v[2], d = v[3]
            guard w >= 0.3, d >= 0.2, w <= a - 0.6, d <= b - 0.6 else { return nil }
            let left = (a - w) / 2, right = left + w
            return [p(0, 0), p(a, 0), p(a, b), p(right, b), p(right, b - d), p(left, b - d), p(left, b), p(0, b)]
        case .bevel:
            let c = v[2]
            guard c >= 0.2, c <= min(a, b) - 0.4 else { return nil }
            return [p(0, 0), p(a, 0), p(a, b - c), p(a - c, b), p(0, b)]
        }
    }
}

/// Окно, дверь или проём на стене: от угла начала стены, ширина, высота и низ (подоконник, порог).
struct MaketOpeningDraft: Identifiable, Equatable {
    var id = UUID()
    var kind: PlanSegment.Kind
    var wall: Int
    var offset: Double
    var width: Double
    var height: Double
    var sill: Double
    /// Выбранный вид с ценой; nil — ещё не выбран.
    var window: WindowSpec? = nil
    var door: DoorSpec? = nil

    static func window(wall: Int, length: Double) -> MaketOpeningDraft {
        let width = min(1.45, max(0.4, length - 0.4))
        return MaketOpeningDraft(kind: .window, wall: wall, offset: max(0.2, (length - width) / 2), width: width, height: 1.5, sill: 0.85)
    }

    static func door(wall: Int, length: Double) -> MaketOpeningDraft {
        let width = min(0.8, max(0.5, length - 0.3))
        return MaketOpeningDraft(kind: .door, wall: wall, offset: min(0.4, max(0.1, length - width - 0.1)), width: width, height: 2.05, sill: 0)
    }

    /// Русский ключ.
    var title: String {
        switch kind {
        case .window: "Окно"
        case .door: "Дверь"
        default: "Проём"
        }
    }
}

enum MaketPlanBuilder {
    /// Комната из формы, размеров, высоты потолка и проёмов. Буквы стен остаются как на экране обмера
    /// (без поворота к длинной стене).
    static func build(name: String, shape: MaketRoomShape, values: [Double], ceiling: Double,
                      openings: [MaketOpeningDraft]) -> FloorPlan? {
        guard ceiling >= 1.8, ceiling <= 8, let polygon = shape.polygon(values) else { return nil }
        var segments: [PlanSegment] = polygon.indices.map {
            PlanSegment(kind: .wall, start: polygon[$0], end: polygon[($0 + 1) % polygon.count], height: ceiling)
        }
        for draft in openings {
            guard let segment = segment(draft, polygon: polygon, ceiling: ceiling) else { continue }
            segments.append(segment)
        }
        var plan = FloorPlan(name: name, source: .contour, segments: segments, objects: [], floorPolygon: polygon,
                             ceilingHeight: ceiling, modelFilename: nil)
        plan.placement = .identity
        return plan
    }

    /// Проём на стене `draft.wall` контура: в длине стены, не выше потолка.
    static func segment(_ draft: MaketOpeningDraft, polygon: [PlanPoint], ceiling: Double) -> PlanSegment? {
        guard polygon.indices.contains(draft.wall) else { return nil }
        let a = polygon[draft.wall], b = polygon[(draft.wall + 1) % polygon.count]
        let length = a.distance(to: b)
        guard length > 0.3 else { return nil }
        let width = min(max(0.3, draft.width), length - 0.1)
        let offset = min(max(0.05, draft.offset), length - width - 0.05)
        guard width > 0.2, offset >= 0 else { return nil }
        let direction = (b - a) * (1 / length)
        let sill = draft.kind == .window ? min(max(0, draft.sill), ceiling - 0.3) : 0
        var segment = PlanSegment(kind: draft.kind, start: a + direction * offset, end: a + direction * (offset + width),
                                  height: min(max(0.3, draft.height), ceiling - sill - 0.02))
        segment.elevation = sill
        segment.window = draft.kind == .window ? draft.window : nil
        segment.door = draft.kind == .door ? draft.door : nil
        return segment
    }

    /// Проёмы плана как черновики: стена контура, от угла, размеры.
    static func drafts(_ plan: FloorPlan) -> [MaketOpeningDraft] {
        let sides = sides(plan)
        guard !sides.isEmpty else { return [] }
        return plan.segments.filter { $0.kind != .wall }.compactMap { segment -> MaketOpeningDraft? in
            let middle = (segment.start + segment.end) * 0.5
            guard let wall = sides.indices.min(by: {
                PlanMath.distance(middle, toSegment: sides[$0].a, sides[$0].b) < PlanMath.distance(middle, toSegment: sides[$1].a, sides[$1].b)
            }) else { return nil }
            let side = sides[wall]
            let length = max(1e-6, side.a.distance(to: side.b))
            let direction = (side.b - side.a) * (1 / length)
            let t1 = (segment.start - side.a).dot(direction), t2 = (segment.end - side.a).dot(direction)
            return MaketOpeningDraft(id: segment.id, kind: segment.kind, wall: wall, offset: max(0, min(t1, t2)),
                                     width: segment.length, height: segment.height, sill: segment.elevation ?? (segment.kind == .window ? 0.85 : 0),
                                     window: segment.window, door: segment.door)
        }
    }

    /// Стороны контура пола (как буквы стен на экране).
    static func sides(_ plan: FloorPlan) -> [(a: PlanPoint, b: PlanPoint)] {
        let outline = plan.outline
        guard outline.count >= 3 else { return [] }
        return outline.indices.map { (outline[$0], outline[($0 + 1) % outline.count]) }
    }

    /// Заменить проёмы плана: кого в списке нет — убрать, новые и поправленные поставить на свои стены. Остальные не трогаем:
    /// у двери со скана — сторона открывания, а проём в перегородке не должен перескочить на наружную стену.
    static func replacingOpenings(_ plan: FloorPlan, with drafts: [MaketOpeningDraft]) -> FloorPlan {
        let polygon = plan.outline
        var updated = plan
        let old = Dictionary(plan.segments.filter { $0.kind != .wall }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var segments = plan.segments.filter { $0.kind == .wall }
        let before = Dictionary(Self.drafts(plan).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for draft in drafts {
            if let previous = old[draft.id], before[draft.id] == draft { segments.append(previous); continue }
            guard var segment = segment(draft, polygon: polygon, ceiling: plan.ceilingHeight) else { continue }
            segment.id = draft.id
            if let previous = old[draft.id], previous.kind == draft.kind {
                segment.scanOpensOut = previous.scanOpensOut
                // Петли — у начала проёма: направление остаётся прежним.
                if (previous.end - previous.start).dot(segment.end - segment.start) < 0 { swap(&segment.start, &segment.end) }
            }
            segments.append(segment)
        }
        updated.segments = segments
        updated.editedAt = Date()
        return updated
    }
}

/// Правка стены на плане: новая длина стены сдвигает всё, что за её концом (соседнюю стену с её окнами и дверями),
/// вдоль стены. У прямоугольной комнаты так меняется и противоположная стена — как в жизни.
enum MaketWallEdit {
    /// `index` — сторона контура (0 — «Стена А»). Мебель дизайна, колонны и детали комнаты едут вместе со стенами (`PlanEditor`).
    static func setLength(_ plan: FloorPlan, wall index: Int, to length: Double) -> FloorPlan? {
        let sides = MaketPlanBuilder.sides(plan)
        guard sides.indices.contains(index), length >= 0.3, length <= 50 else { return nil }
        let a = sides[index].a, b = sides[index].b
        let old = a.distance(to: b)
        guard old > 1e-6 else { return nil }
        if abs(length - old) < 0.001 { return plan }
        // Стена скана бывает собрана из кусков: тогда правим сам контур.
        if let number = WallNames.number(ofSide: index, in: plan), let edited = try? PlanEditor.setWallLength(plan, wall: number, to: length) {
            return edited
        }
        return stretched(plan, sides: sides, index: index, to: length)
    }

    private static func stretched(_ plan: FloorPlan, sides: [(a: PlanPoint, b: PlanPoint)], index: Int, to length: Double) -> FloorPlan? {
        let a = sides[index].a, b = sides[index].b
        let old = a.distance(to: b)
        let direction = (b - a) * (1 / old)
        let shift = direction * (length - old)
        func move(_ p: PlanPoint) -> PlanPoint { (p - a).dot(direction) >= old - 0.05 ? p + shift : p }
        var updated = plan
        updated.floorPolygon = plan.outline.map(move)
        updated.segments = plan.segments.compactMap { segment -> PlanSegment? in
            var s = segment
            // Проём на самой стене остаётся у её начала (от угла), остальное — по правилу.
            if s.kind != .wall, sideIndex(of: s, in: sides) == index {
                if (s.end - a).dot(direction) > length - 0.05 || (s.start - a).dot(direction) > length - 0.05 { return nil }
                return s
            }
            s.start = move(s.start)
            s.end = move(s.end)
            return s
        }
        updated.objects = plan.objects.map { object -> PlanObject in var o = object; o.center = move(o.center); return o }
        updated.columns = plan.columns.map { column in var c = column; c.center = move(c.center); return c }
        updated.features = plan.features.map { $0.mapped(move) }
        updated.proposals = plan.proposals.map { proposal in
            var p = proposal
            p.furniture = proposal.furniture.map { item in
                var f = item
                let at = move(PlanPoint(x: f.x, y: f.y)); f.x = at.x; f.y = at.y
                return f
            }
            return p
        }
        updated.editedAt = Date()
        guard valid(updated.floorPolygon) else { return nil }
        return updated
    }

    /// Высота потолка: стены, двери и окна не выше нового потолка.
    static func setCeiling(_ plan: FloorPlan, to height: Double) -> FloorPlan? {
        guard height >= 1.8, height <= 8 else { return nil }
        var updated = plan
        updated.ceilingHeight = height
        updated.measure?.ceilingGuessed = nil
        updated.segments = plan.segments.map { segment -> PlanSegment in
            var s = segment
            if s.kind == .wall { s.height = height } else { s.height = min(s.height, height - (s.elevation ?? 0) - 0.02) }
            return s
        }
        updated.editedAt = Date()
        return updated
    }

    static func sideIndex(of segment: PlanSegment, in sides: [(a: PlanPoint, b: PlanPoint)]) -> Int? {
        let middle = (segment.start + segment.end) * 0.5
        return sides.indices.min { PlanMath.distance(middle, toSegment: sides[$0].a, sides[$0].b) < PlanMath.distance(middle, toSegment: sides[$1].a, sides[$1].b) }
    }

    /// Контур без самопересечений и коротких стен.
    static func valid(_ polygon: [PlanPoint]) -> Bool {
        let n = polygon.count
        guard n >= 3 else { return false }
        for i in 0..<n where polygon[i].distance(to: polygon[(i + 1) % n]) < 0.2 { return false }
        func cross(_ o: PlanPoint, _ a: PlanPoint, _ b: PlanPoint) -> Double { (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x) }
        for i in 0..<n {
            let a1 = polygon[i], a2 = polygon[(i + 1) % n]
            for j in (i + 1)..<n {
                if j == i || (j + 1) % n == i || j == (i + 1) % n { continue }
                let b1 = polygon[j], b2 = polygon[(j + 1) % n]
                let d1 = cross(b1, b2, a1), d2 = cross(b1, b2, a2), d3 = cross(a1, a2, b1), d4 = cross(a1, a2, b2)
                if ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) && ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0)) { return false }
            }
        }
        return true
    }
}

/// Как снята комната и насколько ей верить — словами. Одни и те же слова на экранах, в списке комнат и на листах мастеру.
enum MaketMeasureMethod: String {
    case scan, manual, photo, sketch, camera

    /// Русский ключ.
    var title: String {
        switch self {
        case .scan: "скан"
        case .manual: "по рулетке"
        case .photo: "по фото плана"
        case .sketch: "по рисунку"
        case .camera: "камерой"
        }
    }

    /// Точность словами: «точно» или «проверить рулеткой».
    var accuracy: String { precise ? "точно" : "проверить рулеткой" }
    var precise: Bool { self == .scan || self == .manual }
    /// Погрешность обмера одной фразой — такой же везде.
    var tolerance: String {
        switch self {
        case .scan: "±2–3 см"
        case .manual: "по рулетке"
        case .photo: "±5 см"
        case .sketch: "±10 см"
        case .camera: "±5 см"
        }
    }
    /// Приблизительный план (по фото, рисунку, углам пола): первая сверенная стена подгоняет его целиком.
    var approximate: Bool { self == .photo || self == .sketch || self == .camera }
}

/// Способ обмера комнаты. Лежит в самом плане (`FloorPlan.measure`); до этого лежал в настройках телефона — оттуда только читаем.
enum MaketMeasureLog {
    private static let key = "maket.measure.methods"

    /// План ещё не сохранён — ставим способ прямо в него: `plan.measured(.camera)`. Здесь — для комнаты, которая уже в объекте.
    static func set(_ method: MaketMeasureMethod, for id: UUID) {
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        all[id.uuidString] = method.rawValue
        UserDefaults.standard.set(all, forKey: key)
    }

    /// nil — способ не записан: комната из прежней версии или со второго телефона.
    static func recorded(_ plan: FloorPlan) -> MaketMeasureMethod? {
        if let raw = plan.measure?.method, let method = MaketMeasureMethod(rawValue: raw) { return method }
        return saved(plan.id) ?? (plan.source == .lidar ? .scan : nil)
    }

    /// Запись прежней версии в настройках телефона.
    static func saved(_ id: UUID) -> MaketMeasureMethod? {
        let all = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        return all[id.uuidString].flatMap(MaketMeasureMethod.init(rawValue:))
    }

    static func method(_ plan: FloorPlan) -> MaketMeasureMethod { recorded(plan) ?? .manual }
}

/// Цены ИИ‑функций на экранах «Макета» — из прайса сервера (`BillingCenter.credits(for:)`). Пока сервер цену не прислал,
/// показываем цену макета (TODO: убрать, когда сервер отдаёт все виды: planPhoto, photoDesign, photoDesignStyle,
/// renderHD, cineFrames4, ownMaterial). Оплата выключена — бесплатно (nil).
@MainActor enum MaketPrice {
    enum Kind: String {
        case planPhoto, photoDesign, photoDesignStyle, renderHD, cineFrames4, ownMaterial, scan

        /// Цена макета, пока нет серверной.
        var fallback: Int {
            switch self {
            case .planPhoto: 7
            case .photoDesign: 4
            case .photoDesignStyle: 7
            case .renderHD: 4
            case .cineFrames4: 1
            case .ownMaterial: 1
            case .scan: 0
            }
        }

        /// Какой вид прайса на самом деле списывает функция — на случай, если отдельной строки на сервере нет.
        var serverAlias: String? {
            switch self {
            case .planPhoto: "json"
            case .photoDesign, .photoDesignStyle, .renderHD: "imageEdit"
            case .ownMaterial: "vision"
            case .cineFrames4, .scan: nil
            }
        }
    }

    /// Кредиты за одну единицу; nil — бесплатно (скан, оплата выключена).
    static func credits(_ kind: Kind) -> Int? {
        if kind == .scan { return nil }
        let billing = BillingCenter.shared
        if let me = billing.me, !me.enabled { return nil }
        if billing.me == nil && AIServerConfig.marketURL == nil { return nil }
        if let exact = billing.credits(for: kind.rawValue) { return exact }
        if let alias = kind.serverAlias, let price = billing.credits(for: alias) { return price }
        return kind.fallback
    }

    /// Кино‑прогулка: 1 кредит за 4 кадра (по прайсу сервера за 4 кадра).
    static func cine(frames: Int) -> Int? {
        guard let per4 = credits(.cineFrames4) else { return nil }
        return max(1, Int((Double(frames) / 4).rounded(.up)) * per4)
    }

    /// Остаток кредитов (nil — оплата выключена или ещё не пришла).
    static var balance: Int? {
        guard let me = BillingCenter.shared.me, me.enabled else { return nil }
        return me.credits
    }

    /// «7 кредитов» или «бесплатно» (переведено).
    static func label(_ credits: Int?) -> String {
        guard let credits, credits > 0 else { return "бесплатно".tr }
        return CreditsText.count(credits)
    }
}
