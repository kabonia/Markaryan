import UIKit
import CoreML
import Accelerate

// MARK: - Нейросети прямо на iPhone (Core ML): глубина сцены и части комнаты.
// Без интернета, без сервера и бесплатно: Depth Anything V2 Small и DETR ResNet‑50 — обе Apache‑2.0, конверсии Apple.

/// Значения на сетке, строки сверху вниз: глубина, маска, яркость.
struct VisionGrid {
    let width: Int
    let height: Int
    var values: [Float]

    /// Значение в точке (u, v) ∈ [0, 1] — билинейно, края держатся.
    func sample(_ u: Float, _ v: Float) -> Float {
        let x = min(max(u * Float(width) - 0.5, 0), Float(width - 1))
        let y = min(max(v * Float(height) - 0.5, 0), Float(height - 1))
        let x0 = Int(x), y0 = Int(y)
        let x1 = min(x0 + 1, width - 1), y1 = min(y0 + 1, height - 1)
        let fx = x - Float(x0), fy = y - Float(y0)
        let a = values[y0 * width + x0], b = values[y0 * width + x1]
        let c = values[y1 * width + x0], d = values[y1 * width + x1]
        return (a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy
    }

    /// Сохранить компактно (UInt16) — для кэша глубины кадров.
    func data() -> Data {
        var out = Data(capacity: 8 + values.count * 2)
        var w = UInt32(width), h = UInt32(height)
        withUnsafeBytes(of: &w) { out.append(contentsOf: $0) }
        withUnsafeBytes(of: &h) { out.append(contentsOf: $0) }
        var packed = values.map { UInt16(max(0, min(1, $0)) * 65535) }
        packed.withUnsafeMutableBytes { out.append(contentsOf: $0) }
        return out
    }

    init(width: Int, height: Int, values: [Float]) {
        self.width = width
        self.height = height
        self.values = values
    }

    init?(data: Data) {
        guard data.count >= 8 else { return nil }
        let w = Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0, as: UInt32.self) })
        let h = Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self) })
        guard w > 0, h > 0, w * h < 4_000_000, data.count == 8 + w * h * 2 else { return nil }
        var values = [Float](repeating: 0, count: w * h)
        data.withUnsafeBytes { raw in
            for i in 0..<(w * h) { values[i] = Float(raw.loadUnaligned(fromByteOffset: 8 + i * 2, as: UInt16.self)) / 65535 }
        }
        self.init(width: w, height: h, values: values)
    }
}

