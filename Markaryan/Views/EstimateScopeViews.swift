import SwiftUI

// MARK: - Состав сметы: «что надо, что не надо»
// Смета посчитана — человек говорит или пишет, что считать, что вынести в опции, что убрать: «окна не надо,
// кондиционеры в опции, с НДС». Здесь — карточка команды и списки; пересчёт — Core/EstimateScope (без сети, ИИ: нет).

/// Команда словами, налоги, опции и «не входит».
struct EstimateScopeCard: View {
    let scoped: ScopedEstimate
    @Binding var scope: EstimateScope
    @StateObject private var voice = VoiceCommandRecognizer()
    @State private var typed = ""
    /// Что нашлось по команде: показываем и ждём «Применить».
    @State private var found: ScopeCommandResult? = nil

    /// Длинный список («не входит» — вся электрика) показан целиком: без этого — первые несколько строк.
    @State private var allShown: Set<ScopeState> = []
    private static let shortList = 4
    /// Команды словами разбираются по‑русски и по‑английски; на других языках — только выбор кнопкой «⋯».
    private static var understandsWords: Bool { AppLanguage.isRussian || AppLanguage.code.hasPrefix("en") }

    init(scoped: ScopedEstimate, scope: Binding<EstimateScope>) {
        self.scoped = scoped
        _scope = scope
    }

