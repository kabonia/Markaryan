import SwiftUI
import Speech
import AVFoundation

// MARK: - Бюджет, который назвал человек (на объект)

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
        guard var value = Double(raw) else { return nil }
        let tail = lower[range.upperBound...].prefix(14)
        if tail.contains("млн") || tail.contains("миллион") || tail.contains("million") { value *= 1_000_000 }
        else if tail.contains("тыс") || tail.contains("thousand") || tail.range(of: #"^\s*[кk](\s|\.|,|$)"#, options: .regularExpression) != nil { value *= 1_000 }
        return value
    }
}

// MARK: - Сводка объекта: деньги, этапы, задачи — на один взгляд

struct ObjectDashboard: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var links = ObjectLinks.shared
    @State private var editingLimit = false
    @State private var limitText = ""
    @State private var limit = 0.0
    @State private var barsShown = false

    private var planned: Double { store.budgetPlanned }
    private var actual: Double { store.budgetActual }
    private var overspent: [ProjectBudgetItem] { store.budgetItems.filter { $0.included && $0.planned > 0 && $0.actual > $0.planned * 1.05 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ObjectKindAskChip()
            // Несколько сканов комнат дома — собрать из них весь дом (у квартиры и помещения не предлагаем).
            if store.objectKind.hasExterior { HouseFromRoomsNudge() }
            moneyCard
            BudgetLiveActivityToggle()
            stepsCard
            tasksCard
            VoiceCommandCard()
            ObjectLinkedItems()
            ObjectToolsSection()
            ObjectShareCard()
            journalSection
        }
        .onAppear { limit = ObjectBudget.limit(store.activeProjectID) }
        .onChange(of: store.activeProjectID) { _, id in limit = ObjectBudget.limit(id) }
        .alert("Мой бюджет на объект", isPresented: $editingLimit) {
            TextField("Например, 1 500 000", text: $limitText).keyboardType(.numberPad)
            Button("Сохранить") {
                let typed = limitText.trimmingCharacters(in: .whitespaces)
                // Нечитаемый ввод не обнуляет бюджет.
                if typed.isEmpty || SpokenNumber.parse(typed) != nil {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) { limit = SpokenNumber.parse(typed) ?? 0 }
                    ObjectBudget.setLimit(limit, for: store.activeProjectID)
                    Haptics.success()
                }
            }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Сколько вы готовы потратить. Сравним со сметой и тратами.") }
    }

    // MARK: Деньги

    private var overBudget: Bool { actual > max(planned, limit) && max(planned, limit) > 0 }

    private var moneyCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            DashHeader(title: "Бюджет", link: "Статьи и траты") { ProjectBudgetTrackerView() }
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Смета (план)").captionStyle()
                    Text(planned > 0 ? CalculationEngine.money(planned) : "—")
                        .font(.system(size: 30, weight: .heavy)).tracking(-0.8).monospacedDigit()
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
                moneyRow("Мой бюджет", limit, color: Theme.ink.opacity(0.35), valueColor: Theme.ink, action: { limitText = limit > 0 ? String(Int(limit.rounded())) : ""; editingLimit = true },
                         hint: limit > 0 ? nil : "указать")
                moneyRow("Смета (план)", planned, color: Theme.accent, hint: planned > 0 ? nil : "добавьте смету или материалы в бюджет")
                moneyRow("Потрачено (факт)", actual, color: overBudget ? Theme.danger : Theme.success, hint: actual > 0 ? nil : "вносите траты в «Статьи и траты» или голосом")
            }
            verdict
            ForEach(overspent) { item in
                let pct = Int(((item.actual / item.planned) - 1) * 100)
                Label("Перерасход «\(item.title)»: +\(pct) % (\(CalculationEngine.money(item.actual - item.planned)))", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.danger)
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
        Label(title.tr, systemImage: icon).font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
            .lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 12).padding(.vertical, 8).tapArea(6, .vertical)
            .background(Theme.accentTint, in: Capsule())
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
                else if let hint { Text(hint.tr).font(.caption).foregroundStyle(action == nil ? Theme.muted : Theme.accent).multilineTextAlignment(.trailing) }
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
                Capsule().fill(Theme.panelRaised)
                Capsule().fill(style).frame(width: max(6, g.size.width * min(1, barsShown ? share : 0)))
            }
        }
        .frame(height: 8)
    }

    @ViewBuilder private var verdict: some View {
        if limit > 0 && planned > 0 {
            let diff = planned - limit
            if diff > 0 {
                Label("Смета больше бюджета на \(CalculationEngine.money(diff)) (+\(Int(diff / limit * 100)) %). Уберите часть работ или выберите «Эконом».", systemImage: "exclamationmark.octagon.fill")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.danger)
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                Label("Укладываетесь в бюджет: запас \(CalculationEngine.money(-diff)).", systemImage: "checkmark.seal.fill")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.success)
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.success.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        } else if limit == 0 && planned > 0 {
            Text("Укажите свой бюджет — покажем, укладывается ли смета.").font(.caption).foregroundStyle(Theme.muted)
        }
        if planned > 0 && actual > 0 {
            Text("Потрачено \(Int(actual / planned * 100)) % от сметы.").font(.caption).foregroundStyle(Theme.muted)
        }
    }

    // MARK: Этапы: что сделано и что дальше

    private struct Step: Identifiable {
        let id: String
        let title: String
        let detail: String
        let done: Bool
        let icon: String
    }

    private var steps: [Step] {
        let object = store.activeProjectID ?? AppStore.looseWorkID
        let scans = links.items(in: object, kind: .houseScan).count
        let measured = !store.floorPlans.isEmpty || scans > 0
        let materials = store.floorPlans.contains { UserDefaults.standard.data(forKey: "roomWorks.\($0.id.uuidString)") != nil }
        let estimates = links.items(in: object, kind: .docEstimate).count
        let pictures = links.items(in: object, kind: .picture).count + store.floorPlans.filter { !$0.proposals.isEmpty }.count
        let purchase = ObjectPurchase.lines(store: store)
        let bought = Set(UserDefaults.standard.stringArray(forKey: "purchaseBought.\(object.uuidString)") ?? []).intersection(Set(purchase.map(\.id))).count
        let doneTasks = store.projectTasks.filter { $0.status == .done }.count
        let inBuilding = store.objectKind.inBuilding
        let measureDetail = measured ? (inBuilding && scans == 0 ? "Комнат: \(store.floorPlans.count)" : "Комнат: \(store.floorPlans.count) · домов: \(scans)")
            : (inBuilding ? "Скан комнат или размеры вручную" : "Скан комнаты или 3D‑обмер дома")
        let estimateHint = store.objectKind == .apartment ? "Смета квартиры, по документам или материалы → «В бюджет»"
            : (store.objectKind == .premises ? "Смета помещения, по документам или материалы → «В бюджет»" : "Смета дома, по документам или материалы → «В бюджет»")
        return [
            Step(id: "measure", title: "Обмер", detail: measureDetail, done: measured, icon: "viewfinder"),
            Step(id: "materials", title: "Материалы", detail: materials ? "Посчитаны по скану" : "Откройте комнату → «Материалы, цены и визуализация»", done: materials, icon: "shippingbox.fill"),
            Step(id: "estimate", title: "Смета и бюджет", detail: planned > 0 ? "План \(CalculationEngine.money(planned))" + (estimates > 0 ? " · смет: \(estimates)" : "") : estimateHint, done: planned > 0, icon: "rublesign.circle.fill"),
            Step(id: "design", title: "Дизайн и визуализация", detail: pictures > 0 ? "Готово картинок и концепций: \(pictures)" : "Стиль комнаты или «Показать с этой отделкой»", done: pictures > 0, icon: "paintpalette.fill"),
            Step(id: "purchase", title: "Закупка", detail: ShoppingListStore().progress(object.uuidString).map { "Куплено \($0.bought) из \($0.total)" } ?? (purchase.isEmpty ? "Появится после расчёта материалов" : "Куплено \(bought) из \(purchase.count)"), done: ShoppingListStore().progress(object.uuidString).map { $0.total > 0 && $0.bought == $0.total } ?? (!purchase.isEmpty && bought == purchase.count), icon: "cart.fill"),
            Step(id: "acceptance", title: "Приёмка работ", detail: acceptanceDetail, done: acceptanceDone, icon: "checkmark.seal.fill"),
            Step(id: "works", title: "Работы", detail: store.projectTasks.isEmpty ? "Смета → «План работ» или задачи вручную" : "Готово \(doneTasks) из \(store.projectTasks.count) задач", done: !store.projectTasks.isEmpty && doneTasks == store.projectTasks.count, icon: "hammer.fill"),
        ]
    }

    private var acceptanceChecks: [AcceptanceCheck] {
        let key = "acceptance.\(store.inObject ? store.activeProjectID?.uuidString ?? "loose" : "loose")"
        return UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([AcceptanceCheck].self, from: $0) } ?? []
    }
    private var acceptanceDone: Bool { let c = acceptanceChecks; return !c.isEmpty && c.allSatisfy { $0.ok || $0.fixed } }
    private var acceptanceDetail: String {
        let c = acceptanceChecks
        if c.isEmpty { return "Ровность с iPhone Pro и дефекты по фото → акт" }
        let open = c.filter { !$0.ok && !$0.fixed }.count
        return open == 0 ? "Проверок \(c.count), замечаний нет" : "Замечаний: \(open) из \(c.count) проверок"
    }

    /// Путь объекта — таймлайн: объёмные плитки шагов на одной линии, «Сейчас» — первый несделанный.
    private var stepsCard: some View {
        let list = steps
        let done = list.filter(\.done).count
        let nextID = list.first { !$0.done }?.id
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Путь объекта").font(.title3.weight(.heavy)).tracking(-0.4).foregroundStyle(Theme.ink)
                Spacer()
                Text("\(done) из \(list.count)").font(.subheadline.weight(.heavy)).monospacedDigit().foregroundStyle(Theme.accent)
                    .contentTransition(.numericText(value: Double(done)))
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.panelRaised)
                    Capsule().fill(Theme.accentGradient)
                        .frame(width: max(6, g.size.width * (barsShown ? Double(done) / Double(max(1, list.count)) : 0)))
                }
            }
            .frame(height: 6)
            .padding(.bottom, 6)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(list.enumerated()), id: \.element.id) { index, step in
                    stepLink(step) {
                        timelineRow(step, isLast: index == list.count - 1, isNow: step.id == nextID)
                    }
                }
            }
        }
        .padding(18).softCard()
    }

    private func timelineRow(_ step: Step, isLast: Bool, isNow: Bool) -> some View {
        HStack(alignment: .top, spacing: 14) {
            GradientIconTile(step.done ? "checkmark" : step.icon, palette: step.done ? .green : (isNow ? .blue : .slate), size: 36)
                .opacity(step.done || isNow ? 1 : 0.75)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(step.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    if isNow { StatusTag("Сейчас", kind: .info) }
                }
                Text(step.detail.tr).font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
            }
            .padding(.top, 1)
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.faint).padding(.top, 10)
        }
        .padding(.bottom, isLast ? 0 : 18)
        .background(alignment: .topLeading) {
            if !isLast {
                Capsule().fill(step.done ? AnyShapeStyle(Theme.accent.opacity(0.45)) : AnyShapeStyle(Theme.stroke))
                    .frame(width: 2)
                    .padding(.top, 40).padding(.bottom, 2)
                    .padding(.leading, 17)
            }
        }
        .contentShape(Rectangle())
    }

    /// Обмер: у квартиры и помещения — без «3D‑обмера дома» (он для дома снаружи).
    @ViewBuilder private var measureMenu: some View {
        Button("Скан комнаты", systemImage: "camera.metering.matrix") { store.showRoomScan = true }
        if store.objectKind.hasExterior {
            Button("3D‑обмер дома", systemImage: "house.lodge") { store.showHouseScan = true }
        } else {
            Button("Ввести размеры", systemImage: "ruler") { store.tab = 2 }
        }
    }

    @ViewBuilder private func stepLink<Label: View>(_ step: Step, @ViewBuilder label: () -> Label) -> some View {
        switch step.id {
        case "measure": Menu { measureMenu } label: { label() }
        case "materials", "design": Button { if let plan = store.floorPlans.first { store.planToOpen = plan.id }; store.tab = 2 } label: { label() }.buttonStyle(.plain)
        case "estimate":
            if store.objectKind.inBuilding {
                NavigationLink { ApartmentEstimateHubView() } label: { label() }.buttonStyle(.plain)
            } else {
                NavigationLink { FullEstimateHubView() } label: { label() }.buttonStyle(.plain)
            }
        case "purchase": NavigationLink { ShoppingListView() } label: { label() }.buttonStyle(.plain)
        case "acceptance": NavigationLink { AcceptanceView() } label: { label() }.buttonStyle(.plain)
        default: NavigationLink { ProjectTasksView() } label: { label() }.buttonStyle(.plain)
        }
    }

    // MARK: Задачи

    private var tasksCard: some View {
        let open = store.projectTasks.filter { $0.status != .done }.sorted { ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture) }
        return VStack(alignment: .leading, spacing: 10) {
            DashHeader(title: "Ближайшие задачи", link: open.isEmpty ? "Добавить" : "Все \(store.projectTasks.count)") { ProjectTasksView() }
            if open.isEmpty {
                Text("Открытых задач нет. Добавьте вручную, голосом или из сметы → «План работ».").font(.caption).foregroundStyle(Theme.muted)
            }
            ForEach(open.prefix(3)) { task in
                Button {
                    if let i = store.projectTasks.firstIndex(where: { $0.id == task.id }) {
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { store.projectTasks[i].status = .done }
                        Haptics.success()
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "circle").font(.title3).foregroundStyle(Theme.accent)
                        Text(task.title.tr).font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink).lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Spacer()
                        if let due = task.dueDate {
                            let late = due < Calendar.current.startOfDay(for: Date())
                            Text(due.formatted(.dateTime.day().month(.abbreviated))).font(.caption.weight(.semibold))
                                .foregroundStyle(late ? Theme.danger : Theme.muted)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background((late ? Theme.danger : Theme.muted).opacity(0.1), in: Capsule())
                        }
                    }
                    .padding(12)
                    .background(Theme.panelRaised.opacity(0.7), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .transition(.asymmetric(insertion: .opacity, removal: .move(edge: .trailing).combined(with: .opacity)))
                }
                .buttonStyle(.pressScale)
            }
            if !open.isEmpty { Text("Нажмите на задачу — она отметится выполненной.").font(.caption2).foregroundStyle(Theme.muted) }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    // MARK: Журнал, фото, контроль, паспорт

    private var journalSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Журнал и документы")
            LazyVGrid(columns: AdaptiveGrid.tiles, spacing: 12) {
                NavigationLink { ProjectPhotoDiaryView() } label: {
                    DashTile(icon: "photo.stack.fill", palette: .pink, title: "Фото‑дневник", subtitle: store.projectPhotos.isEmpty ? "Скрытые работы и этапы на фото" : "Фото: \(store.projectPhotos.count)")
                }
                NavigationLink { ConstructionDiaryView() } label: {
                    DashTile(icon: "text.book.closed.fill", palette: .amber, title: "Журнал решений", subtitle: store.diary.isEmpty ? "Договорённости, даты, комментарии" : "Записей: \(store.diary.count)")
                }
                NavigationLink { ChecklistView() } label: {
                    DashTile(icon: "checkmark.shield.fill", palette: .green, title: "Контроль качества", subtitle: "Отмечено пунктов: \(store.checklistDone.count)")
                }
                NavigationLink { ObjectPassportView() } label: {
                    DashTile(icon: "list.clipboard.fill", palette: .teal, title: "Паспорт объекта", subtitle: "Адрес, площадь, этап и заметки")
                }
                NavigationLink { ReelMakerView() } label: {
                    DashTile(icon: "film.stack.fill", palette: .violet, title: "Видео для клиента", subtitle: "Ролик Reels с голосом и сметой")
                }
            }
            .buttonStyle(PremiumCardPressStyle())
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

