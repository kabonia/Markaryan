import Foundation

// MARK: - Отделка дома: одна на весь дом
//
// Фасад, кровлю и рамы человек выбирает на странице «Дом снаружи», в 3D‑студии или в «Доме из комнат», а считает по ним
// смета. Поэтому выбор хранится у дома, а не у экрана: UserDefaults «twinLook.<ключ дома>», формат прежний (пять строк) —
// выбранное в старых версиях не теряется. Только Foundation (Tests/HouseScans); цвета — в TwinLook.

struct HouseFinish: Equatable {
    var facade: TwinFacade
    var wallColor: Int
    var covering: TwinCovering
    var roofColor: Int
    var frameColor: Int

    var words: [String] { [facade.rawValue, String(wallColor), covering.rawValue, String(roofColor), String(frameColor)] }

    init(facade: TwinFacade, wallColor: Int, covering: TwinCovering, roofColor: Int, frameColor: Int) {
        self.facade = facade
        self.wallColor = wallColor
        self.covering = covering
        self.roofColor = roofColor
        self.frameColor = frameColor
    }

    init?(words: [String]) {
        guard words.count == 5, let facade = TwinFacade(rawValue: words[0]), let wall = Int(words[1]),
              let covering = TwinCovering(rawValue: words[2]), let roof = Int(words[3]), let frame = Int(words[4]),
              wall >= 0, roof >= 0, frame >= 0 else { return nil }
        self.init(facade: facade, wallColor: wall, covering: covering, roofColor: roof, frameColor: frame)
    }

    // MARK: Слова сметы дома (HouseOptions)

    /// Отделка фасада в анкете «Смета дома».
    var estimateFacade: String {
        switch facade {
        case .plaster: return "bark"
        case .siding: return "siding"
        case .brick: return "facing"
        case .blockhouse: return "planken"
        }
    }
    /// Покрытие кровли в анкете «Смета дома».
    var estimateCovering: String {
        switch covering {
        case .metaltile: return "metaltile"
        case .profroof: return "profroof"
        case .seam: return "seamroof"
        case .softroof: return "softroof"
        }
    }
}

enum HouseFinishStore {
    private static let prefix = "twinLook."

    /// Первый сохранённый выбор из ключей дома: свой (`HouseResult.key`), затем прежний — по форме контура.
    static func load(_ keys: [String], defaults: UserDefaults = .standard) -> HouseFinish? {
        for key in keys where !key.isEmpty {
            if let words = defaults.stringArray(forKey: prefix + key), let finish = HouseFinish(words: words) { return finish }
        }
        return nil
    }

    static func save(_ finish: HouseFinish, key: String, defaults: UserDefaults = .standard) {
        guard !key.isEmpty else { return }
        defaults.set(finish.words, forKey: prefix + key)
    }
}

extension HouseTwin {
    /// Прежний ключ дома — по месту и форме контура: на нём держатся убранные окна, предметы на участке и старый выбор отделки.
    var shapeKey: String {
        "\(Int((worldOrigin.x * 100).rounded()))_\(Int((worldOrigin.z * 100).rounded()))_\(polygon.count)"
    }
}
