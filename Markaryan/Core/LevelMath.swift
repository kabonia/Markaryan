import Foundation

// MARK: - Уровень: вся арифметика строительного уровня — без датчика, звука и экрана (Tests/Level)
// Датчик и звук — Core/LevelSensor.swift, рисунок инструмента — Views/LevelInstrument.swift, экран — Views/LevelView.swift.
//
// Оси — как у CoreMotion: x вправо, y к верхнему краю телефона, z из экрана. Вместо «вниз» (сила тяжести) везде стоит
// «вверх» — туда же всплывает пузырёк, поэтому знаки читаются сразу. Правило одно на все режимы: пузырёк ушёл к той
// стороне, которая выше нужного, — поднимать надо противоположную. Углы — в градусах.

/// Что меряет телефон в этом положении.
enum LevelMode: String, Codable, CaseIterable, Sendable {
    /// Плашмя: пол, стол, поддон — круглый глазок, две оси.
    case flat
    /// На ребре: полка, подоконник, труба — пузырёк вдоль телефона.
    case horizon
    /// Торцом: стена, косяк, стойка — отклонение от отвеса.
    case plumb
}

/// Какая сторона телефона сверху. Значение — на сколько градусов по часовой повернуть надписи, чтобы их читали прямо.
enum LevelTurn: Int, Codable, CaseIterable, Sendable {
    /// Стоит как обычно.
    case upright = 0
    /// Сверху правый бок.
    case right = 90
    case upsideDown = 180
    /// Сверху левый бок.
    case left = 270

    /// Телефон лежит на боку — экрану нужна «альбомная» раскладка.
    var isSide: Bool { self == .right || self == .left }
}

/// Край, как его видит человек перед экраном: «дальний» — от себя, «ближний» — к себе.
enum LevelSide: String, Codable, CaseIterable, Sendable {
    case right, farRight, far, farLeft, left, nearLeft, near, nearRight

    /// Направление края: градусы против часовой от «вправо».
    var angle: Double { Double(Self.allCases.firstIndex(of: self) ?? 0) * 45 }
}

/// Что сделать, чтобы стало как надо.
enum LevelFix: Hashable, Sendable {
    /// Плашмя и на ребре: поднять этот край.
    case lift(LevelSide)
    /// Отвес: сдвинуть верх в эту сторону.
    case top(LevelSide)

    var side: LevelSide {
        switch self {
        case .lift(let side), .top(let side): return side
        }
    }
}

/// Нужный уклон: ноль на экране — он, а не горизонт.
///
/// Откуда числа (проверено 22.12.2026):
/// • трубы — СП 30.13330.2020 «Внутренний водопровод и канализация зданий», п. 17.3: отводы от раковин, ванн и унитазов
///   к стояку прокладывают с уклоном 0,03 при диаметре 40–50 мм и 0,02 при 75–100 мм (наружный диаметр 110 мм);
/// • пол в душе — тот же СП, п. 17.9: 0,01–0,02 в сторону лотка или трапа. Берём верх, 2 %: вода уходит увереннее,
///   и это же нижняя граница американских норм (IRC P2709: не меньше ¼″ на фут).
/// Проект или договор требует другого — «Свой».
enum LevelSlope: Hashable, Codable, Sendable {
    case level, shower, pipe50, pipe110
    /// Проценты.
    case custom(Double)

    /// Готовые значения по порядку на экране; «Свой» — отдельно.
    static let presets: [LevelSlope] = [.level, .shower, .pipe50, .pipe110]
    /// Что можно задать вручную, %: от едва заметного до крутого пандуса и кровли 45°.
    static let customRange: ClosedRange<Double> = 0.1...100

    var percent: Double {
        switch self {
        case .level: return 0
        case .shower, .pipe110: return 2
        case .pipe50: return 3
        case .custom(let value): return min(max(value, 0), Self.customRange.upperBound)
        }
    }

    var degrees: Double { LevelMath.degrees(percent: percent) }
    var isLevel: Bool { percent == 0 }
    var isCustom: Bool {
        if case .custom = self { return true }
        return false
    }
}

/// В чём показывать число. Касание — следующая.
enum LevelUnit: String, Codable, CaseIterable, Sendable {
    case degrees, perMeter, percent

    var next: LevelUnit {
        let all = Self.allCases
        return all[((all.firstIndex(of: self) ?? 0) + 1) % all.count]
    }
}

// MARK: - Углы и единицы

