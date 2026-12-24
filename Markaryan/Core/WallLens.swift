import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - «Заглянуть в стену»: какие два снимка сложить и как
// Под лупой — ваше фото до закрытия стены, вокруг неё — свежее фото того же места. Чистая логика: проверка — Tests/Room.

enum WallLens {
    struct Shot: Equatable, Sendable {
        var id: UUID
        var date: Date
        var wall: Int?
        /// «До закрытия стены».
        var hidden: Bool
    }

    /// Пара для лупы: самый поздний снимок открытой стены, после которого есть обычный, и самый свежий обычный. У обоих названа
    /// стена — она должна совпасть; нет такой пары — подойдёт снимок комнаты целиком.
    static func pair(_ shots: [Shot]) -> (open: UUID, now: UUID)? {
        let later = shots.filter { !$0.hidden }.sorted { $0.date > $1.date }
        for open in shots.filter(\.hidden).sorted(by: { $0.date > $1.date }) {
            let after = later.filter { $0.date > open.date }
            if let same = after.first(where: { $0.wall != nil && $0.wall == open.wall }) { return (open.id, same.id) }
            if let any = after.first(where: { $0.wall == nil || open.wall == nil }) { return (open.id, any.id) }
        }
        return nil
    }

    /// Как лежит старый снимок поверх нового: сдвиг — в долях кадра, масштаб — от середины.
    struct Fit: Codable, Equatable, Sendable {
        var scale = 1.0
        var x = 0.0
        var y = 0.0

        var isPlain: Bool { self == Fit() }

        /// Дальше полукадра и крупнее втрое совмещать нечего.
        func clamped() -> Fit {
            func keep(_ value: Double, _ range: ClosedRange<Double>) -> Double {
                value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : (range.lowerBound + range.upperBound) / 2
            }
            return Fit(scale: keep(scale, 0.4...3), x: keep(x, -0.6...0.6), y: keep(y, -0.6...0.6))
        }
    }

    /// Куда встали углы старого снимка (доли кадра: верхний левый, верхний правый, нижний правый, нижний левый). Телефон мог
    /// ошибиться: вывернутый, крошечный или уехавший кадр не берём — совместит человек.
    static func isSane(_ corners: [CGPoint]) -> Bool {
        guard corners.count == 4, corners.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return false }
        let home = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)]
        for (corner, start) in zip(corners, home) where abs(corner.x - start.x) > 0.4 || abs(corner.y - start.y) > 0.4 { return false }
        // Обход в одну сторону — четырёхугольник выпуклый и не вывернут.
        for i in 0..<4 {
            let a = corners[i], b = corners[(i + 1) % 4], c = corners[(i + 2) % 4]
            if (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x) <= 0.05 { return false }
        }
        return true
    }

    /// Последние совмещения руками: ключ — пара снимков. Старые вытесняются.
    static func remember(_ fit: Fit, for key: String, in list: [Kept], limit: Int = 30) -> [Kept] {
        let rest = list.filter { $0.key != key }
        return Array(((fit.isPlain ? [] : [Kept(key: key, fit: fit)]) + rest).prefix(limit))
    }

    struct Kept: Codable, Equatable, Sendable {
        var key: String
        var fit: Fit
    }
}
