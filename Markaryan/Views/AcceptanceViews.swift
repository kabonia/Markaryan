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

struct AcceptanceCheck: Codable, Identifiable {
    enum Kind: String, Codable { case flatness, defect }
    var id = UUID()
    var kind: Kind
    var room: String
    var title: String
    var detail: String
    var norm: String
    var ok: Bool
    var imageFile: String?
    var date = Date()
    var fixed = false
    /// Замер в мм: вид проверки (`AcceptanceMeasureKind.rawValue`), отклонение и допуск. У старых записей и фото-дефектов — nil.
    var measure: String? = nil
    var deviationMm: Double? = nil
    var toleranceMm: Double? = nil
    /// Замер лидаром iPhone (точность ±2 мм); ручные замеры рейкой, уровнем, щупом — nil.
    var lidar: Bool? = nil
}

extension AcceptanceCheck {
    var measureKind: AcceptanceMeasureKind? { measure.flatMap(AcceptanceMeasureKind.init(rawValue:)) }

    /// Пункт для рейтинга подрядчика: замер числами или неисправленное замечание по фото. Исправленное не отправляется
    /// (так и написано в «Что уйдёт»), остальное тоже.
    var item: AcceptanceItem? {
        guard !fixed else { return nil }
        if let measure, let deviationMm, let toleranceMm { return AcceptanceItem(kind: measure, deviationMm: deviationMm, toleranceMm: toleranceMm) }
        if kind == .defect && !ok { return AcceptanceItem(kind: AcceptanceItem.defectKind) }
        return nil
    }

    /// «Отклонение 3,5 мм · допуск 2 мм» в мм или дюймах — как выбрано в «м / ft».
    var measureText: String? {
        guard let deviationMm, let toleranceMm else { return nil }
        let per = measureKind?.perMeter ?? false
        return String(format: "Отклонение %@ · допуск %@".tr, AcceptanceUnits.text(deviationMm, perMeter: per), AcceptanceUnits.text(toleranceMm, perMeter: per))
    }

    /// Замер в акт: вид проверки, комната, отклонение против допуска.
    static func measured(_ kind: AcceptanceMeasureKind, room: String, deviationMm: Double, detail: String? = nil, lidar: Bool = false) -> AcceptanceCheck {
        let ok = AcceptanceMeasure.ok(deviationMm: deviationMm, toleranceMm: kind.toleranceMm)
        return AcceptanceCheck(kind: .flatness, room: room, title: "\(kind.title.tr): \(ok ? "в норме".tr : "отклонение".tr)",
                               detail: detail ?? String(format: "Замер: %@".tr, kind.tool.tr), norm: kind.norm, ok: ok,
                               measure: kind.rawValue, deviationMm: deviationMm, toleranceMm: kind.toleranceMm, lidar: lidar ? true : nil)
    }
}

/// Мм или дюймы — по переключателю «м / ft» (Units.imperial), числа — как у Units.length.
enum AcceptanceUnits {
    static var locale: Locale { AppLanguage.isRussian ? Locale(identifier: "ru_RU") : .current }
    static func text(_ mm: Double, perMeter: Bool = false) -> String {
        AcceptanceMeasure.format(mm: mm, perMeter: perMeter, imperial: Units.imperial, locale: locale, mmLabel: "мм".tr, perMeterLabel: "мм/м".tr)
    }
    static func unit(perMeter: Bool) -> String { Units.imperial ? (perMeter ? "″/ft" : "″") : (perMeter ? "мм/м".tr : "мм".tr) }
}

/// Проверки по объекту: в телефоне (JSON + картинки).
@MainActor final class AcceptanceStore: ObservableObject {
    static let shared = AcceptanceStore()
    @Published private(set) var checks: [AcceptanceCheck] = []
    private var objectKey = ""

