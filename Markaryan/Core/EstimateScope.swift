import Foundation

// MARK: - Состав сметы: что надо, что не надо, что — опцией
// Смета посчитана — человек решает по каждой позиции: «в смете», «опция» (в итог не входит, показывается отдельно
// с ценой) или «не надо» (убрана). Итоги пересчитываются на iPhone тем же правилом, что считает сервер: без сети,
// без ИИ и без кредитов. Исходная смета не меняется.
// Здесь — выбор и пересчёт итогов; команда словами — ScopeCommand, смета с выбором — EstimateScope+Doc.

enum ScopeState: String, Codable, CaseIterable, Identifiable {
    case included, optional, excluded
    var id: String { rawValue }

    /// Подпись (ключ каталога строк: в экранах — `.tr`).
    var title: String {
        switch self {
        case .included: return "Считаем"
        case .optional: return "По желанию, отдельной ценой"
        case .excluded: return "Не считаем"
        }
    }

    /// Что состояние значит для итога.
    var hint: String {
        switch self {
        case .included: return "Входит в итог"
        case .optional: return "В итог не входит, в документах — отдельным списком с ценой"
        case .excluded: return "Убрано из сметы и из закупки"
        }
    }

    var symbol: String {
        switch self {
        case .included: return "checkmark.circle.fill"
        case .optional: return "plus.circle"
        case .excluded: return "minus.circle"
        }
    }
}