enum LevelMath {
    /// Круче этого «миллиметры на метр» и проценты уже ничего не говорят — остаются градусы.
    static let steepest = 45.0

    static func degrees(_ radians: Double) -> Double { radians * 180 / .pi }
    static func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }

    /// Перепад на метр длины, мм: 0,4° — 7 мм.
    static func millimeters(_ degrees: Double) -> Double { tan(radians(min(abs(degrees), 89))) * 1000 }
    static func percent(_ degrees: Double) -> Double { millimeters(degrees) / 10 }
    static func degrees(percent: Double) -> Double { degrees(atan(percent / 100)) }
    static func degrees(millimeters: Double) -> Double { degrees(atan(millimeters / 1000)) }

    static func length(_ v: SIMD3<Double>) -> Double { (v * v).sum().squareRoot() }
    static func length(_ v: SIMD2<Double>) -> Double { (v * v).sum().squareRoot() }

    /// «Вверх» по показанию датчика. Телефон падает или датчик молчит — силы тяжести нет, угла тоже нет.
    static func up(gravity: SIMD3<Double>) -> SIMD3<Double>? {
        let size = length(gravity)
        guard size.isFinite, size > 0.3 else { return nil }
        return -gravity / size
    }

    /// Угол между направлениями.
    static func angle(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
        let size = length(a) * length(b)
        guard size > 0 else { return 0 }
        return degrees(acos(min(1, max(-1, (a * b).sum() / size))))
    }

    /// То же направление в осях того, что на экране (`turn` — куда экран уже повёрнут относительно телефона).
    static func turned(_ v: SIMD3<Double>, by turn: LevelTurn) -> SIMD3<Double> {
        switch turn {
        case .upright: return v
        case .right: return SIMD3(-v.y, v.x, v.z)
        case .upsideDown: return SIMD3(-v.x, -v.y, v.z)
        case .left: return SIMD3(v.y, -v.x, v.z)
        }
    }

    /// Обратно: из осей экрана — в оси телефона.
    static func unturned(_ v: SIMD3<Double>, by turn: LevelTurn) -> SIMD3<Double> {
        switch turn {
        case .right: return turned(v, by: .left)
        case .left: return turned(v, by: .right)
        case .upright, .upsideDown: return turned(v, by: turn)
        }
    }

    /// Поворот, который переводит направление `normal` ровно «из экрана»: им выправляем телефон, лежащий на камере.
    static func straightened(_ v: SIMD3<Double>, normal: SIMD3<Double>) -> SIMD3<Double> {
        let axis = SIMD3<Double>(0, 0, 1)
        let sum = normal + axis
        let scale = 1 + normal.z
        guard scale > 1e-6 else { return v }
        let back = sum * ((sum * v).sum() / scale)
        let forth = axis * (2 * (normal * v).sum())
        return v - back + forth
    }

    /// Плашмя: наклон по двум осям. x > 0 — правый край выше, y > 0 — выше дальний. Длина вектора — сам угол.
    static func flatTilt(_ up: SIMD3<Double>) -> SIMD2<Double> {
        let side = SIMD2(up.x, up.y)
        let size = length(side)
        guard size > 1e-9 else { return .zero }
        return side / size * degrees(atan2(size, abs(up.z)))
    }

    /// На ребре и торцом: наклон вдоль экрана, > 0 — правый край выше. Наклон телефона на себя и от себя сюда не
    /// попадает: ребро лежит на полке (бок прижат к стене) всей длиной, и важен только поворот в плоскости экрана.
    static func edgeTilt(_ up: SIMD3<Double>, turn: LevelTurn) -> Double {
        degrees(asin(min(1, max(-1, turned(up, by: turn).x))))
    }

    /// Куда в глазке и трубке уходит пузырёк: −1…1 от середины до края. Около нуля чувствительно (0,2° уже видно),
    /// дальше сжимается — пузырёк упирается в край плавно, как в настоящей колбе.
    static func travel(_ degrees: Double) -> Double { tanh(degrees / 2.6) }

    /// Место пузырька для отклонения по двум осям: направление то же, расстояние — по `travel`.
    static func place(_ offset: SIMD2<Double>) -> SIMD2<Double> {
        let size = length(offset)
        return size > 1e-9 ? offset / size * travel(size) : .zero
    }

    /// Показание датчика для заданного положения — для снимков экрана и тестов.
    static func gravity(mode: LevelMode, turn: LevelTurn = .upright, tilt: SIMD2<Double>) -> SIMD3<Double> {
        if mode == .flat {
            let size = length(tilt)
            guard size > 0 else { return SIMD3(0, 0, -1) }
            let side = tilt / size * sin(radians(size))
            return SIMD3(-side.x, -side.y, -cos(radians(size)))
        }
        let up = SIMD3(sin(radians(tilt.x)), cos(radians(tilt.x)), 0)
        return -unturned(up, by: turn)
    }
}

