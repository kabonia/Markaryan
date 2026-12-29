import Foundation

// MARK: - Состав сметы для «Сметы по документам»
// Смета посчитана — человек говорит, что надо, что не надо: позиция «в смете», «опция» (в итог не входит, цена отдельно)
// или «не надо». Здесь — мост между сметой сервера (`DocEstimateResult`) и пересчётом (`EstimateScopeMath`):
// из сметы — позиции и итоги; из выбора — новая смета, которую читают все экраны и документы (итоги, закупка, КП,
// PDF, Excel), как будто её так и посчитали. Сервер не нужен, кредиты не тратятся.

/// Позиция вне итога: опция или «не надо».
struct ScopedWork: Identifiable, Equatable {
    var id: String { key }
    var key: String
    var work: DocWork
    var state: ScopeState
    /// Сколько позиция добавит к итогу, если её включить: с её долей доставки, непредвиденных и НДС.
    var add: ScopeOutcome.Add
}

/// Смета с выбором человека.
struct ScopedEstimate: Equatable {
    /// Как посчитал сервер.
    var source: DocEstimateResult
    /// Выбор — только по позициям этой сметы.
    var scope: EstimateScope
    /// Смета после выбора: её читают экраны и документы.
    var result: DocEstimateResult
    var outcome: ScopeOutcome
    var options: [ScopedWork] = []
    var excluded: [ScopedWork] = []
    /// Строки «Техники и доставки»: аренда или рейс.
    var kinds: [String: ScopeItem.Kind] = [:]

    /// Человек что-то поменял: состав или налог.
    var isChanged: Bool { !scope.isEmpty }
    var tax: TaxMode { result.tax }
    /// Итог без НДС и с НДС; `withVAT` nil — исполнитель без НДС.
    var withoutVAT: Double { outcome.withoutVAT }
    var withVAT: Double? { outcome.withVAT }

    func state(_ work: DocWork) -> ScopeState { scope.state(DocEstimateResult.scopeKey(work)) }

    /// Состояние раздела: одно на все позиции; nil — позиции раздела в разных состояниях.
    func state(of section: DocSection) -> ScopeState? {
        let states = Set(section.items.map { state($0) })
        return states.count == 1 ? states.first : nil
    }
}

extension DocWork {
    /// Процент от остальных строк сметы («Организация стройки»). Своя цена — уже просто сумма.
    var isPercent: Bool { unit == "%" && section == DocEstimateResult.organizationTitle && quantity > 0 && price?.own != true }

    /// Остальные строки изменились — процент вслед за ними.
    func percentMoved(by change: ScopeAmount) -> DocWork {
        guard change != .zero, let was = price else { return self }
        var copy = self
        copy.price?.low = max(was.low + change.low / quantity, 0)
        copy.price?.typical = max(was.typical + change.typical / quantity, 0)
        copy.price?.high = max(was.high + change.high / quantity, 0)
        let sum = EstimateScopeMath.kop(max((laborSum ?? was.typical * quantity) + change.typical, 0))
        copy.laborSum = sum
        copy.sum = sum
        return copy
    }
}

extension DocEstimateResult {
    /// Раздел аренды и рейсов: его строки — не работы.
    static let logisticsTitle = "Техника и доставка"
    /// Прораб, накладные и прибыль подрядчика — процент, а не дни бригады.
    static let organizationTitle = "Организация стройки"
    /// Раздел с работами мастеров: его делят по специальностям и ставят в график.
    static func isCrewSection(_ title: String) -> Bool { title != logisticsTitle && title != organizationTitle }

    static func scopeKey(_ work: DocWork) -> String { ScopeKey.of(id: work.id, name: work.name) }

    /// Позиции для команды словами: «окна не надо», «раздел 3 в опции», «3.2».
    var scopeTargets: [ScopeCommandTarget] {
        sections.flatMap { section in
            section.items.map { ScopeCommandTarget(key: Self.scopeKey($0), section: section.title, name: $0.name, number: $0.id, added: $0.added == true) }
        }
    }

