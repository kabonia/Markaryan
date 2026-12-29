import SwiftUI
import AVFoundation
import ARKit
import RealityKit
import PhotosUI
import simd

// MARK: - «Приёмка без приёмщика»: ровность лидаром, дефекты по фото ИИ, акт осмотра с нормами

/// Что проверяем и какая норма (СП 71.13330.2017 «Изоляционные и отделочные покрытия», ориентиры для приёмки).
enum SurfaceKind: String, CaseIterable, Codable, Identifiable {
    case wallPaint, wallTile, floorLaminate, floorTile, ceiling
    var id: String { rawValue }
    var title: String {
        switch self {
        case .wallPaint: "Стена под покраску / обои"
        case .wallTile: "Стена под плитку"
        case .floorLaminate: "Пол под ламинат, паркет"
        case .floorTile: "Пол под плитку"
        case .ceiling: "Потолок"
        }
    }
    var isFloor: Bool { self == .floorLaminate || self == .floorTile }
    var isWall: Bool { self == .wallPaint || self == .wallTile }
    /// Допустимый просвет (неровность) на 2 м, мм.
    var flatnessMM: Double {
        switch self {
        case .wallPaint, .ceiling: 2
        case .wallTile: 3
        case .floorLaminate: 2
        case .floorTile: 4
        }
    }
    /// Отклонение от вертикали (стены) или горизонтали (пол), мм на 1 м.
    var slopeMMPerM: Double { isFloor ? 2 : 1 }
}

// Проверка, её состояние и путь «проверка → замечание → акт» — Core/RoomAcceptance.swift; хранятся проверки в объекте. Экран
// «Ровность стен» и вся приёмка — Views/AcceptanceScreen.swift.

// MARK: Измерение ровности по глубине лидара

struct FlatnessResult {
    var spanMM: Double          // просвет: от впадины до горба (95-й − 5-й перцентиль), мм
    var bumpMM: Double          // самый большой горб над плоскостью
    var dipMM: Double           // самая глубокая впадина
    var slopeMMPerM: Double     // отклонение от вертикали/горизонтали
    var areaM2: Double          // какую площадь измерили
    var distance: Double        // до поверхности, м
    var image: UIImage          // кадр с цветной картой
    var okFlat: Bool
    var okSlope: Bool
    /// Одна цветная карта, без кадра: ложится поверх живой камеры.
    var map: UIImage?
    /// Самый заметный бугор и яма: место — доли прямого кадра.
    var bumps: [BumpFinder.Bump] = []
    /// Чем вывести эту стену; nil — не стена.
    var plaster: WallPlaster?
}

