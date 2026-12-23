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
// • щипок (пальцы врозь) плавно опускает камеру к глазам (~1,6 м) с выравниванием наклона, пальцы вместе — обратно
//   к виду сверху; на уровне глаз один палец — осмотреться на месте, щипок — шаг к точке. Ползунок высоты — то же.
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
    /// Инерция «осмотреться»: глаз стоит, вращается взгляд.
    private var aroundEye = false
    /// Инерция щипка с опусканием к глазам: дальше по той же кривой (параметр — логарифм масштаба щипка).
    private var curve: (@Sendable (Double) -> M.Orbit)?
    private var curveValue = 0.0
    private var curveRate = 0.0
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
        aroundEye = false
        curve = nil
        curveRate = 0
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
        aroundEye = false
        curve = nil
        touching = false
        animating = true
    }

    /// Сразу в позу, без перелёта (в границах).
    func jump(to orbit: M.Orbit) {
        lock.lock(); defer { lock.unlock() }
        guard active else { return }
        goal = M.clamped(orbit, limits)
        current = goal
        rates = Rates()
        aroundEye = false
        curve = nil
        touching = false
        animating = false
    }

    /// Палец отпущен: инерция со скоростью жеста (при «Уменьшить движение» — без неё).
    /// `aroundEye` — «осмотреться»: глаз стоит, вращается взгляд.
    func release(_ r: Rates, aroundEye eye: Bool = false) {
        lock.lock(); defer { lock.unlock() }
        touching = false
        rates = reduceMotion ? Rates() : r
        aroundEye = eye
        curve = nil
    }

    /// Щипок с опусканием к глазам отпущен: инерция идёт по той же кривой, что и пальцы (`value` — где отпустили).
    func release(along path: @escaping @Sendable (Double) -> M.Orbit, at value: Double, rate: Double) {
        lock.lock(); defer { lock.unlock() }
        touching = false
        rates = Rates()
        aroundEye = false
        guard !reduceMotion, value.isFinite, rate.isFinite, abs(rate) > 1e-3 else { curve = nil; curveRate = 0; return }
        curve = path
        curveValue = value
        curveRate = rate
    }

    /// Нижний упор наклона ниже обычного (на уровне глаз можно посмотреть прямо и чуть вверх).
    func lowerPitchLimit(to value: Double) {
        lock.lock(); defer { lock.unlock() }
        limits.minPitch = min(limits.minPitch, value)
    }

    /// Кнопка зажата: непрерывный масштаб (1/с в логарифме, < 0 — ближе) и поворот (рад/с).
    func hold(zoom: Double, yaw: Double) {
        lock.lock(); defer { lock.unlock() }
        guard active else { return }
        holdZoom = zoom
        holdYaw = yaw
        rates = Rates()
        aroundEye = false
        curve = nil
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
        aroundEye = false
        curve = nil
        curveRate = 0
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
        curve == nil && abs(rates.yaw) < 1e-3 && abs(rates.pitch) < 1e-3 && abs(rates.logDistance) < 1e-3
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
        if let path = curve {
            // Щипок с опусканием: камера доезжает по той же кривой; у границы кривая кончается — дальше «резинка».
            curveValue += curveRate * dt
            curveRate = M.decayed(curveRate, dt: dt, tau: Self.zoomGlide)
            goal = path(curveValue)
            if abs(curveRate) < 1e-3 || !goal.isClose(to: M.clamped(goal, limits), scale: goal.distance) {
                curve = nil
                curveRate = 0
            }
            return
        }
        if aroundEye {
            // «Осмотреться»: глаз на месте, цель вращается вокруг него.
            let eye = goal.eye
            goal.yaw += rates.yaw * dt
            goal.pitch = M.clamp(goal.pitch + rates.pitch * dt, limits.minPitch, limits.maxPitch)
            goal.target = eye - goal.direction * goal.distance
        } else {
            goal.yaw += rates.yaw * dt
            goal.pitch += rates.pitch * dt
        }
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
    /// Где камера (мир): для высоты «Камера 1,6 м» и ползунка — не чаще 12 раз в секунду и только когда сдвинулась.
    var onPose: (@Sendable (SIMD3<Float>) -> Void)?
    private var lastPose: (time: TimeInterval, position: SIMD3<Float>)?

    init(core: StudioCameraRigCore) { self.core = core }

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        core.tick(time)
        samplePose(renderer, time: time)
        forward?.renderer?(renderer, updateAtTime: time)
    }

    /// Поза камеры, как её видно (и во время перелёта ракурса).
    private func samplePose(_ renderer: SCNSceneRenderer, time: TimeInterval) {
        guard let onPose, let node = renderer.pointOfView else { return }
        if let last = lastPose, time >= last.time, time - last.time < 1.0 / 12 { return }
        let position = node.presentation.simdWorldPosition
        if let last = lastPose, simd_distance(last.position, position) < 0.003 {
            lastPose = (time, last.position)
            return
        }
        lastPose = (time, position)
        onPose(position)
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
/// Высота камеры (`heightFraction`, `eyeHeightMeters`) публикуется для ползунка и подписи — SwiftUI следит за ригом.
@MainActor
final class StudioCameraRig: NSObject, UIGestureRecognizerDelegate, ObservableObject {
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
    /// Щипок опускает камеру к глазам, а на уровне глаз палец — осмотреться на месте. nil — всюду, кроме «Снаружи».
    var canEyeLevel: (() -> Bool)?
    /// Высота глаз над полом, м.
    var eyeLevelHeight = 1.6
    /// Пол (мир), от которого считается высота камеры: у студии активный этаж всегда на нуле.
    var floorHeight = 0.0

    // MARK: Высота камеры (для SwiftUI)

    /// 0 — камера на уровне глаз (~1,6 м), 1 — вид сверху на всю модель (по логарифму высоты). ~12 раз в секунду.
    @Published private(set) var heightFraction: Double = 1
    /// Высота камеры над полом, м («Камера 1,6 м»).
    @Published private(set) var eyeHeightMeters: Double = 0
    /// Камеру уже видно (до первого кадра высоты нет).
    @Published private(set) var hasPose = false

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

    // Жест одним пальцем. `lookEye` — «осмотреться» на уровне глаз: глаз стоит на месте.
    private var orbitStart: M.Orbit?
    private var lookEye: M.V3?
    private var tracker = M.VelocityTracker()
    /// «Осмотреться»: можно посмотреть чуть вверх; скорость — доля скорости вращения.
    private static let lookMinPitch = -20.0 * .pi / 180
    private static let lookSpeed = 0.42

    // Жест двумя пальцами: всё считается от «якоря» — точки сцены под пальцами в начале.
    private struct TwoFinger {
        var start: M.Orbit
        var anchor: M.V3
        var centroid: CGPoint
        var scale: CGFloat
        var rotation: CGFloat
        var touches: Int
        /// Опускание к глазам (nil — обычный щипок).
        var pinch: StudioEyeLevel.Pinch?
        /// Масштаб щипка до этого якоря (логарифм): скорость щипка не прыгает при смене якоря.
        var lnBase: Double
        // Последние значения жеста — для инерции по кривой.
        var lastQ: Double = 1
        var lastAngle: Double = 0
        var lastDX: Double = 0
        var lastDY: Double = 0
    }
    private var two: TwoFinger?
    private var twoActive: Set<ObjectIdentifier> = []
    private var twoNeedsAnchor = false

    // Ползунок высоты: одна опора на всё движение пальца (иначе камера «уплывает»).
    private struct HeightSlide {
        var start: M.Orbit
        var look: M.V3
        var top: M.Orbit?
        var time: CFTimeInterval
    }
    private var slide: HeightSlide?
    /// Габариты модели: заново при каждом жесте, между ними — не чаще раза в 1,5 с (высота камеры считается часто).
    private var boxCache: (box: M.Box?, time: CFTimeInterval)?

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
        clock.onPose = { [weak self] position in
            Task { @MainActor [weak self] in self?.poseSampled(position) }
        }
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
        slide = nil
        guard let goal = begin(touching: false) else { return }
        let limits = core?.currentLimits ?? M.Limits()
        let o = M.zoomed(goal, factor: closer ? 1 / 1.6 : 1.6, anchor: goal.target)
        core?.fly(to: M.clamped(o, limits))
    }

    /// Шаг поворота вокруг модели (рад): > 0 — модель поворачивается по часовой.
    func turn(by angle: Double) {
        slide = nil
        guard var goal = begin(touching: false) else { return }
        goal.yaw += angle
        core?.fly(to: goal)
    }

    func beginHold(_ hold: Hold) {
        slide = nil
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
        slide = nil
        if let fitAction { stop(); fitAction(); return }
        guard let goal = begin(touching: false) else { return }
        // С уровня глаз — обзор сверху‑сбоку, а не вдоль пола.
        let atEye = eyeFrame().map { StudioEyeLevel.isEyeLevel(goal, frame: $0) } ?? false
        guard let framed = framed(yaw: goal.yaw, pitch: atEye ? max(goal.pitch, 0.95) : goal.pitch) else { return }
        core?.fly(to: framed)
    }

    /// «Сверху»: план сверху на всю модель (или ракурс хозяина).
    func topView() {
        slide = nil
        if let topAction { stop(); topAction(); return }
        guard let goal = begin(touching: false), let framed = framed(yaw: goal.yaw, pitch: pitchRange.upperBound * .pi / 180) else { return }
        core?.fly(to: framed)
    }

    /// Остановить инерцию и перелёт (камера остаётся где есть).
    func stop() {
        slide = nil
        core?.stop()
        restoreFrames()
    }

    // MARK: Высота камеры

    /// Высота камеры: 0 — уровень глаз (~1,6 м), 1 — вид сверху. Наклон выравнивается плавно; ползунок зовёт часто —
    /// всё движение пальца считается от одной позы (до `finishHeightChange` или 1,2 с тишины).
    func setHeightFraction(_ value: Double, animated: Bool) {
        guard value.isFinite, let frame = eyeFrame() else { return }
        let now = CACurrentMediaTime()
        if let s = slide, now - s.time > 1.2 { slide = nil }
        guard let goal = begin(touching: false) else { return }
        if slide == nil {
            // Куда смотрим: точка пола в центре кадра (далеко или мимо пола — точка вращения).
            var look = goal.target
            if let floor = M.hitPlane(origin: goal.eye, direction: goal.forward, y: frame.floorY),
               M.length(floor - goal.eye) < max(goal.distance, 1) * 3 {
                look = floor
            }
            slide = HeightSlide(start: goal, look: look, top: framed(yaw: goal.yaw, pitch: frame.topPitch), time: now)
        }
        slide?.time = now
        guard let s = slide else { return }
        let limits = core?.currentLimits ?? M.Limits()
        let o = StudioEyeLevel.slid(s.start, to: value, look: s.look, top: s.top, frame: frame, limits: limits)
        if animated { core?.fly(to: o) } else { core?.jump(to: o) }
    }

    /// Палец отпустил ползунок высоты: следующее движение — от новой позы.
    func finishHeightChange() { slide = nil }

    /// Включено ли опускание к глазам.
    private var eyeLevelOn: Bool { canEyeLevel?() ?? !keepOutside }

    /// Габариты модели; `maxAge` 0 — заново.
    private func cachedBox(maxAge: CFTimeInterval = 1.5) -> M.Box? {
        let now = CACurrentMediaTime()
        if let cache = boxCache, now - cache.time < maxAge { return cache.box }
        let box = modelBox?()
        boxCache = (box, now)
        return box
    }

    /// Опорные высоты и наклоны для опускания к глазам (nil — выключено, нет вида или модели).
    private func eyeFrame() -> StudioEyeLevel.Frame? {
        guard eyeLevelOn, let view, let camera = view.pointOfView ?? fallbackCamera, let box = cachedBox() else { return nil }
        let a = aspect(view)
        let fit = M.fitDistance(radius: box.radius, fovY: fovY(camera, aspect: a), aspect: a)
        let topPitch = pitchRange.upperBound * .pi / 180
        let eyePitch = max(pitchRange.lowerBound, 6) * .pi / 180
        let minDistance = max(0.35, min(box.radius * 0.12, 2.5))
        let top = max(eyeLevelHeight * 3, box.center.y - floorHeight + fit * sin(topPitch))
        return StudioEyeLevel.Frame(floorY: floorHeight, eyeHeight: eyeLevelHeight, topHeight: top,
                                    eyePitch: eyePitch, topPitch: topPitch, eyeDistance: max(1.2, minDistance * 1.4), box: box)
    }

    /// Кадр от рендера: высота камеры для ползунка и подписи (публикуется, только если заметно сдвинулась).
    private func poseSampled(_ position: SIMD3<Float>) {
        let height = Double(position.y) - floorHeight
        guard height.isFinite else { return }
        let fraction = eyeFrame().map { StudioEyeLevel.fraction(height: height, frame: $0) } ?? 1
        if !hasPose { hasPose = true }
        if abs(eyeHeightMeters - height) > 0.005 { eyeHeightMeters = height }
        if abs(heightFraction - fraction) > 0.002 || (fraction <= 0 && heightFraction > 0) || (fraction >= 1 && heightFraction < 1) {
            heightFraction = fraction
        }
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
        if let box = cachedBox(maxAge: 0) {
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
        guard let view, let camera = view.pointOfView, let box = cachedBox() else { return nil }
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
            slide = nil
            orbitStart = goal
            lookEye = nil
            // На уровне глаз палец не носит камеру по кругу, а поворачивает взгляд: «осмотреться» без прогулки.
            if let frame = eyeFrame(), StudioEyeLevel.isEyeLevel(goal, frame: frame) {
                lookEye = goal.eye
                core?.lowerPitchLimit(to: Self.lookMinPitch)
            }
            tracker.reset()
            // Как у прокрутки iOS: порог распознавания не превращается в рывок — вращение идёт от этого места.
            g.setTranslation(.zero, in: view)
            fallthrough
        case .changed:
            guard let start = orbitStart, two == nil else { return }
            let t = g.translation(in: view)
            let k = M.orbitRadiansPerPoint(viewWidth: Double(view.bounds.width))
            let o: M.Orbit
            if let eye = lookEye {
                o = StudioEyeLevel.looked(start, eye: eye, dx: Double(t.x), dy: Double(t.y), radiansPerPoint: k * Self.lookSpeed,
                                          minPitch: Self.lookMinPitch, maxPitch: pitchRange.upperBound * .pi / 180)
            } else {
                o = M.orbited(start, dx: Double(t.x), dy: Double(t.y), radiansPerPoint: k)
            }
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
            core?.release(rates, aroundEye: lookEye != nil)
            lookEye = nil
        default:
            guard orbitStart != nil else { return }
            orbitStart = nil
            lookEye = nil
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
                if orbitStart != nil, let orbit = orbitPan { orbitStart = nil; lookEye = nil; orbit.isEnabled = false; orbit.isEnabled = isEnabled }
                guard begin(touching: true) != nil else { return }
                slide = nil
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
        let anchor = scenePoint(at: centroid, orbit: goal)
        let base = (two?.lnBase ?? 0) + log(max(two?.lastQ ?? 1, 1e-6))
        two = TwoFinger(start: goal, anchor: anchor, centroid: centroid,
                        scale: max(pinchScale, 0.01), rotation: twistAngle, touches: g.numberOfTouches,
                        pinch: pinchLevel(start: goal, anchor: anchor), lnBase: base)
        twoNeedsAnchor = false
    }

    /// Опускание к глазам для щипка от этой позы и точки под пальцами (nil — выключено).
    private func pinchLevel(start: M.Orbit, anchor: M.V3) -> StudioEyeLevel.Pinch? {
        guard let frame = eyeFrame() else { return nil }
        return StudioEyeLevel.Pinch(start: start, anchor: anchor, frame: frame,
                                    eye: StudioEyeLevel.eyePose(look: anchor, yaw: start.yaw, frame: frame),
                                    top: framed(yaw: start.yaw, pitch: frame.topPitch),
                                    atEye: StudioEyeLevel.isEyeLevel(start, frame: frame))
    }

    private func applyTwo(_ g: UIGestureRecognizer, now: CFTimeInterval) {
        guard let view, let s = two, let camera = view.pointOfView else { return }
        let centroid = g.location(in: view)
        // Пальцы врозь — ближе: всё «растягивается» от точки под пальцами (и камера опускается к глазам).
        let q = Double(s.scale / max(pinchScale, 0.01))
        let angle = Double(twistAngle - s.rotation)
        let dx = Double(centroid.x - s.centroid.x), dy = Double(centroid.y - s.centroid.y)
        let o = StudioEyeLevel.twoFinger(start: s.start, anchor: s.anchor, q: q, angle: angle, dx: dx, dy: dy,
                                         fovY: fovY(camera, aspect: aspect(view)), viewHeight: Double(view.bounds.height),
                                         pinch: s.pinch)
        core?.setGoal(o)
        two?.lastQ = q
        two?.lastAngle = angle
        two?.lastDX = dx
        two?.lastDY = dy
        tracker.add([o.target.x, o.target.y, o.target.z, log(max(o.distance, 1e-6)), o.yaw, s.lnBase + log(max(q, 1e-6))], at: now)
    }

    private func finishTwo(now: CFTimeInterval, cancelled: Bool) {
        let finished = two
        let distance = finished?.start.distance ?? 5
        two = nil
        twoNeedsAnchor = false
        let v = tracker.velocity(now: now)
        // Щипок с опусканием к глазам: инерция — по той же кривой, что и пальцы (наклон и высота не «съезжают»).
        if !cancelled, let s = finished, let pinch = s.pinch, v.count == 6, abs(log(max(s.lastQ, 1e-6))) > 0.01,
           let view, let camera = view.pointOfView {
            let fov = fovY(camera, aspect: aspect(view)), viewHeight = Double(view.bounds.height)
            let start = s.start, anchor = s.anchor, angle = s.lastAngle, dx = s.lastDX, dy = s.lastDY
            let path: @Sendable (Double) -> M.Orbit = { lnq in
                StudioEyeLevel.twoFinger(start: start, anchor: anchor, q: exp(lnq), angle: angle, dx: dx, dy: dy,
                                         fovY: fov, viewHeight: viewHeight, pinch: pinch)
            }
            core?.release(along: path, at: log(max(s.lastQ, 1e-6)), rate: M.clamp(v[5], -4, 4))
            return
        }
        var rates = StudioCameraRigCore.Rates()
        if !cancelled, v.count == 6 {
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
        slide = nil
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
                    .background(Theme.accentTint, in: MaketPlate())
                Text("Одним пальцем — вращать, двумя — двигать, щипок — масштаб, двойной тап — приблизить".tr)
                    .maketFont(13, .semibold, relativeTo: .footnote)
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
        // Весь дом — по этажам (и кровле), без участка: трава до горизонта и лес не раздувают рамку облёта.
        if wholeHouse, let box = houseStage.houseBox() { return box }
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

extension ProStudioController {
    /// Комната, где камера (на высоте глаз — под ней, выше — под серединой кадра): «Камера 1,6 м · Гостиная».
    /// Русский ключ (показывайте через `.tr`); nil — не 3D или мимо комнат.
    var cameraRoomName: String? {
        guard mode == .inside, !rooms.isEmpty else { return nil }
        let eye = camera.presentation.simdWorldPosition
        var index: Int?
        if eye.y < 2.4 { index = room(at: PlanPoint(x: Double(eye.x), y: Double(eye.z))) }
        if index == nil, let view, view.bounds.width > 10, view.bounds.height > 10,
           let point = floorPoint(CGPoint(x: view.bounds.midX, y: view.bounds.midY)) {
            index = room(at: point)
        }
        guard let index, rooms.indices.contains(index) else { return nil }
        return rooms[index].plan.name
    }
}

// MARK: - Камера к глазам: чистая математика (зовётся и с потока рендера — для инерции щипка)

/// Щипок и ползунок высоты: камера плавно опускается к уровню глаз с выравниванием наклона и поднимается обратно
/// к виду сверху. Доля высоты — по логарифму высоты над полом: 0 — глаза, 1 — сверху на всю модель.
enum StudioEyeLevel {
    typealias M = CameraRigMath

    /// Опорные высоты и наклоны под модель.
    struct Frame: Equatable {
        /// Пол (мир), от него считается высота.
        var floorY: Double
        /// Глаза над полом, м.
        var eyeHeight: Double
        /// Вид сверху на всю модель: высота камеры над полом, м.
        var topHeight: Double
        /// Наклон у глаз и сверху, рад.
        var eyePitch: Double
        var topPitch: Double
        /// До точки вращения у глаз: палец вращает почти на месте.
        var eyeDistance: Double
        /// Модель: точка, к которой подходим, остаётся внутри.
        var box: M.Box?
    }

    /// Всё для щипка: поза начала, точка под пальцами, поза «у глаз» и «сверху».
    struct Pinch {
        var start: M.Orbit
        var anchor: M.V3
        var frame: Frame
        var eye: M.Orbit
        var top: M.Orbit?
        /// Начали уже у глаз: щипок — шаг к точке на той же высоте.
        var atEye: Bool
    }

    /// Доля высоты 0…1.
    static func fraction(height: Double, frame f: Frame) -> Double {
        M.clamp(rawFraction(height: height, frame: f), 0, 1)
    }

    /// То же без упоров: ниже глаз — меньше 0, выше вида сверху — больше 1.
    static func rawFraction(height: Double, frame f: Frame) -> Double {
        guard f.eyeHeight > 0, height.isFinite else { return 1 }
        let span = log(max(f.topHeight, f.eyeHeight * 1.01) / f.eyeHeight)
        guard span > 1e-6 else { return 1 }
        return log(max(height, 0.01) / f.eyeHeight) / span
    }

    /// Высота над полом для доли.
    static func height(fraction: Double, frame f: Frame) -> Double {
        f.eyeHeight * pow(max(f.topHeight, f.eyeHeight * 1.01) / f.eyeHeight, M.clamp(fraction, 0, 1))
    }

    /// Камера у глаз: невысоко и почти горизонтально.
    static func isEyeLevel(_ o: M.Orbit, frame f: Frame) -> Bool {
        o.eye.y - f.floorY <= f.eyeHeight + 0.35 && o.pitch <= 35 * .pi / 180
    }

    /// Поза у глаз: поворот как сейчас, стоим чуть перед точкой `look` и смотрим на неё.
    static func eyePose(look: M.V3, yaw: Double, frame f: Frame) -> M.Orbit {
        var x = look.x, z = look.z
        if let box = f.box {
            let ix = max(0, min(0.3, box.size.x / 4)), iz = max(0, min(0.3, box.size.z / 4))
            x = M.clamp(x, box.min.x + ix, box.max.x - ix)
            z = M.clamp(z, box.min.z + iz, box.max.z - iz)
        }
        let target = M.V3(x, f.floorY + f.eyeHeight - sin(f.eyePitch) * f.eyeDistance, z)
        return M.Orbit(target: target, yaw: yaw, pitch: f.eyePitch, distance: f.eyeDistance)
    }

    /// От `a` к `b`: цель и поворот — по `t`, расстояние — по логарифму, наклон — по `pitchT`.
    static func blend(_ a: M.Orbit, _ b: M.Orbit, t: Double, pitchT: Double) -> M.Orbit {
        let t = M.clamp(t, 0, 1), tp = M.clamp(pitchT, 0, 1)
        let la = log(max(a.distance, 1e-3)), lb = log(max(b.distance, 1e-3))
        return M.Orbit(target: a.target + (b.target - a.target) * t,
                       yaw: a.yaw + M.shortestAngle(from: a.yaw, to: b.yaw) * t,
                       pitch: a.pitch + (b.pitch - a.pitch) * tp,
                       distance: exp(la + (lb - la) * t))
    }

    /// Шаг к точке на той же высоте: глаз идёт к `p` по горизонтали (`keep` 1 — на месте, 0 — в самой точке).
    static func walked(_ o: M.Orbit, toward p: M.V3, keep: Double) -> M.Orbit {
        let eye = o.eye, s = 1 - M.clamp(keep, 0, 1)
        var r = o
        r.target = o.target + M.V3((p.x - eye.x) * s, 0, (p.z - eye.z) * s)
        return r
    }

    /// Куда шагать щипком у глаз: к точке под пальцами, но не ближе `reach` м (взгляд почти вдоль пола — точка рядом).
    static func walkTarget(from eye: M.V3, toward p: M.V3, reach: Double = 4) -> M.V3 {
        let dx = p.x - eye.x, dz = p.z - eye.z
        let d = (dx * dx + dz * dz).squareRoot()
        guard d > 1e-3 else { return p }
        let k = max(d, reach) / d
        return M.V3(eye.x + dx * k, p.y, eye.z + dz * k)
    }

    /// «Осмотреться» у глаз: глаз на месте, вид идёт за пальцем (вправо — взгляд влево, вниз — выше).
    static func looked(_ o: M.Orbit, eye: M.V3, dx: Double, dy: Double, radiansPerPoint k: Double,
                       minPitch: Double, maxPitch: Double) -> M.Orbit {
        var r = o
        r.yaw = o.yaw + dx * k
        r.pitch = M.clamp(o.pitch - dy * k * 0.8, minPitch, maxPitch)
        r.target = eye - r.direction * r.distance
        return r
    }

    /// Щипок с опусканием. `zoomed` — обычный щипок к точке; `q` < 1 — пальцы врозь (ближе), > 1 — вместе.
    /// Сначала почти обычный щипок (точка под пальцами), дальше камера ниже и ровнее — к позе у глаз; потом — шаг к точке.
    /// Пальцы вместе — вверх к виду сверху. При q = 1 — ровно поза начала (без скачка).
    static func leveled(_ zoomed: M.Orbit, q: Double, pinch p: Pinch) -> M.Orbit {
        guard q.isFinite, q > 0, abs(q - 1) > 1e-9 else { return zoomed }
        let f = p.frame
        let h0 = p.start.eye.y - f.floorY
        if q < 1 {
            if p.atEye { return walked(p.start, toward: walkTarget(from: p.start.eye, toward: p.anchor), keep: q) }
            let total = log(f.eyeHeight / max(h0, f.eyeHeight * 1.25))   // < 0: сколько щипка до глаз
            let t = M.clamp(log(q) / total, 0, 1)
            guard t < 1 else { return walked(p.eye, toward: walkTarget(from: p.eye.eye, toward: p.anchor), keep: q / exp(total)) }
            var o = blend(zoomed, p.eye, t: pow(t, 1.5), pitchT: t)
            // Сверху вниз — не ниже глаз: иначе на подходе камера «ныряет» и всплывает.
            let low = f.floorY + f.eyeHeight - o.eye.y
            if h0 > f.eyeHeight, low > 0 { o.target.y += low }
            return o
        }
        guard let top = p.top else { return zoomed }
        let topHeight = top.eye.y - f.floorY
        guard topHeight > h0 * 1.05 else { return zoomed }
        let total = log(topHeight / max(h0, 0.05))   // > 0: сколько щипка до вида сверху
        let t = M.clamp(log(q) / total, 0, 1)
        guard t < 1 else { return M.zoomed(top, factor: q / exp(total), anchor: top.target) }
        let e = 1 - (1 - t) * (1 - t)   // от глаз — сразу вверх, а не назад сквозь стену
        return blend(zoomed, top, t: e, pitchT: e)
    }

    /// Два пальца от позы начала: щипок к точке (с опусканием), поворот, сдвиг.
    static func twoFinger(start: M.Orbit, anchor: M.V3, q: Double, angle: Double, dx: Double, dy: Double,
                          fovY: Double, viewHeight: Double, pinch: Pinch?) -> M.Orbit {
        var o = M.zoomed(start, factor: q, anchor: anchor)
        if let pinch { o = leveled(o, q: q, pinch: pinch) }
        if angle != 0 { o = M.twisted(o, by: angle, around: anchor) }
        let depth = max(M.dot(anchor - o.eye, o.forward), 0.05)
        let w = M.worldPerPoint(depth: depth, fovY: fovY, viewHeight: viewHeight)
        return M.panned(o, dx: dx, dy: dy, worldPerPoint: w)
    }

    /// Ползунок: от позы `s` к позе у глаз (вниз, у точки `look`) или к виду сверху (вверх); высота — ровно по доле
    /// (камера сдвигается вдоль взгляда, остаток — вверх‑вниз).
    static func slid(_ s: M.Orbit, to value: Double, look: M.V3, top: M.Orbit?, frame f: Frame, limits l: M.Limits) -> M.Orbit {
        let f0 = rawFraction(height: s.eye.y - f.floorY, frame: f)
        let goal = M.clamp(value, 0, 1)
        var o: M.Orbit
        if goal < f0 - 1e-4 {
            let t = (f0 - goal) / max(f0, 1e-4)
            o = blend(s, eyePose(look: look, yaw: s.yaw, frame: f), t: pow(t, 1.5), pitchT: t)
        } else if goal > f0 + 1e-4, let top {
            let t = (goal - f0) / max(1 - f0, 1e-4)
            let e = 1 - (1 - t) * (1 - t)
            o = blend(s, top, t: e, pitchT: e)
        } else {
            return s
        }
        let want = f.floorY + height(fraction: goal, frame: f)
        let sp = sin(o.pitch)
        if sp > 0.05 { o.distance = M.clamp((want - o.target.y) / sp, l.minDistance, l.maxDistance) }
        o.target.y += want - o.eye.y
        return o
    }
}
