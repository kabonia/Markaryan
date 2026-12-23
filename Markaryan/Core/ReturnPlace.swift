import Foundation

// MARK: - Вернулись из «Настроек» — туда же, откуда ушли
// Доступ к камере включают в «Настройках», и iOS при этом обычно закрывает приложение: человек возвращался на «Дом», а обещанный
// скан не начинался. Запоминаем место перед уходом и открываем его один раз (Tests/Measure).

enum ReturnPlace {
    private static let key = "return.place"
    /// Дольше — человек уже забыл, зачем уходил.
    static let lifetime: TimeInterval = 15 * 60

    static func save(_ place: AppPlace, at date: Date = Date(), in defaults: UserDefaults = .standard) {
        guard let name = name(of: place) else { return }
        defaults.set(["place": name, "time": date.timeIntervalSince1970] as [String: Any], forKey: key)
    }

    /// Место, если уходили не позже 15 минут назад; второй раз — nil.
    static func take(at date: Date = Date(), in defaults: UserDefaults = .standard) -> AppPlace? {
        guard let saved = defaults.dictionary(forKey: key) else { return nil }
        defaults.removeObject(forKey: key)
        guard let name = saved["place"] as? String, let time = saved["time"] as? Double else { return nil }
        let age = date.timeIntervalSince1970 - time
        return age >= 0 && age < lifetime ? places[name] : nil
    }

    static func forget(in defaults: UserDefaults = .standard) { defaults.removeObject(forKey: key) }

    /// Места, которым нужна камера. Имена хранятся на диске — не менять.
    private static let places: [String: AppPlace] = [
        "scan": .scanRoom, "outline": .outlineFloor, "ruler": .ruler, "area": .area, "house": .houseOutside, "item": .item3D,
        "receipt": .scanReceipt, "barcode": .barcode, "remark": .newRemark(), "count": .countPhoto, "level": .level,
    ]

    private static func name(of place: AppPlace) -> String? {
        if case .newRemark = place { return "remark" }
        return places.first { $0.value == place }?.key
    }
}
