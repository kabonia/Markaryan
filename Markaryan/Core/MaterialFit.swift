import Foundation

// MARK: - «Подойдёт или нет» и «Нет в наличии? Замена»
//
// Судим по свойствам, а не по названию: чего боится материал и где он будет стоять. Правила — общеизвестные (классы клея C1 и C2,
// гипс и сырость, сечение кабеля). Чего правило не знает — так и говорим: «проверьте на упаковке». Ключи слов — русские, перевод
// делает экран. Только Foundation: проверяется Tests/Shopping.

enum MaterialFit {
    /// Что это за материал: заменяют только внутри одного вида.
    enum Family: String, CaseIterable, Sendable {
        case tileGlue, grout, plaster, putty, drywall, paint, floor, sealant, cable, levelling, waterproof, primer
    }

    enum Verdict: Equatable, Sendable {
        case fits
        /// Не годится: почему (ключ) и что искать вместо (ключ).
        case no(reason: String, look: String)
        /// Это другой товар.
        case other
        /// По надписи не понять.
        case unknown
    }

    /// Готовая замена. `ratio` — во сколько раз больше весом нужно по сравнению с прежним.
    struct Swap: Equatable, Identifiable, Sendable {
        var name: String
        var why: String
        var fits = true
        var ratio = 1.0
        /// Цена этого товара, если её уже нашли, — за ту же упаковку, что в закупке.
        var price: Double? = nil
        var shop: String? = nil
        var url: String? = nil
        var id: String { name + (shop ?? "") }
    }

    private static func plain(_ text: String) -> String { ShoppingClassifier.normalized(text) }
    private static func has(_ text: String, _ words: [String]) -> Bool { words.contains { text.contains($0) } }

    static func family(_ name: String) -> Family? {
        let text = plain(name)
        if has(text, ["гидроизол"]) { return .waterproof }
        if has(text, ["затирк", "фуга"]) { return .grout }
        if has(text, ["клей", "клея"]), has(text, ["плит", "керамо", "мозаик"]) || has(text, ["ceresit cm", "церезит cm", "см 11", "cm 1", "литокол", "litokol", "юнис"]) { return .tileGlue }
        if has(text, ["шпатл", "шпакл"]) { return .putty }
        if has(text, ["штукатур"]), !has(text, ["сетк", "маяк", "правил"]) { return .plaster }
        if has(text, ["гипсокартон", "гкл", "гвл"]), !has(text, ["профил", "саморез", "клей"]) { return .drywall }
        if has(text, ["грунт", "бетоноконтакт"]) { return .primer }
        if has(text, ["краск", "водоэмульс"]), !has(text, ["валик", "кист", "кювет"]) { return .paint }
        if has(text, ["наливн", "ровнител", "самонивел"]) { return .levelling }
        if has(text, ["ламинат", "кварцвинил", "spc", "паркет", "инженерн", "линолеум"]), !has(text, ["подлож", "клей", "плинтус", "лак"]) { return .floor }
        if has(text, ["герметик", "силикон"]) { return .sealant }
        if has(text, ["кабел", "провод", "ввг", "nym", "пвс", "шввп"]), !has(text, ["канал", "проводк", "наконечн"]) { return .cable }
        return nil
    }

    /// Мокрая комната: вода на стенах и полу.
    static func isWet(_ room: String) -> Bool { has(plain(room), ["ванн", "сануз", "душ", "туалет", "постироч", "bath", "shower", "baño", "浴"]) }

    // MARK: Подойдёт ли

