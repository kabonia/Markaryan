import Foundation

// Строительный уровень: режим выбирается сам и не дрожит на границе, углы и уклоны верны, «поднимите левый край» — это
// правда левый край в любом повороте телефона, сглаживание гасит дрожь и не отстаёт, настройка в два положения убирает
// ошибку телефона на любом столе, «Ровно» и звук ведут себя спокойно.

var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("✗ \(what)") } }
func near(_ a: Double, _ b: Double, _ eps: Double = 0.01) -> Bool { abs(a - b) <= eps }

typealias V3 = SIMD3<Double>
typealias V2 = SIMD2<Double>

/// Дрожь датчика: воспроизводимая, σ = 1.
struct Noise {
    var seed: UInt64 = 0x2F6E_2B1
    mutating func next() -> Double {
        var sum = 0.0
        for _ in 0..<6 {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            sum += Double(seed >> 33) / Double(1 << 31) - 0.5
        }
        return sum * 1.41
    }
}

/// Прогнать положение секунду: движок сглаживает и ждёт «ровно» по времени.
func settle(_ engine: inout LevelEngine, _ gravity: V3, from start: Double = 0, seconds: Double = 1) -> LevelFrame {
    var frame = LevelFrame()
    for index in 0...Int(seconds * 60) {
        frame = engine.add(LevelSample(time: start + Double(index) / 60, gravity: gravity)) ?? frame
    }
    return frame
}
func still(_ mode: LevelMode, _ turn: LevelTurn = .upright, _ x: Double, _ y: Double = 0, slope: LevelSlope = .level) -> LevelFrame {
    var engine = LevelEngine()
    engine.slope = slope
    return settle(&engine, LevelMath.gravity(mode: mode, turn: turn, tilt: V2(x, y)))
}

// MARK: Единицы

check(near(LevelMath.millimeters(0.4), 6.98), "0,4° — 7 мм на метр")
check(near(LevelMath.millimeters(0.2), 3.49) && near(LevelMath.millimeters(0.5), 8.73), "ошибка 0,2–0,5° — это 3–9 мм на метр")
check(near(LevelMath.percent(LevelMath.degrees(percent: 2)), 2, 1e-9), "проценты туда и обратно")
check(near(LevelMath.degrees(millimeters: LevelMath.millimeters(3)), 3, 1e-9), "миллиметры туда и обратно")
check(near(LevelMath.degrees(percent: 100), 45, 1e-9), "100 % — это 45°")
check(LevelMath.millimeters(-0.4) > 0 && LevelMath.millimeters(90).isFinite, "перепад без знака и конечен даже у отвесного")
check(LevelUnit.degrees.next == .perMeter && LevelUnit.perMeter.next == .percent && LevelUnit.percent.next == .degrees,
      "касание перебирает единицы по кругу")

// Нормы: СП 30.13330.2020, п. 17.3 (трубы) и п. 17.9 (пол в душе).
check(LevelSlope.pipe50.percent == 3 && LevelSlope.pipe110.percent == 2, "уклоны труб — 0,03 и 0,02")
check(LevelSlope.shower.percent == 2, "пол в душе — не круче 0,02")
check(near(LevelSlope.pipe50.degrees, 1.718, 0.001) && near(LevelSlope.shower.degrees, 1.146, 0.001), "уклоны в градусах")
check(LevelSlope.level.isLevel && !LevelSlope.custom(0.5).isLevel, "ровно — это нулевой уклон")
check(LevelSlope.custom(-4).percent == 0 && LevelSlope.custom(900).percent == 100, "свой уклон — в разумных пределах")

// MARK: Датчик

check(LevelMath.up(gravity: .zero) == nil, "невесомость — показания нет")
check(LevelMath.up(gravity: V3(.nan, 0, 0)) == nil, "испорченное показание — не число")
for turn in LevelTurn.allCases {
    let v = V3(0.2, -0.5, 0.7)
    let back = LevelMath.unturned(LevelMath.turned(v, by: turn), by: turn)
    check(LevelMath.length(back - v) < 1e-12, "поворот осей туда и обратно, \(turn)")
}

// MARK: Режим сам и с запасом

func lean(_ degrees: Double, spin: Double = 0) -> V3 {
    // Телефон поднимают от стола: 0 — лежит, 90 — стоит; `spin` — поворот в плоскости экрана.
    let a = LevelMath.radians(degrees), b = LevelMath.radians(spin)
    return V3(sin(a) * sin(b), sin(a) * cos(b), cos(a))
}
func modes(_ angles: [Double], spin: Double = 0) -> [LevelMode] {
    var pose = LevelPose()
    var out: [LevelMode] = []
    for angle in angles {
        pose.add(lean(angle, spin: spin))
        let mode = pose.mode(slope: .level, pinned: nil)
        if out.last != mode { out.append(mode) }
    }
    return out
}
let rise = stride(from: 0.0, through: 90, by: 0.5).map { $0 }
check(modes(rise) == [.flat, .plumb], "подняли торцом — отвес, одно переключение")
check(modes(rise, spin: 90) == [.flat, .horizon], "подняли на бок — горизонт, одно переключение")
check(modes(rise.reversed()) == [.plumb, .flat], "положили — снова глазок")
let shaky = (0..<400).map { 45 + 9 * sin(Double($0) * 0.9) }
check(modes([10] + shaky) == [.flat], "дрожит у границы — остаётся глазок")
check(modes([80] + shaky) == [.plumb], "дрожит у границы — остаётся отвес")

