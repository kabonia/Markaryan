import SceneKit
import SwiftUI
import UIKit

// MARK: - Управление 3D‑камерой студии
//
// Вместо стандартного allowsCameraControl (дёргается, щипок — к центру экрана, нет упоров):
// • один палец — вращать вокруг модели (наклон с упорами), на выбранном предмете палец двигает предмет;
// • два пальца — сдвиг в плоскости экрана + щипок к точке между пальцами (+ поворот, если ничего не выбрано);
// • двойной тап — к точке, повторный — вся модель; инерция с затуханием, «резиновые» границы;
// • кадры считает рендер SceneKit (updateAtTime), без CADisplayLink; «Уменьшить движение» — без инерции.
// Камеру по-прежнему могут ставить ракурсы студии (SCNTransaction): тогда риг уступает и подхватывает с нового места.

/// Поза камеры для подхвата жеста (читается на главном потоке, вне замка рига).
struct StudioCameraPose {
    var eye: CameraRigMath.V3
    var forward: CameraRigMath.V3
}

/// Состояние камеры, общее для жестов (главный поток) и кадров (поток рендера). Все поля — под замком;
/// SceneKit под замком трогает только поток рендера (иначе возможна взаимная блокировка с замком сцены).
final class StudioCameraRigCore: @unchecked Sendable {
    typealias M = CameraRigMath

    /// Скорости инерции: поворот, наклон (рад/с), цель (м/с), логарифм расстояния (1/с).
    struct Rates: Equatable {
        var yaw = 0.0
        var pitch = 0.0
        var target = M.V3.zero
        var logDistance = 0.0
    }

    private let lock = NSLock()
    private var camera: SCNNode
    private var active = false
    private var touching = false
    private var animating = false
    private var current = M.Orbit(target: .zero, yaw: 0, pitch: 0.6, distance: 6)
    private var goal = M.Orbit(target: .zero, yaw: 0, pitch: 0.6, distance: 6)
    private var rates = Rates()
    private var holdZoom = 0.0
    private var holdYaw = 0.0
    private var limits = M.Limits()
    private var written: (position: SIMD3<Float>, orientation: simd_quatf)?
    private var lastTime: TimeInterval?
    private var reduceMotion = false
    /// Камера встала: цель вращения; nil — риг уступил камеру другому (поток рендера → хозяин сам перейдёт на главный).
    var onSettle: (@Sendable (M.V3?) -> Void)?

    init(camera: SCNNode) { self.camera = camera }

    // Постоянные времени, с: сглаживание пальца, перелёт кнопок, инерция, возврат «резинки».
    private static let followTau = 0.028
    private static let flyTau = 0.11
    private static let orbitGlide = 0.32
    private static let panGlide = 0.28
    private static let zoomGlide = 0.18
    private static let springTau = 0.09

    var isActive: Bool { lock.lock(); defer { lock.unlock() }; return active }
    var goalOrbit: M.Orbit { lock.lock(); defer { lock.unlock() }; return goal }
    var currentLimits: M.Limits { lock.lock(); defer { lock.unlock() }; return limits }

    func setCamera(_ node: SCNNode) {
        lock.lock(); defer { lock.unlock() }
        guard node !== camera else { return }
        camera = node
        active = false
        written = nil
    }