    /// `product` — что написано на товаре, `wanted` — позиция закупки, `wet` — для мокрой комнаты.
    static func check(_ product: String, for wanted: String, wet: Bool) -> Verdict {
        let text = plain(product), need = plain(wanted)
        guard let kind = family(wanted) else { return .unknown }
        guard let own = family(product) else { return .unknown }
        guard own == kind else { return .other }
        switch kind {
        case .tileGlue:
            if has(text, ["гипс"]), wet { return .no(reason: "Гипсовый клей боится воды", look: "Ищите клей класса C2 или «для влажных помещений»") }
            let big = has(need, ["керамогранит", "крупн", "60", "80", "120", "мрамор", "теплый пол", "теплого пола"])
            let rank = glueRank(text), least = max(glueRank(need) ?? 0, big ? 2 : wet ? 1 : 0)
            if has(text, ["сухих помещ", "внутренних сухих"]), wet { return .no(reason: "Этот клей — для сухих помещений", look: "Ищите клей класса C2 или «для влажных помещений»") }
            guard let rank else { return .unknown }
            return rank >= least ? .fits : .no(reason: "Слабый для этой плитки", look: "Ищите клей класса C2")
        case .plaster, .putty, .levelling:
            if wet, has(text, ["гипс"]) || has(text, ["сухих помещ", "полимерн"]) && !has(text, ["цемент"]) {
                return .no(reason: "Для мокрой комнаты не годится: гипс и полимер боятся воды", look: "Ищите на цементе — «для влажных помещений»")
            }
            return has(text, ["гипс", "цемент", "полимерн"]) || !wet ? .fits : .unknown
        case .drywall:
            guard wet else { return .fits }
            return has(text, ["влаг", "гклв", "гвлв", "аква"]) ? .fits : .no(reason: "Обычный гипсокартон размокнет", look: "Ищите зелёный влагостойкий лист — ГКЛВ")
        case .paint:
            guard wet else { return .fits }
            if has(text, ["сухих"]) { return .no(reason: "Краска для сухих комнат сойдёт от пара", look: "Ищите моющуюся или «для ванных комнат»") }
            return has(text, ["влаг", "мою", "латекс", "ванн", "кухн"]) ? .fits : .unknown
        case .floor:
            guard wet else { return .fits }
            if has(text, ["кварцвинил", "spc", "влагост"]) { return .fits }
            return has(text, ["ламинат", "паркет", "инженерн"]) ? .no(reason: "Пол из дерева и ламинат вздуются от воды", look: "Ищите кварцвинил SPC или плитку") : .unknown
        case .sealant:
            guard wet else { return .fits }
            if has(text, ["акрил"]) { return .no(reason: "Акриловый герметик размоет вода", look: "Ищите санитарный силикон") }
            return has(text, ["силикон", "санитар", "гибрид", "ms"]) ? .fits : .unknown
        case .grout:
            guard wet else { return .fits }
            return has(text, ["эпокс", "cg2", "водоотталк", "влаг"]) ? .fits : .unknown
        case .cable:
            if has(text, ["пвс", "шввп"]), !has(need, ["пвс", "шввп"]) { return .no(reason: "Это провод для приборов, в стену его не кладут", look: "Ищите ВВГнг(A)-LS") }
            guard let want = section(need) else { return .unknown }
            guard let got = section(text) else { return .unknown }
            if got.area + 0.01 < want.area { return .no(reason: "Кабель тоньше, чем нужно по расчёту", look: "Ищите сечение не меньше, чем в списке") }
            return got.cores == want.cores ? .fits : .no(reason: "Другое число жил", look: "Ищите столько же жил, сколько в списке")
        case .waterproof, .primer: return .unknown
        }
    }

    /// Класс клея: 1 — C1, 2 — C2, 3 — C2 с S1; nil — не сказано.
    private static func glueRank(_ text: String) -> Int? {
        let latin = text.replacingOccurrences(of: "с1", with: "c1").replacingOccurrences(of: "с2", with: "c2")
        if has(latin, ["s1", "s2", "эластичн", "теплого пола", "теплый пол"]) { return 3 }
        if has(latin, ["c2", "усилен", "керамогранит", "для влажн", "фасад"]) { return 2 }
        if has(latin, ["c1", "cm 11", "см 11"]) { return 1 }
        return nil
    }