    /// Позиции сметы с суммами по трём уровням цен; суммы сходятся с суммами разделов.
    var scopeItems: [ScopeItem] {
        func range(_ r: DocRange) -> ScopeAmount { ScopeAmount(low: r.low, typical: r.typical, high: r.high) }
        var items: [ScopeItem] = []
        var sums: [String: ScopeSectionSums] = [:]
        var lines: [Int] = []
        var guess: [Bool] = []
        for section in sections {
            var sum = sums[section.title] ?? ScopeSectionSums()
            sum.works += range(section.works); sum.materials += range(section.materials); sum.machines += range(section.machines)
            sums[section.title] = sum
            let logistics = section.title == Self.logisticsTitle
            for w in section.items {
                var item = ScopeItem(key: Self.scopeKey(w), section: section.title, name: w.name, kind: logistics ? .rental : .work)
                item.labor = ScopeAmount(w.laborSum ?? (w.price?.typical ?? 0) * w.quantity, price: w.price)
                for m in w.materials { item.materials += m.amount }
                for m in w.machines { item.machines += m.amount }
                item.added = w.added == true
                item.own = section.title == Self.ownTitle
                if w.isPercent { item.percent = w.quantity }
                if logistics {
                    lines.append(items.count)
                    let name = SmetaMatch.normalize(w.name)
                    guess.append(!name.hasPrefix("аренда") && (SmetaMatch.has(name, "доставк|рейс|перевоз|вывоз|завоз") || SmetaMatch.normalize(w.unit).hasPrefix("рейс")))
                }
                items.append(item)
            }
        }
        // Аренда — в «Машинах» итога, рейсы — в «Доставке»: сверяем догадку по названию с итогами сметы.
        if !lines.isEmpty {
            let byNorms = items.reduce(0) { $0 + $1.machines.typical }
            let delivery = EstimateScopeMath.lineKinds(sums: lines.map { items[$0].labor.typical }, guess: guess, rentalTotal: totals.typical.machines - byNorms)
            for (index, isDelivery) in zip(lines, delivery) where isDelivery { items[index].kind = .delivery }
        }
        return EstimateScopeMath.fitted(items, to: sums)
    }

    /// Итоги сметы как основа пересчёта.
    var scopeBase: ScopeBase {
        func totals(_ t: DocTotals) -> ScopeTotals {
            ScopeTotals(works: t.works, materials: t.materials, machines: t.machines, delivery: t.delivery, contingency: t.contingency,
                        subtotal: t.subtotal, vat: t.vat, total: t.total)
        }
        // Ставка «НДС сверху» — из сметы, только если она так и посчитана: у УСН в `vatPct` лежит 5 или 7,
        // и смена налога на «НДС 22 % сверху» считала бы 5 %.
        let rate = self.tax == .vatOnTop ? (options?.vatPct ?? 22) : TaxMode.vatOnTop.rate
        var base = ScopeBase(typical: totals(self.totals.typical), low: totals(self.totals.low), high: totals(self.totals.high))
        base.materialsRetail = sections.reduce(ScopeAmount()) { $0 + ScopeAmount(low: $1.materials.low, typical: $1.materials.typical, high: $1.materials.high) }
        var tax = ScopeTax.mode(self.tax.rawValue, vatRate: rate) ?? .none
        // Старые сметы с НДС сверху считали материалы по рознице, без вычета НДС магазина.
        if tax.netMaterials && !materialsNetOfVAT { tax.netMaterials = false }
        base.tax = tax
        base.vatRate = rate
        base.deliveryByTrips = options?.deliveryAsPercent == false
        return base
    }