    /// Начать управление: если риг уже ведёт камеру (инерция, перелёт) — «поймать» её на месте;
    /// иначе — подхватить нынешнюю камеру без скачка. Возвращает true, если риг только что включился.
    @discardableResult
    func prepare(pose: StudioCameraPose, hint: M.V3?, limits newLimits: M.Limits, touching isTouching: Bool, reduceMotion rm: Bool) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let wasActive = active
        reduceMotion = rm
        var l = newLimits
        if wasActive {
            // Пойман на лету (инерция, возврат «резинки»): границы те же, сырая цель показывается ровно как сейчас — без скачка.
            l = limits
            goal = M.unrubbered(current, l)
        } else {
            let synced = M.orbit(eye: pose.eye, forward: pose.forward, hint: hint,
                                 fallbackDistance: max(l.minDistance * 3, 3), minDistance: 0.05)
            // Ракурс хозяина за границей (например, «От двери») — границы расширяются, кадр не прыгает.
            l.minPitch = min(l.minPitch, max(synced.pitch, -0.2))
            l.maxPitch = max(l.maxPitch, min(synced.pitch, 89.5 * .pi / 180))
            l.minDistance = min(l.minDistance, synced.distance)
            l.maxDistance = max(l.maxDistance, synced.distance)
            current = synced
            goal = synced
            written = nil
            lastTime = nil
        }
        limits = l
        rates = Rates()
        holdZoom = 0
        holdYaw = 0
        touching = isTouching
        animating = false
        active = true
        return !wasActive
    }

    /// Новая цель жеста (сырая: за границей «резинка» применится при показе).
    func setGoal(_ orbit: M.Orbit) {
        lock.lock(); defer { lock.unlock() }
        guard active else { return }
        goal = orbit
    }

    /// Плавный перелёт (кнопки, двойной тап); без «Уменьшить движение» — мгновенно.
    func fly(to orbit: M.Orbit) {
        lock.lock(); defer { lock.unlock() }
        guard active else { return }
        goal = M.clamped(orbit, limits)
        rates = Rates()
        touching = false
        animating = true
    }

    /// Палец отпущен: инерция со скоростью жеста (при «Уменьшить движение» — без неё).
    func release(_ r: Rates) {
        lock.lock(); defer { lock.unlock() }
        touching = false
        rates = reduceMotion ? Rates() : r
    }

    /// Кнопка зажата: непрерывный масштаб (1/с в логарифме, < 0 — ближе) и поворот (рад/с).
    func hold(zoom: Double, yaw: Double) {
        lock.lock(); defer { lock.unlock() }
        guard active else { return }
        holdZoom = zoom
        holdYaw = yaw
        rates = Rates()
        touching = false
        animating = false
    }

    func stop() {
        lock.lock(); defer { lock.unlock() }
        active = false
        touching = false
        rates = Rates()
        holdZoom = 0
        holdYaw = 0
        written = nil
    }

    // MARK: Кадр (поток рендера)

    func tick(_ time: TimeInterval) {
        lock.lock()
        guard active else { lastTime = nil; lock.unlock(); return }
        // Камеру поставил кто‑то другой (ракурс, перелёт студии) — уступаем.
        if let w = written {
            let p = camera.simdWorldPosition, q = camera.simdWorldOrientation
            if simd_distance(p, w.position) > 1e-4 || abs(simd_dot(q.vector, w.orientation.vector)) < 0.99999 {
                active = false; written = nil; rates = Rates(); holdZoom = 0; holdYaw = 0; animating = false
                let notify = onSettle
                lock.unlock()
                notify?(nil)
                return
            }
        }
        let dt = lastTime.map { min(max(time - $0, 0), 1.0 / 20) } ?? 1.0 / 60
        lastTime = time
        if !touching { integrate(dt) }
        let shown = M.rubbered(goal, limits)
        let tau = animating ? (reduceMotion ? 0 : Self.flyTau) : Self.followTau
        current = current.mixed(toward: shown, M.smoothing(dt: dt, tau: tau))
        let settled = !touching && holdZoom == 0 && holdYaw == 0 && ratesAreIdle
            && current.isClose(to: shown, scale: current.distance * 2) && goal.isClose(to: M.clamped(goal, limits), scale: current.distance * 2)
        if settled { current = shown }
        write(current)
        var finished: M.V3?
        if settled {
            active = false
            written = nil
            animating = false
            finished = current.target
        }
        let notify = onSettle
        lock.unlock()
        if let finished { notify?(finished) }
    }

    private var ratesAreIdle: Bool {
        abs(rates.yaw) < 1e-3 && abs(rates.pitch) < 1e-3 && abs(rates.logDistance) < 1e-3
            && M.length(rates.target) < max(current.distance, 0.1) * 1e-3
    }

    /// Инерция, зажатые кнопки и возврат «резинки» в границы.
    private func integrate(_ dt: Double) {
        if holdZoom != 0 || holdYaw != 0 {
            var o = M.zoomed(goal, factor: exp(holdZoom * dt), anchor: goal.target)
            o.yaw += holdYaw * dt
            goal = M.clamped(o, limits)
            return
        }
        goal.yaw += rates.yaw * dt
        goal.pitch += rates.pitch * dt
        goal.target = goal.target + rates.target * dt
        goal.distance *= exp(rates.logDistance * dt)
        rates.yaw = M.decayed(rates.yaw, dt: dt, tau: Self.orbitGlide)
        rates.pitch = M.decayed(rates.pitch, dt: dt, tau: Self.orbitGlide)
        rates.target = rates.target * exp(-dt / Self.panGlide)
        rates.logDistance = M.decayed(rates.logDistance, dt: dt, tau: Self.zoomGlide)
        let inside = M.clamped(goal, limits)
        if !goal.isClose(to: inside, scale: goal.distance) {
            // За границей инерция гаснет быстро, а вид мягко возвращается (как у прокрутки iOS).
            let brake = exp(-dt / 0.05)
            rates.yaw *= brake; rates.pitch *= brake; rates.target = rates.target * brake; rates.logDistance *= brake
            goal = goal.mixed(toward: inside, reduceMotion ? 1 : M.smoothing(dt: dt, tau: Self.springTau))
        }
    }

    private func write(_ o: M.Orbit) {
        let eye = o.eye, right = o.right, up = o.up, back = o.direction
        let position = SIMD3<Float>(Float(eye.x), Float(eye.y), Float(eye.z))
        let basis = simd_float3x3(columns: (SIMD3<Float>(Float(right.x), Float(right.y), Float(right.z)),
                                            SIMD3<Float>(Float(up.x), Float(up.y), Float(up.z)),
                                            SIMD3<Float>(Float(back.x), Float(back.y), Float(back.z))))
        let orientation = simd_quatf(basis)
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        camera.simdWorldPosition = position
        camera.simdWorldOrientation = orientation
        SCNTransaction.commit()
        written = (camera.simdWorldPosition, camera.simdWorldOrientation)
    }
}

