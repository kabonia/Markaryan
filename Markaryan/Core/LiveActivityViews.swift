import ActivityKit
import AppIntents
import SwiftUI

// MARK: - Долгий процесс в Dynamic Island и на экране блокировки (Live Activity): смета по документам, рендеры,
// дом и улица в 360°, кино‑прогулка. Общий файл приложения и расширения LiveActivity: модель и виды. Все тексты
// приходят из приложения уже переведёнными — своих строк у расширения нет.
//
// Один язык для всех функций — графит, золото в конце и свой акцент у каждой функции (по началу номера процесса):
// • эмблема: кольцо-«комета» настоящего хода, под ним сам ползёт «прогноз» по времени; внутри — знак функции,
//   который меняется при каждом обновлении (строки сметы, пиксели рендера, веер слайдов, камера на орбите дома,
//   диафрагма, плёнка, меридианы глобуса, солнце над фасадом);
// • шкала со своей фактурой (рулетка, пиксели, перфорация…), искра на краю, прогноз по времени — тоже сам;
// • прошедшее время тикает само, проценты и шаги прокручиваются цифрами, этап въезжает бегущей строкой;
// • в конце — золотая печать со вспышкой и искрами, золотая кнопка; при ошибке — красное кольцо на настоящем ходе.
// В Live Activity сами по себе движутся только таймеры (Text по времени, ProgressView по времени) — всё
// остальное анимирует iOS при обновлении из приложения.

struct ProcessActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        /// Что происходит сейчас: «Читаем листы», «Кадр 3 из 6 · Гостиная», «Смета готова».
        var stage: String
        /// Последний известный прогресс, 0…1.
        var progress: Double
        /// Текущий шаг (с 0) и короткие названия шагов («Чтение», «Объёмы», «Цены»…); пусто — без шагов.
        var step: Int
        var steps: [String]
        /// Начало «живой» рулетки и расчётное окончание: между обновлениями шкала и отсчёт идут сами.
        var startedAt: Date
        var estimatedEnd: Date?
        var finished: Bool
        var failed: Bool
        /// Подпись кнопки в конце: «Открыть смету», «Гулять», «Смотреть».
        var action: String
        /// Подпись «×» для VoiceOver — переведённая приложением (у расширения своих строк нет).
        var hide: String = "Скрыть"
        /// Настоящее начало процесса (не сдвигается): прошедшее время тикает само — «идёт 3:12».
        var began: Date? = nil
        /// «≈ ещё 4 мин» — по настоящей скорости (готовое за прошедшее время), переведено приложением.
        var remaining: String? = nil
    }

    /// Свой номер процесса (чтобы найти его и после перезапуска приложения).
    var id: String
    /// smeta | walk | render
    var kind: String
    var title: String
    var symbol: String

    /// smetapro://process/<вид>?id=<номер> — приложение открывает вкладку и «Что сейчас происходит» этого процесса;
    /// `open` — кнопка в конце: сразу к результату (&open=1). Старые ссылки без номера только переключают вкладку.
    static func url(_ kind: String, id: String? = nil, open: Bool = false) -> URL {
        var parts = URLComponents()
        parts.scheme = "smetapro"
        parts.host = "process"
        parts.path = "/" + kind
        var query: [URLQueryItem] = []
        if let id { query.append(URLQueryItem(name: "id", value: id)) }
        if open { query.append(URLQueryItem(name: "open", value: "1")) }
        if !query.isEmpty { parts.queryItems = query }
        return parts.url ?? URL(string: "smetapro://process/\(kind)") ?? URL(fileURLWithPath: "/")
    }

    /// Ссылка карточки этого процесса (касание острова или карточки на экране блокировки).
    var url: URL { Self.url(kind, id: id) }
}

enum ProcessPalette {
    // Исторические имена: теперь это графит экрана загрузки (фон карточки и тёмный текст на золоте).
    static let emerald = Color(red: 0.102, green: 0.106, blue: 0.122)
    static let emeraldLight = Color(red: 0.18, green: 0.184, blue: 0.204)
    static let gold = Color(red: 0.96, green: 0.79, blue: 0.43)
    static let goldDeep = Color(red: 0.8, green: 0.6, blue: 0.28)
    static let danger = Color(red: 1, green: 0.47, blue: 0.4)
    static let goldGradient = LinearGradient(colors: [gold, goldDeep], startPoint: .leading, endPoint: .trailing)
    /// Кольцо готового процесса: золото с белым бликом — ярче и светлее любого акцента в работе (в том числе золотой сметы).
    static let goldShine = LinearGradient(colors: [Color(red: 1, green: 0.97, blue: 0.86), gold, goldDeep],
                                          startPoint: .topLeading, endPoint: .bottomTrailing)
}

// MARK: - Облик функции: свой акцентный градиент и свой знак у каждой из восьми функций, общий графит и золото

typealias ProcessState = ProcessActivityAttributes.ContentState

/// Какая функция идёт — по началу номера процесса («smeta-…», «walk-…»); новых полей в модели не нужно.
enum ProcessFunction: String, CaseIterable {
    case smeta, render, design, house360, housephotos, walk, live360, street360

    init(_ attributes: ProcessActivityAttributes) {
        self = Self.resolve(attributes).function
    }

    /// Функция и узнана ли она по номеру. Незнакомый номер (новая функция, старые «demo-…») — облик по виду процесса,
    /// а значок — свой, из `attributes.symbol`.
    static func resolve(_ attributes: ProcessActivityAttributes) -> (function: ProcessFunction, known: Bool) {
        resolve(id: attributes.id, kind: attributes.kind)
    }

    /// То же по номеру и виду процесса (задача на плашке приложения).
    static func resolve(id: String, kind: String) -> (function: ProcessFunction, known: Bool) {
        let prefix = id.split(separator: "-", maxSplits: 1).first.map(String.init) ?? ""
        if let function = ProcessFunction(rawValue: prefix) { return (function, true) }
        switch kind {
        case "render": return (.render, false)
        case "walk": return (.walk, false)
        default: return (.smeta, false)
        }
    }

    var look: ProcessLook {
        switch self {
        case .smeta: // «Золото сметы»
            return ProcessLook(hi: .rgb(0.984, 0.890, 0.631), mid: .rgb(0.961, 0.792, 0.431), deep: .rgb(0.800, 0.600, 0.280))
        case .render: // «Фиолетовое волшебство»
            return ProcessLook(hi: .rgb(0.851, 0.780, 1.000), mid: .rgb(0.655, 0.482, 1.000), deep: .rgb(0.427, 0.247, 0.878))
        case .design: // «Розовые слайды»
            return ProcessLook(hi: .rgb(1.000, 0.788, 0.741), mid: .rgb(1.000, 0.478, 0.612), deep: .rgb(0.784, 0.271, 0.498))
        case .house360: // «Лазурная орбита»
            return ProcessLook(hi: .rgb(0.722, 0.941, 1.000), mid: .rgb(0.298, 0.765, 0.980), deep: .rgb(0.086, 0.475, 0.820))
        case .housephotos: // «Бирюза объектива»
            return ProcessLook(hi: .rgb(0.710, 1.000, 0.918), mid: .rgb(0.204, 0.839, 0.745), deep: .rgb(0.051, 0.561, 0.525))
        case .walk: // «Плёнка под лампой»
            return ProcessLook(hi: .rgb(1.000, 0.851, 0.659), mid: .rgb(1.000, 0.604, 0.302), deep: .rgb(0.851, 0.329, 0.102))
        case .live360: // «Северное сияние»
            return ProcessLook(hi: .rgb(0.831, 1.000, 0.620), mid: .rgb(0.357, 0.910, 0.604), deep: .rgb(0.090, 0.655, 0.788))
        case .street360: // «Сумерки»
            return ProcessLook(hi: .rgb(1.000, 0.831, 0.541), mid: .rgb(0.969, 0.537, 0.624), deep: .rgb(0.435, 0.424, 0.949))
        }
    }