/// Плитка сетки: объёмная иконка, название, подпись.
struct DashTile: View {
    let icon: String
    let palette: IconPalette
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            GradientIconTile(icon, palette: palette, size: 44)
            Spacer(minLength: 0)
            Text(title.tr).font(.cardTitleSmall).foregroundStyle(Theme.ink).lineLimit(2).multilineTextAlignment(.leading)
            Text(subtitle.tr).font(.caption).foregroundStyle(Theme.muted).lineLimit(2).multilineTextAlignment(.leading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 142, alignment: .topLeading)
        .softCard()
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

    func start() async {
        problem = nil
        let speech = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
        guard speech == .authorized else { problem = "Разрешите распознавание речи: Настройки → \(Brand.name)."; return }
        guard await AVAudioApplication.requestRecordPermission() else { problem = "Разрешите микрофон: Настройки → \(Brand.name)."; return }
        let locale = AppLanguage.isRussian ? Locale(identifier: "ru-RU") : Locale.current
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else { problem = "Распознавание речи сейчас недоступно."; return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try? session.setActive(true, options: .notifyOthersOnDeactivation)
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        // Приватность: распознаём на устройстве, когда это возможно.
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        let input = engine.inputNode
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in request.append(buffer) }
        engine.prepare()
        do { try engine.start() } catch { problem = "Микрофон занят."; input.removeTap(onBus: 0); return }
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
        case .budget(let v): "Бюджет объекта: \(CalculationEngine.money(v))"
        case .spend(let v, let item): "Трата \(CalculationEngine.money(v)) → «\(item)»"
        case .task(let t): "Задача: \(t)"
        case .note(let t): "Запись в журнал: \(t)"
        }
    }

    /// «Запомнил: квартира, 7 этаж — в прогулке будет вид с 7 этажа».
    static func kindTitle(_ kind: ProjectKind, floor: Int?) -> String {
        switch kind {
        case .apartment: floor.map { "Запомнил: квартира, \($0) этаж — в прогулке будет вид с \($0) этажа" } ?? "Запомнил: квартира — в прогулке вид из окна"
        case .premises: floor.map { "Запомнил: помещение, \($0) этаж — в прогулке будет вид с \($0) этажа" } ?? "Запомнил: помещение — в прогулке вид из окна"
        case .house: "Запомнил: дом — в прогулке улица, фасад и участок"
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
            let keywords: [(String, [String])] = [("Отделка", ["плитк", "клей", "краск", "обо", "ламинат", "штукатур", "отделк", "шпакл"]),
                                                  ("Кровля", ["кровл", "крыш", "черепиц"]), ("Фундамент", ["фундамент", "бетон", "арматур"]),
                                                  ("Инженерия", ["электрик", "кабел", "труб", "сантех", "котел", "котёл"]), ("Фасад", ["фасад", "сайдинг"]),
                                                  ("Коробка", ["кирпич", "газобетон", "блок", "брус"]), ("Доставка и техника", ["доставк", "техник", "кран", "экскаватор"])]
            let match = store.budgetItems.first { item in lower.contains(item.title.lowercased()) }?.title
                ?? keywords.first { _, words in words.contains { lower.contains($0) } }?.0
                ?? store.budgetItems.first?.title ?? "Отделка"
            return .spend(value, item: match)
        }
        for prefix in ["задача", "задачу", "надо", "нужно", "сделать", "напомни", "task"] where lower.hasPrefix(prefix) || lower.contains("добавь задачу") {
            var title = clean
            for word in ["добавь задачу", "Добавь задачу", "задача", "Задача", "задачу", "Задачу"] { title = title.replacingOccurrences(of: word, with: "") }
            title = title.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            return .task(title.isEmpty ? clean : title.prefix(1).uppercased() + title.dropFirst())
        }
        return .note(clean)
    }

    @MainActor func apply(store: AppStore) {
        switch self {
        case .budget(let v): ObjectBudget.setLimit(v, for: store.activeProjectID)
        case .spend(let v, let item):
            if let i = store.budgetItems.firstIndex(where: { $0.title == item }) { store.budgetItems[i].actual += v.rounded() }
            else { var b = ProjectBudgetItem(id: "budget-\(UUID().uuidString)", title: item); b.actual = v.rounded(); store.budgetItems.append(b) }
        case .task(let t): store.projectTasks.insert(ProjectTask(title: t), at: 0)
        case .note(let t): store.addDiary(t)
        case .kind(let k, let floor): store.setObjectKind(k, source: .voice, floor: floor)
        }
    }
}

