import SceneKit
import SwiftUI

// MARK: - «Рендер»: всё, что было на экране, целиком ложится в белую рамку кадра; закрыли карточку — прежний вид
// Комната и дом чуть отдаляются, у «Глаз» камера стоит на месте, но смотрит шире. Счёт — `StudioFrameFit` (Core, с тестами).

/// Где камера стояла до «Рендера» и куда её поставила рамка: пока человек её не тронул, рамка держит вид сама.
struct StudioRenderHome {
    var position: SIMD3<Float>
    var orientation: simd_quatf
    var pivot: SCNVector3
    var lens: CGFloat
    /// Свободная часть экрана до карточки — то, что человек видел.
    var seen: CGRect
    /// Дом «Снаружи» (своя камера и сцена).
    var outside: Bool
    var placed: (position: SIMD3<Float>, orientation: simd_quatf)?
}

@MainActor
extension ProStudioController {
    private var renderCamera: SCNNode? { mode == .outside ? twin?.cameraNode : camera }

    /// Запомнить вид перед карточкой «Рендер» — до того, как она закроет низ экрана.
    func rememberView(screen: CGSize, insets: EdgeInsets) {
        guard renderHome == nil, let node = renderCamera, let lens = node.camera, screen.width > 10, screen.height > 10 else { return }
        let seen = CGRect(x: insets.leading, y: insets.top, width: max(80, screen.width - insets.leading - insets.trailing),
                          height: max(80, screen.height - insets.top - insets.bottom))
        renderHome = StudioRenderHome(position: node.simdPosition, orientation: node.simdOrientation, pivot: pivot, lens: lens.fieldOfView,
                                      seen: seen, outside: mode == .outside)
    }

    /// Вписать запомненный вид в рамку кадра `frame` (координаты экрана `screen`). Камеру уже повернули сами — не трогаем.
    func fitRender(frame: CGRect, screen: CGSize) {
        guard var home = renderHome, home.outside == (mode == .outside), let node = renderCamera, let lens = node.camera,
              frame.width > 20, frame.height > 20, screen.height > 10, renderUntouched(node, home) else { return }
        func area(_ r: CGRect) -> StudioFrameFit.Area {
            StudioFrameFit.Area(x: Double(r.midX - screen.width / 2), y: Double(r.midY - screen.height / 2), width: Double(r.width), height: Double(r.height))
        }
        let old = area(home.seen), new = area(frame)
        let basis = simd_float3x3(home.orientation)
        func wide(_ v: SIMD3<Float>) -> SIMD3<Double> { SIMD3(Double(v.x), Double(v.y), Double(v.z)) }
        func narrow(_ v: SIMD3<Double>) -> SIMD3<Float> { SIMD3(Float(v.x), Float(v.y), Float(v.z)) }
        let right = wide(basis.columns.0), up = wide(basis.columns.1), forward = -wide(basis.columns.2), eye = wide(home.position)
        var position = home.position, orientation = home.orientation, angle = Double(home.lens)
        if !home.outside, eyeLevel(home) {
            // Комната: за спиной стена, отойти некуда — взгляд шире и ниже ровно настолько, чтобы всё осталось в рамке.
            angle = StudioFrameFit.angle(Double(home.lens), scale: StudioFrameFit.scale(old: old, new: new))
            let tilt = StudioFrameFit.tilt(degrees: Double(home.lens), screen: Double(screen.height), old: old, new: new, wide: angle)
            orientation = home.orientation * simd_quatf(angle: Float(tilt), axis: SIMD3<Float>(1, 0, 0))
        } else if !home.outside, wholeInView(home, screen: screen),
                  let fitted = fittedPose(renderPoints(), direction: -narrow(forward), margin: 10, in: frame) {
            // Квартира или дом были видны целиком — целиком встают и в рамку, с той же стороны.
            position = fitted.eye
            orientation = fitted.orientation
        } else {
            let hint = home.outside ? twinMiddle() : wide(SIMD3(home.pivot.x, home.pivot.y, home.pivot.z))
            let depth = max(1, simd_dot(hint - eye, forward))
            position = narrow(StudioFrameFit.eye(eye, right: right, up: up, forward: forward, depth: depth,
                                                 tanUp: tan(Double(home.lens) * .pi / 360), screen: Double(screen.height), old: old, new: new))
        }
        home.placed = (position, orientation)
        renderHome = home
        move(node, lens, position, orientation, CGFloat(angle))
    }

