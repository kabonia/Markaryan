import SceneKit

// MARK: - Как выглядит комната в 3D: тени в углах, мягкое свечение ламп и окон, чуть глубже цвет — включено у всех
// Цвета материалов и мебели — прежние: белая точка почти единица, поэтому тон кадра повторяет обычный, а не «киношный».

enum StudioLook {
    /// Ступень качества — на камеру комнаты. `eye` — камера у глаз: углы ближе, тень в них уже.
    static func apply(_ level: SceneQuality, to lens: SCNCamera, eye: Bool = false) {
        let rich = level > .plain
        lens.wantsHDR = rich
        lens.wantsExposureAdaptation = false
        // У глаз светлое гаснет плавно, как на снимке: белая стена у окна остаётся стеной, а не дырой.
        lens.whitePoint = eye ? StudioTune.white : StudioTune.tableWhite
        lens.exposureOffset = rich ? (eye ? StudioTune.exposure : StudioTune.tableExposure) : 0
        lens.saturation = rich ? StudioTune.saturation : 1
        lens.contrast = rich ? (eye ? StudioTune.contrast : StudioTune.tableContrast) : 0
        // Светится только то, что ярче белого: лампы и небо в окне, а не светлые стены и не фон макета.
        lens.bloomIntensity = rich ? (eye ? StudioTune.bloom : StudioTune.tableBloom) : 0
        lens.bloomThreshold = eye ? 1 : 1.6
        lens.bloomBlurRadius = eye ? 14 : 9
        lens.vignettingIntensity = rich && eye ? StudioTune.vignette : 0
        lens.vignettingPower = 0.9
        lens.screenSpaceAmbientOcclusionIntensity = level == .full ? (eye ? StudioTune.shade : StudioTune.tableShade) : 0
        lens.screenSpaceAmbientOcclusionRadius = eye ? StudioTune.shadeReach : 0.45
        lens.screenSpaceAmbientOcclusionBias = 0.02
    }

    /// Во сколько раз сделать ярче ровный фон макета: объектив приглушает светлое, и белый фон выходил бы серым.
    static func gain(_ color: UIColor) -> CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: nil) else { return 1 }
        let light = pow((max(r, g, b, 0.05) + 0.055) / 1.055, 2.4), white = StudioTune.tableWhite * StudioTune.tableWhite, rest = 1 - light
        let before = white / 2 * ((rest * rest + 4 * light / white).squareRoot() - rest)
        return max(1, before / light / pow(2, StudioTune.tableExposure))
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
        lens.vignettingIntensity = 0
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

    #if DEBUG
    /// Снимки экранов: скорость симулятора ничего не говорит о телефоне — картинка остаётся полной.
    nonisolated(unsafe) static var pinned = false
    #endif

    var level: SceneQuality { lock.withLock { meter.level } }

    /// Сейчас сцена соберёт новые шейдеры: ближайшие кадры о скорости iPhone не говорят.
    func rest() { lock.withLock { meter.rest() } }

    /// Кадр нарисован (поток рендера).
    func frame(at time: TimeInterval) {
        #if DEBUG
        if Self.pinned { return }
        #endif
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