func turns(_ spins: [Double]) -> [LevelTurn] {
    var pose = LevelPose()
    var out: [LevelTurn] = []
    for spin in spins {
        pose.add(lean(90, spin: spin))
        if out.last != pose.turn { out.append(pose.turn) }
    }
    return out
}
check(turns(stride(from: 0.0, through: 360, by: 1).map { $0 }) == [.upright, .right, .upsideDown, .left, .upright],
      "полный оборот — четыре поворота надписей")
check(turns([0] + (0..<300).map { 45 + 8 * sin(Double($0)) }) == [.upright], "дрожит у 45° — надписи не прыгают")
check(turns([90] + (0..<300).map { 45 + 8 * sin(Double($0)) }) == [.right], "дрожит у 45° с другой стороны — тоже")
check(turns([-90]) == [.left] && turns([180]) == [.upsideDown], "первый же кадр — сразу верно")

var stood = LevelPose()
stood.add(lean(90, spin: 90))
stood.add(lean(5, spin: 0))
check(stood.isFlat == true && stood.turn == .right, "положили — прежняя верхняя сторона помнится")
check(stood.mode(slope: .level, pinned: .plumb) == .plumb, "закреплённый режим главнее положения")
var end = LevelPose()
end.add(lean(90))
check(end.mode(slope: .pipe50, pinned: nil) == .horizon, "нужен уклон — торцом меряем горизонт, а не отвес")
check(end.mode(slope: .level, pinned: nil) == .plumb, "уклон не нужен — отвес")

// MARK: Углы и «что поднять»

for turn in LevelTurn.allCases {
    for mode in [LevelMode.horizon, .plumb] {
        var engine = LevelEngine()
        engine.pinned = mode
        let right = settle(&engine, LevelMath.gravity(mode: mode, turn: turn, tilt: V2(2, 0)))
        check(right.turn == turn, "надписи прямо: \(mode), \(turn)")
        check(near(right.tilt.x, 2) && near(right.deviation, 2), "два градуса: \(mode), \(turn) — \(right.tilt.x)")
        check(right.fix == (mode == .horizon ? .lift(.left) : .top(.right)), "правый край выше: \(mode), \(turn)")
        var other = LevelEngine()
        other.pinned = mode
        let left = settle(&other, LevelMath.gravity(mode: mode, turn: turn, tilt: V2(-2, 0)))
        check(left.fix == (mode == .horizon ? .lift(.right) : .top(.left)), "левый край выше: \(mode), \(turn)")
    }
}
// Телефон на полке отклонили к стене на 25° — наклон самой полки от этого не меняется.
let shelf = LevelMath.radians(1.5), back = LevelMath.radians(25)
let leaned = V3(sin(shelf), cos(shelf) * cos(back), cos(shelf) * sin(back))
check(near(LevelMath.edgeTilt(leaned, turn: .upright), 1.5, 1e-9), "наклон на себя в горизонт не попадает")

let sides: [(V2, LevelSide)] = [(V2(1, 0), .left), (V2(-1, 0), .right), (V2(0, 1), .near), (V2(0, -1), .far),
                                (V2(1, 1), .nearLeft), (V2(-1, 1), .nearRight), (V2(1, -1), .farLeft), (V2(-1, -1), .farRight)]
for (tilt, side) in sides {
    let frame = still(.flat, .upright, tilt.x, tilt.y)
    check(frame.mode == .flat && frame.fix == .lift(side), "плашмя \(tilt): поднять \(side), вышло \(String(describing: frame.fix))")
    check(near(frame.deviation, LevelMath.length(tilt)), "плашмя \(tilt): угол \(frame.deviation)")
}
// Слово у границы двух сторон не мигает.
var words = LevelEngine()
var said: [LevelFix] = []
for index in 0..<600 {
    let angle = LevelMath.radians(22.5 + 6 * sin(Double(index) / 9))
    let frame = words.add(LevelSample(time: Double(index) / 60, gravity: LevelMath.gravity(mode: .flat, tilt: V2(2 * cos(angle), 2 * sin(angle)))))
    if let fix = frame?.fix, said.last != fix { said.append(fix) }
}
check(said.count == 1, "между «левым» и «ближним левым» слово одно: \(said)")

// Закрепили одно, а телефон держат иначе — «Ровно» не бывает.
var pinnedPlumb = LevelEngine()
pinnedPlumb.pinned = .plumb
let lying = settle(&pinnedPlumb, LevelMath.gravity(mode: .flat, tilt: V2(0, 0)))
check(!lying.fits && !lying.isLevel && lying.fix == nil, "закреплён отвес, а телефон лежит — не «ровно»")
var pinnedFlat = LevelEngine()
pinnedFlat.pinned = .flat
check(!settle(&pinnedFlat, LevelMath.gravity(mode: .plumb, tilt: V2(0, 0))).fits, "закреплён глазок, а телефон стоит — тоже")
check(still(.plumb, .upright, 0).fits && still(.flat, .upright, 0).fits && still(.plumb, .upright, 0).isLevel, "сам выбрал — всегда подходит")

// Экраном вниз и вверх ногами тоже живём.
check(near(LevelMath.length(LevelMath.flatTilt(V3(sin(0.1), 0, -cos(0.1)))), LevelMath.degrees(0.1), 1e-9), "экраном вниз угол тот же")