    /// Карточку закрыли: вид — как до неё, если камеру за это время не двигали.
    func restoreView() {
        guard let home = renderHome else { return }
        renderHome = nil
        guard home.outside == (mode == .outside), let node = renderCamera, let lens = node.camera, renderUntouched(node, home) else {
            // Камеру повернули сами — место оставляем, а угол обзора, расширенный для рамки, — снова по высоте камеры.
            updateLens()
            return
        }
        move(node, lens, home.position, home.orientation, home.lens)
        if !home.outside {
            pivot = home.pivot
            view?.defaultCameraController.target = home.pivot
        }
    }

    // MARK: Внутреннее

    private func move(_ node: SCNNode, _ lens: SCNCamera, _ position: SIMD3<Float>, _ orientation: simd_quatf, _ angle: CGFloat) {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = StudioReel.span(reduceMotion ? 0 : 0.35)
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(controlPoints: 0.65, 0, 0.35, 1)
        node.simdPosition = position
        node.simdOrientation = orientation
        lens.fieldOfView = angle
        SCNTransaction.commit()
    }

    private func renderUntouched(_ node: SCNNode, _ home: StudioRenderHome) -> Bool {
        let at = home.placed ?? (home.position, home.orientation)
        return simd_distance(node.simdPosition, at.position) < 0.02 && abs(simd_dot(node.simdOrientation.vector, at.orientation.vector)) > 0.9999
    }

    private func eyeLevel(_ home: StudioRenderHome) -> Bool { Double(home.position.y) < 2.3 && !(wholeHouse && housePreset == .outside) }

    private func twinMiddle() -> SIMD3<Double> {
        guard let box = twin?.cameraBox else { return .zero }
        return (box.min + box.max) / 2
    }

    /// Что должно попасть в кадр: комнаты этажа или весь дом с кровлей.
    private func renderPoints() -> [SIMD3<Double>] {
        guard wholeHouse, housePreset == .outside || housePreset == .cutaway, let box = houseStage.houseBox() else { return modelPoints(Array(rooms.indices)) }
        var points: [SIMD3<Double>] = []
        for x in [box.min.x, box.max.x] { for y in [box.min.y, box.max.y] { for z in [box.min.z, box.max.z] { points.append(SIMD3(x, y, z)) } } }
        return points
    }

    /// До карточки модель была в кадре целиком (с запасом): приблизили к одной комнате — отдалим вид, а не всю квартиру.
    private func wholeInView(_ home: StudioRenderHome, screen: CGSize) -> Bool {
        let basis = simd_float3x3(home.orientation)
        func wide(_ v: SIMD3<Float>) -> SIMD3<Double> { SIMD3(Double(v.x), Double(v.y), Double(v.z)) }
        let r = wide(basis.columns.0), u = wide(basis.columns.1), f = -wide(basis.columns.2), eye = wide(home.position)
        let tanV = tan(Double(home.lens) * .pi / 360), tanH = tanV * Double(screen.width / screen.height)
        let area = home.seen.insetBy(dx: -home.seen.width * 0.12, dy: -home.seen.height * 0.12)
        return renderPoints().allSatisfy { p in
            let v = p - eye, z = simd_dot(f, v)
            guard z > 0.05 else { return false }
            let x = (simd_dot(r, v) / (z * tanH) + 1) / 2 * Double(screen.width), y = (1 - simd_dot(u, v) / (z * tanV)) / 2 * Double(screen.height)
            return area.contains(CGPoint(x: x, y: y))
        }
    }
}

// MARK: - Север: стрелка видна только на вкладке «Солнце», подписана словом

@MainActor
extension TwinSceneController {
    func showNorth(_ on: Bool) {
        honestShade = on
        if compass.isHidden == on { compass.isHidden = !on }
        guard on, let label = compass.childNodes.first(where: { $0.geometry is SCNText }), let text = label.geometry as? SCNText else { return }
        text.string = "Север".tr
        let paint = SCNMaterial()
        paint.lightingModel = .constant
        paint.diffuse.contents = UIColor(Theme.Day.fill)
        compass.geometry?.materials = [paint]
        text.materials = [paint]
    }
}
