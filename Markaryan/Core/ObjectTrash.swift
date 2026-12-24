import Foundation

// MARK: - «Удалённое»: удалённый объект месяц можно вернуть
// Объект лежит целиком, но его нигде не видно; срок вышел — стирается со всем своим. Проверка — Tests/DataDeletion.

enum ObjectTrash {
    /// Сколько дней ждём.
    static let days = 30
    private static let day: TimeInterval = 86_400

    /// Сколько дней осталось: в день удаления — 30, в последний — 1. Часы перевели назад — не больше тридцати.
    static func left(_ deleted: Date, now: Date = Date()) -> Int {
        let passed = max(0, now.timeIntervalSince(deleted))
        return max(0, days - Int(passed / day))
    }

    /// Чей срок вышел.
    static func expired(_ list: [UUID: Date], now: Date = Date()) -> [UUID] {
        list.filter { left($0.value, now: now) == 0 }.map(\.key).sorted { $0.uuidString < $1.uuidString }
    }
}
