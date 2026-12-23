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
                return AssistantScreenText.failed("Графика платежей ещё нет".tr, detail: "Составьте его в «Деньгах» → «Платежи»".tr)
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
            // «Оставить 10 %» включено — платят без удержанного; у оплаченного — весь этап.
            let lines = store.paymentLines
            let planned = index < lines.count ? (lines[index].isPaid ? lines[index].full : lines[index].now) : 0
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
        // Пока спрашивали, экран закрыли: микрофон не включаем — выключить его было бы некому.
        guard starting else { return }
        let locale = AppLanguage.isRussian ? Locale(identifier: "ru-RU") : Locale.current
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else { problem = "Распознавание речи сейчас недоступно.".tr; return }
        try? VoiceSession.shared.begin(.dictation)
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        // Приватность: распознаём на устройстве, когда это возможно.
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        // Микрофон не дал звука (идёт звонок, его держит другое приложение) — говорим об этом: отвод с пустым форматом роняет приложение.
        guard format.sampleRate > 0, format.channelCount > 0 else {
            problem = "Микрофон занят.".tr
            VoiceSession.shared.end(.dictation)
            return
        }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
        engine.prepare()
        do { try engine.start() } catch { problem = "Микрофон занят.".tr; input.removeTap(onBus: 0); VoiceSession.shared.end(.dictation); return }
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
        starting = false
        guard listening else { return }
        listening = false
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.finish()
        VoiceSession.shared.end(.dictation)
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