/// Кадры рига от рендера SceneKit; прежний делегат сцены (подписи студии и т. п.) получает всё как раньше.
final class StudioCameraRigClock: NSObject, SCNSceneRendererDelegate {
    let core: StudioCameraRigCore
    weak var forward: SCNSceneRendererDelegate?

    init(core: StudioCameraRigCore) { self.core = core }

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        core.tick(time)
        forward?.renderer?(renderer, updateAtTime: time)
    }
    func renderer(_ renderer: SCNSceneRenderer, didApplyAnimationsAtTime time: TimeInterval) {
        forward?.renderer?(renderer, didApplyAnimationsAtTime: time)
    }
    func renderer(_ renderer: SCNSceneRenderer, didSimulatePhysicsAtTime time: TimeInterval) {
        forward?.renderer?(renderer, didSimulatePhysicsAtTime: time)
    }
    func renderer(_ renderer: SCNSceneRenderer, didApplyConstraintsAtTime time: TimeInterval) {
        forward?.renderer?(renderer, didApplyConstraintsAtTime: time)
    }
    func renderer(_ renderer: SCNSceneRenderer, willRenderScene scene: SCNScene, atTime time: TimeInterval) {
        forward?.renderer?(renderer, willRenderScene: scene, atTime: time)
    }
    func renderer(_ renderer: SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
        forward?.renderer?(renderer, didRenderScene: scene, atTime: time)
    }
}

/// Риг камеры для SCNView: жесты, кнопки, границы. Создаётся заранее (у контроллера), `install` — в makeUIView.
@MainActor
final class StudioCameraRig: NSObject, UIGestureRecognizerDelegate {
    typealias M = CameraRigMath

    /// Действие зажатой кнопки.
    enum Hold { case zoomIn, zoomOut, turnLeft, turnRight }

    // MARK: Настройка хозяином

    /// Нынешняя точка вращения хозяина (studio.pivot): подхват жеста берёт её глубину.
    var pivotHint: (() -> SCNVector3?)?
    /// Камера встала после жеста — новая точка вращения (хозяин хранит её для своих ракурсов).
    var onPivotChange: ((SCNVector3) -> Void)?
    /// Габариты модели (мир): границы расстояния, пол, «не в стенах».
    var modelBox: (() -> M.Box?)?
    /// «Снаружи»: глаз не заходит в стены модели.
    var keepOutside = false
    /// Наклон, градусы (над горизонтом).
    var pitchRange: ClosedRange<Double> = 5...89
    /// Модель чуть выше середины кадра (внизу — панели): доля радиуса.
    var framingLift = 0.12
    /// Поворот двумя пальцами (выключите, когда два пальца крутят выбранный предмет).
    var canTwist: (() -> Bool)?
    /// Двойной тап (выключите в рулетке и кисти).
    var canDoubleTap: (() -> Bool)?
    /// Свои «Вписать» / «Сверху» хозяина (если нет — свои у рига: вся модель с нынешней стороны / вид сверху).
    var fitAction: (() -> Void)?
    var topAction: (() -> Void)?
    /// Пользователь взялся за камеру (например, снять отметку ракурса).
    var onInteract: (() -> Void)?

    var isEnabled = true {
        didSet {
            guard isEnabled != oldValue else { return }
            for recognizer in recognizers { recognizer.isEnabled = isEnabled }
            if !isEnabled { stop() }
        }
    }

    private(set) weak var view: SCNView?
    private var core: StudioCameraRigCore?
    private var clock: StudioCameraRigClock?
    private var recognizers: [UIGestureRecognizer] = []
    private weak var orbitPan: UIPanGestureRecognizer?
    private weak var twoPan: UIPanGestureRecognizer?
    private weak var pinch: UIPinchGestureRecognizer?
    private weak var twist: UIRotationGestureRecognizer?
    private weak var doubleTap: UITapGestureRecognizer?
    private var forcedFrames = false
    private weak var fallbackCamera: SCNNode?
    /// Где риг оставил камеру и вокруг чего она вращалась: пока камеру не трогали другие, следующий жест вращает вокруг того же.
    private var lastPivot: (pivot: M.V3, eye: SIMD3<Float>, orientation: simd_quatf)?

