import SwiftUI

// MARK: - Состав сметы: «что надо, что не надо»
// Смета посчитана — человек говорит или пишет, что считать, что вынести в опции, что убрать: «окна не надо,
// кондиционеры в опции, с НДС». Здесь — карточка команды и списки; пересчёт — Core/EstimateScope (без сети, ИИ: нет).

/// Одна строка над разделами: скажите или напишите, что не надо. Галочки и «⋯» — у самих разделов, налоги — под «Ещё».
struct EstimateScopeCard: View {
    let scoped: ScopedEstimate
    @Binding var scope: EstimateScope
    @StateObject private var voice = VoiceCommandRecognizer()
    @State private var typed = ""
    /// Что нашлось по команде: показываем и ждём «Применить».
    @State private var found: ScopeCommandResult? = nil
    /// Команды словами разбираются по‑русски и по‑английски; на других языках — только галочками.
    private static var understandsWords: Bool { AppLanguage.isRussian || AppLanguage.code.hasPrefix("en") }

    init(scoped: ScopedEstimate, scope: Binding<EstimateScope>) {
        self.scoped = scoped
        _scope = scope
    }

    var body: some View {
        if Self.understandsWords { card }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button { Haptics.tap(); Task { if voice.listening { voice.stop() } else { found = nil; await voice.start() } } } label: {
                    Image(systemName: voice.listening ? "stop.fill" : "mic.fill").font(.body.weight(.semibold))
                        .foregroundStyle(voice.listening ? Theme.onStatus : Theme.accent)
                        .frame(width: 48, height: 48)
                        .background { if voice.listening { MaketPlate().fill(Theme.danger) } else { MaketPlate().fill(Theme.panelRaised) } }
                }
                .buttonStyle(PressScaleStyle(scale: 0.94))
                .accessibilityLabel(voice.listening ? "Остановить" : "Сказать, что надо и что не надо")
                if voice.listening {
                    Text(voice.text.isEmpty ? "Слушаю…".tr : "«\(voice.text)»").font(.body.weight(.medium)).foregroundStyle(Theme.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    TextField("Скажите или напишите: окна не надо", text: $typed, axis: .vertical).lineLimit(1...3).submitLabel(.done)
                        .onSubmit { find(typed) }
                        .frame(minHeight: 48)
                    if !typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && found == nil {
                        CircleGlassButton("magnifyingglass", label: "Найти в смете") { find(typed) }
                    }
                }
            }
            if let found { preview(found) }
            if let problem = voice.problem { Text(problem).font(.subheadline).foregroundStyle(Theme.danger) }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).softCard()
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: found)
        .onChange(of: voice.listening) { _, listening in if !listening, !voice.text.isEmpty { typed = voice.text; find(voice.text) } }
        .onDisappear { voice.stop() }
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
            if result.reset { Label("Вернуть всё, как посчитано", systemImage: "arrow.uturn.backward").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink) }
            ForEach(result.changes) { change in
                VStack(alignment: .leading, spacing: 2) {
                    Label(String(format: "%@: позиций — %lld".tr, change.state.title.tr, change.keys.count), systemImage: change.state.symbol)
                        .font(.subheadline.weight(.semibold)).foregroundStyle(color(change.state))
                    Text(Self.summary(change, names: names)).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let mode = TaxMode(parsing: result.taxMode) {
                Label(String(format: "Налоги: %@".tr, mode.title.tr), systemImage: "percent").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
            }
            if !result.unmatched.isEmpty {
                Text(String(format: "Не нашёл в смете: %@".tr, result.unmatched.map { "«\($0)»" }.joined(separator: ", ")))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
            }
            if result.isEmpty {
                Text("Назовите позицию или раздел и что с ними сделать: «окна не надо», «электрику отдельно», «раздел 3 убери», «только отделку», «с НДС».")
                    .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                Button { withAnimation(.snappy) { found = nil } } label: { Text("Понятно").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).frame(minHeight: 44).contentShape(Rectangle()) }
                    .buttonStyle(.quiet)
            } else {
                HStack(spacing: 14) {
                    Button {
                        Haptics.success()
                        withAnimation(.snappy) { scope = result.applied(to: scope); found = nil; typed = ""; voice.text = "" }
                    } label: {
                        Text("Применить").font(.subheadline.weight(.semibold)).padding(.horizontal, 18).frame(minHeight: 48).maketActionPlate(true)
                    }
                    .buttonStyle(.pressScale)
                    Button { withAnimation(.snappy) { found = nil } } label: { Text("Отмена").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.inkSecondary).frame(minHeight: 44).contentShape(Rectangle()) }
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
        .accessibilityLabel("Считаем, по желанию или не считаем")
    }
}

/// Ярлык состояния позиции: «опция · добавит 120 000 ₽», «не надо».
struct ScopeStateTag: View {
    let state: ScopeState
    var add: Double? = nil

    var body: some View {
        if state != .included {
            let color = state == .optional ? Theme.sky : Theme.danger
            Text(label).font(.footnote.weight(.semibold)).padding(.horizontal, 8).padding(.vertical, 3)
                .background(state == .optional ? Theme.skyTint : Theme.dangerTint, in: MaketPlate(limit: Theme.Radius.tag)).foregroundStyle(color)
        }
    }

    private var label: String {
        let title = state == .optional ? "по желанию".tr : "не считаем".tr
        guard let add, add > 0.5 else { return title }
        return title + " · " + String(format: (state == .optional ? "добавит %@" : "вернёт %@").tr, CalculationEngine.money(add))
    }
}

extension DocEstimateCenter {
    /// Сохранённая смета с выбором человека («что надо, что не надо», налоги): отправка из объекта, сравнение и риск по договору
    /// показывают те же позиции и ту же сумму, что и экран сметы.
    func chosenResult(_ id: String) -> DocEstimateResult? { chosen(id)?.result }
}
