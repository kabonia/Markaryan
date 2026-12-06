import UIKit
import ImageIO
import UniformTypeIdentifiers
import simd

// MARK: - Панорама 360°: кадры с известным поворотом камеры (ARKit) → сферическая (равнопромежуточная) панорама.
// Склейка на iPhone: каждый кадр ложится на сферу по своему повороту и оптике, края кадров плавно смешиваются,
// яркость соседних кадров выравнивается. Без видеокарты и без интернета.

final class PanoramaStitcher {
    let width: Int
    let height: Int
    private var r: [Float], g: [Float], b: [Float], w: [Float]
    private let sinLat: [Float], cosLat: [Float], sinLon: [Float], cosLon: [Float]
    private(set) var frames = 0

    init(width: Int = 2560) {
        self.width = width
        height = width / 2
        let zeros = [Float](repeating: 0, count: width * (width / 2))
        r = zeros; g = zeros; b = zeros; w = zeros
        let rows = width / 2
        sinLat = (0..<rows).map { sinf(Float.pi / 2 - (Float($0) + 0.5) / Float(rows) * Float.pi) }
        cosLat = (0..<rows).map { cosf(Float.pi / 2 - (Float($0) + 0.5) / Float(rows) * Float.pi) }
        sinLon = (0..<width).map { sinf((Float($0) + 0.5) / Float(width) * 2 * Float.pi - Float.pi) }
        cosLon = (0..<width).map { cosf((Float($0) + 0.5) / Float(width) * 2 * Float.pi - Float.pi) }
    }

    /// Направление в мире: широта (вверх +), долгота от «вперёд при старте» (−Z) по часовой к +X.
    static func direction(lat: Float, lon: Float) -> SIMD3<Float> {
        SIMD3(cosf(lat) * sinf(lon), sinf(lat), -cosf(lat) * cosf(lon))
    }