    // Жест одним пальцем.
    private var orbitStart: M.Orbit?
    private var tracker = M.VelocityTracker()

    // Жест двумя пальцами: всё считается от «якоря» — точки сцены под пальцами в начале.
    private struct TwoFinger {
        var start: M.Orbit
        var anchor: M.V3
        var centroid: CGPoint
        var scale: CGFloat
        var rotation: CGFloat
        var touches: Int
    }
    private var two: TwoFinger?
    private var twoActive: Set<ObjectIdentifier> = []
    private var twoNeedsAnchor = false

    // MARK: Установка

    /// Поставить риг на вид. `objectGestures` — жесты хозяина одним пальцем (двигать предмет, удержание):
    /// вращение ждёт, пока они откажутся, поэтому палец на выбранном предмете двигает предмет.
    func install(on view: SCNView, camera: SCNNode, yieldTo objectGestures: [UIGestureRecognizer] = []) {
        uninstall()
        self.view = view
        view.allowsCameraControl = false
        view.isMultipleTouchEnabled = true
        fallbackCamera = camera
        let core = StudioCameraRigCore(camera: view.pointOfView ?? camera)
        core.onSettle = { [weak self] target in
            Task { @MainActor [weak self] in self?.settled(target) }
        }
        let clock = StudioCameraRigClock(core: core)
        if !(view.delegate is StudioCameraRigClock) { clock.forward = view.delegate }
        view.delegate = clock
        self.core = core
        self.clock = clock

        let orbit = UIPanGestureRecognizer(target: self, action: #selector(handleOrbit(_:)))
        orbit.maximumNumberOfTouches = 1
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleTwo(_:)))
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handleTwo(_:)))
        let twist = UIRotationGestureRecognizer(target: self, action: #selector(handleTwo(_:)))
        let tap2 = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        tap2.numberOfTapsRequired = 2
        for recognizer in [orbit, pan, pinch, twist, tap2] as [UIGestureRecognizer] {
            recognizer.delegate = self
            recognizer.isEnabled = isEnabled
            view.addGestureRecognizer(recognizer)
        }
        // Палец на выбранном предмете двигает его, удержание на предмете — берёт его: вращение ждёт их отказа.
        for other in objectGestures { orbit.require(toFail: other) }
        orbitPan = orbit; twoPan = pan; self.pinch = pinch; self.twist = twist; doubleTap = tap2
        recognizers = [orbit, pan, pinch, twist, tap2]
    }

    func uninstall() {
        stop()
        for recognizer in recognizers { recognizer.view?.removeGestureRecognizer(recognizer) }
        recognizers = []
        if let view, let clock, view.delegate === clock { view.delegate = clock.forward }
        core = nil
        clock = nil
        view = nil
    }

    // MARK: Кнопки

    /// Шаг масштаба к центру кадра.
    func zoom(in closer: Bool) {
        guard let goal = begin(touching: false) else { return }
        let limits = core?.currentLimits ?? M.Limits()
        let o = M.zoomed(goal, factor: closer ? 1 / 1.6 : 1.6, anchor: goal.target)
        core?.fly(to: M.clamped(o, limits))
    }

    /// Шаг поворота вокруг модели (рад): > 0 — модель поворачивается по часовой.
    func turn(by angle: Double) {
        guard var goal = begin(touching: false) else { return }
        goal.yaw += angle
        core?.fly(to: goal)
    }

    func beginHold(_ hold: Hold) {
        guard begin(touching: false) != nil else { return }
        switch hold {
        case .zoomIn: core?.hold(zoom: -0.95, yaw: 0)
        case .zoomOut: core?.hold(zoom: 0.95, yaw: 0)
        case .turnLeft: core?.hold(zoom: 0, yaw: -1.1)
        case .turnRight: core?.hold(zoom: 0, yaw: 1.1)
        }
    }

    func endHold() { core?.hold(zoom: 0, yaw: 0) }

    /// «Вписать»: вся модель в кадре с нынешней стороны (или кадр хозяина).
    func fit() {
        if let fitAction { stop(); fitAction(); return }
        guard let goal = begin(touching: false), let framed = framed(yaw: goal.yaw, pitch: goal.pitch) else { return }
        core?.fly(to: framed)
    }

    /// «Сверху»: план сверху на всю модель (или ракурс хозяина).
    func topView() {
        if let topAction { stop(); topAction(); return }
        guard let goal = begin(touching: false), let framed = framed(yaw: goal.yaw, pitch: pitchRange.upperBound * .pi / 180) else { return }
        core?.fly(to: framed)
    }

    /// Остановить инерцию и перелёт (камера остаётся где есть).
    func stop() {
        core?.stop()
        restoreFrames()
    }

    // MARK: Общее

    /// Подхватить камеру (или поймать летящую). nil — вида нет.
    private func begin(touching: Bool) -> M.Orbit? {
        guard let view, let core else { return nil }
        guard let camera = view.pointOfView ?? fallbackCamera else { return nil }
        core.setCamera(camera)
        let pose = Self.takePose(camera, owned: core.isActive)
        var hint = pivotHint?().map { M.V3(Double($0.x), Double($0.y), Double($0.z)) }
        if let last = lastPivot, simd_distance(last.eye, camera.simdWorldPosition) < 1e-4,
           abs(simd_dot(last.orientation.vector, camera.simdWorldOrientation.vector)) > 0.99999 {
            hint = last.pivot
        }
        let started = core.prepare(pose: pose, hint: hint, limits: limits(view, camera: camera), touching: touching,
                                   reduceMotion: UIAccessibility.isReduceMotionEnabled)
        if started, !view.rendersContinuously {
            view.rendersContinuously = true
            forcedFrames = true
        }
        onInteract?()
        return core.goalOrbit
    }

    /// Поза камеры; летящую анимацию хозяина останавливаем там, где её видно (без скачка).
    private static func takePose(_ camera: SCNNode, owned: Bool) -> StudioCameraPose {
        let shown = camera.presentation
        if !owned, simd_distance(shown.simdWorldPosition, camera.simdWorldPosition) > 1e-4
            || abs(simd_dot(shown.simdWorldOrientation.vector, camera.simdWorldOrientation.vector)) < 0.99999 {
            let position = shown.simdWorldPosition, orientation = shown.simdWorldOrientation
            camera.removeAllAnimations()
            SCNTransaction.begin()
            SCNTransaction.disableActions = true
            camera.simdWorldPosition = position
            camera.simdWorldOrientation = orientation
            SCNTransaction.commit()
        }
        let eye = camera.simdWorldPosition, front = camera.simdWorldFront
        return StudioCameraPose(eye: M.V3(Double(eye.x), Double(eye.y), Double(eye.z)),
                                forward: M.V3(Double(front.x), Double(front.y), Double(front.z)))
    }

    private func fovY(_ camera: SCNNode, aspect: Double) -> Double {
        let fov = Double(camera.camera?.fieldOfView ?? 38) * .pi / 180
        guard camera.camera?.projectionDirection == .horizontal else { return fov }
        return 2 * atan(tan(fov / 2) / max(aspect, 0.05))
    }

    private func aspect(_ view: SCNView) -> Double {
        let size = view.bounds.size
        return size.height > 1 ? Double(size.width / size.height) : 0.5
    }

    private func limits(_ view: SCNView, camera: SCNNode) -> M.Limits {
        var l: M.Limits
        if let box = modelBox?() {
            l = M.Limits.around(box, fovY: fovY(camera, aspect: aspect(view)), aspect: aspect(view), keepOutside: keepOutside)
        } else {
            l = M.Limits()
            l.minDistance = 0.3
            l.maxDistance = 400
        }
        l.minPitch = pitchRange.lowerBound * .pi / 180
        l.maxPitch = pitchRange.upperBound * .pi / 180
        return l
    }

    /// Вся модель в кадре с заданной стороны, чуть выше середины.
    private func framed(yaw: Double, pitch: Double) -> M.Orbit? {
        guard let view, let camera = view.pointOfView, let box = modelBox?() else { return nil }
        let a = aspect(view)
        let limits = core?.currentLimits ?? M.Limits()
        var o = M.fit(box, yaw: yaw, pitch: pitch, fovY: fovY(camera, aspect: a), aspect: a, limits: limits)
        o.target = o.target - o.up * (box.radius * framingLift)
        o.distance = min(max(o.distance, limits.minDistance), limits.maxDistance)
        return o
    }

    /// Точка сцены под пальцем: модель, иначе пол на высоте цели, иначе глубина цели.
    private func scenePoint(at point: CGPoint, orbit o: M.Orbit) -> M.V3 {
        if let view {
            let hits = view.hitTest(point, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue, .ignoreHiddenNodes: true])
            if let hit = hits.first {
                let w = hit.worldCoordinates
                let p = M.V3(Double(w.x), Double(w.y), Double(w.z))
                let depth = M.dot(p - o.eye, o.forward)
                if depth > 0.02, depth < o.distance * 6 { return p }
            }
        }
        guard let view, let camera = view.pointOfView else { return o.target }
        let size = view.bounds.size
        let ray = M.ray(o, x: Double(point.x), y: Double(point.y), width: Double(size.width), height: Double(size.height),
                        fovY: fovY(camera, aspect: aspect(view)))
        if let floor = M.hitPlane(origin: ray.origin, direction: ray.direction, y: o.target.y),
           M.length(floor - o.eye) < o.distance * 4 { return floor }
        return ray.origin + ray.direction * o.distance
    }

    private func settled(_ target: M.V3?) {
        if core?.isActive == true { return }
        restoreFrames()
        guard let target else { lastPivot = nil; return }
        if let camera = view?.pointOfView ?? fallbackCamera {
            lastPivot = (target, camera.simdWorldPosition, camera.simdWorldOrientation)
        }
        onPivotChange?(SCNVector3(Float(target.x), Float(target.y), Float(target.z)))
    }

    private func restoreFrames() {
        guard forcedFrames, core?.isActive != true else { return }
        forcedFrames = false
        view?.rendersContinuously = false
    }

    // MARK: Жесты

    @objc private func handleOrbit(_ g: UIPanGestureRecognizer) {
        guard let view else { return }
        let now = CACurrentMediaTime()
        switch g.state {
        case .began:
            guard two == nil, let goal = begin(touching: true) else { return }
            orbitStart = goal
            tracker.reset()
            // Как у прокрутки iOS: порог распознавания не превращается в рывок — вращение идёт от этого места.
            g.setTranslation(.zero, in: view)
            fallthrough
        case .changed:
            guard let start = orbitStart, two == nil else { return }
            let t = g.translation(in: view)
            let o = M.orbited(start, dx: Double(t.x), dy: Double(t.y), radiansPerPoint: M.orbitRadiansPerPoint(viewWidth: Double(view.bounds.width)))
            core?.setGoal(o)
            tracker.add([o.yaw, o.pitch], at: now)
        case .ended:
            guard orbitStart != nil else { return }
            orbitStart = nil
            let v = tracker.velocity(now: now)
            var rates = StudioCameraRigCore.Rates()
            if v.count == 2 {
                rates.yaw = M.clamp(v[0], -8, 8)
                rates.pitch = M.clamp(v[1], -4, 4)
            }
            core?.release(rates)
        default:
            guard orbitStart != nil else { return }
            orbitStart = nil
            core?.release(.init())
        }
    }

    @objc private func handleTwo(_ g: UIGestureRecognizer) {
        let id = ObjectIdentifier(g)
        let now = CACurrentMediaTime()
        switch g.state {
        case .began:
            twoActive.insert(id)
            if two == nil {
                // Второй палец во время вращения: вращение уступает, жест продолжается двумя пальцами.
                if orbitStart != nil, let orbit = orbitPan { orbitStart = nil; orbit.isEnabled = false; orbit.isEnabled = isEnabled }
                guard begin(touching: true) != nil else { return }
                tracker.reset()
            }
            anchorTwo(g)
        case .changed:
            guard two != nil, twoActive.contains(id) else { return }
            if twoNeedsAnchor || g.numberOfTouches != two?.touches { anchorTwo(g); return }
            applyTwo(g, now: now)
        default:
            guard twoActive.remove(id) != nil else { return }
            if twoActive.isEmpty {
                finishTwo(now: now, cancelled: g.state != .ended)
            } else {
                twoNeedsAnchor = true
            }
        }
    }

    private var pinchScale: CGFloat {
        guard let pinch, twoActive.contains(ObjectIdentifier(pinch)) else { return 1 }
        return pinch.scale
    }

    private var twistAngle: CGFloat {
        guard let twist, twoActive.contains(ObjectIdentifier(twist)) else { return 0 }
        return twist.rotation
    }

    /// Новый якорь: при начале, смене числа пальцев и подключении щипка/поворота — без скачков.
    private func anchorTwo(_ g: UIGestureRecognizer) {
        guard let view, let goal = core?.goalOrbit else { return }
        let centroid = g.location(in: view)
        two = TwoFinger(start: goal, anchor: scenePoint(at: centroid, orbit: goal), centroid: centroid,
                        scale: max(pinchScale, 0.01), rotation: twistAngle, touches: g.numberOfTouches)
        twoNeedsAnchor = false
    }

    private func applyTwo(_ g: UIGestureRecognizer, now: CFTimeInterval) {
        guard let view, let s = two, let camera = view.pointOfView else { return }
        let centroid = g.location(in: view)
        // Пальцы врозь — ближе: всё «растягивается» от точки под пальцами.
        var o = M.zoomed(s.start, factor: Double(s.scale / max(pinchScale, 0.01)), anchor: s.anchor)
        let angle = Double(twistAngle - s.rotation)
        if angle != 0 { o = M.twisted(o, by: angle, around: s.anchor) }
        let depth = max(M.dot(s.anchor - o.eye, o.forward), 0.05)
        let w = M.worldPerPoint(depth: depth, fovY: fovY(camera, aspect: aspect(view)), viewHeight: Double(view.bounds.height))
        o = M.panned(o, dx: Double(centroid.x - s.centroid.x), dy: Double(centroid.y - s.centroid.y), worldPerPoint: w)
        core?.setGoal(o)
        tracker.add([o.target.x, o.target.y, o.target.z, log(max(o.distance, 1e-6)), o.yaw], at: now)
    }

    private func finishTwo(now: CFTimeInterval, cancelled: Bool) {
        let distance = two?.start.distance ?? 5
        two = nil
        twoNeedsAnchor = false
        var rates = StudioCameraRigCore.Rates()
        let v = tracker.velocity(now: now)
        if !cancelled, v.count == 5 {
            var target = M.V3(v[0], v[1], v[2])
            let speed = M.length(target), cap = distance * 4
            if speed > cap { target = target * (cap / speed) }
            rates.target = target
            rates.logDistance = M.clamp(v[3], -4, 4)
            rates.yaw = M.clamp(v[4], -6, 6)
        }
        core?.release(rates)
    }

    @objc private func handleDoubleTap(_ g: UITapGestureRecognizer) {
        guard g.state == .ended, let view, let camera = view.pointOfView, let goal = begin(touching: false) else { return }
        let point = scenePoint(at: g.location(in: view), orbit: goal)
        let limits = core?.currentLimits ?? M.Limits()
        let a = aspect(view)
        let fitDistance = modelBox?().map { M.fitDistance(radius: $0.radius, fovY: fovY(camera, aspect: a), aspect: a) } ?? goal.distance * 2
        Haptics.selection()
        if let closer = M.doubleTapZoom(goal, at: point, fitDistance: fitDistance, limits: limits) {
            core?.fly(to: closer)
        } else {
            fit()
        }
    }

    // MARK: UIGestureRecognizerDelegate

    nonisolated func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        MainActor.assumeIsolated { () -> Bool in
            if g === twist { return canTwist?() ?? true }
            if g === doubleTap { return canDoubleTap?() ?? true }
            if g === orbitPan { return two == nil }
            return true
        }
    }

    nonisolated func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        MainActor.assumeIsolated { () -> Bool in
            let mine: [UIGestureRecognizer?] = [orbitPan, twoPan, pinch, twist]
            let isMine = mine.contains { $0 === g }, otherMine = mine.contains { $0 === other }
            if isMine && otherMine { return true }
            // Двойной тап не мешает обычному касанию (выбор срабатывает сразу, без задержки).
            if g === doubleTap, other is UITapGestureRecognizer { return true }
            return false
        }
    }
}