// MARK: - Положение телефона

/// Лежит или стоит и какой стороной вверх. Границы — с запасом: пока телефон у самой границы, экран не мигает.
struct LevelPose: Equatable, Sendable {
    /// Ложится, когда до горизонтали меньше 35°, и поднимается, когда больше 55°.
    static let lies = 35.0
    static let stands = 55.0
    /// На сколько перевалить за 45°, чтобы сменилась верхняя сторона.
    static let margin = 10.0

    private(set) var isFlat: Bool?
    private(set) var turn = LevelTurn.upright

    /// `up` — в осях экрана.
    mutating func add(_ up: SIMD3<Double>) {
        let lean = LevelMath.degrees(acos(min(1, abs(up.z))))
        let first = isFlat == nil
        if let flat = isFlat {
            if flat, lean > Self.stands { isFlat = false }
            if !flat, lean < Self.lies { isFlat = true }
        } else {
            isFlat = lean < 45
        }
        // У лежащего телефона верхней стороны нет — помним прежнюю.
        guard isFlat == false else {
            if first { turn = .upright }
            return
        }
        let angle = LevelMath.degrees(atan2(up.x, up.y))
        let off = Self.wrapped(angle - Double(turn.rawValue))
        guard abs(off) > (first ? 45 : 45 + Self.margin) else { return }
        let quarter = (Int((angle / 90).rounded()) % 4 + 4) % 4
        turn = LevelTurn(rawValue: quarter * 90) ?? .upright
    }

    /// Угол в пределах ±180.
    static func wrapped(_ angle: Double) -> Double {
        let value = angle.truncatingRemainder(dividingBy: 360)
        return value > 180 ? value - 360 : (value < -180 ? value + 360 : value)
    }

    /// Режим по положению. Закреплённый — главный. Уклон бывает у того, что лежит (труба, полка, пол), поэтому, пока
    /// он задан, телефон торцом меряет горизонт, а не отвес.
    func mode(slope: LevelSlope, pinned: LevelMode?) -> LevelMode {
        if let pinned { return pinned }
        if isFlat != false { return .flat }
        return turn.isSide || !slope.isLevel ? .horizon : .plumb
    }
}

// MARK: - Сглаживание, порог, число, пузырёк, звук

/// Сглаживание без запаздывания (фильтр «1 €», Casiez и др., 2012): телефон лежит — гасит дрожь датчика и руки,
/// двигается — почти не отстаёт. Чем быстрее поворот, тем выше частота среза.
struct LevelFilter: Sendable {
    /// Частота среза в покое, Гц, и её прибавка на каждую единицу скорости (рад/с).
    static let rest = 1.1
    static let gain = 42.0
    /// Частота среза самой скорости, Гц.
    static let speedCut = 1.5

    private var value: SIMD3<Double>?
    private var speed = SIMD3<Double>.zero
    private var time = 0.0

    mutating func add(_ new: SIMD3<Double>, at now: TimeInterval) -> SIMD3<Double> {
        let step = now - time
        // Первое показание, пропуск больше полсекунды (вернулись из другого приложения) — с чистого листа.
        guard let old = value, step > 0, step < 0.5 else {
            if value != nil, step == 0 { return value ?? new }
            value = new
            speed = .zero
            time = now
            return new
        }
        time = now
        let raw = (new - old) / step
        speed += (raw - speed) * Self.share(cut: Self.speedCut, step: step)
        let cut = Self.rest + Self.gain * LevelMath.length(speed)
        let mixed = old + (new - old) * Self.share(cut: cut, step: step)
        let result = mixed / max(LevelMath.length(mixed), 1e-9)
        value = result
        return result
    }

    private static func share(cut: Double, step: Double) -> Double {
        let lag = 1 / (2 * .pi * cut)
        return step / (step + lag)
    }
}

/// «Ровно»: включается, когда отклонение продержалось в пороге четверть секунды (телефон не просто пронесли мимо
/// нуля), и гаснет только за вторым, большим порогом — толчок и слово не дребезжат.
struct LevelGate: Equatable, Sendable {
    static let enter = 0.15
    static let leave = 0.25
    static let dwell = 0.25

