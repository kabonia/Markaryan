import Foundation

// MARK: - Вернулись из «Настроек» — туда же, откуда ушли
// Доступ к камере включают в «Настройках», и iOS при этом обычно закрывает приложение: человек возвращался на «Дом», а обещанный
// скан не начинался. Запоминаем место перед уходом и открываем его один раз (Tests/Measure).

enum ReturnPlace {
    private static let key = "returnPlace"
    /// Дольше — человек уже забыл, зачем уходил.
    static let lifetime: TimeInterval = 15 * 60

    static func save(_ place: AppPlace, at date: Date = Date(), in defaults: UserDefaults = .standard) {
        // Прежнее место стираем и тогда, когда новое не запомнить: иначе вернёмся не туда.
        guard let name = name(of: place) else { return forget(in: defaults) }
        defaults.set(["place": name, "time": date.timeIntervalSince1970] as [String: Any], forKey: key)
    }

    /// Место, если уходили не позже 15 минут назад; второй раз — nil.
    static func take(at date: Date = Date(), in defaults: UserDefaults = .standard) -> AppPlace? {
        guard let saved = defaults.dictionary(forKey: key) else { return nil }
        defaults.removeObject(forKey: key)
        guard let name = saved["place"] as? String, let time = saved["time"] as? Double else { return nil }
        let age = date.timeIntervalSince1970 - time
        return age >= 0 && age < lifetime ? place(named: name) : nil
    }

    static func forget(in defaults: UserDefaults = .standard) { defaults.removeObject(forKey: key) }

    /// Места, которым нужна камера. Имена хранятся на диске — не менять.
    private static let places: [String: AppPlace] = [
        "scan": .scanRoom, "outline": .outlineFloor, "ruler": .ruler, "area": .area, "house": .houseOutside, "item": .item3D,
        "receipt": .scanReceipt, "barcode": .barcode, "remark": .newRemark(), "count": .countPhoto, "level": .level,
        "parcel": .parcel, "drawings": .drawings, "metal": .metalEstimate, "yard": .yardScan, "bubble": .bubbleLevel, "pile": .pile,
        "lens": .wallLens, "compare": .comparePlan, "walk": .walk, "remarks": .remarks, "calculators": .calculators,
    ]
    /// Места с вещью внутри: «contract-<номер>», «calculator-<какой>».
    private static let contract = "contract-", calculator = "calculator-"

    private static func name(of place: AppPlace) -> String? {
        switch place {
        case .newRemark: return "remark"
        case .contract(let id): return contract + id.uuidString
        case .calculator(let kind): return calculator + kind
        default: return places.first { $0.value == place }?.key
        }
    }

    private static func place(named name: String) -> AppPlace? {
        if name.hasPrefix(contract) { return UUID(uuidString: String(name.dropFirst(contract.count))).map { .contract($0) } }
        if name.hasPrefix(calculator) { return .calculator(String(name.dropFirst(calculator.count))) }
        return places[name]
    }
}