// MARK: - Кнопки навигации поверх 3D

/// Компактная стеклянная панель: ближе / дальше, повернуть, «Вписать», «Сверху»; зажатие — непрерывно.
/// Первый раз — подсказка про жесты.
struct StudioNavControls: View {
    let rig: StudioCameraRig
    var showsTop = true
    var axis: Axis = .horizontal

    @AppStorage("studioNavHintShown") private var hintShown = false
    @State private var hintVisible = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let layout = axis == .horizontal ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 8)) : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
        layout {
            if hintVisible {
                StudioNavHint { dismissHint() }
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: axis == .horizontal ? .bottomTrailing : .trailing)))
            }
            bar
        }
        .onAppear(perform: showHintOnce)
        .onDisappear { rig.endHold() }
    }

    private var bar: some View {
        let stack = axis == .horizontal ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        return stack {
            StudioNavButton(symbol: "plus", label: "Приблизить", rig: rig, hold: .zoomIn) { rig.zoom(in: true) }
            divider
            StudioNavButton(symbol: "minus", label: "Отдалить", rig: rig, hold: .zoomOut) { rig.zoom(in: false) }
            divider
            StudioNavButton(symbol: "rotate.left", label: "Повернуть влево", rig: rig, hold: .turnLeft) { rig.turn(by: -.pi / 4) }
            divider
            StudioNavButton(symbol: "rotate.right", label: "Повернуть вправо", rig: rig, hold: .turnRight) { rig.turn(by: .pi / 4) }
            divider
            StudioNavButton(symbol: "scope", label: "Вписать", rig: rig, hold: nil) { rig.fit() }
            if showsTop {
                divider
                StudioNavButton(symbol: "square.dashed", label: "Сверху", rig: rig, hold: nil) { rig.topView() }
            }
        }
        .padding(axis == .horizontal ? Edge.Set.horizontal : Edge.Set.vertical, 3)
        .glassSurface(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var divider: some View {
        Rectangle().fill(Theme.stroke)
            .frame(width: axis == .horizontal ? 1 : 22, height: axis == .horizontal ? 22 : 1)
    }

    private func showHintOnce() {
        guard !hintShown else { return }
        hintShown = true
        withAnimation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.86).delay(0.6)) { hintVisible = true }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            dismissHint()
        }
    }

    private func dismissHint() {
        guard hintVisible else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { hintVisible = false }
    }
}