    /// Свой значок: функции с одинаковым символом различаются и в свёрнутом острове.
    var glyph: String {
        switch self {
        case .smeta: return "doc.text.magnifyingglass"
        case .render: return "wand.and.stars"
        case .design: return "rectangle.stack.fill"
        case .house360: return "house.fill"
        case .housephotos: return "camera.aperture"
        case .walk: return "film.fill"
        case .live360: return "globe.europe.africa.fill"
        case .street360: return "sun.horizon.fill"
        }
    }

    /// Сколько частей у знака функции, когда шагов нет.
    var defaultUnits: Int {
        switch self {
        case .smeta: return 5
        case .render: return 16
        case .design: return 3
        case .house360: return 8
        case .housephotos: return 6
        case .walk: return 3
        case .live360: return 6
        case .street360: return 4
        }
    }

    private static let smetaSteps = ["doc.text.magnifyingglass", "ruler", "list.bullet.clipboard", "rublesign.circle", "checkmark.shield", "chart.line.uptrend.xyaxis"]

    /// Значок сейчас: у сметы — свой на каждом из шести шагов (меняется с анимацией символа), в конце — печать или знак ошибки.
    static func glyph(_ attributes: ProcessActivityAttributes, _ state: ProcessState) -> String {
        if state.failed { return "exclamationmark.triangle.fill" }
        if state.finished { return "checkmark.seal.fill" }
        let (function, known) = resolve(attributes)
        if !known, !attributes.symbol.isEmpty { return attributes.symbol }
        if function == .smeta, state.steps.count == smetaSteps.count {
            return smetaSteps[min(smetaSteps.count - 1, max(0, state.step))]
        }
        return function.glyph
    }
}

struct ProcessLook {
    let hi: Color
    let mid: Color
    let deep: Color

    /// Заливка шкал.
    var fill: LinearGradient { LinearGradient(colors: [deep, mid, hi], startPoint: .leading, endPoint: .trailing) }
    /// Заливка «картинок» в знаках.
    var sheen: LinearGradient { LinearGradient(colors: [hi, mid, deep], startPoint: .topLeading, endPoint: .bottomTrailing) }
    /// Кольцо: голова дуги всегда самая яркая — «комета».
    func ring(_ progress: Double) -> AngularGradient {
        AngularGradient(colors: [deep, mid, hi], center: .center, startAngle: .zero, endAngle: .degrees(360 * max(0.05, progress)))
    }
}

extension Color {
    fileprivate static func rgb(_ red: Double, _ green: Double, _ blue: Double) -> Color { Color(red: red, green: green, blue: blue) }
}

extension ProcessActivityAttributes.ContentState {
    var isDone: Bool { finished && !failed }
    /// Что показывать как готовое: настоящий ход; в конце без ошибки — всё.
    var shown: Double { isDone ? 1 : min(1, max(0, progress)) }
    var percent: Int { Int((shown * 100).rounded()) }
    /// Процесс старой версии (без настоящего начала): главное — шкала по расчётному времени.
    var isLegacy: Bool { began == nil }
    /// «Прогноз», который ползёт сам: после обновления он начинается ровно с настоящего хода и идёт впереди него.
    var ghost: ClosedRange<Date>? {
        guard !finished, let end = estimatedEnd, end > startedAt else { return nil }
        return startedAt...end
    }
    /// Настоящий ход рисуем всегда, кроме старых процессов, у которых его заменяет шкала по времени.
    var showsReal: Bool { !isLegacy || finished || ghost == nil }
    /// Сколько частей знака горит (только растёт).
    func lit(_ units: Int) -> Int {
        guard units > 0 else { return 0 }
        if isDone { return units }
        let byStep = steps.count == units ? min(units, shownStep) : 0
        return min(units, max(byStep, Int(shown * Double(units) + 1e-6)))
    }
    /// Текущий шаг для показа: не отстаёт от настоящего хода, даже если приложение шаг не прислало.
    var shownStep: Int {
        guard !steps.isEmpty else { return 0 }
        let byProgress = min(steps.count - 1, Int(shown * Double(steps.count) + 1e-6))
        return min(steps.count - 1, max(0, max(step, byProgress)))
    }
    func units(_ function: ProcessFunction) -> Int { (2...12).contains(steps.count) ? steps.count : function.defaultUnits }
    /// Цвет состояния: ошибка — красный, готово — золото, иначе — акцент функции.
    func tone(_ look: ProcessLook) -> Color { failed ? ProcessPalette.danger : (finished ? ProcessPalette.gold : look.mid) }
}

enum ProcessMotion {
    /// Появление праздника: печать, вспышка, искры.
    static func celebrate(_ calm: Bool) -> AnyTransition { calm ? .opacity : .scale(scale: 0.5).combined(with: .opacity) }
    /// Смена подписи снизу вверх.
    static func push(_ calm: Bool) -> AnyTransition { calm ? .opacity : .push(from: .bottom) }
}

private struct ProcessStaticGhostKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Снимок в приложении: «прогноз» — неподвижная дуга (в приложении круглый ProgressView по времени рисуется спиннером).
    var processStaticGhost: Bool {
        get { self[ProcessStaticGhostKey.self] }
        set { self[ProcessStaticGhostKey.self] = newValue }
    }
}

// MARK: Формы

/// Звезда: 4 луча — искра, 24 — золотая розетка печати.
struct ProcessStar: Shape {
    var points: Int = 4
    var inner: CGFloat = 0.28

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        let count = max(2, points) * 2
        var path = Path()
        for index in 0..<count {
            let angle = Double(index) * Double.pi * 2 / Double(count) - Double.pi / 2
            let r = index % 2 == 0 ? radius : radius * inner
            let point = CGPoint(x: center.x + r * CGFloat(cos(angle)), y: center.y + r * CGFloat(sin(angle)))
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}

/// Вспышка: тонкие клинья от 0.6 радиуса к краю.
struct ProcessBurst: Shape {
    var rays: Int = 12

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        let half = 3.5 * Double.pi / 180
        var path = Path()
        for index in 0..<max(1, rays) {
            let angle = Double(index) * Double.pi * 2 / Double(max(1, rays))
            func point(_ a: Double, _ r: CGFloat) -> CGPoint { CGPoint(x: center.x + r * CGFloat(cos(a)), y: center.y + r * CGFloat(sin(a))) }
            path.move(to: point(angle, radius * 0.6))
            path.addLine(to: point(angle - half, radius))
            path.addLine(to: point(angle + half, radius))
            path.closeSubpath()
        }
        return path
    }
}

/// Шестиугольник диафрагмы (вершины на 30°, 90°, …).
struct ProcessHexagon: Shape {
    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        var path = Path()
        for index in 0..<6 {
            let angle = Double(60 * index + 30) * Double.pi / 180
            let point = CGPoint(x: center.x + radius * CGFloat(cos(angle)), y: center.y + radius * CGFloat(sin(angle)))
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}

/// Края лепестков диафрагмы: от вершин шестиугольника (доля `inner` радиуса) к ободу.
struct ProcessBlades: Shape {
    var inner: CGFloat
    var animatableData: CGFloat {
        get { inner }
        set { inner = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        var path = Path()
        for index in 0..<6 {
            let a = Double(60 * index + 30) * Double.pi / 180
            let b = Double(60 * index + 105) * Double.pi / 180
            path.move(to: CGPoint(x: center.x + radius * inner * CGFloat(cos(a)), y: center.y + radius * inner * CGFloat(sin(a))))
            path.addLine(to: CGPoint(x: center.x + radius * CGFloat(cos(b)), y: center.y + radius * CGFloat(sin(b))))
        }
        return path
    }
}

/// Треугольник по трём точкам в долях рамки.
struct ProcessPolygon: Shape {
    var points: [CGPoint]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for (index, point) in points.enumerated() {
            let p = CGPoint(x: rect.minX + rect.width * point.x, y: rect.minY + rect.height * point.y)
            if index == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.closeSubpath()
        return path
    }