// iPad: экран повернулся сам — ещё раз поворачивать надписи не надо.
var pad = LevelEngine()
pad.interface = .right
let turnedPad = settle(&pad, LevelMath.gravity(mode: .horizon, turn: .right, tilt: V2(1, 0)))
check(turnedPad.turn == .upright && near(turnedPad.tilt.x, 1), "iPad на боку: надписи уже прямо")
var padFlat = LevelEngine()
padFlat.interface = .right
let table = settle(&padFlat, LevelMath.gravity(mode: .flat, tilt: V2(0, 2)))
check(near(table.tilt.x, -2) && near(table.tilt.y, 0), "iPad плашмя: наклон — в осях экрана")

// MARK: Нужный уклон

for fall in [1.0, -1.0] {
    let exact = still(.horizon, .right, fall * LevelSlope.pipe50.degrees, slope: .pipe50)
    check(exact.isLevel && near(exact.deviation, 0), "труба с уклоном 3 % — как надо, в обе стороны")
    let shallow = still(.horizon, .right, fall * 1, slope: .pipe50)
    check(near(shallow.deviation, 0.718) && shallow.fix == .lift(fall > 0 ? .right : .left), "мало уклона — выше поднять верхний край")
    let steep = still(.horizon, .right, fall * 3, slope: .pipe50)
    check(near(steep.deviation, 1.282) && steep.fix == .lift(fall > 0 ? .left : .right), "много уклона — поднять нижний")
}
var pipe = LevelEngine()
pipe.slope = .pipe110
var time = 0.0
func pipeAt(_ x: Double) -> LevelFrame {
    defer { time += 2 }
    return settle(&pipe, LevelMath.gravity(mode: .horizon, turn: .right, tilt: V2(x, 0)), from: time)
}
check(pipeAt(0.8).fix == .lift(.right), "падает влево — поднять правый")
check(pipeAt(0.05).fix == .lift(.right), "почти ровно — ведём туда же, а не мечемся")
check(pipeAt(-0.1).fix == .lift(.right), "чуть за нулём — всё ещё туда же")
check(pipeAt(-0.6).fix == .lift(.left), "наклонили в другую сторону — ведём в другую")

let shower = still(.flat, .upright, 0, LevelSlope.shower.degrees, slope: .shower)
check(shower.isLevel && near(shower.uphill.y, 1), "пол к трапу 2 % — как надо")
let dry = still(.flat, .upright, 0.4, 0, slope: .shower)
check(near(dry.deviation, 0.746) && dry.fix == .lift(.right), "пол положе нужного — поднять верхний край")
let wet = still(.flat, .upright, 0, -2.5, slope: .shower)
check(near(wet.deviation, 1.354) && wet.fix == .lift(.far), "пол круче нужного — поднять нижний")
let nowhere = still(.flat, .upright, 0, 0, slope: .shower)
check(near(nowhere.deviation, LevelSlope.shower.degrees) && !nowhere.isLevel, "ровный пол для душа — это не «верно»")

// MARK: Сглаживание

var noise = Noise()
var filter = LevelFilter()
var rough = 0.0, smooth = 0.0, count = 0.0
for index in 0..<1200 {
    let x = noise.next() * 0.05, y = noise.next() * 0.05
    let clean = V3(sin(LevelMath.radians(x)), sin(LevelMath.radians(y)), 1)
    let out = filter.add(clean / LevelMath.length(clean), at: Double(index) / 60)
    guard index > 60 else { continue }
    let tilt = LevelMath.flatTilt(out)
    rough += x * x; smooth += tilt.x * tilt.x; count += 1
}
let before = (rough / count).squareRoot(), after = (smooth / count).squareRoot()
check(before > 0.045 && after < 0.02, "дрожь \(before)° стала \(after)°")

func lag(_ speed: Double) -> Double {
    var filter = LevelFilter()
    var behind = 0.0
    for index in 0...120 {
        let angle = speed * Double(index) / 60
        let a = LevelMath.radians(angle)
        let out = filter.add(V3(sin(a), 0, cos(a)), at: Double(index) / 60)
        behind = angle - LevelMath.degrees(atan2(out.x, out.z))
    }
    return behind / speed
}
check(lag(20) < 0.035, "20° в секунду — отстаёт на \(lag(20)) с")
check(lag(5) < 0.07, "5° в секунду — отстаёт на \(lag(5)) с")
var stop = LevelFilter()
for index in 0...60 {
    let a = LevelMath.radians(min(Double(index) / 60 * 20, 10))
    _ = stop.add(V3(sin(a), 0, cos(a)), at: Double(index) / 60)
}
var final = V3.zero
for index in 61...78 { final = stop.add(V3(sin(LevelMath.radians(10)), 0, cos(LevelMath.radians(10))), at: Double(index) / 60) }
check(near(LevelMath.degrees(atan2(final.x, final.z)), 10, 0.1), "остановились — через 0,3 с число на месте")
var gap = LevelFilter()
_ = gap.add(V3(0, 0, 1), at: 0)
check(LevelMath.length(gap.add(V3(1, 0, 0), at: 30) - V3(1, 0, 0)) < 1e-9, "вернулись через полминуты — без хвоста от прошлого")
check(LevelMath.length(gap.add(V3(0, 1, 0), at: 30) - V3(1, 0, 0)) < 1e-9, "то же время второй раз — ничего не меняет")

// MARK: «Ровно», число, звук, пузырёк

