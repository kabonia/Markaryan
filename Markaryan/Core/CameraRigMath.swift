import Foundation

/// Чистая математика управления видом студии — без UIKit и SceneKit (проверяется тестами на Linux):
/// орбита 3D‑камеры (поворот, наклон с упорами, сдвиг в плоскости экрана, щипок к точке под пальцами),
/// «резиновые» границы, инерция с затуханием, кадр по габаритам модели и тот же набор для 2D‑холста плана.
enum CameraRigMath {
    typealias V3 = SIMD3<Double>

    // MARK: Векторы (simd на Linux нет)

    static func dot(_ a: V3, _ b: V3) -> Double { a.x * b.x + a.y * b.y + a.z * b.z }
    static func cross(_ a: V3, _ b: V3) -> V3 { V3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x) }
    static func length(_ a: V3) -> Double { dot(a, a).squareRoot() }
    static func normalize(_ a: V3) -> V3 { let l = length(a); return l > 1e-12 ? a / l : V3(0, 0, -1) }
    static func clamp(_ x: Double, _ lo: Double, _ hi: Double) -> Double { x.isFinite ? min(max(x, lo), max(lo, hi)) : lo }

    // MARK: Габариты модели

    struct Box: Equatable {
        var min: V3
        var max: V3
        init(min: V3, max: V3) {
            self.min = V3(Swift.min(min.x, max.x), Swift.min(min.y, max.y), Swift.min(min.z, max.z))
            self.max = V3(Swift.max(min.x, max.x), Swift.max(min.y, max.y), Swift.max(min.z, max.z))
        }
        var center: V3 { (min + max) / 2 }
        var size: V3 { max - min }
        /// Полудиагональ — радиус описанной сферы.
        var radius: Double { CameraRigMath.length(size) / 2 }
        func expanded(by margin: Double) -> Box { Box(min: min - V3(repeating: margin), max: max + V3(repeating: margin)) }
        func contains(_ p: V3) -> Bool {
            p.x >= min.x && p.x <= max.x && p.y >= min.y && p.y <= max.y && p.z >= min.z && p.z <= max.z
        }
    }

    // MARK: Орбита

    /// Камера смотрит на `target` с расстояния `distance`; `yaw` — поворот вокруг вертикали, `pitch` — высота
    /// над горизонтом (рад). Глаз = target + direction × distance, «верх» кадра — всегда вертикаль (без завала).
    struct Orbit: Equatable {
        var target: V3
        var yaw: Double
        var pitch: Double
        var distance: Double

        /// От цели к глазу (единичный).
        var direction: V3 { V3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) }
        var eye: V3 { target + direction * distance }
        var forward: V3 { -direction }
        /// Вправо по экрану — всегда горизонтально (и сверху вниз тоже определено).
        var right: V3 { V3(cos(yaw), 0, -sin(yaw)) }
        /// Вверх по экрану.
        var up: V3 { CameraRigMath.cross(right, forward) }

        /// Плавный переход: цель и расстояние — линейно (щипок к точке остаётся точным), углы — по кратчайшей дуге.
        func mixed(toward goal: Orbit, _ t: Double) -> Orbit {
            let t = CameraRigMath.clamp(t, 0, 1)
            return Orbit(target: target + (goal.target - target) * t,
                         yaw: yaw + CameraRigMath.shortestAngle(from: yaw, to: goal.yaw) * t,
                         pitch: pitch + (goal.pitch - pitch) * t,
                         distance: distance + (goal.distance - distance) * t)
        }

        /// Почти совпадают (для остановки по кадрам).
        func isClose(to other: Orbit, scale: Double) -> Bool {
            let s = Swift.max(scale, 0.01)
            return CameraRigMath.length(target - other.target) < s * 1e-4
                && abs(CameraRigMath.shortestAngle(from: yaw, to: other.yaw)) < 1e-4
                && abs(pitch - other.pitch) < 1e-4
                && abs(distance - other.distance) < s * 1e-4
        }
    }

    static func wrapAngle(_ a: Double) -> Double {
        guard a.isFinite else { return 0 }
        var x = fmod(a + .pi, 2 * .pi)
        if x < 0 { x += 2 * .pi }
        return x - .pi
    }

    static func shortestAngle(from a: Double, to b: Double) -> Double { wrapAngle(b - a) }

    /// Орбита по нынешней камере: глаз и взгляд берутся как есть (кадр не прыгает), цель — на луче взгляда,
    /// на глубине подсказки (прежняя точка вращения) или, если её нет, на `fallbackDistance`.
    static func orbit(eye: V3, forward: V3, hint: V3?, fallbackDistance: Double, minDistance: Double) -> Orbit {
        let f = normalize(forward)
        let depth = hint.map { dot($0 - eye, f) } ?? fallbackDistance
        let distance = max(minDistance, depth.isFinite && depth > 0 ? depth : fallbackDistance)
        let back = -f
        let pitch = asin(clamp(back.y, -1, 1))
        let flat = (back.x * back.x + back.z * back.z).squareRoot()
        let yaw = flat > 1e-9 ? atan2(back.x, back.z) : 0
        return Orbit(target: eye + f * distance, yaw: yaw, pitch: pitch, distance: distance)
    }

    // MARK: Жесты

    /// Радиан на точку экрана: полный оборот — примерно за полторы ширины экрана (точно и без «рывков»).
    static func orbitRadiansPerPoint(viewWidth: Double) -> Double { 2 * .pi / (max(viewWidth, 200) * 1.45) }

    /// Один палец: вправо — модель поворачивается вправо (камера уходит влево), вниз — смотрим сверху.
    static func orbited(_ o: Orbit, dx: Double, dy: Double, radiansPerPoint k: Double) -> Orbit {
        var r = o
        r.yaw -= dx * k
        r.pitch += dy * k * 0.8
        return r
    }

    /// Метров сцены на точку экрана на глубине `depth` (вертикальный угол обзора `fovY`, высота кадра в точках).
    static func worldPerPoint(depth: Double, fovY: Double, viewHeight: Double) -> Double {
        2 * max(depth, 0.01) * tan(fovY / 2) / max(viewHeight, 1)
    }

    /// Два пальца: сдвиг в плоскости экрана — точка под пальцами едет вместе с ними.
    static func panned(_ o: Orbit, dx: Double, dy: Double, worldPerPoint w: Double) -> Orbit {
        var r = o
        r.target = r.target - o.right * (dx * w) + o.up * (dy * w)
        return r
    }

    /// Масштаб к точке: всё «растягивается» от точки `anchor`, поэтому она остаётся под пальцами.
    /// factor < 1 — ближе, > 1 — дальше.
    static func zoomed(_ o: Orbit, factor: Double, anchor: V3) -> Orbit {
        let k = factor.isFinite && factor > 0 ? factor : 1
        var r = o
        r.target = anchor + (o.target - anchor) * k
        r.distance = o.distance * k
        return r
    }

    /// Поворот двумя пальцами вокруг вертикали через `pivot` (взгляд вращается вместе).
    static func twisted(_ o: Orbit, by angle: Double, around pivot: V3) -> Orbit {
        var r = o
        let c = cos(angle), s = sin(angle)
        let v = o.target - pivot
        r.target = pivot + V3(v.x * c + v.z * s, v.y, -v.x * s + v.z * c)
        r.yaw = o.yaw + angle
        return r
    }

    // MARK: Луч через точку экрана

    /// Луч из глаза через точку `(x, y)` кадра `width × height` (y вниз). `fovY` — вертикальный угол обзора.
    static func ray(_ o: Orbit, x: Double, y: Double, width: Double, height: Double, fovY: Double) -> (origin: V3, direction: V3) {
        let w = max(width, 1), h = max(height, 1)
        let tanV = tan(fovY / 2), tanH = tanV * w / h
        let nx = (x / w) * 2 - 1, ny = 1 - (y / h) * 2
        return (o.eye, normalize(o.forward + o.right * (nx * tanH) + o.up * (ny * tanV)))
    }

    /// Пересечение луча с горизонтальной плоскостью высоты `y` (только впереди глаза).
    static func hitPlane(origin: V3, direction: V3, y: Double) -> V3? {
        guard abs(direction.y) > 1e-6 else { return nil }
        let t = (y - origin.y) / direction.y
        guard t > 0, t.isFinite else { return nil }
        return origin + direction * t
    }

    /// Пересечение луча с коробкой: [вход, выход] по параметру луча (вход ≥ 0) или nil.
    static func rayBox(origin: V3, direction: V3, box: Box) -> (enter: Double, exit: Double)? {
        var t0 = 0.0, t1 = Double.greatestFiniteMagnitude
        for axis in 0..<3 {
            let o = origin[axis], d = direction[axis], lo = box.min[axis], hi = box.max[axis]
            if abs(d) < 1e-12 {
                if o < lo || o > hi { return nil }
                continue
            }
            var a = (lo - o) / d, b = (hi - o) / d
            if a > b { swap(&a, &b) }
            t0 = max(t0, a); t1 = min(t1, b)
            if t0 > t1 { return nil }
        }
        return (t0, t1)
    }

    // MARK: Границы

    struct Limits: Equatable {
        var minDistance: Double = 0.6
        var maxDistance: Double = 60
        /// Наклон, рад: снизу — чуть над горизонтом, сверху — почти отвесно (без вырождения).
        var minPitch: Double = 5 * .pi / 180
        var maxPitch: Double = 89 * .pi / 180
        /// Модель: цель держится над её полом и не уезжает дальше половины размера за край.
        var box: Box?
        /// Глаз не ниже пола (+ запас).
        var floorY: Double?
        /// «Снаружи»: глаз не заходит внутрь стен модели.
        var keepOutside = false
        var wallMargin: Double = 0.4

        /// Границы под модель: от трети метра до трёх «кадров целиком».
        static func around(_ box: Box, fovY: Double, aspect: Double, keepOutside: Bool) -> Limits {
            var l = Limits()
            let fit = CameraRigMath.fitDistance(radius: box.radius, fovY: fovY, aspect: aspect)
            l.minDistance = max(0.35, min(box.radius * 0.12, 2.5))
            l.maxDistance = max(fit * 3, l.minDistance * 4)
            l.box = box
            l.floorY = box.min.y
            l.keepOutside = keepOutside
            return l
        }

        /// Насколько далеко цель может уйти от модели.
        var targetBox: Box? {
            guard let box else { return nil }
            let slack = max(1, box.radius * 0.5)
            return Box(min: V3(box.min.x - slack, box.min.y, box.min.z - slack),
                       max: V3(box.max.x + slack, box.max.y + 0.5, box.max.z + slack))
        }
    }

    /// iOS‑«резинка»: за границей значение уходит всё медленнее (не дальше `range`).
    static func rubberBand(_ value: Double, min lo: Double, max hi: Double, range: Double, coefficient c: Double = 0.55) -> Double {
        guard value.isFinite else { return lo }
        let r = max(range, 1e-9)
        func pull(_ over: Double) -> Double { (1 - 1 / (over * c / r + 1)) * r }
        if value < lo { return lo - pull(lo - value) }
        if value > hi { return hi + pull(value - hi) }
        return value
    }

    /// Обратная «резинке»: какое сырое значение даёт показанное `value` (подхват вида на лету — без скачка внутрь).
    static func rubberBandInverse(_ value: Double, min lo: Double, max hi: Double, range: Double, coefficient c: Double = 0.55) -> Double {
        guard value.isFinite else { return lo }
        let r = max(range, 1e-9)
        func push(_ pulled: Double) -> Double {
            let p = Swift.min(pulled, r * 0.999)
            return (r / c) * (1 / (1 - p / r) - 1)
        }
        if value < lo { return lo - push(lo - value) }
        if value > hi { return hi + push(value - hi) }
        return value
    }

    /// Жёстко в границах (куда возвращается «резинка»).
    static func clamped(_ o: Orbit, _ l: Limits) -> Orbit {
        var r = o
        r.pitch = clamp(o.pitch, l.minPitch, l.maxPitch)
        r.distance = clamp(o.distance, l.minDistance, l.maxDistance)
        if let tb = l.targetBox {
            r.target = V3(clamp(o.target.x, tb.min.x, tb.max.x), clamp(o.target.y, tb.min.y, tb.max.y), clamp(o.target.z, tb.min.z, tb.max.z))
        }
        return constrained(r, l)
    }

    /// С «резинкой»: во время жеста за границу можно чуть потянуть.
    static func rubbered(_ o: Orbit, _ l: Limits) -> Orbit {
        var r = o
        r.pitch = rubberBand(o.pitch, min: l.minPitch, max: l.maxPitch, range: 0.25)
        // Расстояние — в логарифме: «тянется» одинаково близко и далеко.
        let ld = log(max(o.distance, 1e-6))
        r.distance = exp(rubberBand(ld, min: log(l.minDistance), max: log(l.maxDistance), range: 0.35))
        if let tb = l.targetBox {
            let range = max(0.5, tb.size.x * 0.1, tb.size.z * 0.1)
            r.target = V3(rubberBand(o.target.x, min: tb.min.x, max: tb.max.x, range: range),
                          rubberBand(o.target.y, min: tb.min.y, max: tb.max.y, range: 0.5),
                          rubberBand(o.target.z, min: tb.min.z, max: tb.max.z, range: range))
        }
        return constrained(r, l)
    }

    /// Сырая орбита, которую `rubbered` покажет как `o` (новый жест подхватывает пружинящий вид без скачка).
    static func unrubbered(_ o: Orbit, _ l: Limits) -> Orbit {
        var r = o
        r.pitch = rubberBandInverse(o.pitch, min: l.minPitch, max: l.maxPitch, range: 0.25)
        let ld = log(max(o.distance, 1e-6))
        r.distance = exp(rubberBandInverse(ld, min: log(l.minDistance), max: log(l.maxDistance), range: 0.35))
        if let tb = l.targetBox {
            let range = max(0.5, tb.size.x * 0.1, tb.size.z * 0.1)
            r.target = V3(rubberBandInverse(o.target.x, min: tb.min.x, max: tb.max.x, range: range),
                          rubberBandInverse(o.target.y, min: tb.min.y, max: tb.max.y, range: 0.5),
                          rubberBandInverse(o.target.z, min: tb.min.z, max: tb.max.z, range: range))
        }
        return r
    }

    /// Жёсткие правила, которые не «тянутся»: глаз над полом, снаружи — не в стенах.
    static func constrained(_ o: Orbit, _ l: Limits) -> Orbit {
        var r = o
        r.distance = max(r.distance, 0.05)
        if let floor = l.floorY {
            let need = floor + 0.12 - r.target.y
            if need > -r.distance {
                // Глаз ниже пола — приподнять наклон ровно настолько, насколько нужно.
                let s = clamp(need / r.distance, -1, 1)
                if sin(r.pitch) < s { r.pitch = min(asin(s), l.maxPitch) }
            }
        }
        if l.keepOutside, let box = l.box {
            let wall = box.expanded(by: l.wallMargin)
            if wall.contains(r.eye), let hit = rayBox(origin: r.target, direction: r.direction, box: wall) {
                // Цель внутри модели — глаз за выход луча; снаружи — перед входом, если так ближе к пальцам.
                let before = hit.enter - 0.01, after = hit.exit + 0.01
                if hit.enter > 1e-9, before >= l.minDistance, abs(before - r.distance) < abs(after - r.distance) {
                    r.distance = before
                } else {
                    r.distance = after
                }
            }
        }
        return r
    }

    // MARK: Кадр целиком

    /// Расстояние, при котором шар радиуса `radius` целиком в кадре по узкой стороне (`fill` — доля кадра).
    static func fitDistance(radius: Double, fovY: Double, aspect: Double, fill: Double = 1) -> Double {
        let half = min(fovY / 2, atan(tan(fovY / 2) * max(aspect, 0.05)))
        return max(radius, 0.3) / max(sin(half), 1e-3) / max(fill, 0.1)
    }

    /// Весь объект в кадре с нынешней стороны (поворот сохраняется, наклон — в границах).
    static func fit(_ box: Box, yaw: Double, pitch: Double, fovY: Double, aspect: Double, limits: Limits) -> Orbit {
        let p = clamp(pitch, max(limits.minPitch, 20 * .pi / 180), limits.maxPitch)
        return Orbit(target: box.center, yaw: yaw, pitch: p, distance: fitDistance(radius: box.radius, fovY: fovY, aspect: aspect))
    }

    /// Двойной тап: к точке (она в центре, ближе в `step` раз, не ближе минимума). nil — уже близко: вписать целиком.
    static func doubleTapZoom(_ o: Orbit, at point: V3, fitDistance fit: Double, limits: Limits, step: Double = 0.4) -> Orbit? {
        if o.distance < fit * 0.6 { return nil }
        var r = o
        r.target = point
        r.distance = max(limits.minDistance, min(o.distance, length(o.eye - point)) * step)
        return clamped(r, limits)
    }

    // MARK: Инерция и сглаживание

    /// Доля пути к цели за кадр `dt` при постоянной времени `tau` (экспонента: не зависит от частоты кадров).
    static func smoothing(dt: Double, tau: Double) -> Double {
        guard tau > 1e-6 else { return 1 }
        return 1 - exp(-max(dt, 0) / tau)
    }

    /// Скорость после кадра: затухает экспоненциально.
    static func decayed(_ v: Double, dt: Double, tau: Double) -> Double {
        guard tau > 1e-6 else { return 0 }
        return v * exp(-max(dt, 0) / tau)
    }

    /// Сколько ещё проедет по инерции (для проверки и предсказания).
    static func glide(_ v: Double, tau: Double) -> Double { v * tau }

    /// Оценка скорости по последним точкам (за `window` секунд), чтобы дрожь пальца не давала рывков.
    struct VelocityTracker {
        private(set) var samples: [(t: Double, v: [Double])] = []
        var window = 0.09

        mutating func reset() { samples.removeAll() }

        mutating func add(_ value: [Double], at t: Double) {
            samples.append((t, value))
            let cutoff = t - window * 2
            if let keep = samples.firstIndex(where: { $0.t >= cutoff }), keep > 0, samples.count - keep >= 2 { samples.removeFirst(keep) }
            if samples.count > 24 { samples.removeFirst(samples.count - 24) }
        }

        /// Скорость в единицах/с; 0 — если палец остановился до отпускания.
        func velocity(now: Double? = nil) -> [Double] {
            guard let last = samples.last else { return [] }
            let zero = [Double](repeating: 0, count: last.v.count)
            if let now, now - last.t > 0.06 { return zero }
            guard let first = samples.first(where: { last.t - $0.t <= window }), last.t - first.t > 0.008 else { return zero }
            let dt = last.t - first.t
            return zip(last.v, first.v).map { ($0 - $1) / dt }
        }
    }

    // MARK: 2D‑холст плана

    /// Вид холста: масштаб (1 — план вписан) и сдвиг центра в точках.
    struct CanvasView: Equatable {
        var zoom: Double
        var panX: Double
        var panY: Double
    }

    /// Точка «содержимого» (в точках при масштабе 1 от центра свободной области) под экранной точкой.
    static func canvasContent(atX x: Double, y: Double, baseX: Double, baseY: Double, view v: CanvasView) -> (x: Double, y: Double) {
        let z = max(v.zoom, 1e-6)
        return ((x - baseX - v.panX) / z, (y - baseY - v.panY) / z)
    }

    /// Сдвиг, при котором точка содержимого `content` стоит под экранной точкой при масштабе `zoom`.
    static func canvasKeeping(contentX cx: Double, contentY cy: Double, atX x: Double, y: Double, baseX: Double, baseY: Double, zoom: Double) -> CanvasView {
        CanvasView(zoom: zoom, panX: x - baseX - cx * zoom, panY: y - baseY - cy * zoom)
    }

    /// Предел сдвига: от плана на экране остаётся хотя бы `keep` точек.
    static func canvasPanLimit(content: Double, free: Double, zoom: Double, keep: Double) -> Double {
        max(0, content * zoom / 2 + free / 2 - min(keep, content * zoom))
    }

    /// Масштаб и сдвиг с «резинкой» за пределами.
    static func canvasRubbered(_ v: CanvasView, minZoom: Double, maxZoom: Double, limitX: Double, limitY: Double, range: Double) -> CanvasView {
        let lz = rubberBand(log(max(v.zoom, 1e-6)), min: log(minZoom), max: log(maxZoom), range: 0.3)
        return CanvasView(zoom: exp(lz),
                          panX: rubberBand(v.panX, min: -limitX, max: limitX, range: range),
                          panY: rubberBand(v.panY, min: -limitY, max: limitY, range: range))
    }

    /// Двойной тап на плане: вписан — приблизить в 2,5 раза; уже приближен — вписать (nil).
    static func canvasDoubleTapZoom(current: Double, fit: Double = 1, step: Double = 2.5, maxZoom: Double = 8) -> Double? {
        if current > fit * 1.15 { return nil }
        return min(maxZoom, max(fit, current) * step)
    }
}