    /// Кадр RGBA8 (fw × fh) с оптикой (в пикселях этого кадра) и поворотом камеры в мире
    /// (столбцы — оси камеры: x вправо, y вверх, z назад; камера смотрит в −z, как в ARKit и SceneKit).
    func add(pixels: [UInt8], width fw: Int, height fh: Int, fx: Float, fy: Float, cx: Float, cy: Float, rotation R: simd_float3x3) {
        guard fw > 8, fh > 8, pixels.count >= fw * fh * 4 else { return }
        let Rt = R.transpose
        // Где кадр лежит на сфере: края кадра → широты и долготы (+ полюс, если он внутри кадра).
        var minLat = Float.pi / 2, maxLat = -Float.pi / 2
        let center = simd_normalize(R * SIMD3<Float>(0, 0, -1))
        let centerLon = atan2f(center.x, -center.z)
        var lonSpan: Float = 0
        for i in 0...8 {
            for j in 0...8 where i == 0 || i == 8 || j == 0 || j == 8 {
                let u = Float(i) / 8 * Float(fw - 1), v = Float(j) / 8 * Float(fh - 1)
                let d = simd_normalize(R * SIMD3<Float>((u - cx) / fx, -(v - cy) / fy, -1))
                let lat = asinf(max(-1, min(1, d.y)))
                minLat = min(minLat, lat); maxLat = max(maxLat, lat)
                var dl = atan2f(d.x, -d.z) - centerLon
                if dl > .pi { dl -= 2 * .pi } else if dl < -.pi { dl += 2 * .pi }
                lonSpan = max(lonSpan, abs(dl))
            }
        }
        func sees(_ pole: SIMD3<Float>) -> Bool {
            let c = Rt * pole
            guard c.z < -1e-3 else { return false }
            let u = cx + fx * c.x / -c.z, v = cy - fy * c.y / -c.z
            return u >= 0 && u <= Float(fw - 1) && v >= 0 && v <= Float(fh - 1)
        }
        let north = sees(SIMD3(0, 1, 0)), south = sees(SIMD3(0, -1, 0))
        if north { maxLat = .pi / 2 }
        if south { minLat = -.pi / 2 }
        let fullLon = north || south || lonSpan > 2.6
        let rowLo = max(0, Int((Float.pi / 2 - maxLat - 0.05) / .pi * Float(height)))
        let rowHi = min(height - 1, Int((Float.pi / 2 - minLat + 0.05) / .pi * Float(height)) + 1)
        let colCenter = Int(((centerLon + .pi) / (2 * .pi)) * Float(width))
        let halfCols = fullLon ? width / 2 : min(width / 2, Int((lonSpan + 0.08) / (2 * .pi) * Float(width)) + 2)

        pixels.withUnsafeBufferPointer { px in
            // Яркость: кадр подгоняется к уже лежащему соседу (по перекрытию), чтобы не было ступенек.
            func sample(_ u: Float, _ v: Float) -> SIMD3<Float> {
                let x0 = Int(u), y0 = Int(v)
                let x1 = min(x0 + 1, fw - 1), y1 = min(y0 + 1, fh - 1)
                let fxr = u - Float(x0), fyr = v - Float(y0)
                func at(_ x: Int, _ y: Int) -> SIMD3<Float> {
                    let k = (y * fw + x) * 4
                    return SIMD3(Float(px[k]), Float(px[k + 1]), Float(px[k + 2]))
                }
                let top = at(x0, y0) * (1 - fxr) + at(x1, y0) * fxr
                let bottom = at(x0, y1) * (1 - fxr) + at(x1, y1) * fxr
                return top * (1 - fyr) + bottom * fyr
            }
            func project(_ row: Int, _ col: Int) -> (u: Float, v: Float)? {
                let d = SIMD3<Float>(cosLat[row] * sinLon[col], sinLat[row], -cosLat[row] * cosLon[col])
                let c = Rt * d
                guard c.z < -1e-3 else { return nil }
                let u = cx + fx * c.x / -c.z, v = cy - fy * c.y / -c.z
                guard u >= 0, u <= Float(fw - 1) - 0.001, v >= 0, v <= Float(fh - 1) - 0.001 else { return nil }
                return (u, v)
            }
            var gain: Float = 1
            if frames > 0 {
                var old: Float = 0, new: Float = 0, count = 0
                for row in stride(from: rowLo, through: rowHi, by: 4) {
                    for k in stride(from: -halfCols, through: halfCols, by: 4) {
                        let col = ((colCenter + k) % width + width) % width
                        let i = row * width + col
                        guard w[i] > 0.3, let p = project(row, col) else { continue }
                        let s = sample(p.u, p.v)
                        old += (r[i] + g[i] + b[i]) / w[i]
                        new += s.x + s.y + s.z
                        count += 1
                    }
                }
                if count > 200, new > 1 { gain = min(1.33, max(0.75, old / new)) }
            }
            for row in rowLo...rowHi {
                for k in -halfCols...halfCols {
                    let col = ((colCenter + k) % width + width) % width
                    guard let p = project(row, col) else { continue }
                    // Края кадра — плавно в ноль: швы не видны.
                    let wu = min(p.u, Float(fw - 1) - p.u) / (Float(fw) * 0.5)
                    let wv = min(p.v, Float(fh - 1) - p.v) / (Float(fh) * 0.5)
                    let weight = max(1e-4, wu * wv)
                    let s = sample(p.u, p.v) * gain
                    let i = row * width + col
                    r[i] += s.x * weight; g[i] += s.y * weight; b[i] += s.z * weight; w[i] += weight
                }
            }
        }
        frames += 1
    }

    /// Готовая панорама: дыры (не снятые места, обычно у самого пола и потолка) заполняются соседями по столбцу.
    func image() -> CGImage? {
        guard frames > 0 else { return nil }
        let n = width * height
        var bytes = [UInt8](repeating: 255, count: n * 4)
        for col in 0..<width {
            var last: (UInt8, UInt8, UInt8)? = nil
            var pending: [Int] = []
            for row in 0..<height {
                let i = row * width + col
                if w[i] > 1e-6 {
                    let c = (UInt8(min(255, max(0, r[i] / w[i]))), UInt8(min(255, max(0, g[i] / w[i]))), UInt8(min(255, max(0, b[i] / w[i]))))
                    for j in pending { bytes[j * 4] = c.0; bytes[j * 4 + 1] = c.1; bytes[j * 4 + 2] = c.2 }
                    pending.removeAll()
                    bytes[i * 4] = c.0; bytes[i * 4 + 1] = c.1; bytes[i * 4 + 2] = c.2
                    last = c
                } else if let last {
                    bytes[i * 4] = last.0; bytes[i * 4 + 1] = last.1; bytes[i * 4 + 2] = last.2
                } else {
                    pending.append(i)
                }
            }
            if !pending.isEmpty, let last { for j in pending { bytes[j * 4] = last.0; bytes[j * 4 + 1] = last.1; bytes[j * 4 + 2] = last.2 } }
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }

    /// Кадр как RGBA8 нужного размера (для `add`).
    static func rgba(_ cg: CGImage, width: Int, height: Int) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let ok = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? bytes : nil
    }
}