var gate = LevelGate()
check(!gate.add(0.1, at: 0) && !gate.add(0.1, at: 0.1), "пронесли мимо нуля — ещё не «ровно»")
check(gate.add(0.1, at: 0.3), "продержали четверть секунды — «ровно»")
check(gate.add(0.22, at: 0.4) && gate.add(0.24, at: 5), "чуть больше порога — слово держится")
check(!gate.add(0.3, at: 6), "ушло за второй порог — погасло")
check(!gate.add(0.1, at: 6.1) && gate.add(0.05, at: 6.4), "вернулось — снова через четверть секунды")
var entered = 0, was = false
var trembling = LevelGate()
for index in 0..<1200 {
    let now = trembling.add(abs(0.15 + 0.06 * sin(Double(index) / 7)), at: Double(index) / 60)
    if now, !was { entered += 1 }
    was = now
}
check(entered == 1, "дрожит на пороге — толчок один, а не \(entered)")

var digits = LevelDigits()
check(near(digits.add(0.42, step: 0.1), 0.4), "0,42 — это 0,4")
check(near(digits.add(0.46, step: 0.1), 0.4) && near(digits.add(0.36, step: 0.1), 0.4), "около границы число не мигает")
check(near(digits.add(0.48, step: 0.1), 0.5), "ушло дальше — меняется")
check(near(digits.add(3.33, step: 0.1), 3.3), "большой шаг — сразу верное число")

var dial = LevelDial()
check(dial.add(-0.4) == LevelDial.Reading(degrees: 0.4, millimeters: 7, percent: 0.7000000000000001), "одно показание во всех единицах: \(dial.add(-0.4))")
check(dial.add(0.43) == dial.add(0.38), "ни одно из трёх чисел не мигает")
check(near(dial.add(1.0).millimeters, 17) && near(dial.add(1.0).percent, 1.7), "градус — 17 мм на метр и 1,7 %")

func samples(_ data: Data) -> [Int] {
    stride(from: 44, to: data.count, by: 2).map { Int(Int16(bitPattern: UInt16(data[$0]) | UInt16(data[$0 + 1]) << 8)) }
}
let tick = LevelTone.wav(hertz: 1320, seconds: 0.06), steady = LevelTone.wav(hertz: 1760, seconds: 0.5, loop: true)
check(tick.count == 44 + 2646 * 2 && String(decoding: tick.prefix(4), as: UTF8.self) == "RIFF", "сигнал — настоящий WAV")
check(tick[40] == UInt8((2646 * 2) & 255) && tick[41] == UInt8((2646 * 2) >> 8), "длина звука записана верно")
let tickWave = samples(tick), steadyWave = samples(steady)
check(abs(tickWave.first ?? 99) < 30 && abs(tickWave.last ?? 99) < 30, "сигнал начинается и кончается без щелчка")
check((tickWave.map(abs).max() ?? 0) > 24_000, "сигнал громкий")
let seam = abs((steadyWave.first ?? 0) - (steadyWave.last ?? 0)), inside = zip(steadyWave, steadyWave.dropFirst()).map { abs($0 - $1) }.max() ?? 0
check(seam <= inside + 1, "ровный тон повторяется без щелчка на стыке")

check(LevelBeep.period(0.15) == LevelBeep.fastest && near(LevelBeep.period(10), LevelBeep.slowest, 1e-9), "края частоты сигналов")
check(LevelBeep.period(40) <= LevelBeep.slowest && LevelBeep.period(0) >= LevelBeep.fastest, "за краями — те же края")
let beeps = stride(from: 0.15, through: 12, by: 0.05).map { LevelBeep.period($0) }
check(zip(beeps, beeps.dropFirst()).allSatisfy { $0 <= $1 + 1e-12 }, "ближе к ровному — чаще")
check(LevelBeep.period(1) - LevelBeep.period(0.3) > 3 * (LevelBeep.period(9) - LevelBeep.period(8)), "у нуля разница слышнее")

check(LevelMath.travel(0) == 0 && LevelMath.travel(0.2) > 0.07 && LevelMath.travel(20) < 1, "ход пузырька: у нуля чуток, в край не вылетает")
check(LevelMath.travel(-1) == -LevelMath.travel(1), "ход пузырька одинаков в обе стороны")
let spot = LevelMath.place(V2(3, -4))
check(near(LevelMath.length(spot), LevelMath.travel(5), 1e-9) && near(spot.x / spot.y, -0.75, 1e-9), "в глазке пузырёк уходит точно в сторону наклона")
check(LevelMath.place(.zero) == .zero, "ровно — пузырёк посередине")

for frames in [60.0, 120, 20] {
    var bubble = LevelBubble()
    var peak = 0.0, arrived = 0.0
    for index in 1...Int(frames) {
        bubble.move(to: V2(1, -0.5), step: 1 / frames)
        peak = max(peak, bubble.place.x)
        if arrived == 0, bubble.place.x > 0.95 { arrived = Double(index) / frames }
    }
    check(peak < 1.01, "пузырёк вязкий: не проскакивает (\(frames) кадров)")
    check(arrived > 0.15 && arrived < 0.45, "пузырёк доплывает за \(arrived) с (\(frames) кадров)")
    check(bubble.rests(at: V2(1, -0.5)), "пузырёк успокоился (\(frames) кадров)")
}
var frozen = LevelBubble()
frozen.move(to: V2(1, 0), step: 3)
check(frozen.place == V2(1, 0) && frozen.rests(at: V2(1, 0)), "экран долго не рисовали — сразу на месте")
frozen.move(to: V2(0, 0), step: .nan)
check(frozen.place == V2(1, 0), "испорченное время пузырёк не ломает")

