import Foundation

// MARK: - Давальческое: кто покупает каждый материал и что это меняет в итоге
// Правило по виду материала (черновые / чистовые / оборудование), пометка в документе или ручной выбор — и причина
// видна у каждой строки. Итог в трёх цифрах: к оплате подрядчику, давальческие (платит заказчик), полная стоимость.

enum SupplyParty: String, Codable, CaseIterable, Identifiable {
    case contractor, client, undecided
    var id: String { rawValue }
    var title: String {
        switch self {
        case .contractor: return "Подрядчик"
        case .client: return "Заказчик (давальческое)"
        case .undecided: return "Не решено"
        }
    }
    var short: String {
        switch self {
        case .contractor: return "подрядчик"
        case .client: return "заказчик"
        case .undecided: return "не решено"
        }
    }
}

enum SupplyCategory: String, Codable, CaseIterable, Identifiable {
    case rough, finish, equipment
    var id: String { rawValue }
    var title: String {
        switch self {
        case .rough: return "Черновые"
        case .finish: return "Чистовые"
        case .equipment: return "Оборудование"
        }
    }
    var examples: String {
        switch self {
        case .rough: return "смеси, ГКЛ, кабель, трубы"
        case .finish: return "плитка, ламинат, краска, двери, розетки"
        case .equipment: return "сантехника, радиаторы, техника"
        }
    }
    /// Вид в середине фразы («правило: черновые — подрядчик») — свой ключ каталога, экран переводит подстановку.
    var short: String {
        switch self {
        case .rough: return "черновые"
        case .finish: return "чистовые"
        case .equipment: return "оборудование"
        }
    }

    // Короткие основы черновых — с границами: «щит» не в «защитный», «лент» не в «эквивалент», «узо» не в «узор»,
    // «кабель-канал» в названии плинтуса или розетки — не кабель (сам кабель-канал — черновой), «под бетон / под кирпич» —
    // фактура отделки, «автомат» после «машина» — техника («Автомат 16А для стиральной машины» — черновые),
    // «Смесит.» — смеситель; блок и профиль в названии двери или окна («Блок дверной», «Блоки оконные из ПВХ профилей») —
    // не черновые.
    private static let roughPattern = "подрозет|распаеч|гофр|грунт|клей|шпакл|шпатл|штукатур|смес(?!ит)|цпс|пескобетон|гкл|гвл|саморез|дюбел|маяк|кабел(?!ь[- ]?канал)|^кабель[- ]?канал|провод|труб|фитинг|гидроизол|(^|[^а-я])лент|пленк|утепл|минват|пена|герметик|подложк|сетк|уголок|фибр|арматур|(?<!под )бетон|(?<!под )кирпич|^(?!.*(?:двер|оконн)).*(?:блок|профил)|раствор|крестик|свп|(?<!за)щит|^(?!.*машин.*автомат).*автомат|(^|[^а-я])узо([^а-я]|$)|наливн|стеклохолст|песок|цемент|щебен|брус|фанер|осп|металлопрокат|опалубк"
    private static let equipmentPattern = "унитаз|инсталляц|ванн[аыу]?\\b|раковин|смесит|душев|трап|бойлер|водонагрев|котел|радиатор|кондиционер|сплит|полотенцесуш|мойк|варочн|духов|посудомо|стиральн|насос|счетчик|вентилятор|рекуператор"
    private static let finishPattern = "плитк|керамогранит|мозаик|ламинат|паркет|инженерн[а-я]* доск|кварцвинил|spc|линолеум|ковролин|обо[ия]\\b|обоев|краск|эмал|декоративн|двер|плинтус|наличник|затирк|розетк|выключател|рамк|светильник|люстр|спот|трек|карниз|подоконник|оконн|молдинг|галтел|столешниц|натяжн"

    /// Вид материала по названию; `recognized == false` — не распознан, считаем черновым.
    static func of(_ name: String) -> (category: SupplyCategory, recognized: Bool) {
        let n = SmetaMatch.normalize(name)
        if SmetaMatch.has(n, roughPattern) { return (.rough, true) }
        if SmetaMatch.has(n, equipmentPattern) { return (.equipment, true) }
        if SmetaMatch.has(n, finishPattern) { return (.finish, true) }
        return (.rough, false)
    }
}

/// Кто покупает материалы по умолчанию — для каждого вида.
struct SupplyRules: Codable, Equatable {
    var rough: SupplyParty = .contractor
    var finish: SupplyParty = .client
    var equipment: SupplyParty = .client
    subscript(_ category: SupplyCategory) -> SupplyParty {
        get {
            switch category {
            case .rough: return rough
            case .finish: return finish
            case .equipment: return equipment
            }
        }
        set {
            switch category {
            case .rough: rough = newValue
            case .finish: finish = newValue
            case .equipment: equipment = newValue
            }
        }
    }
}

/// Позиция закупки из сметы — то, что нужно для решения «кто покупает».
struct SupplyInput: Hashable {
    var key: String
    var name: String
    var unit: String
    var quantity: Double
    /// Цена за единицу в магазине (с НДС), ₽; 0 — нет цены.
    var unitPrice: Double
    /// Текст рядом с позицией в документе (примечание): там ищется «давальческий», «поставка заказчика».
    var note: String = ""
}

