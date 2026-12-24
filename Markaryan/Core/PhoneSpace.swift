import Foundation

// MARK: - Место на iPhone: чем занято приложением и что можно убрать без потерь
// Убираем только временное — то, что приложение скачает или соберёт заново. Свои фото, сканы и оплаченное не трогаем.
// Проверка — Tests/DataDeletion.

enum PhoneSpace {
    enum Kind: String, CaseIterable, Sendable { case media, scans, records, temporary }

    /// Меньше этого — пора предупредить: съёмка может оборваться.
    static let low: Int64 = 1_000_000_000

    private static let media: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "mp4", "mov", "m4v", "m4a", "mp3", "wav"]
    private static let scans: Set<String> = ["usdz", "usd", "usdc", "usda", "ply", "obj", "glb", "gltf", "scn", "stl", "dat", "bin", "pcd"]

    static func kind(_ name: String) -> Kind {
        let type = (name as NSString).pathExtension.lowercased()
        return media.contains(type) ? .media : scans.contains(type) ? .scans : .records
    }

    /// Сколько чем занято. `own` — папки с данными человека, `temporary` — кэши.
    static func measure(own: [URL], temporary: [URL]) -> [Kind: Int64] {
        var out: [Kind: Int64] = [:]
        for root in own { walk(root) { out[kind($0.lastPathComponent), default: 0] += $1 } }
        for root in temporary { walk(root) { out[.temporary, default: 0] += $1 } }
        return out
    }

    /// Убрать временное. Папки самой iOS (`com.apple…`, снимки экрана приложения) не наши; свежие временные файлы могут быть в
    /// работе — их прямо сейчас отправляют. Возвращает, сколько освободили.
    @discardableResult
    static func clean(_ temporary: [URL], now: Date = Date(), keep: TimeInterval = 3600) -> Int64 {
        let fm = FileManager.default
        var freed: Int64 = 0
        for root in temporary {
            for name in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] where !name.hasPrefix("com.apple") && name != "Snapshots" && !name.hasPrefix(".") {
                let item = root.appendingPathComponent(name)
                let touched = (try? fm.attributesOfItem(atPath: item.path))?[.modificationDate] as? Date ?? .distantPast
                guard now.timeIntervalSince(touched) >= keep else { continue }
                var size: Int64 = 0
                walk(item) { size += $1 }
                if (try? fm.removeItem(at: item)) != nil { freed += size }
            }
        }
        return freed
    }

    private static func walk(_ root: URL, _ found: (URL, Int64) -> Void) {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: root.path, isDirectory: &isDir) else { return }
        func size(_ url: URL) -> Int64 { ((try? fm.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0 }
        guard isDir.boolValue else { found(root, size(root)); return }
        guard let all = fm.enumerator(atPath: root.path) else { return }
        for case let path as String in all {
            let url = root.appendingPathComponent(path)
            var folder: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &folder), !folder.boolValue else { continue }
            found(url, size(url))
        }
    }
}
