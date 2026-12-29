import SwiftUI

// MARK: - Разделы готовой сметы: галочка «считаем», своя цена, свои строки, «На что обратить внимание»

extension DocEstimateResultView {
    var smetaTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            missingCard
            EstimateScopeCard(scoped: scoped, scope: $workspace.workspace.scope)
            if workspace.workspace.changesEstimate { resetRow }
            sectionsCard
            MaketButton(title: "Добавить свою работу", icon: "plus", primary: false, fill: true) { sheet = .ownWork }
            attentionCard
        }
    }

    /// Всё, что человек поменял в смете, — назад, как её посчитали.
    private var resetRow: some View {
        Button {
            let before = workspace.workspace
            Haptics.selection()
            withAnimation(.snappy) { workspace.workspace.resetEstimate() }
            UndoCenter.shared.offer("Смета снова такая, как её посчитали") { workspace.workspace = before }
        } label: {
            Label("Вернуть всё, как посчитано", systemImage: "arrow.uturn.backward").font(.subheadline.weight(.semibold))
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.quiet)
    }

    /// Все позиции на своих местах: убранное видно и возвращается той же галочкой.
    private var sectionsCard: some View {
        let sections = scoped.source.sections
        let adds = Dictionary((scoped.options + scoped.excluded).map { ($0.key, $0.add.total) }, uniquingKeysWith: { first, _ in first })
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                sectionView(section, adds: adds)
                if index < sections.count - 1 { Rectangle().fill(Theme.hairline).frame(height: 1).padding(.horizontal, 14) }
            }
        }
        .softCard()
    }

    /// Раздел с суммами после выбора; все его позиции вне сметы — нули.
    private func live(_ section: DocSection) -> DocSection {
        result.sections.first { $0.title == section.title }
            ?? DocSection(title: section.title, works: DocRange(), materials: DocRange(), machines: DocRange(), items: [])
    }

    private func sectionView(_ section: DocSection, adds: [String: Double]) -> some View {
        let state = scoped.state(of: section)
        let isOpen = expanded.contains(section.id)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 4) {
                ScopeCheck(state: state, title: section.title.tr) { setScope($0, section.items) }
                Button {
                    Haptics.selection()
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) { if isOpen { expanded.remove(section.id) } else { expanded.insert(section.id) } }
                } label: { sectionFace(section, state: state, isOpen: isOpen) }
                    .buttonStyle(.plain)
                ScopeStateMenu(state: state, title: "Весь раздел") { setScope($0, section.items) }
            }
            if isOpen {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(section.items) { work in row(work, own: section.title == DocEstimateResult.ownTitle, add: adds[DocEstimateResult.scopeKey(work)]) }
                }
                .transition(.opacity)
            }
        }
        .padding(.leading, 6).padding(.trailing, 4).padding(.vertical, 8)
    }

    /// Сверху картинка, название и стрелка — одной линией с галочкой и «Ещё» (48), ниже сумма и из чего она.
    private func sectionFace(_ section: DocSection, state: ScopeState?, isOpen: Bool) -> some View {
        let now = live(section)
        let off = state == .excluded || state == .optional
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                GradientIconTile(SmetaSymbol.of(section.title), size: 40)
                Text(section.title.tr).font(.headline.weight(.semibold)).foregroundStyle(off ? Theme.muted : Theme.ink)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
                    .rotationEffect(.degrees(isOpen ? 180 : 0)).accessibilityHidden(true)
            }
            .frame(minHeight: 48)
            VStack(alignment: .leading, spacing: 1) {
                if off {
                    Text(state == .optional ? "По желанию, отдельной ценой" : "Не считаем").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
                } else {
                    Text(MoneyText.short(now.total)).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                    Text(Self.parts(now)).font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text((isOpen ? "Свернуть" : "Показать работы").tr))
    }

    /// «работы 184 тыс. ₽ · материалы 96 тыс. ₽».
    private static func parts(_ section: DocSection) -> String {
        var out: [String] = []
        if section.works.typical >= 1 { out.append(String(format: "работы %@".tr, MoneyText.short(section.works.typical))) }
        if section.materials.typical >= 1 { out.append(String(format: "материалы %@".tr, MoneyText.short(section.materials.typical))) }
        if section.machines.typical >= 1 { out.append(String(format: "техника %@".tr, MoneyText.short(section.machines.typical))) }
        return out.joined(separator: " · ")
    }

    @ViewBuilder private func row(_ work: DocWork, own: Bool, add: Double?) -> some View {
        let line = own ? ownLine(work) : nil
        let source = sheet(of: work)
        DocWorkRow(work: work, state: scoped.state(work), add: add, ownPrices: line == nil ? $workspace.workspace.ownPrices : nil, source: source, showSource: { sheet = source.map { .source($0) } }) { setScope($0, [work]) }
            edit: { line.map { line in { sheet = .line(line) } } }
    }

    /// Своя строка по её номеру «Д2».
    private func ownLine(_ work: DocWork) -> SmetaOwnLine? {
        workspace.workspace.ownLines.enumerated().first { SmetaWorkspace.ownNumber($0.offset) == work.id }?.element
    }

    // MARK: Чего нет в проекте

    /// Проверки, которые закрывает одна новая строка: забытая работа с названием.
    private var forgotten: [EstimateCheck] {
        // Проверка узнаёт русские названия, а в прежних сметах своя строка записана на языке приложения.
        let mine = workspace.workspace.ownLines.map(\.name)
        return workspace.workspace.open(workspace.checks(result), for: result).filter { $0.addition.map { !mine.contains($0.tr) } ?? false }
    }

    /// Забытое — сразу с ценой: узнать сейчас дешевле, чем в середине стройки.
    @ViewBuilder private var missingCard: some View {
        let checks = forgotten
        if !checks.isEmpty {
            let volumes = WorkVolumes(result.sections.flatMap(\.items).map { ($0.name, $0.unit, $0.quantity) })
            let items = ForgottenWorks.list(checks.compactMap(\.addition), volumes: volumes, tier: store.objectPriceSettings.tier ?? .standard, factor: RegionPriceFactor.factor(regionName: store.userRegion?.region, city: result.city),
                                            materials: RegionPriceFactor.materials(regionName: store.userRegion?.region, city: result.city),
                                            overrides: WorkPriceOverrides.all)
            ForgottenWorksPanel(title: (result.sources ?? []).isEmpty ? "Чего нет в смете" : "Чего нет в проекте", note: "Всплывёт на стройке — лучше учесть сейчас.", items: items, button: "Добавить всё", icon: "plus",
                                open: { sheet = .line(SmetaOwnLine(name: $0.title, sum: $0.sum ?? 0, hint: $0.title)) }, skip: { skip($0, checks) }) { addAll(items) }
        }
    }

    private func skip(_ item: ForgottenWorks.Priced, _ checks: [EstimateCheck]) { hide(checks.filter { $0.addition == item.title }) }

    private func hide(_ checks: [EstimateCheck]) {
        let ids = checks.map(\.id)
        withAnimation(.snappy) { workspace.workspace.dismissedChecks += ids }
        UndoCenter.shared.offer("Подсказка убрана") { workspace.workspace.dismissedChecks.removeAll(where: ids.contains) }
    }

    private func addAll(_ items: [ForgottenWorks.Priced]) {
        let before = workspace.workspace
        withAnimation(.snappy) { for item in items { if let sum = item.sum { workspace.workspace.addOwn(item.title, sum: sum, hint: item.title) } } }
        Haptics.success()
        UndoCenter.shared.offer("Добавлено в смету") { workspace.workspace = before }
    }

    // MARK: На что обратить внимание

    /// Замечания сервера и проверки без сети. Закрыли «Не нужно» или добавили строку — замечание уходит; пусто — карточки нет.
    @ViewBuilder private var attentionCard: some View {
        let checks = workspace.workspace.open(workspace.checks(result), for: result).filter { $0.addition == nil }
        let issues = source.audit?.issues ?? []
        let unpriced = result.unpriced ?? 0
        if !checks.isEmpty || !issues.isEmpty || unpriced > 0 {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader("На что обратить внимание", inCard: true)
                ForEach(issues, id: \.self) { SmetaIssueRow(severity: $0.severity, text: $0.text.tr) }
                if unpriced > 0 {
                    SmetaIssueRow(severity: "warning", text: String(format: "Без цены: %lld — уточните у продавцов и впишите свою".tr, unpriced))
                }
                ForEach(checks) { check in checkRow(check) }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
        }
    }

    private func checkRow(_ check: EstimateCheck) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SmetaIssueRow(severity: check.severity.rawValue, text: check.text.tr, hint: check.hint?.tr)
            HStack(spacing: 10) {
                Button { Haptics.selection(); hide([check]) } label: { Text("Не нужно").smallAction() }
                    .accessibilityLabel(Text(String(format: "Не нужно: %@".tr, check.text.tr)))
            }
            .buttonStyle(PressScaleStyle(scale: 0.96))
        }
    }
}

