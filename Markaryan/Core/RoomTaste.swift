import Foundation

// MARK: - Лист стиля: «Как в гостиной» и вкусы из памяти помощника
// Чистый Foundation (Tests/Room): что предложить и что дописать в пожелания. Собирает для экрана — `AppStore.designHints`.

/// Дизайн другой комнаты, который можно повторить: стиль, пол и цвет стен её выбранного варианта.
struct RoomExample: Identifiable, Equatable {
    /// Комната‑образец: подпись — «Как в комнате «Гостиная»», картинка — `AppStore.roomPicture`.
    let id: FloorPlan.ID
    let name: String
    let style: String
    let floor: DesignFinish
    let walls: DesignFinish

    /// Комнаты с готовым дизайном, кроме `room`; у кого дизайн новее — первой. Без стиля повторять нечего.
    static func list(for room: FloorPlan.ID?, in plans: [FloorPlan]) -> [RoomExample] {
        let ready = plans.compactMap { plan -> (plan: FloorPlan, design: DesignProposal)? in
            guard plan.id != room, let design = plan.chosenProposal, !design.style.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return (plan, design)
        }
        return ready.sorted { $0.design.createdAt > $1.design.createdAt }
            .map { RoomExample(id: $0.plan.id, name: $0.plan.name, style: $0.design.style, floor: $0.design.floor, walls: $0.design.walls) }
    }

    /// Для ИИ: отделка — как там, а мебель он подберёт под эту комнату.
    var wish: String {
        func part(_ title: String, _ finish: DesignFinish) -> String? {
            guard !finish.material.isEmpty else { return nil }
            let text = "\(title) — \(finish.material)"
            return finish.color.isEmpty ? text : text + " (\(finish.color))"
        }
        let surfaces = [part("пол", floor), part("стены", walls)].compactMap { $0 }
        let start = "Сделай как в комнате «\(name)»"
        return surfaces.isEmpty ? start + "." : "\(start): \(surfaces.joined(separator: ", "))."
    }
}

enum DesignTastes {
    /// Вкусы среди того, что помнит помощник: «любит тёплое дерево», «без ковров». Имя, телефон, «ремонт начнём в марте» и
    /// «стены 2,7 м» — не про вкус.
    static func pick(_ facts: [String], limit: Int = 6) -> [String] {
        var known = Set<String>()
        return Array(facts.filter { fact in
            let text = " " + fact.lowercased().replacingOccurrences(of: "ё", with: "е") + " "
            return fact.count <= 90 && text.filter(\.isNumber).count < 4 && likes.contains { text.contains($0) } && subjects.contains { text.contains($0) }
                && known.insert(text).inserted
        }.prefix(limit))
    }

    /// Пожелания для ИИ: что написал человек, образец и вкусы, которые он не снял.
    static func wishes(_ typed: String, example: RoomExample? = nil, tastes: [String] = []) -> String {
        func closed(_ text: String) -> String { text.last.map { ".!?…".contains($0) } == true ? text : text + "." }
        var parts = [typed.trimmingCharacters(in: .whitespacesAndNewlines), example?.wish ?? ""].filter { !$0.isEmpty }.map(closed)
        if !tastes.isEmpty { parts.append("Вкусы хозяев: " + tastes.joined(separator: "; ") + ".") }
        return parts.joined(separator: " ")
    }

    /// Как говорят о вкусе и о чём бывает вкус в интерьере — на языках приложения, основами слов.
    private static let likes = ["люб", "нрав", "предпоч", "обожа", "ненавид", "хоч", "хот", " без ", "like", "love", "prefer", "hate", "want", " no ", "without",
                                "gust", "encant", "prefier", "odia", "quier", " sin ", "喜欢", "喜歡", "偏好", "讨厌", "不要", "爱"]
    private static let subjects = ["дерев", "дуб", "орех", "цвет", "тон", "светл", "темн", "тепл", "холодн", "яркий", "ярк", "бел", "сер", "беж", "черн", "зелен", "син",
                                   "ков", "штор", "плитк", "обои", "обоев", "стил", "минимал", "лофт", "сканд", "классик", "уют", "металл", "стекл", "мрамор", "кирпич",
                                   "мебел", "диван", "ламп", "свет", "паркет", "ламинат",
                                   "wood", "oak", "colo", "light", "dark", "warm", "white", "grey", "gray", "beige", "black", "carpet", "rug", "curtain", "tile",
                                   "wallpaper", "style", "loft", "scandi", "cozy", "cosy", "metal", "glass", "marble", "brick", "furniture", "sofa", "lamp",
                                   "madera", "roble", "claro", "oscuro", "cálid", "blanco", "gris", "negro", "alfombra", "cortina", "azulejo", "papel pintado", "estilo",
                                   "acogedor", "vidrio", "mármol", "ladrillo", "mueble", "sofá", "lámpara",
                                   "木", "色", "暖", "地毯", "窗帘", "瓷砖", "壁纸", "风格", "玻璃", "大理石", "砖", "家具", "沙发", "灯"]
}
