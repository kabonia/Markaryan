import Foundation

// Управление видом студии: орбита, сдвиг, щипок к точке, границы, инерция, кадр (CameraRigMath). Run: sh Tests/run.sh
var failures = 0
var passed = 0
func check(_ ok: Bool, _ message: String) {
    if ok { passed += 1 } else { failures += 1; print("FAIL:", message) }
}
func near(_ a: Double, _ b: Double, _ tolerance: Double = 1e-9, message: String) { check(abs(a - b) <= tolerance, "\(message): \(a) ≠ \(b)") }
func nearV(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ tolerance: Double = 1e-9, message: String) {
    check(CameraRigMath.length(a - b) <= tolerance, "\(message): \(a) ≠ \(b)")
}

typealias M = CameraRigMath
let fov = 38.0 * .pi / 180
let base = M.Orbit(target: SIMD3(1, 0.5, -2), yaw: 0.42, pitch: 0.95, distance: 9)

// Орбита: глаз на расстоянии, базис ортонормирован, горизонт ровный.
near(M.length(base.eye - base.target), 9, 1e-12, message: "eye distance")
near(M.length(base.right), 1, 1e-12, message: "right unit")
near(M.length(base.up), 1, 1e-12, message: "up unit")
near(M.dot(base.right, base.forward), 0, 1e-12, message: "right ⟂ forward")
near(M.dot(base.up, base.forward), 0, 1e-12, message: "up ⟂ forward")
near(base.right.y, 0, message: "level horizon")
check(base.up.y > 0, "up points up")
let topDown = M.Orbit(target: .zero, yaw: 1, pitch: .pi / 2, distance: 5)
near(M.length(topDown.right), 1, 1e-12, message: "right defined from straight above")

// Камера → орбита → тот же глаз и взгляд (кадр не прыгает при начале жеста).
let synced = M.orbit(eye: base.eye, forward: base.forward, hint: base.target + base.right * 0.7, fallbackDistance: 5, minDistance: 0.3)
nearV(synced.eye, base.eye, 1e-9, message: "sync keeps eye")
nearV(synced.forward, base.forward, 1e-9, message: "sync keeps view")
near(synced.distance, 9, 1e-9, message: "sync depth = hint projected on the view ray")
let noHint = M.orbit(eye: base.eye, forward: base.forward, hint: nil, fallbackDistance: 4, minDistance: 0.3)
near(noHint.distance, 4, 1e-9, message: "fallback depth")
let behind = M.orbit(eye: base.eye, forward: base.forward, hint: base.eye - base.forward * 3, fallbackDistance: 4, minDistance: 0.3)
near(behind.distance, 4, 1e-9, message: "hint behind the camera ignored")

// Один палец: вправо — камера уходит влево (yaw меньше), вниз — выше над моделью.
let k = M.orbitRadiansPerPoint(viewWidth: 390)
check(k > 0.008 && k < 0.016, "orbit sensitivity ~0.6°/pt: \(k)")
let swung = M.orbited(base, dx: 100, dy: 50, radiansPerPoint: k)
check(swung.yaw < base.yaw, "drag right turns the model right")
check(swung.pitch > base.pitch, "drag down looks from above")
nearV(swung.target, base.target, message: "orbit keeps target")

// Два пальца: точка на глубине цели едет ровно вместе с пальцами.
let w = M.worldPerPoint(depth: 9, fovY: fov, viewHeight: 800)
near(w * 800, 2 * 9 * tan(fov / 2), 1e-12, message: "world per point spans the frame")
let moved = M.panned(base, dx: 40, dy: -30, worldPerPoint: w)
nearV(moved.target, base.target - base.right * (40 * w) + base.up * (-30 * w), 1e-12, message: "pan in screen plane")
near(moved.distance, base.distance, message: "pan keeps distance")