    static let corner = ProcessPolygon(points: [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)])
    static let play = ProcessPolygon(points: [CGPoint(x: 0.12, y: 0), CGPoint(x: 1, y: 0.5), CGPoint(x: 0.12, y: 1)])
    /// Дом в рамке знака «Дом в 360°»: стены и крыша одним контуром.
    static let house = ProcessPolygon(points: [CGPoint(x: 0.32, y: 0.78), CGPoint(x: 0.32, y: 0.5), CGPoint(x: 0.26, y: 0.5), CGPoint(x: 0.5, y: 0.26),
                                               CGPoint(x: 0.74, y: 0.5), CGPoint(x: 0.68, y: 0.5), CGPoint(x: 0.68, y: 0.78)])
    /// Фасад с фронтоном («Улица в 360°»).
    static let gable = ProcessPolygon(points: [CGPoint(x: 0, y: 0.294), CGPoint(x: 0.5, y: 0), CGPoint(x: 1, y: 0.294), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)])
}

/// Горы на «картинке» рендера.
struct ProcessMountains: Shape {
    func path(in rect: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y) }
        var path = Path()
        path.move(to: p(0, 0.95)); path.addLine(to: p(0.3, 0.64)); path.addLine(to: p(0.6, 0.95)); path.closeSubpath()
        path.move(to: p(0.12, 0.95)); path.addLine(to: p(0.55, 0.45)); path.addLine(to: p(1, 0.95)); path.closeSubpath()
        return path
    }
}

/// Меридиан глобуса на долготе `longitude` (−π/2…π/2, видимая половина).
struct ProcessMeridian: Shape {
    var longitude: Double

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        var path = Path()
        let segments = 24
        for index in 0...segments {
            let t = -Double.pi / 2 + Double.pi * Double(index) / Double(segments)
            let point = CGPoint(x: center.x + radius * CGFloat(sin(longitude) * cos(t)), y: center.y + radius * CGFloat(sin(t)))
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }
}

// MARK: Прогноз по времени — единственное, что движется само между обновлениями

struct ProcessGhost: View {
    let interval: ClosedRange<Date>
    var circular: Bool
    let tint: Color
    var lineWidth: CGFloat = 3
    var barHeight: CGFloat = 4
    @Environment(\.processStaticGhost) var staticGhost

    var body: some View {
        if staticGhost {
            let total = interval.upperBound.timeIntervalSince(interval.lowerBound)
            let value = CGFloat(total > 0 ? min(1, max(0, Date().timeIntervalSince(interval.lowerBound) / total)) : 0)
            if circular {
                Circle().trim(from: 0, to: value)
                    .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(lineWidth / 2)
            } else {
                GeometryReader { geo in
                    Capsule().fill(tint).frame(width: geo.size.width * value)
                }
            }
        } else if circular {
            ProgressView(timerInterval: interval, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                .progressViewStyle(.circular)
                .tint(tint)
        } else {
            ProgressView(timerInterval: interval, countsDown: false) { EmptyView() } currentValueLabel: { EmptyView() }
                .progressViewStyle(.linear)
                .tint(tint)
                .scaleEffect(x: 1, y: barHeight / 4, anchor: .center)
        }
    }
}

/// Прогноз вокруг кольца. У старых процессов это главная шкала — на месте кольца. У новых — внешняя орбита-ореол
/// снаружи настоящего хода: системный круглый ProgressView по времени рисует свою толщину и занимает всю рамку,
/// поэтому на одной дорожке с кометой он не совпадёт — а снаружи читается как прогноз, который бежит впереди.
struct ProcessOrbitGhost: View {
    let interval: ClosedRange<Date>
    let legacy: Bool
    let tint: Color
    let size: CGFloat
    let line: CGFloat

    var body: some View {
        if legacy {
            ProcessGhost(interval: interval, circular: true, tint: tint, lineWidth: line)
                .frame(width: size, height: size)
        } else {
            ProcessGhost(interval: interval, circular: true, tint: tint, lineWidth: line * 0.6)
                .frame(width: size + 2 * line, height: size + 2 * line)
                .opacity(0.45)
        }
    }
}

// MARK: Знак функции — меняется при каждом обновлении (части загораются, плёнка заполняется, солнце встаёт)

struct ProcessMotif: View {
    let function: ProcessFunction
    let state: ProcessState
    let side: CGFloat
    @Environment(\.isLuminanceReduced) var dim
    @Environment(\.accessibilityReduceMotion) var calm

