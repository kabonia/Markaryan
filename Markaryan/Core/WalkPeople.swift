import Foundation

// MARK: - «Гуляем вместе»: что телефоны говорят друг другу
// Чистый Foundation (Tests/Dizain). Соединение и звук — Views/WalkTogetherView.swift, сервер только пересылает.

/// Сообщение от другого участника или от сервера. Незнакомое не ломает прогулку — просто пропускается.
enum WalkWord: Equatable {
    struct Person: Equatable { var who: Int; var name: String }
    case hello(you: Int, people: [Person])
    case joined(Person)
    case left(Int)
    /// Где стоит и куда смотрит; `level` — этаж.
    case pose(Int, WalkPose, level: Int)
    /// Показал пальцем: точка в комнате (высота — от пола).
    case point(Int, x: Double, y: Double, height: Double, level: Int)

    init?(_ data: Data) {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let kind = json["t"] as? String else { return nil }
        func number(_ key: String) -> Double? { (json[key] as? NSNumber).map(\.doubleValue).flatMap { $0.isFinite && abs($0) < 10_000 ? $0 : nil } }
        let who = (json["who"] as? NSNumber)?.intValue
        let level = Int(number("l") ?? 0)
        switch kind {
        case "hello":
            guard let you = (json["you"] as? NSNumber)?.intValue else { return nil }
            let people = (json["people"] as? [[String: Any]] ?? []).compactMap { item in
                (item["who"] as? NSNumber).map { Person(who: $0.intValue, name: item["name"] as? String ?? "") }
            }
            self = .hello(you: you, people: people)
        case "joined":
            guard let who else { return nil }
            self = .joined(Person(who: who, name: json["name"] as? String ?? ""))
        case "left":
            guard let who else { return nil }
            self = .left(who)
        case "pose":
            guard let who, let x = number("x"), let y = number("y"), let yaw = number("a") else { return nil }
            self = .pose(who, WalkPose(x: x, y: y, yaw: yaw, pitch: max(-1.5, min(1.5, number("p") ?? 0))), level: level)
        case "point":
            guard let who, let x = number("x"), let y = number("y") else { return nil }
            self = .point(who, x: x, y: y, height: number("h") ?? 0, level: level)
        default: return nil
        }
    }

    private static func text(_ items: [String: Any]) -> String {
        (try? JSONSerialization.data(withJSONObject: items, options: [.sortedKeys])).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }
    private static func round(_ value: Double) -> Double { (value * 1000).rounded() / 1000 }

    static func say(_ pose: WalkPose, level: Int) -> String {
        text(["t": "pose", "x": round(pose.x), "y": round(pose.y), "a": round(remainder(pose.yaw, 2 * .pi)), "p": round(pose.pitch), "l": level])
    }
    static func show(x: Double, y: Double, height: Double, level: Int) -> String {
        text(["t": "point", "x": round(x), "y": round(y), "h": round(height), "l": level])
    }
}

/// Чужая фигура идёт плавно, хотя место приходит восемь раз в секунду.
struct WalkFollower {
    private(set) var pose: WalkPose
    private var target: WalkPose

    init(_ pose: WalkPose) { self.pose = pose; target = pose }

    mutating func aim(_ next: WalkPose) {
        // Перенёсся в другую комнату — не скользит сквозь стены, а встаёт сразу.
        if next.point.distance(to: pose.point) > 3 { pose = next }
        target = next
    }

    mutating func step(_ dt: Double) {
        let k = 1 - exp(-max(0, min(dt, 0.2)) * 9)
        pose.x += (target.x - pose.x) * k
        pose.y += (target.y - pose.y) * k
        pose.yaw += remainder(target.yaw - pose.yaw, 2 * .pi) * k
        pose.pitch += (target.pitch - pose.pitch) * k
    }
}

/// Голос для пересылки: 8 бит на отсчёт (μ‑law, как в телефонии) — 16 КБ в секунду на человека.
enum WalkVoice {
    static let rate = 16_000.0
    /// 40 мс.
    static let piece = 640

    static func pack(_ value: Float) -> UInt8 {
        let clipped = max(-1, min(1, value)), sign: UInt8 = clipped < 0 ? 0x80 : 0
        let size = min(32_635, Int(abs(clipped) * 32_767)) + 132
        var exponent = 7, mask = 0x4000
        while exponent > 0, size & mask == 0 { exponent -= 1; mask >>= 1 }
        return ~(sign | UInt8(exponent << 4) | UInt8((size >> (exponent + 3)) & 15))
    }

    static func unpack(_ byte: UInt8) -> Float {
        let v = ~byte, exponent = Int((v >> 4) & 7), mantissa = Int(v & 15)
        let size = ((mantissa << 3) + 132) << exponent - 132
        return Float(v & 0x80 != 0 ? -size : size) / 32_767
    }

    /// Тишину не пересылаем: комната не слышит, как у кого‑то шумит холодильник.
    static func speaks(_ samples: [Float]) -> Bool {
        guard !samples.isEmpty else { return false }
        return (samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)).squareRoot() > 0.006
    }
}