private extension Text {
    /// Небольшая кнопка внутри карточки: не ниже 44.
    func smallAction() -> some View {
        font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).padding(.horizontal, 16).frame(minHeight: 44).quietPlate()
    }
}

/// Значок раздела сметы по его названию.
enum SmetaSymbol {
    static func of(_ title: String) -> String {
        let s = title.lowercased()
        let map: [([String], String)] = [
            (["фундамент", "свай", "основан"], "square.stack.3d.down.right.fill"),
            (["кровл", "крыш"], "house.fill"),
            (["фасад"], "building.2.fill"),
            (["окн", "двер", "проём"], "door.left.hand.open"),
            (["стен", "коробк", "каркас", "перекрыт", "металл"], "square.grid.3x3.fill"),
            (["отдел", "пол", "потол", "плитк"], "paintbrush.pointed.fill"),
            (["электр", "освещ"], "bolt.fill"),
            (["вод", "канализ", "сантех", "отоплен", "инжен"], "drop.fill"),
            (["земл", "участ", "благоустр", "забор"], "tree.fill"),
            (["доставк", "техник", "логист"], "truck.box.fill"),
        ]
        return map.first { $0.0.contains { s.contains($0) } }?.1 ?? "hammer.fill"
    }
}

/// Галочка «считаем»: снял — «не считаем», сумма сразу меняется. У раздела, где часть убрана, — чёрточка: касание вернёт всё.
struct ScopeCheck: View {
    /// nil — позиции раздела в разных состояниях.
    let state: ScopeState?
    /// Что считаем — для VoiceOver (уже переведено).
    let title: String
    let onPick: (ScopeState) -> Void

