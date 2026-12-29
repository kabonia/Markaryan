import Foundation

// MARK: - Своё в готовой смете: строки, которых не хватает, и свои цены
// Смета посчитана, а у человека есть счёт от поставщика или цена знакомого мастера: вписал — итог, разделы, закупка и
// файлы сразу с ней. Пересчёт — на iPhone, тем же правилом, что «считаем / не считаем» (`EstimateScopeMath`): без сети и без
// кредитов, исходная смета не меняется. Хранится в `SmetaWorkspace`. Чистый Foundation (Tests/ScopeDoc — с кодом сервера).

/// Ключ своей цены (`SmetaWorkspace.ownPrices`): цена — за единицу.
enum SmetaPriceKey {
    /// Работа, аренда или рейс — эта строка сметы.
    static func work(_ work: DocWork) -> String { "w|" + DocEstimateResult.scopeKey(work) }
    /// Материал — везде, где он встречается, и в закупке.
    static func material(name: String, unit: String) -> String { "m|" + EstimateScopeMath.purchaseKey(name: name, unit: unit) }
}

extension DocEstimateResult {
    /// Раздел своих строк: он последний, его позиции — тоже «считаем», «по желанию», «не считаем».
    static let ownTitle = "Добавлено вручную"

    /// Смета, как её видит человек: со своими ценами и строками, без убранного и в выбранном налоге. Один порядок для экрана,
    /// списков, файлов и сравнения: сначала своё, потом выбор.
    func chosen(_ workspace: SmetaWorkspace) -> ScopedEstimate {
        priced(workspace.ownPrices).adding(workspace.ownLines).scoped(workspace.scope)
    }

    /// Свои строки («Вывоз мусора — 12 000 ₽»): в итог — с их долей непредвиденных и НДС, как у остальных работ.
    /// Убрать такую строку — вернуть прежний итог до копейки.
    func adding(_ lines: [SmetaOwnLine]) -> DocEstimateResult {
        // Номер — по месту в списке, и у пустой строки тоже: по нему помнится «считаем / не считаем» (`SmetaWorkspace.ownKey`).
        let items = lines.enumerated().filter { $0.element.isCounted }.map { index, line in
            DocWork(id: SmetaWorkspace.ownNumber(index), section: Self.ownTitle, name: line.name, unit: "компл.", quantity: 1,
                    price: .own(line.sum), laborSum: line.sum, sum: line.sum)
        }
        guard !items.isEmpty else { return self }
        let sum = items.reduce(0) { $0 + ($1.sum ?? 0) }
        var result = self
        result.sections.append(DocSection(title: Self.ownTitle, works: DocRange(low: sum, typical: sum, high: sum), materials: DocRange(),
                                          machines: DocRange(), items: items))
        result.move(by: ScopeShift(works: ScopeAmount(sum)), items: scopeItems, base: scopeBase)
        return result
    }

    /// Свои цены за единицу (ключи — `SmetaPriceKey`): точные, без «от и до». Меняются строка, её раздел, закупка и итоги.
    func priced(_ own: [String: Double]) -> DocEstimateResult {
        let own = own.filter { $0.value.isFinite && $0.value >= 0 }
        guard !own.isEmpty else { return self }
        // Суммы — как в пересчёте состава: сходятся с разделами, даже если по строкам они разложены не до конца.
        let items = scopeItems
        var result = self, change = ScopeShift(), index = 0
        /// Что нашлось в работах: цена материала, которого в работах нет, на итог не влияет — её не ставим и в закупку.
        var used = Set<String>(), rented: [String: Double] = [:], found = 0
        for s in sections.indices {
            var section = ScopeShift()
            for w in sections[s].items.indices {
                let item = items[index]
                index += 1
                var work = sections[s].items[w], row = ScopeShift()
                if let price = own[SmetaPriceKey.work(work)], work.quantity > 0 {
                    row.add(ScopeAmount(price * work.quantity) - item.labor, item.kind)
                    if work.price?.missing == true { found += 1 }
                    work.price = .own(price)
                    work.laborSum = EstimateScopeMath.kop(price * work.quantity)
                    if item.kind != .work { rented[EstimateScopeMath.purchaseKey(name: work.name, unit: work.unit)] = price }
                }
                let listed = work.materials.reduce(ScopeAmount()) { $0 + $1.amount }
                for m in work.materials.indices {
                    let material = work.materials[m], key = SmetaPriceKey.material(name: material.name, unit: material.unit)
                    guard let price = own[key] else { continue }
                    used.insert(key)
                    row.materials += ScopeAmount(price * material.quantity) - material.amount.share(of: listed, in: item.materials)
                    work.materials[m].price = .own(price)
                    work.materials[m].sum = EstimateScopeMath.kop(price * material.quantity)
                }
                guard work != sections[s].items[w] else { continue }
                if work.sum != nil {
                    let more = row.works.typical + row.materials.typical + row.machines.typical + row.trips.typical
                    work.sum = EstimateScopeMath.kop(max((work.sum ?? 0) + more, 0))
                }
                result.sections[s].items[w] = work
                section.works += row.works
                section.materials += row.materials
                // Аренда и рейсы раздела «Техника и доставка» — в его «технике».
                section.machines += row.machines + row.trips
                change.works += row.works
                change.materials += row.materials
                change.machines += row.machines
                change.trips += row.trips
            }
            result.sections[s].works = sections[s].works.moved(by: section.works)
            result.sections[s].materials = sections[s].materials.moved(by: section.materials)
            result.sections[s].machines = sections[s].machines.moved(by: section.machines)
        }
        // Организация стройки — процент от остальных строк: пересчитывается вслед за ними.
        for s in sections.indices {
            for w in sections[s].items.indices where result.sections[s].items[w].isPercent {
                let work = sections[s].items[w], more = (change.works + change.materials + change.machines + change.trips) * (work.quantity / 100)
                result.sections[s].items[w] = work.percentMoved(by: more)
                result.sections[s].works = result.sections[s].works.moved(by: more)
                change.works += more
            }
        }
        for i in materials.indices {
            let key = SmetaPriceKey.material(name: materials[i].name, unit: materials[i].unit)
            guard used.contains(key), let price = own[key] else { continue }
            if materials[i].price?.missing == true { found += 1 }
            result.materials[i].price = .own(price)
        }
        for i in machines.indices {
            guard let price = rented[EstimateScopeMath.purchaseKey(name: machines[i].name, unit: machines[i].unit)] else { continue }
            result.machines[i].price = .own(price)
        }
        if let unpriced { result.unpriced = max(unpriced - found, 0) }
        result.move(by: change, items: items, base: scopeBase)
        return result
    }

