import Foundation

// MARK: - Смета дома по обмеру: анкета с размерами из «Дома снаружи», чьи будут цены, прежние свои цены
// Чистый Foundation (Tests/RepairQuote/Doc). Сохранение — `AppStore.keepEstimate(_:_:house:from:)`: у сметы остаётся номер обмера,
// и на странице дома видна последняя сумма.

extension HouseParams {
    /// Анкета по обмеру: длина, ширина, этажи по высоте карниза, крыша, кровля и фасад по фото. Чего обмер не знает — обычное.
    init(measured result: HouseResult) {
        self.init()
        func tenth(_ x: Double) -> Double { (x * 10).rounded() / 10 }
        if let a = result.footprint?.length?.value, let b = result.footprint?.gableWidth?.value, a > 0, b > 0 {
            length = tenth(max(a, b))
            width = tenth(min(a, b))
        }
        if let eave = result.eaveHeight?.value, eave > 0 {
            floors = min(3, max(1, Int((eave / 2.9).rounded())))
            floorHeights = Array(repeating: tenth(min(8, max(2.2, eave / Double(floors)))), count: 3)
        }
        let roofs = ["hip", "half_hip", "flat"]
        setRoof(roofs.first { $0 == result.roof?.type } ?? "gable")
        if let degrees = result.roof?.pitchDeg?.value { pitch = min(60, max(10, (degrees / 5).rounded() * 5)) }
        if !flatRoof { roofCover = Self.first(Self.coverWords, in: result.roof?.byPhoto?.covering) ?? "metaltile" }
        if let seen = Self.first(Self.facadeWords, in: result.roof?.byPhoto?.facade) { facade = seen }
    }

    /// Дом считают ещё раз: размеры, крыша и отделка — с макета (`self`), а фундамент, стены, инженерия и запас — как человек ответил
    /// в прошлой смете этого дома.
    func keepingAnswers(of old: HouseParams) -> HouseParams {
        var p = old
        p.length = length
        p.width = width
        p.floors = floors
        p.floorHeights = floorHeights
        p.roof = roof
        p.pitch = pitch
        p.roofCover = roofCover
        p.facade = facade
        // Крыша стала другой — плоскую утепляют иначе, чем скатную.
        if flatRoof != old.flatRoof { p.roofInsulation = roofInsulation }
        return p
    }

    private static func first(_ words: [(String, [String])], in text: String?) -> String? {
        let text = (text ?? "").lowercased()
        return words.first { $0.1.contains { text.contains($0) } }?.0
    }
    /// Что увидел ИИ на фото → вариант анкеты; порядок важен: «клинкерный кирпич» — клинкер, «металлосайдинг» — не сайдинг.
    private static let coverWords: [(String, [String])] = [
        ("softroof", ["гибк", "мягк", "shingle"]), ("profroof", ["профн", "корруг"]), ("seamroof", ["фальц", "seam"]),
        ("ceramic", ["керамич", "ceramic", "clay"]), ("cement", ["цемент", "concrete"]), ("composite", ["композит", "composite"]), ("ondulin", ["ондулин", "ondulin"]),
    ]
    private static let facadeWords: [(String, [String])] = [
        ("clinker", ["клинкер", "clinker"]), ("facing", ["кирпич", "brick"]), ("metal_siding", ["металлосайдинг", "metal siding"]), ("siding", ["сайдинг", "siding"]),
        ("porcelain", ["керамогранит", "porcelain"]), ("fibrocement", ["фиброцемент", "fibre", "fiber"]), ("planken", ["планкен", "дерев", "wood"]),
        ("paint", ["краск", "окраш", "paint"]), ("bark", ["штукатур", "plaster"]),
    ]
}

extension DocEstimateResult.PriceFacts {
    /// Чьи цены возьмёт сервер — строка анкеты дома и навеса до расчёта (уже переведено): «Бесплатно · цены города, декабрь 2026».
    /// `facts` nil — сервер не ответил: обещаем только то, что знаем, — «Бесплатно».
    static func freeText(_ facts: DocEstimateResult.PriceFacts?, city: String, locale: Locale = PriceText.appLocale) -> String {
        let free = PriceText.tr("Бесплатно")
        guard let facts else { return free }
        guard PriceCity(city: city).isChosen, let near = facts.city, PriceCity(city: near).isChosen else { return free + " · " + PriceText.tr("по средним ценам") }
        guard RegionPriceFactor.key(near) == RegionPriceFactor.key(city) else {
            return free + " · " + String(format: PriceText.tr("цены ближайшего города: %@"), PriceText.tr(near))
        }
        let month = DocEstimateResult.month(facts.updatedAt ?? "", locale: locale)
        return free + " · " + (month.isEmpty ? PriceText.tr("цены вашего города") : String(format: PriceText.tr("цены вашего города, %@"), month))
    }
}

/// Свои цены из прежней «Сметы дома» (ключи «estimate.house.<код>» в ценах объекта): того экрана больше нет, а цены человек
/// вписывал сам. Предлагаем один раз: «Ваши прежние цены: 4 · Применить». Берём только те, что означают то же самое за ту же единицу.
enum HouseOldPrices {
    static let prefix = "estimate.house."

    /// Код → начало названия строки в новой смете; работа и материал — отдельно. `scale` — другая единица: килограмм → тонна.
    private static let table: [(code: String, labor: String?, material: String?, scale: Double)] = [
        ("survey", "Геодезическая разбивка", nil, 1),
        ("excavation", "Разработка грунта экскаватором", nil, 1),
        ("concrete", nil, "Бетон товарный", 1),
        ("rebar", nil, "Арматура А500С", 1_000),
        ("waterproofing", "Гидроизоляция фундамента", "Гидроизоляция рулонная", 1),
        ("pump", "Аренда автобетононасоса", nil, 1),
        ("roof", "Монтаж стропильной системы", nil, 1),
        ("covering", "Монтаж кровельного покрытия", nil, 1),
        ("windows", "Монтаж пластиковых окон", "Окно ПВХ", 1),
        ("electric", "Электромонтажные работы", "Электрика: кабель", 1),
        ("septic", "Установка септика", "Септик", 1),
    ]

    /// Прежние цены, которые подходят строкам этой сметы, — ключи `SmetaPriceKey`: добавить в `SmetaWorkspace.ownPrices`.
    static func matching(_ overrides: [String: WorkPriceOverride], in result: DocEstimateResult) -> [String: Double] {
        let works = result.sections.flatMap(\.items)
        var out: [String: Double] = [:]
        for row in table {
            guard let old = overrides[prefix + row.code] else { continue }
            if let name = row.labor, let price = old.labor, price >= 0 {
                for work in works where work.name.hasPrefix(name) { out[SmetaPriceKey.work(work)] = price }
            }
            if let name = row.material, let price = old.material, price >= 0 {
                for item in works.flatMap(\.materials) where item.name.hasPrefix(name) {
                    out[SmetaPriceKey.material(name: item.name, unit: item.unit)] = price * row.scale
                }
            }
        }
        return out
    }
}