// MARK: Настройка в два положения

struct Turn3 {
    /// Поворот на `angle` градусов вокруг единичной оси.
    static func rotate(_ v: V3, around axis: V3, by angle: Double) -> V3 {
        let c = cos(LevelMath.radians(angle)), s = sin(LevelMath.radians(angle))
        let cross = V3(axis.y * v.z - axis.z * v.y, axis.z * v.x - axis.x * v.z, axis.x * v.y - axis.y * v.x)
        return v * c + cross * s + axis * ((axis * v).sum() * (1 - c))
    }
}

/// Телефон на камере (нормаль стола в осях телефона — `normal`), стол наклонён, телефон повёрнут на `heading`.
func onTable(normal: V3, slope: V2, heading: Double) -> V3 {
    // «Вверх» в осях стола, затем поворот вокруг нормали и наклон самого телефона на камере.
    let size = LevelMath.length(slope)
    let flatUp = size > 0 ? V3(slope.x / size * sin(LevelMath.radians(size)), slope.y / size * sin(LevelMath.radians(size)), cos(LevelMath.radians(size))) : V3(0, 0, 1)
    let headed = Turn3.rotate(flatUp, around: V3(0, 0, 1), by: -heading)
    // Перевести ось z стола в `normal`: обратное к `straightened`.
    let axis = V3(-normal.y, normal.x, 0)
    let sine = LevelMath.length(axis)
    guard sine > 1e-12 else { return headed }
    return Turn3.rotate(headed, around: axis / sine, by: LevelMath.degrees(asin(sine)))
}

struct Bench {
    var calibrator: LevelCalibrator
    var time = 0.0
    var noise = Noise()
    var jitter = 0.0
    var old = LevelCalibration()

    @discardableResult mutating func hold(_ up: V3, seconds: Double) -> LevelCalibrator.Step {
        for _ in 0..<Int(seconds * 60) {
            time += 1.0 / 60
            let shaken = up + V3(noise.next(), noise.next(), 0) * LevelMath.radians(jitter)
            calibrator.add(LevelSample(time: time, gravity: -shaken), to: old)
        }
        return calibrator.step
    }
    /// Поворот: направление меняется плавно, датчик видит скорость.
    mutating func turn(by degrees: Double, seconds: Double, _ pose: (Double) -> V3) {
        let frames = Int(seconds * 60)
        for index in 1...frames {
            time += 1.0 / 60
            let part = Double(index) / Double(frames)
            calibrator.add(LevelSample(time: time, gravity: -pose(degrees * part), spin: LevelMath.radians(degrees) / seconds), to: old)
        }
    }
}

let bump = LevelMath.straightened(V3(sin(LevelMath.radians(0.6)), sin(LevelMath.radians(1.9)), 1) / LevelMath.length(V3(sin(LevelMath.radians(0.6)), sin(LevelMath.radians(1.9)), 1)), normal: V3(0, 0, 1))
check(LevelMath.length(LevelMath.straightened(bump, normal: bump) - V3(0, 0, 1)) < 1e-12, "выправленная нормаль смотрит из экрана")
for slope in [V2(0, 0), V2(0.7, -0.4), V2(-3, 2), V2(8, 1)] {
    for start in [0.0, 37, 200] {
        for turn in [180.0, -180, 170, 192] {
            var bench = Bench(calibrator: LevelCalibrator(surface: .flat), jitter: 0.02)
            bench.hold(onTable(normal: bump, slope: slope, heading: start), seconds: 1.5)
            if case .turn = bench.calibrator.step {} else { check(false, "лежит полторы секунды — первый замер снят") }
            bench.turn(by: turn, seconds: 2) { onTable(normal: bump, slope: slope, heading: start + $0) }
            let end = bench.hold(onTable(normal: bump, slope: slope, heading: start + turn), seconds: 1.5)
            guard case .done(let made) = end, let normal = made.flat else { check(false, "настройка дошла до конца: \(end), стол \(slope), поворот \(turn)"); continue }
            let left = LevelMath.angle(normal, bump)
            check(left < 0.12 + LevelMath.length(slope) * 0.12 * (abs(turn) == 180 ? 0 : 1), "поправка нашлась с точностью \(left)°, стол \(slope), поворот \(turn)")
            check(made.edge == nil && made.flatDate != nil, "ребро не тронуто")
            // С поправкой показывает наклон стола, а не телефона.
            guard abs(turn) == 180 else { continue }
            var engine = LevelEngine()
            engine.calibration = made
            let read = settle(&engine, -onTable(normal: bump, slope: slope, heading: 0))
            check(near(read.slope, LevelMath.length(slope), 0.1), "настроенный телефон: \(read.slope)° на столе \(slope)")
        }
    }
}
var plain = LevelEngine()
check(settle(&plain, -onTable(normal: bump, slope: .zero, heading: 0)).slope > 1.9, "без настройки ровный стол «косой» на 2°")