/// Подсказка о жестах (касание — закрыть).
private struct StudioNavHint: View {
    let close: () -> Void

    var body: some View {
        Button(action: close) {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: "hand.draw.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 30, height: 30)
                    .background(Theme.accentTint, in: Circle())
                Text("Одним пальцем — вращать, двумя — двигать, щипок — масштаб, двойной тап — приблизить".tr)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.muted)
                    .padding(.top, 2)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: 290, alignment: .leading)
            .glassCard(radius: 16)
        }
        .buttonStyle(.pressScale)
        .accessibilityHint(Text("Закрыть"))
    }
}

/// Кнопка панели: касание — шаг, удержание (0,3 с) — непрерывно, пока палец на кнопке.
private struct StudioNavButton: View {
    let symbol: String
    let label: String
    let rig: StudioCameraRig
    let hold: StudioCameraRig.Hold?
    let action: () -> Void

    @State private var pressed = false
    @State private var holding = false
    @State private var pending: Task<Void, Never>?

    private static let size = CGSize(width: 42, height: 40)

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(Theme.ink)
            .frame(width: Self.size.width, height: Self.size.height)
            .contentShape(Rectangle())
            .scaleEffect(pressed ? 0.86 : 1)
            .opacity(pressed ? 0.55 : 1)
            .animation(.easeOut(duration: 0.12), value: pressed)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in if !pressed { press() } }
                    .onEnded { value in release(inside: CGRect(origin: .zero, size: Self.size).insetBy(dx: -14, dy: -14).contains(value.location)) }
            )
            .onDisappear { if holding { rig.endHold() }; pending?.cancel() }
            .accessibilityElement()
            .accessibilityLabel(Text(label.tr))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }

    private func press() {
        pressed = true
        guard let hold else { return }
        pending = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled, pressed else { return }
            holding = true
            Haptics.selection()
            rig.beginHold(hold)
        }
    }

    private func release(inside: Bool) {
        pending?.cancel()
        pending = nil
        if holding {
            rig.endHold()
        } else if inside {
            Haptics.tap()
            action()
        }
        holding = false
        pressed = false
    }
}