struct VoiceCommandCard: View {
    @EnvironmentObject private var store: AppStore
    @StateObject private var voice = VoiceCommandRecognizer()
    @State private var action: VoiceAction?
    @State private var done: String?
    @State private var typed = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Button { Haptics.tap(); Task { if voice.listening { voice.stop() } else { done = nil; action = nil; await voice.start() } } } label: {
                    Image(systemName: voice.listening ? "stop.fill" : "mic.fill").font(.title3.weight(.semibold)).foregroundStyle(Color.white)
                        .frame(width: 54, height: 54)
                        .background(voice.listening ? AnyShapeStyle(Theme.danger) : AnyShapeStyle(Theme.accentGradient), in: Circle())
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
                        .shadow(color: (voice.listening ? Theme.danger : Theme.accent).opacity(0.35), radius: 12, y: 6)
                        .symbolEffect(.pulse, isActive: voice.listening)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(PressScaleStyle(scale: 0.92))
                .accessibilityLabel(voice.listening ? "Остановить" : "Сказать команду")
                VStack(alignment: .leading, spacing: 3) {
                    Text(voice.listening ? "Слушаю…" : "Скажите или напишите").font(.cardTitle)
                        .foregroundStyle(voice.listening ? Theme.assistant : Theme.ink)
                    Text("«Бюджет полтора миллиона» · «Потратил 20 тысяч на плитку» · «Задача купить клей»").font(.caption2).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !voice.listening {
                TextField("Или напишите команду", text: $typed).submitLabel(.done)
                    .onSubmit { withAnimation(.snappy) { action = VoiceAction.parse(typed, store: store) } }
                    .padding(12).fieldSurface(14)
            }
            if !voice.text.isEmpty { Text("«\(voice.text)»").font(.callout.weight(.medium)).foregroundStyle(Theme.ink) }
            if let action {
                HStack(spacing: 10) {
                    Label(action.title.tr, systemImage: "wand.and.stars").font(.footnote.weight(.semibold)).foregroundStyle(Theme.assistant)
                    Spacer()
                    Button {
                        action.apply(store: store); done = action.title; self.action = nil; typed = ""; voice.text = ""; Haptics.success()
                    } label: {
                        Text("Выполнить").font(.footnote.weight(.bold)).foregroundStyle(Color.white)
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(Theme.accentGradient, in: Capsule())
                    }
                    .buttonStyle(.pressScale)
                }
                .padding(12)
                .background(Theme.assistantTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if let done {
                Label("Готово: \(done)", systemImage: "checkmark.circle.fill").font(.caption.weight(.semibold)).foregroundStyle(Theme.success)
                    .symbolEffect(.bounce, value: done)
            }
            if let problem = voice.problem { Text(problem).font(.caption).foregroundStyle(Theme.danger) }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading).softCard()
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: action)
        .onChange(of: voice.listening) { _, listening in if !listening, !voice.text.isEmpty { action = VoiceAction.parse(voice.text, store: store) } }
    }
}

// MARK: - Совместный доступ: супруг или прораб видят и правят тот же объект

@MainActor enum ObjectSync {
    static func code(_ id: UUID) -> String? { UserDefaults.standard.string(forKey: "objectShareCode.\(id.uuidString)") }
    static func version(_ id: UUID) -> Int { UserDefaults.standard.integer(forKey: "objectShareVersion.\(id.uuidString)") }
    private static func remember(_ id: UUID, code: String?, version: Int) {
        UserDefaults.standard.set(code, forKey: "objectShareCode.\(id.uuidString)")
        UserDefaults.standard.set(version, forKey: "objectShareVersion.\(id.uuidString)")
    }

