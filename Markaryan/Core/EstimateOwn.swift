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
        let lines = lines.filter { $0.sum.isFinite && $0.sum > 0 }
        guard !lines.isEmpty else { return self }
        let sum = lines.reduce(0) { $0 + $1.sum }
        var result = self
        let items = lines.enumerated().map { index, line in
            DocWork(id: "Д\(index + 1)", section: Self.ownTitle, name: line.name, unit: "компл.", quantity: 1,
                    price: .own(line.sum), laborSum: line.sum, sum: line.sum)
        }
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
