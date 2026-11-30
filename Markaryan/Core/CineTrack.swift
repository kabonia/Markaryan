import Foundation
import UIKit

// MARK: - Кино‑прогулка: трек камеры для мини‑карты, готовые прогулки на iPhone и демо в приложении.
// Видео снимает сам iPhone (CineParallax.swift): глубина кадров — нейросетью на iPhone, без сервера.

// MARK: - Трек камеры: где камера на плане в каждый момент видео

struct CineTrack: Codable {
    struct Sample: Codable {
        var t: Double
        var shot: Int
        var mix: Double
        /// Смещение камеры в кадре: вправо, вперёд (м), доворот (рад); b — у следующего кадра во время перетекания.
        var a: [Double]
        var b: [Double]?
    }
    var duration: Double
    var shotStarts: [Double]
    var shotLength: Double
    var fade: Double
    var samples: [Sample]

    static func load(_ url: URL) -> CineTrack? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(CineTrack.self, from: $0) }
    }

    /// Кадр, примесь следующего и поза на плане в момент t (по позам кадров и смещениям камеры).
    func state(at t: Double, poses: [WalkPose?]) -> (shot: Int, mix: Double, local: Double, pose: WalkPose?) {
        guard !samples.isEmpty else { return (0, 0, 0, nil) }
        var lo = 0, hi = samples.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if samples[mid].t <= t { lo = mid } else { hi = mid - 1 }
        }
        let s = samples[lo]
        let n = lo + 1 < samples.count && samples[lo + 1].shot == s.shot ? samples[lo + 1] : s
        let u = n.t > s.t ? min(1, max(0, (t - s.t) / (n.t - s.t))) : 0
        func lerp(_ a: [Double], _ b: [Double]?) -> [Double] { guard let b, b.count == a.count else { return a }; return zip(a, b).map { $0 + ($1 - $0) * u } }
        let mix = s.mix + (n.mix - s.mix) * u
        let local = t - (shotStarts.indices.contains(s.shot) ? shotStarts[s.shot] : 0)
        let here = Self.moved(poses.indices.contains(s.shot) ? poses[s.shot] : nil, lerp(s.a, n.a))
        if mix > 0, let b = s.b, poses.indices.contains(s.shot + 1), let here, let next = Self.moved(poses[s.shot + 1], lerp(b, n.b)) {
            return (s.shot, mix, local, PhotoTourMath.lerp(here, next, mix))
        }
        return (s.shot, mix, local, here)
    }

    private static func moved(_ pose: WalkPose?, _ o: [Double]) -> WalkPose? {
        guard let pose, o.count >= 3 else { return pose }
        let c: Double = cos(pose.yaw), sn: Double = sin(pose.yaw)
        let side: Double = o[0], ahead: Double = o[1]
        let x: Double = pose.x - sn * side + c * ahead
        let y: Double = pose.y + c * side + sn * ahead
        return WalkPose(x: x, y: y, yaw: pose.yaw + o[2], pitch: pose.pitch)
    }
}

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