// Щипок к точке: точка под пальцами остаётся на том же месте экрана.
func project(_ o: M.Orbit, _ p: SIMD3<Double>, width: Double, height: Double) -> (Double, Double) {
    let v = p - o.eye
    let z = M.dot(v, o.forward)
    let tanV = tan(fov / 2), tanH = tanV * width / height
    let nx = M.dot(v, o.right) / z / tanH, ny = M.dot(v, o.up) / z / tanV
    return ((nx + 1) / 2 * width, (1 - ny) / 2 * height)
}
let ray = M.ray(base, x: 120, y: 610, width: 390, height: 844, fovY: fov)
let anchor = M.hitPlane(origin: ray.origin, direction: ray.direction, y: 0)
check(anchor != nil, "finger ray hits the floor")
if let anchor {
    let before = project(base, anchor, width: 390, height: 844)
    near(before.0, 120, 1e-6, message: "ray round-trip x")
    near(before.1, 610, 1e-6, message: "ray round-trip y")
    for factor in [0.35, 0.8, 1.7] {
        let z = M.zoomed(base, factor: factor, anchor: anchor)
        let after = project(z, anchor, width: 390, height: 844)
        near(after.0, 120, 1e-6, message: "zoom ×\(factor) keeps anchor x")
        near(after.1, 610, 1e-6, message: "zoom ×\(factor) keeps anchor y")
        near(z.distance, 9 * factor, 1e-12, message: "zoom scales distance")
        // Плавный переход между двумя кадрами одного щипка тоже держит точку.
        let mid = base.mixed(toward: z, 0.37)
        let m = project(mid, anchor, width: 390, height: 844)
        near(m.0, 120, 1e-6, message: "smoothed zoom keeps anchor x")
        near(m.1, 610, 1e-6, message: "smoothed zoom keeps anchor y")
    }
}
check(M.hitPlane(origin: SIMD3(0, 2, 0), direction: SIMD3(0, 1, 0), y: 0) == nil, "ray up misses the floor")

// Поворот двумя пальцами вокруг точки: точка на месте, цель вращается вокруг неё.
let pivot = SIMD3<Double>(3, 0, 1)
let tw = M.twisted(base, by: 0.6, around: pivot)
near(M.length(tw.target - pivot), M.length(base.target - pivot), 1e-12, message: "twist keeps radius")
near(tw.yaw - base.yaw, 0.6, 1e-12, message: "twist turns the view")
near(tw.target.y, base.target.y, message: "twist stays level")

// Углы.
near(abs(M.wrapAngle(3 * .pi)), .pi, 1e-9, message: "wrap 3π")
near(M.wrapAngle(4), 4 - 2 * .pi, 1e-12, message: "wrap 4")
near(M.shortestAngle(from: 3.1, to: -3.1), 2 * .pi - 6.2, 1e-12, message: "shortest across ±π")
let mixed = M.Orbit(target: .zero, yaw: 3.1, pitch: 0.5, distance: 2).mixed(toward: M.Orbit(target: .zero, yaw: -3.1, pitch: 0.5, distance: 2), 0.5)
check(abs(mixed.yaw) > 3.1, "mix takes the short way: \(mixed.yaw)")

// Резинка: внутри — как есть, за границей — меньше, но монотонно и не дальше диапазона.
near(M.rubberBand(0.5, min: 0, max: 1, range: 0.3), 0.5, message: "inside untouched")
let r1 = M.rubberBand(1.2, min: 0, max: 1, range: 0.3), r2 = M.rubberBand(2, min: 0, max: 1, range: 0.3), r3 = M.rubberBand(100, min: 0, max: 1, range: 0.3)
check(r1 > 1 && r1 < 1.2, "rubber resists: \(r1)")
check(r2 > r1 && r3 > r2 && r3 < 1.3, "rubber monotone and bounded: \(r1) \(r2) \(r3)")
check(M.rubberBand(-1, min: 0, max: 1, range: 0.3) < 0, "rubber below")
near(M.rubberBand(.nan, min: 0, max: 1, range: 0.3), 0, message: "nan safe")
// Обратная резинка: подхват пружинящего вида — новое касание начинается ровно с показанного.
for raw in [-3.0, -0.4, 0.5, 1.2, 2, 40] {
    let shown = M.rubberBand(raw, min: 0, max: 1, range: 0.3)
    near(M.rubberBandInverse(shown, min: 0, max: 1, range: 0.3), raw, 1e-6 * max(1, abs(raw)), message: "rubber inverse \(raw)")
}
check(M.rubberBandInverse(5, min: 0, max: 1, range: 0.3).isFinite, "inverse past the range stays finite")

