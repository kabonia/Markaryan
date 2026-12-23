import SwiftUI
import Speech
import AVFoundation
import UniformTypeIdentifiers

// MARK: - Бюджет, который назвал человек (на объект)

/// Копия «Моего бюджета» в UserDefaults этого iPhone — для Siri и Live Activity. Сам бюджет — в объекте
/// (`ProjectWorkspace.budgetLimit`, `AppStore.budgetLimit(for:)` / `setBudgetLimit(_:for:)`), одинаковый у всех участников.
enum ObjectBudget {
    static func limit(_ object: UUID?) -> Double { object.map { UserDefaults.standard.double(forKey: "objectBudgetLimit.\($0.uuidString)") } ?? 0 }
    static func setLimit(_ value: Double, for object: UUID?) {
        guard let object else { return }
        UserDefaults.standard.set(max(0, value), forKey: "objectBudgetLimit.\(object.uuidString)")
    }
}

/// «1,5 миллиона», «200 тысяч», «20 000», «20к» → число.
enum SpokenNumber {
    static func parse(_ text: String) -> Double? {
        let lower = text.lowercased().replacingOccurrences(of: "\u{00a0}", with: " ")
        guard let range = lower.range(of: #"\d[\d\s]*([.,]\d+)?"#, options: .regularExpression) else { return nil }
        let raw = lower[range].replacingOccurrences(of: " ", with: "").replacingOccurrences(of: ",", with: ".")
        guard var value = Double(raw), value.isFinite else { return nil }
        let tail = lower[range.upperBound...].prefix(14)
        if tail.contains("млн") || tail.contains("миллион") || tail.contains("million") { value *= 1_000_000 }
        else if tail.contains("тыс") || tail.contains("thousand") || tail.range(of: #"^\s*[кk](\s|\.|,|$)"#, options: .regularExpression) != nil { value *= 1_000 }
        // Двадцатизначное число — опечатка, не сумма: дальше его переводят в целое, а такое туда не помещается.
        return value < 1e15 ? value : nil
    }
}

// MARK: - Сводка объекта: деньги, этапы, задачи — на один взгляд

/// Деньги объекта: «Мой бюджет», смета (план) и факт — полосы в одном масштабе, вывод и перерасход по статьям;
/// чек в траты и проверка сметы подрядчика. Сводка объекта и раздел «Траты» вкладки «Деньги».
struct ObjectMoneyCard: View {
    @EnvironmentObject private var store: AppStore
    @State private var editingLimit = false
    @State private var limitText = ""
    @State private var barsShown = false

    /// «Мой бюджет» — из объекта (виден всем участникам совместного доступа).
    private var limit: Double { store.budgetLimit(for: store.activeProjectID) }
    private var planned: Double { store.budgetPlanned }
    private var actual: Double { store.budgetActual }
    private var overspent: [ProjectBudgetItem] { store.budgetItems.filter { $0.included && $0.planned > 0 && $0.actual > $0.planned * 1.05 } }

    var body: some View {
        moneyCard
            .alert("Мой бюджет на объект", isPresented: $editingLimit) {
                TextField("Например, 1 500 000", text: $limitText).keyboardType(.numberPad)
                Button("Сохранить") {
                    let typed = limitText.trimmingCharacters(in: .whitespaces)
                    // Нечитаемый ввод не обнуляет бюджет.
                    if typed.isEmpty || SpokenNumber.parse(typed) != nil {
                        let value = SpokenNumber.parse(typed) ?? 0
                        withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { store.setBudgetLimit(value, for: store.activeProjectID) }
                        Haptics.success()
                    }
                }
                Button("Отмена", role: .cancel) {}
            } message: { Text("Сколько вы готовы потратить. Сравним со сметой и тратами.") }
    }

    private var overBudget: Bool { actual > max(planned, limit) && max(planned, limit) > 0 }

    private var moneyCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            DashHeader(title: "Бюджет", link: "Статьи и траты") { ProjectBudgetTrackerView() }
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Смета (план)").captionStyle()
                    Text(planned > 0 ? CalculationEngine.money(planned) : "—")
                        .maketFont(30, .heavy, relativeTo: .title).tracking(-0.8).monospacedDigit()
                        .foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.6)
                        .contentTransition(.numericText(value: planned))
                }
                Spacer(minLength: 0)
                if max(planned, limit) > 0 {
                    ProgressRing(progress: actual / max(planned, limit), size: 58, caption: "потрачено")
                }
            }
            if max(limit, planned) > 0 { bars }
            VStack(spacing: 10) {
                moneyRow("Мой бюджет", limit, color: Theme.ink.opacity(0.35), valueColor: Theme.ink, action: { limitText = limit > 0 ? (Int(exactly: limit.rounded()).map { String($0) } ?? "") : ""; editingLimit = true },
                         hint: limit > 0 ? nil : "указать")
                moneyRow("Смета (план)", planned, color: Theme.accent, hint: planned > 0 ? nil : "добавьте смету или материалы в бюджет")
                moneyRow("Потрачено (факт)", actual, color: overBudget ? Theme.danger : Theme.success, hint: actual > 0 ? nil : "вносите траты в «Статьи и траты» или голосом")
            }
            verdict
            ForEach(overspent) { item in
                let pct = Int(((item.actual / item.planned) - 1) * 100)
                Label(String(format: "Перерасход «%@»: +%lld %% (%@)".tr, item.title.tr, pct, CalculationEngine.money(item.actual - item.planned)),
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.danger)
            }
            HStack(spacing: 8) {
                NavigationLink { ReceiptScanView() } label: { chip("Чек → в траты", icon: "receipt") }
                NavigationLink { QuoteCheckView() } label: { chip("Проверить смету подрядчика", icon: "checkmark.shield") }
            }
            .buttonStyle(.pressScale)
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading).softCard()
        .onAppear { withAnimation(.spring(response: 0.7, dampingFraction: 0.85).delay(0.15)) { barsShown = true } }
    }

    private func chip(_ title: String, icon: String) -> some View {
        Label(title.tr, systemImage: icon).font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
            .lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 12).padding(.vertical, 8).tapArea(6, .vertical)
            .background(Theme.accentTint, in: MaketPlate())
    }

    private func moneyRow(_ title: String, _ value: Double, color: Color, valueColor: Color? = nil, action: (() -> Void)? = nil, hint: String? = nil) -> some View {
        Button { action?() } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(title.tr).font(.subheadline).foregroundStyle(Theme.muted)
                Spacer()
                if value > 0 {
                    Text(CalculationEngine.money(value)).font(.headline.monospacedDigit()).foregroundStyle(valueColor ?? color)
                        .contentTransition(.numericText(value: value))
                }
                else if let hint { Text(hint.tr).font(.footnote).foregroundStyle(action == nil ? Theme.muted : Theme.accent).multilineTextAlignment(.trailing) }
                if action != nil { Image(systemName: "pencil").font(.caption.weight(.semibold)).foregroundStyle(Theme.accent) }
            }
        }
        .buttonStyle(.plain)
        .disabled(action == nil)
    }

    /// Три полосы в одном масштабе: бюджет, смета, факт.
    private var bars: some View {
        let top = max(limit, planned, actual, 1)
        return VStack(spacing: 6) {
            bar(limit / top, AnyShapeStyle(Theme.ink.opacity(0.22)))
            bar(planned / top, AnyShapeStyle(Theme.accentGradient))
            bar(actual / top, overBudget ? AnyShapeStyle(Theme.danger) : AnyShapeStyle(Theme.success))
        }
    }
    private func bar(_ share: Double, _ style: AnyShapeStyle) -> some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                MaketPlate().fill(Theme.panelRaised)
                MaketPlate().fill(style).frame(width: max(6, g.size.width * min(1, barsShown ? share : 0)))
            }
        }
        .frame(height: 8)
    }

    @ViewBuilder private var verdict: some View {
        if limit > 0 && planned > 0 {
            let diff = planned - limit
            if diff > 0 {
                Label(String(format: "Смета больше бюджета на %@ (+%lld %%). Уберите часть работ или выберите «Эконом».".tr,
                             CalculationEngine.money(diff), Int(diff / limit * 100)), systemImage: "exclamationmark.octagon.fill")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.danger)
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.dangerTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                Label(String(format: "Укладываетесь в бюджет: запас %@.".tr, CalculationEngine.money(-diff)), systemImage: "checkmark.seal.fill")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.success)
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.successTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        } else if limit == 0 && planned > 0 {
            Text("Укажите свой бюджет — покажем, укладывается ли смета.").font(.footnote).foregroundStyle(Theme.muted)
        }
        if planned > 0 && actual > 0 {
            Text(String(format: "Потрачено %lld %% от сметы.".tr, Int(actual / planned * 100))).font(.footnote).foregroundStyle(Theme.muted)
        }
    }
}