/// Телефон на длинном ребре: полка наклонена на `shelf`, датчик врёт на `error`; `back` — экран от человека.
func onEdge(shelf: Double, error: Double, back: Bool, turn: LevelTurn = .right) -> V3 {
    let tilt = LevelMath.radians((back ? -shelf : shelf) + error)
    return LevelMath.unturned(V3(sin(tilt), cos(tilt), 0.05), by: turn)
}
for shelf in [0.0, 1.2, -4] {
    for error in [0.0, 0.45, -1.1] {
        var bench = Bench(calibrator: LevelCalibrator(surface: .edge), jitter: 0.02)
        bench.old.flat = V3(0, 0, 1)
        bench.hold(onEdge(shelf: shelf, error: error, back: false), seconds: 1.4)
        bench.turn(by: 180, seconds: 1.5) { onEdge(shelf: shelf * (1 - $0 / 90), error: error, back: false) }
        let end = bench.hold(onEdge(shelf: shelf, error: error, back: true), seconds: 1.4)
        guard case .done(let made) = end, let found = made.edge else { check(false, "ребро настроилось: \(end)"); continue }
        check(near(found, error, 0.04), "ошибка датчика \(error)°, нашлась \(found)°")
        check(made.flat == V3(0, 0, 1), "плашмя не тронуто")
        for mode in [LevelMode.horizon, .plumb] {
            for turn in LevelTurn.allCases {
                var engine = LevelEngine()
                engine.pinned = mode
                engine.calibration = made
                let read = settle(&engine, -onEdge(shelf: 1, error: error, back: false, turn: turn))
                check(near(read.tilt.x, 1, 0.05), "поправка верна в любом повороте: \(read.tilt.x)°, \(mode), \(turn)")
            }
        }
    }
}

// Не то положение, не тот поворот, дрожит — ждём, а не врём.
var wrong = Bench(calibrator: LevelCalibrator(surface: .flat))
check(wrong.hold(V3(0, 1, 0), seconds: 3) == .place(still: 0), "стоит торцом — плашмя не меряем")
check(wrong.hold(V3(0, sin(0.5), cos(0.5)), seconds: 3) == .place(still: 0), "держат косо в руке — ждём стола")
var hand = Bench(calibrator: LevelCalibrator(surface: .flat), jitter: 0.6)
if case .place = hand.hold(V3(0, 0, 1), seconds: 6) {} else { check(false, "дрожит в руке — не замер") }
var quarter = Bench(calibrator: LevelCalibrator(surface: .flat))
quarter.hold(V3(0, 0, 1), seconds: 1.5)
quarter.turn(by: 90, seconds: 1) { _ in V3(0, 0, 1) }
if case .turn(let degrees) = quarter.hold(V3(0, 0, 1), seconds: 2) { check(near(degrees, 90, 1), "четверть оборота видно: \(degrees)°") } else { check(false, "четверти оборота мало") }
var clockwise = Bench(calibrator: LevelCalibrator(surface: .flat))
clockwise.hold(V3(0, 0, 1), seconds: 1.5)
clockwise.turn(by: -60, seconds: 1) { _ in V3(0, 0, 1) }
check(near(clockwise.calibrator.turned, -60, 1), "по часовой — со знаком минус: рисунок стола стоит на месте")
quarter.turn(by: 90, seconds: 1) { _ in V3(0, 0, 1) }
if case .done(let made) = quarter.hold(V3(0, 0, 1), seconds: 2) { check((made.flatDegrees ?? 9) < 0.01, "ровный телефон — поправки нет") } else { check(false, "довернули — готово") }
var rounded = Bench(calibrator: LevelCalibrator(surface: .flat))
rounded.hold(V3(0, 0, 1), seconds: 1.5)
rounded.turn(by: 360, seconds: 2) { _ in V3(0, 0, 1) }
if case .turn = rounded.hold(V3(0, 0, 1), seconds: 2) {} else { check(false, "полный оборот — это не пол-оборота") }
var moved = Bench(calibrator: LevelCalibrator(surface: .flat))
moved.hold(LevelMath.gravity(mode: .flat, tilt: V2(12, 0)) * -1, seconds: 1.5)
moved.turn(by: 180, seconds: 1) { _ in V3(0, 0, 1) }
check(moved.hold(LevelMath.gravity(mode: .flat, tilt: V2(12, 0)) * -1, seconds: 1.5) == .failed(.tooBig), "переложили в другое место — говорим об этом")
var flipped = Bench(calibrator: LevelCalibrator(surface: .edge))
flipped.hold(onEdge(shelf: 0, error: 0, back: false, turn: .right), seconds: 1.5)
flipped.turn(by: 180, seconds: 1) { _ in onEdge(shelf: 0, error: 0, back: true, turn: .left) }
check(flipped.hold(onEdge(shelf: 0, error: 0, back: true, turn: .left), seconds: 1.5) == .failed(.otherEdge), "поставили на другое ребро — говорим об этом")
let finished = flipped.calibrator.step
flipped.hold(V3(0, 0, 1), seconds: 2)
check(flipped.calibrator.step == finished, "закончили — новые показания ничего не меняют")

// Хранение: пустое, полное, испорченное.
let full = LevelCalibration(flat: bump, flatDate: Date(timeIntervalSince1970: 100), edge: 0.4, edgeDate: Date(timeIntervalSince1970: 200))
let saved = try! JSONDecoder().decode(LevelCalibration.self, from: JSONEncoder().encode(full))
check(saved.edge == 0.4 && LevelMath.angle(saved.flat ?? .zero, bump) < 1e-6 && saved.checked == saved, "поправки хранятся")
let none = try! JSONDecoder().decode(LevelCalibration.self, from: Data("{}".utf8))
check(none.isEmpty && !none.isSet(for: .flat), "пустая запись — не настроено")
check(full.isSet(for: .flat) && full.isSet(for: .plumb) && full.isSet(for: .horizon), "настроено для обоих положений")
check(LevelCalibration(flat: V3(0, 0, 9), edge: 40).checked.isEmpty, "испорченная поправка не применяется")
check(near(full.flatDegrees ?? 0, 2, 0.05), "размер поправки плашмя — \(full.flatDegrees ?? 0)°")

