import Foundation

// «Вау»‑эффекты: кривые, очередь, морф контура, окно «по запуску» (WowMath). Run: sh Tests/run.sh
var failures = 0
var passed = 0
func check(_ ok: Bool, _ message: String) {
    if ok { passed += 1 } else { failures += 1; print("FAIL:", message) }
}
func near(_ a: Double, _ b: Double, _ tolerance: Double = 1e-9, message: String) { check(abs(a - b) <= tolerance, "\(message): \(a) ≠ \(b)") }

// Кривые начинаются в 0 и кончаются в 1, монотонны (кроме перелёта «поп»).
for curve in [WowMath.easeOutCubic, WowMath.easeInOutCubic, WowMath.cameraBlend] {
    near(curve(0), 0, message: "curve(0)")
    near(curve(1), 1, message: "curve(1)")
    var last = -1.0
    for i in 0...100 { let v = curve(Double(i) / 100); check(v >= last - 1e-12, "monotonic at \(i)"); last = v }
}
near(WowMath.easeOutBack(0), 0, message: "back(0)")
near(WowMath.easeOutBack(1), 1, message: "back(1)")
let peak = (0...100).map { WowMath.easeOutBack(Double($0) / 100) }.max() ?? 0
check(peak > 1.02 && peak < 1.2, "back overshoots a little: \(peak)")
near(WowMath.easeOutCubic(-3), 0, message: "clamped below")
near(WowMath.easeOutCubic(7), 1, message: "clamped above")
near(WowMath.clamp01(.nan), 0, message: "nan → 0")

// Отрезок времени.
near(WowMath.local(0.1, start: 0.2, duration: 0.4), 0, message: "before start")
near(WowMath.local(0.4, start: 0.2, duration: 0.4), 0.5, message: "middle")
near(WowMath.local(0.9, start: 0.2, duration: 0.4), 1, message: "after end")
near(WowMath.local(0.3, start: 0.2, duration: 0), 1, message: "zero duration")

// Очередь: шаг и потолок — даже 20‑й блок не ждёт дольше потолка, всё укладывается в 0,9 с.
near(WowMath.stagger(0, step: 0.06), 0, message: "first")
near(WowMath.stagger(3, step: 0.06), 0.18, 1e-12, message: "fourth")
near(WowMath.stagger(20, step: 0.06), 0.4, message: "capped")
near(WowMath.stagger(-2, step: 0.06), 0, message: "negative index")
check(WowMath.stagger(99, step: 0.06) + 0.5 <= WowMath.maxDuration, "rise fits the budget")

// Окно «по запуску».
let start = Date(timeIntervalSince1970: 1000)
check(WowMath.shouldAnimate(firstStart: nil, now: start), "first appear animates")
check(WowMath.shouldAnimate(firstStart: start, now: start.addingTimeInterval(0.3)), "sibling in window animates")
check(!WowMath.shouldAnimate(firstStart: start, now: start.addingTimeInterval(5)), "return later: no replay")

// Морф контура.
let raw = [SIMD2<Double>(0, 0.02), SIMD2(6.21, -0.03), SIMD2(6.18, 5.2), SIMD2(0.03, 5.22)]
let clean = [SIMD2<Double>(0, 0), SIMD2(6.2, 0), SIMD2(6.2, 5.2), SIMD2(0, 5.2)]
check(WowMath.morph(from: raw, to: clean, t: 0) == raw, "morph t=0 is raw")
check(WowMath.morph(from: raw, to: clean, t: 1) == clean, "morph t=1 is clean")
let half = WowMath.morph(from: raw, to: clean, t: 0.5)
near(half[1].x, 6.205, 1e-9, message: "morph half x")
near(half[1].y, -0.015, 1e-9, message: "morph half y")
check(WowMath.morph(from: raw, to: Array(clean.prefix(3)), t: 0.3).count == 3, "different counts → clean")
check(WowMath.morph(from: [], to: clean, t: 0.3) == clean, "empty raw → clean")

// Падение предмета: 0.6 → 1.05 → 1.
near(WowMath.dropScale(0), 0.6, 1e-9, message: "drop start")
near(WowMath.dropScale(0.65), 1.05, 1e-9, message: "drop peak")
near(WowMath.dropScale(1), 1, 1e-9, message: "drop end")
let dropMax = (0...200).map { WowMath.dropScale(Double($0) / 200) }.max() ?? 0
check(dropMax <= 1.05 + 1e-9, "drop never exceeds 1.05")

// Галочки на углах.
let ticks = WowMath.tickTimes(count: 4, start: 0.35, end: 0.8)
check(ticks.count == 4, "four ticks")
near(ticks.first ?? -1, 0.35, message: "first tick")
near(ticks.last ?? -1, 0.8, 1e-12, message: "last tick")
check(zip(ticks, ticks.dropFirst()).allSatisfy { $0 < $1 }, "ticks in order")
check(WowMath.tickTimes(count: 0, start: 0, end: 1).isEmpty, "no corners")
near(WowMath.tickTimes(count: 1, start: 0.4, end: 0.8)[0], 0.4, message: "one corner")
check((WowMath.tickTimes(count: 12, start: 0.3, end: 0.72).last ?? 9) + 0.16 <= WowMath.maxDuration + 1e-9, "ticks fit the budget")

print("Wow tests: \(passed) passed, \(failures) failed")
if failures > 0 { exit(1) }