    var body: some View {
        let look = function.look
        Group {
            switch function {
            case .smeta: SmetaMotif(look: look, state: state, s: side, dim: dim)
            case .render: RenderMotif(look: look, state: state, s: side, dim: dim)
            case .design: DesignMotif(look: look, state: state, s: side)
            case .house360: House360Motif(look: look, state: state, s: side, dim: dim)
            case .housephotos: ApertureMotif(look: look, state: state, s: side)
            case .walk: FilmMotif(look: look, state: state, s: side, dim: dim, calm: calm)
            case .live360: GlobeMotif(look: look, state: state, s: side, dim: dim)
            case .street360: FacadeSunMotif(look: look, state: state, s: side, dim: dim, calm: calm)
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

/// Смета: лист-ведомость, строки заполняются одна за другой, по листу сверху вниз идёт линия сканера.
private struct SmetaMotif: View {
    let look: ProcessLook
    let state: ProcessState
    let s: CGFloat
    let dim: Bool
    private static let rows: [CGFloat] = [0.48, 0.40, 0.48, 0.34, 0.44]

    var body: some View {
        let p = state.shown
        ZStack {
            RoundedRectangle(cornerRadius: s * 0.08)
                .fill(Color.white.opacity(0.10))
                .overlay(RoundedRectangle(cornerRadius: s * 0.08).stroke(Color.white.opacity(0.55), lineWidth: 1))
                .frame(width: s * 0.68, height: s * 0.86)
            ProcessPolygon.corner
                .fill(Color.white.opacity(0.35))
                .frame(width: s * 0.18, height: s * 0.18)
                .offset(x: s * 0.25, y: -s * 0.34)
            VStack(alignment: .leading, spacing: s * 0.07) {
                ForEach(0..<Self.rows.count, id: \.self) { index in
                    let width = s * Self.rows[index]
                    let filled = CGFloat(min(1, max(0, p * Double(Self.rows.count) - Double(index))))
                    Capsule()
                        .fill(Color.white.opacity(0.18))
                        .frame(width: width, height: s * 0.06)
                        .overlay(alignment: .leading) {
                            Capsule().fill(look.fill).frame(width: width * filled, height: s * 0.06)
                        }
                }
            }
            .padding(.leading, s * 0.1)
            .padding(.top, s * 0.2)
            .frame(width: s * 0.68, height: s * 0.86, alignment: .topLeading)
            if !state.finished {
                Capsule()
                    .fill(LinearGradient(colors: [.clear, look.hi, .clear], startPoint: .leading, endPoint: .trailing))
                    .frame(width: s * 0.78, height: 1.5)
                    .shadow(color: dim ? .clear : look.hi, radius: dim ? 0 : 3)
                    .offset(y: -s * 0.43 + s * 0.86 * CGFloat(p))
            }
        }
    }
}

/// Рендер: картинка проявляется пикселями 4 × 4 в разброс, рядом искра волшебной палочки.
private struct RenderMotif: View {
    let look: ProcessLook
    let state: ProcessState
    let s: CGFloat
    let dim: Bool
    private static let order = [5, 10, 0, 15, 6, 9, 3, 12, 1, 14, 7, 8, 2, 13, 4, 11]

    var body: some View {
        let lit = state.lit(16)
        ZStack {
            grid(color: Color.white.opacity(0.08), lit: nil)
            ZStack {
                Rectangle().fill(look.sheen)
                ProcessMountains().fill(look.deep.opacity(0.6))
                Circle().fill(look.hi).frame(width: s * 0.18, height: s * 0.18).offset(x: -s * 0.22, y: -s * 0.2)
            }
            .frame(width: s, height: s)
            .mask { grid(color: .white, lit: lit) }
            if !state.finished {
                ProcessStar(points: 4, inner: 0.28)
                    .fill(Color.white)
                    .frame(width: s * 0.3, height: s * 0.3)
                    .shadow(color: dim ? .clear : look.hi, radius: dim ? 0 : 4)
                    .offset(x: s * 0.42, y: -s * 0.42)
            }
        }
    }

    private func grid(color: Color, lit: Int?) -> some View {
        let cell = s * 0.2
        let step = s * 0.2467
        return ZStack {
            ForEach(0..<16, id: \.self) { index in
                let rank = Self.order.firstIndex(of: index) ?? index
                let on: Double = (lit == nil || rank < (lit ?? 0)) ? 1 : 0
                RoundedRectangle(cornerRadius: cell * 0.22)
                    .fill(color)
                    .frame(width: cell, height: cell)
                    .offset(x: (CGFloat(index % 4) - 1.5) * step, y: (CGFloat(index / 4) - 1.5) * step)
                    .opacity(on)
            }
        }
        .frame(width: s, height: s)
    }
}

/// Дизайн-презентация: три слайда раскрываются веером и загораются по мере готовых фото.
private struct DesignMotif: View {
    let look: ProcessLook
    let state: ProcessState
    let s: CGFloat

    var body: some View {
        let units = state.units(.design)
        let lit = state.isDone ? 3 : Int((Double(state.lit(units)) / Double(max(1, units)) * 3).rounded(.down))
        let spread = 5 + 13 * state.shown
        ZStack {
            // Сначала левый и правый, сверху — передний; загораются: левый, правый, передний.
            ForEach([0, 2, 1], id: \.self) { index in
                let rank = index == 0 ? 0 : (index == 2 ? 1 : 2)
                let on = rank < lit
                let front = index == 1 && !state.finished
                RoundedRectangle(cornerRadius: s * 0.07)
                    .fill(ProcessPalette.emeraldLight)
                    .overlay(RoundedRectangle(cornerRadius: s * 0.07).fill(on ? AnyShapeStyle(look.sheen) : AnyShapeStyle(Color.white.opacity(0.12))))
                    .overlay {
                        ZStack {
                            Capsule().fill(Color.white.opacity(0.5)).frame(width: s * 0.5, height: 1.2).offset(y: s * 0.05)
                            Circle().fill(Color.white).frame(width: s * 0.08, height: s * 0.08).offset(x: -s * 0.16, y: -s * 0.08)
                        }
                        .opacity(on ? 1 : 0)
                    }
                    .overlay(RoundedRectangle(cornerRadius: s * 0.07)
                        .stroke(front ? look.hi : Color.white.opacity(on ? 0.6 : 0.4), lineWidth: front ? 1.2 : 0.8))
                    .frame(width: s * 0.7, height: s * 0.5)
                    .rotationEffect(.degrees(Double(index - 1) * spread), anchor: .bottom)
                    .offset(y: s * 0.1)
            }
        }
    }
}

/// Дом в 360°: дом на орбите, по орбите летит камера-спутник, точки ракурсов загораются.
private struct House360Motif: View {
    let look: ProcessLook
    let state: ProcessState
    let s: CGFloat
    let dim: Bool

    var body: some View {
        let p = state.shown
        let units = state.units(.house360)
        let lit = state.lit(units)
        let cy = s * 0.1
        let camera = 2 * Double.pi * p
        ZStack {
            // Задняя половина орбиты — за домом.
            Ellipse().trim(from: 0.5, to: 1)
                .stroke(Color.white.opacity(0.22), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                .frame(width: s, height: s * 0.34).offset(y: cy)
            Ellipse().trim(from: 0.5, to: CGFloat(max(0.5, p)))
                .stroke(look.fill, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                .frame(width: s, height: s * 0.34).offset(y: cy)
            ProcessPolygon.house
                .fill(ProcessPalette.emeraldLight)
                .overlay(ProcessPolygon.house.fill(Color.white.opacity(0.14)))
                .overlay(ProcessPolygon.house.stroke(Color.white.opacity(0.75), style: StrokeStyle(lineWidth: 1.2, lineJoin: .round)))
                .overlay {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(state.isDone ? look.hi : Color.white.opacity(0.35))
                        .frame(width: s * 0.08, height: s * 0.16)
                        .offset(y: s * 0.2)
                }
                .frame(width: s, height: s)
                .zIndex(1)
            // Передняя половина — перед домом.
            Ellipse().trim(from: 0, to: 0.5)
                .stroke(Color.white.opacity(0.35), lineWidth: 1)
                .frame(width: s, height: s * 0.34).offset(y: cy)
                .zIndex(2)
            Ellipse().trim(from: 0, to: CGFloat(min(0.5, p)))
                .stroke(look.fill, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                .frame(width: s, height: s * 0.34).offset(y: cy)
                .zIndex(2)
            ForEach(0..<units, id: \.self) { index in
                let angle = 2 * Double.pi * Double(index) / Double(max(1, units))
                Circle()
                    .fill(index < lit ? look.hi : Color.white.opacity(0.3))
                    .frame(width: s * 0.05, height: s * 0.05)
                    .offset(x: s * 0.5 * CGFloat(cos(angle)), y: cy + s * 0.17 * CGFloat(sin(angle)))
                    .zIndex(sin(angle) < 0 ? 0.5 : 2)
            }
            if !state.finished {
                Circle()
                    .fill(look.hi)
                    .frame(width: s * 0.12, height: s * 0.12)
                    .shadow(color: dim ? .clear : look.hi, radius: dim ? 0 : 3)
                    .offset(x: s * 0.5 * CGFloat(cos(camera)), y: cy + s * 0.17 * CGFloat(sin(camera)))
                    .zIndex(sin(camera) < 0 ? 0.5 : 3)
            }
        }
    }
}

/// Фотореализм дома: диафрагма открывается по мере готовых кадров.
private struct ApertureMotif: View {
    let look: ProcessLook
    let state: ProcessState
    let s: CGFloat

    var body: some View {
        let open: CGFloat = state.isDone ? 0.85 : CGFloat(0.18 + 0.62 * state.shown)
        let ri = s * 0.43 * open
        ZStack {
            Circle().fill(Color.white.opacity(0.08)).frame(width: s * 0.86, height: s * 0.86)
            Circle().stroke(look.ring(1), lineWidth: s * 0.06).frame(width: s * 0.92, height: s * 0.92)
            ProcessHexagon()
                .fill(RadialGradient(colors: [look.hi, look.mid], center: .center, startRadius: 0, endRadius: max(1, ri)))
                .frame(width: 2 * ri, height: 2 * ri)
            ProcessBlades(inner: open)
                .stroke(Color.white.opacity(0.55), lineWidth: 1)
                .frame(width: s * 0.86, height: s * 0.86)
        }
    }
}

/// Кино-прогулка: плёнка, кадры заполняются, в конце — «плей».
private struct FilmMotif: View {
    let look: ProcessLook
    let state: ProcessState
    let s: CGFloat
    let dim: Bool
    let calm: Bool

    var body: some View {
        let units = state.units(.walk)
        let lit = state.isDone ? 3 : Int((Double(state.lit(units)) / Double(max(1, units)) * 3).rounded(.down))
        ZStack {
            RoundedRectangle(cornerRadius: s * 0.06)
                .fill(ProcessPalette.emeraldLight)
                .overlay(RoundedRectangle(cornerRadius: s * 0.06).fill(Color.white.opacity(0.10)))
                .overlay(RoundedRectangle(cornerRadius: s * 0.06).stroke(Color.white.opacity(0.35), lineWidth: 1))
                .frame(width: s * 0.96, height: s * 0.62)
            sprockets.offset(y: -s * 0.23)
            sprockets.offset(y: s * 0.23)
            HStack(spacing: s * 0.04) {
                ForEach(0..<3, id: \.self) { index in
                    let on = index < lit
                    let current = !state.finished && index == lit
                    ZStack {
                        RoundedRectangle(cornerRadius: s * 0.03)
                            .fill(on ? AnyShapeStyle(look.sheen) : AnyShapeStyle(Color.white.opacity(0.12)))
                        Capsule().fill(Color.white.opacity(0.55)).frame(width: s * 0.18, height: 1).offset(y: s * 0.04)
                            .opacity(on ? 1 : 0)
                        RoundedRectangle(cornerRadius: s * 0.03)
                            .stroke(look.hi, style: StrokeStyle(lineWidth: 1.2, dash: [2, 1.5]))
                            .opacity(current ? 1 : 0)
                    }
                    .frame(width: s * 0.26, height: s * 0.30)
                }
            }
            if state.isDone {
                ProcessPolygon.play
                    .fill(Color.white)
                    .frame(width: s * 0.22, height: s * 0.22)
                    .shadow(color: dim ? .clear : look.hi, radius: dim ? 0 : 4)
                    .offset(x: s * 0.02)
                    .transition(ProcessMotion.celebrate(calm))
            }
        }
        .rotationEffect(.degrees(-8))
    }

    private var sprockets: some View {
        HStack(spacing: s * 0.1025) {
            ForEach(0..<5, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 1).fill(ProcessPalette.emerald).frame(width: s * 0.09, height: s * 0.06)
            }
        }
    }
}

/// Живой рендер 360°: глобус-панорама, по меридиану на каждую готовую комнату.
private struct GlobeMotif: View {
    let look: ProcessLook
    let state: ProcessState
    let s: CGFloat
    let dim: Bool

    var body: some View {
        let count = min(8, max(3, state.units(.live360)))
        let lit = state.lit(count)
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [look.mid.opacity(0.35), look.deep.opacity(0.05)], center: UnitPoint(x: 0.35, y: 0.3),
                                     startRadius: 0, endRadius: s * 0.5))
                .overlay(Circle().stroke(Color.white.opacity(0.3), lineWidth: 1))
                .frame(width: s * 0.9, height: s * 0.9)
            Capsule().fill(Color.white.opacity(0.16)).frame(width: s * 0.84, height: 0.7)
            Capsule().fill(Color.white.opacity(0.16)).frame(width: s * 0.7, height: 0.7).offset(y: -s * 0.24)
            Capsule().fill(Color.white.opacity(0.16)).frame(width: s * 0.7, height: 0.7).offset(y: s * 0.24)
            ForEach(0..<count, id: \.self) { index in
                let longitude = -Double.pi / 2 + Double.pi * (Double(index) + 0.5) / Double(count)
                let on = index < lit
                let current = !state.finished && index == lit
                let color: Color = on ? look.hi : (current ? look.hi.opacity(0.8) : Color.white.opacity(0.16))
                let width: CGFloat = on ? 1.6 : (current ? 1.2 : 0.8)
                let dash: [CGFloat] = current ? [1.5, 2] : []
                ProcessMeridian(longitude: longitude)
                    .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round, dash: dash))
                    .shadow(color: on && !dim ? look.hi : .clear, radius: on && !dim ? 2 : 0)
                    .frame(width: s * 0.9, height: s * 0.9)
            }
        }
    }
}

/// Улица в 360°: фасад, над ним по дуге встаёт солнце, окна загораются; в конце — лучи.
private struct FacadeSunMotif: View {
    let look: ProcessLook
    let state: ProcessState
    let s: CGFloat
    let dim: Bool
    let calm: Bool

