import Foundation
import UIKit

// MARK: - Кино‑прогулка: готовые прогулки на iPhone и демо в приложении.
// Трек камеры (CineTrack) и опорные кадры пути — в CinePath.swift (только Foundation, проверяется тестами).
// Видео снимает сам iPhone (CineParallax.swift): опорные кадры ИИ проецируются на точную 3D‑геометрию по точной глубине.

// MARK: - Готовые кино‑прогулки на iPhone (по тому же ключу, что фото‑тур: новый дизайн — новая прогулка)

enum CineWalkStore {
    static func folder(_ key: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("CineWalks", isDirectory: true)
        return base.appendingPathComponent(key.replacingOccurrences(of: "/", with: "-"), isDirectory: true)
    }
    static func video(_ key: String) -> URL? { existing(folder(key).appendingPathComponent("walk.mp4")) }
    static func video4K(_ key: String) -> URL? { existing(folder(key).appendingPathComponent("walk-4k.mp4")) }
    static func track(_ key: String) -> CineTrack? { CineTrack.load(folder(key).appendingPathComponent("track.json")) }
    private static func existing(_ url: URL) -> URL? { FileManager.default.fileExists(atPath: url.path) ? url : nil }
}

// MARK: - Демо в приложении: готовые кино‑прогулки (квартира и дом)

enum DemoCine {
    static func video(_ name: String) -> URL? { Bundle.main.url(forResource: name, withExtension: "mp4") }
    static func track(_ name: String) -> CineTrack? { Bundle.main.url(forResource: name, withExtension: "json").flatMap(CineTrack.load) }
}