/// Нейросети на iPhone. Модели загружаются один раз и живут, пока работает приложение.
actor OnDeviceVision {
    static let shared = OnDeviceVision()

    enum Failure: LocalizedError {
        case model, input, output

        var errorDescription: String? {
            switch self {
            case .model: return "Нейросеть на iPhone не загрузилась — перезапустите приложение.".tr
            case .input: return "Не удалось подготовить фото.".tr
            case .output: return "Нейросеть не справилась с этим фото — попробуйте другое.".tr
            }
        }
    }

    /// Классы COCO (DETR), из которых состоит комната.
    static let wallLabels: Set<Int32> = [171, 175, 176, 177, 199]
    static let floorLabels: Set<Int32> = [118, 190]
    static let ceilingLabels: Set<Int32> = [186]
    /// Шторы и жалюзи: в ожившей картинке они качаются.
    static let curtainLabels: Set<Int32> = [109, 180]

    private var models: [String: MLModel] = [:]

    private func model(_ name: String) throws -> MLModel {
        if let loaded = models[name] { return loaded }
        guard let url = Bundle.main.url(forResource: name, withExtension: "mlmodelc") else { throw Failure.model }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all
        let loaded = try MLModel(contentsOf: url, configuration: configuration)
        models[name] = loaded
        return loaded
    }

    /// Близость каждой точки кадра: 1 — ближе всего, 0 — дальше всего. Сетка 518 × 392 (кадр растянут).
    func depth(_ image: CGImage) throws -> VisionGrid {
        let network = try model("DepthAnythingSmall")
        guard let buffer = Self.pixelBuffer(image, width: 518, height: 392) else { throw Failure.input }
        let input = try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: buffer)])
        let output = try network.prediction(from: input)
        guard let depth = output.featureValue(for: "depth")?.imageBufferValue else { throw Failure.output }
        var grid = try Self.floats(depth)
        Self.normalize(&grid.values)
        return grid
    }

    /// Класс каждой точки кадра (COCO panoptic). Сетка 448 × 448 (кадр растянут).
    func segment(_ image: CGImage) throws -> (width: Int, height: Int, labels: [Int32]) {
        let network = try model("RoomSegmentation")
        guard let buffer = Self.pixelBuffer(image, width: 448, height: 448) else { throw Failure.input }
        let input = try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: buffer)])
        let output = try network.prediction(from: input)
        guard let array = output.featureValue(for: "semanticPredictions")?.multiArrayValue,
              array.shape.count >= 2, array.dataType == .int32 else { throw Failure.output }
        let n = array.shape.count
        let h = array.shape[n - 2].intValue, w = array.shape[n - 1].intValue
        let sy = array.strides[n - 2].intValue, sx = array.strides[n - 1].intValue
        guard w > 0, h > 0 else { throw Failure.output }
        let pointer = array.dataPointer.assumingMemoryBound(to: Int32.self)
        var labels = [Int32](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w { labels[y * w + x] = pointer[y * sy + x * sx] }
        }
        return (w, h, labels)
    }

    // MARK: Вход и выход

    /// Кадр в буфер нужного размера (BGRA), растянутый целиком.
    static func pixelBuffer(_ image: CGImage, width: Int, height: Int) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let attributes: [CFString: Any] = [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true]
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer) == kCVReturnSuccess,
              let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buffer
    }

    /// Одноканальная картинка нейросети → числа.
    static func floats(_ buffer: CVPixelBuffer) throws -> VisionGrid {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        guard let base = CVPixelBufferGetBaseAddress(buffer), w > 0, h > 0 else { throw Failure.output }
        var values = [Float](repeating: 0, count: w * h)
        switch CVPixelBufferGetPixelFormatType(buffer) {
        case kCVPixelFormatType_OneComponent16Half:
            values.withUnsafeMutableBufferPointer { target in
                var source = vImage_Buffer(data: base, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: rowBytes)
                var destination = vImage_Buffer(data: target.baseAddress, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w * 4)
                _ = vImageConvert_Planar16FtoPlanarF(&source, &destination, vImage_Flags(kvImageNoFlags))
            }
        case kCVPixelFormatType_OneComponent32Float:
            for y in 0..<h {
                let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: Float.self)
                for x in 0..<w { values[y * w + x] = row[x] }
            }
        case kCVPixelFormatType_OneComponent8:
            for y in 0..<h {
                let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: UInt8.self)
                for x in 0..<w { values[y * w + x] = Float(row[x]) / 255 }
            }
        default:
            throw Failure.output
        }
        return VisionGrid(width: w, height: h, values: values)
    }

    /// 0…1 по 1‑му и 99‑му процентилю: случайные выбросы не сжимают остальную глубину.
    static func normalize(_ values: inout [Float]) {
        guard !values.isEmpty else { return }
        var sample = stride(from: 0, to: values.count, by: 7).map { values[$0] }.filter { $0.isFinite }
        guard sample.count > 10 else { return }
        sample.sort()
        let lo = sample[sample.count / 100], hi = sample[sample.count - 1 - sample.count / 100]
        let span = max(hi - lo, 1e-6)
        for i in values.indices {
            let v = values[i].isFinite ? values[i] : lo
            values[i] = min(1, max(0, (v - lo) / span))
        }
    }
}

// MARK: - Картинка с правильной ориентацией и нужного размера

extension UIImage {
    /// Пиксели «как видно на экране», длинная сторона не больше maxSide.
    func uprightCGImage(maxSide: CGFloat) -> CGImage? {
        let pixels = CGSize(width: size.width * scale, height: size.height * scale)
        let k = min(1, maxSide / max(1, max(pixels.width, pixels.height)))
        let target = CGSize(width: max(1, (pixels.width * k).rounded()), height: max(1, (pixels.height * k).rounded()))
        if k == 1, imageOrientation == .up, let cg = cgImage, cg.width == Int(target.width), cg.height == Int(target.height) { return cg }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in draw(in: CGRect(origin: .zero, size: target)) }.cgImage
    }
}