enum FlatnessMeter {
    /// Несколько кадров глубины подряд (телефон неподвижен) → средняя глубина → плоскость → отклонения и карта.
    /// `live` — для живой карты: снимок с кадром не рисуем, хватает самих цветов.
    static func measure(frames: [ARFrame], surface: SurfaceKind, orientation: UIImage.Orientation = .right, live: Bool = false) -> FlatnessResult? {
        guard let last = frames.last, let depth0 = last.sceneDepth?.depthMap ?? last.smoothedSceneDepth?.depthMap else { return nil }
        let w = CVPixelBufferGetWidth(depth0), h = CVPixelBufferGetHeight(depth0)
        var sum = [Float](repeating: 0, count: w * h), count = [Float](repeating: 0, count: w * h)
        let start = last.camera.transform.columns.3
        for frame in frames {
            // Кадры, где телефон сдвинули больше чем на 1 см, не усредняем.
            let p = frame.camera.transform.columns.3
            if simd_distance(SIMD3(p.x, p.y, p.z), SIMD3(start.x, start.y, start.z)) > 0.01 { continue }
            guard let data = frame.sceneDepth ?? frame.smoothedSceneDepth else { continue }
            let map = data.depthMap, conf = data.confidenceMap
            CVPixelBufferLockBaseAddress(map, .readOnly); defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
            if let conf { CVPixelBufferLockBaseAddress(conf, .readOnly) }
            defer { if let conf { CVPixelBufferUnlockBaseAddress(conf, .readOnly) } }
            guard let base = CVPixelBufferGetBaseAddress(map) else { continue }
            let row = CVPixelBufferGetBytesPerRow(map) / MemoryLayout<Float32>.size
            let d = base.assumingMemoryBound(to: Float32.self)
            let c = conf.flatMap { CVPixelBufferGetBaseAddress($0)?.assumingMemoryBound(to: UInt8.self) }
            let crow = conf.map { CVPixelBufferGetBytesPerRow($0) } ?? 0
            for y in 0..<h { for x in 0..<w {
                if let c, c[y * crow + x] < 2 { continue }   // только высокая уверенность
                let v = d[y * row + x]
                if v > 0.2 && v < 3.5 { sum[y * w + x] += v; count[y * w + x] += 1 }
            } }
        }
        // Камера: внутренние параметры для кадра камеры → масштаб к карте глубины.
        let K = last.camera.intrinsics
        let imageW = Float(CVPixelBufferGetWidth(last.capturedImage))
        let s = Float(w) / imageW
        let fx = K[0][0] * s, fy = K[1][1] * s, cx = K[2][0] * s, cy = K[2][1] * s
        // Центральные 70 % кадра.
        let x0 = Int(Float(w) * 0.15), x1 = Int(Float(w) * 0.85), y0 = Int(Float(h) * 0.15), y1 = Int(Float(h) * 0.85)
        var pts: [SIMD3<Float>] = [], idx: [Int] = []
        for y in y0..<y1 { for x in x0..<x1 {
            let i = y * w + x
            guard count[i] > 0 else { continue }
            let z = sum[i] / count[i]
            pts.append(SIMD3((Float(x) - cx) * z / fx, -(Float(y) - cy) * z / fy, -z)); idx.append(i)
        } }
        guard pts.count > 800 else { return nil }
        // Плоскость Z = aX + bY + c (МНК).
        var sxx: Float = 0, sxy: Float = 0, syy: Float = 0, sx: Float = 0, sy: Float = 0, sxz: Float = 0, syz: Float = 0, sz: Float = 0
        for p in pts { sxx += p.x*p.x; sxy += p.x*p.y; syy += p.y*p.y; sx += p.x; sy += p.y; sxz += p.x*p.z; syz += p.y*p.z; sz += p.z }
        let n = Float(pts.count)
        let A = simd_float3x3(SIMD3(sxx, sxy, sx), SIMD3(sxy, syy, sy), SIMD3(sx, sy, n))
        guard abs(A.determinant) > 1e-9 else { return nil }
        let coef = A.inverse * SIMD3(sxz, syz, sz)
        let norm = sqrt(1 + coef.x * coef.x + coef.y * coef.y)
        var residual = [Float](repeating: .nan, count: w * h)
        var values: [Float] = []
        values.reserveCapacity(pts.count)
        for (k, p) in pts.enumerated() {
            let r = (p.z - (coef.x * p.x + coef.y * p.y + coef.z)) / norm * 1000   // мм; + — к камере (горб)
            residual[idx[k]] = r; values.append(r)
        }
        let sorted = values.sorted()
        let p5 = Double(sorted[Int(Double(sorted.count) * 0.05)]), p95 = Double(sorted[Int(Double(sorted.count) * 0.95)])
        let span = p95 - p5
        // Нормаль плоскости в мире: стены — от вертикали, пол и потолок — от горизонтали.
        let nCam = simd_normalize(SIMD3(coef.x, coef.y, -1))
        let R = simd_float3x3(SIMD3(last.camera.transform.columns.0.x, last.camera.transform.columns.0.y, last.camera.transform.columns.0.z),
                              SIMD3(last.camera.transform.columns.1.x, last.camera.transform.columns.1.y, last.camera.transform.columns.1.z),
                              SIMD3(last.camera.transform.columns.2.x, last.camera.transform.columns.2.y, last.camera.transform.columns.2.z))
        let nWorld = simd_normalize(R * nCam)
        let slopeAngle = surface.isWall ? asin(min(1, abs(Double(nWorld.y)))) : acos(min(1, abs(Double(nWorld.y))))
        let slope = tan(slopeAngle) * 1000
        let meanZ = Double(-sz / n)
        let widthM = Double(x1 - x0) * meanZ / Double(fx), heightM = Double(y1 - y0) * meanZ / Double(fy)
        let tol = Float(surface.flatnessMM / 2)
        let colours = overlay(residual, w: w, h: h, tolerance: tol)
        let image = live ? UIImage() : heatmap(frame: last, overlay: colours, orientation: orientation)
        let bumps = BumpFinder.find(residual, width: w, height: h, over: surface.flatnessMM).map { upright($0, orientation) }
        return FlatnessResult(spanMM: span, bumpMM: p95, dipMM: -p5, slopeMMPerM: slope, areaM2: widthM * heightM, distance: meanZ,
                              image: image, okFlat: span <= surface.flatnessMM + 1, okSlope: slope <= surface.slopeMMPerM * 1.5,
                              map: colours.map { UIImage(cgImage: $0, scale: 1, orientation: orientation) }, bumps: bumps,
                              plaster: surface.isWall ? WallPlaster(area: widthM * heightM, offs: values.map(Double.init)) : nil)
    }

