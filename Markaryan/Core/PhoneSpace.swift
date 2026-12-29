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

    /// Сколько чем занято. `own` — папки с данными человека, `temporary` — кэши: из них считаем только то, что уберёт `clean`.
    static func measure(own: [URL], temporary: [URL], now: Date = Date()) -> [Kind: Int64] {
        var out: [Kind: Int64] = [:]
        for root in own { walk(root) { out[kind($0.lastPathComponent), default: 0] += $1 } }
        for item in temporary.flatMap({ removable($0, now: now) }) { walk(item) { out[.temporary, default: 0] += $1 } }
        return out
    }

    /// Убрать временное. Возвращает, сколько освободили.
    @discardableResult
    static func clean(_ temporary: [URL], now: Date = Date()) -> Int64 {
        var freed: Int64 = 0
        for item in temporary.flatMap({ removable($0, now: now) }) {
            var size: Int64 = 0
            walk(item) { size += $1 }
            if (try? FileManager.default.removeItem(at: item)) != nil { freed += size }
        }
        return freed
    }

    /// Папки самой iOS (`com.apple…`, снимки экрана приложения) не наши; файлы моложе часа могут быть в работе — их прямо сейчас отправляют.
    private static func removable(_ root: URL, now: Date) -> [URL] {
        let fm = FileManager.default
        return ((try? fm.contentsOfDirectory(atPath: root.path)) ?? []).filter { !$0.hasPrefix("com.apple") && $0 != "Snapshots" && !$0.hasPrefix(".") }
            .map { root.appendingPathComponent($0) }
            .filter { now.timeIntervalSince((try? fm.attributesOfItem(atPath: $0.path))?[.modificationDate] as? Date ?? .distantPast) >= 3600 }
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