    private(set) var isOn = false
    private var since: TimeInterval?

    @discardableResult mutating func add(_ deviation: Double, at time: TimeInterval) -> Bool {
        if isOn {
            if deviation > Self.leave { reset() }
            return isOn
        }
        guard deviation <= Self.enter else {
            since = nil
            return false
        }
        if let since, time >= since {
            isOn = time - since >= Self.dwell
        } else {
            since = time
        }
        return isOn
    }

    mutating func reset() {
        isOn = false
        since = nil
    }
}

/// Число, которое не мигает между «0,4» и «0,5»: меняется, только когда значение ушло от показанного дальше чем на
/// 0,7 шага.
struct LevelDigits: Equatable, Sendable {
    private var shown: Double?

    mutating func add(_ value: Double, step: Double) -> Double {
        if let shown, abs(value - shown) < step * 0.7 { return shown }
        let next = (value / step).rounded() * step
        shown = next
        return next
    }

    mutating func reset() { shown = nil }
}

/// Один угол сразу во всех единицах — каждое число со своим запасом от мигания.
struct LevelDial: Equatable, Sendable {
    struct Reading: Equatable, Sendable {
        var degrees = 0.0
        var millimeters = 0.0
        var percent = 0.0
    }

    private var degrees = LevelDigits()
    private var millimeters = LevelDigits()
    private var percent = LevelDigits()

    mutating func add(_ angle: Double) -> Reading {
        let size = abs(angle)
        return Reading(degrees: degrees.add(size, step: 0.1),
                       millimeters: millimeters.add(LevelMath.millimeters(size), step: 1),
                       percent: percent.add(LevelMath.percent(size), step: 0.1))
    }

    mutating func reset() { self = LevelDial() }
}

/// Пузырёк в вязкой жидкости: догоняет своё место плавно, без пружинной дрожи. Положение −1…1.
struct LevelBubble: Equatable, Sendable {
    /// Собственная частота, рад/с: место занимает примерно за четверть секунды.
    static let pace = 15.0
    private static let pull = pace * pace
    private static let drag = pace * 2

    var place = SIMD2<Double>.zero
    private(set) var speed = SIMD2<Double>.zero

    /// Сразу на место — первый кадр и «Уменьшение движения».
    mutating func jump(to target: SIMD2<Double>) {
        place = target
        speed = .zero
    }

    mutating func move(to target: SIMD2<Double>, step: TimeInterval) {
        guard step.isFinite, step > 0 else { return }
        guard step < 0.5 else { return jump(to: target) }
        // Короткими шагами: и при пропущенных кадрах движение то же самое.
        var left = step
        while left > 0 {
            let dt = min(left, 1.0 / 240)
            let pull = (target - place) * Self.pull
            let drag = speed * Self.drag
            speed += (pull - drag) * dt
            place += speed * dt
            left -= dt
        }
    }

    /// Дошёл — можно не перерисовывать.
    func rests(at target: SIMD2<Double>) -> Bool {
        LevelMath.length(target - place) < 0.0008 && LevelMath.length(speed) < 0.004
    }
}

/// Звук: чем ближе к ровному, тем чаще. Ровно — уже не щелчки, а ровный тон (решает экран).
enum LevelBeep {
    static let fastest = 0.13
    static let slowest = 1.1
    /// От этого отклонения и дальше — самые редкие.
    static let far = 10.0

    /// Пауза между сигналами. По логарифму: на стремянке важна разница между 0,3° и 1°, а не между 8° и 9°.
    static func period(_ deviation: Double) -> TimeInterval {
        let near = LevelGate.enter
        let value = min(max(deviation, near), far)
        return fastest + (slowest - fastest) * log(value / near) / log(far / near)
    }
}

/// Короткий звук прямо из формулы, без файлов: WAV, 16 бит, один канал.
enum LevelTone {
    static let rate = 44_100

    /// `loop` — звук повторяется без щелчка на стыке: целое число колебаний и ровная громкость. Иначе — мягкие края.
    static func wav(hertz: Double, seconds: Double, loop: Bool = false, volume: Double = 0.8) -> Data {
        let count = max(1, Int((seconds * Double(rate)).rounded()))
        let turns = loop ? (hertz * seconds).rounded() : hertz * seconds
        let fade = min(Double(count) / 2, 0.006 * Double(rate))
        var data = header(bytes: count * 2)
        for index in 0..<count {
            let edge = min(Double(index), Double(count - 1 - index)) / fade
            let soft = loop || edge >= 1 ? 1 : 0.5 - 0.5 * cos(.pi * edge)
            let value = sin(2 * .pi * turns * Double(index) / Double(count)) * soft * volume
            let sample = Int16((min(max(value, -1), 1) * Double(Int16.max)).rounded())
            append(UInt16(bitPattern: sample), to: &data)
        }
        return data
    }