    /// Смета после выбора. Ничего не выбрано — та же смета, цифра в цифру.
    func scoped(_ scope: EstimateScope) -> ScopedEstimate {
        let items = scopeItems
        let base = scopeBase
        var effective = scope.pruned(to: Set(items.map(\.key)))
        // Режим, по которому смета и так посчитана, — не изменение.
        if let chosen = TaxMode(parsing: effective.taxMode) {
            effective.taxMode = chosen == tax ? nil : chosen.rawValue
        } else {
            effective.taxMode = nil
        }
        let outcome = EstimateScopeMath.outcome(base: base, items: items, scope: effective)
        var kinds: [String: ScopeItem.Kind] = [:]
        for item in items where item.kind != .work { kinds[item.key] = item.kind }
        var scoped = ScopedEstimate(source: self, scope: effective, result: self, outcome: outcome, kinds: kinds)
        guard !effective.isEmpty else { return scoped }

        let out = effective.out
        var r = self

        // Разделы: без убранных позиций, суммы — за вычетом убранного.
        func minus(_ range: DocRange, _ removed: ScopeAmount) -> DocRange {
            DocRange(low: max(range.low - removed.low, 0), typical: max(range.typical - removed.typical, 0), high: max(range.high - removed.high, 0))
        }
        var subtracted = Set<String>()
        r.sections = sections.compactMap { section in
            let kept = section.items.filter { !out.contains(Self.scopeKey($0)) }
            if kept.isEmpty { return nil }
            if kept.count == section.items.count && !kept.contains(where: \.isPercent) { return section }
            var s = section
            s.items = kept.map { work in
                guard work.isPercent, let line = items.first(where: { $0.key == Self.scopeKey(work) }) else { return work }
                return work.percentMoved(by: .zero - EstimateScopeMath.percentCut(line, items, out))
            }
            if let removed = outcome.removed[section.title], subtracted.insert(section.title).inserted {
                s.works = minus(section.works, removed.works)
                s.materials = minus(section.materials, removed.materials)
                s.machines = minus(section.machines, removed.machines)
            }
            return s
        }

        // Закупка: материала и техники остаётся столько, сколько их в оставшихся позициях.
        var uses: [(item: String, resource: String, quantity: Double)] = []
        for section in sections {
            for w in section.items {
                let key = Self.scopeKey(w)
                for m in w.materials { uses.append((key, "m|" + EstimateScopeMath.purchaseKey(name: m.name, unit: m.unit), m.quantity)) }
                for m in w.machines { uses.append((key, "k|" + EstimateScopeMath.purchaseKey(name: m.name, unit: m.unit), m.quantity)) }
                if section.title == Self.logisticsTitle { uses.append((key, "k|" + EstimateScopeMath.purchaseKey(name: w.name, unit: w.unit), w.quantity)) }
            }
        }
        let shares = EstimateScopeMath.purchaseShares(uses, out: out)
        func kept(_ list: [DocPurchase], _ prefix: String) -> [DocPurchase] {
            list.compactMap { p in
                guard let share = shares[prefix + EstimateScopeMath.purchaseKey(name: p.name, unit: p.unit)], share < 1 - 1e-9 else { return p }
                let quantity = EstimateScopeMath.purchaseQuantity(p.quantity, share: share)
                guard quantity > 0 else { return nil }
                var copy = p
                copy.quantity = quantity
                return copy
            }
        }
        r.materials = kept(materials, "m|")
        r.machines = kept(machines, "k|")

        // Итоги и налог.
        r.totals = .init(typical: DocTotals(outcome.typical), low: DocTotals(outcome.low), high: DocTotals(outcome.high))
        if let mode = TaxMode(parsing: effective.taxMode) {
            var options = r.options ?? .init()
            options.taxMode = mode.rawValue
            options.vat = mode == .vatOnTop
            options.vatPct = mode == .vatOnTop ? base.vatRate : (mode.rate > 0 ? mode.rate : TaxMode.vatOnTop.rate)
            r.options = options
        }
        if let unpriced {
            // Позиции без цены — только среди оставшихся.
            let hasLines = r.sections.contains { $0.title == Self.logisticsTitle }
            let positions = r.sections.flatMap(\.items).filter { $0.price?.missing == true }.count
            let purchases = r.materials.filter { $0.price?.missing == true }.count
            let rented = hasLines ? 0 : r.machines.filter { $0.price?.missing == true }.count
            r.unpriced = min(unpriced, positions + purchases + rented)
        }

        // Опции и «не надо» — списками по порядку сметы.
        for section in sections {
            for w in section.items {
                let key = Self.scopeKey(w)
                switch effective.state(key) {
                case .included: continue
                case .optional: scoped.options.append(ScopedWork(key: key, work: w, state: .optional, add: outcome.optionAdds[key] ?? .init()))
                case .excluded: scoped.excluded.append(ScopedWork(key: key, work: w, state: .excluded, add: .init()))
                }
            }
        }
        // «Не надо» — сколько вернёт в итог, если включить: по одной, как опции.
        for index in scoped.excluded.indices {
            scoped.excluded[index].add = EstimateScopeMath.gain(base: base, items: items, out: out, returning: [scoped.excluded[index].key],
                                                                tax: outcome.tax, now: outcome.typical)
        }

        // В документы (КП, PDF) опции и «не входит» идут строками примечаний — их печатает любой документ.
        r.assumptions = (assumptions ?? []) + Self.scopeNotes(options: scoped.options, excluded: scoped.excluded, total: outcome.optionsAdd)
        scoped.result = r
        return scoped
    }