    var body: some View {
        Button { Haptics.selection(); withAnimation(.snappy) { onPick(state == .included ? .excluded : .included) } } label: {
            Group {
                if state == nil {
                    Image(systemName: "minus").font(.footnote.weight(.semibold)).foregroundStyle(Theme.onAccent)
                        .frame(width: 26, height: 26).background(Theme.fill, in: MaketPlate(limit: 8))
                } else {
                    MaketCheckMark(on: state == .included)
                }
            }
            .frame(width: 44, height: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text((state?.title ?? "Часть работ не считаем").tr))
        .accessibilityAddTraits(state == .included ? .isSelected : [])
    }
}

// MARK: - Работа

/// Работа сметы: галочка, название, количество и сумма. Раскрыли — номер, откуда объём, своя цена, материалы и магазины.
struct DocWorkRow: View {
    let work: DocWork
    let state: ScopeState
    /// Сколько работа добавит к итогу, если её вернуть.
    let add: Double?
    /// Свои цены сметы; nil — у строки, которую человек добавил сам: её правят целиком.
    let ownPrices: Binding<[String: Double]>?
    /// Лист, где написана строка; nil — показать нечего.
    let source: DocSheetSource?
    let showSource: () -> Void
    let onState: (ScopeState) -> Void
    /// Поправить свою строку; nil — строка из расчёта.
    let edit: () -> (() -> Void)?
    @State private var open = false

    init(work: DocWork, state: ScopeState = .included, add: Double? = nil, ownPrices: Binding<[String: Double]>? = nil,
         source: DocSheetSource? = nil, showSource: @escaping () -> Void = {}, onState: @escaping (ScopeState) -> Void, edit: @escaping () -> (() -> Void)? = { nil }) {
        self.work = work
        self.state = state
        self.add = add
        self.ownPrices = ownPrices
        self.source = source
        self.showSource = showSource
        self.onState = onState
        self.edit = edit
    }

