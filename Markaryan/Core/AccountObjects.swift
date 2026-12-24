import Foundation

// MARK: - Объекты аккаунта: что сделать, чтобы на всех телефонах человека было одно и то же
// Человек вошёл — копия каждого объекта лежит на сервере под его аккаунтом: комнаты, деньги, работы. Без фото, файлов и того, что по
// таблице `SharedObject` остаётся в телефоне. Здесь — только решения (Tests/SignIn); обмен — ObjectKeeper.swift. Объекты, которыми
// поделились по коду, обмениваются сами (ObjectSync.swift).

enum AccountObjects {
    /// Объект аккаунта на сервере.
    struct Remote: Decodable, Equatable, Sendable {
        var code: String
        var id: String
        var version: Int
        /// Свой, а не открытый по чужому коду.
        var owner: Bool
        /// Людей вместе с хозяином: больше одного — объект общий.
        var members: Int

        var object: UUID? { UUID(uuidString: id) }
        var isShared: Bool { !owner || members > 1 }
    }

    /// Объект на этом iPhone.
    struct Local: Equatable, Sendable {
        var id: UUID
        /// Обменивается по коду, без нас.
        var shared = false
        /// Пустой, заведённый приложением: хранить нечего.
        var blank = false
        /// Лежит в «Удалённом».
        var removed = false
        /// Отпечаток того, что ушло бы на сервер.
        var print = ""
    }

    /// Что мы знаем о копии на сервере.
    struct Mark: Codable, Equatable, Sendable {
        var code: String
        var version: Int
        /// Отпечаток отправленного: не изменился — не отправляем.
        var print: String
        /// Копию удалили на другом телефоне: здесь объект остаётся, но обратно в аккаунт сам не возвращается.
        var gone = false
    }

    enum Step: Equatable, Sendable {
        /// Есть в аккаунте, а здесь нет — открыть.
        case add(Remote)
        /// Отправить своё и забрать чужое.
        case exchange(UUID)
        /// Удалили на другом телефоне.
        case gone(UUID)
    }

    /// Сначала забираем то, чего здесь нет, потом отправляем своё.
    static func steps(remote: [Remote], local: [Local], marks: [String: Mark]) -> [Step] {
        let here = Set(local.map(\.id))
        var steps: [Step] = remote.compactMap { item in item.object.flatMap { here.contains($0) ? nil : .add(item) } }
        for item in local where !item.shared && !item.blank && !item.removed {
            let copy = remote.first { $0.object == item.id }
            // На сервере объект общий, а этот iPhone о коде не знает: обмен по коду наладит ObjectSync.
            if let copy, copy.isShared { steps.append(.add(copy)); continue }
            guard let mark = marks[item.id.uuidString] else { steps.append(.exchange(item.id)); continue }
            if mark.gone { continue }
            guard let copy else { steps.append(.gone(item.id)); continue }
            if copy.version > mark.version || item.print != mark.print { steps.append(.exchange(item.id)) }
        }
        return steps
    }

    /// Сколько объектов аккаунта здесь ещё не открыто.
    static func missing(remote: [Remote], local: [Local]) -> Int {
        let here = Set(local.map(\.id))
        return remote.filter { $0.object.map { !here.contains($0) } ?? false }.count
    }
}