    /// Место на карте камеры → на кадре, который держат прямо.
    private static func upright(_ bump: BumpFinder.Bump, _ orientation: UIImage.Orientation) -> BumpFinder.Bump {
        switch orientation {
        case .right: return .init(x: 1 - bump.y, y: bump.x, mm: bump.mm)
        case .left: return .init(x: bump.y, y: 1 - bump.x, mm: bump.mm)
        case .down: return .init(x: 1 - bump.x, y: 1 - bump.y, mm: bump.mm)
        default: return bump
        }
    }

    /// Кадр камеры + полупрозрачная карта: зелёный — в норме, жёлтый — на грани, красный — горб, синий — яма.
    private static func overlay(_ residual: [Float], w: Int, h: Int, tolerance: Float) -> CGImage? {
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        for i in 0..<(w * h) {
            let r = residual[i]
            guard !r.isNaN else { continue }
            let a = abs(r)
            let color: (UInt8, UInt8, UInt8) = a <= tolerance ? (40, 190, 90) : a <= tolerance * 2 ? (240, 200, 40) : (r > 0 ? (230, 60, 50) : (60, 110, 230))
            pixels[i * 4] = color.0; pixels[i * 4 + 1] = color.1; pixels[i * 4 + 2] = color.2; pixels[i * 4 + 3] = 120
        }
        return pixels.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        }
    }

    private static func heatmap(frame: ARFrame, overlay: CGImage?, orientation: UIImage.Orientation) -> UIImage {
        let ci = CIImage(cvPixelBuffer: frame.capturedImage)
        let context = CIContext()
        let size = CGSize(width: 1280, height: 960)
        let scaled = ci.transformed(by: CGAffineTransform(scaleX: size.width / ci.extent.width, y: size.height / ci.extent.height))
        let camera = context.createCGImage(scaled, from: CGRect(origin: .zero, size: size))
        let renderer = UIGraphicsImageRenderer(size: size)
        let landscape = renderer.image { ctx in
            let cg = ctx.cgContext
            cg.translateBy(x: 0, y: size.height); cg.scaleBy(x: 1, y: -1)
            if let camera { cg.draw(camera, in: CGRect(origin: .zero, size: size)) }
            if let overlay { cg.interpolationQuality = .none; cg.draw(overlay, in: CGRect(origin: .zero, size: size)) }
        }
        guard let cg = landscape.cgImage else { return landscape }
        return UIImage(cgImage: cg, scale: 1, orientation: orientation)
    }
}

/// Камера с лидаром: хранит последние кадры для усреднения.
final class FlatnessCamera: NSObject, ARSessionDelegate, ObservableObject {
    private var buffer: [ARFrame] = []
    private var collecting = false
    private var attempt = 0
    private var done: (([ARFrame]) -> Void)?
    weak var session: ARSession?
    /// Живая карта: стена красится сразу, дважды в секунду, ещё до «Измерить».
    @Published private(set) var glance: FlatnessResult?
    private var surface: SurfaceKind?
    private var recent: [ARFrame] = []
    private var looking = false
    private var lastLook = 0.0
    private var orientation = UIImage.Orientation.right

    /// nil — живая карта не нужна (результат уже на экране).
    @MainActor func look(at surface: SurfaceKind?) {
        self.surface = surface
        orientation = CameraOrientation.image(CameraOrientation.interface)
        recent = []
        if surface == nil { glance = nil }
    }