    private var off: Bool { state != .included }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 4) {
                ScopeCheck(state: state, title: work.name.tr, onPick: onState)
                Button {
                    if let edit = edit() { Haptics.tap(); edit() } else { withAnimation(.snappy) { open.toggle() } }
                } label: { face }
                    .buttonStyle(.plain)
                ScopeStateMenu(state: state, onPick: onState)
            }
            if open { details.padding(.leading, 48).padding(.trailing, 10).padding(.bottom, 8) }
        }
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1).padding(.leading, 48) }
    }

    private var face: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(work.name.tr).font(.body.weight(.semibold)).foregroundStyle(off ? Theme.muted : Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(quantity).font(.subheadline).monospacedDigit().foregroundStyle(Theme.muted)
            HStack(spacing: 8) {
                Text(MoneyText.full(work.sum ?? 0)).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(off ? Theme.muted : Theme.ink)
                    .strikethrough(state == .excluded)
                if work.price?.own == true { PriceMarkTag(.own) } else if work.price?.estimated == true { PriceMarkTag(.guide) }
            }
            if off { ScopeStateTag(state: state, add: add) }
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// «12 м² × 1 200 ₽».
    private var quantity: String {
        let volume = CalculationEngine.format(work.quantity) + " " + work.unit.trUnit(work.quantity)
        if work.byHand { return volume + " · " + "делаете сами".tr }
        return volume + " × " + (work.price?.hasPrice == true ? CalculationEngine.unitMoney(work.price?.typical ?? 0) : "нет цены".tr)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let ownPrices {
                OwnPriceEditor(unit: work.unit, price: work.price, own: ownPrices, key: SmetaPriceKey.work(work))
            }
            if let source {
                let page = source.pages.first
                let name = source.isKnown ? String(format: "Открыть лист %lld".tr, page?.sheet ?? 1) : "Показать на чертеже".tr
                Button { Haptics.tap(); showSource() } label: {
                    Label { Text(verbatim: name) } icon: { Image(systemName: "doc.viewfinder") }.font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 16).frame(minHeight: 44).quietPlate()
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
            }
            note("Позиция %@", work.id, "number")
            if let basis = work.basis, !basis.isEmpty { Label(basis.tr, systemImage: "ruler").font(.subheadline).foregroundStyle(Theme.ink) }
            if work.added == true { plain("Добавлено при проверке: без этой работы не обойтись", "plus.circle") }
            if work.confidence == "low" { plain("Объём примерный — сверьте по месту", "questionmark.circle") }
            if work.price?.rechecked == true { plain("Цена перепроверена", "checkmark.shield") }
            if let text = work.price?.note, !text.isEmpty { plain(text, "info.circle") }
            DocSourcesRow(price: work.price)
            ForEach(work.materials + work.machines) { item in material(item) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .transition(.opacity)
    }

    private func note(_ format: String, _ value: String, _ symbol: String) -> some View {
        Label(String(format: format.tr, value), systemImage: symbol).font(.subheadline).foregroundStyle(Theme.muted)
    }

    private func plain(_ text: String, _ symbol: String) -> some View {
        Label(text.tr, systemImage: symbol).font(.subheadline).foregroundStyle(Theme.muted)
    }

    private func material(_ item: DocResource) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name.tr).font(.subheadline).foregroundStyle(Theme.ink)
                Text(CalculationEngine.format(item.quantity) + " " + item.unit.trUnit(item.quantity)).font(.footnote).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(MoneyText.full(item.sum ?? 0)).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
        }
    }
}

/// «Своя цена»: по счёту поставщика или от знакомого мастера. Вписал — раздел, итог и файлы сразу с ней.
struct OwnPriceEditor: View {
    let unit: String
    let price: DocPrice?
    @Binding var own: [String: Double]
    let key: String
    @State private var text = ""
    @State private var editing = false
    @FocusState private var focused: Bool

    private var isOwn: Bool { own[key] != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if editing {
                Text(String(format: "Цена за %@, ₽".tr, unit.tr)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                HStack(spacing: 8) {
                    TextField("0", text: $text).keyboardType(.decimalPad).focused($focused)
                        .font(.title3.weight(.semibold)).monospacedDigit().padding(.horizontal, 12).frame(minHeight: 48).fieldSurface(14, focused: focused)
                        .accessibilityLabel(Text("Своя цена"))
                    Button { save() } label: { Text("Готово").font(.subheadline.weight(.semibold)).padding(.horizontal, 16).frame(minHeight: 48).maketActionPlate(value != nil) }
                        .buttonStyle(PressScaleStyle(scale: 0.97)).disabled(value == nil)
                }
            } else {
                HStack(spacing: 16) {
                    Button(isOwn ? "Изменить свою цену" : "Своя цена") {
                        text = (price?.typical).flatMap { $0 > 0 ? CalculationEngine.inputText($0) : nil } ?? ""
                        withAnimation(.snappy) { editing = true }
                        focused = true
                    }
                    if isOwn { Button("Вернуть цену сметы") { Haptics.selection(); withAnimation(.snappy) { own[key] = nil } } }
                }
                .font(.subheadline.weight(.semibold)).buttonStyle(.quiet).frame(minHeight: 44)
            }
        }
    }

