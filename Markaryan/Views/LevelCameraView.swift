import SwiftUI
import ARKit
import RealityKit

// MARK: - «Уровень» камерой: навёл на полку — видно, какой край поднять и на сколько
// Край полки ищет `ShelfFinder` в самом кадре, наклон считается по стене, на которой она висит (Core/LevelCamera.swift). Точность
// камеры грубее телефона, приложенного к полке, — экран так и говорит, а «ровно» подтверждает зелёным, толчком и щелчком.

@MainActor final class ShelfLooker: ObservableObject {
    struct Shown: Equatable {
        var degrees: Double
        /// На сколько один конец выше другого и какой длины виден край, м; nil — стены камера ещё не нашла.
        var rise: Double?
        var length: Double?
        /// Какой конец поднять.
        var low: LevelSide
        var isLevel: Bool
    }

    @Published private(set) var shown: Shown?
    /// Концы края в мире — для рисунка: он держится на полке между расчётами.
    private(set) var edge: ShelfTilt?

    private var reading = ShelfReading()
    private var busy = false
    private weak var stage: CameraStage?

    func start(_ stage: CameraStage) {
        self.stage = stage
        stage.onTick = { [weak self] frame in self?.look(frame) }
    }

    /// Одна мерка за раз: телефон не успел — кадр пропускаем.
    private func look(_ frame: ARFrame) {
        guard !busy, let stage else { return }
        busy = true
        let axes = frame.camera.transform.columns, lens = frame.camera.intrinsics.columns, size = frame.camera.imageResolution
        let camera = FrameCamera(right: CameraStage.wide(axes.0), up: CameraStage.wide(axes.1), back: CameraStage.wide(axes.2), eye: CameraStage.wide(axes.3),
                                 fx: Double(lens.0.x), fy: Double(lens.1.y), cx: Double(lens.2.x), cy: Double(lens.2.y),
                                 width: Double(size.width), height: Double(size.height))
        let wall = surface(stage, camera)
        let picture = HouseBuildBox(value: frame.capturedImage)
        Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) { ShelfLooker.measure(picture.value, camera, wall) }.value
            self?.take(found, seen: wall.isSeen)
            self?.busy = false
        }
    }

    private struct Surface: Sendable {
        let normal: SIMD3<Double>
        let distance: Double
        let isSeen: Bool
    }

    /// Стена под прицелом: куда смотрит и сколько до неё. Не нашлась — считаем, что стоим к ней прямо: наклон верен, длина — нет.
    private func surface(_ stage: CameraStage, _ camera: FrameCamera) -> Surface {
        let hit = stage.view.flatMap { view in
            view.raycast(from: stage.middle, allowing: .existingPlaneGeometry, alignment: .vertical).first
                ?? view.raycast(from: stage.middle, allowing: .estimatedPlane, alignment: .vertical).first
        }
        if let place = hit?.worldTransform.columns {
            var normal = SIMD3(Double(place.1.x), 0, Double(place.1.z))
            let size = LevelMath.length(normal)
            if size > 0.7 {
                normal /= size
                let far = ((camera.eye - CameraStage.wide(place.3)) * normal).sum()
                if abs(far) > 0.15, abs(far) < 8 { return Surface(normal: far > 0 ? normal : -normal, distance: abs(far), isSeen: true) }
            }
        }
        return Surface(normal: camera.facing, distance: 1.5, isSeen: false)
    }

    nonisolated private static func measure(_ buffer: CVPixelBuffer, _ camera: FrameCamera, _ wall: Surface) -> ShelfTilt? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return nil }
        let light = base.assumingMemoryBound(to: UInt8.self)
        guard let patch = LumaPatch(source: UnsafePointer(light), width: CVPixelBufferGetWidthOfPlane(buffer, 0), height: CVPixelBufferGetHeightOfPlane(buffer, 0),
                                    row: CVPixelBufferGetBytesPerRowOfPlane(buffer, 0), turn: camera.turn) else { return nil }
        let level = camera.level(wall: wall.normal, across: patch.width, down: patch.height)
        guard let line = ShelfFinder.find(patch, level: level) else { return nil }
        return ShelfTilt(line, camera: camera, across: patch.width, down: patch.height, normal: wall.normal, distance: wall.distance)
    }

    private func take(_ tilt: ShelfTilt?, seen: Bool) {
        let was = shown?.isLevel ?? false
        let angle = reading.add(tilt?.degrees)
        edge = tilt ?? (angle == nil ? nil : edge)
        guard let angle else {
            if shown != nil { shown = nil }
            return
        }
        let size = seen ? edge?.length : nil
        // Число живёт десятыми градуса: мельче камера всё равно не видит.
        let next = Shown(degrees: (abs(angle) * 10).rounded() / 10, rise: size.map { ($0 * sin(abs(angle) * .pi / 180) * 1000).rounded() / 1000 },
                         length: size.map { ($0 * 10).rounded() / 10 }, low: angle > 0 ? .left : .right, isLevel: reading.isLevel)
        if next != shown { shown = next }
        guard next.isLevel, !was else { return }
        Haptics.level()
        LevelSound.click()
        if UIAccessibility.isVoiceOverRunning { UIAccessibility.post(notification: .announcement, argument: "Ровно".tr) }
    }

    #if DEBUG
    init(demo: Shown? = nil) { _shown = Published(initialValue: demo) }
    #endif
}