    var body: some View {
        let p = state.shown
        let horizon = s * 0.32
        let radius = s * 0.45
        let theta = Double.pi + Double.pi * p
        let sunX = radius * CGFloat(cos(theta))
        let sunY = horizon + radius * CGFloat(sin(theta))
        let lit = state.lit(4)
        ZStack {
            Circle().trim(from: 0.5, to: 1)
                .stroke(Color.white.opacity(0.22), style: StrokeStyle(lineWidth: 1, dash: [1.5, 3]))
                .frame(width: 2 * radius, height: 2 * radius).offset(y: horizon)
            Circle().trim(from: 0.5, to: CGFloat(0.5 + 0.5 * p))
                .stroke(look.fill, style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
                .frame(width: 2 * radius, height: 2 * radius).offset(y: horizon)
            if state.isDone {
                ZStack {
                    ForEach(0..<8, id: \.self) { index in
                        Capsule().fill(look.hi).frame(width: 1.2, height: s * 0.07).offset(y: -s * 0.15)
                            .rotationEffect(.degrees(Double(index) * 45))
                    }
                }
                .offset(x: sunX, y: sunY)
                .transition(ProcessMotion.celebrate(calm))
            }
            Circle()
                .fill(RadialGradient(colors: [look.hi, look.mid], center: .center, startRadius: 0, endRadius: s * 0.08))
                .frame(width: s * 0.16, height: s * 0.16)
                .shadow(color: dim ? .clear : look.mid, radius: dim ? 0 : 4)
                .offset(x: sunX, y: sunY)
            Capsule().fill(Color.white.opacity(0.35)).frame(width: s * 0.96, height: 1).offset(y: horizon)
            ProcessPolygon.gable
                .fill(ProcessPalette.emeraldLight)
                .overlay(ProcessPolygon.gable.stroke(Color.white.opacity(0.7), style: StrokeStyle(lineWidth: 1, lineJoin: .round)))
                .frame(width: s * 0.4, height: s * 0.34)
                .offset(y: horizon - s * 0.17)
            ForEach(0..<4, id: \.self) { index in
                let on = index < lit
                RoundedRectangle(cornerRadius: 0.8)
                    .fill(on ? look.hi : Color.white.opacity(0.15))
                    .frame(width: s * 0.07, height: s * 0.07)
                    .shadow(color: on && !dim ? look.hi : .clear, radius: on && !dim ? 2 : 0)
                    .offset(x: CGFloat(index % 2 == 0 ? -1 : 1) * s * 0.12, y: index < 2 ? s * 0.135 : s * 0.235)
            }
            RoundedRectangle(cornerRadius: 0.8)
                .fill(Color.white.opacity(0.3))
                .frame(width: s * 0.06, height: s * 0.09)
                .offset(y: s * 0.275)
        }
    }
}

// MARK: Эмблема: кольцо-комета вокруг знака функции, «прогноз» ползёт сам, в конце — золотая печать со вспышкой

struct ProcessEmblem: View {
    let attributes: ProcessActivityAttributes
    let state: ProcessState
    var size: CGFloat = 52
    var aura: Bool = true
    @Environment(\.isLuminanceReduced) var dim
    @Environment(\.accessibilityReduceMotion) var calm