    private func glance(_ frame: ARFrame) {
        guard let surface, !looking else { return }
        // Три соседних кадра: дрожь глубины гасится, а ждать нечего.
        guard frame.timestamp - lastLook > 0.45 || !recent.isEmpty else { return }
        recent.append(frame)
        guard recent.count >= 3 else { return }
        let frames = HouseBuildBox(value: recent)
        recent = []
        lastLook = frame.timestamp
        looking = true
        let orientation = orientation
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let made = HouseBuildBox(value: FlatnessMeter.measure(frames: frames.value, surface: surface, orientation: orientation, live: true))
            DispatchQueue.main.async {
                guard let self else { return }
                self.looking = false
                if self.surface == surface { self.glance = made.value }
            }
        }
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard collecting else { glance(frame); return }
        buffer.append(frame)
        if buffer.count >= 15 {
            collecting = false
            let frames = buffer; buffer = []
            let callback = done
            DispatchQueue.main.async { callback?(frames) }
        }
    }

    func capture(_ completion: @escaping ([ARFrame]) -> Void) {
        buffer = []; done = completion; collecting = true
        // Камера не дала 15 кадров за 5 секунд (нет разрешения, прервали) — отдаём что есть, а не «Меряем…» без конца.
        attempt += 1
        let mine = attempt
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self, self.collecting, self.attempt == mine else { return }
            self.collecting = false
            let frames = self.buffer; self.buffer = []
            completion(frames)
        }
    }

    static func configuration() -> ARWorldTrackingConfiguration {
        let c = ARWorldTrackingConfiguration()
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) { c.frameSemantics.insert(.sceneDepth) }
        return c
    }
}

struct FlatnessARView: UIViewRepresentable {
    let camera: FlatnessCamera
    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
        view.renderOptions = [.disableMotionBlur, .disableDepthOfField, .disableHDR]
        view.session.delegate = camera
        camera.session = view.session
        view.session.run(FlatnessCamera.configuration(), options: [.resetTracking, .removeExistingAnchors])
        return view
    }
    func updateUIView(_ view: ARView, context: Context) {}
    static func dismantleUIView(_ view: ARView, coordinator: ()) { view.session.pause() }
}

enum FlatnessWords {
    /// «Штукатурка: ≈ 3 мешка по 30 кг».
    static func bags(_ plaster: WallPlaster) -> String {
        String(format: "Штукатурка: ≈ %1$lld × %2$@".tr, plaster.bags, Units.weight(WallPlaster.bag / 1000))
    }
}

/// Цвета прямо на стене и подпись самого заметного места. Карта отстаёт от камеры на долю секунды — телефон держат ровно.
private struct FlatnessGlance: View {
    let result: FlatnessResult

    var body: some View {
        GeometryReader { box in
            let size = box.size, picture = result.map?.size ?? CGSize(width: 3, height: 4)
            let scale = max(size.width / max(1, picture.width), size.height / max(1, picture.height)), wide = picture.width * scale, tall = picture.height * scale
            ZStack {
                if let map = result.map { Image(uiImage: map).resizable().interpolation(.medium).frame(width: wide, height: tall).position(x: size.width / 2, y: size.height / 2) }
                ForEach(Array(result.bumps.enumerated()), id: \.offset) { _, bump in
                    let at = CGPoint(x: size.width / 2 + (bump.x - 0.5) * wide, y: size.height / 2 + (bump.y - 0.5) * tall)
                    if at.x > 40, at.x < size.width - 40, at.y > 80, at.y < size.height - 80 {
                        Text(verbatim: (bump.mm > 0 ? "горб" : "яма").tr + " " + AcceptanceUnits.text(abs(bump.mm).rounded())).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene)
                            .padding(.horizontal, 12).padding(.vertical, 7).background(Theme.photoTag, in: Capsule()).position(at)
                    }
                }
            }
            .animation(.easeOut(duration: 0.25), value: result.spanMM)
        }
        .accessibilityHidden(true)
    }
}