    /// Итоги — вслед за прямыми расходами: доставка процентом, резерв и НДС — в прежней доле.
    private mutating func move(by change: ScopeShift, items: [ScopeItem], base: ScopeBase) {
        guard change != .zero else { return }
        let t = EstimateScopeMath.totals(base: base, items: items, change: change)
        totals = Totals(typical: DocTotals(t.typical), low: DocTotals(t.low), high: DocTotals(t.high))
    }
}

// MARK: - Правки человека, когда меняется сама смета

extension SmetaOwnLine {
    /// Строка с суммой: пустая и испорченная в итог не идут.
    var isCounted: Bool { sum.isFinite && sum > 0 }
}

extension SmetaWorkspace {
    /// Номер своей строки в смете: «Д1», «Д2» — по порядку.
    static func ownNumber(_ index: Int) -> String { "Д\(index + 1)" }
    /// Ключ её состояния («считаем / не считаем») в `scope`.
    static func ownKey(_ index: Int, _ line: SmetaOwnLine) -> String { ScopeKey.of(id: ownNumber(index), name: line.name) }

    /// «Добавить»: своя строка. Без названия или суммы — false, добавлять нечего.
    @discardableResult
    mutating func addOwn(_ name: String, sum: Double, hint: String? = nil) -> Bool {
        let line = SmetaOwnLine(name: name.trimmingCharacters(in: .whitespacesAndNewlines), sum: sum, hint: hint)
        guard !line.name.isEmpty, line.isCounted else { return false }
        ownLines.append(line)
        return true
    }

    /// Другое название или сумма своей строки. Пусто или ноль — остаётся прежняя.
    mutating func setOwn(_ id: UUID, name: String, sum: Double) {
        let line = SmetaOwnLine(id: id, name: name.trimmingCharacters(in: .whitespacesAndNewlines), sum: sum)
        guard !line.name.isEmpty, line.isCounted else { return }
        editOwn { rows in if let index = rows.firstIndex(where: { $0.line.id == id }) { (rows[index].line.name, rows[index].line.sum) = (line.name, line.sum) } }
    }

    /// Своя строка с её местом и «считаем / не считаем»: чтобы вернуть одну её.
    struct OwnRow { let line: SmetaOwnLine, state: ScopeState, index: Int }

    /// Убрать свою строку.
    @discardableResult
    mutating func removeOwn(_ id: UUID) -> OwnRow? {
        guard let index = ownLines.firstIndex(where: { $0.id == id }) else { return nil }
        let row = OwnRow(line: ownLines[index], state: scope.state(Self.ownKey(index, ownLines[index])), index: index)
        editOwn { $0.remove(at: index) }
        return row
    }

    /// Вернуть убранную строку на место; остальные правки сметы остаются.
    mutating func putBackOwn(_ row: OwnRow) {
        guard !ownLines.contains(where: { $0.id == row.line.id }) else { return }
        editOwn { $0.insert((row.line, row.state), at: min(row.index, $0.count)) }
    }

