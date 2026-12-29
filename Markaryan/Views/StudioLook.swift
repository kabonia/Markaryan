import SceneKit

// MARK: - Как выглядит комната в 3D: тени в углах, мягкое свечение ламп и окон, чуть глубже цвет — включено у всех
// Цвета материалов и мебели — прежние: белая точка почти единица, поэтому тон кадра повторяет обычный, а не «киношный».

enum StudioLook {
    /// Ступень качества — на камеру комнаты. `eye` — камера у глаз: углы ближе, тень в них уже.
    static func apply(_ level: SceneQuality, to lens: SCNCamera, eye: Bool = false) {
        lens.wantsHDR = level > .plain
        lens.wantsExposureAdaptation = false
        lens.whitePoint = 1.1
        lens.exposureOffset = level > .plain ? 0.05 : 0
        lens.saturation = level > .plain ? 1.04 : 1
        lens.contrast = level > .plain ? 0.03 : 0
        // Светится только то, что ярче белого: лампы и небо в окне, а не светлые стены.
        lens.bloomIntensity = level > .plain ? 0.18 : 0
        lens.bloomThreshold = 1
        lens.bloomBlurRadius = 9
        lens.screenSpaceAmbientOcclusionIntensity = level == .full ? (eye ? 0.75 : 0.95) : 0
        lens.screenSpaceAmbientOcclusionRadius = eye ? 0.22 : 0.4
        lens.screenSpaceAmbientOcclusionBias = 0.02
    }

    /// Камера снимка для ИИ — без украшений: эскиз должен остаться ровным, как раньше.
    static func plain(_ lens: SCNCamera) {
        let tidy = SCNCamera()
        lens.whitePoint = tidy.whitePoint
        lens.exposureOffset = 0
        lens.saturation = 1
        lens.contrast = 0
        lens.bloomIntensity = 0
        lens.bloomThreshold = tidy.bloomThreshold
        lens.bloomBlurRadius = tidy.bloomBlurRadius
    }

    /// С какой ступени начать на этом iPhone.
    static var start: SceneQuality {
        let info = ProcessInfo.processInfo
        return .start(memoryGB: Double(info.physicalMemory) / 1_073_741_824, lowPower: info.isLowPowerModeEnabled,
                      hot: info.thermalState == .serious || info.thermalState == .critical)
    }

    /// Сглаживание краёв: на нижней ступени — вдвое дешевле.
    static func smoothing(_ level: SceneQuality) -> SCNAntialiasingMode { level > .plain ? .multisampling4X : .multisampling2X }
}

/// Скорость кадров одной сцены: считает поток рендера, ступень меняет главный. Один на экран.
final class SceneQualityWatch: @unchecked Sendable {
    private let lock = NSLock()
    private var meter: SceneQualityMeter
    private var watching: [NSObjectProtocol] = []
    /// Ступень понизилась — поставить её камере.
    private let lowered: @MainActor (SceneQuality) -> Void

    init(start: SceneQuality = StudioLook.start, lowered: @escaping @MainActor (SceneQuality) -> Void) {
        meter = SceneQualityMeter(level: start)
        self.lowered = lowered
        for name in [ProcessInfo.thermalStateDidChangeNotification, .NSProcessInfoPowerStateDidChange] {
            watching.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in self?.conditions() })
        }
    }

    deinit { watching.forEach(NotificationCenter.default.removeObserver) }

    var level: SceneQuality { lock.withLock { meter.level } }

    /// Кадр нарисован (поток рендера).
    func frame(at time: TimeInterval) {
        let now: SceneQuality? = lock.withLock { meter.frame(at: time) ? meter.level : nil }
        if let now { tell(now) }
    }

    private func conditions() {
        let wanted = StudioLook.start
        let now: SceneQuality? = lock.withLock {
            guard wanted < meter.level else { return nil }
            while meter.level > wanted, meter.drop() {}
            return meter.level
        }
        if let now { tell(now) }
    }

    private func tell(_ level: SceneQuality) {
        let lowered = lowered
        Task { @MainActor in lowered(level) }
    }
}