    /// Строки примечаний о составе: опции с ценой каждой и что не входит в смету.
    static func scopeNotes(options: [ScopedWork], excluded: [ScopedWork], total: ScopeOutcome.Add) -> [String] {
        func volume(_ w: DocWork) -> String { w.quantity > 0 ? " — \(CalculationEngine.format(w.quantity)) \(w.unit)" : "" }
        var notes: [String] = []
        let shown = 12
        for option in options.prefix(shown) {
            notes.append("Опция (по желанию заказчика, в итог не входит): \(option.work.name)\(volume(option.work)); добавит к итогу \(CalculationEngine.money(option.add.total)).")
        }
        if options.count > shown { notes.append("Ещё опций: \(options.count - shown) — полный список в смете.") }
        if options.count > 1 { notes.append("Все опции вместе добавят к итогу \(CalculationEngine.money(total.total)).") }
        if !excluded.isEmpty {
            let names = excluded.prefix(20).map { $0.work.name }.joined(separator: "; ")
            let more = excluded.count > 20 ? "; и ещё \(excluded.count - 20)" : ""
            notes.append("Не входит в смету: \(names)\(more).")
        }
        return notes
    }
}

// MARK: - Книга Excel

extension ScopedEstimate {
    /// Данные книги Excel: смета после выбора, опции и «не вошло» — отдельно.
    func workbookInput(brand: String) -> WorkbookInput {
        func resource(_ m: DocResource) -> WorkbookResource {
            WorkbookResource(name: m.name, unit: m.unit, quantity: m.quantity, price: m.price?.typical ?? 0,
                             sum: m.sum ?? (m.price?.typical ?? 0) * m.quantity, note: m.fileNote)
        }
        func item(_ w: DocWork, section: String) -> WorkbookItem {
            let note = [w.basis ?? "", w.price?.fileNote ?? "", w.added == true ? "добавлено проверкой" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
            return WorkbookItem(number: w.id, name: w.name, unit: w.unit, quantity: w.quantity, price: w.price?.typical ?? 0,
                                labor: w.laborSum ?? (w.price?.typical ?? 0) * w.quantity, kind: kinds[DocEstimateResult.scopeKey(w)] ?? .work,
                                materials: w.materials.map(resource), machines: w.machines.map(resource), note: note, section: section)
        }
        func totals(_ t: DocTotals) -> ScopeTotals {
            ScopeTotals(works: t.works, materials: t.materials, machines: t.machines, delivery: t.delivery, contingency: t.contingency,
                        subtotal: t.subtotal, vat: t.vat, total: t.total)
        }
        var input = WorkbookInput(title: result.title, city: result.city, date: String(result.createdAt.prefix(10)), area: result.object?.area,
                                  objectType: result.object?.type ?? "", taxTitle: tax.title, tax: outcome.tax)
        input.sections = result.sections.map { section in WorkbookSection(title: section.title, items: section.items.map { item($0, section: section.title) }) }
        input.options = options.map { WorkbookOption(item: item($0.work, section: $0.work.section), add: $0.add) }
        input.excluded = excluded.map { item($0.work, section: $0.work.section) }
        input.totals = totals(result.totals.typical)
        input.marketLow = result.totals.low.total
        input.marketHigh = result.totals.high.total
        input.assumptions = source.assumptions ?? []
        input.sources = (result.sources ?? []).map { "\($0.name) (\($0.kind.uppercased()), \($0.pages) л.)" }
        if let audit = result.audit { input.review = ([audit.verdict] + audit.issues.map(\.text)).filter { !$0.isEmpty } }
        input.priceNote = result.isGuidePrices ? "Цены — ориентир: средние цены по крупным городам, уточняются после замера."
            : "Цены — рыночные предложения магазинов и подрядчиков города на дату расчёта."
        input.brand = brand
        return input
    }
}