    /// «3×2,5» → 3 жилы по 2,5 мм².
    static func section(_ text: String) -> (cores: Int, area: Double)? {
        let marks: Set<Character> = ["x", "х", "×", "*"]
        let chars = Array(text.replacingOccurrences(of: ",", with: ".").lowercased())
        for i in chars.indices where marks.contains(chars[i]) && i > 0 {
            guard let cores = chars[i - 1].wholeNumberValue, (1...7).contains(cores), i < 2 || !chars[i - 2].isNumber else { continue }
            let tail = String(chars[(i + 1)...].drop { $0 == " " }.prefix { $0.isNumber || $0 == "." })
            if let area = Double(tail.trimmingCharacters(in: CharacterSet(charactersIn: "."))), (0.5...50).contains(area) { return (cores, area) }
        }
        return nil
    }

    // MARK: Чем заменить

    /// Три замены и, если есть, одна «нельзя» — чтобы не взять её по ошибке. Сначала — уже найденные в магазинах.
    static func swaps(for item: ShoppingItem, wet: Bool, prices: [ShopPrice] = []) -> [Swap] {
        let size = item.package?.size ?? 1
        let now = plain(item.name)
        var found: [Swap] = []
        for price in prices.filter({ $0.item == item.key && !$0.product.isEmpty }).sorted(by: { $0.perUnit < $1.perUnit }) {
            let verdict = check(price.product, for: item.name, wet: wet)
            guard verdict == .fits, !found.contains(where: { plain($0.name) == plain(price.product) }), plain(price.product) != now else { continue }
            found.append(Swap(name: price.product, why: price.analog ? "подходит по свойствам" : "тот же вид, есть в магазине", price: price.perUnit * size, shop: price.shop.title, url: price.url))
        }
        let known = (family(item.name).map { table($0, item, wet: wet) } ?? []).filter { plain($0.name) != now }
        let good = Array((found.prefix(2) + known.filter(\.fits)).prefix(3))
        return good + known.filter { !$0.fits }.prefix(good.isEmpty ? 0 : 1)
    }