struct FlatnessScanView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var camera = FlatnessCamera()
    @State private var surface: SurfaceKind = .wallPaint
    @State private var measuring = false
    @State private var result: FlatnessResult?
    @State private var failed = false
    /// Комната, которую принимаем.
    let room: String
    /// Ровность и вертикаль (горизонталь) — двумя пунктами; карта отклонений — к первому.
    let onSave: ([AcceptanceCheck], UIImage) -> Void

    var body: some View {
        ZStack {
            FlatnessARView(camera: camera).ignoresSafeArea().hidesAssistantOrb()
            if result == nil, !measuring, let glance = camera.glance { FlatnessGlance(result: glance).ignoresSafeArea().allowsHitTesting(false) }
            // Прицел: какую часть кадра меряем.
            if result == nil {
                RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.85), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                    .padding(.horizontal, 50).padding(.vertical, 170).allowsHitTesting(false)
            }
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                if let result {
                    ScrollView { resultCard(result) }.frame(maxHeight: 560).scrollBounceBehavior(.basedOnSize)
                } else { controls }
            }
        }
        // Крестик всегда на месте — сверху поверх камеры и результата.
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                HStack(spacing: 8) {
                    LiveDot()
                    Text(verbatim: "Ровность стен".tr + " · " + room).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .glassSurface(in: MaketPlate(), tone: .dark)
                Spacer()
                CircleGlassButton("xmark", label: "Закрыть", tone: .dark) { dismiss() }
            }
            .padding(.horizontal, 20).padding(.top, 6)
        }
        .onAppear { camera.look(at: surface) }
        .onDisappear { camera.look(at: nil) }
        .onChange(of: surface) { _, now in camera.look(at: now) }
        .onChange(of: result == nil) { _, open in camera.look(at: open ? surface : nil) }
    }

    /// «Сейчас: горб 9 мм — ≈ 2 мешка»: ещё до замера.
    @ViewBuilder private var live: some View {
        if let glance = camera.glance {
            // «Ровно» — только в пределах нормы, как и в итоге замера; чуть больше — «На грани».
            let even = AcceptanceMeasure.ok(deviationMm: glance.spanMM, toleranceMm: surface.flatnessMM), edge = !even && glance.okFlat
            HStack(spacing: 10) {
                Image(systemName: even ? "checkmark" : "exclamationmark").font(.subheadline.weight(.semibold)).foregroundStyle(even ? Theme.onAccent : edge ? Theme.warning : Theme.danger)
                    .frame(width: 32, height: 32).background(even ? Theme.fill : edge ? Theme.warningTint : Theme.dangerTint, in: Circle()).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: even ? "Ровно".tr : edge ? "На грани".tr + " " + AcceptanceUnits.text(glance.spanMM) : "Перепад".tr + " " + AcceptanceUnits.text(glance.spanMM.rounded()))
                        .font(.headline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                    if !even, let plaster = glance.plaster { Text(verbatim: FlatnessWords.bags(plaster)).font(.subheadline).foregroundStyle(Theme.muted) }
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var cameraDenied: Bool { [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .video)) }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            live
            Picker("Поверхность", selection: $surface) { ForEach(SurfaceKind.allCases) { Text($0.title.tr).tag($0) } }.pickerStyle(.menu).tint(Theme.accent)
            Text((surface.isFloor ? "Держите телефон в 1–1,5 м прямо над полом, неподвижно одну секунду."
                  : surface == .ceiling ? "Направьте телефон прямо на потолок и держите неподвижно одну секунду."
                  : "Встаньте в 1–1,5 м прямо напротив стены и держите телефон неподвижно одну секунду.").tr)
                .font(.subheadline).foregroundStyle(Theme.muted)
            if failed {
                Text(cameraDenied ? "Нет доступа к камере — включите его в Настройках iPhone и вернитесь сюда."
                                  : "Не получилось измерить: подойдите ближе, включите свет и не двигайте телефон.")
                    .font(.subheadline).foregroundStyle(Theme.danger)
            }
            if failed, cameraDenied { MaketLink("Открыть настройки") { MaketCamera.openSettings(from: .level) } }
            PrimaryButton(title: measuring ? "Меряем… не двигайте" : "Измерить", icon: "ruler") {
                if cameraDenied { failed = true; Haptics.warning(); return }
                measuring = true; failed = false
                let orientation = CameraOrientation.image(CameraOrientation.interface)
                camera.capture { frames in
                    let r = FlatnessMeter.measure(frames: frames, surface: surface, orientation: orientation)
                    measuring = false
                    if let r { result = r; Haptics.success() } else { failed = true; Haptics.warning() }
                }
            }
            .disabled(measuring)
        }
        .padding(18).glassCard(radius: Theme.Radius.sheet).padding(12)
    }

    private func resultCard(_ r: FlatnessResult) -> some View {
        // Вердикт — как у пунктов акта и на сервере: строго |отклонение| ≤ допуск. Запас на точность лидара (±2 мм)
        // не прибавляем, а подсказываем перепроверить правилом, если превышение в пределах этой точности.
        let flat = AcceptanceMeasureKind.flatness(surface: surface.rawValue)
        let slope = AcceptanceMeasureKind.slope(surface: surface.rawValue)
        let okFlat = flat.map { AcceptanceMeasure.ok(deviationMm: r.spanMM, toleranceMm: $0.toleranceMm) } ?? r.okFlat
        let okSlope = slope.map { AcceptanceMeasure.ok(deviationMm: r.slopeMMPerM, toleranceMm: $0.toleranceMm) } ?? r.okSlope
        let ok = okFlat && okSlope
        let borderline = !ok && r.okFlat && r.okSlope
        return VStack(alignment: .leading, spacing: 10) {
            Image(uiImage: r.image).resizable().scaledToFit().frame(maxHeight: 220).clipShape(RoundedRectangle(cornerRadius: 14))
            Label((ok ? "В норме" : borderline ? "Чуть больше нормы — перепроверьте рейкой" : "Больше нормы").tr,
                  systemImage: ok ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .font(.headline).foregroundStyle(ok ? Theme.success : Theme.danger)
            ForEach(measures(r, flat: flat, slope: slope)) { check in
                Text(verbatim: (check.measureKind?.title.tr ?? "") + ": " + (check.measureText ?? "")).font(.subheadline)
            }
            if !ok, let plaster = r.plaster { plasterRow(plaster) }
            Text("Зелёный — в норме, жёлтый — на грани, красный — горб, синий — яма. Точность измерений ±2 мм: спорные места проверьте 2‑метровым правилом.")
                .font(.subheadline).foregroundStyle(Theme.muted)
            PrimaryButton(title: ok ? "Записать в приёмку" : "Записать замечанием", icon: "checkmark") {
                onSave(measures(r, flat: flat, slope: slope), r.image)
                dismiss()
            }
            MaketButton(title: "Измерить ещё раз", icon: "arrow.counterclockwise", primary: false, fill: true) { result = nil }
        }
        .foregroundStyle(Theme.ink)
        .padding(16).background(Theme.panel.opacity(0.97), in: RoundedRectangle(cornerRadius: Theme.Radius.sheet, style: .continuous))
        .shadow(color: Theme.raisedShadow, radius: 20, x: 0, y: 12)
        .padding(12)
    }

    /// Чем выровнять: мешки на измеренный кусок и дорога в калькулятор, а из него — в закупку.
    private func plasterRow(_ plaster: WallPlaster) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: FlatnessWords.bags(plaster)).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(verbatim: String(format: "слой в среднем %1$@, на измеренные %2$@".tr, AcceptanceUnits.text(plaster.layer.rounded()), Units.area(plaster.area))).font(.subheadline).foregroundStyle(Theme.muted)
            }
            MaketButton(title: "Посчитать на всю стену", icon: "function", primary: false, fill: true) {
                AssistantBus.shared.presentCalculator(.plaster, values: ["area": CalculationEngine.inputText((plaster.area * 10).rounded() / 10), "openings": "0", "thickness": CalculationEngine.inputText(plaster.layer.rounded())])
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// Замеры этого снимка: ровность и вертикаль (горизонталь).
    private func measures(_ r: FlatnessResult, flat: AcceptanceMeasureKind?, slope: AcceptanceMeasureKind?) -> [AcceptanceCheck] {
        let words = String(format: "Камера: горб %@, яма %@, площадь %@".tr, AcceptanceUnits.text(r.bumpMM), AcceptanceUnits.text(r.dipMM), Units.area(r.areaM2))
        var checks: [AcceptanceCheck] = []
        if let flat { checks.append(.measured(flat, room: room, deviationMm: r.spanMM, detail: words, lidar: true)) }
        if let slope { checks.append(.measured(slope, room: room, deviationMm: r.slopeMMPerM, detail: "Измерено камерой iPhone".tr, lidar: true)) }
        return checks
    }
}