    private var total: Int { scoped.outcome.includedCount + scoped.outcome.optionalCount + scoped.outcome.excludedCount }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                if Self.understandsWords {
                Button { Haptics.tap(); Task { if voice.listening { voice.stop() } else { found = nil; await voice.start() } } } label: {
                    Image(systemName: voice.listening ? "stop.fill" : "mic.fill").font(.title3.weight(.semibold)).foregroundStyle(voice.listening ? Theme.onStatus : Theme.onAccent)
                        .frame(width: 54, height: 54)
                        .background(voice.listening ? AnyShapeStyle(Theme.danger) : AnyShapeStyle(Theme.accentGradient), in: MaketPlate())
                        .symbolEffect(.pulse, isActive: voice.listening)
                }
                .buttonStyle(PressScaleStyle(scale: 0.92))
                .accessibilityLabel(voice.listening ? "Остановить" : "Сказать, что надо и что не надо")
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(voice.listening ? "Слушаю…" : "Что надо, что не надо").font(.cardTitle).foregroundStyle(Theme.ink)
                    Text(scoped.isChanged ? counters : "Уберите лишнее или вынесите в опции — цена пересчитается сразу, бесплатно.".tr).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !voice.listening, Self.understandsWords {
                TextField("Окна не надо, кондиционеры в опции, с НДС", text: $typed, axis: .vertical).lineLimit(1...4).submitLabel(.done)
                    .onSubmit { find(typed) }
                    .padding(12).fieldSurface(14)
                if !typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && found == nil {
                    Button { find(typed) } label: { SecondaryActionLabel(title: "Найти в смете", icon: "magnifyingglass") }
                        .buttonStyle(PremiumPressStyle())
                }
            }
            if !voice.text.isEmpty && voice.listening { Text("«\(voice.text)»").font(.callout.weight(.medium)).foregroundStyle(Theme.ink) }
            if let found { preview(found) }
            if let problem = voice.problem { Text(problem).font(.footnote).foregroundStyle(Theme.danger) }
            Divider()
            taxRow
            if !scoped.options.isEmpty { list("Опции — по желанию заказчика", scoped.options, note: "добавит") }
            if !scoped.excluded.isEmpty { list("Не входит в смету", scoped.excluded, note: "вернёт") }
            if scoped.isChanged {
                Button { Haptics.selection(); withAnimation(.snappy) { scope = EstimateScope(); found = nil } } label: {
                    Label("Вернуть всё, как посчитано", systemImage: "arrow.uturn.backward").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.quiet)
            }
            // Подсказка — о том, что сейчас на экране: сначала — где выбирать, про опции — когда они появились.
            Text(scoped.options.isEmpty ? "Нажмите «⋯» у раздела или позиции ниже и выберите: в смете, опция или не входит." : "Опция в итог не входит: в КП, PDF и Excel она идёт отдельно, со своей ценой.")
                .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading).softCard()
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: found)
        .onChange(of: voice.listening) { _, listening in if !listening, !voice.text.isEmpty { typed = voice.text; find(voice.text) } }
    }

    /// «В смете 12 из 14 · опций 1 · не надо 1».
    private var counters: String {
        guard scoped.outcome.optionalCount + scoped.outcome.excludedCount > 0 else {
            return String(format: "В смете все позиции: %lld".tr, total)
        }
        var parts = [String(format: "В смете %lld из %lld".tr, scoped.outcome.includedCount, total)]
        if scoped.outcome.optionalCount > 0 { parts.append(String(format: "опций: %lld".tr, scoped.outcome.optionalCount)) }
        if scoped.outcome.excludedCount > 0 { parts.append(String(format: "не входит: %lld".tr, scoped.outcome.excludedCount)) }
        return parts.joined(separator: " · ")
    }

    private func find(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        withAnimation(.snappy) { found = ScopeCommand.parse(clean, targets: scoped.source.scopeTargets) }
    }

    /// Что нашлось по команде — до применения ничего не меняется.
    private func preview(_ result: ScopeCommandResult) -> some View {
        let names = Dictionary(scoped.source.scopeTargets.map { ($0.key, $0.name) }, uniquingKeysWith: { first, _ in first })
        return VStack(alignment: .leading, spacing: 8) {
            if result.reset { Label("Вернуть всё, как посчитано", systemImage: "arrow.uturn.backward").font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink) }
            ForEach(result.changes) { change in
                VStack(alignment: .leading, spacing: 2) {
                    Label(String(format: "%@: позиций — %lld".tr, change.state.title.tr, change.keys.count), systemImage: change.state.symbol)
                        .font(.footnote.weight(.semibold)).foregroundStyle(color(change.state))
                    Text(Self.summary(change, names: names)).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let mode = TaxMode(parsing: result.taxMode) {
                Label(String(format: "Налоги: %@".tr, mode.title.tr), systemImage: "percent").font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
            }
            if !result.unmatched.isEmpty {
                Text(String(format: "Не нашёл в смете: %@".tr, result.unmatched.map { "«\($0)»" }.joined(separator: ", ")))
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
            }
            if result.isEmpty {
                Text("Назовите позицию или раздел и что с ними сделать: «окна не надо», «электрику в опции», «раздел 3 убери», «только отделку», «с НДС».")
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                Button { withAnimation(.snappy) { found = nil } } label: { Text("Понятно").font(.footnote.weight(.bold)).foregroundStyle(Theme.accent).frame(minHeight: 44).contentShape(Rectangle()) }
                    .buttonStyle(.quiet)
            } else {
                HStack(spacing: 14) {
                    Button {
                        Haptics.success()
                        withAnimation(.snappy) { scope = result.applied(to: scope); found = nil; typed = ""; voice.text = "" }
                    } label: {
                        Text("Применить").font(.footnote.weight(.bold)).foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 18).frame(minHeight: 44)
                            .background(Theme.accentGradient, in: MaketPlate())
                    }
                    .buttonStyle(.pressScale)
                    Button { withAnimation(.snappy) { found = nil } } label: { Text("Отмена").font(.footnote.weight(.bold)).foregroundStyle(Theme.inkSecondary).frame(minHeight: 44).contentShape(Rectangle()) }
                        .buttonStyle(.quiet)
                }
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    /// «Раздел «Окна и двери»» или первые названия позиций и «ещё N».
    static func summary(_ change: ScopeChange, names: [String: String]) -> String {
        if !change.sections.isEmpty {
            return change.sections.map { String(format: "раздел «%@»".tr, $0.tr) }.joined(separator: ", ")
        }
        let found = change.keys.compactMap { names[$0] }
        let shown = found.prefix(3).map { $0.tr }.joined(separator: "; ")
        return found.count > 3 ? shown + String(format: "; ещё %lld".tr, found.count - 3) : shown
    }

    private func color(_ state: ScopeState) -> Color {
        switch state {
        case .included: return Theme.success
        case .optional: return Theme.sky
        case .excluded: return Theme.danger
        }
    }

    /// Налоговый режим: можно сменить после расчёта — итог пересчитается.
    private var taxRow: some View {
        Menu {
            ForEach(TaxMode.allCases) { mode in
                Button { Haptics.selection(); scope.taxMode = mode.rawValue } label: {
                    if mode == scoped.tax { Label(mode.title.tr, systemImage: "checkmark") } else { Text(mode.title.tr) }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "percent").font(.footnote.weight(.bold)).foregroundStyle(Theme.accent)
                Text("Налоги").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                Text(scoped.tax.title.tr).font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.trailing)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.bold)).foregroundStyle(Theme.faint)
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(String(format: "Налоги: %@".tr, scoped.tax.title.tr))
    }

    /// Опции или «не входит»: название, сколько добавит к итогу, и куда перенести.
    private func list(_ title: String, _ works: [ScopedWork], note: String) -> some View {
        let state = works.first?.state ?? .excluded
        // Список на одну строку длиннее короткого — сразу целиком: кнопка заняла бы то же место.
        let short = works.count > Self.shortList + 1 && !allShown.contains(state)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title.tr).font(.footnote.weight(.bold)).foregroundStyle(Theme.muted)
                Spacer(minLength: 8)
                if works.first?.state == .optional {
                    Text("+ " + CalculationEngine.money(scoped.outcome.optionsAdd.total)).font(.footnote.weight(.bold)).monospacedDigit().foregroundStyle(Theme.ink)
                }
            }
            ForEach(short ? Array(works.prefix(Self.shortList)) : works) { item in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: item.state.symbol).font(.footnote).foregroundStyle(color(item.state)).padding(.top, 2)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.work.name.tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                        Text("\(note.tr) \(CalculationEngine.money(item.add.total))").font(.footnote).monospacedDigit().foregroundStyle(Theme.muted)
                    }
                    Spacer(minLength: 6)
                    ScopeStateMenu(state: item.state, onPick: { state in scope.set(state, [item.key]) })
                }
            }
            if short {
                Button { Haptics.selection(); withAnimation(.snappy) { _ = allShown.insert(state) } } label: {
                    Text(String(format: "Показать все: %lld".tr, works.count)).font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.quiet)
            }
        }
    }
}