    private static func header(bytes: Int) -> Data {
        var data = Data("RIFF".utf8)
        append(UInt32(36 + bytes), to: &data)
        data.append(Data("WAVEfmt ".utf8))
        append(UInt32(16), to: &data)
        append(UInt16(1), to: &data)
        append(UInt16(1), to: &data)
        append(UInt32(rate), to: &data)
        append(UInt32(rate * 2), to: &data)
        append(UInt16(2), to: &data)
        append(UInt16(16), to: &data)
        data.append(Data("data".utf8))
        append(UInt32(bytes), to: &data)
        return data
    }

    private static func append<Number: FixedWidthInteger>(_ number: Number, to data: inout Data) {
        withUnsafeBytes(of: number.littleEndian) { data.append(contentsOf: $0) }
    }
}

// MARK: - Настройка в два положения

/// Поправка этого телефона. Плашмя и на ребре — отдельно: плашмя мешает выпуклая камера, на ребре — только сам датчик.
struct LevelCalibration: Codable, Equatable, Sendable {
    /// Плашмя: куда смотрит «вверх» ровного стола в осях телефона. nil — не настроено.
    var flat: SIMD3<Double>?
    var flatDate: Date?
    /// На ребре: сколько датчик прибавляет к наклону вдоль экрана.
    var edge: Double?
    var edgeDate: Date?

    /// Больше такой поправки не бывает: выпуклая камера даёт до 2–3°, датчик — до 1°. Больше — телефон сдвинули.
    static let flatLimit = 6.0
    static let edgeLimit = 3.0

    var isEmpty: Bool { flat == nil && edge == nil }

    /// Размер поправки плашмя.
    var flatDegrees: Double? { flat.map { LevelMath.angle($0, SIMD3(0, 0, 1)) } }

    func isSet(for mode: LevelMode) -> Bool { mode == .flat ? flat != nil : edge != nil }

    /// Сохранённое, но испорченное (не единичный вектор, поправка не по размеру) — как не настроенное.
    var checked: LevelCalibration {
        var copy = self
        if let flat, !(abs(LevelMath.length(flat) - 1) < 0.01 && (flatDegrees ?? 90) <= Self.flatLimit) {
            copy.flat = nil
            copy.flatDate = nil
        }
        if let edge, !(abs(edge) <= Self.edgeLimit) {
            copy.edge = nil
            copy.edgeDate = nil
        }
        return copy
    }
}

/// Показание датчика: время, сила тяжести в осях телефона и скорость поворота вокруг вертикали, рад/с.
struct LevelSample: Equatable, Sendable {
    var time: TimeInterval
    var gravity: SIMD3<Double>
    var spin = 0.0
}

/// Настройка в два шага: телефон лежит — повернули на пол‑оборота на том же месте — готово. Стол может быть и не
/// ровным: его наклон в двух замерах направлен в разные стороны и вычитается, а ошибка телефона остаётся.
/// Замеры снимаются сами, когда телефон секунду неподвижен: нажать на экран, не сдвинув телефон, нельзя, а на ребре
/// во втором шаге экран и вовсе смотрит от человека.
struct LevelCalibrator: Sendable {
    enum Surface: String, Sendable { case flat, edge }

    enum Trouble: Equatable, Sendable {
        /// Поправка вышла неправдоподобной: телефон положили не туда или он качался.
        case tooBig
        /// Телефон поставили на другое ребро.
        case otherEdge
    }

    enum Step: Equatable, Sendable {
        /// Ждём телефон на месте. `still` — сколько покоя набралось, 0…1; 0 — ещё не лежит, качается или слишком косо.
        case place(still: Double)
        /// Первый замер есть. `degrees` — сколько уже повернули; > 0 — против часовой, если смотреть сверху.
        case turn(degrees: Double)
        /// Повернули, лежит — второй замер.
        case again(still: Double)
        case done(LevelCalibration)
        case failed(Trouble)
    }