// Границы под модель: квартира 10 × 8 м, стены 2,8 м.
let flat = M.Box(min: SIMD3(0, 0, 0), max: SIMD3(10, 2.8, 8))
near(flat.radius, (100.0 + 7.84 + 64).squareRoot() / 2, 1e-12, message: "box radius")
let limits = M.Limits.around(flat, fovY: fov, aspect: 0.46, keepOutside: false)
check(limits.minDistance >= 0.35 && limits.minDistance < 2, "min distance sane: \(limits.minDistance)")
check(limits.maxDistance > M.fitDistance(radius: flat.radius, fovY: fov, aspect: 0.46) * 2, "can zoom out past the fit")
var wild = M.Orbit(target: SIMD3(40, -5, 40), yaw: 0, pitch: -0.5, distance: 500)
let hard = M.clamped(wild, limits)
check(hard.pitch >= limits.minPitch - 1e-12, "pitch clamped")
check(hard.distance <= limits.maxDistance + 1e-9, "distance clamped")
check(hard.target.y >= 0, "target above floor")
check(hard.target.x <= 10 + max(1, flat.radius * 0.5) + 1e-9, "target near the model")
let soft = M.rubbered(wild, limits)
check(soft.distance > limits.maxDistance && soft.distance < limits.maxDistance * 1.5, "distance rubber: \(soft.distance)")
check(soft.pitch < limits.minPitch && soft.pitch > limits.minPitch - 0.25, "pitch rubber")
// Подхват на лету: сырая орбита показывается ровно так, как вид стоял (нет скачка внутрь границ).
let bouncing = M.rubbered(M.Orbit(target: SIMD3(14, 1, 3), yaw: 0.3, pitch: 1.75, distance: 200), limits)
let caught = M.unrubbered(bouncing, limits)
let reshown = M.rubbered(caught, limits)
nearV(reshown.target, bouncing.target, 1e-6, message: "catch keeps target")
near(reshown.pitch, bouncing.pitch, 1e-6, message: "catch keeps pitch")
near(reshown.distance, bouncing.distance, 1e-6 * bouncing.distance, message: "catch keeps distance")
check(caught.distance > bouncing.distance, "raw distance is further out than shown")
// Глаз никогда не ниже пола.
wild = M.Orbit(target: SIMD3(5, 0, 4), yaw: 0.3, pitch: -0.4, distance: 6)
for o in [M.clamped(wild, limits), M.rubbered(wild, limits), M.constrained(wild, limits)] {
    check(o.eye.y >= 0.12 - 1e-9, "eye above floor: \(o.eye.y)")
}

// «Снаружи»: глаз не заходит в стены дома.
let house = M.Box(min: SIMD3(-6, 0, -5), max: SIMD3(6, 7, 5))
let outside = M.Limits.around(house, fovY: fov, aspect: 0.46, keepOutside: true)
let inside = M.Orbit(target: house.center, yaw: 0.8, pitch: 0.3, distance: 2)
let pushed = M.constrained(inside, outside)
check(!house.expanded(by: outside.wallMargin).contains(pushed.eye), "eye pushed out of the walls")
near(pushed.yaw, inside.yaw, message: "push keeps the angle")
let far = M.Orbit(target: house.center, yaw: 0.8, pitch: 0.3, distance: 30)
near(M.constrained(far, outside).distance, 30, message: "outside already: untouched")
let hit = M.rayBox(origin: SIMD3(-20, 1, 0), direction: SIMD3(1, 0, 0), box: house)
check(hit != nil && abs(hit!.enter - 14) < 1e-9 && abs(hit!.exit - 26) < 1e-9, "ray box slabs")
check(M.rayBox(origin: SIMD3(-20, 9, 0), direction: SIMD3(1, 0, 0), box: house) == nil, "ray above misses")

// Кадр целиком: шар в кадре по узкой стороне.
let d = M.fitDistance(radius: 5, fovY: fov, aspect: 0.5)
let half = min(fov / 2, atan(tan(fov / 2) * 0.5))
near(5 / d, sin(half), 1e-12, message: "fit tangent to the frame")
check(M.fitDistance(radius: 5, fovY: fov, aspect: 2) < d, "landscape fits closer")
let fitted = M.fit(flat, yaw: 2, pitch: 0.05, fovY: fov, aspect: 0.5, limits: limits)
nearV(fitted.target, flat.center, message: "fit aims at the centre")
near(fitted.yaw, 2, message: "fit keeps the side")
check(fitted.pitch >= 20 * .pi / 180 - 1e-12, "fit lifts a flat view")

// Двойной тап: сначала к точке, вблизи — вписать.
let fitD = M.fitDistance(radius: flat.radius, fovY: fov, aspect: 0.5)
let atFit = M.Orbit(target: flat.center, yaw: 0.4, pitch: 0.9, distance: fitD)
let tapped = M.doubleTapZoom(atFit, at: SIMD3(2, 0, 2), fitDistance: fitD, limits: limits)
check(tapped != nil, "first double tap zooms")
if let tapped {
    nearV(tapped.target, SIMD3(2, 0, 2), 1e-9, message: "tapped point in the centre")
    check(tapped.distance < fitD * 0.6 && tapped.distance >= limits.minDistance, "closer, not too close")
    check(M.doubleTapZoom(tapped, at: SIMD3(3, 0, 3), fitDistance: fitD, limits: limits) == nil, "second double tap fits")
}

