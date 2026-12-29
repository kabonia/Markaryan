import Foundation

// MARK: - Объекты и списки приложения: прочитать с диска
// Чистая часть запуска `AppStore`: что прочиталось, что отложить до первой записи и какой объект открыть. Прежние данные читаются здесь
// же, поэтому проверяется на настоящем образце прошлой сборки (Tests/Upgrade).

enum SavedObjects {
    static let key = "projectWorkspaces"
    /// Поля единственного объекта у прежних версий: по файлу на поле.
    static let single = ["passport", "checklistDone", "diary", "milestones", "budgetItems", "projectPhotos", "projectTasks", "floorPlans"]

    /// Одна запись. Не прочиталась (например, после обновления формата) — сохраняем копию, чтобы следующая запись не стёрла данные
    /// насовсем; их можно восстановить.
    static func value<T: Decodable>(_ key: String) -> T? {
        guard let data = StoreFiles.read(key) else { return nil }
        do { return try JSONDecoder().decode(T.self, from: data) } catch {
            StoreFiles.keep(data, key: key)
            print("[storage] \(key): не прочиталось (\(error)); копия сохранена")
            return nil
        }
    }

    /// Списки (комнаты, расчёты, фото…) читаются поштучно: одна испорченная запись не обнуляет весь список.
    /// Пропущенное при чтении (и внутри объекта — комната, задача; LossyDecoding) — повод сохранить копию исходных данных.
    static func list<E: Decodable>(_ key: String) -> [E]? { StoreFiles.read(key).flatMap { list($0, key: key) } }

    private static func list<E: Decodable>(_ data: Data, key: String) -> [E]? {
        LossyDecoding.dropped = 0
        if let all = try? JSONDecoder().decode([E].self, from: data) {
            if LossyDecoding.dropped > 0 { StoreFiles.keep(data, key: key) }
            return all
        }
        StoreFiles.keep(data, key: key)
        return (try? JSONDecoder().decode([StoredItem<E>].self, from: data))?.compactMap(\.value)
    }

    /// Все объекты. Есть и файл, и более новая копия в настройках (прошлая запись в файл не удалась) — верим копии. Но если в ней пусто,
    /// а в файле данные, то данным: пустую копию могла оставить прежняя сборка, которую iOS подняла до разблокировки iPhone.
    static func all() -> [ProjectWorkspace] {
        let newest: [ProjectWorkspace] = list(key) ?? []
        guard StoreFiles.defaults.object(forKey: key) != nil, newest.allSatisfy(\.isBlank), let data = StoreFiles.written(key) else { return newest }
        let filed: [ProjectWorkspace] = list(data, key: key) ?? []
        return filed.allSatisfy(\.isBlank) ? newest : filed
    }

    /// Какой объект открыть: тот же, что в прошлый раз; его уже нет — первый.
    static func active(_ objects: [ProjectWorkspace], saved: String?) -> ProjectWorkspace? {
        let id = saved.flatMap(UUID.init(uuidString:))
        return objects.first { $0.id == id } ?? objects.first
    }
}

extension ProjectWorkspace {
    /// «Мой бюджет» и работы комнат прежние версии держали в настройках этого iPhone — в объект. true — что‑то переехало.
    mutating func adoptSettings(limit: Double, works legacy: (UUID) -> RoomWorks?) -> Bool {
        var isMoved = false
        if budgetLimit == nil, limit > 0 {
            budgetLimit = limit
            isMoved = true
        }
        for plan in floorPlans where roomWorks?[plan.id.uuidString] == nil {
            guard let old = legacy(plan.id) else { continue }
            var all = roomWorks ?? [:]
            all[plan.id.uuidString] = old
            roomWorks = all
            isMoved = true
        }
        return isMoved
    }
}
