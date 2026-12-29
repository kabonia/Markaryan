import Foundation

// MARK: - Доступ на время и «кто что делал»
// До какого дня пустить — готовыми словами; лента объекта: кто заходил, какую ссылку открывали и кто что поправил. Чьи правки,
// называет сервер (по отметкам записей, без содержимого), а что именно поменялось и как было, знает сам iPhone: он сравнивает объект
// до и после обмена. Поэтому любую такую правку можно вернуть. Чистая логика; проверка — Tests/ObjectPeople.

/// До какого дня открыт доступ.
enum AccessTerm {
    struct Choice: Equatable, Identifiable {
        /// Уже переведено: «До пятницы», «На неделю».
        var title: String
        /// Последняя минута; nil — без срока.
        var until: Date?
        var id: String { title }
    }

    /// Конец названного дня.
    static func end(of day: Date, calendar: Calendar = .current) -> Date {
        let start = calendar.startOfDay(for: day)
        return calendar.date(byAdding: DateComponents(day: 1, minute: -1), to: start) ?? day
    }

    /// Готовые сроки: до пятницы (в пятницу и выходные — до следующей), неделя, месяц, без срока. `latest` — день, дольше которого
    /// ссылка не живёт: сроков длиннее не предлагаем, а вместо «Без срока» — он сам.
    static func choices(now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current, latest: Date? = nil) -> [Choice] {
        var out: [Choice] = []
        if let friday = calendar.nextDate(after: calendar.startOfDay(for: now), matching: DateComponents(weekday: 6), matchingPolicy: .nextTime) {
            out.append(Choice(title: "До пятницы".tr, until: end(of: friday, calendar: calendar)))
        }
        if let week = calendar.date(byAdding: .day, value: 7, to: now) { out.append(Choice(title: "На неделю".tr, until: end(of: week, calendar: calendar))) }
        // Месяц — 30 дней, как у ссылок на сервере: иначе обещали бы на день больше.
        if let month = calendar.date(byAdding: .day, value: 30, to: now) { out.append(Choice(title: "На месяц".tr, until: end(of: month, calendar: calendar))) }
        guard let latest else { return out + [Choice(title: "Без срока".tr, until: nil)] }
        out.removeAll { calendar.startOfDay(for: $0.until ?? latest) >= calendar.startOfDay(for: latest) }
        return out + [Choice(title: String(format: "До %@".tr, ObjectPeople.day(latest, now: now, calendar: calendar, locale: locale)), until: latest)]
    }

    /// «Закроется сам: 2 января».
    static func line(_ until: Date?, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard let until else { return "" }
        if calendar.isDate(until, inSameDayAs: now) { return "Закроется сам сегодня вечером".tr }
        return String(format: "Закроется сам: %@".tr, ObjectPeople.day(until, now: now, calendar: calendar, locale: locale))
    }

    /// Что ответил сервер. Его день раньше просимого — у ссылки свой предел, и об этом надо сказать.
    static func answer(_ real: Date?, asked: Date?, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard let real else { return "Доступ без срока".tr }
        if let asked, calendar.startOfDay(for: asked) <= calendar.startOfDay(for: real) { return line(real, now: now, calendar: calendar, locale: locale) }
        return String(format: "Дольше нельзя: ссылка закроется %@. Нужно дольше — сделайте новую.".tr, ObjectPeople.day(real, now: now, calendar: calendar, locale: locale))
    }

    /// Для сервера.
    static func text(_ until: Date?) -> String? { until.map { ISO8601DateFormatter().string(from: $0) } }
}

/// Срок, который сервер прежней версии сам не соблюдёт: доступ закроет этот iPhone, когда приложение откроют.
struct LocalTerm: Codable, Equatable, Identifiable {
    /// `person` или `link` и метка.
    var kind: AccessClosing.Kind
    var target: String
    var object: UUID
    var title: String
    var host: String?
    var until: Date
    var id: String { target }
}

/// Чья правка: строка журнала сервера.
struct AccessEdit: Codable, Equatable {
    var version: Int
    var at: Date
    /// Метка человека и как он подписан.
    var who: String
    var name: String
    var owner = false
    var me = false
    /// Записи: «task:…», «plan:…», удалённые — с минусом.
    var what: [String] = []