// MARK: - Студия: габариты для камеры

extension ProStudioController {
    /// Габариты для рига: «Весь дом» — весь дом; иначе квартира (стены до 2,8 м).
    func cameraBox() -> CameraRigMath.Box? {
        if wholeHouse, let box = StudioCameraRig.worldBox(of: houseStage.root) { return box }
        guard !rooms.isEmpty else { return nil }
        let b = bounds
        return CameraRigMath.Box(min: CameraRigMath.V3(b.minX, 0, b.minY), max: CameraRigMath.V3(b.maxX, 2.8, b.maxY))
    }
}

extension StudioCameraRig {
    /// Рамка узла с детьми в координатах мира (nil — пустой).
    nonisolated static func worldBox(of node: SCNNode) -> CameraRigMath.Box? {
        let (lo, hi) = node.boundingBox
        guard lo.x <= hi.x, lo.y <= hi.y, lo.z <= hi.z, (hi.x - lo.x) + (hi.y - lo.y) + (hi.z - lo.z) > 1e-4 else { return nil }
        let m = node.simdWorldTransform
        var minV = SIMD3<Double>(repeating: .greatestFiniteMagnitude), maxV = SIMD3<Double>(repeating: -.greatestFiniteMagnitude)
        for i in 0..<8 {
            let corner = SIMD4<Float>(i & 1 == 0 ? lo.x : hi.x, i & 2 == 0 ? lo.y : hi.y, i & 4 == 0 ? lo.z : hi.z, 1)
            let w = m * corner
            let p = SIMD3<Double>(Double(w.x), Double(w.y), Double(w.z))
            minV = SIMD3(Swift.min(minV.x, p.x), Swift.min(minV.y, p.y), Swift.min(minV.z, p.z))
            maxV = SIMD3(Swift.max(maxV.x, p.x), Swift.max(maxV.y, p.y), Swift.max(maxV.z, p.z))
        }
        return CameraRigMath.Box(min: minV, max: maxV)
    }
}