// Инерция и сглаживание не зависят от частоты кадров.
var v60 = 2.0, v120 = 2.0
for _ in 0..<60 { v60 = M.decayed(v60, dt: 1.0 / 60, tau: 0.3) }
for _ in 0..<120 { v120 = M.decayed(v120, dt: 1.0 / 120, tau: 0.3) }
near(v60, v120, 1e-12, message: "decay frame-rate independent")
near(v60, 2 * exp(-1 / 0.3), 1e-12, message: "decay one second")
var p60 = 0.0, p120 = 0.0
for _ in 0..<30 { p60 += (1 - p60) * M.smoothing(dt: 1.0 / 60, tau: 0.05) }
for _ in 0..<60 { p120 += (1 - p120) * M.smoothing(dt: 1.0 / 120, tau: 0.05) }
near(p60, p120, 1e-12, message: "smoothing frame-rate independent")
near(M.smoothing(dt: 0.1, tau: 0), 1, message: "no smoothing")
near(M.decayed(5, dt: 0.1, tau: 0), 0, message: "reduce motion: no inertia")
near(M.glide(2, tau: 0.3), 0.6, 1e-12, message: "glide distance")

// Скорость пальца: по последним точкам; палец остановился — без броска.
var tracker = M.VelocityTracker()
for i in 0...20 { tracker.add([Double(i) * 5, 0], at: Double(i) / 120) }
let vel = tracker.velocity(now: 20.0 / 120)
check(vel.count == 2 && abs(vel[0] - 600) < 1e-6 && abs(vel[1]) < 1e-9, "steady 600 pt/s: \(vel)")
check(tracker.samples.count <= 24, "tracker keeps a short history")
check(tracker.velocity(now: 20.0 / 120 + 0.2) == [0, 0], "finger rested: no fling")
tracker.reset()
check(tracker.velocity().isEmpty, "empty tracker")

// 2D: щипок держит точку плана под пальцами, сдвиг ограничен, двойной тап — приблизить/вписать.
let view = M.CanvasView(zoom: 1.3, panX: 12, panY: -8)
let content = M.canvasContent(atX: 250, y: 300, baseX: 195, baseY: 420, view: view)
let zoomedView = M.canvasKeeping(contentX: content.x, contentY: content.y, atX: 250, y: 300, baseX: 195, baseY: 420, zoom: 3)
let back = M.canvasContent(atX: 250, y: 300, baseX: 195, baseY: 420, view: zoomedView)
near(back.x, content.x, 1e-9, message: "canvas anchor x")
near(back.y, content.y, 1e-9, message: "canvas anchor y")
near(zoomedView.zoom, 3, message: "canvas zoom set")
let limit = M.canvasPanLimit(content: 300, free: 360, zoom: 1, keep: 80)
near(limit, 150 + 180 - 80, message: "pan keeps 80 pt of plan on screen")
near(M.canvasPanLimit(content: 10, free: 360, zoom: 1, keep: 80), 5 + 180 - 10, message: "tiny plan may reach the edge")
let rub = M.canvasRubbered(M.CanvasView(zoom: 20, panX: 1000, panY: 0), minZoom: 0.5, maxZoom: 8, limitX: limit, limitY: 100, range: 60)
check(rub.zoom > 8 && rub.zoom < 8 * 1.4, "canvas zoom rubber: \(rub.zoom)")
check(rub.panX > limit && rub.panX < limit + 60, "canvas pan rubber: \(rub.panX)")
near(rub.panY, 0, message: "canvas pan inside")
near(M.canvasDoubleTapZoom(current: 1) ?? -1, 2.5, message: "double tap zooms in")
check(M.canvasDoubleTapZoom(current: 2.5) == nil, "double tap again fits")
near(M.canvasDoubleTapZoom(current: 0.6) ?? -1, 2.5, message: "zoomed out: zoom in from fit")
near(M.canvasDoubleTapZoom(current: 1, step: 20) ?? -1, 8, message: "double tap respects max")

print("CameraRig tests: \(passed) passed, \(failures) failed")
if failures > 0 { exit(1) }
