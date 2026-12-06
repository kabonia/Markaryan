import SwiftUI
import UIKit

// MARK: - Жесты вида 2D‑холста (план студии)
//
// Те же правила, что у 3D: щипок — к точке между пальцами, два пальца — сдвиг (вместе со щипком, без скачков
// при смене числа пальцев), после отпускания — инерция с затуханием, за краем — «резинка» и мягкий возврат,
// двойной тап — приблизить, повторный — вписать. «Уменьшить движение» — без инерции и пружин.
// Холст хранит свой масштаб и сдвиг; навигатор читает и пишет их через замыкания (см. StudioPlanModel.navigator).

@MainActor
final class StudioCanvasNavigator {
    typealias M = CameraRigMath

    /// Геометрия холста: центр свободной области (там центр плана при нулевом сдвиге), её размер,
    /// размер плана при масштабе 1 (точки) и пределы масштаба.
    struct Geometry {
        var base: CGPoint
        var free: CGSize
        var content: CGSize
        var minZoom: CGFloat = 0.5
        var maxZoom: CGFloat = 8
        /// Сколько точек плана всегда остаётся на экране.
        var keep: CGFloat = 80
    }

    private let read: () -> (zoom: CGFloat, pan: CGSize)
    private let write: (CGFloat, CGSize) -> Void
    private let geometry: () -> Geometry

    init(read: @escaping () -> (zoom: CGFloat, pan: CGSize), write: @escaping (CGFloat, CGSize) -> Void, geometry: @escaping () -> Geometry) {
        self.read = read
        self.write = write
        self.geometry = geometry
    }

    // Два пальца: всё — от точки плана под пальцами в начале («якорь»).
    private struct Session {
        var start: M.CanvasView
        var anchor: (x: Double, y: Double)
        var centroid: CGPoint
        var scale: CGFloat
        var touches: Int
    }
    private var session: Session?
    private var active: Set<ObjectIdentifier> = []
    private var needsAnchor = false
    private weak var pinch: UIPinchGestureRecognizer?
    private weak var pan: UIPanGestureRecognizer?
    private var lastCentroid = CGPoint.zero

    // Инерция.
    private var tracker = M.VelocityTracker()
    private var velocity = CGPoint.zero
    private var spring: (anchor: (x: Double, y: Double), screen: CGPoint)?
    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval?

    private static let glide = 0.32
    private static let springTau = 0.09

    /// Идёт жест двумя пальцами.
    var isNavigating: Bool { session != nil }

    // MARK: Два пальца (щипок и сдвиг — один жест)

    /// Подключите к обоим распознавателям холста: UIPinchGestureRecognizer и UIPanGestureRecognizer (2 пальца).
    func twoFinger(_ g: UIGestureRecognizer) {
        if let p = g as? UIPinchGestureRecognizer { pinch = p }
        if let p = g as? UIPanGestureRecognizer { pan = p }
        let id = ObjectIdentifier(g)
        switch g.state {
        case .began:
            active.insert(id)
            if session == nil { stop(); tracker.reset() }
            anchor()
        case .changed:
            guard session != nil, active.contains(id) else { return }
            if needsAnchor || lead?.numberOfTouches != session?.touches { anchor(); return }
            apply()
        default:
            guard active.remove(id) != nil else { return }
            if active.isEmpty {
                session = nil
                needsAnchor = false
                release(cancelled: g.state != .ended)
            } else {
                needsAnchor = true
            }
        }
    }

    /// Центр и число пальцев берём у одного распознавателя (сдвиг, иначе щипок) — без дрожи между ними.
    private var lead: UIGestureRecognizer? {
        if let pan, active.contains(ObjectIdentifier(pan)) { return pan }
        if let pinch, active.contains(ObjectIdentifier(pinch)) { return pinch }
        return nil
    }

    private var pinchScale: CGFloat {
        guard let pinch, active.contains(ObjectIdentifier(pinch)) else { return 1 }
        return max(pinch.scale, 0.01)
    }

    private var current: M.CanvasView {
        let v = read()
        return M.CanvasView(zoom: Double(v.zoom), panX: Double(v.pan.width), panY: Double(v.pan.height))
    }

    private func anchor() {
        guard let lead else { return }
        let g = geometry()
        let point = lead.location(in: lead.view)
        // Вид мог пружинить за краем: берём сырые значения, которые «резинка» покажет ровно как сейчас (без скачка).
        let view = rawView(current, g)
        session = Session(start: view, anchor: M.canvasContent(atX: Double(point.x), y: Double(point.y), baseX: Double(g.base.x), baseY: Double(g.base.y),
                                                               view: M.CanvasView(zoom: current.zoom, panX: view.panX, panY: view.panY)),
                          centroid: point, scale: pinchScale, touches: lead.numberOfTouches)
        lastCentroid = point
        needsAnchor = false
    }