    /// Номера остальных строк сдвигаются, а их «не считаем» остаётся за ними: иначе убранное молча вернулось бы в итог.
    private mutating func editOwn(_ change: (inout [(line: SmetaOwnLine, state: ScopeState)]) -> Void) {
        var rows = ownLines.enumerated().map { (line: $0.element, state: scope.state(Self.ownKey($0.offset, $0.element))) }
        scope.set(.included, ownLines.enumerated().map { Self.ownKey($0.offset, $0.element) })
        change(&rows)
        ownLines = rows.map(\.line)
        for (index, row) in rows.enumerated() { scope.set(row.state, [Self.ownKey(index, row.line)]) }
    }

    /// Смету пересчитали, и строки получили другие номера (в квартире прибавилась комната). «Не считаем», «по желанию» и своя
    /// цена работы остаются за той же работой — по разделу и названию; одинаковых несколько — по порядку. true — что‑то переехало.
    @discardableResult
    mutating func follow(from old: DocEstimateResult, to new: DocEstimateResult) -> Bool {
        let was = Self.places(old), now = Self.places(new)
        var moved: [String: String] = [:]
        for (name, keys) in was {
            for (key, next) in zip(keys, now[name] ?? []) where key != next { moved[key] = next }
        }
        guard !moved.isEmpty else { return false }
        /// Что не переехало (строки больше нет, своя строка) — на прежнем месте, но переехавшему уступает.
        func following<Value>(_ values: [String: Value], _ target: (String) -> String?) -> [String: Value] {
            var out: [String: Value] = [:]
            for (key, value) in values where target(key) == nil { out[key] = value }
            for (key, value) in values { if let next = target(key) { out[next] = value } }
            return out
        }
        let before = self
        scope.states = following(scope.states) { moved[$0] }
        ownPrices = following(ownPrices) { key in key.hasPrefix("w|") ? moved[String(key.dropFirst(2))].map { "w|" + $0 } : nil }
        return self != before
    }

    /// Те же правки — в смете, посчитанной заново с другими размерами: свои цены, строки, «не считаем» и кто что покупает. Поставки и
    /// сроки были под прежние объёмы — их предложим снова.
    func carried(from old: DocEstimateResult, to new: DocEstimateResult) -> SmetaWorkspace {
        var copy = self
        copy.follow(from: old, to: new)
        copy.deliveries = []
        copy.deliveriesSeeded = false
        copy.stageDays = [:]
        return copy
    }

    /// Раздел и название работы → её ключи по порядку сметы.
    private static func places(_ r: DocEstimateResult) -> [String: [String]] {
        var out: [String: [String]] = [:]
        for section in r.sections {
            for work in section.items { out[section.title + "|" + SmetaMatch.normalize(work.name), default: []].append(DocEstimateResult.scopeKey(work)) }
        }
        return out
    }

    /// Что показать в «На что обратить внимание». В быстром расчёте ремонта материалы — на метр, вместе с затиркой, подложкой
    /// и лентой: о них не предупреждаем.
    func open(_ checks: [EstimateCheck], for result: DocEstimateResult) -> [EstimateCheck] {
        open(checks).filter { check in (!result.isGuidePrices || !check.isConsumable) && (check.addition == nil || !ownLines.contains { $0.hint == check.addition }) }
    }
}

extension DocPrice {
    /// Цена человека: без «от и до», со знаком «ваша цена».
    static func own(_ value: Double) -> DocPrice { DocPrice(low: value, typical: value, high: value, own: true) }
}

extension DocTotals {
    init(_ t: ScopeTotals) {
        self.init(works: t.works, materials: t.materials, machines: t.machines, delivery: t.delivery, contingency: t.contingency,
                  subtotal: t.subtotal, vat: t.vat, total: t.total)
    }
}

extension DocResource {
    /// Сумма материала по трём ценам рынка.
    var amount: ScopeAmount { ScopeAmount(sum ?? (price?.typical ?? 0) * quantity, price: price) }
}

extension ScopeAmount {
    /// Сумма по обычной цене → дёшево и дорого в той же пропорции, что цена; цены нет — без разброса.
    init(_ typical: Double, price: DocPrice?) {
        guard let p = price, p.typical > 0 else { self.init(typical); return }
        self.init(low: typical * (p.low > 0 ? p.low : p.typical) / p.typical, typical: typical,
                  high: typical * (p.high > 0 ? p.high : p.typical) / p.typical)
    }

    /// Доля этой суммы в `whole`, если на самом деле `whole` — это `real` (по строкам разложено не всё).
    fileprivate func share(of whole: ScopeAmount, in real: ScopeAmount) -> ScopeAmount {
        var out = self
        for band in ScopeBand.allCases where whole[band] > 0.005 { out[band] = self[band] * real[band] / whole[band] }
        return out
    }
}

extension DocRange {
    fileprivate func moved(by change: ScopeAmount) -> DocRange {
        DocRange(low: max(low + change.low, 0), typical: max(typical + change.typical, 0), high: max(high + change.high, 0))
    }
}