/// Заголовок карточки сводки: название и ссылка «Все ›».
struct DashHeader<Destination: View>: View {
    let title: String
    var link: String? = nil
    @ViewBuilder var destination: Destination

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title.tr).font(.title3.weight(.heavy)).tracking(-0.4).foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let link {
                NavigationLink { destination } label: {
                    HStack(spacing: 3) {
                        Text(link.tr)
                        Image(systemName: "chevron.right").font(.caption.weight(.bold))
                    }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Что Ника знает и умеет на экранах «Работ» и «Денег».
enum ObjectDashboard {
    static let assistantTools: [AssistantTool] = [
        AssistantTool("obj.payStage", "Отметить оплату этапа договора (уйдёт тратой в бюджет объекта)",
                      args: ["stage": "string — этап: название («аванс», «черновые работы») или номер с 1",
                             "amount": "number? — сумма, ₽; нет — сумма этапа по графику"]),
        AssistantTool("obj.unpayStage", "Снять отметку оплаты этапа", args: ["stage": "string — название или номер этапа"]),
        AssistantTool("obj.taskDone", "Отметить задачу объекта выполненной (или вернуть в работу)",
                      args: ["title": "string — какая задача", "done": "bool? — true выполнена (по умолчанию), false вернуть"]),
    ]

    /// Что видит помощник: бюджет и траты, перерасход, график платежей с отметками оплаты, открытые задачи.
    @MainActor static func assistantDetails(store: AppStore) -> String {
        let limit = store.budgetLimit(for: store.activeProjectID)
        let planned = store.budgetPlanned
        let actual = store.budgetActual
        let overspent = store.budgetItems.filter { $0.included && $0.planned > 0 && $0.actual > $0.planned * 1.05 }
        var lines = ["Объект «\(store.projectDisplayName)»."]
        var money = "Бюджет: мой \(limit > 0 ? CalculationEngine.money(limit) : "не задан"), смета (план) \(planned > 0 ? CalculationEngine.money(planned) : "нет")"
        money += ", потрачено \(CalculationEngine.money(actual))."
        lines.append(money)
        if !overspent.isEmpty { lines.append("Перерасход: " + overspent.map { $0.title.tr }.joined(separator: ", ") + ".") }
        let stages = store.paymentStages
        if !stages.isEmpty {
            let amounts = PaymentStage.amounts(stages, total: store.paymentContractSum)
            lines.append("Платежи по договору (сумма \(CalculationEngine.money(store.paymentContractSum))): " + stages.enumerated().map { index, stage in
                let amount = index < amounts.count && amounts[index] > 0 ? " " + CalculationEngine.money(amounts[index]) : ""
                let paid = store.paymentPaid(stage).map { " — оплачено " + CalculationEngine.money($0) } ?? " — не оплачен"
                return "\(index + 1)) \(stage.title.tr)\(amount)\(paid)"
            }.joined(separator: "; ") + ".")
        }
        let open = store.projectTasks.filter { $0.status != .done }
        if !open.isEmpty { lines.append("Открытые задачи: " + open.prefix(20).map(\.title).joined(separator: "; ") + ".") }
        return AssistantScreenText.clip(lines.joined(separator: "\n"))
    }

    /// Этап по номеру или названию.
    @MainActor private static func voiceStage(_ text: String, store: AppStore) -> (index: Int, stage: PaymentStage)? {
        let stages = store.paymentStages
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let number = Int(clean), stages.indices.contains(number - 1) { return (number - 1, stages[number - 1]) }
        let index = AssistantScreenText.match(clean, in: stages.map { $0.title.tr }) ?? AssistantScreenText.match(clean, in: stages.map(\.title))
        return index.flatMap { stages.indices.contains($0) ? ($0, stages[$0]) : nil }
    }

    @MainActor static func voiceHandle(_ action: AssistantAction, store: AppStore) -> AssistantOutcome? {
        switch action.name {
        case "obj.payStage", "obj.unpayStage":
            guard !store.paymentStages.isEmpty else {
                return AssistantScreenText.failed("Графика платежей ещё нет".tr, detail: "Составьте его в карточке «Платежи по договору»".tr)
            }
            let name = action.string("stage") ?? ""
            guard let (index, stage) = voiceStage(name, store: store) else {
                return AssistantScreenText.failed(String(format: "Нет такого этапа: %@".tr, name),
                                                  detail: store.paymentStages.map { $0.title.tr }.joined(separator: ", "))
            }
            let object = store.activeProjectID
            let previous = store.paymentPaid(stage)
            if action.name == "obj.unpayStage" {
                guard let previous else { return AssistantScreenText.done(String(format: "«%@» и так не оплачен".tr, stage.title.tr)) }
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { store.unmarkPaymentPaid(stage) }
                UndoCenter.shared.offer("Отметка оплаты снята".tr) {
                    guard store.activeProjectID == object else { return }
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { store.markPaymentPaid(stage, amount: previous) }
                }
                return AssistantScreenText.done(String(format: "Оплата снята: %@".tr, stage.title.tr))
            }
            let amounts = PaymentStage.amounts(store.paymentStages, total: store.paymentContractSum)
            let planned = index < amounts.count ? amounts[index] : 0
            let amount = action.number("amount").flatMap { $0.isFinite && $0 > 0 && $0 < 1e12 ? $0 : nil } ?? planned
            guard amount > 0 else {
                return AssistantScreenText.failed(String(format: "Сколько заплатили за «%@»?".tr, stage.title.tr))
            }
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { store.markPaymentPaid(stage, amount: amount) }
            Haptics.success()
            UndoCenter.shared.offer("Оплата отмечена".tr) {
                guard store.activeProjectID == object else { return }
                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                    if let previous { store.markPaymentPaid(stage, amount: previous) } else { store.unmarkPaymentPaid(stage) }
                }
            }
            return AssistantScreenText.done(String(format: "Оплачено: %@".tr, stage.title.tr), detail: CalculationEngine.money(amount) + " — " + "в тратах бюджета".tr)
        case "obj.taskDone":
            let title = action.string("title") ?? ""
            let done = action.bool("done") ?? true
            let tasks = store.projectTasks
            let candidates = tasks.indices.filter { (tasks[$0].status == .done) != done }
            guard let found = AssistantScreenText.match(title, in: candidates.map { tasks[$0].title }), candidates.indices.contains(found) else {
                return AssistantScreenText.failed(String(format: "Нет такой задачи: %@".tr, title))
            }
            let index = candidates[found]
            store.projectTasks[index].status = done ? .done : .planned
            Haptics.success()
            return AssistantScreenText.done(String(format: (done ? "Выполнено: %@" : "Снова в работе: %@").tr, store.projectTasks[index].title))
        default:
            return nil
        }
    }
}

// MARK: - Голосом: «бюджет 1,5 миллиона», «потратил 20 тысяч на плитку», «задача купить клей»

@MainActor final class VoiceCommandRecognizer: ObservableObject {
    @Published var listening = false
    @Published var text = ""
    @Published var problem: String?
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    /// Запуск уже идёт (ждём разрешений): второе касание микрофона не ставит второй отвод звука — с ним приложение падало.
    private var starting = false

    func start() async {
        guard !listening, !starting else { return }
        starting = true
        defer { starting = false }
        problem = nil
        let speech = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
        guard speech == .authorized else { problem = String(format: "Разрешите распознавание речи: Настройки → %@.".tr, Brand.name); return }
        guard await AVAudioApplication.requestRecordPermission() else { problem = String(format: "Разрешите микрофон: Настройки → %@.".tr, Brand.name); return }
        let locale = AppLanguage.isRussian ? Locale(identifier: "ru-RU") : Locale.current
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else { problem = "Распознавание речи сейчас недоступно.".tr; return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try? session.setActive(true, options: .notifyOthersOnDeactivation)
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        // Приватность: распознаём на устройстве, когда это возможно.
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        // Микрофон не дал звука (идёт звонок, его держит другое приложение) — говорим об этом: отвод с пустым форматом роняет приложение.
        guard format.sampleRate > 0, format.channelCount > 0 else {
            problem = "Микрофон занят.".tr
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            return
        }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
        engine.prepare()
        do { try engine.start() } catch { problem = "Микрофон занят.".tr; input.removeTap(onBus: 0); return }
        self.request = request
        text = ""
        listening = true
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                guard let self else { return }
                if let result { self.text = result.bestTranscription.formattedString }
                if error != nil || result?.isFinal == true { self.stop() }
            }
        }
    }

    func stop() {
        guard listening else { return }
        listening = false
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.finish()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// Что поняли из фразы — показываем до выполнения.
enum VoiceAction: Equatable {
    case budget(Double)
    case spend(Double, item: String)
    case task(String)
    case note(String)
    /// «Это квартира на 7 этаже» — тип объекта и этаж.
    case kind(ProjectKind, floor: Int?)

    var title: String {
        switch self {
        case .kind(let k, let floor): VoiceAction.kindTitle(k, floor: floor)
        case .budget(let v): String(format: "Бюджет объекта: %@".tr, CalculationEngine.money(v))
        case .spend(let v, let item): String(format: "Трата %@ → «%@»".tr, CalculationEngine.money(v), item.tr)
        case .task(let t): String(format: "Задача: %@".tr, t)
        case .note(let t): String(format: "Запись в журнал: %@".tr, t)
        }
    }

    /// «Запомнил: квартира, 7 этаж — в прогулке будет вид с 7 этажа» (уже переведено).
    static func kindTitle(_ kind: ProjectKind, floor: Int?) -> String {
        switch kind {
        case .apartment: floor.map { String(format: "Запомнил: квартира, %lld этаж — в прогулке будет вид с %lld этажа".tr, $0, $0) } ?? "Запомнил: квартира — в прогулке вид из окна".tr
        case .premises: floor.map { String(format: "Запомнил: помещение, %lld этаж — в прогулке будет вид с %lld этажа".tr, $0, $0) } ?? "Запомнил: помещение — в прогулке вид из окна".tr
        case .house: "Запомнил: дом — в прогулке улица, фасад и участок".tr
        }
    }

    @MainActor static func parse(_ text: String, store: AppStore) -> VoiceAction? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let lower = clean.lowercased()
        if let spoken = ProjectKindDetector.spoken(clean) { return .kind(spoken.kind, floor: spoken.kind.inBuilding ? spoken.floor : nil) }
        if lower.contains("бюджет") || lower.contains("budget"), let value = SpokenNumber.parse(lower) { return .budget(value) }
        if ["потратил", "потратила", "оплатил", "оплатила", "заплатил", "заплатила", "купил", "купила", "spent", "paid"].contains(where: { lower.contains($0) }),
           let value = SpokenNumber.parse(lower) {
            let match = store.budgetItems.first { item in lower.contains(item.title.lowercased()) }?.title
            return .spend(value, item: match ?? store.spendArticle(for: clean))
        }
        for prefix in ["задача", "задачу", "надо", "нужно", "сделать", "напомни", "task"] where lower.hasPrefix(prefix) || lower.contains("добавь задачу") {
            var title = clean
            for word in ["добавь задачу", "Добавь задачу", "задача", "Задача", "задачу", "Задачу"] { title = title.replacingOccurrences(of: word, with: "") }
            title = title.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            return .task(title.isEmpty ? clean : title.prefix(1).uppercased() + title.dropFirst())
        }
        return .note(clean)
    }

    /// Сделать. Возвращает id созданной задачи или записи журнала — по нему её можно вернуть («отмени»); иначе nil.
    @discardableResult
    @MainActor func apply(store: AppStore) -> UUID? {
        switch self {
        case .budget(let v): store.setBudgetLimit(v, for: store.activeProjectID)
        case .spend(let v, let item): store.addSpend(v.rounded(), article: item, source: .voice)
        case .task(let t):
            let task = ProjectTask(title: t)
            store.projectTasks.insert(task, at: 0)
            return task.id
        case .note(let t):
            let count = store.diary.count
            store.addDiary(t)
            return store.diary.count > count ? store.diary.first?.id : nil
        case .kind(let k, let floor): store.setObjectKind(k, source: .voice, floor: floor)
        }
        return nil
    }
}

// MARK: - Совместный доступ (обмен с сервером — Core/ObjectSync.swift)

// MARK: - Резервная копия объекта: файл .smetapro

/// «Резервная копия объекта»: один файл (комнаты, смета, задачи, журнал, фото) — в «Файлы», iCloud Drive или на новый
/// iPhone. «Открыть копию» восстанавливает объект новым объектом — ничего не перезаписывается.
struct ObjectBackupCard: View {
    @EnvironmentObject private var store: AppStore
    @State private var busy = false
    @State private var exported: SmetaProBackup.Export?
    @State private var sharing: SmetaProBackup.Export?
    @State private var importing = false
    @State private var problem: String?

    private static var types: [UTType] { [UTType(exportedAs: SmetaProBackup.typeIdentifier), .json] }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                GradientIconTile("archivebox.fill", palette: .slate, size: 44).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Резервная копия объекта").font(.title3.weight(.heavy)).tracking(-0.4).foregroundStyle(Theme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("Один файл: комнаты, смета, задачи, журнал и фото — в «Файлы» или на новый iPhone")
                        .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            MaketButtonRow {
                Button { Task { await export() } } label: {
                    SecondaryActionLabel(title: busy ? "Готовим…" : "Сохранить копию", icon: "square.and.arrow.down")
                }
                .disabled(busy || !store.inObject)
                Button { importing = true } label: { SecondaryActionLabel(title: "Открыть копию", icon: "folder") }
                    .disabled(busy)
            }
            .buttonStyle(PremiumPressStyle())
            if let exported {
                Text(String(format: "Размер файла: %@".tr, ByteCountFormatter.string(fromByteCount: Int64(exported.bytes), countStyle: .file)))
                    .font(.footnote).foregroundStyle(Theme.muted)
                if exported.skipped > 0 {
                    Text(String(format: "Не поместилось файлов: %lld — они остались на этом iPhone.".tr, exported.skipped))
                        .font(.footnote).foregroundStyle(Theme.muted)
                }
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.danger)
            }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading).softCard()
        .sheet(item: $sharing) { file in ActivityShareSheet(items: [file.url]) }
        .fileImporter(isPresented: $importing, allowedContentTypes: Self.types) { result in
            switch result {
            case .success(let url):
                problem = nil
                Task { await restore(url) }
            case .failure(let error):
                problem = error.localizedDescription
            }
        }
        .onChange(of: store.activeProjectID) { _, _ in
            exported = nil
            problem = nil
        }
    }

    @MainActor private func export() async {
        guard let id = store.activeProjectID else { return }
        busy = true
        problem = nil
        defer { busy = false }
        do {
            let file = try await store.exportBackup(id)
            exported = file
            sharing = file
            Haptics.success()
        } catch {
            problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            Haptics.warning()
        }
    }

    /// Восстановить новым объектом; итог — плашкой или сообщением поверх любого экрана.
    @MainActor private func restore(_ url: URL) async {
        busy = true
        defer { busy = false }
        await store.restoreBackupFile(url)
    }
}