    private var value: Double? { CalculationEngine.parse(text).flatMap { $0 >= 0 && $0.isFinite ? $0 : nil } }

    private func save() {
        guard let value else { return }
        focused = false
        Haptics.success()
        withAnimation(.snappy) { own[key] = value; editing = false }
    }
}

struct DocSourcesRow: View {
    let price: DocPrice?
    var body: some View {
        if let sources = price?.sources, !sources.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                if let example = price?.example, !example.isEmpty { Text(example).font(.footnote).foregroundStyle(Theme.muted) }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(sources, id: \.url) { source in
                            if let url = URL(string: source.url) {
                                Link(destination: url) {
                                    Label(source.title.isEmpty ? (url.host ?? "источник".tr) : source.title, systemImage: "link")
                                        .font(.footnote.weight(.semibold)).lineLimit(1).foregroundStyle(Theme.ink)
                                        .padding(.horizontal, 12).frame(minHeight: 44).quietPlate()
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - «Источники»: откуда цифры

struct SmetaSourcesView: View {
    let source: DocEstimateResult
    let result: DocEstimateResult

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let summary = result.object?.summary, !summary.isEmpty { InfoNote(text: summary) }
            if let audit = result.audit, !audit.verdict.isEmpty { card("Проверка сметы", icon: "checkmark.shield.fill", auditLines(audit)) }
            if let sources = result.sources, !sources.isEmpty {
                card("Документы", icon: "doc.on.doc.fill", sources.map { item in
                    let kind = (DocKind(rawValue: item.kind)?.plain ?? item.kind).tr
                    return item.pages > 0 ? String(format: "%@ — %@, листов: %lld".tr, item.name, kind, item.pages) : item.name + " — " + kind
                })
            }
            if let list = result.discrepancies, !list.isEmpty { card("Где документы расходились", icon: "arrow.triangle.branch", list) }
            if let list = source.assumptions, !list.isEmpty { card("Что приняли при расчёте", icon: "lightbulb.fill", list) }
            card("Как считали", icon: "function", method)
        }
    }

    private func auditLines(_ audit: DocEstimateResult.Audit) -> [String] {
        var lines = [audit.verdict.tr]
        if audit.added > 0 { lines.append(String(format: "Добавлено работ при проверке: %lld".tr, audit.added)) }
        if let checked = audit.pricesChecked, checked > 0 { lines.append(String(format: "Цен проверено: %lld, исправлено: %lld".tr, checked, audit.pricesFixed ?? 0)) }
        return lines
    }

    private var method: [String] {
        var lines: [String] = []
        if result.isGuidePrices {
            lines.append("Объёмы — по размерам комнат: пол, стены без окон и дверей, потолок, точки электрики и воды.".tr)
        } else if (result.sources ?? []).isEmpty {
            lines.append("Объёмы посчитаны по размерам, которые вы вписали.".tr)
        } else {
            lines.append("Объёмы сняты с документов. Спорные листы перечитал другой ИИ, общий список проверил ИИ.".tr)
        }
        lines.append("Материалы — по нормам расхода с запасом на отходы; одинаковые сложены в закупку.".tr)
        lines.append(result.pricesText())
        if result.options?.deliveryAsPercent == false {
            lines.append("Техника — по аренде: смены, минимальный заказ и подача. Доставка — рейсами по закупке.".tr)
        } else if !result.isGuidePrices {
            lines.append(String(format: "Доставка: %@ %% от материалов.".tr, CalculationEngine.format(result.options?.deliveryPct ?? 4)))
        }
        let reserve = CalculationEngine.format(result.options?.contingencyPct ?? 5)
        if !result.isGuidePrices { lines.append(String(format: "Непредвиденные: %@ %%. Налоги: %@".tr, reserve, result.tax.title.tr)) }
        return lines
    }

    private func card(_ title: String, icon: String, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                GradientIconTile(icon, size: 36)
                Text(title.tr).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text("• " + line.tr).font(.subheadline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }
}