/// Ключ позиции сметы: номер и название. Номер бывает один у двух позиций (старые сметы) — различит название.
enum ScopeKey {
    static func of(id: String, name: String) -> String {
        id + "|" + SmetaMatch.normalize(name).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Выбор человека по смете. Хранится в настройках сметы (`SmetaWorkspace.scope`).
struct EstimateScope: Codable, Equatable {
    /// Ключ позиции (`ScopeKey`) → состояние. «В смете» не хранится.
    var states: [String: ScopeState] = [:]
    /// Налоговый режим пересчёта (`TaxMode.rawValue`: none, npd, usn5, usn7, vat_on_top, vat_included);
    /// nil — как посчитана смета.
    var taxMode: String? = nil

    var isEmpty: Bool { states.isEmpty && taxMode == nil }

    init() {}

    init(from decoder: Decoder) throws {
        // Терпимо к старым и неполным файлам: незнакомое состояние позиции пропускаем.
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw = (try? c.decode([String: String].self, forKey: .states)) ?? [:]
        for (key, value) in raw { if let state = ScopeState(rawValue: value), state != .included { states[key] = state } }
        taxMode = try? c.decode(String.self, forKey: .taxMode)
    }

    func state(_ key: String) -> ScopeState { states[key] ?? .included }

    mutating func set(_ state: ScopeState, _ keys: [String]) {
        for key in keys { states[key] = state == .included ? nil : state }
    }

    /// Ключи, которых нет в итоге: опции и «не надо».
    var out: Set<String> { Set(states.keys) }
    func keys(_ state: ScopeState) -> Set<String> { Set(states.filter { $0.value == state }.keys) }

    /// Убирает выбор по позициям, которых в смете нет (осталось от другой сметы или старой версии).
    func pruned(to keys: Set<String>) -> EstimateScope {
        var copy = self
        copy.states = states.filter { keys.contains($0.key) }
        return copy
    }
}

// MARK: Числа сметы для пересчёта

enum ScopeBand: CaseIterable { case low, typical, high }

/// Сумма в трёх ценах рынка: дёшево — обычно — дорого.
struct ScopeAmount: Equatable {
    var low = 0.0
    var typical = 0.0
    var high = 0.0

    static let zero = ScopeAmount()

    init() {}
    init(low: Double, typical: Double, high: Double) { self.low = low; self.typical = typical; self.high = high }
    init(_ x: Double) { low = x; typical = x; high = x }

    subscript(_ band: ScopeBand) -> Double {
        get {
            switch band {
            case .low: return low
            case .typical: return typical
            case .high: return high
            }
        }
        set {
            switch band {
            case .low: low = newValue
            case .typical: typical = newValue
            case .high: high = newValue
            }
        }
    }

    static func + (a: ScopeAmount, b: ScopeAmount) -> ScopeAmount { ScopeAmount(low: a.low + b.low, typical: a.typical + b.typical, high: a.high + b.high) }
    static func += (a: inout ScopeAmount, b: ScopeAmount) { a = a + b }
    static func - (a: ScopeAmount, b: ScopeAmount) -> ScopeAmount { ScopeAmount(low: a.low - b.low, typical: a.typical - b.typical, high: a.high - b.high) }
    static func * (a: ScopeAmount, k: Double) -> ScopeAmount { ScopeAmount(low: a.low * k, typical: a.typical * k, high: a.high * k) }
    /// Вычитание без ухода в минус.
    func minus(_ b: ScopeAmount) -> ScopeAmount { ScopeAmount(low: max(low - b.low, 0), typical: max(typical - b.typical, 0), high: max(high - b.high, 0)) }
}

/// Позиция сметы для пересчёта.
struct ScopeItem: Equatable {
    /// `rental` и `delivery` — строки раздела «Техника и доставка»: аренда идёт в «Машины», рейсы — в «Доставку».
    enum Kind: Equatable { case work, rental, delivery }
    var key: String
    var section: String
    var name: String
    var kind: Kind = .work
    /// Работа; у аренды и рейса — сумма строки.
    var labor = ScopeAmount()
    /// Материалы этой работы по розничной цене.
    var materials = ScopeAmount()
    /// Техника по нормам этой работы.
    var machines = ScopeAmount()
    /// Позицию добавила проверка аудитора, в документах её не было.
    var added = false
    /// Строка-процент («Организация стройки», 20 %): идёт вслед за остальными строками сметы.
    var percent = 0.0
    /// Своя строка человека: в процент не входит.
    var own = false

    /// Прямая стоимость позиции: работа, материалы и техника.
    var direct: Double { labor.typical + materials.typical + machines.typical }
}

/// Итоги сметы — те же поля, что присылает сервер.
struct ScopeTotals: Equatable {
    var works = 0.0
    var materials = 0.0
    var machines = 0.0
    var delivery = 0.0
    var contingency = 0.0
    var subtotal = 0.0
    var vat = 0.0
    var total = 0.0
}

/// Как налог входит в итог.
struct ScopeTax: Equatable {
    /// НДС начисляется сверху итога.
    var onTop = false
    /// Ставка, %.
    var rate = 0.0
    /// Материалы в итогах — без НДС розницы (НДС 22 % сверху: иначе он начислялся бы дважды).
    var netMaterials = false
    /// НДС «в том числе»: итог тот же, НДС выделяется из него.
    var included = false

    static let none = ScopeTax()

    /// По значению режима приложения и сервера; `vatRate` — ставка «НДС сверху» этой сметы. Незнакомый режим — nil.
    static func mode(_ raw: String?, vatRate: Double = 22) -> ScopeTax? {
        guard let raw else { return nil }
        switch raw.lowercased().filter({ $0.isLetter || $0.isNumber }) {
        case "none", "npd", "novat", "selfemployed": return ScopeTax.none
        case "usn5": return ScopeTax(onTop: true, rate: 5)
        case "usn7": return ScopeTax(onTop: true, rate: 7)
        case "vatontop", "vat": return ScopeTax(onTop: true, rate: vatRate > 0 ? vatRate : 22, netMaterials: true)
        case "vatincluded": return ScopeTax(rate: 22, included: true)
        default: return nil
        }
    }

    /// Во сколько раз материалы в итогах меньше розницы.
    var netFactor: Double { netMaterials ? 1 / (1 + rate / 100) : 1 }
}

/// Исходная смета: итоги сервера, материалы по рознице и налог, по которому она посчитана.
struct ScopeBase: Equatable {
    var typical = ScopeTotals()
    var low = ScopeTotals()
    var high = ScopeTotals()
    /// Материалы всех разделов по розничной цене (при НДС 22 % сверху в итогах они меньше).
    var materialsRetail = ScopeAmount()
    var tax = ScopeTax.none
    /// Ставка «НДС сверху» этой сметы, %.
    var vatRate = 22.0
    /// Доставка — рейсами: от суммы материалов и их налога не зависит.
    var deliveryByTrips = false

    subscript(_ band: ScopeBand) -> ScopeTotals {
        switch band {
        case .low: return low
        case .typical: return typical
        case .high: return high
        }
    }
}

/// Суммы раздела: работы, материалы, техника (аренда и рейсы — в технике).
struct ScopeSectionSums: Equatable {
    var works = ScopeAmount()
    var materials = ScopeAmount()
    var machines = ScopeAmount()
}

/// На сколько изменились прямые расходы сметы: убрали позицию — минус, добавили свою строку — плюс, другая цена — разница.
struct ScopeShift: Equatable {
    var works = ScopeAmount()
    /// Материалы по розничной цене.
    var materials = ScopeAmount()
    var machines = ScopeAmount()
    /// Рейсы доставки строками.
    var trips = ScopeAmount()

    static let zero = ScopeShift()

    /// Работа, аренда или рейс: сумма строки стала другой.
    mutating func add(_ sum: ScopeAmount, _ kind: ScopeItem.Kind) {
        switch kind {
        case .work: works += sum
        case .rental: machines += sum
        case .delivery: trips += sum
        }
    }

    /// То же с обратным знаком.
    var negated: ScopeShift { ScopeShift(works: .zero - works, materials: .zero - materials, machines: .zero - machines, trips: .zero - trips) }
}

/// Что получилось после выбора.
struct ScopeOutcome: Equatable {
    struct Add: Equatable {
        /// Сколько позиция добавит к итогу сметы (с НДС, если он в итоге есть).
        var total = 0.0
        /// То же без НДС.
        var withoutVAT = 0.0
    }

    var typical = ScopeTotals()
    var low = ScopeTotals()
    var high = ScopeTotals()
    var tax = ScopeTax.none
    /// Итог без НДС.
    var withoutVAT = 0.0
    /// Итог с НДС; nil — НДС в смете нет.
    var withVAT: Double? = nil
    /// Сумма НДС: сверху или «в том числе».
    var vat = 0.0
    var includedCount = 0
    var optionalCount = 0
    var excludedCount = 0
    /// Опции: ключ позиции → сколько она добавит к итогу.
    var optionAdds: [String: Add] = [:]
    /// Все опции вместе.
    var optionsAdd = Add()
    /// Убрано из разделов (опции и «не надо»): название раздела → суммы.
    var removed: [String: ScopeSectionSums] = [:]

    /// Итог, если заказчик возьмёт все опции.
    var totalWithOptions: Double { typical.total + optionsAdd.total }
}

// MARK: Пересчёт

enum EstimateScopeMath {
    /// Итоги без позиций `out` (опции и «не надо»). Считаем от итогов сервера: вычитаем убранное, доставку процентом
    /// и резерв оставляем в прежней доле, НДС — по режиму. Ничего не убрано и налог прежний — итоги сервера до копейки.
    static func totals(base: ScopeBase, items: [ScopeItem], out: Set<String>, tax: ScopeTax? = nil) -> (typical: ScopeTotals, low: ScopeTotals, high: ScopeTotals) {
        let newTax = tax ?? base.tax
        return (band(.typical, base, items, out, newTax), band(.low, base, items, out, newTax), band(.high, base, items, out, newTax))
    }

    /// Итоги, когда прямые расходы изменились на `change`: своя строка в смете, своя цена работы или материала. Налог — тот же.
    static func totals(base: ScopeBase, items: [ScopeItem], change: ScopeShift) -> (typical: ScopeTotals, low: ScopeTotals, high: ScopeTotals) {
        func band(_ b: ScopeBand) -> ScopeTotals { moved(b, base, change, trips: trips(items, b), base.tax) }
        return (band(.typical), band(.low), band(.high))
    }

    private static func trips(_ items: [ScopeItem], _ b: ScopeBand) -> Double {
        items.reduce(0) { $0 + ($1.kind == .delivery ? $1.labor[b] : 0) }
    }

    /// На сколько уменьшится строка-процент, когда убраны позиции `out`.
    static func percentCut(_ line: ScopeItem, _ items: [ScopeItem], _ out: Set<String>) -> ScopeAmount {
        items.reduce(into: ScopeAmount()) { sum, item in
            if item.percent == 0, !item.own, out.contains(item.key) { sum += (item.labor + item.materials + item.machines) * (line.percent / 100) }
        }
    }

    private static func band(_ b: ScopeBand, _ base: ScopeBase, _ items: [ScopeItem], _ out: Set<String>, _ tax: ScopeTax) -> ScopeTotals {
        var removed = ScopeShift()
        for item in items where out.contains(item.key) {
            removed.add(item.labor, item.kind)
            removed.materials += item.materials
            removed.machines += item.machines
        }
        for item in items where item.percent > 0 && !out.contains(item.key) { removed.works += percentCut(item, items, out) }
        return moved(b, base, removed.negated, trips: trips(items, b), tax)
    }

    /// Итоги сервера, когда прямые расходы изменились на `change`. `trips` — рейсы доставки строками, как их посчитал сервер.
    private static func moved(_ b: ScopeBand, _ base: ScopeBase, _ change: ScopeShift, trips: Double, _ tax: ScopeTax) -> ScopeTotals {
        let t0 = base[b]
        let changed = tax != base.tax
        // Материалы по рознице — до и после; в итогах при НДС 22 % сверху они без НДС розницы.
        let retail0 = base.tax.netMaterials ? base.materialsRetail[b] : t0.materials
        let retail = max(retail0 + change.materials[b], 0)
        let share = retail0 > 0.5 ? retail / retail0 : 1
        let materials: Double
        if changed { materials = retail * tax.netFactor }
        else if retail0 > 0.5 { materials = t0.materials * share }
        // Материалов в смете не было, а теперь есть (вписали цену той строке, где её не нашли): доля не поможет.
        else { materials = t0.materials + max(change.materials[b], 0) * tax.netFactor }
        let works = max(t0.works + change.works[b], 0)
        let machines = max(t0.machines + change.machines[b], 0)
        // Доставка: рейсы строками и процент от материалов (процент — от материалов в итогах, без НДС розницы).
        let trips0 = base.deliveryByTrips ? t0.delivery : min(trips, t0.delivery)
        let percent0 = t0.delivery - trips0
        let percent = percent0 * share * (changed ? tax.netFactor / base.tax.netFactor : 1)
        let delivery = max(trips0 + change.trips[b], 0) + percent
        let parts0 = t0.works + t0.materials + t0.machines + t0.delivery
        let parts = works + materials + machines + delivery
        let contingency = parts0 > 0.5 ? t0.contingency * parts / parts0 : t0.contingency
        let subtotal0 = t0.subtotal > 0.5 ? t0.subtotal : t0.total - t0.vat
        let subtotal = max(subtotal0 + (parts + contingency) - (parts0 + t0.contingency), 0)
        let vat: Double
        if !tax.onTop {
            vat = 0
        } else if !changed && subtotal0 > 0.5 && t0.vat > 0.5 {
            vat = t0.vat * subtotal / subtotal0
        } else {
            vat = subtotal * tax.rate / 100
        }
        return ScopeTotals(works: kop(works), materials: kop(materials), machines: kop(machines), delivery: kop(delivery),
                           contingency: kop(contingency), subtotal: kop(subtotal), vat: kop(vat), total: kop(subtotal) + kop(vat))
    }

    static func kop(_ x: Double) -> Double { x.isFinite ? (x * 100).rounded() / 100 : 0 }

    /// Итог без НДС, с НДС и сам НДС по итогам и налогу.
    static func split(_ t: ScopeTotals, tax: ScopeTax) -> (withoutVAT: Double, withVAT: Double?, vat: Double) {
        if tax.onTop { return (t.subtotal, t.total, t.vat) }
        if tax.included {
            let vat = kop(t.total * tax.rate / (100 + tax.rate))
            return (kop(t.total - vat), t.total, vat)
        }
        return (t.total, nil, 0)
    }

    /// Всё о смете с выбором: итоги, цены без НДС и с НДС, сколько добавит каждая опция, что убрано из разделов.
    static func outcome(base: ScopeBase, items: [ScopeItem], scope: EstimateScope) -> ScopeOutcome {
        let tax = ScopeTax.mode(scope.taxMode, vatRate: base.vatRate) ?? base.tax
        let known = Set(items.map(\.key))
        let out = scope.out.intersection(known)
        let optional = scope.keys(.optional).intersection(known)
        let excluded = out.subtracting(optional)
        let t = totals(base: base, items: items, out: out, tax: tax)
        var result = ScopeOutcome(typical: t.typical, low: t.low, high: t.high, tax: tax)
        let now = split(t.typical, tax: tax)
        result.withoutVAT = now.withoutVAT
        result.withVAT = now.withVAT
        result.vat = now.vat
        result.optionalCount = optional.count
        result.excludedCount = excluded.count
        result.includedCount = known.count - out.count

        // Опция добавит к итогу столько, на сколько он вырастет, если её включить: с её долей доставки, резерва и НДС.
        if !optional.isEmpty {
            for key in optional { result.optionAdds[key] = gain(base: base, items: items, out: out, returning: [key], tax: tax, now: t.typical) }
            result.optionsAdd = gain(base: base, items: items, out: out, returning: optional, tax: tax, now: t.typical)
        }

        for item in items where out.contains(item.key) {
            var sums = result.removed[item.section] ?? ScopeSectionSums()
            if item.kind == .work { sums.works += item.labor } else { sums.machines += item.labor }
            sums.materials += item.materials
            sums.machines += item.machines
            result.removed[item.section] = sums
        }
        for item in items where item.percent > 0 && !out.contains(item.key) {
            let cut = percentCut(item, items, out)
            if cut != .zero { result.removed[item.section, default: ScopeSectionSums()].works += cut }
        }
        return result
    }

    /// На сколько вырастет итог, если вернуть в смету позиции `keys` (сейчас вне итога `out`). `now` — итоги сейчас.
    static func gain(base: ScopeBase, items: [ScopeItem], out: Set<String>, returning keys: Set<String>, tax: ScopeTax, now: ScopeTotals) -> ScopeOutcome.Add {
        let current = split(now, tax: tax)
        let other = split(band(.typical, base, items, out.subtracting(keys), tax), tax: tax)
        return ScopeOutcome.Add(total: kop(max((other.withVAT ?? other.withoutVAT) - (current.withVAT ?? current.withoutVAT), 0)),
                                withoutVAT: kop(max(other.withoutVAT - current.withoutVAT, 0)))
    }

    /// Позиции, суммы которых сходятся с суммами раздела. У сметы сервера они сходятся и так; у сметы по параметрам
    /// (дом, металл, студия) материалы раздела бывают не разложены по позициям — тогда раскладываем по доле позиции,
    /// иначе убранная позиция оставила бы свои материалы в итоге.
    static func fitted(_ items: [ScopeItem], to sections: [String: ScopeSectionSums]) -> [ScopeItem] {
        var result = items
        let groups = Dictionary(grouping: items.indices, by: { items[$0].section })
        for (title, indices) in groups {
            guard let target = sections[title] else { continue }
            let works = indices.filter { items[$0].kind == .work }
            let lines = indices.filter { items[$0].kind != .work }
            /// Доли позиций `list` по прямой стоимости; все нули — поровну.
            func shares(_ list: [Int]) -> [Double] {
                let weights = list.map { max(items[$0].direct, 0) }
                let sum = weights.reduce(0, +)
                return weights.map { sum > 0.005 ? $0 / sum : 1 / Double(max(list.count, 1)) }
            }
            for b in ScopeBand.allCases {
                // Работы.
                let labor = works.reduce(0) { $0 + items[$1].labor[b] }
                if labor > 0.005 {
                    if abs(labor - target.works[b]) > 1 { for i in works { result[i].labor[b] = items[i].labor[b] * target.works[b] / labor } }
                } else if target.works[b] > 0.5 {
                    for (i, share) in zip(works, shares(works)) { result[i].labor[b] = target.works[b] * share }
                }
                // Материалы.
                let materials = indices.reduce(0) { $0 + items[$1].materials[b] }
                if materials > 0.005 {
                    if abs(materials - target.materials[b]) > 1 { for i in indices { result[i].materials[b] = items[i].materials[b] * target.materials[b] / materials } }
                } else if target.materials[b] > 0.5 {
                    for (i, share) in zip(indices, shares(indices)) { result[i].materials[b] = target.materials[b] * share }
                }
                // Техника: по нормам работ и строками аренды и рейсов.
                let machines = indices.reduce(0) { $0 + items[$1].machines[b] } + lines.reduce(0) { $0 + items[$1].labor[b] }
                if machines > 0.005 {
                    if abs(machines - target.machines[b]) > 1 {
                        let k = target.machines[b] / machines
                        for i in indices { result[i].machines[b] = items[i].machines[b] * k }
                        for i in lines { result[i].labor[b] = items[i].labor[b] * k }
                    }
                } else if target.machines[b] > 0.5 {
                    for (i, share) in zip(indices, shares(indices)) { result[i].machines[b] = target.machines[b] * share }
                }
            }
        }
        return result
    }

    /// Какие строки раздела «Техника и доставка» — рейсы доставки (true), а какие — аренда (false).
    /// `guess` — догадка по названию; `rentalTotal` — «Машины» в итогах сметы: аренда должна сойтись с ними.
    /// Не сошлась — ищем разбиение, которое сходится (ближайшее к догадке); не нашли — оставляем догадку.
    static func lineKinds(sums: [Double], guess: [Bool], rentalTotal: Double) -> [Bool] {
        guard sums.count == guess.count, !sums.isEmpty else { return guess }
        let tolerance = max(1, abs(rentalTotal) * 0.0005)
        func rental(_ delivery: [Bool]) -> Double { zip(sums, delivery).reduce(0) { $0 + ($1.1 ? 0 : $1.0) } }
        if abs(rental(guess) - rentalTotal) <= tolerance { return guess }
        guard sums.count <= 16 else { return guess }
        var best: [Bool]? = nil
        var bestDistance = Int.max
        for mask in 0..<(1 << sums.count) {
            let candidate = sums.indices.map { mask & (1 << $0) != 0 }
            guard abs(rental(candidate) - rentalTotal) <= tolerance else { continue }
            let distance = zip(candidate, guess).filter { $0 != $1 }.count
            if distance < bestDistance { best = candidate; bestDistance = distance }
        }
        return best ?? guess
    }

    /// Доля закупки, которая остаётся: по каждому материалу — сколько его в позициях, оставшихся в смете.
    /// `uses`: ключ позиции, ключ материала (`purchaseKey`), количество. Материала нет в позициях — его в ответе нет.
    static func purchaseShares(_ uses: [(item: String, resource: String, quantity: Double)], out: Set<String>) -> [String: Double] {
        var all: [String: Double] = [:], kept: [String: Double] = [:]
        for use in uses where use.quantity > 0 {
            all[use.resource, default: 0] += use.quantity
            if !out.contains(use.item) { kept[use.resource, default: 0] += use.quantity }
        }
        var shares: [String: Double] = [:]
        for (key, total) in all { shares[key] = min((kept[key] ?? 0) / total, 1) }
        return shares
    }

    /// Ключ материала в закупке: название и единица без регистра, «ё» и знаков («м2» и «м²» — одно).
    static func purchaseKey(name: String, unit: String) -> String {
        func clean(_ s: String) -> String {
            SmetaMatch.normalize(s).replacingOccurrences(of: "²", with: "2").replacingOccurrences(of: "³", with: "3")
                .replacingOccurrences(of: "[^a-zа-я0-9]+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        }
        return clean(name) + "|" + clean(unit)
    }

    /// Количество закупки после выбора: штучное — вверх до целого, остальное — до сотых.
    static func purchaseQuantity(_ quantity: Double, share: Double) -> Double {
        let x = quantity * min(max(share, 0), 1)
        guard x > 1e-9 else { return 0 }
        if abs(quantity - quantity.rounded()) < 1e-9 { return (x - 1e-9).rounded(.up) }
        return x >= 100 ? (x * 10).rounded() / 10 : (x * 100).rounded() / 100
    }
}
