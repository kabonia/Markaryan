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

    /// Сначала забираем то, чего здесь нет, потом отправляем своё. `closing` — коды копий, которые ждут закрытия.
    static func steps(remote: [Remote], local: [Local], marks: [String: Mark], closing: Set<String> = []) -> [Step] {
        var steps: [Step] = away(remote, local, closing).map(Step.add)
        for item in local where !item.shared && !item.blank && !item.removed {
            let copy = remote.first { $0.object == item.id }
            // На сервере объект общий, а этот iPhone о коде не знает: обмен по коду наладит ObjectSync.
            if let copy, copy.isShared { steps.append(.add(copy)); continue }
            // Код другой — прежнюю копию закрыли, а объект вернули: отметка о ней уже ни о чём.
            guard let mark = marks[item.id.uuidString], copy == nil || copy?.code == mark.code else { steps.append(.exchange(item.id)); continue }
            if mark.gone { continue }
            guard let copy else { steps.append(.gone(item.id)); continue }
            if copy.version > mark.version || item.print != mark.print { steps.append(.exchange(item.id)) }
        }
        return steps
    }

    /// Сколько объектов аккаунта здесь ещё не открыто.
    static func missing(remote: [Remote], local: [Local], closing: Set<String> = []) -> Int { away(remote, local, closing).count }

    /// Есть в аккаунте, а здесь нет. Объект удалили здесь, а его копию ещё не закрыли (не было связи) — он не вернётся.
    private static func away(_ remote: [Remote], _ local: [Local], _ closing: Set<String>) -> [Remote] {
        let here = Set(local.map(\.id))
        return remote.filter { item in !closing.contains(item.code) && item.object.map { !here.contains($0) } ?? false }
    }
}

extension AccountObjects {
    /// «В архиве» или уже нет и с какого времени: уходит только в копию своего аккаунта.
    struct Shelf: Equatable {
        static let key = "archive"
        var on: Bool
        /// Секунды с 1970 года.
        var at: Int

        var json: [String: Any] { ["on": on, "at": at] }

        init(on: Bool, at: Int) { self.on = on; self.at = at }
        init?(json: Any?) {
            guard let body = json as? [String: Any], let on = body["on"] as? Bool, let at = (body["at"] as? NSNumber)?.intValue else { return nil }
            self.init(on: on, at: at)
        }

        /// Отметка поставлена позже своей; своей нет — верим этой.
        func beats(_ mine: Shelf?) -> Bool { mine.map { at > $0.at } ?? true }
    }
}