    var body: some View {
        let function = ProcessFunction(attributes)
        let look = function.look
        let tone = state.tone(look)
        let line = size * 0.075
        ZStack {
            if aura && !dim {
                Circle()
                    .fill(RadialGradient(colors: [tone.opacity(0.5), .clear], center: .center, startRadius: 0, endRadius: size * 0.72))
                    .frame(width: size * 1.45, height: size * 1.45)
            }
            if state.isDone && !dim {
                ProcessCelebration(look: look, size: size)
                    .transition(ProcessMotion.celebrate(calm))
            }
            Circle().stroke(Color.white.opacity(0.1), lineWidth: line).padding(line / 2)
            if let ghost = state.ghost, !dim || state.isLegacy {
                ProcessOrbitGhost(interval: ghost, legacy: state.isLegacy, tint: look.hi, size: size, line: line)
            }
            // В конце знак не гаснет: у каждой функции свой финал (плей у плёнки, лучи солнца, свет в двери…).
            ProcessMotif(function: function, state: state, side: size * 0.58)
                .grayscale(state.failed ? 1 : 0)
                .opacity(state.failed ? 0.45 : 1)
            // Значок функции — на ободе, под кольцом: голова кометы проходит поверх него.
            if !state.isDone {
                chip(tone: tone)
                    .transition(.opacity)
            }
            if state.showsReal {
                ProcessCometRing(look: look, state: state, size: size, line: line, dim: dim)
            }
            // Золотая печать — общий знак готового, на месте значка функции.
            if state.isDone {
                seal.transition(ProcessMotion.celebrate(calm))
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(attributes.title))
        .accessibilityValue(Text(verbatim: "\(state.percent)%"))
    }

    private var seal: some View {
        ZStack {
            ProcessStar(points: 24, inner: 0.86)
                .fill(ProcessPalette.goldGradient)
                .shadow(color: dim ? .clear : ProcessPalette.gold.opacity(0.8), radius: dim ? 0 : 4)
            Image(systemName: "checkmark")
                .font(.system(size: size * 0.17, weight: .heavy))
                .foregroundStyle(ProcessPalette.emerald)
        }
        .frame(width: size * 0.42, height: size * 0.42)
        .offset(x: size * 0.4, y: size * 0.4)
    }

    private func chip(tone: Color) -> some View {
        Circle()
            .fill(ProcessPalette.emerald)
            .overlay(Circle().stroke(tone, lineWidth: 1.2))
            .overlay(
                Image(systemName: ProcessFunction.glyph(attributes, state))
                    .font(.system(size: size * 0.16, weight: .bold))
                    .foregroundStyle(tone)
                    .contentTransition(.symbolEffect(.replace))
            )
            .frame(width: size * 0.32, height: size * 0.32)
            .offset(x: size * 0.44, y: size * 0.44)
    }
}

/// Настоящий ход кольцом: градиент к голове ярче, на голове — белая «комета».
private struct ProcessCometRing: View {
    let look: ProcessLook
    let state: ProcessState
    let size: CGFloat
    let line: CGFloat
    let dim: Bool

    var body: some View {
        let style: AnyShapeStyle = state.failed ? AnyShapeStyle(ProcessPalette.danger.opacity(0.85))
            : (state.isDone ? AnyShapeStyle(ProcessPalette.goldShine) : AnyShapeStyle(look.ring(state.shown)))
        ZStack {
            Circle().trim(from: 0, to: CGFloat(max(0.03, state.shown)))
                .stroke(style, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(line / 2)
            if !state.finished {
                Circle()
                    .fill(Color.white)
                    .frame(width: line * 1.5, height: line * 1.5)
                    .shadow(color: dim ? .clear : look.hi, radius: dim ? 0 : 3)
                    .offset(y: -size / 2 + line / 2)
                    .frame(width: size, height: size)
                    .rotationEffect(.degrees(360 * state.shown))
            }
        }
        .frame(width: size, height: size)
    }
}

/// Вспышка акцентного цвета и три искры вокруг печати.
private struct ProcessCelebration: View {
    let look: ProcessLook
    let size: CGFloat

    var body: some View {
        ZStack {
            ProcessBurst(rays: 12)
                .fill(RadialGradient(colors: [look.hi, look.mid.opacity(0)], center: .center, startRadius: size * 0.3, endRadius: size * 0.7))
                .frame(width: size * 1.35, height: size * 1.35)
            ProcessStar(points: 4, inner: 0.28).fill(Color.white)
                .frame(width: size * 0.18, height: size * 0.18).offset(x: size * 0.48, y: -size * 0.46)
            ProcessStar(points: 4, inner: 0.28).fill(look.hi)
                .frame(width: size * 0.12, height: size * 0.12).offset(x: -size * 0.5, y: -size * 0.2)
            ProcessStar(points: 4, inner: 0.28).fill(look.hi)
                .frame(width: size * 0.1, height: size * 0.1).offset(x: -size * 0.44, y: size * 0.44)
        }
        .accessibilityHidden(true)
    }
}

/// Маленькая эмблема — в свёрнутом острове и в самом маленьком виде.
struct ProcessMiniEmblem: View {
    let attributes: ProcessActivityAttributes
    let state: ProcessState
    var size: CGFloat = 24
    @Environment(\.accessibilityReduceMotion) var calm

    var body: some View {
        let look = ProcessFunction(attributes).look
        let line: CGFloat = 2.6
        ZStack {
            if !state.finished {
                Circle().stroke(Color.white.opacity(0.16), lineWidth: line).padding(line / 2)
                if let ghost = state.ghost {
                    ProcessOrbitGhost(interval: ghost, legacy: state.isLegacy, tint: look.hi, size: size, line: line)
                }
                if state.showsReal {
                    Circle().trim(from: 0, to: CGFloat(max(0.04, state.shown)))
                        .stroke(look.ring(state.shown), style: StrokeStyle(lineWidth: line, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(line / 2)
                }
            }
            if state.isDone {
                ZStack {
                    ProcessStar(points: 24, inner: 0.86)
                        .fill(ProcessPalette.goldGradient)
                        .frame(width: size - 1, height: size - 1)
                    Image(systemName: "checkmark")
                        .font(.system(size: size * 0.42, weight: .heavy))
                        .foregroundStyle(ProcessPalette.emerald)
                }
                .transition(ProcessMotion.celebrate(calm))
            } else {
                Image(systemName: ProcessFunction.glyph(attributes, state))
                    .font(.system(size: size * (state.failed ? 0.62 : 0.42), weight: .bold))
                    .foregroundStyle(state.failed ? ProcessPalette.danger : look.mid)
                    .contentTransition(.symbolEffect(.replace))
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(attributes.title))
        .accessibilityValue(Text(verbatim: "\(state.percent)%"))
    }
}

// MARK: Шкала: прогноз ползёт сам, настоящий ход — акцентный градиент с искрой, своя фактура у каждой функции

struct ProcessTrack: View {
    let attributes: ProcessActivityAttributes
    let state: ProcessState
    var height: CGFloat = 12
    @Environment(\.isLuminanceReduced) var dim

    var body: some View {
        let function = ProcessFunction(attributes)
        let look = function.look
        let style: AnyShapeStyle = state.failed ? AnyShapeStyle(ProcessPalette.danger.opacity(0.7))
            : (state.isDone ? AnyShapeStyle(ProcessPalette.goldGradient) : AnyShapeStyle(look.fill))
        ZStack(alignment: .leading) {
            Capsule().fill(Color.white.opacity(0.09))
            if let ghost = state.ghost, !dim || state.isLegacy {
                ProcessGhost(interval: ghost, circular: false, tint: look.hi, barHeight: height)
                    .opacity(state.isLegacy ? 1 : 0.38)
            }
            if state.showsReal {
                GeometryReader { geo in
                    Capsule()
                        .fill(style)
                        .frame(width: max(height, geo.size.width * CGFloat(state.shown)))
                        .overlay(alignment: .trailing) {
                            if !state.finished {
                                Capsule()
                                    .fill(Color.white.opacity(0.9))
                                    .frame(width: 3, height: height * 0.6)
                                    .padding(.trailing, 2)
                                    .shadow(color: dim ? .clear : look.hi, radius: dim ? 0 : 4)
                            }
                        }
                }
            }
            ProcessTrackTexture(function: function, units: state.units(function))
        }
        .frame(height: height)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }
}

/// Фактура шкалы: рулетка (смета), пиксели (рендер), стыки слайдов, градусы, кадры, перфорация плёнки, узлы комнат, разметка улицы.
struct ProcessTrackTexture: View {
    let function: ProcessFunction
    let units: Int

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            let graphite = GraphicsContext.Shading.color(ProcessPalette.emerald)
            switch function {
            case .smeta:
                for index in 1..<40 {
                    let x = w * CGFloat(index) / 40
                    let long = index % 5 == 0
                    var path = Path()
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: h * (long ? 0.62 : 0.34)))
                    context.stroke(path, with: .color(.black.opacity(long ? 0.28 : 0.16)), lineWidth: long ? 1 : 0.6)
                }
            case .render:
                var path = Path()
                var x = h
                while x < w {
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: h))
                    x += h
                }
                path.move(to: CGPoint(x: 0, y: h / 2))
                path.addLine(to: CGPoint(x: w, y: h / 2))
                context.stroke(path, with: .color(.black.opacity(0.22)), lineWidth: 0.8)
            case .design:
                context.fill(Self.dividers(units, w: w, h: h, width: 3), with: graphite)
            case .house360:
                for index in 1..<36 {
                    let x = w * CGFloat(index) / 36
                    let long = index % 9 == 0
                    var path = Path()
                    path.move(to: CGPoint(x: x, y: 0))
                    path.addLine(to: CGPoint(x: x, y: h * (long ? 0.62 : 0.34)))
                    context.stroke(path, with: .color(.black.opacity(long ? 0.25 : 0.16)), lineWidth: long ? 1 : 0.6)
                }
            case .housephotos:
                context.fill(Self.dividers(units, w: w, h: h, width: 2), with: graphite)
            case .walk:
                var holes = Path()
                var x: CGFloat = 2
                while x + 3 <= w {
                    holes.addRoundedRect(in: CGRect(x: x, y: 1.5, width: 3, height: 2), cornerSize: CGSize(width: 0.6, height: 0.6))
                    holes.addRoundedRect(in: CGRect(x: x, y: h - 3.5, width: 3, height: 2), cornerSize: CGSize(width: 0.6, height: 0.6))
                    x += 7
                }
                context.fill(holes, with: .color(.black.opacity(0.38)))
                context.fill(Self.dividers(units, w: w, h: h, width: 1.5), with: graphite)
            case .live360:
                var nodes = Path()
                let d = h * 0.55
                for index in 0..<max(1, units) {
                    let x = w * (CGFloat(index) + 0.5) / CGFloat(max(1, units))
                    nodes.addEllipse(in: CGRect(x: x - d / 2, y: (h - d) / 2, width: d, height: d))
                }
                context.stroke(nodes, with: .color(.black.opacity(0.35)), lineWidth: 1)
            case .street360:
                var dots = Path()
                var x: CGFloat = 3
                while x < w {
                    dots.addEllipse(in: CGRect(x: x - 0.75, y: h / 2 - 0.75, width: 1.5, height: 1.5))
                    x += 5
                }
                context.fill(dots, with: .color(.black.opacity(0.25)))
                context.fill(Self.dividers(units, w: w, h: h, width: 1.5), with: graphite)
            }
        }
        .allowsHitTesting(false)
    }