    private var folder: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let url = base.appendingPathComponent("Acceptance", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func load(object: UUID?) {
        objectKey = object?.uuidString ?? "loose"
        if let data = UserDefaults.standard.data(forKey: "acceptance.\(objectKey)"), let list = try? JSONDecoder().decode([AcceptanceCheck].self, from: data) {
            checks = list.map { var c = $0; c.norm = Self.plainNorm(c.norm); return c }
        } else { checks = [] }
    }

    /// Старые замеры лидаром хранили норму с номером таблицы СП — номера таблиц не пишем: такие подписи заменяем
    /// ориентиром того же вида проверки (он переведён), остальные тексты не трогаем.
    static func plainNorm(_ norm: String) -> String {
        let old: [String: AcceptanceMeasureKind] = [
            "СП 71.13330.2017, табл. 7.5 — высококачественная штукатурка: неровности до 2 мм, вертикаль до 1 мм на 1 м": .flatnessWallPaint,
            "СП 71.13330.2017, табл. 7.4/7.5 — основание под плитку: неровности до 3 мм на 2 м": .flatnessWallTile,
            "СП 71.13330.2017, табл. 8.5 — просвет под 2‑метровой рейкой до 2 мм (ламинат, паркет, линолеум)": .flatnessFloorLaminate,
            "СП 71.13330.2017, табл. 8.5 — просвет под 2‑метровой рейкой до 4 мм (плитка)": .flatnessFloorTile,
            "СП 71.13330.2017, табл. 7.5 — неровности до 2 мм, горизонталь до 1 мм на 1 м": .flatnessCeiling,
        ]
        if let kind = old[norm] { return kind.norm }
        guard norm.hasPrefix("СП 71.13330.2017, табл."), let dash = norm.range(of: " — ") else { return norm }
        return "ориентир по СП 71.13330.2017: " + norm[dash.upperBound...]
    }
    private func save() { if let data = try? JSONEncoder().encode(checks) { UserDefaults.standard.set(data, forKey: "acceptance.\(objectKey)") } }

    func add(_ check: AcceptanceCheck, image: UIImage?) {
        var c = check
        if let image, let folder, let data = image.jpegData(compressionQuality: 0.82) {
            let name = "\(c.id.uuidString).jpg"
            // Фото квартиры — зашифрованы, пока телефон не разблокирован после включения.
            try? data.write(to: folder.appendingPathComponent(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            c.imageFile = name
        }
        checks.insert(c, at: 0)
        save()
    }
    func toggleFixed(_ id: UUID) { if let i = checks.firstIndex(where: { $0.id == id }) { checks[i].fixed.toggle(); save() } }
    func remove(_ id: UUID) {
        if let file = checks.first(where: { $0.id == id })?.imageFile, let folder { try? FileManager.default.removeItem(at: folder.appendingPathComponent(file)) }
        checks.removeAll { $0.id == id }
        save()
    }
    func image(_ check: AcceptanceCheck) -> UIImage? {
        guard let file = check.imageFile, let folder else { return nil }
        return UIImage(contentsOfFile: folder.appendingPathComponent(file).path)
    }
}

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
}

enum FlatnessMeter {
    /// Несколько кадров глубины подряд (телефон неподвижен) → средняя глубина → плоскость → отклонения и карта.
    static func measure(frames: [ARFrame], surface: SurfaceKind, orientation: UIImage.Orientation = .right) -> FlatnessResult? {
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
        let image = heatmap(frame: last, residual: residual, w: w, h: h, tolerance: tol, orientation: orientation)
        return FlatnessResult(spanMM: span, bumpMM: p95, dipMM: -p5, slopeMMPerM: slope, areaM2: widthM * heightM, distance: meanZ,
                              image: image, okFlat: span <= surface.flatnessMM + 1, okSlope: slope <= surface.slopeMMPerM * 1.5)
    }

    /// Кадр камеры + полупрозрачная карта: зелёный — в норме, жёлтый — на грани, красный — горб, синий — яма.
    private static func heatmap(frame: ARFrame, residual: [Float], w: Int, h: Int, tolerance: Float, orientation: UIImage.Orientation) -> UIImage {
        let ci = CIImage(cvPixelBuffer: frame.capturedImage)
        let context = CIContext()
        let size = CGSize(width: 1280, height: 960)
        let scaled = ci.transformed(by: CGAffineTransform(scaleX: size.width / ci.extent.width, y: size.height / ci.extent.height))
        let camera = context.createCGImage(scaled, from: CGRect(origin: .zero, size: size))
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        for i in 0..<(w * h) {
            let r = residual[i]
            guard !r.isNaN else { continue }
            let a = abs(r)
            let color: (UInt8, UInt8, UInt8) = a <= tolerance ? (40, 190, 90) : a <= tolerance * 2 ? (240, 200, 40) : (r > 0 ? (230, 60, 50) : (60, 110, 230))
            pixels[i * 4] = color.0; pixels[i * 4 + 1] = color.1; pixels[i * 4 + 2] = color.2; pixels[i * 4 + 3] = 120
        }
        let overlay: CGImage? = pixels.withUnsafeMutableBytes { raw in
            CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        }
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

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard collecting else { return }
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

struct FlatnessScanView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var camera = FlatnessCamera()
    @State private var surface: SurfaceKind = .wallPaint
    @State private var room = "Комната".tr
    @State private var measuring = false
    @State private var result: FlatnessResult?
    @State private var failed = false
    /// Ровность и вертикаль (горизонталь) — двумя пунктами; карта отклонений — к первому.
    let onSave: ([AcceptanceCheck], UIImage) -> Void

    var body: some View {
        ZStack {
            FlatnessARView(camera: camera).ignoresSafeArea().hidesAssistantOrb()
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
                    Text("Ровность лидаром").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .glassSurface(in: MaketPlate(), tone: .dark)
                Spacer()
                CircleGlassButton("xmark", label: "Закрыть", tone: .dark) { dismiss() }
            }
            .padding(.horizontal, 20).padding(.top, 6)
        }
    }

    private var cameraDenied: Bool { [.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .video)) }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Поверхность", selection: $surface) { ForEach(SurfaceKind.allCases) { Text($0.title.tr).tag($0) } }.pickerStyle(.menu).tint(Theme.accent)
            TextField("Комната, например «Кухня»", text: $room).foregroundStyle(Theme.ink).padding(12).fieldSurface(14)
            Text("Встаньте в 1–1,5 м, направьте телефон прямо на \(surface.isFloor ? "пол" : surface == .ceiling ? "потолок" : "стену"), держите неподвижно 1 секунду.")
                .font(.footnote).foregroundStyle(Theme.muted)
            if failed {
                Text(cameraDenied ? "Нет доступа к камере — включите его в Настройках iPhone и вернитесь сюда."
                                  : "Не хватило точек глубины: подойдите ближе, включите свет, не двигайте телефон.")
                    .font(.footnote).foregroundStyle(Theme.danger)
            }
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
            Label((ok ? "В норме" : borderline ? "Чуть больше допуска — перепроверьте правилом" : "Есть отклонения от нормы").tr,
                  systemImage: ok ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .font(.headline).foregroundStyle(ok ? Theme.success : Theme.danger)
            Text("Неровность (просвет): \(fmt(r.spanMM)) мм при норме до \(fmt(surface.flatnessMM)) мм · горб \(fmt(r.bumpMM)) мм, яма \(fmt(r.dipMM)) мм")
                .font(.footnote)
            Text("\(surface.isWall ? "От вертикали" : "Уклон"): \(fmt(r.slopeMMPerM)) мм на 1 м при норме до \(fmt(surface.slopeMMPerM)) мм · площадь ≈ \(fmt(r.areaM2)) м²")
                .font(.footnote)
            Text("Зелёный — в норме, жёлтый — на грани, красный — горб, синий — яма. Точность измерений ±2 мм: спорные места проверьте 2‑метровым правилом.")
                .font(.footnote).foregroundStyle(Theme.muted)
            HStack(spacing: 10) {
                Button { result = nil } label: { SecondaryActionLabel(title: "Ещё раз", icon: "arrow.counterclockwise") }
                Button {
                    let lidar = String(format: "Лидар: горб %@, яма %@, площадь %@".tr, AcceptanceUnits.text(r.bumpMM), AcceptanceUnits.text(r.dipMM), Units.area(r.areaM2))
                    var checks: [AcceptanceCheck] = []
                    if let flat {
                        checks.append(.measured(flat, room: room, deviationMm: r.spanMM, detail: lidar, lidar: true))
                    }
                    if let slope {
                        checks.append(.measured(slope, room: room, deviationMm: r.slopeMMPerM, detail: "Лидар iPhone".tr, lidar: true))
                    }
                    onSave(checks, r.image); dismiss()
                } label: { SecondaryActionLabel(title: "В акт", icon: "doc.badge.plus") }
            }
            .buttonStyle(PremiumPressStyle())
        }
        .foregroundStyle(Theme.ink)
        .padding(16).background(Theme.panel.opacity(0.97), in: RoundedRectangle(cornerRadius: Theme.Radius.sheet, style: .continuous))
        .shadow(color: Theme.raisedShadow, radius: 20, x: 0, y: 12)
        .padding(12)
    }