    /// Сколько лежать неподвижно, с, и что считать покоем: на столе датчик дрожит на сотые доли градуса, а в самой
    /// твёрдой руке — на десятые, поэтому телефон в руке за лежащий не сойдёт.
    static let stillTime = 1.0
    static let stillAngle = 0.15
    static let stillSpin = 0.025
    /// Пол‑оборота — с допуском: ровно 180° рукой не повернуть, а остаток наклона стола при ±25° незаметен.
    static let halfTurn = 155.0...205.0
    /// Наклоннее этого место для настройки не годится.
    static let steepest = 15.0

    let surface: Surface
    private(set) var step: Step = .place(still: 0)
    private var pose = LevelPose()
    private var first: (up: SIMD3<Double>, turn: LevelTurn)?
    /// Сколько повернули после первого замера, градусы (знак — как у `Step.turn`).
    private(set) var turned = 0.0
    private var sum = SIMD3<Double>.zero
    private var anchor: SIMD3<Double>?
    private var since = 0.0
    private var last: TimeInterval?

    init(surface: Surface) { self.surface = surface }

    /// `old` — прежняя поправка: вторая её половина (плашмя или ребро) не трогается.
    @discardableResult mutating func add(_ sample: LevelSample, to old: LevelCalibration, date: Date = Date()) -> Step {
        switch step {
        case .done, .failed: return step
        default: break
        }
        guard let up = LevelMath.up(gravity: sample.gravity) else { return step }
        let dt = last.map { min(max(sample.time - $0, 0), 0.2) } ?? 0
        last = sample.time
        pose.add(up)
        if first != nil { turned += LevelMath.degrees(sample.spin * dt) }

        let still = rest(up, sample: sample)
        if first == nil {
            step = .place(still: isPlaced(up) ? still : 0)
            guard isPlaced(up), still >= 1 else { return step }
            first = (average(), pose.turn)
            turned = 0
            restart()
            step = .turn(degrees: 0)
            return step
        }
        let half = Self.halfTurn.contains(abs(turned)) && isPlaced(up)
        step = half ? .again(still: still) : .turn(degrees: turned)
        guard half, still >= 1, let first else { return step }
        let second = average()
        if surface == .edge, pose.turn != first.turn { return fail(.otherEdge) }
        return finish(first.up, second, turn: first.turn, old: old, date: date)
    }

    private mutating func finish(_ a: SIMD3<Double>, _ b: SIMD3<Double>, turn: LevelTurn, old: LevelCalibration, date: Date) -> Step {
        var result = old
        switch surface {
        case .flat:
            // Поворот вокруг нормали стола на пол‑оборота: сумма двух «вверх» смотрит точно по нормали.
            let both = a + b
            let normal = both / max(LevelMath.length(both), 1e-9)
            guard LevelMath.angle(normal, SIMD3(0, 0, 1)) <= LevelCalibration.flatLimit else { return fail(.tooBig) }
            result.flat = normal
            result.flatDate = date
        case .edge:
            let error = (LevelMath.edgeTilt(a, turn: turn) + LevelMath.edgeTilt(b, turn: turn)) / 2
            guard abs(error) <= LevelCalibration.edgeLimit else { return fail(.tooBig) }
            result.edge = error
            result.edgeDate = date
        }
        step = .done(result)
        return step
    }

    private mutating func fail(_ trouble: Trouble) -> Step {
        step = .failed(trouble)
        return step
    }

    /// Телефон лежит экраном вверх (или стоит на длинном ребре) и не косо — можно мерить.
    private func isPlaced(_ up: SIMD3<Double>) -> Bool {
        switch surface {
        case .flat:
            return LevelMath.angle(up, SIMD3(0, 0, 1)) <= Self.steepest
        case .edge:
            return pose.isFlat == false && pose.turn.isSide && abs(LevelMath.edgeTilt(up, turn: pose.turn)) <= Self.steepest
        }
    }

    /// Доля набранного покоя; дёрнули — всё сначала.
    private mutating func rest(_ up: SIMD3<Double>, sample: LevelSample) -> Double {
        guard let anchor, LevelMath.angle(anchor, up) < Self.stillAngle, abs(sample.spin) < Self.stillSpin else {
            anchor = up
            sum = up
            since = sample.time
            return 0
        }
        sum += up
        return min(1, (sample.time - since) / Self.stillTime)
    }

    private func average() -> SIMD3<Double> { sum / max(LevelMath.length(sum), 1e-9) }

    private mutating func restart() {
        anchor = nil
        sum = .zero
    }
}

// MARK: - Всё вместе