// MARK: - Хранение: Application Support/Panoramas/<id>/pano.jpg (+ thumb.jpg, meta.json)

struct PanoramaItem: Codable, Identifiable, Hashable {
    var id: UUID
    var title: String
    var createdAt: Date
}

enum PanoramaStore {
    static var root: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Panoramas", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    static func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    static func image(_ id: UUID) -> URL { folder(id).appendingPathComponent("pano.jpg") }
    static func thumb(_ id: UUID) -> URL { folder(id).appendingPathComponent("thumb.jpg") }

    static func list() -> [PanoramaItem] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { url in
            (try? Data(contentsOf: url.appendingPathComponent("meta.json"))).flatMap { try? JSONDecoder().decode(PanoramaItem.self, from: $0) }
        }.sorted { $0.createdAt > $1.createdAt }
    }

    /// Сохранить панораму: JPEG с пометкой «360°» (XMP GPano) — соцсети и просмотрщики покажут её сферой.
    static func save(_ picture: CGImage, title: String) -> PanoramaItem? {
        let item = PanoramaItem(id: UUID(), title: title, createdAt: Date())
        try? FileManager.default.createDirectory(at: folder(item.id), withIntermediateDirectories: true)
        guard writeJPEG(picture, to: image(item.id), panorama: true) else { return nil }
        let thumbWidth = 640
        if let ctx = CGContext(data: nil, width: thumbWidth, height: thumbWidth / 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) {
            ctx.interpolationQuality = .high
            ctx.draw(picture, in: CGRect(x: 0, y: 0, width: thumbWidth, height: thumbWidth / 2))
            if let small = ctx.makeImage() { _ = writeJPEG(small, to: thumb(item.id), panorama: false) }
        }
        if let data = try? JSONEncoder().encode(item) { try? data.write(to: folder(item.id).appendingPathComponent("meta.json")) }
        DataLedger.record(.panorama, key: item.id.uuidString)
        return item
    }

    static func delete(_ id: UUID) { DataDeletion.remove(.panorama, key: id.uuidString, title: "Панорама") }

    static func writeJPEG(_ image: CGImage, to url: URL, panorama: Bool) -> Bool {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        let options = [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary
        if panorama {
            let meta = CGImageMetadataCreateMutable()
            _ = CGImageMetadataRegisterNamespaceForPrefix(meta, "http://ns.google.com/photos/1.0/panorama/" as CFString, "GPano" as CFString, nil)
            let values: [(String, CFTypeRef)] = [
                ("ProjectionType", "equirectangular" as CFString), ("UsePanoramaViewer", "True" as CFString),
                ("FullPanoWidthPixels", image.width as NSNumber), ("FullPanoHeightPixels", image.height as NSNumber),
                ("CroppedAreaImageWidthPixels", image.width as NSNumber), ("CroppedAreaImageHeightPixels", image.height as NSNumber),
                ("CroppedAreaLeftPixels", 0 as NSNumber), ("CroppedAreaTopPixels", 0 as NSNumber),
            ]
            for (key, value) in values { _ = CGImageMetadataSetValueWithPath(meta, nil, "GPano:\(key)" as CFString, value) }
            CGImageDestinationAddImageAndMetadata(destination, image, meta, options)
        } else {
            CGImageDestinationAddImage(destination, image, options)
        }
        return CGImageDestinationFinalize(destination)
    }
}