    private static func dividers(_ units: Int, w: CGFloat, h: CGFloat, width: CGFloat) -> Path {
        var path = Path()
        guard units > 1 else { return path }
        for index in 1..<units {
            let x = w * CGFloat(index) / CGFloat(units)
            path.addRect(CGRect(x: x - width / 2, y: 0, width: width, height: h))
        }
        return path
    }
}

// MARK: Шаги, подписи, время

/// Шаги: точки, текущая — капсула акцентного цвета.
struct ProcessStepDots: View {
    let state: ProcessState
    let look: ProcessLook

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<state.steps.count, id: \.self) { index in
                let done = state.finished || index < state.shownStep
                let current = !state.finished && index == state.shownStep
                Capsule()
                    .fill(current ? AnyShapeStyle(look.fill) : AnyShapeStyle(done ? look.mid.opacity(0.75) : Color.white.opacity(0.22)))
                    .frame(width: current ? 22 : 7, height: 7)
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.75), value: state.shownStep)
        .accessibilityHidden(true)
    }
}

/// «3/6 · Цены».
struct ProcessStepCaption: View {
    let state: ProcessState
    let look: ProcessLook

    var body: some View {
        if !state.steps.isEmpty, !state.finished {
            let index = state.shownStep
            Text(verbatim: "\(index + 1)/\(state.steps.count) · \(state.steps[index])")
                .font(.caption2.weight(.bold)).monospacedDigit().foregroundStyle(look.hi)
                .lineLimit(1)
                .contentTransition(.numericText(value: Double(index)))
        }
    }
}

/// Этап бегущей строкой: новый въезжает снизу.
struct ProcessStageTicker: View {
    let text: String
    var font: Font = .subheadline.weight(.semibold)
    var color: Color = .white.opacity(0.9)
    var height: CGFloat = 20
    /// Ошибку показываем в две строки — её надо прочитать.
    var lines: Int = 1
    @Environment(\.accessibilityReduceMotion) var calm

    /// Ошибка — мельче (две строки должны уместиться вместе с кнопкой), остальное — обычным шрифтом.
    static func font(_ state: ProcessState) -> Font { state.failed ? .footnote.weight(.semibold) : .subheadline.weight(.semibold) }

    var body: some View {
        ZStack(alignment: .leading) {
            Text(text)
                .font(font)
                .foregroundStyle(color)
                .lineLimit(lines)
                .fixedSize(horizontal: false, vertical: lines > 1)
                .id(text)
                .transition(ProcessMotion.push(calm))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: lines > 1 ? nil : height)
        .clipped()
    }
}

/// «47%» — прокручивается цифрами.
struct ProcessPercent: View {
    let state: ProcessState
    let look: ProcessLook
    var font: Font = .caption.weight(.bold)

    var body: some View {
        Text(verbatim: "\(state.percent)%")
            .font(font).monospacedDigit().foregroundStyle(look.hi)
            .contentTransition(.numericText(value: state.shown))
    }
}

/// Сколько идёт (тикает само); у старых процессов — «≈ обратный отсчёт»; в конце — галочка или знак ошибки.
struct ProcessElapsed: View {
    let state: ProcessState
    let look: ProcessLook
    var style: Font.TextStyle = .title3
    @Environment(\.accessibilityReduceMotion) var calm

    var body: some View {
        if state.isDone {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(style).weight(.bold)).foregroundStyle(ProcessPalette.gold)
                .transition(ProcessMotion.push(calm))
        } else if state.failed {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(style).weight(.bold)).foregroundStyle(ProcessPalette.danger)
                .transition(ProcessMotion.push(calm))
        } else if let began = state.began {
            HStack(spacing: 3) {
                Image(systemName: "clock").font(.caption2.weight(.bold)).foregroundStyle(Color.white.opacity(0.55))
                Text(began, style: .timer)
                    .font(.system(style, design: .rounded).weight(.bold)).monospacedDigit().foregroundStyle(look.hi)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 64, alignment: .trailing)
            }
        } else if let end = state.estimatedEnd, end > Date() {
            VStack(alignment: .trailing, spacing: 0) {
                Text(verbatim: "≈").font(.caption2).foregroundStyle(Color.white.opacity(0.6))
                Text(timerInterval: Date()...end, countsDown: true)
                    .font(.system(style, design: .rounded).weight(.bold)).monospacedDigit().foregroundStyle(look.hi)
                    .multilineTextAlignment(.trailing).frame(maxWidth: 70)
            }
        } else {
            ProcessPercent(state: state, look: look, font: .system(style, design: .rounded).weight(.bold))
        }
    }
}

/// Кнопка в конце: золотая «Открыть …»; при ошибке — спокойная красная обводка с той же подписью.
struct ProcessFinishCTA: View {
    let attributes: ProcessActivityAttributes
    let state: ProcessState
    @Environment(\.accessibilityReduceMotion) var calm

    var body: some View {
        Link(destination: ProcessActivityAttributes.url(attributes.kind, id: attributes.id, open: true)) {
            if state.failed {
                Label(state.action, systemImage: "arrow.up.forward.app")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(ProcessPalette.danger)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity).frame(height: 34)
                    .background(ProcessPalette.danger.opacity(0.12), in: Capsule())
                    .overlay(Capsule().stroke(ProcessPalette.danger.opacity(0.55), lineWidth: 1))
            } else {
                Label(state.action, systemImage: "arrow.up.forward.app.fill")
                    .font(.subheadline.weight(.bold)).foregroundStyle(ProcessPalette.emerald)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity).frame(height: 34)
                    .background(ProcessPalette.goldGradient, in: Capsule())
            }
        }
        .transition(state.failed ? .opacity : ProcessMotion.celebrate(calm))
    }
}