/// Что показать прямо сейчас.
struct LevelFrame: Equatable, Sendable {
    var mode = LevelMode.flat
    var turn = LevelTurn.upright
    /// Настоящий наклон: x > 0 — правый край выше, y > 0 — дальний (на ребре y = 0).
    var tilt = SIMD2<Double>.zero
    /// Сколько не хватает до нужного: туда уходит пузырёк.
    var offset = SIMD2<Double>.zero
    /// Нужный уклон, градусы.
    var target = 0.0
    /// Куда сейчас «вверх» по уклону; вода течёт в обратную сторону.
    var uphill = SIMD2<Double>(0, 1)
    var isLevel = false
    var fix: LevelFix?
    /// Телефон стоит так, как нужно режиму. Нет — закрепили «Отвес», а телефон лежит: число ничего не значит.
    var fits = true

    var slope: Double { LevelMath.length(tilt) }
    var deviation: Double { LevelMath.length(offset) }

    /// То же показание против другого уклона: трубу померили и задержали, а «Труба 110 мм» выбрали потом.
    func against(_ new: LevelSlope) -> LevelFrame {
        var next = self
        // Отвесу уклон не задают: мерили стену, а сравнить просят трубу — читаем как горизонт.
        if next.mode == .plumb, !new.isLevel { next.mode = .horizon }
        if slope > 1e-9 { next.uphill = tilt / slope }
        next.target = new.degrees
        next.offset = tilt - next.uphill * next.target
        next.isLevel = fits && next.deviation <= LevelGate.enter
        next.fix = nil
        return next
    }
}

/// Последние полсекунды показаний. Касание «Задержать» само сдвигает телефон, поэтому берём то, что было чуть раньше, —
/// это и видел человек, когда тянулся к кнопке.
struct LevelTrail: Sendable {
    static let keeps = 0.6
    static let touch = 0.3

    private var list: [(time: TimeInterval, frame: LevelFrame)] = []

    mutating func add(_ frame: LevelFrame, at time: TimeInterval) {
        // Режим сменился или датчик молчал — прежние показания уже не о том.
        if let last = list.last, last.frame.mode != frame.mode || time < last.time || time - last.time > Self.keeps { list = [] }
        list.append((time, frame))
        list.removeAll { time - $0.time > Self.keeps }
    }

    /// Показание перед касанием; только что открыли — самое раннее из имеющихся.
    var beforeTouch: LevelFrame? {
        guard let now = list.last?.time else { return nil }
        return (list.last { now - $0.time >= Self.touch } ?? list.first)?.frame
    }

    mutating func reset() { list = [] }
}

/// Показание для записи в приёмку: что меряли, сколько вышло и было ли ровно.
struct LevelReading: Codable, Equatable, Identifiable, Sendable {
    var mode: LevelMode
    /// Отклонение от нужного, градусы (0 — точно).
    var degrees: Double
    /// Настоящий наклон, градусы.
    var slope: Double
    /// Нужный уклон, %; 0 — ровно.
    var targetPercent: Double
    /// Экран показывал «Ровно» (для уклона — «Уклон верный»).
    var isLevel: Bool
    /// Телефон настроен для этого положения.
    var isCalibrated: Bool
    var date: Date

    init(frame: LevelFrame, slope: LevelSlope, isCalibrated: Bool, date: Date = Date()) {
        mode = frame.mode
        degrees = frame.deviation
        self.slope = frame.slope
        targetPercent = slope.percent
        isLevel = frame.isLevel
        self.isCalibrated = isCalibrated
        self.date = date
    }

    /// Отклонение, мм на метр длины, — в этом виде его сравнивают с допуском.
    var millimeters: Double { LevelMath.millimeters(degrees) }
    var percent: Double { LevelMath.percent(degrees) }
    /// Насколько врёт сам телефон, градусы: с этим запасом и надо читать показание.
    var error: Double { isCalibrated ? LevelAccuracy.tuned : LevelAccuracy.plain.upperBound }
    var id: Date { date }

    /// Что телефон вправе сказать про допуск.
    enum Verdict: Equatable, Sendable {
        /// В допуске даже с худшей ошибкой телефона.
        case fine
        /// Больше допуска даже с лучшей — это точно замечание.
        case bad
        /// Телефон ошибается сильнее самого допуска: решит рейка или «Ровность стен».
        case unsure
    }

    /// `tolerance` — допуск, мм на метр.
    func verdict(tolerance: Double) -> Verdict {
        if LevelMath.millimeters(max(degrees - error, 0)) > tolerance { return .bad }
        return LevelMath.millimeters(degrees + error) <= tolerance ? .fine : .unsure
    }
}