    /// Из ответа сервера, новые первыми; прежний сервер журнала не ведёт — nil.
    static func read(_ json: [String: Any]) -> [AccessEdit]? {
        guard let list = json["log"] as? [[String: Any]] else { return nil }
        return list.compactMap { item in
            guard let at = ObjectPeople.date(item["at"]), let by = item["by"] as? [String: Any], let who = by["id"] as? String else { return nil }
            return AccessEdit(version: (item["v"] as? NSNumber)?.intValue ?? 0, at: at, who: who, name: by["name"] as? String ?? "", owner: by["owner"] as? Bool ?? false,
                              me: by["me"] as? Bool ?? false, what: item["what"] as? [String] ?? [])
        }
    }
}

/// Правка другого человека, которую увидел этот iPhone: что поменялось и как было.
struct SharedChange: Codable, Equatable, Identifiable {
    enum Kind: String, Codable { case added, changed, removed }

    var id = UUID()
    /// Ключ записи в объекте: «task:<id>», «plan:<id>», «budgetLimit».
    var key: String
    var kind: Kind
    /// Готовые слова: «Задача: купить клей», «Кухня: отделка и мебель».
    var title: String
    var at: Date
    /// Чья; пусто — сервер не сказал.
    var name = ""
    var owner = false
    /// Запись до и после, как в файле объекта; nil — её не было или больше нет.
    var before: Data?
    var after: Data?
    var undone = false
}

/// Лента «Кто что делал»: правки, входы и открытия ссылок вместе, новые сверху.
struct AccessFeed {
    struct Item: Identifiable, Equatable {
        enum Kind: Equatable { case change(UUID), visit, link }
        var id: String
        var kind: Kind
        /// «Лена», «Участник», «Мастеру: Артём».
        var who: String
        /// «Изменила»: «Кухня: отделка и мебель», «заходил в объект», «открывали ссылку».
        var what: String
        var at: Date
        var canUndo = false
        var undone = false
    }

    struct Day: Identifiable, Equatable { var day: Date; var items: [Item]; var id: Date { day } }

    static func items(changes: [SharedChange], list: AccessSnapshot?) -> [Item] {
        var out = changes.map { change -> Item in
            let verb = change.kind == .added ? "Новое: %@" : change.kind == .removed ? "Удалено: %@" : "Изменено: %@"
            return Item(id: change.id.uuidString, kind: .change(change.id), who: person(change.name, owner: change.owner), what: String(format: verb.tr, change.title), at: change.at,
                        canUndo: !change.undone, undone: change.undone)
        }
        for person in list?.others ?? [] {
            guard let seen = person.seenAt else { continue }
            // Рядом есть его правка — «заходил» ничего не добавляет.
            if out.contains(where: { $0.who == Self.person(person.name, owner: person.owner) && abs($0.at.timeIntervalSince(seen)) < 3600 }) { continue }
            out.append(Item(id: "seen-" + person.id, kind: .visit, who: Self.person(person.name, owner: person.owner), what: "Смотрел объект".tr, at: seen))
        }
        for link in list?.links.filter(\.bound) ?? [] {
            guard let opened = link.openedAt else { continue }
            out.append(Item(id: "link-" + link.key, kind: .link, who: link.name, what: "Открывали ссылку".tr, at: opened))
        }
        return out.sorted { $0.at > $1.at }
    }

    static func days(_ items: [Item], calendar: Calendar = .current) -> [Day] {
        Dictionary(grouping: items) { calendar.startOfDay(for: $0.at) }.map { Day(day: $0.key, items: $0.value) }.sorted { $0.day > $1.day }
    }

    static func person(_ name: String, owner: Bool) -> String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? (owner ? "Хозяин" : "Участник").tr : clean
    }

    /// Чья это правка: самая свежая строка журнала о такой записи; одна на всех — если правил только один человек.
    static func author(of key: String, removed: Bool, in log: [AccessEdit]) -> AccessEdit? {
        let others = log.filter { !$0.me }
        if let exact = others.first(where: { $0.what.contains(removed ? "-" + key : key) }) { return exact }
        return Set(others.map(\.who)).count == 1 ? others[0] : nil
    }
}