/// «⋯» у позиции и у раздела: в смете, опция, не надо.
struct ScopeStateMenu: View {
    /// nil — позиции раздела в разных состояниях.
    let state: ScopeState?
    var title: String? = nil
    let onPick: (ScopeState) -> Void

    var body: some View {
        Menu {
            if let title { Text(title.tr) }
            ForEach(ScopeState.allCases) { option in
                Button { Haptics.selection(); withAnimation(.snappy) { onPick(option) } } label: {
                    Label(option.title.tr, systemImage: option == state ? "checkmark" : option.symbol)
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle").font(.body.weight(.semibold)).foregroundStyle(Theme.accent)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Что с этим делать: в смете, опция или не входит")
    }
}

/// Ярлык состояния позиции: «опция · добавит 120 000 ₽», «не надо».
struct ScopeStateTag: View {
    let state: ScopeState
    var add: Double? = nil

    var body: some View {
        if state != .included {
            let color = state == .optional ? Theme.sky : Theme.danger
            Text(label).font(.footnote.weight(.semibold)).padding(.horizontal, 7).padding(.vertical, 3)
                .background(color.opacity(0.12), in: MaketPlate()).foregroundStyle(color)
        }
    }

    private var label: String {
        let title = state == .optional ? "опция".tr : "не входит".tr
        guard let add, add > 0.5 else { return title }
        return title + " · " + String(format: (state == .optional ? "добавит %@" : "вернёт %@").tr, CalculationEngine.money(add))
    }
}

extension DocEstimateCenter {
    /// Сохранённая смета с выбором человека («что надо, что не надо», налоги): отправка из объекта, сравнение и риск по договору
    /// показывают те же позиции и ту же сумму, что и экран сметы.
    func chosenResult(_ id: String) -> DocEstimateResult? {
        guard let source = result(id) else { return nil }
        return source.scoped(SmetaWorkspaceModel.currentScope(id: id)).result
    }
}