// Показание задержали, а уклон выбрали потом — число то же, сравнили заново.
let lifted = still(.horizon, .right, -1.6)
let compared = lifted.against(.pipe50)
check(near(compared.slope, 1.6) && near(compared.deviation, 0.118) && compared.isLevel, "задержанное показание против 3 %: \(compared.deviation)°")
check(!lifted.against(.pipe110).isLevel && near(lifted.against(.level).deviation, 1.6), "против 2 % — уже не верно, без уклона — как было")
check(still(.plumb, .upright, 1).against(.pipe50).mode == .horizon, "отвесу уклон не задают")
check(near(still(.flat, .upright, 0.9, -0.9).against(.shower).deviation, abs(1.2728 - 1.1458)), "глазок сравнивает по направлению уклона")

// Касание сдвинуло телефон — задерживаем то, что было до касания.
var trail = LevelTrail()
check(trail.beforeTouch == nil, "ещё ничего не меряли — задерживать нечего")
var calmFrame = LevelFrame(), nudged = LevelFrame()
calmFrame.offset = V2(0.1, 0); calmFrame.isLevel = true
nudged.offset = V2(1.4, 0)
trail.add(calmFrame, at: 0)
check(trail.beforeTouch == calmFrame, "только открыли — первое показание")
for index in 1...90 { trail.add(index < 80 ? calmFrame : nudged, at: Double(index) / 60) }
check(trail.beforeTouch == calmFrame, "палец толкнул телефон — в записи спокойное показание")
for index in 91...130 { trail.add(nudged, at: Double(index) / 60) }
check(trail.beforeTouch == nudged, "телефон так и стоит — показание новое")
var other = nudged
other.mode = .plumb
trail.add(other, at: 131.0 / 60)
check(trail.beforeTouch?.mode == .plumb, "режим сменился — старое не показываем")

// MARK: Показание для приёмки

let wall = still(.plumb, .upright, 0.4)
let reading = LevelReading(frame: wall, slope: .level, isCalibrated: false, date: Date(timeIntervalSince1970: 0))
check(reading.mode == .plumb && near(reading.millimeters, 6.98, 0.05) && !reading.isLevel, "стена 0,4° — 7 мм на метр")
check(reading.error == 0.5 && LevelReading(frame: wall, slope: .level, isCalibrated: true).error == 0.2, "с показанием уходит и ошибка телефона")
check(reading.verdict(tolerance: 1) == .unsure, "7 мм при норме 1 мм — телефон ещё не судья: сам врёт на 9")
check(LevelReading(frame: still(.plumb, .upright, 1.2), slope: .level, isCalibrated: false).verdict(tolerance: 1) == .bad, "21 мм — это уже точно не по отвесу")
check(LevelReading(frame: still(.plumb, .upright, 0.05), slope: .level, isCalibrated: true).verdict(tolerance: 1) == .unsure, "ровная стена — «в норме» телефон не обещает")
check(LevelReading(frame: still(.flat, .upright, 0.05), slope: .level, isCalibrated: true).verdict(tolerance: 5) == .fine, "широкий допуск — хватает и телефона")
let copy = try! JSONDecoder().decode(LevelReading.self, from: JSONEncoder().encode(reading))
check(copy == reading, "показание сохраняется")
let drain = LevelReading(frame: still(.horizon, .left, 1.0, slope: .pipe110), slope: .pipe110, isCalibrated: false)
check(near(drain.slope, 1) && drain.targetPercent == 2 && near(drain.degrees, 0.146), "у трубы уходит и наклон, и нужный уклон")


// MARK: Камерой: край полки в кадре и настоящий наклон