// MARK: Дефекты по фото

enum DefectFinder {
    static func find(_ image: UIImage, room: String) async throws -> DefectReading { try await find([image], room: room) }

    /// До четырёх снимков одной стены — один запрос по цене одного фото.
    static func find(_ images: [UIImage], room: String) async throws -> DefectReading {
        guard let base = AIServerConfig.baseURL else { throw ClaudeError.api("Проверка по фото работает через сервер приложения.") }
        let schema: [String: Any] = (try? JSONSerialization.jsonObject(with: Data(#"""
        {"type":"object","properties":{"summary":{"type":"string"},
          "defects":{"type":"array","items":{"type":"object","properties":{
            "title":{"type":"string"},"severity":{"type":"string","enum":["критично","существенно","косметика"]},
            "norm":{"type":"string"},"fix":{"type":"string"},"x":{"type":"number"},"y":{"type":"number"},"w":{"type":"number"},"h":{"type":"number"},
            "photo":{"type":"integer"}},"required":["title","severity"]}}},
          "required":["defects"]}
        """#.utf8))) as? [String: Any] ?? [:]
        let system = """
        Ты — инженер технадзора на приёмке ремонта или квартиры в новостройке. Найди на фото видимые дефекты:
        неровные и разной ширины швы плитки, перепад между плитками, сколы, трещины, отслоения, пузыри, пятна, подтёки краски,
        щели у плинтуса и наличников, царапины и сколы на окнах и дверях, перекос дверей, следы протечек, плесень.
        Для каждого: короткое название, серьёзность, норма (СП 71.13330.2017, ГОСТ 30674 окна, ГОСТ 475 двери — пункт, если уверен),
        как исправить, номер фото photo с 0, центр дефекта на этом фото x,y от 0 до 1000 и размер рамки вокруг него w,h в тех же единицах.
        Один дефект на соседних фото — один раз. Пустоту под плиткой на фото не видно — о ней не пиши. Не выдумывай: нет дефектов — пустой список. summary — одним предложением.
        """
        let data = try await ServerAIClient(base: base).structured(system: system, turns: Self.turns(images, room),
                                                                   toolName: "defects", toolDescription: "Дефекты на фото", schema: schema, maxTokens: 4000)
        return try JSONDecoder().decode(DefectReading.self, from: data)
    }

    private static func turns(_ images: [UIImage], _ room: String) -> [ClaudeTurn] {
        guard images.count > 1 else { return [ClaudeTurn(role: .user, text: "Помещение: \(room). Найди дефекты.", image: images.first)] }
        let sent = Array(images.prefix(4))
        return sent.enumerated().map { index, image in
            ClaudeTurn(role: .user, text: index == sent.count - 1 ? "Помещение: \(room). Фото \(index). Найди дефекты на всех фото." : "Фото \(index).", image: image)
        }
    }

    /// Фото с номерами дефектов.
    static func marked(_ image: UIImage, _ defects: [DefectReading.Defect]) -> UIImage {
        // Масштаб 1: фото 4032×3024 — столько же пикселей, а не ×3 экрана (~440 МБ).
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
            image.draw(at: .zero)
            let r = max(18, image.size.width / 40)
            for (i, d) in defects.enumerated() {
                guard let x = d.x, let y = d.y else { continue }
                var p = CGPoint(x: x / 1000 * image.size.width, y: y / 1000 * image.size.height)
                // Цифра читается на любом фото: критично — белая на красном, существенно — чёрная на жёлтом, мелочь — белая на графите.
                let major = d.severity == "существенно"
                let color: UIColor = d.severity == "критично" ? UIColor(Theme.Day.danger) : major ? Brand.markFill : Brand.markInk
                // Рамка вокруг места, чтобы сразу видеть, о чём речь; номер — в её углу.
                if let w = d.w, let h = d.h, w > 0, h > 0 {
                    let box = CGRect(x: (x - w / 2) / 1000 * image.size.width, y: (y - h / 2) / 1000 * image.size.height, width: w / 1000 * image.size.width, height: h / 1000 * image.size.height)
                        .insetBy(dx: -r * 0.4, dy: -r * 0.4).intersection(CGRect(origin: .zero, size: image.size))
                    let frame = UIBezierPath(roundedRect: box, cornerRadius: r / 2)
                    frame.lineWidth = r / 4
                    (d.severity == "существенно" ? Brand.markFill : UIColor(Theme.Day.danger)).setStroke()
                    frame.stroke()
                    p = CGPoint(x: min(max(box.minX, r), image.size.width - r), y: min(max(box.minY, r), image.size.height - r))
                }
                color.setStroke(); color.withAlphaComponent(0.85).setFill()
                let circle = UIBezierPath(ovalIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
                circle.lineWidth = r / 5; circle.fill()
                let text = "\(i + 1)" as NSString
                let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: r), .foregroundColor: major ? Brand.markInk : UIColor.white]
                let s = text.size(withAttributes: attrs)
                text.draw(at: CGPoint(x: p.x - s.width / 2, y: p.y - s.height / 2), withAttributes: attrs)
            }
        }
    }
}

// MARK: - Ручной замер: рейка, уровень, щуп

/// Вид проверки, отклонение в мм (или дюймах при «ft»), допуск подставляется из СП — пункт в акт.
struct ManualMeasureSheet: View {
    @Environment(\.dismiss) private var dismiss
    let room: String
    let onSave: (AcceptanceCheck) -> Void
    @State private var kind: AcceptanceMeasureKind = .flatnessWallPaint
    @State private var value = ""

    private var deviation: Double? { AcceptanceMeasure.parse(value, perMeter: kind.perMeter, imperial: Units.imperial) }

    var body: some View {
        MaketForm {
            // Длинные названия видов не обрезаются: список целиком, без подписи в строке.
            Section("Что меряем") {
                Picker("Что меряем", selection: $kind) { ForEach(AcceptanceMeasureKind.allCases) { Text($0.title.tr).tag($0) } }
                    .labelsHidden().pickerStyle(.inline)
            }
            Section {
                HStack {
                    TextField(kind.perMeter ? (Units.imperial ? "Отклонение на 1 фут" : "Отклонение на 1 м")
                              : kind == .tileJoint ? "Отклонение от проектной ширины" : "Отклонение (просвет)", text: $value).keyboardType(.decimalPad)
                    Text(AcceptanceUnits.unit(perMeter: kind.perMeter)).foregroundStyle(Theme.muted)
                }
                LabeledContent("Норма, до", value: AcceptanceUnits.text(kind.toleranceMm, perMeter: kind.perMeter))
                if let deviation {
                    let ok = AcceptanceMeasure.ok(deviationMm: deviation, toleranceMm: kind.toleranceMm)
                    Label {
                        Text(ok ? "В норме" : "Больше нормы").foregroundStyle(Theme.ink)
                    } icon: {
                        Image(systemName: ok ? "checkmark.seal.fill" : "exclamationmark.triangle.fill").foregroundStyle(ok ? Theme.success : Theme.danger)
                    }
                } else if !value.isEmpty {
                    Label {
                        Text(Units.imperial ? "Введите число, например 0.1" : "Введите число, например 2,5").font(.footnote).foregroundStyle(Theme.ink)
                    } icon: { Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Theme.danger) }
                }
            } footer: {
                Text(String(format: "Чем мерить: %@. %@".tr, kind.tool.tr, kind.norm.tr) + " " + AcceptanceMeasureKind.normNote.tr)
            }
        }
        .maketPinned {
            PrimaryButton(title: "Записать", icon: "checkmark") { save() }.disabled(deviation == nil)
            if deviation == nil { MaketDisabledReason("Впишите, сколько намерили") }
        }
        .pageTitle("Вписать замер".tr)
        .windowBar("Отмена") { dismiss() }
        .holdsScreen(!value.isEmpty)
    }

    private func save() {
        guard let deviation else { return }
        onSave(.measured(kind, room: room, deviationMm: deviation))
        dismiss()
    }
}