struct SupplyLine: Hashable, Identifiable {
    enum Reason: Hashable {
        case manual
        case document(SupplyParty)
        case rule(SupplyCategory, recognized: Bool)
    }
    var input: SupplyInput
    var party: SupplyParty
    var reason: Reason
    var category: SupplyCategory
    var id: String { input.key }
    var sum: Double { input.quantity * input.unitPrice }

    /// Почему так: «правило: чистовые — заказчик», «в документе: материал заказчика», «выбрано вручную».
    var why: SmetaText {
        switch reason {
        case .manual: return SmetaText("выбрано вручную")
        case .document(let party): return SmetaText(party == .client ? "в документе: материал заказчика" : "в документе: поставка подрядчика")
        case .rule(let category, let recognized):
            // Подстановки — ключи каталога: экран переводит и их.
            return recognized ? SmetaText("правило: %@ — %@", category.short, party.short)
                              : SmetaText("правило: %@ — %@ (вид не распознан)", category.short, party.short)
        }
    }
}

/// Как сервер сметы считает итог из материалов (server/src/smeta.js `totals`): НДС сверху — материалы без НДС магазина,
/// доставка процентом от материалов, непредвиденные от прямых затрат, затем налог сверху.
struct SupplyTaxParams: Equatable {
    /// Налог начисляется сверху (НДС, УСН 5 % / 7 %).
    var taxOnTop: Bool = false
    var taxRatePct: Double = 0
    /// НДС 22 % сверху: материалы входят в смету без НДС магазина.
    var materialsNetOfVAT: Bool = false
    /// Доставка процентом от материалов; 0 — доставка рейсами (не зависит от того, кто покупает).
    var deliveryPct: Double = 0
    var contingencyPct: Double = 5
}

struct SupplyTotals: Equatable {
    /// Итог сметы, если всё покупает подрядчик (как считает сервер).
    var estimateTotal: Double
    /// Сколько платить подрядчику без давальческих (с налогами и начислениями).
    var contractorPay: Double
    /// Давальческие материалы по магазинным ценам — платит заказчик сам.
    var clientMaterials: Double
    /// Материалы, по которым не решено, кто покупает (пока считаются у подрядчика).
    var undecided: Double
    var full: Double { contractorPay + clientMaterials }
}

enum SupplySplit {
    static func lines(_ inputs: [SupplyInput], rules: SupplyRules, overrides: [String: SupplyParty]) -> [SupplyLine] {
        inputs.map { input in
            let (category, recognized) = SupplyCategory.of(input.name)
            if let manual = overrides[input.key] { return SupplyLine(input: input, party: manual, reason: .manual, category: category) }
            if let marked = documentMark(input.name + " " + input.note) {
                return SupplyLine(input: input, party: marked, reason: .document(marked), category: category)
            }
            return SupplyLine(input: input, party: rules[category], reason: .rule(category, recognized: recognized), category: category)
        }
    }

    /// Пометка в тексте позиции: «давальческий», «материал заказчика» — заказчик; «поставка подрядчика» — подрядчик.
    static func documentMark(_ text: String) -> SupplyParty? {
        let s = SmetaMatch.normalize(text)
        if SmetaMatch.has(s, "давальч|материал[а-я]* заказчика|поставк[а-я]* заказчика|заказчиком|силами заказчика|(^|[^а-я])мз([^а-я]|$)") { return .client }
        if SmetaMatch.has(s, "материал[а-я]* подрядчика|поставк[а-я]* подрядчика|силами подрядчика") { return .contractor }
        return nil
    }

    /// Сколько итог сметы уменьшится, если материалы на `retail` ₽ (цены магазина) покупает заказчик.
    static func totalReduction(retail: Double, tax: SupplyTaxParams) -> Double {
        guard retail > 0 else { return 0 }
        let materials = tax.materialsNetOfVAT ? retail / (1 + tax.taxRatePct / 100) : retail
        let direct = materials * (1 + tax.deliveryPct / 100)
        let subtotal = direct * (1 + tax.contingencyPct / 100)
        return tax.taxOnTop ? subtotal * (1 + tax.taxRatePct / 100) : subtotal
    }

    static func totals(estimateTotal: Double, lines: [SupplyLine], tax: SupplyTaxParams) -> SupplyTotals {
        let client = lines.filter { $0.party == .client }.reduce(0) { $0 + $1.sum }
        let undecided = lines.filter { $0.party == .undecided }.reduce(0) { $0 + $1.sum }
        let pay = max(0, estimateTotal - totalReduction(retail: client, tax: tax))
        return SupplyTotals(estimateTotal: estimateTotal, contractorPay: pay, clientMaterials: client, undecided: undecided)
    }

    /// Список для заказчика: давальческое одним текстом — в мессенджер или магазину.
    static func clientList(title: String, lines: [SupplyLine], format: (Double) -> String, money: (Double) -> String,
                           translate: (String) -> String = { $0 }) -> String {
        let items = lines.filter { $0.party == .client }
        guard !items.isEmpty else { return "" }
        var out = [SmetaText("%@: что купить заказчику", title).render(translate)]
        for line in items { out.append("• \(line.input.name) — \(format(line.input.quantity)) \(line.input.unit)") }
        out.append(SmetaText("Ориентир: %@", money(items.reduce(0) { $0 + $1.sum })).render(translate))
        return out.joined(separator: "\n")
    }
}