    private static func table(_ kind: Family, _ item: ShoppingItem, wet: Bool) -> [Swap] {
        let isGypsum = has(plain(item.name), ["гипс"])
        switch kind {
        case .tileGlue:
            let strong = glueRank(plain(item.name)) ?? 0
            return [Swap(name: "Клей для плитки C2, усиленный", why: "держит крепче, можно в ванной", fits: strong <= 2),
                    Swap(name: "Клей для плитки C2 S1, эластичный", why: "для тёплого пола и крупной плитки тоже"),
                    Swap(name: "Клей для плитки C1", why: strong >= 2 || wet ? "слабее, чем нужно здесь" : "для небольшой керамической плитки", fits: strong < 2 && !wet)]
        case .plaster:
            return [Swap(name: "Штукатурка цементная", why: isGypsum ? "годится везде, но расход почти вдвое больше" : "годится и в сырой комнате", ratio: isGypsum ? 1.9 : 1),
                    Swap(name: "Штукатурка известково‑цементная", why: "годится и в сырой комнате", ratio: isGypsum ? 1.7 : 1),
                    Swap(name: "Штукатурка гипсовая", why: wet ? "гипс боится воды" : "легче и сохнет быстрее", fits: !wet, ratio: isGypsum ? 1 : 0.55)]
        case .putty:
            return [Swap(name: "Шпаклёвка цементная", why: "годится и в сырой комнате"),
                    Swap(name: "Шпаклёвка полимерная", why: wet ? "боится воды" : "для сухих комнат, белая под покраску", fits: !wet),
                    Swap(name: "Шпаклёвка гипсовая", why: wet ? "гипс боится воды" : "для сухих комнат, сохнет быстрее", fits: !wet)]
        case .drywall:
            return [Swap(name: "Гипсокартон влагостойкий", why: "годится и в сухих, и в сырых комнатах"),
                    Swap(name: "Гипсоволокно влагостойкое", why: "прочнее, режется труднее"),
                    Swap(name: "Гипсокартон обычный", why: wet ? "размокнет от пара" : "для сухих комнат", fits: !wet)]
        case .paint:
            return [Swap(name: "Краска латексная моющаяся", why: "стены можно мыть, годится для ванной"),
                    Swap(name: "Краска акриловая влагостойкая", why: "годится для кухни и ванной"),
                    Swap(name: "Краска для сухих помещений", why: wet ? "сойдёт от пара" : "для потолка и спальни", fits: !wet)]
        case .floor:
            return [Swap(name: "Кварцвинил SPC", why: "не боится воды, кладётся так же"),
                    Swap(name: "Ламинат 33 класса", why: wet ? "вздуется от воды" : "прочный, для жилых комнат", fits: !wet),
                    Swap(name: "Линолеум бытовой", why: "дешевле, стелется целым куском")]
        case .sealant:
            return [Swap(name: "Силикон санитарный", why: "не боится воды и плесени"), Swap(name: "Герметик гибридный", why: "держится на мокром, можно красить"),
                    Swap(name: "Герметик акриловый", why: wet ? "его размоет вода" : "для сухих щелей, можно красить", fits: !wet)]
        case .cable:
            let size = section(item.name).map { " \($0.cores)×" + ShoppingText.number($0.area) } ?? ""
            guard !size.isEmpty else { return [] }
            return [Swap(name: "Кабель ВВГнг(A)-LS" + size, why: "то же сечение, для проводки в квартире"), Swap(name: "Кабель NYM" + size, why: "то же сечение, круглый — удобно в щит"),
                    Swap(name: "Провод ПВС" + size, why: "в стену его не кладут", fits: false)]
        case .levelling:
            return [Swap(name: "Наливной пол цементный", why: "годится и в сырой комнате"),
                    Swap(name: "Наливной пол гипсовый", why: wet ? "гипс боится воды" : "ровнее ложится толстым слоем", fits: !wet)]
        case .grout:
            return [Swap(name: "Затирка эпоксидная", why: "не пропускает воду и не темнеет"), Swap(name: "Затирка цементная водоотталкивающая", why: "класс CG2, для ванной подходит"),
                    Swap(name: "Затирка цементная обычная", why: wet ? "потемнеет от воды" : "для сухих комнат", fits: !wet)]
        case .waterproof:
            return [Swap(name: "Гидроизоляция обмазочная цементная", why: "под плитку, два слоя"), Swap(name: "Гидроизоляция полимерная мастика", why: "под плитку, тянется над трещинами")]
        case .primer:
            // Бетоноконтакт и обычная грунтовка друг друга не заменяют.
            if has(plain(item.name), ["бетоноконтакт"]) { return [Swap(name: "Грунтовка с кварцевым песком", why: "то же самое другими словами: шершавая, для гладкого бетона")] }
            return [Swap(name: "Грунтовка глубокого проникновения", why: "для пористых и сыпучих стен"), Swap(name: "Грунтовка универсальная", why: "под клей, краску и обои")]
        }
    }
}

extension ShoppingList {
    /// Для мокрой ли комнаты позиция: по названиям её комнат и по самому названию.
    func isWet(_ item: ShoppingItem) -> Bool { (origins(of: item) + [item.name]).contains(where: MaterialFit.isWet) }

    /// «Нет в наличии» → взяли замену: та же позиция, новое название и, если расход другой, новое количество. Цены прежнего товара
    /// уходят — это уже другой товар.
    mutating func swap(_ id: UUID, to next: MaterialFit.Swap, now: Date = Date()) {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].status != .bought else { return }
        let old = items[index]
        if abs(next.ratio - 1) > 0.01 { items[index].manualCount = max(1, (old.buyCount(reserve: reserve) * next.ratio - 1e-6).rounded(.up)) }
        items[index].name = next.name
        items[index].barcodes = []
        items[index].article = nil
        items[index].productURL = next.url
        items[index].storeName = next.shop ?? old.storeName
        if let price = next.price { items[index].plannedPrice = price; items[index].actualPrice = nil }
        shops.forget(old.key, now: now)
        updatedAt = now
    }
}