    private func apply() {
        guard let s = session, let lead else { return }
        let g = geometry()
        let point = lead.location(in: lead.view)
        lastCentroid = point
        let raw = s.start.zoom * Double(pinchScale / s.scale)
        let zoom = exp(M.rubberBand(log(max(raw, 1e-6)), min: log(Double(g.minZoom)), max: log(Double(g.maxZoom)), range: 0.3))
        var view = M.canvasKeeping(contentX: s.anchor.x, contentY: s.anchor.y, atX: Double(point.x), y: Double(point.y),
                                   baseX: Double(g.base.x), baseY: Double(g.base.y), zoom: zoom)
        let limits = panLimits(g, zoom: zoom)
        view.panX = M.rubberBand(view.panX, min: -limits.x, max: limits.x, range: 70)
        view.panY = M.rubberBand(view.panY, min: -limits.y, max: limits.y, range: 70)
        put(view)
        tracker.add([view.panX, view.panY], at: CACurrentMediaTime())
    }

    // MARK: Один палец (холст сам ведёт сдвиг: начало, значение, конец)

    /// Возвращает сырой сдвиг, от которого вести палец (пойманный за краем вид не прыгает внутрь).
    @discardableResult
    func beginOneFinger() -> CGSize {
        stop()
        tracker.reset()
        let view = rawView(current, geometry())
        return CGSize(width: view.panX, height: view.panY)
    }

    /// Сырой сдвиг пальца → сдвиг с «резинкой» за краем (его и записать).
    func oneFinger(_ raw: CGSize) -> CGSize {
        let g = geometry()
        let zoom = Double(read().zoom)
        let limits = panLimits(g, zoom: zoom)
        let x = M.rubberBand(Double(raw.width), min: -limits.x, max: limits.x, range: 70)
        let y = M.rubberBand(Double(raw.height), min: -limits.y, max: limits.y, range: 70)
        tracker.add([x, y], at: CACurrentMediaTime())
        return CGSize(width: x, height: y)
    }

    /// Палец отпущен: инерция (отменён — только возврат в пределы).
    func endOneFinger(cancelled: Bool = false) {
        // Второй палец уже перехватил вид — инерцией и возвратом займётся жест двумя пальцами.
        guard session == nil else { return }
        lastCentroid = geometry().base
        release(cancelled: cancelled)
    }

    // MARK: Отпускание, инерция, возврат

    /// Остановить инерцию (новое касание, кнопки «Вписать», «+/−»).
    func stop() {
        link?.invalidate()
        link = nil
        lastTick = nil
        velocity = .zero
        spring = nil
    }

    private func release(cancelled: Bool) {
        let v = tracker.velocity(now: CACurrentMediaTime())
        tracker.reset()
        let reduce = UIAccessibility.isReduceMotionEnabled
        if !cancelled, !reduce, v.count == 2 {
            let speed = (v[0] * v[0] + v[1] * v[1]).squareRoot(), cap = 5000.0
            let k = speed > cap ? cap / speed : 1
            velocity = CGPoint(x: v[0] * k, y: v[1] * k)
        } else {
            velocity = .zero
        }
        let g = geometry()
        let view = current
        spring = (M.canvasContent(atX: Double(lastCentroid.x), y: Double(lastCentroid.y), baseX: Double(g.base.x), baseY: Double(g.base.y), view: view), lastCentroid)
        if reduce {
            put(settledView(view, g))
            spring = nil
            return
        }
        if hypot(velocity.x, velocity.y) < 20, settledView(view, g) == view { spring = nil; velocity = .zero; return }
        startLink()
    }