/// Телефон держат прямо (`turn` — четверть), смотрят на стену z = −2 сбоку на `yaw` и сверху на `pitch`, чуть завалив на `roll`.
func camera(yaw: Double = 0, pitch: Double = 0, roll: Double = 0, turn: LumaPatch.Turn = .right) -> FrameCamera {
    func rad(_ v: Double) -> Double { v * .pi / 180 }
    func cross(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> SIMD3<Double> { SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x) }
    let look = SIMD3(sin(rad(yaw)) * cos(rad(pitch)), sin(rad(pitch)), -cos(rad(yaw)) * cos(rad(pitch))), back = -look
    let flat = SIMD3(cos(rad(yaw)), 0, sin(rad(yaw))), lift = cross(back, flat)
    // Экранные «вправо» и «вверх», потом — оси кадра камеры для этой четверти.
    let r = flat * cos(rad(roll)) + lift * sin(rad(roll)), u = lift * cos(rad(roll)) - flat * sin(rad(roll))
    let axes: (SIMD3<Double>, SIMD3<Double>)
    switch turn {
    case .none: axes = (r, u)
    case .right: axes = (-u, r)
    case .half: axes = (-r, -u)
    case .left: axes = (u, -r)
    }
    return FrameCamera(right: axes.0, up: axes.1, back: back, eye: SIMD3(-1.4 * tan(rad(yaw)), 0, 0), fx: 1500, fy: 1500, cx: 960, cy: 720, width: 1920, height: 1440)
}
let facingWall = SIMD3(0.0, 0, 1)
/// Полка на стене: светлая доска 3 см на серой стене, наклон `tilt`; шум — как у камеры в комнате.
func shelf(_ camera: FrameCamera, tilt: Double, wide: Double = 0.45, plain: Bool = false) -> LumaPatch {
    let sideways = camera.turn == .right || camera.turn == .left
    let across = sideways ? 270 : 360, down = sideways ? 360 : 270
    var seed: UInt64 = 7, values: [UInt8] = []
    for v in 0..<down { for u in 0..<across {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        let noise = Double(seed >> 60) - 7.5
        // Точка камеры собирает свет со всей своей площадки, а не с середины.
        var shade = 0.0
        for part in 0..<4 {
            var light = 120.0
            let at = camera.ray(Double(u) + 0.5, Double(v) + (Double(part) + 0.5) / 4, across: across, down: down)
            if let p = camera.hit(at, normal: facingWall, distance: 2), !plain {
                let edge = p.y - p.x * tan(tilt * .pi / 180)
                if abs(p.x) < wide, edge < 0, edge > -0.03 { light = 175 }
                // Картина сверху — тоже прямая, но дальше от прицела.
                if abs(p.x - 0.1) < 0.25, p.y > 0.42, p.y < 0.6 { light = 60 }
            }
            shade += light / 4
        }
        values.append(UInt8(min(max(shade + noise, 0), 255)))
    } }
    return LumaPatch(width: across, height: down, values: values)!
}
func measured(_ camera: FrameCamera, _ tilt: Double) -> ShelfTilt? {
    let patch = shelf(camera, tilt: tilt)
    let level = camera.level(wall: facingWall, across: patch.width, down: patch.height)
    return ShelfFinder.find(patch, level: level).flatMap { ShelfTilt($0, camera: camera, across: patch.width, down: patch.height, normal: facingWall, distance: 2) }
}
for turn in [LumaPatch.Turn.right, .none, .left, .half] {
    check(camera(turn: turn).turn == turn, "четверть \(turn) узнали по весу")
    let found = measured(camera(turn: turn), 1.5)
    check(found.map { near($0.degrees, 1.5, 0.12) } == true, "полка 1,5°, телефон \(turn): \(found?.degrees ?? .nan)")
}
let straight = measured(camera(), 0)
check(straight.map { abs($0.degrees) < 0.1 } == true, "ровная полка — ноль: \(straight?.degrees ?? .nan)")
// Сбоку и с заваленным телефоном: на картинке край косой, а наклон — настоящий.
for (yaw, pitch, roll) in [(18.0, 0.0, 0.0), (-20.0, 12.0, 0.0), (10.0, -10.0, 6.0)] {
    let found = measured(camera(yaw: yaw, pitch: pitch, roll: roll), -2)
    check(found.map { near($0.degrees, -2, 0.2) } == true, "сбоку \(yaw)°, завал \(roll)°: \(found?.degrees ?? .nan)")
    let even = measured(camera(yaw: yaw, pitch: pitch, roll: roll), 0)
    check(even.map { abs($0.degrees) < 0.15 } == true, "сбоку ровная — ровная: \(even?.degrees ?? .nan)")
}
let crooked = measured(camera(), 1.5)!
check(crooked.low == .left && near(crooked.length, 0.9, 0.1), "левый ниже, видно \(crooked.length) м")
check(near(crooked.rise, 0.0236, 0.003), "на 2 см: \(crooked.rise)")
check(ShelfFinder.find(shelf(camera(), tilt: 0, plain: true)) == nil, "гладкая стена — прямой нет, не выдумываем")

// Кадр камеры лежит на боку: пересчёт в прямой кадр и обратно сходится с лучами.
var raw = [UInt8](repeating: 90, count: 400 * 300)
for y in 0..<300 { for x in 200..<400 { raw[y * 400 + x] = 200 } }
let upright = raw.withUnsafeBufferPointer { LumaPatch(source: $0.baseAddress!, width: 400, height: 300, row: 400, turn: .right, side: 150) }!
check(upright.width == 150 && upright.height == 200, "кадр встал: \(upright.width) × \(upright.height)")
check(upright.values[20 * 150 + 75] == 90 && upright.values[180 * 150 + 75] == 200, "лево кадра камеры — верх комнаты")
let eyeing = camera(yaw: 12, pitch: 5, roll: 4)
let back2 = eyeing.pixel(eyeing.hit(eyeing.ray(80, 220, across: 270, down: 360), normal: facingWall, distance: 2)!, across: 270, down: 360)!
check(near(back2.u, 80) && near(back2.v, 220), "луч и точка — одно и то же: \(back2)")

// Показание не дрожит и не мигает.
var calmShelf = ShelfReading()
check(calmShelf.add(1.2) == nil && calmShelf.add(1.4) == nil && calmShelf.add(1.3) == 1.3, "показываем с третьего кадра")
for _ in 0..<9 { _ = calmShelf.add(0.1) }
check(calmShelf.isLevel, "стало ровно")
_ = calmShelf.add(5); check(calmShelf.isLevel == false || calmShelf.add(5) != nil, "другая полка — заново")
var lost = ShelfReading()
for _ in 0..<6 { _ = lost.add(0) }
check(lost.isLevel, "ровно")
for _ in 0..<8 { _ = lost.add(nil) }
check(!lost.isLevel && lost.add(nil) == nil, "край потеряли — не держим прежнее слово")

print(failures == 0 ? "Level: всё верно" : "Level: ошибок \(failures)")
exit(failures == 0 ? 0 : 1)