    private static func request(_ path: String, method: String, body: [String: Any]? = nil) async throws -> [String: Any] {
        guard let base = AIServerConfig.marketURL else { throw ClaudeError.api("Нет связи с сервером.") }
        var r = AIServerConfig.request(base, path, method: method, timeout: 60)
        if let body { r.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let (data, response) = try await URLSession.shared.data(for: r)
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ClaudeError.from(data, status: (response as? HTTPURLResponse)?.statusCode ?? 0, fallback: "Сервер не ответил.") }
        return json
    }

    /// Объект без фото (они остаются в телефоне) — в JSON для сервера.
    private static func payload(_ w: ProjectWorkspace) throws -> Any {
        var copy = w
        copy.projectPhotos = []
        return try JSONSerialization.jsonObject(with: JSONEncoder().encode(copy))
    }
    private static func decode(_ any: Any?) -> ProjectWorkspace? {
        guard let any, let data = try? JSONSerialization.data(withJSONObject: any) else { return nil }
        return try? JSONDecoder().decode(ProjectWorkspace.self, from: data)
    }

    /// Слить правки: списки — по id без потерь; задачи — самый продвинутый статус; траты — большая сумма.
    static func merge(local: ProjectWorkspace, remote: ProjectWorkspace) -> ProjectWorkspace {
        var out = remote
        out.projectPhotos = local.projectPhotos
        out.checklistDone = local.checklistDone.union(remote.checklistDone)
        out.diary = (remote.diary + local.diary.filter { l in !remote.diary.contains { $0.id == l.id } }).sorted { $0.date > $1.date }
        out.floorPlans = remote.floorPlans + local.floorPlans.filter { l in !remote.floorPlans.contains { $0.id == l.id } }
        let rank: [ProjectTaskStatus: Int] = [.planned: 0, .inProgress: 1, .done: 2]
        out.tasks = remote.tasks.map { r in
            guard let l = local.tasks.first(where: { $0.id == r.id }) else { return r }
            var m = r; if (rank[l.status] ?? 0) > (rank[r.status] ?? 0) { m.status = l.status }; return m
        } + local.tasks.filter { l in !remote.tasks.contains { $0.id == l.id } }
        out.budgetItems = remote.budgetItems.map { r in
            guard let l = local.budgetItems.first(where: { $0.id == r.id }) else { return r }
            var m = r; m.actual = max(l.actual, r.actual); if m.planned == 0 { m.planned = l.planned }; return m
        } + local.budgetItems.filter { l in !remote.budgetItems.contains { $0.id == l.id } }
        out.milestones = remote.milestones.map { r in
            var m = r; if local.milestones.first(where: { $0.id == r.id })?.completed == true { m.completed = true }; return m
        }
        return out
    }