/// Честно о точности. iPhone ошибается на 0,2–0,5° — это 3–9 мм на метр; после настройки остаётся около 0,2°.
enum LevelAccuracy {
    static let plain = 0.2...0.5
    static let tuned = 0.2
}

/// Уровень целиком: показания датчика — на вход, что рисовать — на выход.
struct LevelEngine: Sendable {
    /// Закреплённый режим; nil — выбирает положение телефона.
    var pinned: LevelMode?
    var slope = LevelSlope.level
    var calibration = LevelCalibration()
    /// Как повёрнут сам экран: на iPhone всегда `.upright`, iPad поворачивает его сам.
    var interface = LevelTurn.upright

    private var filter = LevelFilter()
    private var pose = LevelPose()
    private var gate = LevelGate()
    private var rising = 1.0
    private var uphill = SIMD2<Double>(0, 1)
    private var side: LevelSide?
    private var last: LevelFrame?

    /// Меньше этого направление уклона — дрожь: у почти ровного «вверх» каждый раз в другую сторону.
    static let blurred = 0.3
    /// Насколько зайти в соседнюю восьмушку, чтобы сменилось слово «дальний край».
    static let sideMargin = 8.0

    init() {}

    mutating func add(_ sample: LevelSample) -> LevelFrame? {
        guard let raw = LevelMath.up(gravity: sample.gravity) else { return last }
        let up = filter.add(raw, at: sample.time)
        let seen = LevelMath.turned(up, by: interface)
        pose.add(seen)

        var frame = LevelFrame()
        frame.mode = pose.mode(slope: slope, pinned: pinned)
        // Лежащий телефон читают как обычно; закрепили трубку, а телефон лежит — остаётся прежний поворот.
        frame.turn = frame.mode == .flat ? .upright : pose.turn
        if frame.mode != last?.mode || frame.turn != last?.turn || slope.degrees != last?.target {
            gate.reset()
            side = nil
        }
        if frame.mode == .flat {
            let straight = calibration.flat.map { LevelMath.straightened(up, normal: $0) } ?? up
            flat(&frame, up: LevelMath.turned(straight, by: interface))
        } else {
            edge(&frame, up: seen)
        }
        frame.fits = (frame.mode == .flat) == (pose.isFlat != false)
        if frame.fits {
            frame.isLevel = gate.add(frame.deviation, at: sample.time)
        } else {
            gate.reset()
        }
        frame.fix = frame.isLevel || !frame.fits ? nil : fix(frame)
        last = frame
        return frame
    }

    private mutating func flat(_ frame: inout LevelFrame, up: SIMD3<Double>) {
        frame.tilt = LevelMath.flatTilt(up)
        let size = LevelMath.length(frame.tilt)
        if size >= Self.blurred { uphill = frame.tilt / size }
        frame.target = slope.degrees
        frame.uphill = uphill
        frame.offset = frame.tilt - uphill * frame.target
    }

    private mutating func edge(_ frame: inout LevelFrame, up: SIMD3<Double>) {
        let tilt = LevelMath.edgeTilt(up, turn: frame.turn) - (calibration.edge ?? 0)
        // В какую сторону падает труба, решает сам человек: куда уже наклонил, туда и ведём.
        if abs(tilt) >= Self.blurred { rising = tilt > 0 ? 1 : -1 }
        frame.tilt = SIMD2(tilt, 0)
        frame.target = slope.degrees
        frame.uphill = SIMD2(rising, 0)
        frame.offset = SIMD2(tilt - rising * frame.target, 0)
    }

    /// Пузырёк там, где слишком высоко, — поднимать противоположный край.
    private mutating func fix(_ frame: LevelFrame) -> LevelFix? {
        guard frame.deviation > 0.02 else { return nil }
        if frame.mode != .flat {
            let low: LevelSide = frame.offset.x > 0 ? .left : .right
            // Правый край выше — верх ушёл влево, его возвращают вправо.
            return frame.mode == .horizon ? .lift(low) : .top(low == .left ? .right : .left)
        }
        let angle = LevelMath.degrees(atan2(-frame.offset.y, -frame.offset.x))
        if let side, abs(LevelPose.wrapped(angle - side.angle)) < 22.5 + Self.sideMargin { return .lift(side) }
        let index = (Int((angle / 45).rounded()) % 8 + 8) % 8
        let next = LevelSide.allCases[index]
        side = next
        return .lift(next)
    }
}
