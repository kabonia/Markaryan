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

    /// Цена ремонта комнаты в этом стиле. Есть своя комната — по её стенам и окнам; нет — по прямоугольной той же площади.
    static func make(style: DesignStyle, room: PhotoDesignRoom, plan: FloorPlan?, area: Double) -> StyleQuote? {
        let own: FloorPlan
        if let plan { own = plan } else {
            guard usualArea(room) != nil, area >= 1.5, area <= 200 else { return nil }
            let width = (area * 1.25).squareRoot()
            guard let made = FloorPlanBuilder.manual(name: room.title, width: width, depth: area / width) else { return nil }
            own = made
        }
        guard let design = OfflineDesigner.propose(plan: own, style: style.title, purpose: room.title, wishes: "") else { return nil }
        let total = StudioEstimate.make([(plan: own, proposal: design.placed(in: own))]).total
        guard total >= 1 else { return nil }
        // Тысячи: точнее по картинке не скажешь.
        return StyleQuote(total: (total / 1000).rounded() * 1000, area: own.netFloorArea)
    }
}
