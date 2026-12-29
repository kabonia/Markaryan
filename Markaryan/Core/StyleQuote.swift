import Foundation

// MARK: - «Пять стилей сразу» и цена каждого: тот же расчёт, что у сметы комнаты, — по вашим размерам, городу и уровню ремонта
// Чистый Foundation (Tests/Dizain).

enum PhotoStyles {
    /// Пять заметно разных стилей; `first` — тот, что человек выбирал раньше, встаёт первым вместо последнего.
    static func five(first: String? = nil) -> [String] {
        let base = ["scandi", "loft", "minimal", "artdeco", "japandi"]
        guard let first, DesignStyle.all.contains(where: { $0.id == first }) else { return base }
        return Array(([first] + base.filter { $0 != first }).prefix(5))
    }

    /// Каких стилей из пяти у этого фото ещё нет: не вышли — рисуем только их, второй раз за готовые не платим.
    static func missing(_ wanted: [String], made: [String]) -> [String] { wanted.filter { !made.contains($0) } }
}

struct StyleQuote: Equatable {
    /// Работа, материалы и мебель, ₽.
    let total: Double
    /// Площадь пола, на которую посчитано, м².
    let area: Double

    /// Обычная площадь, пока свою не указали: на ценнике так и написано — «на 18 м²».
    static func usualArea(_ room: PhotoDesignRoom) -> Double? {
        switch room {
        case .kitchen: return 11
        case .bathroom: return 4.5
        case .living: return 18
        case .bedroom: return 14
        case .kids: return 13
        case .hall: return 6
        case .balcony, .facade, .other: return nil
        }
    }

    /// Чем стиль отличается в деньгах: пол, стены и одна акцентная стена — материалами каталога, цены у них свои.
    /// Мебель у всех стилей одинаковая по цене: насколько диван в лофте дороже, честно не знаем.
    static func finish(_ style: String, wet: Bool) -> (floor: String, walls: String, accent: String?) {
        if wet {
            switch style {
            case "scandi": return ("tile-white", "tile-metro", nil)
            case "loft": return ("concrete", "tile-metro", nil)
            case "artdeco", "neoclassic": return ("marble", "tile-marble", nil)
            case "minimal", "japandi", "contemporary": return ("microcement", "tile-square", nil)
            case "mediterranean": return ("tile-azulejo", "tile-square", nil)
            default: return ("tile-white", "tile-square", nil)
            }
        }
        switch style {
        case "scandi": return ("oak-light", "", nil)
        case "loft": return ("loft", "", "brick-red")
        case "minimal": return ("microcement", "", nil)
        case "japandi": return ("walnut", "", nil)
        case "artdeco": return ("marble", "", "panel-walnut")
        case "mediterranean": return ("tile-azulejo", "", nil)
        default: return ("oak", "", nil)
        }
    }

    /// Цена ремонта комнаты в этом стиле. Есть своя комната — по её стенам и окнам; нет — по прямоугольной той же площади.
    /// `options` — город, уровень и черновые работы, как в смете комнаты.
    static func make(style: DesignStyle, room: PhotoDesignRoom, plan: FloorPlan?, area: Double, options: StudioEstimate.Options? = nil) -> StyleQuote? {
        let own: FloorPlan
        if let plan { own = plan } else {
            guard usualArea(room) != nil, area >= 1.5, area <= 200 else { return nil }
            let width = (area * 1.25).squareRoot()
            guard let made = FloorPlanBuilder.manual(name: room.title, width: width, depth: area / width) else { return nil }
            own = made
        }
        guard var design = OfflineDesigner.propose(plan: own, style: style.title, purpose: room.title, wishes: "") else { return nil }
        // Щит, подъём и мусор — на всю квартиру, в цену комнаты они не входят.
        func price(_ design: DesignProposal) -> Double {
            StudioEstimate.make([(plan: own, proposal: design.placed(in: own))], options: options).lines
                .filter { $0.roomID != StudioEstimate.objectRoomID }.reduce(0) { $0 + $1.total }
        }
        let look = finish(style.id, wet: room == .bathroom)
        design.floor.pattern = look.floor
        design.walls.pattern = look.walls
        var total = price(design)
        guard total >= 1 else { return nil }
        if let accent = look.accent {
            // Акцентная стена — одна, самая длинная: её доля в разнице между «все стены такие» и «все крашеные».
            var full = design
            full.walls.pattern = accent
            let walls = own.outlineWalls.map(\.length), sum = walls.reduce(0, +)
            if sum > 0, let longest = walls.max() { total += (price(full) - total) * longest / sum }
        }
        // Тысячи: точнее по картинке не скажешь.
        return StyleQuote(total: (total / 1000).rounded() * 1000, area: own.netFloorArea)
    }
}