    static func share(_ id: UUID, store: AppStore) async throws -> String {
        guard let w = store.workspaceSnapshot(id) else { throw ClaudeError.api("Объект не найден.") }
        let json = try await request("v1/objects", method: "POST", body: ["workspace": try payload(w)])
        guard let code = json["code"] as? String else { throw ClaudeError.badResponse }
        remember(id, code: code, version: json["version"] as? Int ?? 1)
        return code
    }

    /// Открыть чужой объект по коду: он появится в «Мои объекты» и станет текущим.
    static func join(_ code: String, store: AppStore) async throws {
        let clean = code.uppercased().filter { $0.isLetter || $0.isNumber }
        let json = try await request("v1/objects/\(clean)", method: "GET")
        guard let remote = decode(json["workspace"]) else { throw ClaudeError.badResponse }
        let merged = store.workspaceSnapshot(remote.id).map { merge(local: $0, remote: remote) } ?? remote
        store.replaceWorkspace(merged)
        remember(remote.id, code: clean, version: json["version"] as? Int ?? 1)
        store.selectProject(remote.id)
    }

    /// Забрать правки другого человека и отправить свои.
    static func sync(_ id: UUID, store: AppStore) async throws {
        guard let code = code(id) else { return }
        for _ in 0..<3 {
            guard let local = store.workspaceSnapshot(id) else { return }
            let json = try await request("v1/objects/\(code)", method: "PUT", body: ["baseVersion": version(id), "workspace": try payload(local)])
            if json["conflict"] as? Bool == true, let remote = decode(json["workspace"]) {
                store.replaceWorkspace(merge(local: local, remote: remote))
                remember(id, code: code, version: json["version"] as? Int ?? 0)
                continue
            }
            remember(id, code: code, version: json["version"] as? Int ?? version(id))
            return
        }
    }