    private func startLink() {
        guard link == nil else { return }
        let target = StudioCanvasLinkTarget(owner: self)
        let link = CADisplayLink(target: target, selector: #selector(StudioCanvasLinkTarget.step(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
        lastTick = nil
    }

    fileprivate func step(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = lastTick.map { min(max(now - $0, 0), 1.0 / 20) } ?? 1.0 / 60
        lastTick = now
        let g = geometry()
        var view = current
        let move = CGPoint(x: Double(velocity.x) * dt, y: Double(velocity.y) * dt)
        // Масштаб за пределом — мягко назад, точка под пальцами (и уезжающая по инерции) остаётся на месте.
        let zoomTarget = min(max(view.zoom, Double(g.minZoom)), Double(g.maxZoom))
        if var s = spring, abs(view.zoom - zoomTarget) > 1e-4 {
            s.screen = CGPoint(x: s.screen.x + move.x, y: s.screen.y + move.y)
            spring = s
            let lz = log(view.zoom) + (log(zoomTarget) - log(view.zoom)) * M.smoothing(dt: dt, tau: Self.springTau)
            view = M.canvasKeeping(contentX: s.anchor.x, contentY: s.anchor.y, atX: Double(s.screen.x), y: Double(s.screen.y),
                                   baseX: Double(g.base.x), baseY: Double(g.base.y), zoom: exp(lz))
        } else {
            view.zoom = zoomTarget
            view.panX += Double(move.x)
            view.panY += Double(move.y)
        }
        let decay = CGFloat(exp(-dt / Self.glide)), brake = CGFloat(exp(-dt / 0.05))
        velocity = CGPoint(x: velocity.x * decay, y: velocity.y * decay)
        // Сдвиг за краем: инерция гаснет быстро, вид пружинит назад.
        let limits = panLimits(g, zoom: view.zoom)
        let inside: (x: Double, y: Double) = (min(max(view.panX, -limits.x), limits.x), min(max(view.panY, -limits.y), limits.y))
        let a = M.smoothing(dt: dt, tau: Self.springTau)
        if abs(inside.x - view.panX) > 0.01 {
            velocity.x *= brake
            view.panX += (inside.x - view.panX) * a
        }
        if abs(inside.y - view.panY) > 0.01 {
            velocity.y *= brake
            view.panY += (inside.y - view.panY) * a
        }
        let finished = hypot(velocity.x, velocity.y) < 6 && abs(view.zoom - zoomTarget) < 1e-3
            && abs(inside.x - view.panX) < 0.5 && abs(inside.y - view.panY) < 0.5
        put(finished ? settledView(view, g) : view)
        if finished { stop() }
    }

    /// Вид в пределах (куда возвращается «резинка»).
    private func settledView(_ v: M.CanvasView, _ g: Geometry) -> M.CanvasView {
        var r = v
        let zoom = min(max(v.zoom, Double(g.minZoom)), Double(g.maxZoom))
        if abs(zoom - v.zoom) > 1e-9, let s = spring {
            r = M.canvasKeeping(contentX: s.anchor.x, contentY: s.anchor.y, atX: Double(s.screen.x), y: Double(s.screen.y),
                                baseX: Double(g.base.x), baseY: Double(g.base.y), zoom: zoom)
        }
        r.zoom = zoom
        let limits = panLimits(g, zoom: zoom)
        r.panX = min(max(r.panX, -limits.x), limits.x)
        r.panY = min(max(r.panY, -limits.y), limits.y)
        return r
    }

    /// Обратное «резинке»: сырые масштаб и сдвиг, которые она показывает как `v`.
    private func rawView(_ v: M.CanvasView, _ g: Geometry) -> M.CanvasView {
        let zoom = exp(M.rubberBandInverse(log(max(v.zoom, 1e-6)), min: log(Double(g.minZoom)), max: log(Double(g.maxZoom)), range: 0.3))
        let limits = panLimits(g, zoom: v.zoom)
        return M.CanvasView(zoom: zoom,
                            panX: M.rubberBandInverse(v.panX, min: -limits.x, max: limits.x, range: 70),
                            panY: M.rubberBandInverse(v.panY, min: -limits.y, max: limits.y, range: 70))
    }

    private func panLimits(_ g: Geometry, zoom: Double) -> (x: Double, y: Double) {
        (M.canvasPanLimit(content: Double(g.content.width), free: Double(g.free.width), zoom: zoom, keep: Double(g.keep)),
         M.canvasPanLimit(content: Double(g.content.height), free: Double(g.free.height), zoom: zoom, keep: Double(g.keep)))
    }

    private func put(_ v: M.CanvasView) {
        guard v.zoom.isFinite, v.panX.isFinite, v.panY.isFinite else { return }
        write(CGFloat(v.zoom), CGSize(width: v.panX, height: v.panY))
    }
}

/// Цель CADisplayLink без удержания навигатора (ссылка сама гаснет, если холста больше нет).
@MainActor
private final class StudioCanvasLinkTarget: NSObject {
    weak var owner: StudioCanvasNavigator?
    init(owner: StudioCanvasNavigator) { self.owner = owner }

    @objc func step(_ link: CADisplayLink) {
        guard let owner else { link.invalidate(); return }
        owner.step(link)
    }
}