struct LevelCameraView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var stage = CameraStage(pace: 0.12)
    @StateObject private var look = ShelfLooker()

    var body: some View {
        CameraStageScreen(stage: stage, title: "Уровень", hint: hint, icon: "ruler", place: .bubbleLevel, close: { dismiss() }) {
            ZStack {
                Theme.Day.success.opacity(look.shown?.isLevel == true ? 0.45 : 0).allowsHitTesting(false)
                CameraCanvas(stage: stage) { context, screen in draw(context, screen) }
                if look.shown == nil { Aim(on: false) }
            }
            .animation(.easeOut(duration: 0.18), value: look.shown?.isLevel)
        } bottom: {
            VStack(spacing: 10) {
                if let shown = look.shown { ShelfAnswer(shown: shown) }
                MaketButton(title: "Приложить телефон", icon: "iphone.gen3", primary: false, fill: true) { dismiss() }
                    .environment(\.colorScheme, .dark)
            }
        }
        .onAppear { look.start(stage) }
        .helperScreen("Уровень")
    }

    private var hint: String? { look.shown == nil ? "Наведите на край полки: он должен идти через середину кадра" : nil }

    /// Белая линия — как было бы ровно, цветная — как есть.
    private func draw(_ context: GraphicsContext, _ screen: ScreenView) {
        guard let shown = look.shown, let edge = look.edge else { return }
        let colour = shown.isLevel ? Theme.sceneGood : Theme.sceneDanger
        guard let a = screen.point(edge.left), let b = screen.point(edge.right) else { return }
        let middle = (edge.left.y + edge.right.y) / 2
        if !shown.isLevel, let c = screen.point(SIMD3(edge.left.x, middle, edge.left.z)), let d = screen.point(SIMD3(edge.right.x, middle, edge.right.z)) {
            var gap = Path()
            let centre = CGPoint(x: (c.x + d.x) / 2, y: (c.y + d.y) / 2)
            gap.move(to: centre); gap.addLine(to: a); gap.addLine(to: c); gap.closeSubpath()
            gap.move(to: centre); gap.addLine(to: b); gap.addLine(to: d); gap.closeSubpath()
            context.fill(gap, with: .color(Theme.sceneDanger.opacity(0.35)))
            var level = Path()
            level.move(to: c); level.addLine(to: d)
            context.stroke(level, with: .color(Theme.onScene), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [10, 8]))
        }
        var line = Path()
        line.move(to: a); line.addLine(to: b)
        context.stroke(line, with: .color(.black.opacity(0.35)), style: StrokeStyle(lineWidth: 9, lineCap: .round))
        context.stroke(line, with: .color(colour), style: StrokeStyle(lineWidth: 6, lineCap: .round))
        guard !shown.isLevel else { return }
        // Стрелка у того конца, который поднять.
        let end = shown.low == .left ? a : b
        var arrow = Path()
        arrow.move(to: CGPoint(x: end.x, y: end.y - 14)); arrow.addLine(to: CGPoint(x: end.x, y: end.y - 58))
        arrow.move(to: CGPoint(x: end.x - 13, y: end.y - 44)); arrow.addLine(to: CGPoint(x: end.x, y: end.y - 58)); arrow.addLine(to: CGPoint(x: end.x + 13, y: end.y - 44))
        context.stroke(arrow, with: .color(Theme.sceneAccent), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
    }
}

/// Одно число и что сделать.
struct ShelfAnswer: View {
    let shown: ShelfLooker.Shown

    private var title: String {
        if shown.isLevel { return "Ровно".tr }
        // Меньше сантиметра — миллиметрами: «на 0,01 м» никто не скажет.
        guard let rise = shown.rise, rise >= 0.001 else { return LevelWords.fix(.lift(shown.low)) }
        let size = rise < 0.0995 ? AcceptanceUnits.text((rise * 1000).rounded()) : Units.length(rise)
        return String(format: (shown.low == .left ? "Поднимите левый край на %@" : "Поднимите правый край на %@").tr, size)
    }

    private var detail: String {
        var parts = [LevelWords.degrees(shown.degrees)]
        if let length = shown.length { parts.append("≈ " + String(format: "видно %@".tr, Units.length(length, digits: 1))) }
        else if !shown.isLevel { parts.append(LevelWords.onMeter(LevelMath.millimeters(shown.degrees))) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Image(systemName: shown.isLevel ? "checkmark" : "arrow.up").font(.title3.weight(.semibold))
                    .foregroundStyle(shown.isLevel ? Theme.onScene : Theme.onAccent)
                    .frame(width: 44, height: 44).background(shown.isLevel ? Theme.Day.success : Theme.fill, in: Circle()).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: title).font(.title3.weight(.semibold)).foregroundStyle(Theme.onScene).contentTransition(.numericText())
                    Text(verbatim: detail).font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Theme.onScene.opacity(0.85))
                }
                Spacer(minLength: 0)
            }
            Text("Камера видит с точностью около 0,3°. Закрепляете — приложите телефон к полке.")
                .font(.footnote).foregroundStyle(Theme.onScene.opacity(0.8))
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(14)
        .background(Theme.darkGlass, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