    private func fmt(_ v: Double) -> String { ParcelRules.format(v, digits: 1) }
}

// MARK: Дефекты по фото

struct DefectReading: Codable {
    struct Defect: Codable, Hashable { var title: String; var severity: String; var norm: String?; var fix: String?; var x: Double?; var y: Double? }
    var defects: [Defect]
    var summary: String?
}

enum DefectFinder {
    static func find(_ image: UIImage, room: String) async throws -> DefectReading {
        guard let base = AIServerConfig.baseURL else { throw ClaudeError.api("Поиск дефектов работает через сервер приложения.") }
        let schema: [String: Any] = (try? JSONSerialization.jsonObject(with: Data(#"""
        {"type":"object","properties":{"summary":{"type":"string"},
          "defects":{"type":"array","items":{"type":"object","properties":{
            "title":{"type":"string"},"severity":{"type":"string","enum":["критично","существенно","косметика"]},
            "norm":{"type":"string"},"fix":{"type":"string"},"x":{"type":"number"},"y":{"type":"number"}},"required":["title","severity"]}}},
          "required":["defects"]}
        """#.utf8))) as? [String: Any] ?? [:]
        let system = """
        Ты — инженер технадзора на приёмке ремонта или квартиры в новостройке. Найди на фото видимые дефекты:
        неровные и разной ширины швы плитки, перепад между плитками, сколы, трещины, отслоения, пузыри, пятна, подтёки краски,
        щели у плинтуса и наличников, царапины и сколы на окнах и дверях, перекос дверей, следы протечек, плесень.
        Для каждого: короткое название, серьёзность, норма (СП 71.13330.2017, ГОСТ 30674 окна, ГОСТ 475 двери — пункт, если уверен),
        как исправить, и точка на фото x,y от 0 до 1000. Не выдумывай: нет дефектов — пустой список. summary — одним предложением.
        """
        let data = try await ServerAIClient(base: base).structured(system: system, turns: [ClaudeTurn(role: .user, text: "Помещение: \(room). Найди дефекты.", image: image)],
                                                                   toolName: "defects", toolDescription: "Дефекты на фото", schema: schema, maxTokens: 4000)
        return try JSONDecoder().decode(DefectReading.self, from: data)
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
                let p = CGPoint(x: x / 1000 * image.size.width, y: y / 1000 * image.size.height)
                // Цифра читается на любом фото: критично — белая на красном, существенно — чёрная на жёлтом, мелочь — белая на графите.
                let major = d.severity == "существенно"
                let color: UIColor = d.severity == "критично" ? UIColor(Theme.Day.danger) : major ? Brand.markFill : Brand.markInk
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

// MARK: Экран приёмки

struct AcceptanceView: View {
    @EnvironmentObject private var store: AppStore
    @StateObject private var acceptance = AcceptanceStore.shared
    @State private var scanning = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var photo: UIImage?
    @State private var room = "Комната".tr
    @State private var finding = false
    @State private var error: String?
    @State private var act: SharedFile?
    /// Фото, на котором поиск дефектов не удался (нет связи, кредитов, согласия): «Повторить» — без новой съёмки.
    @State private var retryPhoto: UIImage?
    @State private var manual = false

    private var problems: [AcceptanceCheck] { acceptance.checks.filter { !$0.ok && !$0.fixed } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                hero
                StepsBar(steps: ["Замер или фото", "Дефекты", "Акт"], current: acceptance.checks.isEmpty ? 0 : (problems.isEmpty ? 2 : 1),
                         hint: acceptance.checks.isEmpty ? "померьте ровность лидаром или снимите фото — ИИ найдёт дефекты" : (problems.isEmpty ? "всё исправлено — отправьте акт" : "отметьте исправленное — затем сформируйте акт"))
                if finding { HStack(spacing: 10) { ProgressView(); Text("Ищем дефекты…").foregroundStyle(Theme.muted) }.frame(maxWidth: .infinity) }
                if let error { Label(error.tr, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.danger) }
                if let retryPhoto, !finding {
                    Button { Task { await findDefects(retryPhoto) } } label: { SecondaryActionLabel(title: "Искать на этом фото ещё раз", icon: "arrow.clockwise") }
                        .buttonStyle(PremiumPressStyle())
                }
                // Пусто — сразу способы проверки; есть пункты — сначала итог и «Что дальше», добавить ещё — ниже.
                if acceptance.checks.isEmpty { tools } else { summary; checksList; actions; tools }
                // Подробная инструкция — второстепенное: под инструментами, а не между шагом и кнопками.
                FeatureGuideCard(.acceptance)
            }
            .padding(20)
            .readableWidth()
        }
        .screenBackground(mesh: false)
        .navigationTitle("Приёмка").navigationBarTitleDisplayMode(.inline).featureIntro(.acceptance)
        .onAppear { acceptance.load(object: store.inObject ? store.activeProjectID : nil) }
        .fullScreenCover(isPresented: $scanning) {
            FlatnessScanView { checks, image in
                // Новые — сверху: сначала второй пункт, затем первый с картой, чтобы ровность шла первой.
                for (i, check) in checks.enumerated().reversed() { acceptance.add(check, image: i == 0 ? image : nil) }
            }
        }
        .fullScreenCover(isPresented: $showCamera) { CameraCaptureView(image: $photo).ignoresSafeArea() }
        .onChange(of: pickerItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) { photo = image }
                else { error = "Не удалось открыть фото. Выберите другое." }
                pickerItem = nil
            }
        }
        .onChange(of: photo) { _, image in if let image { Task { await findDefects(image) } } }
        .sheet(item: $act) { file in ActivityShareSheet(items: [file.url]) }
        .sheet(isPresented: $manual) {
            NavigationStack { ManualMeasureSheet(room: room) { acceptance.add($0, image: nil) } }.presentationDetents([.medium, .large])
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: -10) {
                GradientIconTile("ruler.fill", palette: .blue, size: 46)
                GradientIconTile("camera.fill", palette: .amber, size: 46)
                GradientIconTile("checkmark.seal.fill", palette: .green, size: 46)
            }
            .padding(.bottom, 4)
            Text("Приёмка без приёмщика").font(.footnote.weight(.bold)).foregroundStyle(Theme.goldLight)
            Text("Проверьте ремонт или новостройку сами").font(.system(.title2, design: .default, weight: .heavy)).tracking(-0.5).foregroundStyle(.white)
            Text("iPhone Pro меряет ровность стен и пола по нормам СП и рисует карту отклонений. ИИ находит дефекты на фото. В конце — акт осмотра с фото и нормами для застройщика или бригады.")
                .font(.footnote).foregroundStyle(.white.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.heroGradient, in: RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous).strokeBorder(Theme.goldHairline, lineWidth: 0.8))
        .shadow(color: Theme.raisedShadow, radius: 20, x: 0, y: 12)
    }

    /// «Что сделать сейчас»: комната и способы проверки строками — у каждого пояснение и цена.
    private var tools: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text((acceptance.checks.isEmpty ? "С чего начать" : "Добавить проверку").tr)
                .font(.title3.weight(.heavy)).tracking(-0.4).foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 6) {
                Text("1. Какую комнату проверяете").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                TextField("Комната, например «Ванная»", text: $room).foregroundStyle(Theme.ink).padding(14).softCard(radius: 16)
            }
            Text("2. Чем проверить").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
            MaketActionGroup {
                MaketActionRow(symbol: "ruler.fill", title: "Ровность стен и пола",
                               detail: "iPhone Pro рисует карту горбов и ям в мм против нормы",
                               value: HouseScanRecorder.hasLiDAR ? "бесплатно" : nil, valueKind: .success,
                               disabledReason: HouseScanRecorder.hasLiDAR ? nil : "Нужен iPhone Pro с датчиком глубины — на этом iPhone меряйте рейкой или снимайте дефекты",
                               palette: .blue, separator: true) { scanning = true }
                MaketActionRow(symbol: "level.fill", title: "Замер рейкой или уровнем",
                               detail: "впишите отклонение — сравним с допуском СП",
                               value: "бесплатно", valueKind: .success, palette: .teal, separator: true) { manual = true }
                MaketActionRow(symbol: "camera.fill", title: "Снять дефект",
                               detail: "ИИ отметит на фото трещины, сколы, щели", priceKind: "vision",
                               palette: .amber, separator: true) { showCamera = true }
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    MaketActionRowLabel(symbol: "photo", title: "Дефект с готового фото",
                                        detail: "выберите снимок из галереи", priceKind: "vision", palette: .orange)
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
            }
        }
    }

    private var summary: some View {
        let ok = acceptance.checks.filter(\.ok).count
        return HStack {
            PlanStat(value: "\(acceptance.checks.count)", title: "Проверок")
            PlanStat(value: "\(problems.count)", title: "Замечаний")
            PlanStat(value: "\(ok)", title: "В норме")
        }
    }

    private var checksList: some View {
        ForEach(acceptance.checks) { check in
            HStack(alignment: .top, spacing: 12) {
                if let image = acceptance.image(check) {
                    Image(uiImage: image).resizable().scaledToFill().frame(width: 78, height: 78).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Image(systemName: check.ok ? "checkmark.circle.fill" : check.fixed ? "checkmark.circle" : "exclamationmark.circle.fill")
                            .foregroundStyle(check.ok ? Theme.success : check.fixed ? Theme.muted : Theme.danger)
                        Text(check.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).strikethrough(check.fixed)
                    }
                    if let measure = check.measureText {
                        // Статус — значком в заголовке; текст замера — контрастным цветом.
                        Text(measure).font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                    }
                    Text("\(check.room) · \(check.detail)").font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    Text(check.norm.tr).font(.footnote).foregroundStyle(Theme.gold).lineLimit(2)
                    checkActions(check).padding(.top, 4)
                }
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .softCard(radius: 20)
            .contextMenu {
                if !check.ok { Button { acceptance.toggleFixed(check.id) } label: { Label(check.fixed ? "Не исправлено" : "Исправлено", systemImage: "checkmark") } }
                Button(role: .destructive) { acceptance.remove(check.id) } label: { Label("Удалить", systemImage: "trash") }
            }
        }
    }

    /// Видимые действия пункта вместо долгого нажатия: «Исправлено» (для замечания) и «Удалить».
    private func checkActions(_ check: AcceptanceCheck) -> some View {
        HStack(spacing: 6) {
            if !check.ok {
                Button { Haptics.tap(); acceptance.toggleFixed(check.id) } label: {
                    Label((check.fixed ? "Не исправлено" : "Исправлено").tr, systemImage: check.fixed ? "arrow.uturn.backward" : "checkmark")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 32)
                        .background(Theme.accentTint, in: MaketPlate())
                        .contentShape(MaketPlate())
                }
                .buttonStyle(PressScaleStyle(scale: 0.95))
                .tapArea(6, .vertical)
            }
            Button(role: .destructive) { Haptics.tap(); acceptance.remove(check.id) } label: {
                Image(systemName: "trash")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.danger)
                    .frame(width: 32, height: 32)
                    .background(Theme.dangerTint, in: MaketPlate())
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle(scale: 0.95))
            .tapArea(6)
            .accessibilityLabel("Удалить")
        }
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Что дальше").font(.title3.weight(.heavy)).tracking(-0.4).foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            PrimaryButton(title: "Акт осмотра (PDF)", icon: "doc.richtext") { if let url = AcceptanceAct.pdf(checks: acceptance.checks, store: store, images: acceptance.image) { error = nil; act = SharedFile(url: url); Haptics.success() } else { error = "Не удалось сохранить акт. Проверьте, есть ли место на iPhone."; Haptics.warning() } }
            Text("Бесплатно. Фото, миллиметры и пункты норм — отправьте застройщику или бригаде.")
                .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            if !problems.isEmpty {
                // Добавлены все нынешние замечания; появилось новое — кнопка снова работает и добавит только его.
                let waiting = problems.filter { c in !store.projectTasks.contains { $0.title == Self.taskTitle(c) } }
                let tasksAdded = waiting.isEmpty
                MaketActionGroup {
                    MaketActionRow(symbol: tasksAdded ? "checkmark" : "checklist",
                                   title: tasksAdded ? "Замечания в задачах объекта" : "Замечания → задачи бригаде",
                                   detail: tasksAdded ? "бригада увидит их во вкладке «Работы»" : "каждое замечание станет задачей с замером и нормой",
                                   enabled: !tasksAdded, palette: .green, chevron: false) {
                        for c in waiting {
                            let notes = [c.measureText, c.detail, c.norm.tr].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
                            store.projectTasks.insert(ProjectTask(title: Self.taskTitle(c), notes: notes), at: 0)
                        }
                        Haptics.success()
                    }
                }
            }
            Text("Акт — техническое заключение собственника, не замена экспертизы.").font(.footnote).foregroundStyle(Theme.muted)
        }
    }

    private static func taskTitle(_ c: AcceptanceCheck) -> String { String(format: "Устранить: %@ (%@)".tr, c.title.tr, c.room.tr) }

    private func findDefects(_ image: UIImage) async {
        finding = true; error = nil; retryPhoto = nil
        defer { finding = false; photo = nil }
        do {
            let reading = try await DefectFinder.find(image, room: room)
            if reading.defects.isEmpty {
                acceptance.add(AcceptanceCheck(kind: .defect, room: room, title: "Дефектов не видно", detail: reading.summary ?? "По фото замечаний нет", norm: "Визуальный осмотр", ok: true), image: image)
            } else {
                let marked = DefectFinder.marked(image, reading.defects)
                for (i, d) in reading.defects.enumerated() {
                    acceptance.add(AcceptanceCheck(kind: .defect, room: room, title: "\(i + 1). \(d.title)", detail: d.severity.tr + (d.fix.map { " · " + String(format: "исправить: %@".tr, $0) } ?? ""), norm: d.norm ?? "Визуальный осмотр", ok: false), image: i == 0 ? marked : nil)
                }
            }
            Haptics.success()
        } catch {
            self.error = error.localizedDescription
            retryPhoto = image
        }
    }
}

// MARK: Акт осмотра

@MainActor enum AcceptanceAct {
    static func pdf(checks: [AcceptanceCheck], store: AppStore, images: (AcceptanceCheck) -> UIImage?) -> URL? {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842), m: CGFloat = 40
        let ink = Brand.markInk, muted = UIColor(Theme.Day.muted), danger = UIColor(Theme.Day.danger)
        let data = UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
            var y: CGFloat = 0
            func newPage() { ctx.beginPage(); y = m }
            func text(_ s: String, _ font: UIFont, _ color: UIColor = ink, gap: CGFloat = 4) {
                let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
                let rect = (s as NSString).boundingRect(with: CGSize(width: page.width - 2 * m, height: 2000), options: .usesLineFragmentOrigin, attributes: attrs, context: nil)
                if y + rect.height > page.height - m { newPage() }
                (s as NSString).draw(in: CGRect(x: m, y: y, width: page.width - 2 * m, height: rect.height + 2), withAttributes: attrs)
                y += rect.height + gap
            }
            newPage()
            text("Акт осмотра".tr, .boldSystemFont(ofSize: 20))
            text([store.inObject ? store.projectDisplayName : "", store.passport.address, Date().formatted(date: .long, time: .shortened)].filter { !$0.isEmpty }.joined(separator: " · "), .systemFont(ofSize: 11), muted, gap: 12)
            let problems = checks.filter { !$0.ok && !$0.fixed }
            text(String(format: "Проверок: %lld. Замечаний: %lld. В норме: %lld.".tr, checks.count, problems.count, checks.filter(\.ok).count), .systemFont(ofSize: 11), gap: 14)
            for (i, c) in checks.enumerated() {
                text("\(i + 1). \(c.room.tr): \(c.title.tr) — " + (c.ok ? "в норме" : c.fixed ? "исправлено" : "Замечание").tr, .boldSystemFont(ofSize: 11.5), c.ok ? ink : danger)
                if let measure = c.measureText { text(measure, .boldSystemFont(ofSize: 10.5), c.ok ? ink : danger) }
                text(c.detail.tr, .systemFont(ofSize: 10.5))
                text(String(format: "Норма (справочно): %@".tr, c.norm.tr), .italicSystemFont(ofSize: 9.5), muted)
                if let image = images(c) {
                    let w = min(300, page.width - 2 * m), h = w * image.size.height / max(1, image.size.width)
                    if y + h > page.height - m { newPage() }
                    image.draw(in: CGRect(x: m, y: y, width: w, height: h)); y += h + 10
                }
                y += 6
            }
            y += 10
            if !problems.isEmpty { text(String(format: "Требуется устранить замечания № %@ до подписания акта приёма‑передачи или оплаты этапа.".tr, checks.enumerated().filter { !$0.element.ok && !$0.element.fixed }.map { "\($0.offset + 1)" }.joined(separator: ", ")), .boldSystemFont(ofSize: 11)) }
            // Откуда числа: лидар (и старые замеры ровности — они все лидаром) или ручные замеры рейкой, уровнем, щупом.
            let byLidar = checks.contains { $0.lidar == true || ($0.kind == .flatness && $0.measure == nil) }
            let byHand = checks.contains { $0.measure != nil && $0.lidar != true }
            let source = [byLidar ? "Измерения ровности выполнены лидаром iPhone (точность ±2 мм) с усреднением; спорные места рекомендуется подтвердить 2‑метровым правилом.".tr : nil,
                          byHand ? "Ручные замеры — рейкой, уровнем или щупом, как указано в пункте.".tr : nil].compactMap { $0 }.joined(separator: " ")
            text((source.isEmpty ? "" : source + " ") + "Пункты СП и ГОСТ приведены справочно: обязательны те требования, что записаны в договоре и проектной документации, — сверьте редакцию норм. Документ — техническое заключение собственника для предъявления замечаний.".tr, .systemFont(ofSize: 9), muted, gap: 20)
            text("Собственник".tr + ": ____________________        " + "Представитель подрядчика или застройщика".tr + ": ____________________", .systemFont(ofSize: 10.5))
            text(String(format: "Подготовлено в приложении «%@»".tr, Brand.name), .systemFont(ofSize: 9), muted)
        }
        // «Ленина 5/1» — косая черта в имени файла стала бы папкой, и акт не сохранился бы.
        let safe = String(store.projectDisplayName.components(separatedBy: CharacterSet(charactersIn: "/\\:\n")).joined(separator: "-").prefix(80))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\("Акт осмотра".tr) — \(safe.isEmpty ? Brand.name : safe).pdf")
        do { try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]); return url } catch { return nil }
    }
}

// MARK: - Ручной замер: рейка, уровень, щуп

/// Вид проверки, отклонение в мм (или дюймах при «ft»), допуск подставляется из СП — пункт в акт.
struct ManualMeasureSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var room: String
    let onSave: (AcceptanceCheck) -> Void
    @State private var kind: AcceptanceMeasureKind = .flatnessWallPaint
    @State private var value = ""

    private var deviation: Double? { AcceptanceMeasure.parse(value, perMeter: kind.perMeter, imperial: Units.imperial) }

    var body: some View {
        MaketForm {
            Section { TextField("Комната", text: $room) }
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
                LabeledContent("Допуск", value: AcceptanceUnits.text(kind.toleranceMm, perMeter: kind.perMeter))
                if let deviation {
                    let ok = AcceptanceMeasure.ok(deviationMm: deviation, toleranceMm: kind.toleranceMm)
                    Label {
                        Text(ok ? "В норме" : "Больше допуска").foregroundStyle(Theme.ink)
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
        .navigationTitle("Замер вручную".tr).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Отмена".tr) { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("В акт".tr) {
                    guard let deviation else { return }
                    onSave(.measured(kind, room: room.trimmingCharacters(in: .whitespaces).isEmpty ? "Комната".tr : room, deviationMm: deviation))
                    Haptics.success(); dismiss()
                }
                .disabled(deviation == nil)
            }
        }
    }
}
