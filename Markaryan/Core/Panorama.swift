import CoreGraphics
import Foundation

/// Картинка как байты RGBA8 нужного размера: цвет скана, отпечаток рендера.
enum PictureBytes {
    /// Кадр как RGBA8 нужного размера.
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

// MARK: - Панорамы, снятые в прежних версиях: Application Support/Panoramas/<id>/pano.jpg (+ thumb.jpg, meta.json)

struct PanoramaItem: Codable, Identifiable, Hashable {
    var id: UUID
    var title: String
    var createdAt: Date
}

enum PanoramaStore {
    static var root: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Panoramas", isDirectory: true)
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
}