/// Под шкалой: проценты, шаги и «≈ ещё N мин»; в конце — кнопка.
struct ProcessFooter: View {
    let attributes: ProcessActivityAttributes
    let state: ProcessState

    var body: some View {
        let look = ProcessFunction(attributes).look
        if state.finished {
            ProcessFinishCTA(attributes: attributes, state: state)
        } else {
            HStack(spacing: 0) {
                ProcessPercent(state: state, look: look)
                Spacer(minLength: 6)
                if (2...8).contains(state.steps.count) {
                    ProcessStepDots(state: state, look: look)
                }
                Spacer(minLength: 6)
                if let remaining = state.remaining {
                    Text(remaining).font(.caption.weight(.semibold)).foregroundStyle(Color.white.opacity(0.72)).lineLimit(1)
                }
            }
            .frame(height: 16)
        }
    }
}

// MARK: Области Dynamic Island (их же показывает снимок в приложении)

struct ProcessCompactLeading: View {
    let attributes: ProcessActivityAttributes
    let state: ProcessState

    var body: some View { ProcessMiniEmblem(attributes: attributes, state: state, size: 24) }
}

/// Справа в свёрнутом острове: сколько идёт (тикает само), у старых — кольцо по времени; в конце — галочка.
struct ProcessCompactTrailing: View {
    let attributes: ProcessActivityAttributes
    let state: ProcessState
    @Environment(\.accessibilityReduceMotion) var calm

    var body: some View {
        let look = ProcessFunction(attributes).look
        if state.isDone {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 16, weight: .bold)).foregroundStyle(ProcessPalette.gold)
                .transition(ProcessMotion.push(calm))
        } else if state.failed {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 16, weight: .bold)).foregroundStyle(ProcessPalette.danger)
                .transition(ProcessMotion.push(calm))
        } else if let began = state.began {
            Text(began, style: .timer)
                .font(.caption.weight(.bold)).monospacedDigit().foregroundStyle(look.mid)
                .multilineTextAlignment(.trailing)
                .frame(width: 46, alignment: .trailing)
        } else if let ghost = state.ghost {
            ProcessGhost(interval: ghost, circular: true, tint: look.mid, lineWidth: 2.5)
                .frame(width: 20, height: 20)
        } else {
            ProcessPercent(state: state, look: look)
        }
    }
}

struct ProcessMinimalView: View {
    let attributes: ProcessActivityAttributes
    let state: ProcessState

    var body: some View { ProcessMiniEmblem(attributes: attributes, state: state, size: 22) }
}

struct ProcessExpandedLeading: View {
    let attributes: ProcessActivityAttributes
    let state: ProcessState

    var body: some View {
        ProcessEmblem(attributes: attributes, state: state, size: 52)
            .padding(.leading, 6)
            .padding(.top, 4)
    }
}

struct ProcessExpandedTrailing: View {
    let attributes: ProcessActivityAttributes
    let state: ProcessState

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            ProcessCloseButton(id: attributes.id, label: state.hide)
            ProcessElapsed(state: state, look: ProcessFunction(attributes).look, style: .title3)
        }
        .padding(.trailing, 4)
    }
}

struct ProcessExpandedCenter: View {
    let attributes: ProcessActivityAttributes
    let state: ProcessState

    var body: some View {
        VStack(spacing: 2) {
            Text(attributes.title).font(.headline.weight(.bold)).foregroundStyle(.white).lineLimit(1)
            ProcessStepCaption(state: state, look: ProcessFunction(attributes).look)
        }
    }
}

/// Низ развёрнутого острова: этап бегущей строкой, шкала, проценты/шаги/«осталось» или кнопка.
struct ProcessIslandBottom: View {
    let attributes: ProcessActivityAttributes
    let state: ProcessState

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ProcessStageTicker(text: state.stage, font: ProcessStageTicker.font(state), lines: state.failed ? 2 : 1)
            // В конце шкалу заменяет кнопка (ход виден на кольце эмблемы) — карточка ошибки с текстом в две строки
            // так остаётся в пределах 160 pt.
            if !state.finished {
                ProcessTrack(attributes: attributes, state: state, height: 12)
                    .transition(.opacity)
            }
            ProcessFooter(attributes: attributes, state: state)
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }
}

/// «×» в Dynamic Island и на экране блокировки: карточка не нужна — убрать её. Сама работа продолжается,
/// результат будет в приложении (кадры и видео — ещё и в «Мои файлы»).
struct CloseProcessActivityIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Скрыть"
    static let isDiscoverable = false
    @Parameter(title: "Процесс") var id: String

    init() {}
    init(id: String) { self.id = id }

    func perform() async throws -> some IntentResult {
        for activity in Activity<ProcessActivityAttributes>.activities where activity.attributes.id == id {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        return .result()
    }
}

struct ProcessCloseButton: View {
    let id: String
    let label: String

    var body: some View {
        Button(intent: CloseProcessActivityIntent(id: id)) {
            Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(.white.opacity(0.8))
                .frame(width: 26, height: 26).background(.white.opacity(0.14), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }
}

/// Тонкая чертёжная сетка — фон экрана блокировки.
struct ProcessBlueprint: View {
    var body: some View {
        Canvas { context, size in
            let step: CGFloat = 14
            var path = Path()
            var x: CGFloat = 0
            while x <= size.width { path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: size.height)); x += step }
            var y: CGFloat = 0
            while y <= size.height { path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: size.width, y: y)); y += step }
            context.stroke(path, with: .color(.white.opacity(0.05)), lineWidth: 0.5)
        }
    }
}

/// Фон экрана блокировки: чертёжная сетка, мягкое свечение цвета функции (в конце — золото, при ошибке — красное),
/// сверху — тонкая линия акцента.
struct ProcessLockBackdrop: View {
    let look: ProcessLook
    let state: ProcessState
    @Environment(\.isLuminanceReduced) var dim

    var body: some View {
        let tone: Color = state.failed ? ProcessPalette.danger.opacity(0.6) : (state.isDone ? ProcessPalette.gold : look.mid)
        let hairline: AnyShapeStyle = state.failed ? AnyShapeStyle(ProcessPalette.danger)
            : (state.isDone ? AnyShapeStyle(ProcessPalette.goldGradient) : AnyShapeStyle(look.fill))
        ZStack(alignment: .top) {
            ProcessBlueprint()
            if !dim {
                RadialGradient(colors: [tone.opacity(0.30), .clear], center: UnitPoint(x: 0.1, y: 0.2), startRadius: 4, endRadius: 220)
                LinearGradient(colors: [.clear, tone.opacity(0.08)], startPoint: .top, endPoint: .bottom)
            }
            Rectangle().fill(hairline).frame(height: 1.5).opacity(0.7)
        }
        .accessibilityHidden(true)
    }
}

struct ProcessLockScreenView: View {
    let attributes: ProcessActivityAttributes
    let state: ProcessState

    var body: some View {
        let look = ProcessFunction(attributes).look
        HStack(alignment: .top, spacing: 14) {
            ProcessEmblem(attributes: attributes, state: state, size: 62)
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .center, spacing: 6) {
                    Text(attributes.title).font(.headline.weight(.bold)).foregroundStyle(.white).lineLimit(1)
                    Spacer(minLength: 6)
                    ProcessElapsed(state: state, look: look, style: .title3)
                    ProcessCloseButton(id: attributes.id, label: state.hide)
                }
                HStack(alignment: .center, spacing: 6) {
                    ProcessStageTicker(text: state.stage, font: ProcessStageTicker.font(state), color: .white.opacity(0.85), height: 18,
                                       lines: state.failed ? 2 : 1)
                    ProcessStepCaption(state: state, look: look)
                }
                // В конце шкалу заменяет кнопка: ошибка в две строки + кнопка укладываются в 160 pt.
                if !state.finished {
                    ProcessTrack(attributes: attributes, state: state, height: 15)
                        .transition(.opacity)
                }
                ProcessFooter(attributes: attributes, state: state)
            }
        }
        .padding(16)
        .background(ProcessLockBackdrop(look: look, state: state))
    }
}