    static func leave(_ id: UUID) async {
        guard let code = code(id) else { return }
        _ = try? await request("v1/objects/\(code)/leave", method: "POST", body: [:])
        remember(id, code: nil, version: 0)
    }
}

struct ObjectShareCard: View {
    @EnvironmentObject private var store: AppStore
    @State private var busy = false
    @State private var message: String?
    @State private var joinCode = ""
    @State private var joining = false

    var body: some View {
        let id = store.activeProjectID ?? AppStore.looseWorkID
        let code = ObjectSync.code(id)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                GradientIconTile("person.2.fill", palette: .violet, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Совместный доступ").font(.title3.weight(.heavy)).tracking(-0.4).foregroundStyle(Theme.ink)
                    Text("Супруг или прораб — в одном объекте").font(.caption).foregroundStyle(Theme.muted)
                }
            }
            if let code {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Код объекта").font(.caption).foregroundStyle(Theme.muted)
                        Text(code).font(.system(.title2, design: .monospaced, weight: .heavy)).foregroundStyle(Theme.ink)
                            .textSelection(.enabled)
                    }
                    Spacer()
                    ShareLink(item: "Открой наш объект «\(store.projectDisplayName)» в приложении \(Brand.name): Объекты → «Открыть по коду» → \(code)") {
                        Image(systemName: "square.and.arrow.up").font(.headline).foregroundStyle(Theme.accent)
                            .frame(width: 44, height: 44).background(Theme.accentTint, in: Circle())
                    }
                    .accessibilityLabel("Поделиться")
                }
                .padding(14)
                .background(Theme.panelRaised.opacity(0.7), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                HStack(spacing: 10) {
                    Button { Task { await run { try await ObjectSync.sync(id, store: store); return "Синхронизировано" } } } label: { SecondaryActionLabel(title: busy ? "Синхронизируем…" : "Синхронизировать", icon: "arrow.triangle.2.circlepath") }
                    Button(role: .destructive) { Task { await ObjectSync.leave(id); message = "Совместный доступ выключен" } } label: { SecondaryActionLabel(title: "Выключить", icon: "person.crop.circle.badge.xmark") }
                }
                .buttonStyle(PremiumPressStyle()).disabled(busy)
                Text("Супруг или прораб видят смету, бюджет, задачи и комнаты и вносят свои правки. Фото остаются у каждого в телефоне.").font(.caption2).foregroundStyle(Theme.muted)
            } else {
                Button { Task { await run { let c = try await ObjectSync.share(id, store: store); return "Код объекта: \(c)" } } } label: {
                    SecondaryActionLabel(title: busy ? "Готовим…" : "Пригласить супруга или прораба", icon: "person.2.fill")
                }
                .buttonStyle(PremiumPressStyle()).disabled(busy || !store.inObject)
            }
            Button { joining = true } label: {
                Label("Открыть объект по коду", systemImage: "key.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
            }
            .buttonStyle(.plain)
            if let message { Text(message.tr).font(.caption).foregroundStyle(Theme.muted) }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading).softCard()
        .task(id: store.activeProjectID) { if ObjectSync.code(id) != nil { try? await ObjectSync.sync(id, store: store) } }
        .alert("Открыть по коду", isPresented: $joining) {
            TextField("8 букв и цифр", text: $joinCode).textInputAutocapitalization(.characters)
            Button("Открыть") { Task { await run { try await ObjectSync.join(joinCode, store: store); return "Объект открыт" } } }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Код вам пришлёт владелец объекта.") }
    }

    private func run(_ work: () async throws -> String) async {
        busy = true; defer { busy = false }
        do { message = try await work(); Haptics.success() } catch { message = error.localizedDescription }
    }
}
